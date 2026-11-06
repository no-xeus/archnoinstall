# omarchy Hyprland+theme migration — action log (2026-08-20)

## Removed
- pkg: caelestia-shell, caelestia-cli (sudo pacman -Rns)
- orphaned deps auto-removed: ttf-rubik-vf, libcava, python-materialyoucolor
- NOT removed (installed explicit, now unused): quickshell-git
- backups (not deleted): ~/.config/hypr.bak-20260820 ; ~/.config-caelestia-backup-20260820/{gtk-3.0,gtk-4.0,kitty,btop}

## Source
repo: basecamp/omarchy, branch quattro
sparse-checkout: default/hypr default/themed/hyprland.lua.tpl themes bin config/hypr
clone path: /tmp/claude-1000/-home-anza-Projects/5520a9e5-8c66-4f9e-969c-e6faa041709a/scratchpad/omarchy-src
staging path: /tmp/claude-1000/-home-anza-Projects/5520a9e5-8c66-4f9e-969c-e6faa041709a/scratchpad/omarchy-stage

## Installed: /usr/share/omarchy (sudo, root:root)
- default/hypr/**  (all, autostart.lua replaced — see Modified)
- default/themed/hyprland.lua.tpl  (only this .tpl; rest of app-theming templates excluded)
- themes/**  (all 22: catppuccin catppuccin-latte ethereal everforest flexoki-light gruvbox hackerman kanagawa last-horizon lumon lupine matte-black miasma nord osaka-jade retro-82 ristretto rose-pine solitude tokyo-night vantablack white)
- bin/ (self-contained, verified no omarchy-shell dep):
  omarchy-restart-hyprctl, omarchy-theme-color, omarchy-theme-set-templates,
  omarchy-hyprland-toggle, omarchy-hyprland-toggle-enabled, omarchy-hyprland-toggle-disabled,
  omarchy-hyprland-window-pop, omarchy-hyprland-window-gaps-toggle, omarchy-hyprland-window-close-all,
  omarchy-hyprland-workspace-layout-toggle, omarchy-hyprland-focus-app, omarchy-hyprland-window-width,
  omarchy-hyprland-window-single-square-aspect-toggle, omarchy-hyprland-window-tiled-fullscreen-toggle,
  omarchy-hyprland-session-locked, omarchy-hyprland-reload-guard
- bin/omarchy-theme-set — CUSTOM (not upstream), see Custom scripts
- EXCLUDED bin/omarchy-hyprland-monitor-* (laptop clamshell/hotplug family): depends on
  missing omarchy-hw-laptop / omarchy-monitor-clamshell / omarchy-monitor-modeless; not
  applicable (fixed dual desktop monitor setup, no laptop lid).

## Installed: ~/.config/hypr (overwrote prior caelestia-era files, backed up first)
- from config/hypr/: hyprland.lua, .luarc.json, input.lua, bindings.lua, looknfeel.lua,
  hyprsunset.conf, xdph.conf, autostart.lua (stub)
- monitors.lua, monitors.conf — KEPT from backup (real nwg-displays layout: DP-2 + HDMI-A-2),
  NOT overwritten by omarchy's generic auto-detect stub
- removed (unused by omarchy require chain, preserved in hypr.bak-20260820):
  scheme/, workspaces.lua, workspaces.conf

## Modified from upstream
- default/hypr/autostart.lua: dropped omarchy-launch-shell, omarchy-provision-first-run,
  omarchy-powerprofiles-init, udiskie, omarchy-hook post-boot (all omarchy-shell/unavailable-bin
  dependent). Kept systemd env import, dbus-update-activation-environment. Added swaybg exec-once
  reading ~/.local/state/omarchy/current/background.

## Custom scripts (not upstream)
- /usr/share/omarchy/bin/omarchy-theme-set — trimmed theme switcher.
  Logic: stage themes/<name>/* into ~/.local/state/omarchy/current/next-theme,
  export PATH+=$OMARCHY_PATH/bin, run omarchy-theme-set-templates (real upstream script,
  unmodified) with `|| true` (upstream exits 1 harmlessly when theme has no shell.toml,
  e.g. tokyo-night only has shell.lock.toml — confirmed benign after tracing), mv to
  current/theme, symlink first backgrounds/* file to current/background, restart swaybg,
  hyprctl reload.
  Bug fixed during install: first version didn't export PATH before invoking
  omarchy-theme-set-templates -> omarchy-theme-color: command not found -> unresolved
  {{ placeholders }} silently degraded to literal fallback text (e.g. accent border
  rendered as literal string "accent", Hyprland rejected it as invalid color).
  Second bug: `set -euo pipefail` treated omarchy-theme-set-templates's own benign
  exit-1 (shell.toml-missing edge case) as fatal, aborting before the mv step, so a
  stale/broken theme dir stayed live even though rendering had actually succeeded in
  next-theme/. Fixed by tracing with bash -x and adding `|| true` around that call.

## State dirs created (~/.local/state/omarchy)
- toggles/hypr/flags.lua (placeholder required by default/hypr/toggles.lua require_all)
- current/theme, current/next-theme (transient), current/background (symlink),
  current/theme.name

## New package
- swaybg (sudo pacman -S --needed swaybg) — wallpaper daemon, no wallpaper daemon existed before

## Active state at end of session
- theme: tokyo-night (colors verified resolved, e.g. active_border_color = "#7aa2f7")
- background: themes/tokyo-night/backgrounds/0-winding-road.webp via swaybg
- verified: hyprctl reload clean (no lua/config errors in log), monitors DP-2+HDMI-A-2 intact,
  omarchy-hyprland-window-gaps-toggle functional (writes/removes
  ~/.local/state/omarchy/toggles/hypr/window-no-gaps.lua)
- theme switch cmd: omarchy-theme-set <name>  (needs OMARCHY_PATH=/usr/share/omarchy +
  PATH containing /usr/share/omarchy/bin — both set automatically inside the real Hyprland
  session via default/hypr/envs.lua; must export manually if testing from a plain shell)

## Explicitly out of scope / not ported
omarchy-shell (quickshell UI), live app retheming (gnome/vscode/obsidian/browser/keyboard/
foot/tmux/btop/helix/opencode/claude), omarchy-launch-webapp/app-launcher bindings (no-op,
binaries absent), first-run provisioning, omarchy-hook, notification-send (no notification
daemon installed — omarchy-notification-send calls in ported scripts fail silently, non-fatal)

## In progress / interrupted
- waybar: omarchy (quattro/v4.x, current default branch) no longer ships a waybar config —
  replaced by omarchy-shell. Confirmed present in prior major version tag v3.8.4:
  config/waybar/{config.jsonc,style.css}, default/waybar/**, default/themed/waybar.css.tpl,
  themes/{catppuccin,lumon,retro-82}/waybar.css, bin/omarchy-{refresh,restart,toggle}-waybar.
  Not yet fetched/ported — task paused here.
