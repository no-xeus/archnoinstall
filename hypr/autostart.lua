-- Extra autostart processes.
-- Using o.exec_on_start (not o.launch_on_start) since the latter wraps
-- commands in "uwsm-app --", and uwsm isn't installed on this system.

-- noxeuxlock login splash first, so it covers the desktop while the rest
-- starts (black screen, theme-default wallpaper, bar popping in). It also
-- sets the per-screen wallpapers (scripts/wallpaper.sh apply --login).
-- Once per session: a reload doesn't show it again.
o.exec_on_start(os.getenv("HOME") .. "/.config/quickshell/noxeuxlock/scripts/splash.sh")

o.exec_on_start("waybar")

-- Notification daemon: mako owned org.freedesktop.Notifications here until
-- 2026-08-22, when it was replaced by Quickshell's own NotificationServer
-- (qs -c panels, see ~/.config/quickshell/panels/panels/NotificationState.qml)
-- so notifications could get a themed panel + bell button instead of mako's
-- own popups. Only one process can own that D-Bus name at a time, so mako
-- must stay off -- see ~/.config/waybar/README.md's notification center
-- section for the full writeup.

-- qs -c panels / qs -c settings run as systemd --user services (see
-- ~/.config/systemd/user/quickshell-{panels,settings}.service) instead of
-- being launched directly, so a QML crash gets Restart=on-failure instead
-- of silently leaving the bar shelf/settings app dead until next reload.
-- `restart` (not `start`) so re-running this on a `hyprctl reload` also
-- picks up a unit file edit instead of a no-op on an already-running unit.
o.exec_on_start("systemctl --user restart quickshell-panels.service quickshell-settings.service")

-- Quickshell's Bluetooth backend (Quickshell.Bluetooth) never registers a
-- BlueZ pairing agent, so bluetoothd rejects any device that needs an
-- authentication step (every HID controller/keyboard) with "Authentication
-- attempt without agent". bt-agent (bluez-tools) fills that gap by
-- registering itself as the default agent; NoInputNoOutput auto-accepts
-- (just-works) since nothing here can show a PIN prompt anyway.
o.exec_on_start("systemctl --user restart bt-agent.service")

-- xdg-desktop-portal-hyprland needs WAYLAND_DISPLAY/XDG_CURRENT_DESKTOP in its
-- D-Bus activation environment to offer screen share (e.g. to Discord); without
-- this re-import it can start before Hyprland sets them and never see them.
o.exec_on_start("dbus-update-activation-environment --systemd WAYLAND_DISPLAY XDG_CURRENT_DESKTOP")

-- noxeuxlock lock screen + its logind bridge (~/.config/quickshell/noxeuxlock).
-- `start`, not `restart` like the units above: restarting the locker on a
-- `hyprctl reload` while the screen is locked would flash the lockdead
-- screen before it re-locks. Unit edits need a manual restart instead.
o.exec_on_start("systemctl --user start noxeuxlock.service noxeuxlock-watch.service")
