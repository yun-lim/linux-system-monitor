#!/usr/bin/env bash
set -euo pipefail

AGENT_HOME="${AGENT_HOME:-/home/agent-admin/agent-app}"
AGENT_PORT="${AGENT_PORT:-15034}"
SSH_PORT="${SSH_PORT:-20022}"
LOG_DIR="${AGENT_LOG_DIR:-/var/log/agent-app}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

require_root() {
  if [ "$(id -u)" -ne 0 ]; then
    echo "[ERROR] Run this script with sudo/root on Ubuntu 22.04 or equivalent Linux." >&2
    exit 1
  fi
}

ensure_group() {
  getent group "$1" >/dev/null || groupadd "$1"
}

ensure_user() {
  local user="$1"
  local groups="$2"

  if id "$user" >/dev/null 2>&1; then
    usermod -aG "$groups" "$user"
  else
    useradd -m -s /bin/bash -G "$groups" "$user"
  fi
}

configure_ssh() {
  local config="/etc/ssh/sshd_config"
  cp "$config" "$config.bak.$(date +%Y%m%d%H%M%S)"

  if grep -Eq '^[#[:space:]]*Port[[:space:]]+' "$config"; then
    sed -i -E "s/^[#[:space:]]*Port[[:space:]]+.*/Port $SSH_PORT/" "$config"
  else
    printf '\nPort %s\n' "$SSH_PORT" >> "$config"
  fi

  if grep -Eq '^[#[:space:]]*PermitRootLogin[[:space:]]+' "$config"; then
    sed -i -E 's/^[#[:space:]]*PermitRootLogin[[:space:]]+.*/PermitRootLogin no/' "$config"
  else
    printf '\nPermitRootLogin no\n' >> "$config"
  fi

  systemctl restart sshd 2>/dev/null || systemctl restart ssh
}

configure_firewall() {
  if ! command -v ufw >/dev/null 2>&1; then
    apt-get update
    apt-get install -y ufw
  fi

  ufw --force reset
  ufw default deny incoming
  ufw default allow outgoing
  ufw allow "$SSH_PORT/tcp"
  ufw allow "$AGENT_PORT/tcp"
  ufw --force enable
}

configure_users_and_dirs() {
  if ! command -v setfacl >/dev/null 2>&1; then
    apt-get update
    apt-get install -y acl
  fi

  ensure_group agent-common
  ensure_group agent-core

  ensure_user agent-admin agent-common,agent-core
  ensure_user agent-dev agent-common,agent-core
  ensure_user agent-test agent-common

  mkdir -p "$AGENT_HOME/upload_files" "$AGENT_HOME/api_keys" "$AGENT_HOME/bin" "$LOG_DIR"

  chown agent-admin:agent-common "$AGENT_HOME"
  chmod 750 "$AGENT_HOME"

  chown agent-admin:agent-common "$AGENT_HOME/upload_files"
  chmod 2770 "$AGENT_HOME/upload_files"

  chown agent-admin:agent-core "$AGENT_HOME/api_keys" "$AGENT_HOME/bin" "$LOG_DIR"
  chmod 2770 "$AGENT_HOME/api_keys" "$LOG_DIR"
  chmod 2750 "$AGENT_HOME/bin"

  setfacl -m g:agent-common:rwx -d -m g:agent-common:rwx "$AGENT_HOME/upload_files"
  setfacl -m g:agent-core:rwx -d -m g:agent-core:rwx "$AGENT_HOME/api_keys"
  setfacl -m g:agent-core:rwx -d -m g:agent-core:rwx "$LOG_DIR"
}

configure_app_files() {
  printf 'agent_api_key_test\n' > "$AGENT_HOME/api_keys/t_secret.key"
  chown agent-admin:agent-core "$AGENT_HOME/api_keys/t_secret.key"
  chmod 640 "$AGENT_HOME/api_keys/t_secret.key"

  install -o agent-dev -g agent-core -m 750 "$REPO_ROOT/bin/monitor.sh" "$AGENT_HOME/bin/monitor.sh"
  install -o agent-dev -g agent-core -m 750 "$REPO_ROOT/bin/report.sh" "$AGENT_HOME/bin/report.sh"

  cat > /etc/profile.d/agent-app.sh <<ENV
export AGENT_HOME=$AGENT_HOME
export AGENT_PORT=$AGENT_PORT
export AGENT_UPLOAD_DIR=$AGENT_HOME/upload_files
export AGENT_KEY_PATH=$AGENT_HOME/api_keys/t_secret.key
export AGENT_LOG_DIR=$LOG_DIR
ENV
  chmod 644 /etc/profile.d/agent-app.sh
}

configure_cron() {
  local cron_line="* * * * * $AGENT_HOME/bin/monitor.sh >> $LOG_DIR/monitor-cron.out 2>&1"
  local current
  current="$(mktemp)"
  sudo -iu agent-admin crontab -l > "$current" 2>/dev/null || true
  grep -F "$AGENT_HOME/bin/monitor.sh" "$current" >/dev/null || printf '%s\n' "$cron_line" >> "$current"
  sudo -iu agent-admin crontab "$current"
  rm -f "$current"
}

main() {
  require_root
  configure_ssh
  configure_firewall
  configure_users_and_dirs
  configure_app_files
  configure_cron

  cat <<SUMMARY
[OK] Agent environment configured.

Next checks:
  sudo sshd -T | grep -E '^(port|permitrootlogin)'
  sudo ufw status verbose
  cat /etc/profile.d/agent-app.sh
  id agent-admin && id agent-dev && id agent-test
  ls -ld $AGENT_HOME $AGENT_HOME/upload_files $AGENT_HOME/api_keys $AGENT_HOME/bin $LOG_DIR
  sudo -iu agent-admin crontab -l
SUMMARY
}

main "$@"
