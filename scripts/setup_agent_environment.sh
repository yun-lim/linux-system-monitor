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

  sshd -t
  systemctl restart ssh 2>/dev/null || systemctl restart sshd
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
  systemctl enable --now ufw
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

  # Ubuntu 22.04는 홈 디렉토리가 750이라 dev/test가 $AGENT_HOME까지 들어갈 수 없다.
  # 목록 보기(r) 없이 통과(x)만 agent-common에 허용한다.
  setfacl -m g:agent-common:--x "$(dirname "$AGENT_HOME")"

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
  # 제공 앱(linux_pbl_v2)은 AGENT_KEY_PATH를 "디렉토리"로 받고 그 안의 secret.key를 읽는다.
  # 미션 문서의 파일명(t_secret.key)을 원본으로 두고, 앱이 찾는 이름은 심볼릭 링크로 맞춘다.
  ln -sfn t_secret.key "$AGENT_HOME/api_keys/secret.key"
  chown -h agent-admin:agent-core "$AGENT_HOME/api_keys/secret.key"

  install -o agent-dev -g agent-core -m 750 "$REPO_ROOT/bin/monitor.sh" "$AGENT_HOME/bin/monitor.sh"

  local app_bin
  case "$(uname -m)" in
    aarch64|arm64) app_bin="agent-app-linux-arm64" ;;
    *) app_bin="agent-app-linux-x86" ;;
  esac
  if [ -f "$REPO_ROOT/agent-app/$app_bin" ]; then
    install -o agent-admin -g agent-admin -m 750 "$REPO_ROOT/agent-app/$app_bin" "$AGENT_HOME/$app_bin"
  else
    echo "[WARN] $REPO_ROOT/agent-app/$app_bin 이 없습니다. agent-app.zip을 agent-app/에 풀어 두세요." >&2
  fi

  cat > /etc/profile.d/agent-app.sh <<ENV
export AGENT_HOME=$AGENT_HOME
export AGENT_PORT=$AGENT_PORT
export AGENT_UPLOAD_DIR=$AGENT_HOME/upload_files
export AGENT_KEY_PATH=$AGENT_HOME/api_keys
export AGENT_LOG_DIR=$LOG_DIR
ENV
  chmod 644 /etc/profile.d/agent-app.sh
}

configure_cron() {
  local cron_line="* * * * * $AGENT_HOME/bin/monitor.sh >> $LOG_DIR/monitor-cron.out 2>&1"
  local current
  current="$(mktemp)"
  crontab -u agent-admin -l > "$current" 2>/dev/null || true
  grep -F "$AGENT_HOME/bin/monitor.sh" "$current" >/dev/null || printf '%s\n' "$cron_line" >> "$current"
  # 임시 파일은 root 소유(600)라 agent-admin이 못 읽으므로 표준입력으로 넘긴다.
  crontab -u agent-admin - < "$current"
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
