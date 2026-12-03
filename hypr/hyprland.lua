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
-- GPU vs motherboard ports: re-sync connector-named state on hotplug.
require("hypr.monitor-ports")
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

-- HyprQuickFrame "Text" viewer (~/.config/quickshell/HyprQuickFrame/
-- components/TextViewer.qml): select OCR'd words on the snip. Float it
-- centered like an editor popup instead of tiling it.
o.window({ title = "^HyprQuickFrame Text$" }, { float = true, center = true })


-- Quickshell desktop switcher (~/.config/quickshell/panels/panels/
-- WorkspacePanel.qml): no layer animation. The surface resizes when its
-- desktop grid opens/closes, and Hyprland's layersIn/layers animation
-- replays on every resize -- the whole surface, monitor buttons included,
-- visibly zoomed in, reading as the buttons being "recreated". Same rule
-- Omarchy applies to its own bar (default/hypr/apps/omarchy-shell.lua).
hl.layer_rule({ match = { namespace = "^panels-workspaces$" }, no_anim = true, animation = "none" })
-- GPUs: don't set AQ_DRM_DEVICES. Monitors can sit on the RX 9070 (card1)
-- or the motherboard iGPU (card0) in any mix, so Hyprland must open both.
-- With no list, aquamarine renders on the boot_vga GPU (the RX 9070) and
-- the iGPU only scans out. Limiting it to /dev/dri/igpu (2026-11) made
-- every RX 9070 port go dark. Both screens on the iGPU has caused a kernel
-- panic before (optc31_disable_crtc REG_WAIT timeout), so keep at least
-- one on the RX 9070.

-- Troubleshooting note (2026-11-10): Discord "Error 2012" when watching a stream.
-- Symptom: the stream connects, but the video never shows and it times out
-- (renderer_js.log: video-stream-receiver-ready-timeout; discord-webrtc_0:
-- "avcodec_open2 error" / "Failed to initialize decoder" for H264).
-- Cause: Discord's software H264 decoder (OpenH264) wasn't in its cache.
-- The client wanted libopenh264-2.5.1-linux64.7.so, but only
-- libopenh264-2.7.0-linux64.8.so had been downloaded. Toggling hardware
-- acceleration doesn't help.
-- Fix: delete the cache folder so Discord re-downloads the right version:
--   flatpak kill com.discordapp.Discord
--   rm -rf ~/.var/app/com.discordapp.Discord/config/discord/discord_asset_cache/openh264
--   flatpak run com.discordapp.Discord
-- Fallback: get the version Discord asks for from
--   http://ciscobinary.openh264.org/libopenh264-<ver>-linux64.<n>.so.bz2
-- and bunzip2 it into that openh264 folder.
