-- Re-sync connector-named state (desktops, workspace rules, wallpaper, lock
-- screen) to whichever ports the monitors are on -- GPU or motherboard.
-- See scripts/monitor-ports.sh. Monitor modes/positions themselves are
-- matched by description in monitors.lua and need no syncing.

local script = os.getenv("HOME") .. "/.config/hypr/scripts/monitor-ports.sh"

o.exec_on_start(script)

hl.on("monitor.added", function()
  hl.exec_cmd(script)
end)
