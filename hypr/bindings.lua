-- Keep only your personal keybinding overrides here. Add new bindings or
-- unbind defaults before replacing them.

-- See current bindings and descriptions:
--   omarchy menu keybindings --print

-- To disable every Omarchy default binding, set this in
-- ~/.config/hypr/hyprland.lua before require("default.hypr.omarchy"), then add
-- only the bindings you want below:
--   omarchy_default_bindings = false

-- To disable all preinstalled app/webapp bindings, set:
--   omarchy_preinstalled_bindings = false

-- Add a new binding.
-- o.bind("SUPER + SHIFT + R", "SSH", "alacritty -e ssh your-server")

-- Change an existing binding by unbinding it first, then binding the key again.
-- This example changes SUPER+SPACE from the launcher to the Omarchy root menu.
-- hl.unbind("SUPER + SPACE")
-- o.bind("SUPER + SPACE", "Omarchy menu", "omarchy-menu toggle root")

-- Disable a default binding without replacing it.
-- hl.unbind("SUPER + SHIFT + B")

-- Logitech MX Keys examples:
-- o.bind("SUPER + SHIFT + S", nil, "omarchy-capture-screenshot")
-- o.bind("SUPER + H", nil, "voxtype record toggle")
-- o.bind("SUPER + PERIOD", nil, "omarchy-shell shell toggle omarchy.emojis")

-- Settings app popup (qs -c settings, autostarted hidden -- see autostart.lua).
-- NOT comma: Omarchy's default bindings already own SUPER+comma (and its
-- SHIFT/CTRL/ALT variants) for notification dismiss/history -- see
-- /usr/share/omarchy/default/hypr/bindings/utilities.lua. A first attempt
-- used "SUPER + COMMA" (uppercase), which xkbcommon does not treat as the
-- same keysym as "comma" (the file above has the exact same warning) --
-- Hyprland registered it as a separate, unreachable binding that no
-- physical key press could ever trigger.
-- Trailing "" is required, not decorative: shell.qml's IpcHandler declares
-- `function toggle(section: string)` with no default, so `qs ipc` enforces
-- it as a required positional arg and rejects a bare no-arg call with
-- "Too few arguments provided" -- found while wiring the Settings .desktop
-- entry, which hit the exact same call. An empty string is falsy in the
-- handler's own `if (section && ...)` check, so it's a true no-op section.
o.bind("SUPER + I", "Settings", 'qs ipc -c settings call settings toggle ""')

-- Rebind app-launch keys directly to real installed binaries. The omarchy
-- defaults route these through omarchy-launch-* / uwsm-app, neither of which
-- is installed on this system (see ~/Projects/custom_arch/omarchy-hypr-migration-README.md),
-- so they silently did nothing. Window-management binds (close, focus,
-- workspace switch, etc.) are native Hyprland dispatchers with no such
-- dependency and already work as-is.
hl.unbind("SUPER + SHIFT + B")
o.bind("SUPER + SHIFT + B", "Browser", "brave-nightly")

hl.unbind("SUPER + C")
o.bind("SUPER + C", "Close window", hl.dsp.window.close())

o.bind("SUPER + A", "Terminal", "kitty")

-- Was "fuzzel" directly. Rebound to the Quickshell center-bar launcher
-- (~/.config/quickshell/panels/panels/LauncherPanel.qml) now that it
-- covers the same app-search-and-launch ground plus settings/files/theme
-- -- having both meant SUPER+R only ever opened one of the two searches
-- users would reach for. Toggles launcherForceOpen in
-- ~/.config/quickshell/panels/shell.qml (separate from the panel's own
-- mouse-hover open state, see that file's comments).
o.bind("SUPER + R", "Launcher", "qs ipc -c panels call panels toggleLauncher")

hl.unbind("SUPER + B")
o.bind("SUPER + B", "Browser", "brave-nightly")

hl.unbind("SUPER + E")
o.bind("SUPER + E", "File Explorer", "noxfm")
-- Default SUPER+SHIFT+S opens the Google Maps webapp (see
-- /usr/share/omarchy/default/hypr/bindings/applications.lua). Rebind it to
-- hyprquickframe for screenshot capture instead.
hl.unbind("SUPER + SHIFT + S")
o.bind("SUPER + SHIFT + S", "Screenshot", "hyprquickframe")
-- Same tool opened in "Text" (OCR) mode: select a region, its text goes to
-- the clipboard. The tool is forked into ~/.config/quickshell/HyprQuickFrame
-- (overrides the /etc/xdg package copy); OCR lives in scripts/ocr.sh there.
o.bind("SUPER + SHIFT + T", "Copy text from screen", "env HQF_ACTION=ocr hyprquickframe")

-- SUPER+L locks the session (noxeuxlock, ~/.config/quickshell/noxeuxlock/SPEC.md).
-- Goes through logind so every lock path is the same one; noxeuxlock-watch
-- turns the Session.Lock signal into the actual lock. Omarchy had SUPER+L on
-- "Toggle workspace layout" (omarchy-hyprland-workspace-layout-toggle);
-- unbound here, rebind it elsewhere if you used it.
hl.unbind("SUPER + L")
o.bind("SUPER + L", "Lock screen", "loginctl lock-session")
