# 시스템 관제 자동화 스크립트 개발 — 요구사항 수행 내역서

- 수행 환경: Ubuntu 22.04.5 LTS (arm64, OrbStack 머신 `agent-lab`, systemd 동작)
- 수행일: 2026-11-27
- 전체 명령 출력 원본: [`docs/evidence-output.txt`](evidence-output.txt). `scripts/collect_evidence.sh`가 만든 파일입니다.

## 1. 설정 값 요약

| 항목 | 값 |
| --- | --- |
| SSH 포트 / Root 로그인 | `20022` / `PermitRootLogin no` |
| 방화벽 | UFW. 인바운드 기본 거부, `20022/tcp`와 `15034/tcp`만 허용 |
| 계정 | `agent-admin`(운영, 앱·cron 실행), `agent-dev`(monitor.sh 소유), `agent-test`(QA) |
| 그룹 | `agent-common` = admin, dev, test / `agent-core` = admin, dev |
| `AGENT_HOME` | `/home/agent-admin/agent-app` |
| 로그 디렉토리 | `/var/log/agent-app` |
| monitor.sh | `$AGENT_HOME/bin/monitor.sh`, `agent-dev:agent-core`, `750` |
| cron | agent-admin 계정의 crontab에 매분(`* * * * *`) 실행 등록 |
| 로그 용량 관리 | monitor.sh 안에서 직접 처리. 10MB가 되면 회전하고, 파일은 최대 10개 유지 |

## 2. 적용 방법 (재현 명령)

모든 설정은 스크립트 하나로 다시 적용할 수 있습니다. 스크립트를 여러 번 실행해도 결과가 같습니다.

```bash
# agent-app.zip을 agent-app/ 에 압축 해제한 뒤, 저장소 루트에서
sudo ./scripts/setup_agent_environment.sh

# 앱 실행 (일반 계정 agent-admin, 로그인 셸이라 /etc/profile.d 환경 변수가 적용됨)
sudo -iu agent-admin
cd $AGENT_HOME && ./agent-app-linux-arm64      # x86 환경이면 agent-app-linux-x86

# 증거 수집
sudo ./scripts/collect_evidence.sh docs/evidence-output.txt
```

`setup_agent_environment.sh`가 하는 일:

| 단계 | 주요 명령 |
| --- | --- |
| SSH | `sshd_config`를 `Port 20022`, `PermitRootLogin no`로 변경 → `sshd -t`로 문법 검사 → `systemctl restart ssh` |
| 방화벽 | `ufw default deny incoming`, `ufw allow 20022/tcp`, `ufw allow 15034/tcp`, `ufw --force enable` |
| 계정/그룹 | `groupadd agent-common agent-core`, `useradd -m -G ...` |
| 디렉토리/권한 | `chown`, `chmod 2770`(setgid), `setfacl -m`와 `-d -m`(기본 ACL) |
| 키 파일 | `t_secret.key`(내용 `agent_api_key_test`, 권한 640)와 심볼릭 링크 `secret.key` |
| 환경 변수 | `/etc/profile.d/agent-app.sh`에 고정 |
| 스크립트 배치 | `install -o agent-dev -g agent-core -m 750 bin/monitor.sh $AGENT_HOME/bin/` |
| cron | `crontab -u agent-admin -`으로 매분 실행 등록 |

### 2-1. 제공 앱과 미션 문서가 다른 점 (실행하면서 확인)

| 미션 문서 | 실제 앱(`linux_pbl_v2`, PyInstaller 바이너리) | 대응 |
| --- | --- | --- |
| 앱 파일 `agent_app.py` | 실행 파일 이름이 `agent-app-linux-arm64` / `-x86` | monitor.sh의 프로세스 패턴 기본값을 `agent-app-linux`로 설정. `APP_PATTERN` 환경 변수로 바꿀 수 있음 |
| `AGENT_KEY_PATH=$AGENT_HOME/api_keys/t_secret.key` | 파일 경로를 넣으면 `Key Path Mismatch. Expected: .../api_keys` 오류 | `AGENT_KEY_PATH`에 디렉토리 경로를 지정 |
| 키 파일명 `t_secret.key` | 앱은 `api_keys/secret.key`를 읽음 | 원본은 `t_secret.key`로 두고 `secret.key -> t_secret.key` 심볼릭 링크 추가 |

## 3. 필수 증거 자료

### 3-1. SSH 포트 20022 변경과 Root 원격 접속 차단

```text
$ sudo sshd -T | grep -E '^(port|permitrootlogin) '
port 20022
permitrootlogin no

$ sudo ss -tulnp | grep sshd          # 22번 포트는 리슨하지 않음
tcp LISTEN 0 128 0.0.0.0:20022 0.0.0.0:* users:(("sshd",pid=6310,fd=3))
tcp LISTEN 0 128    [::]:20022    [::]:* users:(("sshd",pid=6310,fd=4))

$ ssh -p 20022 root@127.0.0.1 true
root@127.0.0.1: Permission denied (publickey,password).
```

### 3-2. 방화벽(UFW) 활성화, 20022/tcp와 15034/tcp만 허용

```text
$ sudo ufw status verbose
Status: active
Default: deny (incoming), allow (outgoing), deny (routed)
To                         Action      From
20022/tcp                  ALLOW IN    Anywhere
15034/tcp                  ALLOW IN    Anywhere
20022/tcp (v6)             ALLOW IN    Anywhere (v6)
15034/tcp (v6)             ALLOW IN    Anywhere (v6)
```

### 3-3. 계정과 그룹

```text
uid=1000(agent-admin) groups=1002(agent-admin),1000(agent-common),1001(agent-core)
uid=1001(agent-dev)   groups=1003(agent-dev),1000(agent-common),1001(agent-core)
uid=1002(agent-test)  groups=1004(agent-test),1000(agent-common)
agent-common:x:1000:agent-admin,agent-dev,agent-test
agent-core:x:1001:agent-admin,agent-dev
```

### 3-4. 디렉토리 구조와 권한(ACL 포함)

```text
drwxr-x---  agent-admin agent-common  /home/agent-admin/agent-app
drwxrws---+ agent-admin agent-common  .../upload_files   (ACL group:agent-common:rwx, default 동일)
drwxrws---+ agent-admin agent-core    .../api_keys       (ACL group:agent-core:rwx,   default 동일)
drwxr-s---  agent-admin agent-core    .../bin
drwxrws---+ agent-admin agent-core    /var/log/agent-app (ACL group:agent-core:rwx,   default 동일)
/home/agent-admin                     (ACL group:agent-common:--x  ← 통과만 허용)
```

권한 정책이 실제로 지켜지는지 계정별로 확인했습니다.

```text
[agent-test]  upload_files 쓰기: OK
[agent-test]  cat api_keys/t_secret.key → Permission denied
[agent-test]  touch /var/log/agent-app/.probe → Permission denied
[agent-test]  monitor.sh 실행 → Permission denied
[agent-dev]   api_keys 읽기: agent_api_key_test / log dir write: OK
```

설계에서 고려한 점:
- **setgid(`2xxx`)**: 디렉토리 안에 새로 만든 파일이 디렉토리의 그룹을 자동으로 물려받습니다.
- **기본 ACL(`-d`)**: 새로 만든 파일에도 그룹 rwx 권한이 자동으로 붙습니다.
- **홈 디렉토리 통과 권한**: Ubuntu 22.04는 홈 디렉토리를 `750`으로 만들어서 dev와 test가 `$AGENT_HOME`까지 들어갈 수 없습니다. 그래서 `/home/agent-admin`에 `agent-common`의 **x(통과)만** 허용했습니다. r(목록 보기)은 주지 않았습니다.

### 3-5. 앱 Boot Sequence 5단계 [OK]와 "Agent READY"

```text
>>> Starting Agent Boot Sequence...
[1/5] Checking User Account               [OK]
   ... Running as service user 'agent-admin' (uid=1000)
[2/5] Verifying Environment Variables     [OK]
   ... All required Envs correct
[3/5] Checking Required Files             [OK]
   ... Verified 'secret.key' with correct key string.
[4/5] Checking Port Availability          [OK]
   ... Port 15034 is available.
[5/5] Verifying Log Permission            [OK]
   ... Log directory is writable: /var/log/agent-app
------------------------------------------------------------
All Boot Checks Passed!
Agent READY

$ sudo ss -tulnp | grep ':15034'
tcp LISTEN 0 1 0.0.0.0:15034 0.0.0.0:* users:(("agent-app-linux",pid=7692,fd=4))
```

환경 변수(`sudo -iu agent-admin env | grep ^AGENT_`):

```text
AGENT_HOME=/home/agent-admin/agent-app
AGENT_KEY_PATH=/home/agent-admin/agent-app/api_keys
AGENT_LOG_DIR=/var/log/agent-app
AGENT_PORT=15034
AGENT_UPLOAD_DIR=/home/agent-admin/agent-app/upload_files
```

### 3-6. monitor.sh 실행 결과

정상일 때(종료 코드 0):

```text
-rwxr-x--- 1 agent-dev agent-core 6485 /home/agent-admin/agent-app/bin/monitor.sh

====== SYSTEM MONITOR RESULT ======

[HEALTH CHECK]
Checking process 'agent-app-linux'... [OK] (PID: 7690)
Checking port 15034... [OK]

[FIREWALL CHECK]
UFW status... [OK] active

[RESOURCE MONITORING]
CPU Usage : 5.0%
MEM Usage : 21.3%
DISK Used : 22%

[WARNING] MEM threshold exceeded (21.3% > 10%)

[INFO] Log appended: /var/log/agent-app/monitor.log
```

방화벽을 껐을 때(`ufw disable`): 경고만 출력하고 계속 진행해서 종료 코드는 0입니다.

```text
[WARNING] UFW is not active
[WARNING] MEM threshold exceeded (20.7% > 10%)
[INFO] Log appended: /var/log/agent-app/monitor.log
exit=0
```

앱을 멈췄을 때: Health Check에 실패해 종료 코드 1로 끝나고, 로그는 기록하지 않습니다.

```text
[HEALTH CHECK]
[ERROR] Checking process 'agent-app-linux'... [FAIL]
exit=1
```

프로세스는 살아 있는데 포트가 닫혀 있을 때도 종료 코드 1입니다. 앱을 멈추고, 이름만 같고 포트는 열지 않는 가짜 프로세스(`agent-app-linux-fake`)를 띄워서 재현했습니다.

```text
   9169 agent-admin ./agent-app-linux-fake 30
(15034 LISTEN 없음)
[HEALTH CHECK]
Checking process 'agent-app-linux'... [OK] (PID: 9169)
[ERROR] Checking port 15034... [FAIL]
exit=1
```

### 3-7. /var/log/agent-app/monitor.log 누적 기록 (최근 라인)

```text
[2026-11-27 18:48:01] PID:7690 CPU:2.9% MEM:20.9% DISK_USED:22%
[2026-11-27 18:48:11] PID:7690 CPU:0.0% MEM:21.2% DISK_USED:22%
[2026-11-27 18:49:02] PID:7690 CPU:1.7% MEM:21.1% DISK_USED:22%
[2026-11-27 18:49:37] PID:7690 CPU:5.0% MEM:21.3% DISK_USED:22%
[2026-11-27 18:50:01] PID:7690 CPU:1.2% MEM:21.8% DISK_USED:22%
```

### 3-8. crontab 매분 실행 등록과 자동 실행 확인

```text
$ sudo crontab -u agent-admin -l
* * * * * /home/agent-admin/agent-app/bin/monitor.sh >> /var/log/agent-app/monitor-cron.out 2>&1

$ wc -l < monitor.log  → 9
(70초 대기)
$ wc -l < monitor.log  → 10
[2026-11-27 18:50:01] PID:7690 CPU:1.2% MEM:21.8% DISK_USED:22%   ← cron이 hh:mm:01에 자동 기록
```

로그는 두 파일로 나눴습니다.
- **`monitor.log`**: 지정 포맷의 한 줄 데이터만 기록합니다.
- **`monitor-cron.out`**: 콘솔 출력과 오류(stderr)를 받아 둡니다. cron 실행이 실패했을 때 원인을 찾는 용도입니다.

### 3-9. 로그 용량 관리 (10MB, 10개)

monitor.sh 안의 `rotate_logs_if_needed()`가 로그를 쓰기 직전에 크기를 확인합니다. 10MB(10,485,760B) 이상이면 다음 순서로 회전합니다.

1. 가장 오래된 `monitor.log.9`를 삭제합니다.
2. `.8 → .9`, …, `.1 → .2` 순서로 번호를 하나씩 올립니다.
3. `monitor.log`를 `monitor.log.1`로 옮깁니다.
4. 빈 `monitor.log`를 새로 만들고 이어서 기록합니다.

그래서 파일은 현재 파일 1개와 백업 9개를 합쳐 항상 최대 10개, 각 10MB 이하입니다.

임계값을 200B로 낮추고 40번 기록해 동작을 확인했습니다(`MAX_LOG_SIZE_BYTES=200`).

```text
monitor.log  monitor.log.1 … monitor.log.9
files=10
```

logrotate 대신 스크립트로 구현한 이유: logrotate는 보통 하루 한 번 cron으로 돌기 때문에 `size 10M` 조건도 하루에 한 번만 검사합니다. 기록할 때마다 확인하는 쪽이 "10MB 초과 금지"를 더 정확하게 지킵니다.

## 4. 소스코드

- `bin/monitor.sh`: 시스템 상태 수집과 로깅 (이 미션의 핵심 산출물)
- `scripts/setup_agent_environment.sh`: 환경 구성을 재현하는 스크립트
- `scripts/collect_evidence.sh`: 증거 출력 수집 스크립트

`bin/report.sh`는 보너스 과제용으로 예전에 만든 초안입니다. 이번 수행 범위에 포함하지 않았고, 설치하거나 검증하지 않았습니다.

### monitor.sh 구현 요약

| 항목 | 방법 | 선택 이유 |
| --- | --- | --- |
| 프로세스 | `pgrep -o -f "^([^ ]*/)?agent-app-linux"` | 명령줄의 첫 단어(실행 파일)만 매칭합니다. 그래서 `grep agent-app-linux` 같은 다른 명령을 앱으로 잘못 잡지 않습니다(실제로 겪은 오탐을 수정). `-o`는 PyInstaller가 띄우는 부모/자식 2개 중 부모 1개만 고릅니다 |
| 포트 | `ss -tuln`에서 `:15034`, tcp, LISTEN 조건으로 찾음. `ss`가 없으면 `netstat` | `ss`는 커널 정보를 직접 읽어 빠르고 Ubuntu에 기본 설치되어 있습니다. root가 아니어도 LISTEN 여부는 볼 수 있습니다 |
| 방화벽 | root면 `ufw status`, 일반 계정이면 `/etc/ufw/ufw.conf`의 `ENABLED=yes` | `ufw status`는 root 전용이라 cron(agent-admin)에서는 항상 실패합니다 |
| CPU | `/proc/stat`를 0.2초 간격으로 두 번 읽어 `(전체 증가량 - idle 증가량) / 전체 증가량` 계산 | `/proc/stat`는 부팅 후 누적값이라 한 번만 읽으면 평균이 됩니다. 두 번 읽어 그 사이의 차이를 써야 현재 사용률이 나옵니다 |
| MEM | `free`의 `used / total × 100` | 표준 도구이고 출력 형식이 고정되어 있습니다 |
| DISK | `df -P /`의 5번째 열(Use%)에서 `%`를 제거 | `-P`(POSIX 형식)는 장치 이름이 길어도 한 줄로 출력해 파싱이 안정적입니다 |
| 임계값 비교 | `awk`로 소수점 비교 | bash의 `[ -gt ]`는 정수만 비교할 수 있습니다 |
| 로그 | `printf ... >> monitor.log` | `>>`는 덧붙이기, `>`는 덮어쓰기입니다 |
| cron 대비 | 스크립트 첫 부분에서 `PATH`를 고정 | cron의 PATH는 `/usr/bin:/bin`뿐이라 `/usr/sbin`에 있는 `ufw`를 찾지 못합니다 |

로그 포맷을 `[YYYY-MM-DD HH:MM:SS] PID:.. CPU:..% MEM:..% DISK_USED:..%` 한 줄로 고정한 이유: 한 줄이 측정 한 번이고 항목 순서가 항상 같아서 `grep`, `awk`로 바로 집계할 수 있습니다. 앞쪽의 시각이 정렬 가능한 형식이라 시간 구간을 잘라 보기도 쉽습니다.

## 5. 평가 항목 대응 설명

**권한 정책 (소유자 agent-dev, 실행자 agent-admin)**
monitor.sh는 `agent-dev:agent-core 750`입니다.
- 소유자 dev만 수정할 수 있습니다(rwx).
- agent-core 그룹인 admin은 읽고 실행만 할 수 있습니다(r-x).
- test를 포함한 나머지는 접근할 수 없습니다.

그래서 cron을 돌리는 admin은 스크립트를 실행만 하고 고칠 수 없습니다. 작성자와 실행자의 권한이 분리됩니다.

**SSH 보안 (위협 모델)**
인터넷의 자동 스캐너는 대부분 22번 포트와 root 계정을 대상으로 무차별 대입 공격을 합니다.
- **포트 변경**: 자동화된 공격 대부분을 걸러 내고 로그의 잡음도 줄여 줍니다. 다만 포트 스캔을 하면 찾을 수 있으므로 보조 수단입니다.
- **Root 차단**: 공격자가 알아야 할 정보가 "비밀번호" 하나에서 "계정 이름 + 비밀번호" 두 가지로 늘어납니다. 뚫리더라도 시작 권한이 일반 계정이라 피해 범위가 줄고, 누가 sudo를 썼는지 기록이 남습니다.

**최소 권한 원칙**
- api_keys(비밀)와 로그(운영 정보가 들어 있고 위조되면 안 됨)는 운영과 개발을 맡은 agent-core만 접근할 수 있습니다.
- QA인 agent-test는 업로드 공유 폴더만 쓸 수 있습니다.

계정 하나가 탈취되어도 피해 범위가 그 계정의 역할 안으로 제한됩니다.

**경고와 종료를 분리한 이유**
- **즉시 종료(exit 1)**: 프로세스나 포트가 죽은 것은 서비스 장애입니다. 이때 자원 수치를 기록하는 것은 의미가 없고, 종료 코드로 상위 시스템(알림, 재시작)에 신호를 보냅니다.
- **경고만 출력**: 방화벽 꺼짐이나 임계값 초과는 서비스는 살아 있는 "주의" 상태입니다. 이때 멈추면 정작 필요한 수치가 기록되지 않아 추세를 볼 수 없습니다.

**`>`와 `>>`의 차이**
`>`는 파일을 비우고 새로 씁니다. `>>`는 파일 끝에 이어서 씁니다. cron이 매분 실행할 때 `>`를 쓰면 마지막 한 줄만 남아 이력을 추적할 수 없습니다.

**웹 서버(Nginx)로 대상이 바뀐다면**
바꿀 것은 네 가지입니다. 모두 스크립트 상단 변수나 환경 변수로 빼 두었습니다.
- 프로세스 패턴: `nginx: master`
- 포트: 80/443
- 로그: access.log/error.log의 5xx 비율도 같이 볼 수 있음
- 임계값: 워커 수나 트래픽에 맞게 조정

**프로세스는 살아 있는데 포트가 닫혀 있다면**
다음 순서로 확인합니다.
1. 앱 로그(`agent_app.log`)에서 부팅 실패, bind 오류, 크래시 여부
2. `ss -tlnp`로 다른 프로세스가 포트를 차지했는지, 다른 포트나 127.0.0.1에만 바인딩했는지
3. 환경 변수(AGENT_PORT) 값
4. 앱이 아직 초기화 중인지 (잠시 후 다시 확인)
5. 외부에서만 안 되는 경우라면 방화벽 규칙

**로그 급증으로 디스크가 찰 위험이 있다면**
- **단기**: `df -h`와 `du -sh /var/log/*`로 원인 파일을 찾습니다. `truncate -s 0`으로 비우거나 압축하고, 로그 레벨을 낮춥니다. 실행 중인 프로세스가 연 파일을 `rm`으로 지우면 디스크 공간이 반환되지 않으니 주의합니다.
- **중기**: 크기와 시간 기준 로테이션 및 보존 정책, 디스크 임계값 경고(이미 80% 경고 구현), 로그를 전용 파티션이나 중앙 로그 시스템으로 분리합니다.
