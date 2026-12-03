#!/usr/bin/env bash
# Keep connector-named config in sync with where each monitor is plugged in.
#
# The screens can sit on the GPU (card1: DP-1..3, HDMI-A-1) or on the
# motherboard (card0: DP-4, DP-5, HDMI-A-2), and the connector name changes
# with the port. hypr/monitors.lua matches screens by EDID description, but
# the desktops/workspace/wallpaper/lock-screen state is keyed by connector
# name. This maps each saved monitor's description (settings-desktops.json
# stores name + desc) to the connector it is on right now and renames it
# everywhere. Swaps (A<->B) are safe: every rename goes through a
# placeholder first.
#
# Run by hypr/monitor-ports.lua at startup and on every monitor hotplug.
# Does nothing when everything already matches.
#
#   monitor-ports.sh            sync, reload Hyprland if anything changed
#   monitor-ports.sh --dry-run  only print the renames it would do

set -euo pipefail

dry=false; [[ ${1:-} == --dry-run ]] && dry=true

state="$HOME/.local/state/quickshell"
desktops="$state/settings-desktops.json"
wallpaper="$state/settings-wallpaper.json"
lock="$HOME/.config/noxeuxlock/settings.json"
hypr="$HOME/.config/hypr"
lua_files=("$hypr/workspaces.lua" "$hypr/desktops-data.lua" "$hypr/workspace-apps.lua")

[[ -r $desktops ]] || exit 0
live=$(hyprctl monitors all -j) || exit 0

# [{from, to}] for every saved monitor that is connected under another name
map=$(jq -c --argjson live "$live" '
    [ .monitors[] | select(.desc != null and .desc != "") as $m
      | ($live | map(select(.description == $m.desc)) | first | .name) as $now
      | select($now != null and $now != $m.name)
      | { from: $m.name, to: $now } ]' "$desktops")

[[ $map == "[]" ]] && exit 0

echo "monitor-ports: $(jq -r 'map("\(.from) -> \(.to)") | join(", ")' <<<"$map")"
$dry && exit 0

# write a file only through a temp copy, so a jq failure never truncates it
jq_inplace() {
    local file=$1; shift
    [[ -f $file ]] || return 0
    local tmp; tmp=$(mktemp "$file.XXXXXX")
    if jq "$@" "$file" >"$tmp"; then mv "$tmp" "$file"; else rm -f "$tmp"; return 1; fi
}

# JSON: rename via a lookup on the original value, which is swap-safe as is
ren='def ren($m): . as $n | ($m | map(select(.from == $n)) | first | .to) // $n;'

jq_inplace "$desktops" --argjson m "$map" "$ren"' .monitors |= map(.name |= ren($m))'

jq_inplace "$lock" --argjson m "$map" "$ren"'
    (if .mainMonitor then .mainMonitor |= ren($m) else . end)
    | (if .keepPowered then .keepPowered |= map(ren($m)) else . end)'

# wallpaper picks: the new name takes the old name's picture
jq_inplace "$wallpaper" --argjson m "$map" '
    . as $o | reduce $m[] as $p (.; if $o[$p.from] then .[$p.to] = $o[$p.from] else . end)'

# Lua files written by the Settings app: whole-word connector renames
args1=() args2=() i=0
while IFS=$'\t' read -r from to; do
    f=${from//-/\\-}
    args1+=(-e "s/\\b$f\\b/@@MONITOR_PORT_$i@@/g")
    args2+=(-e "s/@@MONITOR_PORT_$i@@/$to/g")
    i=$((i + 1))
done < <(jq -r '.[] | "\(.from)\t\(.to)"' <<<"$map")
for f in "${lua_files[@]}"; do
    [[ -f $f ]] && sed -i "${args1[@]}" "${args2[@]}" "$f"
done

hyprctl reload >/dev/null
# wallpapers are per connector too
wall="$HOME/.config/quickshell/noxeuxlock/scripts/wallpaper.sh"
[[ -x $wall ]] && "$wall" apply >/dev/null 2>&1 || true
