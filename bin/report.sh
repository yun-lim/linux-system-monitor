#!/usr/bin/env bash
set -u

LOG_FILE="${LOG_FILE:-/var/log/agent-app/monitor.log}"
START_TIME=""
END_TIME=""

usage() {
  cat <<'USAGE'
Usage: report.sh [--start "YYYY-MM-DD HH:MM:SS"] [--end "YYYY-MM-DD HH:MM:SS"]

Summarizes CPU, memory, and disk usage from /var/log/agent-app/monitor.log.
USAGE
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --start)
      START_TIME="${2:-}"
      shift 2
      ;;
    --end)
      END_TIME="${2:-}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      printf '[ERROR] Unknown argument: %s\n' "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [ ! -r "$LOG_FILE" ]; then
  printf '[ERROR] Cannot read log file: %s\n' "$LOG_FILE" >&2
  exit 1
fi

awk -v start="$START_TIME" -v end="$END_TIME" '
function value_after(label, line,    pattern, start_pos, value) {
  pattern = label ":[0-9.]+%"
  if (match(line, pattern)) {
    value = substr(line, RSTART + length(label) + 1, RLENGTH - length(label) - 2)
    return value + 0
  }
  return ""
}

function update(metric, value, timestamp) {
  count[metric]++
  sum[metric] += value
  if (count[metric] == 1 || value > max[metric]) {
    max[metric] = value
    max_at[metric] = timestamp
  }
  if (count[metric] == 1 || value < min[metric]) {
    min[metric] = value
    min_at[metric] = timestamp
  }
}

BEGIN {
  metrics[1] = "CPU"
  metrics[2] = "MEM"
  metrics[3] = "DISK_USED"
}

/^\[[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}\]/ {
  timestamp = substr($0, 2, 19)
  if (start != "" && timestamp < start) next
  if (end != "" && timestamp > end) next

  cpu = value_after("CPU", $0)
  mem = value_after("MEM", $0)
  disk = value_after("DISK_USED", $0)

  if (cpu == "" || mem == "" || disk == "") next

  samples++
  update("CPU", cpu, timestamp)
  update("MEM", mem, timestamp)
  update("DISK_USED", disk, timestamp)
}

END {
  print "====== STATISTICS REPORT ======"
  if (samples == 0) {
    print "[Samples]"
    print "Data Points: 0 samples"
    exit 0
  }

  for (i = 1; i <= 3; i++) {
    metric = metrics[i]
    label = metric
    if (metric == "MEM") label = "Memory"
    if (metric == "DISK_USED") label = "Disk"

    printf "[%s]\n", label
    printf "Average : %.1f%%\n", sum[metric] / count[metric]
    printf "Maximum : %.1f%% at %s\n", max[metric], max_at[metric]
    printf "Minimum : %.1f%% at %s\n", min[metric], min_at[metric]
  }
  print "[Samples]"
  printf "Data Points: %d samples\n", samples
}
' "$LOG_FILE"
