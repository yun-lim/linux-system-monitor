# 시스템 관제 자동화 스크립트 개발 수행 내역서

## 1. 수행 기준

- 방화벽 도구: UFW
- SSH 포트: `20022`
- 앱 포트: `15034`
- `AGENT_HOME`: `/home/agent-admin/agent-app`
- 앱 실행 계정 및 cron 실행 계정: `agent-admin`
- `monitor.sh` 소유자/그룹/권한: `agent-dev:agent-core`, `750`
- 로그 디렉토리: `/var/log/agent-app`

## 2. 로컬 산출물

| 파일 | 목적 |
| --- | --- |
| `bin/monitor.sh` | 프로세스, 포트, 방화벽, CPU, 메모리, 디스크 상태 수집 및 로그 누적 |
| `bin/report.sh` | `monitor.log` 요약 리포트 출력 보너스 스크립트 |
| `scripts/setup_agent_environment.sh` | Ubuntu 실습 환경에 계정, 그룹, 권한, SSH, UFW, cron, 스크립트를 적용하는 재현 스크립트 |
| `scripts/collect_evidence.sh` | Ubuntu 실습 환경의 실제 확인 명령 출력을 `docs/evidence-output.txt`로 수집 |
| `docs/REQUIREMENTS_REPORT.md` | 제출용 수행 내역 및 증거 자료 기록 문서 |

미션 문구는 스크린샷 파일을 필수 산출물로 요구하지 않는다. 따라서 증거는 명령 출력 텍스트로 제출 가능하게 구성한다. 다만 교육기관에서 별도로 스크린샷 제출을 지시한 경우에는 아래 명령 출력 화면을 캡처하면 된다.

## 3. 적용 명령어 기록

Ubuntu 22.04 LTS 또는 동등 Linux 환경에서 저장소 루트 기준으로 실행한다.

```bash
sudo AGENT_HOME=/home/agent-admin/agent-app \
  AGENT_PORT=15034 \
  SSH_PORT=20022 \
  ./scripts/setup_agent_environment.sh
```

실제 증거 출력은 앱 실행 후 다음 명령으로 수집한다.

```bash
./scripts/collect_evidence.sh
```

수집 결과는 `docs/evidence-output.txt`에 저장된다. 이 파일은 대상 Linux 환경의 실제 출력이므로 제출 시 수행 내역서의 증거 자료로 사용할 수 있다.

제공 앱 파일은 과제 배포본의 파일명에 맞춰 `$AGENT_HOME` 아래에 배치한다. 앱 파일명이 `agent_app.py`인 경우 실행 예시는 다음과 같다.

```bash
sudo -iu agent-admin
export AGENT_HOME=/home/agent-admin/agent-app
export AGENT_PORT=15034
export AGENT_UPLOAD_DIR=$AGENT_HOME/upload_files
export AGENT_KEY_PATH=$AGENT_HOME/api_keys/t_secret.key
export AGENT_LOG_DIR=/var/log/agent-app
python3 agent_app.py
```

## 4. 필수 증거 자료 체크리스트

### SSH 보안

확인 명령:

```bash
sudo sshd -T | grep -E '^(port|permitrootlogin)'
ss -tulnp | grep ':20022'
```

기대 결과:

- `port 20022`
- `permitrootlogin no`
- `sshd`가 `20022`로 LISTEN

### 방화벽

확인 명령:

```bash
sudo ufw status verbose
```

기대 결과:

- `Status: active`
- `20022/tcp ALLOW IN`
- `15034/tcp ALLOW IN`
- 불필요한 인바운드 허용 규칙 없음

### 계정, 그룹, 권한

확인 명령:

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

기대 결과:

- `agent-admin`, `agent-dev`: `agent-common`, `agent-core` 포함
- `agent-test`: `agent-common`만 포함
- `upload_files`: `agent-common` 읽기/쓰기 가능
- `api_keys`, `/var/log/agent-app`: `agent-core` 전용

### 앱 실행

환경 변수 확인 명령:

```bash
cat /etc/profile.d/agent-app.sh
sudo -iu agent-admin env | grep '^AGENT_'
```

확인 항목:

- `/etc/profile.d/agent-app.sh`에 `AGENT_HOME`, `AGENT_PORT`, `AGENT_UPLOAD_DIR`, `AGENT_KEY_PATH`, `AGENT_LOG_DIR`가 고정되어 있음
- Boot Sequence 5단계가 모두 `[OK]`
- 마지막 출력에 `Agent READY`
- `ss -tulnp | grep ':15034'`에서 `0.0.0.0:15034` LISTEN

### monitor.sh

확인 명령:

```bash
sudo -iu agent-admin /home/agent-admin/agent-app/bin/monitor.sh
echo $?
tail -n 5 /var/log/agent-app/monitor.log
ls -lh /var/log/agent-app/monitor.log*
```

기대 결과:

- 프로세스 `agent_app.py` 확인 `[OK]`
- 포트 `15034` 확인 `[OK]`
- UFW 비활성 시에는 `[WARNING]`만 출력하고 계속 진행
- CPU, MEM, DISK 사용률 출력
- 정상 상태 종료 코드 `0`
- `/var/log/agent-app/monitor.log`에 아래 포맷으로 누적 기록

```text
[YYYY-MM-DD HH:MM:SS] PID:<pid> CPU:<cpu>% MEM:<mem>% DISK_USED:<disk>%
```

### cron

확인 명령:

```bash
sudo -iu agent-admin crontab -l
tail -n 5 /var/log/agent-app/monitor.log
sleep 70
tail -n 5 /var/log/agent-app/monitor.log
```

기대 결과:

- `* * * * * /home/agent-admin/agent-app/bin/monitor.sh >> /var/log/agent-app/monitor-cron.out 2>&1`
- 1분 뒤 `monitor.log` 최신 라인 증가

## 5. 로그 보존 정책

`bin/monitor.sh` 내부에서 `monitor.log`가 10MB를 초과하면 다음 방식으로 회전한다.

- `monitor.log.10` 삭제
- `monitor.log.9`부터 `monitor.log.1`까지 한 단계씩 증가
- 현재 `monitor.log`를 `monitor.log.1`로 이동
- 새 `monitor.log` 생성

검증 명령:

```bash
sudo truncate -s 11M /var/log/agent-app/monitor.log
sudo -iu agent-admin /home/agent-admin/agent-app/bin/monitor.sh
ls -lh /var/log/agent-app/monitor.log*
```

## 6. 보너스 리포트

`bin/report.sh`는 `monitor.log`를 분석해 CPU, 메모리, 디스크 사용률의 평균/최대/최소와 샘플 수를 출력한다.

```bash
/home/agent-admin/agent-app/bin/report.sh
/home/agent-admin/agent-app/bin/report.sh --start "2026-05-28 09:00:00" --end "2026-05-28 10:00:00"
```

## 7. 로컬 검증 결과

현재 작업공간은 macOS 로컬 환경이므로 SSH/UFW/계정 생성/cron의 실제 시스템 적용은 수행하지 않았다. 대신 제출 산출물에 대해 다음 로컬 검증을 수행한다.

```bash
bash -n bin/monitor.sh
bash -n bin/report.sh
bash -n scripts/setup_agent_environment.sh
bash -n scripts/collect_evidence.sh
LOG_FILE=/private/tmp/agent-monitor-sample.log bin/report.sh
```

로컬 검증 출력:

```text
bash -n bin/monitor.sh
[exit:0]

bash -n bin/report.sh
[exit:0]

bash -n scripts/setup_agent_environment.sh
[exit:0]

bash -n scripts/collect_evidence.sh
[exit:0]

LOG_FILE=/private/tmp/agent-monitor-sample.log bin/report.sh
====== STATISTICS REPORT ======
[CPU]
Average : 20.0%
Maximum : 30.0% at 2026-05-28 10:02:00
Minimum : 10.0% at 2026-05-28 10:01:00
[Memory]
Average : 6.0%
Maximum : 9.0% at 2026-05-28 10:02:00
Minimum : 3.0% at 2026-05-28 10:01:00
[Disk]
Average : 22.5%
Maximum : 25.0% at 2026-05-28 10:02:00
Minimum : 20.0% at 2026-05-28 10:01:00
[Samples]
Data Points: 2 samples
```
