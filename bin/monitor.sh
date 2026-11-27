#!/usr/bin/env bash
set -u

# cron은 PATH가 /usr/bin:/bin 뿐이라 ufw(/usr/sbin) 등을 못 찾으므로 고정한다.
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

# 제공 앱은 PyInstaller 바이너리(agent-app-linux-arm64 / agent-app-linux-x86)라
# 프로세스 명령줄에 agent_app.py 대신 이 파일명이 보인다.
APP_PATTERN="${APP_PATTERN:-agent-app-linux}"
APP_PORT="${APP_PORT:-15034}"
LOG_FILE="${LOG_FILE:-/var/log/agent-app/monitor.log}"
LOG_DIR="$(dirname "$LOG_FILE")"
CPU_THRESHOLD="${CPU_THRESHOLD:-20}"
MEM_THRESHOLD="${MEM_THRESHOLD:-10}"
DISK_THRESHOLD="${DISK_THRESHOLD:-80}"
MAX_LOG_SIZE_BYTES="${MAX_LOG_SIZE_BYTES:-10485760}"
MAX_LOG_FILES="${MAX_LOG_FILES:-10}"

print_error() {
  printf '[ERROR] %s\n' "$*" >&2
}

print_warning() {
  printf '[WARNING] %s\n' "$*"
}

command_exists() {
  command -v "$1" >/dev/null 2>&1
}

compare_gt() {
  awk -v left="$1" -v right="$2" 'BEGIN { exit !(left > right) }'
}

rotate_logs_if_needed() {
  [ -f "$LOG_FILE" ] || return 0

  local size
  size="$(wc -c < "$LOG_FILE" 2>/dev/null || printf '0')"
  [ "$size" -ge "$MAX_LOG_SIZE_BYTES" ] || return 0

  # 현재 파일 1개 + 백업 .1 ~ .(MAX_LOG_FILES-1) = 총 MAX_LOG_FILES개만 유지한다.
  local i last=$((MAX_LOG_FILES - 1))
  rm -f "$LOG_FILE.$last"

  i=$((last - 1))
  while [ "$i" -ge 1 ]; do
    if [ -f "$LOG_FILE.$i" ]; then
      mv "$LOG_FILE.$i" "$LOG_FILE.$((i + 1))"
    fi
    i=$((i - 1))
  done

  mv "$LOG_FILE" "$LOG_FILE.1"
  : > "$LOG_FILE"
  chmod 660 "$LOG_FILE" 2>/dev/null || true
}

find_app_pid() {
  # -f 는 전체 명령줄을 검사하므로 `grep agent-app-linux` 같은 다른 명령도 걸린다.
  # 그래서 명령줄의 "첫 단어(실행 파일)"가 패턴으로 시작할 때만 인정한다.
  # -o: 가장 오래된(부모) 프로세스 1개. PyInstaller는 부모/자식 2개가 뜬다.
  pgrep -o -f "^([^ ]*/)?${APP_PATTERN}"
}

check_port_listening() {
  if command_exists ss; then
    ss -tuln | awk -v port=":$APP_PORT" '$0 ~ port && $1 == "tcp" && $0 ~ /LISTEN/ { found=1 } END { exit !found }'
    return $?
  fi

  if command_exists netstat; then
    netstat -tuln | awk -v port=":$APP_PORT" '$0 ~ port && $1 ~ /^tcp/ && $0 ~ /LISTEN/ { found=1 } END { exit !found }'
    return $?
  fi

  return 1
}

firewall_status() {
  if command_exists ufw; then
    # `ufw status`는 root 전용이라 cron(agent-admin)에서는 항상 실패한다.
    # 일반 계정일 때는 `ufw enable/disable`이 바꾸는 설정값(ENABLED=yes)을 읽어 판단한다.
    local ufw_active=1
    if [ "$(id -u)" -eq 0 ]; then
      ufw status 2>/dev/null | grep -qi '^Status: active' && ufw_active=0
    else
      grep -qi '^ENABLED=yes' /etc/ufw/ufw.conf 2>/dev/null && ufw_active=0
    fi
    if [ "$ufw_active" -eq 0 ]; then
      printf 'UFW status... [OK] active\n'
    else
      print_warning 'UFW is not active'
    fi
    return 0
  fi

  if command_exists firewall-cmd; then
    if firewall-cmd --state 2>/dev/null | grep -qi '^running$'; then
      printf 'firewalld status... [OK] running\n'
    else
      print_warning 'firewalld is not running'
    fi
    return 0
  fi

  print_warning 'No supported firewall command found (ufw/firewall-cmd)'
}

cpu_usage_percent() {
  if [ -r /proc/stat ]; then
    local cpu user nice system idle iowait irq softirq steal guest guest_nice
    read -r cpu user nice system idle iowait irq softirq steal guest guest_nice < /proc/stat
    local idle_a=$((idle + iowait))
    local total_a=$((user + nice + system + idle + iowait + irq + softirq + steal))

    sleep 0.2

    read -r cpu user nice system idle iowait irq softirq steal guest guest_nice < /proc/stat
    local idle_b=$((idle + iowait))
    local total_b=$((user + nice + system + idle + iowait + irq + softirq + steal))
    local total_delta=$((total_b - total_a))
    local idle_delta=$((idle_b - idle_a))

    if [ "$total_delta" -le 0 ]; then
      printf '0.0'
    else
      awk -v total="$total_delta" -v idle="$idle_delta" 'BEGIN { printf "%.1f", (100 * (total - idle) / total) }'
    fi
    return 0
  fi

  if command_exists top; then
    top -bn1 | awk -F'[, ]+' '/Cpu\(s\)|%Cpu/ { for (i=1; i<=NF; i++) if ($i ~ /^id/) { printf "%.1f", 100-$(i-1); exit } }'
    return 0
  fi

  printf '0.0'
}

mem_usage_percent() {
  if command_exists free; then
    free | awk '/^Mem:/ { printf "%.1f", ($3 / $2) * 100 }'
    return 0
  fi

  if [ -r /proc/meminfo ]; then
    awk '
      /^MemTotal:/ { total=$2 }
      /^MemAvailable:/ { available=$2 }
      END {
        if (total > 0) printf "%.1f", ((total - available) / total) * 100
        else printf "0.0"
      }
    ' /proc/meminfo
    return 0
  fi

  printf '0.0'
}

disk_used_percent() {
  df -P / | awk 'NR == 2 { gsub(/%/, "", $5); print $5 }'
}

main() {
  printf '====== SYSTEM MONITOR RESULT ======\n\n'

  printf '[HEALTH CHECK]\n'
  local pid
  pid="$(find_app_pid)"
  if [ -z "$pid" ]; then
    print_error "Checking process '$APP_PATTERN'... [FAIL]"
    exit 1
  fi
  printf "Checking process '%s'... [OK] (PID: %s)\n" "$APP_PATTERN" "$pid"

  if check_port_listening; then
    printf 'Checking port %s... [OK]\n\n' "$APP_PORT"
  else
    print_error "Checking port $APP_PORT... [FAIL]"
    exit 1
  fi

  printf '[FIREWALL CHECK]\n'
  firewall_status
  printf '\n'

  local cpu mem disk timestamp
  cpu="$(cpu_usage_percent)"
  mem="$(mem_usage_percent)"
  disk="$(disk_used_percent)"
  timestamp="$(date '+%Y-%m-%d %H:%M:%S')"

  printf '[RESOURCE MONITORING]\n'
  printf 'CPU Usage : %s%%\n' "$cpu"
  printf 'MEM Usage : %s%%\n' "$mem"
  printf 'DISK Used : %s%%\n\n' "$disk"

  if compare_gt "$cpu" "$CPU_THRESHOLD"; then
    print_warning "CPU threshold exceeded (${cpu}% > ${CPU_THRESHOLD}%)"
  fi
  if compare_gt "$mem" "$MEM_THRESHOLD"; then
    print_warning "MEM threshold exceeded (${mem}% > ${MEM_THRESHOLD}%)"
  fi
  if compare_gt "$disk" "$DISK_THRESHOLD"; then
    print_warning "DISK threshold exceeded (${disk}% > ${DISK_THRESHOLD}%)"
  fi

  if [ ! -d "$LOG_DIR" ] || [ ! -w "$LOG_DIR" ]; then
    print_error "Log directory is missing or not writable: $LOG_DIR"
    exit 1
  fi
  rotate_logs_if_needed
  # >> : 기존 내용을 지우지 않고 끝에 덧붙인다 (> 는 매번 파일을 비운다).
  printf '[%s] PID:%s CPU:%s%% MEM:%s%% DISK_USED:%s%%\n' "$timestamp" "$pid" "$cpu" "$mem" "$disk" >> "$LOG_FILE"
  printf '\n[INFO] Log appended: %s\n' "$LOG_FILE"
}

main "$@"
