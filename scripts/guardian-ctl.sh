#!/usr/bin/env bash
# guardian-ctl.sh — start, stop and install the rexcraft guardian daemon

set -euo pipefail
umask 077

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
DAEMON_SCRIPT="$REPO_DIR/daemons/guardian.lua"
# shellcheck source=lib.sh
. "$SCRIPT_DIR/lib.sh"

CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/rexcraft"
PID_FILE="$CACHE_DIR/guardian.pid"
LOG_FILE="$CACHE_DIR/guardian.log"
STATUS_FILE="$CACHE_DIR/guardian-status.json"
LABEL="com.rexcraft.guardian"
PLIST_PATH="$HOME/Library/LaunchAgents/$LABEL.plist"

mkdir -p "$CACHE_DIR"
chmod 700 "$CACHE_DIR"

read_pid() { cat "$PID_FILE" 2>/dev/null || true; }

is_running() {
  local pid
  pid="$(read_pid)"
  case "$pid" in ''|*[!0-9]*) return 1 ;; esac
  case "$(ps -p "$pid" -o command= 2>/dev/null)" in
    *guardian.lua*) return 0 ;;
    *) return 1 ;;
  esac
}

launchd_loaded() { is_macos && launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1; }

xml_escape() { sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }

cmd_start() {
  if launchd_loaded; then
    echo "guardian is managed by launchd ($LABEL); not starting a second copy"
    return 0
  fi
  if is_running; then
    echo "guardian already running (pid $(read_pid))"
    return 0
  fi
  if [ -f "$LOG_FILE" ] && [ "$(wc -c < "$LOG_FILE")" -gt 1048576 ]; then
    mv -f "$LOG_FILE" "$LOG_FILE.1"
  fi
  local rex_bin pid
  local -a run
  rex_bin="$(find_rex)"
  run=("$rex_bin" "do" "$DAEMON_SCRIPT" --all)
  nohup "${run[@]}" >>"$LOG_FILE" 2>&1 </dev/null &
  pid=$!
  echo "$pid" > "$PID_FILE"
  sleep 0.5
  if kill -0 "$pid" 2>/dev/null; then
    echo "guardian started (pid $pid, log: $LOG_FILE)"
  else
    echo "guardian failed to start; recent log:" >&2
    tail -n 20 "$LOG_FILE" >&2 || true
    rm -f "$PID_FILE"
    return 1
  fi
}

cmd_stop() {
  if launchd_loaded; then
    echo "guardian is managed by launchd: use uninstall-service" >&2
    return 1
  fi
  if ! is_running; then
    rm -f "$PID_FILE"
    echo "guardian is not running"
    return 0
  fi
  local pid
  pid="$(read_pid)"
  kill "$pid" 2>/dev/null || true
  for _ in $(seq 1 25); do
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.2
  done
  if kill -0 "$pid" 2>/dev/null; then
    echo "guardian (pid $pid) did not exit within 5 s" >&2
    return 1
  fi
  rm -f "$PID_FILE"
  echo "guardian stopped (pid $pid)"
}

cmd_restart() {
  if launchd_loaded; then
    launchctl kickstart -k "gui/$(id -u)/$LABEL"
    echo "guardian restarted under launchd ($LABEL)"
    return 0
  fi
  cmd_stop
  cmd_start
}

cmd_status() {
  if launchd_loaded; then
    echo "guardian: running under launchd ($LABEL)"
  elif is_running; then
    echo "guardian: running (pid $(read_pid))"
  else
    echo "guardian: stopped"
    return 1
  fi
  [ -f "$STATUS_FILE" ] && echo "snapshot: $STATUS_FILE"
  return 0
}

cmd_logs() {
  tail -n 40 "$LOG_FILE" 2>/dev/null || echo "(no logs yet)"
}

cmd_install_service() {
  is_macos || { echo "install-service is macOS only" >&2; return 1; }
  local rex_bin i=0 env_block=""
  rex_bin="$(find_rex)"
  if launchd_loaded; then
    launchctl bootout "gui/$(id -u)" "$PLIST_PATH" 2>/dev/null || true
    while launchd_loaded && [ "$i" -lt 25 ]; do sleep 0.2; i=$((i + 1)); done
  fi
  cmd_stop
  mkdir -p "$HOME/Library/LaunchAgents"
  if [ -n "${XDG_CONFIG_HOME:-}" ] || [ -n "${XDG_CACHE_HOME:-}" ] || [ -n "${REXCRAFT_CONFIG:-}" ]; then
    env_block="  <key>EnvironmentVariables</key>
  <dict>"
    [ -n "${XDG_CONFIG_HOME:-}" ] && env_block="$env_block
    <key>XDG_CONFIG_HOME</key><string>$(printf '%s' "$XDG_CONFIG_HOME" | xml_escape)</string>"
    [ -n "${XDG_CACHE_HOME:-}" ] && env_block="$env_block
    <key>XDG_CACHE_HOME</key><string>$(printf '%s' "$XDG_CACHE_HOME" | xml_escape)</string>"
    [ -n "${REXCRAFT_CONFIG:-}" ] && env_block="$env_block
    <key>REXCRAFT_CONFIG</key><string>$(printf '%s' "$REXCRAFT_CONFIG" | xml_escape)</string>"
    env_block="$env_block
  </dict>
"
  fi
  cat > "$PLIST_PATH" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>$(printf '%s' "$rex_bin" | xml_escape)</string>
    <string>do</string>
    <string>$(printf '%s' "$DAEMON_SCRIPT" | xml_escape)</string>
    <string>--all</string>
  </array>
${env_block}  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <dict>
    <key>SuccessfulExit</key>
    <false/>
  </dict>
  <key>Umask</key>
  <integer>63</integer>
  <key>StandardOutPath</key>
  <string>$(printf '%s' "$LOG_FILE" | xml_escape)</string>
  <key>StandardErrorPath</key>
  <string>$(printf '%s' "$LOG_FILE" | xml_escape)</string>
</dict>
</plist>
PLIST
  launchctl bootout "gui/$(id -u)" "$PLIST_PATH" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$PLIST_PATH"
  echo "Installed LaunchAgent: $PLIST_PATH"
}

cmd_uninstall_service() {
  if [ ! -f "$PLIST_PATH" ]; then
    echo "LaunchAgent not installed"
    return 0
  fi
  launchctl bootout "gui/$(id -u)" "$PLIST_PATH" 2>/dev/null || true
  rm -f "$PLIST_PATH"
  echo "Removed LaunchAgent: $PLIST_PATH"
}

case "${1:-status}" in
  start)                                   cmd_start ;;
  stop)                                    cmd_stop ;;
  restart)                                 cmd_restart ;;
  status)                                  cmd_status ;;
  logs)                                    cmd_logs ;;
  install-service|install-launchd)         cmd_install_service ;;
  uninstall-service|uninstall-launchd)     cmd_uninstall_service ;;
  *)
    echo "Usage: $0 {start|stop|restart|status|logs|install-service|uninstall-service}" >&2
    exit 2
    ;;
esac
