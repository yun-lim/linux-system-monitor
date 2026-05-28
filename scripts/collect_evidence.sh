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

  run_shell_section 'SSH 설정 확인' "sudo sshd -T | grep -E '^(port|permitrootlogin)'"
  run_shell_section 'SSH 20022 리슨 확인' "ss -tulnp | grep ':20022'"
  run_shell_section 'UFW 상태 확인' 'sudo ufw status verbose'
  run_shell_section '계정/그룹 확인' 'id agent-admin && id agent-dev && id agent-test'
  run_shell_section '디렉토리 권한 확인' "ls -ld $AGENT_HOME $AGENT_HOME/upload_files $AGENT_HOME/api_keys $AGENT_HOME/bin $LOG_DIR"
  run_shell_section 'ACL 확인' "getfacl $AGENT_HOME/upload_files $AGENT_HOME/api_keys $LOG_DIR"
  run_shell_section '환경 변수 파일 확인' 'cat /etc/profile.d/agent-app.sh'
  run_shell_section 'agent-admin 환경 변수 확인' "sudo -iu agent-admin env | grep '^AGENT_'"
  run_shell_section '앱 포트 15034 리슨 확인' "ss -tulnp | grep ':15034'"
  run_shell_section 'monitor.sh 파일 권한 확인' "ls -l $AGENT_HOME/bin/monitor.sh"
  run_shell_section 'monitor.sh 수동 실행' "sudo -iu agent-admin $AGENT_HOME/bin/monitor.sh"
  run_shell_section 'monitor.log 최근 라인' "tail -n 5 $LOG_DIR/monitor.log"
  run_shell_section '로그 로테이션 파일 확인' "ls -lh $LOG_DIR/monitor.log*"
  run_shell_section 'agent-admin crontab 확인' 'sudo -iu agent-admin crontab -l'

  {
    printf '\n===== cron 자동 누적 확인 안내 =====\n'
    printf '아래 명령은 앱이 실행 중일 때 직접 수행해서 1분 뒤 monitor.log 라인이 증가하는지 확인한다.\n'
    printf '$ tail -n 5 %s/monitor.log; sleep 70; tail -n 5 %s/monitor.log\n' "$LOG_DIR" "$LOG_DIR"
  } >> "$OUT_FILE"

  printf '[OK] Evidence written to %s\n' "$OUT_FILE"
}

main "$@"
