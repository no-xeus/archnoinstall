-- Learn how to configure Hyprland: https://wiki.hypr.land/Configuring/Start/

-- Omarchy's bootstrap keeps path setup out of this user config.
dofile((os.getenv("OMARCHY_PATH") or "/usr/share/omarchy") .. "/default/hypr/bootstrap.lua")

-- Disable all Omarchy default bindings. Add your own in hypr/bindings.lua.
-- omarchy_default_bindings = false
--
-- Or disable only bindings for Omarchy's preinstalled apps/web apps while
-- keeping core window-manager bindings:
-- omarchy_preinstalled_bindings = false

-- Load Omarchy defaults.
require("default.hypr.omarchy")

-- Put your personal overrides in these files. They're loaded after Omarchy's
-- defaults so package updates can improve the defaults without rewriting your
-- ~/.config/hypr files.
require("hypr.monitors")
require("hypr.workspaces")
require("hypr.workspace-apps")
require("hypr.audio-shortcuts")
require("hypr.quicksound-shortcuts")
require("hypr.input")
require("hypr.bindings")
-- Per-monitor desktops (SUPER+N = desktop N of the focused monitor, ...).
-- After hypr.bindings: it replaces Omarchy's global workspace binds.
require("hypr.desktops")
require("hypr.looknfeel")
require("hypr.autostart")

-- Toggle config flags dynamically.
require("default.hypr.toggles")

-- Add any other personal Hyprland configuration below.
-- o.window("qemu", { workspace = "5" })


-- Quickshell desktop switcher (~/.config/quickshell/panels/panels/
-- WorkspacePanel.qml): no layer animation. The surface resizes when its
-- desktop grid opens/closes, and Hyprland's layersIn/layers animation
-- replays on every resize -- the whole surface, monitor buttons included,
-- visibly zoomed in, reading as the buttons being "recreated". Same rule
-- Omarchy applies to its own bar (default/hypr/apps/omarchy-shell.lua).
hl.layer_rule({ match = { namespace = "^panels-workspaces$" }, no_anim = true, animation = "none" })
