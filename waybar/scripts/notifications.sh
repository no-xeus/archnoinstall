#!/usr/bin/env bash
# Waybar custom/notifications module, backed by Quickshell's
# NotificationServer (see ~/.config/quickshell/panels/panels/
# NotificationState.qml, which owns the D-Bus name previously held by
# mako). Reads the status file that state writes on every mode/unread/
# flicker change; this script never touches D-Bus directly.
set -euo pipefail

STATUS_FILE="$HOME/.local/state/quickshell/notifications-status.json"

json_escape() {
  local s=${1//\\/\\\\}
  s=${s//\"/\\\"}
  printf '%s' "$s"
}

status() {
  local mode unread flicker
  if [[ -r "$STATUS_FILE" ]] && read -r mode unread flicker < <(
    python3 -c '
import json, sys
try:
    d = json.load(open(sys.argv[1]))
    print(d.get("mode", "display"), int(d.get("unread", 0)), str(bool(d.get("flicker", False))).lower())
except Exception:
    print("display 0 false")
' "$STATUS_FILE" 2>/dev/null
  ); then
    :
  else
    mode="display"; unread=0; flicker="false"
  fi

  local icon tooltip
  local -a classes=()
  if [[ "$mode" == "muted" ]]; then
    icon=$'\xef\x87\xb6'   # fa-bell-slash
    classes+=("muted")
  else
    icon=$'\xef\x83\xb3'   # fa-bell
  fi

  if (( unread > 0 )); then
    tooltip="$unread unread"
    classes+=("unread")
  else
    tooltip="No notifications"
  fi

  if [[ "$flicker" == "true" ]]; then
    classes+=("flicker")
  fi

  local class_json="[]"
  if (( ${#classes[@]} > 0 )); then
    class_json=$(printf '"%s",' "${classes[@]}")
    class_json="[${class_json%,}]"
  fi

  printf '{"text":"%s","tooltip":"%s","class":%s}\n' \
    "$icon" "$(json_escape "$tooltip")" "$class_json"
}

toggle_mute() {
  qs ipc -c panels call notifications toggleMute
}

case "${1:-status}" in
  status) status ;;
  toggle-mute) toggle_mute ;;
  *)
    echo "usage: notifications.sh {status|toggle-mute}" >&2
    exit 1
    ;;
esac
