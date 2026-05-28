# 시스템 관제 자동화 스크립트 개발 PLAN

본 문서는 `MISSION.md` 요구사항을 수행하기 위한 제출용 실행 계획서이다. 목표는 Ubuntu 22.04 LTS 또는 동등한 Linux 환경에서 SSH 보안, 방화벽, 계정/그룹/권한, 애플리케이션 실행 환경, 시스템 관제 자동화 스크립트, cron 자동 실행, 로그 보존 정책을 순서대로 구성하고 증거 자료를 남기는 것이다.

기본 선택 사항은 다음과 같다.

- 방화벽 도구: UFW
- `AGENT_HOME`: `/home/agent-admin/agent-app`
- 앱 실행 계정: `agent-admin`
- `monitor.sh` 작성자/소유자: `agent-dev`
- 로그 디렉토리: `/var/log/agent-app`
- 애플리케이션 포트: `15034`
- SSH 포트: `20022`

---

## 1. 미션 목표 및 최종 산출물

### 목표

- SSH 기본 포트를 변경하고 Root 원격 접속을 차단한다.
- UFW로 필요한 인바운드 포트만 허용한다.
- 역할 기반 계정/그룹과 권한/ACL로 공유 영역과 보안 영역을 분리한다.
- 제공 애플리케이션이 일반 계정에서 정상 부팅되도록 환경 변수를 구성한다.
- Bash 기반 `monitor.sh`로 프로세스, 포트, 방화벽, CPU, 메모리, 디스크 상태를 수집한다.
- `/var/log/agent-app/monitor.log`에 운영 상태를 누적 기록한다.
- `agent-admin` crontab으로 `monitor.sh`를 매분 자동 실행한다.
- 로그 용량 관리 정책을 적용해 `monitor.log`를 최대 10MB, 10개 파일까지 보존한다.

### 최종 제출물

- 요구사항 수행 내역서 1개
  - 보안 설정 내역
  - 방화벽 설정 내역
  - 계정/그룹/권한/ACL 설정 내역
  - 환경 변수 및 앱 실행 내역
  - `monitor.sh` 실행 및 cron 자동 실행 내역
  - 로그 누적 및 보존 정책 확인 내역
- 자동화 스크립트 소스코드
  - `$AGENT_HOME/bin/monitor.sh`
  - 선택 보너스 수행 시 `report.sh` 또는 로그 보존 보조 스크립트

### 필수 증거 자료 체크리스트

- [ ] SSH 포트 `20022` 변경 및 Root 원격 접속 차단 확인
- [ ] UFW 활성화 및 `20022/tcp`, `15034/tcp`만 허용 확인
- [ ] `agent-admin`, `agent-dev`, `agent-test` 계정 생성 확인
- [ ] `agent-common`, `agent-core` 그룹 생성 및 멤버십 확인
- [ ] `$AGENT_HOME`, `upload_files`, `api_keys`, `/var/log/agent-app` 권한 및 ACL 확인
- [ ] 앱 Boot Sequence 5단계 `[OK]` 및 `Agent READY` 출력 확인
- [ ] `monitor.sh` 실행 결과에서 프로세스, 포트, 리소스, 경고 출력 확인
- [ ] `/var/log/agent-app/monitor.log` 최근 라인 누적 확인
- [ ] `agent-admin` crontab 매분 실행 등록 및 1분 후 로그 증가 확인

---

## 2. 1단계: SSH 보안 설정

### 적용 작업

`/etc/ssh/sshd_config`를 백업한 뒤 SSH 포트와 Root 접속 정책을 수정한다.

```bash
sudo cp /etc/ssh/sshd_config /etc/ssh/sshd_config.bak
sudo vi /etc/ssh/sshd_config
```

설정값은 다음과 같이 맞춘다.

```text
Port 20022
PermitRootLogin no
```

설정 변경 후 SSH 서비스를 재시작한다.

```bash
sudo systemctl restart sshd
```

Ubuntu 환경에서 서비스명이 다르면 다음 명령을 사용한다.

```bash
sudo systemctl restart ssh
```

### 증거 수집

```bash
sudo sshd -T | grep -E '^(port|permitrootlogin)'
ss -tulnp | grep ':20022'
```

Root 원격 접속 차단은 테스트 환경에서 다음 방식으로 확인한다.

```bash
ssh root@localhost -p 20022
```

기대 결과는 Root 로그인 거부이다.

---

## 3. 2단계: 방화벽 설정

### 적용 작업

UFW 기본 정책은 인바운드 차단, 아웃바운드 허용으로 구성한다.

```bash
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow 20022/tcp
sudo ufw allow 15034/tcp
sudo ufw enable
```

### 증거 수집

```bash
sudo ufw status verbose
```

확인 기준은 다음과 같다.

- Status가 `active`이다.
- `20022/tcp`가 `ALLOW IN`이다.
- `15034/tcp`가 `ALLOW IN`이다.
- 과제 범위에서 불필요한 인바운드 허용 규칙이 없다.

---

## 4. 3단계: 계정/그룹/권한/ACL 설계

### 적용 작업

계정과 그룹은 다음 구조로 만든다.

| 구분 | 이름 | 목적 |
| --- | --- | --- |
| 계정 | `agent-admin` | 운영/관리, cron 실행자, 앱 실행 계정 |
| 계정 | `agent-dev` | 개발/운영, `monitor.sh` 작성자 |
| 계정 | `agent-test` | QA/테스트 |
| 그룹 | `agent-common` | admin, dev, test 공통 접근 |
| 그룹 | `agent-core` | admin, dev 전용 접근 |

```bash
sudo groupadd agent-common
sudo groupadd agent-core

sudo useradd -m -s /bin/bash -G agent-common,agent-core agent-admin
sudo useradd -m -s /bin/bash -G agent-common,agent-core agent-dev
sudo useradd -m -s /bin/bash -G agent-common agent-test
```

디렉토리 구조를 생성한다.

```bash
sudo mkdir -p /home/agent-admin/agent-app/upload_files
sudo mkdir -p /home/agent-admin/agent-app/api_keys
sudo mkdir -p /home/agent-admin/agent-app/bin
sudo mkdir -p /var/log/agent-app
```

권한 정책은 다음과 같이 적용한다.

| 경로 | 소유자 | 그룹 | 권한 | 정책 |
| --- | --- | --- | --- | --- |
| `/home/agent-admin/agent-app` | `agent-admin` | `agent-common` | `750` | 앱 기준 경로 |
| `$AGENT_HOME/upload_files` | `agent-admin` | `agent-common` | `2770` | 공통 그룹 읽기/쓰기, SGID |
| `$AGENT_HOME/api_keys` | `agent-admin` | `agent-core` | `2770` | core 그룹만 접근 |
| `$AGENT_HOME/bin` | `agent-admin` | `agent-core` | `2750` | 실행 스크립트 보관 |
| `/var/log/agent-app` | `agent-admin` | `agent-core` | `2770` | core 그룹만 로그 쓰기 |

```bash
sudo chown agent-admin:agent-common /home/agent-admin/agent-app
sudo chmod 750 /home/agent-admin/agent-app

sudo chown agent-admin:agent-common /home/agent-admin/agent-app/upload_files
sudo chmod 2770 /home/agent-admin/agent-app/upload_files

sudo chown agent-admin:agent-core /home/agent-admin/agent-app/api_keys
sudo chmod 2770 /home/agent-admin/agent-app/api_keys

sudo chown agent-admin:agent-core /home/agent-admin/agent-app/bin
sudo chmod 2750 /home/agent-admin/agent-app/bin

sudo chown agent-admin:agent-core /var/log/agent-app
sudo chmod 2770 /var/log/agent-app
```

필요 시 ACL로 그룹 기본 권한을 명시한다.

```bash
sudo setfacl -m g:agent-common:rwx /home/agent-admin/agent-app/upload_files
sudo setfacl -d -m g:agent-common:rwx /home/agent-admin/agent-app/upload_files

sudo setfacl -m g:agent-core:rwx /home/agent-admin/agent-app/api_keys
sudo setfacl -d -m g:agent-core:rwx /home/agent-admin/agent-app/api_keys

sudo setfacl -m g:agent-core:rwx /var/log/agent-app
sudo setfacl -d -m g:agent-core:rwx /var/log/agent-app
```

### 증거 수집

```bash
id agent-admin
id agent-dev
id agent-test
ls -ld /home/agent-admin/agent-app
ls -ld /home/agent-admin/agent-app/upload_files
ls -ld /home/agent-admin/agent-app/api_keys
ls -ld /home/agent-admin/agent-app/bin
ls -ld /var/log/agent-app
getfacl /home/agent-admin/agent-app/upload_files
getfacl /home/agent-admin/agent-app/api_keys
getfacl /var/log/agent-app
```

권한 검증은 `agent-test`가 `upload_files`에는 접근 가능하고 `api_keys`, `/var/log/agent-app`에는 접근할 수 없는지 확인한다.

---

## 5. 4단계: 애플리케이션 실행 환경 구성

### 적용 작업

`agent-admin` 계정 기준 환경 변수를 설정한다.

```bash
export AGENT_HOME=/home/agent-admin/agent-app
export AGENT_PORT=15034
export AGENT_UPLOAD_DIR=$AGENT_HOME/upload_files
export AGENT_KEY_PATH=$AGENT_HOME/api_keys/t_secret.key
export AGENT_LOG_DIR=/var/log/agent-app
```

키 파일을 생성한다.

```bash
echo 'agent_api_key_test' | sudo tee /home/agent-admin/agent-app/api_keys/t_secret.key
sudo chown agent-admin:agent-core /home/agent-admin/agent-app/api_keys/t_secret.key
sudo chmod 640 /home/agent-admin/agent-app/api_keys/t_secret.key
```

제공 앱은 Root가 아닌 `agent-admin`으로 실행한다. 앱 파일명이 `agent_app.py`이면 다음 예시를 사용한다.

```bash
sudo -iu agent-admin
export AGENT_HOME=/home/agent-admin/agent-app
export AGENT_PORT=15034
export AGENT_UPLOAD_DIR=$AGENT_HOME/upload_files
export AGENT_KEY_PATH=$AGENT_HOME/api_keys/t_secret.key
export AGENT_LOG_DIR=/var/log/agent-app
python3 agent_app.py
```

제공 앱이 실행 바이너리이면 해당 바이너리를 같은 환경 변수로 실행한다.

### 증거 수집

앱 콘솔 출력에서 다음 항목을 기록한다.

- `[1/5] Checking User Account [OK]`
- `[2/5] Verifying Environment Variables [OK]`
- `[3/5] Checking Required Files [OK]`
- `[4/5] Checking Port Availability [OK]`
- `[5/5] Verifying Log Permission [OK]`
- `Agent READY`

포트 리슨 상태를 확인한다.

```bash
ss -tulnp | grep ':15034'
```

기대 결과는 `0.0.0.0:15034` LISTEN 상태이다.

---

## 6. 5단계: `monitor.sh` 구현 계획

### 파일 정책

| 항목 | 값 |
| --- | --- |
| 경로 | `/home/agent-admin/agent-app/bin/monitor.sh` |
| 언어 | Bash |
| 소유자 | `agent-dev` |
| 그룹 | `agent-core` |
| 권한 | `750` |
| cron 실행 계정 | `agent-admin` |

```bash
sudo chown agent-dev:agent-core /home/agent-admin/agent-app/bin/monitor.sh
sudo chmod 750 /home/agent-admin/agent-app/bin/monitor.sh
```

### 필수 동작

`monitor.sh`는 다음 순서로 동작한다.

1. 고정 설정값을 정의한다.
   - `APP_PATTERN=agent_app.py`
   - `APP_PORT=15034`
   - `LOG_FILE=/var/log/agent-app/monitor.log`
   - `CPU_THRESHOLD=20`
   - `MEM_THRESHOLD=10`
   - `DISK_THRESHOLD=80`
2. 애플리케이션 프로세스를 확인한다.
   - `pgrep -f "$APP_PATTERN"`으로 PID를 찾는다.
   - 프로세스가 없으면 `[ERROR]` 출력 후 `exit 1`로 종료한다.
3. TCP `15034` LISTEN 상태를 확인한다.
   - `ss -tuln | grep ':15034 '` 또는 동등 명령을 사용한다.
   - 포트가 열려 있지 않으면 `[ERROR]` 출력 후 `exit 1`로 종료한다.
4. UFW 활성화 상태를 확인한다.
   - `ufw status` 결과가 active가 아니면 `[WARNING]` 출력만 하고 계속 진행한다.
5. 리소스를 수집한다.
   - CPU 사용률 `%`
   - 메모리 사용률 `%`
   - 루트 파티션 디스크 사용률 `%`
6. 임계값을 확인한다.
   - CPU `> 20%`이면 `[WARNING]`
   - MEM `> 10%`이면 `[WARNING]`
   - DISK_USED `> 80%`이면 `[WARNING]`
   - 경고는 출력하되 스크립트를 종료하지 않는다.
7. 로그를 기록한다.
   - 로그 파일: `/var/log/agent-app/monitor.log`
   - 로그 포맷:

```text
[YYYY-MM-DD HH:MM:SS] PID:<pid> CPU:<cpu>% MEM:<mem>% DISK_USED:<disk>%
```

8. 로그 로테이션을 수행한다.
   - `monitor.log`가 10MB를 초과하면 회전한다.
   - `monitor.log.1`부터 `monitor.log.10`까지만 유지한다.
   - 10개를 초과한 오래된 파일은 삭제한다.

### 콘솔 출력 구조

`monitor.sh` 실행 시 다음 섹션을 출력하도록 작성한다.

```text
====== SYSTEM MONITOR RESULT ======

[HEALTH CHECK]
Checking process 'agent_app.py'... [OK] (PID: ...)
Checking port 15034... [OK]

[FIREWALL CHECK]
UFW status... [OK] active

[RESOURCE MONITORING]
CPU Usage : ...%
MEM Usage : ...%
DISK Used : ...%

[INFO] Log appended: /var/log/agent-app/monitor.log
```

경고 조건에 해당하면 같은 실행 결과 안에 `[WARNING]` 라인을 함께 출력한다.

### 증거 수집

```bash
sudo -iu agent-admin /home/agent-admin/agent-app/bin/monitor.sh
echo $?
tail -n 5 /var/log/agent-app/monitor.log
ls -lh /var/log/agent-app/monitor.log*
```

정상 상태에서는 종료 코드가 `0`이어야 한다. 앱 프로세스 또는 포트가 없을 때는 종료 코드가 `1`이어야 한다.

---

## 7. 6단계: cron 자동 실행 등록

### 적용 작업

`agent-admin` 계정의 crontab에 매분 실행 규칙을 등록한다.

```bash
sudo -iu agent-admin crontab -e
```

등록 내용은 다음과 같다.

```cron
* * * * * /home/agent-admin/agent-app/bin/monitor.sh >> /var/log/agent-app/monitor-cron.out 2>&1
```

cron은 `.bashrc`를 자동으로 읽지 않으므로 `monitor.sh` 내부에서 필요한 경로와 설정값을 직접 정의한다.

### 증거 수집

```bash
sudo -iu agent-admin crontab -l
tail -n 5 /var/log/agent-app/monitor.log
sleep 70
tail -n 5 /var/log/agent-app/monitor.log
```

확인 기준은 1분 뒤 `monitor.log`의 최신 타임스탬프 라인이 증가하는 것이다.

---

## 8. 7단계: 로그 로테이션 및 보존 정책

### 필수 정책

`monitor.sh` 자체 로직 또는 `logrotate` 중 하나를 선택한다. 기본 계획은 `monitor.sh` 자체 로직으로 구현한다.

- 대상 파일: `/var/log/agent-app/monitor.log`
- 회전 기준: 10MB 초과
- 보존 개수: 최대 10개
- 파일 예시:
  - `monitor.log`
  - `monitor.log.1`
  - `monitor.log.2`
  - ...
  - `monitor.log.10`

### 구현 방식

회전 시 다음 순서를 따른다.

1. `monitor.log.10`이 있으면 삭제한다.
2. `monitor.log.9`부터 `monitor.log.1`까지 숫자를 하나씩 증가시켜 이동한다.
3. 현재 `monitor.log`를 `monitor.log.1`로 이동한다.
4. 새 `monitor.log`를 생성하고 소유권/권한을 유지한다.

### 증거 수집

테스트 환경에서 임시로 큰 로그 파일을 만든 뒤 로테이션 결과를 확인한다.

```bash
sudo truncate -s 11M /var/log/agent-app/monitor.log
sudo -iu agent-admin /home/agent-admin/agent-app/bin/monitor.sh
ls -lh /var/log/agent-app/monitor.log*
```

---

## 9. 8단계: 최종 검증 체크리스트

최종 제출 전 아래 항목을 순서대로 확인한다.

### 보안/네트워크

- [ ] `sshd -T`에서 `port 20022` 확인
- [ ] `sshd -T`에서 `permitrootlogin no` 확인
- [ ] `ss -tulnp`에서 SSH가 `20022`로 LISTEN 중임 확인
- [ ] `ufw status verbose`에서 UFW active 확인
- [ ] UFW 허용 포트가 `20022/tcp`, `15034/tcp` 중심으로 제한됐는지 확인

### 계정/권한

- [ ] `id agent-admin`에서 `agent-common`, `agent-core` 확인
- [ ] `id agent-dev`에서 `agent-common`, `agent-core` 확인
- [ ] `id agent-test`에서 `agent-common`만 확인
- [ ] `upload_files`가 `agent-common` 그룹 쓰기 가능인지 확인
- [ ] `api_keys`가 `agent-core` 전용인지 확인
- [ ] `/var/log/agent-app`가 `agent-core` 전용인지 확인
- [ ] `agent-test`가 `api_keys`, `/var/log/agent-app`에 접근 불가한지 확인

### 앱 실행

- [ ] `AGENT_HOME=/home/agent-admin/agent-app`
- [ ] `AGENT_PORT=15034`
- [ ] `AGENT_UPLOAD_DIR=$AGENT_HOME/upload_files`
- [ ] `AGENT_KEY_PATH=$AGENT_HOME/api_keys/t_secret.key`
- [ ] `AGENT_LOG_DIR=/var/log/agent-app`
- [ ] 키 파일 내용이 `agent_api_key_test`인지 확인
- [ ] Boot Sequence 5단계 `[OK]` 확인
- [ ] `Agent READY` 확인
- [ ] `0.0.0.0:15034` LISTEN 확인

### `monitor.sh`

- [ ] 파일 위치가 `$AGENT_HOME/bin/monitor.sh`인지 확인
- [ ] 소유자가 `agent-dev:agent-core`인지 확인
- [ ] 권한이 `750`인지 확인
- [ ] 앱 프로세스 미실행 시 `exit 1`인지 확인
- [ ] 앱 포트 미오픈 시 `exit 1`인지 확인
- [ ] UFW 비활성 시 `[WARNING]`만 출력하고 계속 진행하는지 확인
- [ ] CPU/MEM/DISK 사용률을 출력하는지 확인
- [ ] CPU `> 20%`, MEM `> 10%`, DISK `> 80%` 경고 조건이 있는지 확인
- [ ] `/var/log/agent-app/monitor.log`에 지정 포맷으로 누적 기록되는지 확인
- [ ] 10MB/10개 로그 보존 정책이 적용되는지 확인

### cron

- [ ] `agent-admin` crontab에 매분 실행 등록 확인
- [ ] 1분 뒤 `monitor.log` 신규 라인 증가 확인
- [ ] cron 실행 중 오류가 있으면 `/var/log/agent-app/monitor-cron.out`에서 원인 확인

---

## 10. 선택 보너스 계획

### 보너스 1: `report.sh` 요약 리포트

`monitor.log`를 분석해 CPU, MEM, DISK의 평균/최대/최소와 샘플 수를 출력한다.

기본 출력 항목은 다음과 같다.

- CPU Average / Maximum / Minimum
- Memory Average / Maximum / Minimum
- Disk Average / Maximum / Minimum
- Data Points

선택 인자로 시작/종료 시간을 받을 수 있게 설계한다.

```bash
/home/agent-admin/agent-app/bin/report.sh --start "2026-05-28 09:00:00" --end "2026-05-28 10:00:00"
```

### 보너스 2: 시간 기반 로그 보존 정책

7일 이상 지난 `/var/log/agent-app/*.log` 파일을 압축해 아카이브 디렉토리로 이동한다.

```text
/var/log/monitor/agent-app/archive/
```

30일 이상 지난 아카이브 `.gz` 파일은 삭제한다.

예외 처리 기준은 다음과 같다.

- 대상 파일이 없으면 경고 또는 정보 메시지 출력 후 `exit 0`
- 아카이브 디렉토리가 없으면 생성 시도
- 권한 부족이면 `[WARNING]` 또는 `[ERROR]`를 출력하고 안전 종료
- 삭제 대상이 없어도 실패로 처리하지 않음

---

## 11. 제출 문서 작성 기준

요구사항 수행 내역서에는 각 단계별로 다음 형식을 사용한다.

```text
항목:
수행 내용:
적용 명령어:
확인 명령어:
확인 결과:
증거 캡처 또는 로그:
비고:
```

명령어 기록과 결과 증거를 분리해 작성한다. 특히 보안 설정, 권한 설정, 앱 실행 결과, `monitor.sh` 실행 결과, cron 자동 실행 결과는 반드시 실제 출력 일부를 포함한다.
