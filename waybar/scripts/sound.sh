#!/usr/bin/env bash
# Waybar custom/sound module, backed by soundctl (~/Projects/soundctl).
set -euo pipefail

SOUNDCTL="$HOME/Projects/soundctl/soundctl"

# Reads the default sink line once per invocation: "<index>\t<pct>\t<muted>\t<label>"
read_status() {
  IFS=$'\t' read -r index pct muted label < <("$SOUNDCTL" sink-status)
}

json_escape() {
  local s=${1//\\/\\\\}
  s=${s//\"/\\\"}
  printf '%s' "$s"
}

status() {
  if ! read_status; then
    printf '{"text":"! --","tooltip":"soundctl: no default output","class":"error"}\n'
    return
  fi

  local icon class
  if [[ $muted == "true" ]] || (( pct == 0 )); then
    icon=$'\xef\x80\xa6'   # fa-volume-off
    class="muted"
  elif (( pct < 40 )); then
    icon=$'\xef\x80\xa7'   # nf-fa-volume_down
    class="normal"
  else
    icon=$'\xef\x80\xa8'   # nf-fa-volume_up
    class="normal"
  fi

  printf '{"text":"%s","tooltip":"%s: %s%%%s","class":"%s","percentage":%s}\n' \
    "$icon" \
    "$(json_escape "$label")" "$pct" "$([[ $muted == "true" ]] && echo " (muted)")" \
    "$class" "$pct"
}

toggle_mute() {
  read_status
  "$SOUNDCTL" sink-mute "$index" toggle
}

change_volume() {
  local delta=$1
  read_status
  local new=$(( pct + delta ))
  (( new < 0 )) && new=0
  (( new > 150 )) && new=150
  "$SOUNDCTL" sink-volume "$index" "$new"
}

case "${1:-status}" in
  status) status ;;
  toggle-mute) toggle_mute ;;
  vol-up) change_volume 5 ;;
  vol-down) change_volume -5 ;;
  mixer) exec kitty --title soundctl -e "$SOUNDCTL" ;;
  *)
    echo "usage: sound.sh {status|toggle-mute|vol-up|vol-down|mixer}" >&2
    exit 1
    ;;
esac
