#!/usr/bin/env bash
set -u

AGENT_HOME="${AGENT_HOME:-/home/agent-admin/agent-app}"
LOG_DIR="${AGENT_LOG_DIR:-/var/log/agent-app}"
OUT_FILE="${1:-docs/evidence-output.txt}"

run_section() {
  local title="$1"
  shift

  {
    printf '\n===== %s =====\n' "$title"
    printf '$ %s\n' "$*"
  } >> "$OUT_FILE"

  "$@" >> "$OUT_FILE" 2>&1
  local code=$?
  printf '[exit:%s]\n' "$code" >> "$OUT_FILE"
  return 0
}

run_shell_section() {
  local title="$1"
  local command="$2"

  {
    printf '\n===== %s =====\n' "$title"
    printf '$ %s\n' "$command"
  } >> "$OUT_FILE"

  bash -lc "$command" >> "$OUT_FILE" 2>&1
  local code=$?
  printf '[exit:%s]\n' "$code" >> "$OUT_FILE"
  return 0
}

main() {
  mkdir -p "$(dirname "$OUT_FILE")"
  : > "$OUT_FILE"

  {
    printf '# 시스템 관제 자동화 스크립트 개발 증거 출력\n'
    printf 'Collected at: %s\n' "$(date '+%Y-%m-%d %H:%M:%S %Z')"
    printf 'Host: %s\n' "$(hostname)"
    printf 'Kernel: %s\n' "$(uname -a)"
  } >> "$OUT_FILE"

  run_shell_section 'OS 버전' 'grep PRETTY_NAME /etc/os-release'
  run_shell_section 'SSH 설정 확인' "sudo sshd -T | grep -E '^(port|permitrootlogin) '"
  run_shell_section 'SSH 리슨 포트 확인 (22는 없어야 함)' "sudo ss -tulnp | grep sshd"
  run_shell_section 'Root 원격 로그인 차단 확인' "ssh -p 20022 -o BatchMode=yes -o StrictHostKeyChecking=no -o ConnectTimeout=5 root@127.0.0.1 true; sleep 1; sudo journalctl -u ssh --no-pager -n 3 -o cat"
  run_shell_section 'UFW 상태 확인' 'sudo ufw status verbose'
  run_shell_section '계정/그룹 확인' 'id agent-admin && id agent-dev && id agent-test && getent group agent-common agent-core'
  run_shell_section '디렉토리 권한 확인' "sudo ls -ld $AGENT_HOME $AGENT_HOME/upload_files $AGENT_HOME/api_keys $AGENT_HOME/bin $LOG_DIR"
  run_shell_section 'ACL 확인' "sudo getfacl -p $(dirname "$AGENT_HOME") $AGENT_HOME/upload_files $AGENT_HOME/api_keys $LOG_DIR"
  run_shell_section '키 파일 확인' "sudo ls -l $AGENT_HOME/api_keys && sudo cat $AGENT_HOME/api_keys/t_secret.key"
  run_shell_section '권한 정책 동작 확인 (agent-test)' "sudo -u agent-test touch $AGENT_HOME/upload_files/.probe && echo 'upload_files write: OK'; sudo rm -f $AGENT_HOME/upload_files/.probe; sudo -u agent-test cat $AGENT_HOME/api_keys/t_secret.key; sudo -u agent-test touch $LOG_DIR/.probe"
  run_shell_section '권한 정책 동작 확인 (agent-dev)' "sudo -u agent-dev cat $AGENT_HOME/api_keys/t_secret.key && sudo -u agent-dev test -w $LOG_DIR && echo 'log dir write: OK'"
  run_shell_section '환경 변수 파일 확인' 'cat /etc/profile.d/agent-app.sh'
  run_shell_section 'agent-admin 환경 변수 확인' "sudo -iu agent-admin env | grep '^AGENT_' | sort"
  run_shell_section '앱 Boot Sequence 출력' 'head -n 16 /tmp/agent-app.out'
  run_shell_section '앱 프로세스/포트 15034 리슨 확인' "ps -o pid,ppid,user,args -C agent-app-linux; sudo ss -tulnp | grep ':15034'"
  run_shell_section 'monitor.sh 파일 권한 확인' "sudo ls -l $AGENT_HOME/bin/monitor.sh"
  run_shell_section 'monitor.sh 수동 실행 (agent-admin)' "sudo -iu agent-admin $AGENT_HOME/bin/monitor.sh"
  run_shell_section 'agent-admin crontab 확인' 'sudo crontab -u agent-admin -l'
  run_shell_section 'cron 자동 누적 확인 (70초 대기 전후 라인 수)' "sudo wc -l < $LOG_DIR/monitor.log; sudo tail -n 2 $LOG_DIR/monitor.log; sleep 70; echo '--- 70초 후 ---'; sudo wc -l < $LOG_DIR/monitor.log; sudo tail -n 3 $LOG_DIR/monitor.log"
  run_shell_section 'monitor.log 최근 라인' "sudo tail -n 10 $LOG_DIR/monitor.log"
  run_shell_section '로그 로테이션 동작 확인 (임계값을 200B로 낮춘 임시 로그에 40회 기록)' "T=\$(sudo -u agent-admin mktemp -d); for i in \$(seq 1 40); do sudo -u agent-admin env LOG_FILE=\$T/monitor.log MAX_LOG_SIZE_BYTES=200 $AGENT_HOME/bin/monitor.sh >/dev/null; done; ls -l \$T | sort -k9 -V; echo \"files=\$(ls \$T | wc -l)\"; sudo rm -rf \$T"
  run_shell_section '로그 파일 목록' "sudo ls -lh $LOG_DIR"

  printf '[OK] Evidence written to %s\n' "$OUT_FILE"
}

main "$@"
