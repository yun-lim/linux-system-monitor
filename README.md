# Linux 시스템 관제 자동화 (monitor.sh)

Ubuntu 22.04 서버에 다음을 구성하고, 그 결과를 실제 출력으로 기록한 과제 결과물입니다.

- 기본 보안: SSH 포트 20022, Root 원격 접속 차단, UFW 방화벽
- 역할별 계정/그룹과 권한(ACL)
- 제공 앱 실행 환경
- Bash 관제 스크립트(`monitor.sh`)와 cron 매분 실행

## 구성

| 경로 | 내용 |
| --- | --- |
| `bin/monitor.sh` | 프로세스/포트 Health Check(실패 시 exit 1), 방화벽·CPU·MEM·DISK 점검(경고만 출력), 로그 누적, 10MB/10개 로그 로테이션 |
| `scripts/setup_agent_environment.sh` | SSH, UFW, 계정/그룹, 디렉토리·ACL, 환경 변수, 키 파일, cron을 한 번에 적용 (여러 번 실행해도 결과 동일) |
| `scripts/collect_evidence.sh` | 확인 명령을 실행해 결과를 `docs/evidence-output.txt`에 저장 |
| `docs/REQUIREMENTS_REPORT.md` | 요구사항 수행 내역서 (증거 자료와 설계 설명) |
| `docs/evidence-output.txt` | 실제 Ubuntu 22.04에서 수집한 명령 출력 원본 |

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

로그 한 줄의 형식:

```text
[2026-11-27 18:50:01] PID:7690 CPU:1.2% MEM:21.8% DISK_USED:22%
```

`bin/report.sh`는 보너스 과제용 초안이며, 이번 수행 범위에 포함하지 않았습니다.
