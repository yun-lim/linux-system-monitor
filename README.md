# Linux 시스템 관제 자동화 (monitor.sh)

이 저장소는 Ubuntu 22.04 서버를 운영자처럼 직접 구성한 과제 결과물입니다.

- 기본 보안: SSH 포트 20022, Root 원격 접속 차단, UFW 방화벽
- 역할별 계정/그룹과 권한(ACL)
- 제공 앱 실행 환경
- Bash 관제 스크립트(`monitor.sh`)와 cron 매분 실행

모든 설정은 스크립트로 다시 만들 수 있습니다. 실제 Ubuntu 22.04에서 실행한 출력은 [`docs/evidence-output.txt`](docs/evidence-output.txt)에 그대로 남겨 두었습니다.

## 구성

| 경로 | 내용 |
| --- | --- |
| [`bin/monitor.sh`](bin/monitor.sh) | 프로세스/포트 Health Check(실패 시 exit 1), 방화벽·CPU·MEM·DISK 점검(경고만 출력), 로그 누적, 10MB/10개 로그 로테이션 |
| [`scripts/setup_agent_environment.sh`](scripts/setup_agent_environment.sh) | SSH, UFW, 계정/그룹, 디렉토리·ACL, 환경 변수, 키 파일, cron을 한 번에 적용 (여러 번 실행해도 결과 동일) |
| [`scripts/collect_evidence.sh`](scripts/collect_evidence.sh) | 확인 명령을 실행해 결과를 `docs/evidence-output.txt`에 저장 |
| [`docs/REQUIREMENTS_REPORT.md`](docs/REQUIREMENTS_REPORT.md) | 요구사항 수행 내역서 (증거 자료와 설계 설명) |

## 사용법

```bash
# 1) 제공 앱(agent-app.zip)을 agent-app/ 에 압축 해제
sudo ./scripts/setup_agent_environment.sh

# 2) 일반 계정으로 앱 실행 (로그인 셸이라 /etc/profile.d 환경 변수가 적용됨)
sudo -iu agent-admin
cd $AGENT_HOME && ./agent-app-linux-arm64      # x86 환경이면 agent-app-linux-x86

# 3) 수동 점검 / 증거 수집
sudo -iu agent-admin /home/agent-admin/agent-app/bin/monitor.sh
sudo ./scripts/collect_evidence.sh docs/evidence-output.txt
```

---

# 평가표 기준 설명

평가 항목을 원문 그대로 인용하고, 그 아래에 설명을 이어서 적었습니다.

## 평가 그룹 1 — 결과물/구현 확인

> SSH 포트가 20022로 변경되었고, Root 원격 접속이 차단되었는가?

SSH 설정은 `setup_agent_environment.sh`의 [`configure_ssh()`](scripts/setup_agent_environment.sh#L32)가 처리합니다.
- `/etc/ssh/sshd_config`의 `Port`를 20022로, `PermitRootLogin`을 `no`로 바꿉니다.
- 재시작 전에 `sshd -t`로 문법을 검사합니다. 설정에 오타가 있으면 재시작한 순간 접속이 끊길 수 있기 때문입니다.

확인할 때는 설정 파일이 아니라 `sshd -T`로 봅니다. 이 명령은 sshd가 실제로 적용 중인 최종 값을 보여 줍니다. 결과는 `port 20022`, `permitrootlogin no`입니다.

`ss -tulnp | grep sshd`로 보면 sshd는 20022에서만 LISTEN하고 22번은 열려 있지 않습니다. root로 접속을 시도하면 `Permission denied`가 나오는 것도 확인했습니다.

> 방화벽이 활성화되어 있고(택1: UFW 또는 firewalld), 20022/tcp와 15034/tcp만 허용되는가?

방화벽은 Ubuntu에 기본으로 들어 있는 UFW를 골랐습니다.

[`configure_firewall()`](scripts/setup_agent_environment.sh#L52)의 순서는 이렇습니다.
1. 기존 규칙을 초기화합니다.
2. 들어오는 연결은 기본 거부(`default deny incoming`)로 둡니다.
3. 20022/tcp와 15034/tcp만 `allow`로 열고 활성화합니다.

"전부 막아 두고 필요한 것만 연다"는 화이트리스트 방식이라, 규칙에 없는 포트는 자동으로 차단됩니다.

`sudo ufw status verbose`로 보면 `Status: active`, `Default: deny (incoming)`이고 허용 규칙은 두 포트뿐입니다. IPv4와 v6가 각각 하나씩 표시됩니다.

> agent-admin/dev/test 계정과 agent-common/core 그룹이 요구사항대로 구성되어 있는가?

그룹은 두 개를 만들었습니다.
- **agent-common**: 셋 모두가 속하는 협업용 그룹입니다.
- **agent-core**: 운영과 개발을 맡은 admin, dev만 속하는 핵심 그룹입니다.

그래서 `id agent-test`를 보면 agent-common만 있고, admin과 dev는 두 그룹 모두에 들어 있습니다.

디렉토리 권한은 이렇게 나눴습니다.
- **`upload_files`**: 그룹 agent-common, `2770` + ACL
- **`api_keys`와 `/var/log/agent-app`**: 그룹 agent-core, `2770` + ACL

실제 동작도 확인했습니다. agent-test는 업로드 폴더에는 쓸 수 있지만, 키 파일 읽기와 로그 폴더 쓰기는 `Permission denied`가 납니다.

> 앱이 Boot Sequence 5단계 [OK]를 통과하고 “Agent READY”가 출력되는가?

앱은 root가 아닌 agent-admin으로 실행합니다. 환경 변수는 `/etc/profile.d/agent-app.sh`에 고정해 두었고, `sudo -iu agent-admin`처럼 로그인 셸로 들어가면 자동으로 적용됩니다.

실행하면 5단계가 모두 `[OK]`로 나온 뒤 `Agent READY`가 출력됩니다. `ss`로 보면 `0.0.0.0:15034`가 LISTEN 상태입니다.

실행하면서 앱이 미션 문서와 다르게 동작한다는 것을 알게 되어 다음처럼 맞췄습니다.

| 미션 문서 | 실제 앱의 동작 | 대응 |
| --- | --- | --- |
| `AGENT_KEY_PATH`는 키 파일 경로 | 파일 경로를 주면 `Key Path Mismatch` 오류 | `api_keys` 디렉토리 경로를 지정 |
| 키 파일명 `t_secret.key` | `secret.key`라는 이름을 찾음 | `t_secret.key`를 원본으로 두고 `secret.key`는 그 파일을 가리키는 심볼릭 링크로 연결 |

> monitor.sh가 프로세스/포트 상태를 점검하고, 비정상 상태에서 exit 1로 종료되는가?

monitor.sh는 가장 먼저 Health Check를 합니다.
- 앱 프로세스가 없으면 그 자리에서 [`exit 1`](bin/monitor.sh#L174)로 끝납니다.
- 프로세스는 있는데 15034 포트가 LISTEN이 아니어도 [`exit 1`](bin/monitor.sh#L182)입니다.

세 가지 경우를 직접 확인했습니다.
- **앱을 멈췄을 때**: `Checking process ... [FAIL]`이 나오고 종료 코드는 1입니다.
- **이름만 같고 포트는 열지 않는 가짜 프로세스를 띄웠을 때**: 프로세스는 `[OK]`인데 `Checking port 15034... [FAIL]`이 나오고 종료 코드는 1입니다.
- **정상일 때**: 종료 코드는 0입니다.

> /var/log/agent-app/monitor.log가 지정 포맷으로 누적 기록되는가?

점검이 끝나면 [`printf ... >> "$LOG_FILE"`](bin/monitor.sh#L216)로 한 줄을 덧붙입니다. 한 줄은 다음과 같습니다.

```text
[2026-11-27 18:50:01] PID:7690 CPU:1.2% MEM:21.8% DISK_USED:22%
```

`>>`를 썼기 때문에 이전 기록이 지워지지 않고 시간 순서대로 쌓입니다. Health Check에 실패하면 로그를 쓰기 전에 종료하므로, 이 파일에는 "서비스가 살아 있을 때의 자원 수치"만 남습니다.

> cron 매분 실행으로 monitor.log가 자동 증가하는가?

cron은 agent-admin 계정의 crontab에 `* * * * *`로 등록했습니다.

```text
* * * * * /home/agent-admin/agent-app/bin/monitor.sh >> /var/log/agent-app/monitor-cron.out 2>&1
```

`monitor.log` 줄 수를 세고 70초 기다렸다가 다시 세면 9줄에서 10줄로 늘어 있습니다. 새로 생긴 줄의 시각이 `18:50:01`처럼 매분 1초 무렵이라, 사람이 아니라 cron이 남긴 기록임을 알 수 있습니다.

로그는 두 파일로 나눴습니다.
- **`monitor.log`**: 데이터 한 줄씩만 기록합니다.
- **`monitor-cron.out`**: 콘솔 출력과 에러를 받습니다. cron에서 스크립트가 실패하면 원인이 여기에 남습니다.

> monitor.log 용량 관리(10MB/10개)가 설정되어 있고 동작을 설명할 수 있는가?

용량 관리는 monitor.sh 안의 [`rotate_logs_if_needed()`](bin/monitor.sh#L35)가 맡습니다. 로그를 쓰기 직전에 파일 크기를 보고, 10MB(10,485,760바이트) 이상이면 다음 순서로 회전합니다.

1. 가장 오래된 `monitor.log.9`를 지웁니다.
2. `.8`은 `.9`로, …, `.1`은 `.2`로 번호를 하나씩 올립니다.
3. 현재 파일을 `.1`로 옮기고 빈 `monitor.log`를 새로 만듭니다.

그래서 파일은 현재 파일 1개와 백업 9개, 합쳐서 항상 최대 10개이고 각각 10MB를 넘지 않습니다.

10MB를 실제로 채우기는 어려워서, 임계값을 200바이트로 낮춰(`MAX_LOG_SIZE_BYTES=200`) 40번 기록해 봤습니다. `monitor.log`부터 `monitor.log.9`까지 정확히 10개만 남았습니다.

## 평가 그룹 2 — 구현 방법 설명

> monitor.sh에서 프로세스 식별(pgrep/ps 등)과 포트 확인(ss/netstat 등)에 사용한 명령과 선택 이유를 설명할 수 있는가?

**프로세스 확인** ([`find_app_pid()`](bin/monitor.sh#L59))

`pgrep`을 썼습니다. `ps | grep`과 달리 grep 자기 자신이 결과에 섞이지 않고, PID만 바로 돌려줍니다.

다만 제공된 앱이 `agent_app.py`가 아니라 PyInstaller로 만든 실행 파일(`agent-app-linux-arm64`)이었습니다. 그래서 패턴을 `agent-app-linux`로 잡았습니다.

처음에는 `pgrep -f agent-app-linux`로 명령줄 전체를 검사했습니다. 그런데 앱이 꺼져 있을 때도, 그 문자열이 들어간 다른 셸 명령을 앱으로 잘못 잡는 오탐이 실제로 나왔습니다. 그래서 다음처럼 바꿨습니다.

```bash
pgrep -o -f "^([^ ]*/)?${APP_PATTERN}"
```

- `^`: 명령줄의 첫 단어, 즉 실행 파일 이름이 패턴으로 시작할 때만 인정합니다.
- `-o`: PyInstaller가 부모와 자식 프로세스 두 개를 띄우므로, 가장 오래된 부모 하나만 고릅니다.

**포트 확인** ([`check_port_listening()`](bin/monitor.sh#L66))

`ss -tuln`을 썼습니다. `netstat`은 net-tools를 따로 설치해야 하는 오래된 도구이고, `ss`는 Ubuntu에 기본으로 있으면서 커널 정보를 직접 읽어 빠릅니다. 혹시 `ss`가 없는 환경을 대비해 netstat을 대체 경로로 남겨 두었습니다.

판단 조건은 tcp이면서 LISTEN이고 `:15034`인 줄이 있는지입니다. LISTEN 여부만 보면 되므로 프로세스 정보(`-p`)는 넣지 않았습니다. `-p`는 root가 아니면 다른 계정 프로세스를 보지 못하기 때문입니다.

> CPU/MEM/DISK 값을 어떤 방식으로 추출/파싱했고, 로그 포맷을 왜 그 형태로 고정했는지 설명할 수 있는가?

**CPU** ([`cpu_usage_percent()`](bin/monitor.sh#L110))

`/proc/stat`을 0.2초 간격으로 두 번 읽습니다. 그 사이에 늘어난 전체 시간과 idle 시간으로 `(전체 - idle) / 전체 × 100`을 계산합니다. `/proc/stat`은 부팅 이후 누적값이라, 한 번만 읽으면 "부팅 후 평균"이 나오고 지금의 사용률이 아닙니다.

**MEM** ([`mem_usage_percent()`](bin/monitor.sh#L141))

`free` 출력의 `Mem:` 줄에서 `used / total × 100`을 awk로 계산합니다.

**DISK** ([`disk_used_percent()`](bin/monitor.sh#L162))

`df -P /`의 두 번째 줄, 다섯 번째 칸(Use%)에서 `%`를 떼어 냅니다. `-P`는 장치 이름이 길어도 줄바꿈 없이 한 줄로 출력하게 해서 칸 위치가 흔들리지 않습니다.

**임계값 비교**

bash의 `-gt`는 정수만 비교할 수 있어서 `21.3 > 10` 같은 소수 비교는 awk로 처리했습니다([`compare_gt()`](bin/monitor.sh#L31)).

**로그 포맷 고정**

`[시각] PID:.. CPU:..% MEM:..% DISK_USED:..%`를 한 줄로 고정한 이유는 기계가 읽기 쉽게 하기 위해서입니다.
- 한 줄이 측정 한 번이고 항목 순서가 항상 같아서, `grep`, `awk`로 평균·최대값을 바로 뽑을 수 있습니다.
- 맨 앞 시각이 `YYYY-MM-DD HH:MM:SS` 형식이라 문자열로 정렬해도 시간 순서가 맞습니다. 특정 시간대만 잘라 보기도 쉽습니다.
- PID를 같이 남기면 중간에 앱이 재시작됐는지(PID가 바뀌었는지)도 로그만 보고 알 수 있습니다.

> 소유자(agent-dev)와 실행자(agent-admin, cron) 권한 정책을 어떻게 만족시켰는지(소유/그룹/권한) 설명할 수 있는가?

monitor.sh는 `install -o agent-dev -g agent-core -m 750`으로 배치했습니다([코드](scripts/setup_agent_environment.sh#L110)). 그 결과는 `-rwxr-x--- agent-dev agent-core`입니다.
- **소유자 agent-dev (rwx)**: 수정하고 실행할 수 있습니다.
- **그룹 agent-core (r-x)**: agent-admin이 여기 속해 있어서 읽고 실행할 수 있지만 수정할 수는 없습니다.
- **그 외 (---)**: agent-test는 실행도 못 합니다. 실제로 `Permission denied`가 나옵니다.

그래서 cron을 돌리는 admin은 스크립트를 실행만 하고 내용을 바꿀 수 없습니다. 작성자와 실행자의 책임이 분리됩니다.

중간 경로 권한도 맞췄습니다. Ubuntu 22.04는 홈 디렉토리를 `750`으로 만들어서 dev가 `/home/agent-admin` 안으로 들어갈 수 없습니다. 그래서 ACL로 agent-common에 **통과(x) 권한만** 주었습니다([코드](scripts/setup_agent_environment.sh#L84)). 목록 보기(r)는 주지 않았으므로 홈 디렉토리 안에 무엇이 있는지는 볼 수 없습니다.

로그 디렉토리는 `2770`(setgid)과 기본 ACL을 함께 걸었습니다([코드](scripts/setup_agent_environment.sh#L93)). 그래서 cron이 새로 만든 로그 파일도 자동으로 agent-core 그룹이 되고 그룹 쓰기 권한을 갖습니다.

> 용량 기반 로그 관리(10MB/10개)를 어떤 방식(logrotate/스크립트)으로 구현했는지 설명할 수 있는가?

logrotate 대신 스크립트로 직접 구현했습니다.

logrotate는 보통 하루 한 번 cron으로 실행됩니다. 그래서 `size 10M`을 걸어도 크기 검사가 하루에 한 번뿐이라, 그 사이에 로그가 급증하면 10MB를 크게 넘을 수 있습니다. monitor.sh는 기록할 때마다 크기를 확인하므로 "10MB를 넘기지 않는다"는 조건을 매분 지킵니다.

크기와 개수는 스크립트 상단 변수 [`MAX_LOG_SIZE_BYTES`, `MAX_LOG_FILES`](bin/monitor.sh#L16)로 빼 두었습니다. 환경 변수로 덮어쓸 수 있어서, 위에서 설명한 200바이트 테스트도 코드를 고치지 않고 했습니다.

## 평가 그룹 3 — 개념 이해

> SSH 포트 변경과 Root 접속 차단이 왜 보안에 효과적인지 위협 모델 관점에서 설명할 수 있는가?

인터넷에 공개된 서버를 가장 많이 두드리는 것은 특정 대상을 노린 공격자가 아닙니다. 22번 포트에 root 계정으로 비밀번호를 대입해 보는 자동화 봇입니다.

**포트 변경**

봇 대부분은 22번만 노리므로 이런 대량 공격을 대부분 피할 수 있습니다. 인증 실패 로그도 줄어서, 진짜 의심스러운 시도가 잡음에 묻히지 않습니다. 다만 포트 스캔을 하면 결국 찾을 수 있으므로, 이것만으로는 부족하고 보조 수단으로 봐야 합니다.

**Root 차단**

이쪽이 더 본질적인 방어입니다.
- root는 모든 리눅스에 있는 이름이라 공격자는 비밀번호만 맞히면 됩니다. 차단하면 계정 이름까지 알아내야 합니다.
- 일반 계정이 뚫려도 시작 권한이 제한되어 있습니다.
- 관리 작업은 sudo를 거치므로 누가 어떤 명령을 실행했는지 기록이 남습니다.

> api_keys와 로그 디렉토리를 agent-core로 제한한 이유를 “최소 권한 원칙”으로 설명할 수 있는가?

최소 권한 원칙은 "일에 필요한 만큼만 권한을 준다"는 것입니다.
- **api_keys**: 외부 서비스에 접근하는 비밀이라 새어 나가면 바로 사고입니다.
- **로그**: 서버 운영 정보가 들어 있고, 위조되거나 지워지면 장애 원인을 추적할 수 없습니다.

두 가지를 실제로 다루는 사람은 운영(admin)과 개발(dev)뿐입니다. QA인 test는 업로드 파일을 주고받기만 하면 되므로 업로드 공유 폴더만 열어 주었습니다.

이렇게 나눠 두면 test 계정이 탈취되어도 키와 로그에는 손을 댈 수 없어서 피해가 그 계정의 역할 안에 머뭅니다. 실제로 agent-test로 키 파일을 읽으려 하면 `Permission denied`가 나옵니다.

> “경고는 출력하되 종료하지 않는 항목”(방화벽 비활성/임계치 초과)을 분리한 운영상의 이유를 설명할 수 있는가?

두 종류는 "지금 서비스가 살아 있는가"로 나뉩니다.

**바로 종료하는 경우: 프로세스나 포트가 죽었을 때**

서비스가 멈춘 장애입니다. 이때 CPU나 메모리 수치를 남겨도 의미가 없습니다. 대신 종료 코드 1로 상위 시스템(알림, 자동 재시작)에 "장애"라는 신호를 분명하게 줍니다.

**경고만 하고 계속하는 경우: 방화벽 꺼짐, 임계치 초과**

서비스는 정상적으로 돌고 있는 "주의" 상태입니다. 여기서 스크립트가 멈추면 정작 그때의 수치가 기록되지 않아, 나중에 "언제부터 메모리가 올라갔는지" 같은 추세를 볼 수 없게 됩니다.

실제로 `ufw disable` 상태에서 실행하면 `[WARNING] UFW is not active`가 나오지만, 로그는 정상적으로 기록되고 종료 코드는 0입니다.

> 리다이렉션 기호 `>` 와 `>>` 차이를 설명하고, 로그 누적에 `>>`가 필요한 이유를 설명할 수 있는가?

- **`>`**: 파일을 비운 뒤 새로 씁니다.
- **`>>`**: 기존 내용 끝에 이어 씁니다.

monitor.sh는 cron으로 매분 새로 실행됩니다. `>`를 쓰면 실행할 때마다 파일이 지워져 마지막 한 줄만 남습니다. 그러면 "몇 시부터 이상했는지" 같은 이력을 추적할 수 없습니다. 로그는 시간이 쌓여야 의미가 있으므로 `>>`를 씁니다.

반대로 로테이션 후 새 파일을 비울 때는 일부러 `: > "$LOG_FILE"`처럼 `>`를 썼습니다. 비우려는 의도가 있을 때만 `>`를 씁니다.

## 평가 그룹 4 — 응용·확장

> 모니터링 대상이 웹 서버(Nginx 등)로 바뀐다면, monitor.sh에서 바꿔야 할 핵심 포인트(프로세스/포트/로그/임계값)를 설명할 수 있는가?

바꿔야 할 값은 대부분 스크립트 상단 변수나 환경 변수로 빼 두었습니다. 그래서 핵심 로직은 그대로 두고 값만 바꾸면 됩니다.

| 항목 | 바꿀 내용 |
| --- | --- |
| 프로세스 | `APP_PATTERN`을 `nginx: master`로. Nginx는 master 1개와 worker 여러 개가 뜨므로, master가 살아 있는지 확인하고 worker 수도 같이 보면 좋습니다 |
| 포트 | `APP_PORT`를 80/443으로. 포트가 둘이므로 둘 다 확인하도록 반복문으로 바꿉니다 |
| 로그 | 지금처럼 자원 수치를 남기는 것에 더해, `access.log`의 5xx 응답 비율이나 `error.log`의 새 에러를 함께 보면 "떠 있지만 응답이 이상한" 상태를 잡을 수 있습니다 |
| 임계값 | 웹 서버는 트래픽에 따라 CPU가 정상적으로 오르내리므로 서버 사양과 평소 트래픽에 맞게 다시 정합니다 |

마지막으로 `curl -s -o /dev/null -w '%{http_code}' localhost`로 실제 HTTP 응답 코드를 확인하는 단계를 추가하면 가장 확실합니다.

> “프로세스는 살아있는데 포트가 안 열리는 상황”을 발견했다면, 원인 후보와 확인 순서를 설명할 수 있는가?

이번 과제에서 가짜 프로세스로 재현해 본 상황입니다. 가까운 원인부터 차례로 확인합니다.

1. **앱 로그** (`/var/log/agent-app/agent_app.log`, 앱 콘솔 출력): 부팅 단계에서 실패했는지, bind 에러가 났는지 봅니다. 이 앱도 환경 변수가 틀리면 프로세스는 잠깐 있지만 포트를 열지 않고 실패합니다.
2. **`ss -tlnp`**: 다른 프로세스가 이미 15034를 차지했는지, 앱이 다른 포트나 `127.0.0.1`에만 바인딩했는지 확인합니다.
3. **환경 변수와 설정**: `AGENT_PORT` 값이 맞는지 봅니다.
4. **초기화 중인지**: 앱이 아직 시작하는 중일 수 있으니 잠시 후 다시 확인합니다.
5. **방화벽 규칙**: 서버 안에서는 열려 있는데 외부에서만 안 된다면 방화벽 문제입니다.

> 로그가 급증해 디스크가 가득 찰 위험이 있다면, 운영자가 취할 대응(단기/중기)을 설명할 수 있는가?

**단기: 당장 디스크를 비우기**
1. `df -h`로 어느 파티션이 찼는지 봅니다.
2. `du -sh /var/log/*`로 범인 파일을 찾습니다.
3. 오래된 로그를 압축하거나 `truncate -s 0`으로 비웁니다.

주의할 점은 실행 중인 프로세스가 열고 있는 로그를 `rm`으로 지우면 안 된다는 것입니다. 프로세스가 파일을 계속 잡고 있어서 디스크 공간이 반환되지 않습니다. 로그가 급증한 원인(디버그 레벨, 반복 에러)도 함께 확인해 줄입니다.

**중기: 다시 차지 않도록 구조를 바꾸기**
- 이번에 구현한 크기 기반 로테이션처럼 보존 정책을 모든 로그에 적용합니다. 시간 기준으로 압축하고 삭제하는 정책도 추가합니다.
- monitor.sh의 `DISK_USED > 80%` 경고처럼 가득 차기 전에 알림을 받게 합니다.
- 로그를 별도 파티션이나 중앙 로그 시스템으로 분리합니다. 그러면 로그가 넘쳐도 서비스 디스크는 영향을 받지 않습니다.

---

`bin/report.sh`는 보너스 과제용 초안이며, 이번 수행 범위에 포함하지 않았습니다.
