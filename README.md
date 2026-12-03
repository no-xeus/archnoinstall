# archnoinstall: dotfiles

Hyprland desktop config (Hyprland Lua config, Waybar, Quickshell, kitty, nvim, …).

## Planned: moving the shell from Quickshell to EWW or Astal

The custom shell is currently written in **Quickshell** (QML). It will be
rewritten in either **EWW** or **Astal** (AGS). Both will be tried, and the
one that works out better will replace Quickshell.

### Branches

Two new branches will be created from `main`:

| Branch  | Toolkit | Language |
|---------|---------|----------|
| `eww`   | [EWW](https://github.com/elkowar/eww) (ElKowars wacky widgets) | yuck + SCSS, scripts in bash |
| `astal` | [Astal / AGS](https://github.com/Aylur/astal) | TypeScript (GJS) + GTK |

`main` keeps the working Quickshell setup until one of the two branches is
ready to replace it. The other branch will then be dropped or archived.

### What has to be rewritten

The Quickshell components that need an equivalent in each branch:

- `quickshell/panels/`: bar shelf, menu, clipboard, network and notification
  center (currently owns `org.freedesktop.Notifications`)
- `quickshell/settings/`: settings app
- `quickshell/noxeuxlock/`: login splash and lock screen
- `quickshell/HyprQuickFrame/`

Not every part has to be rebuilt in the new toolkit: existing standalone tools
(e.g. hyprlock for the lock screen, Waybar for the bar) are acceptable where
they fit better.

### Context

The new setup is also meant to run on **Void Linux** (runit, no systemd), so
the shell should not depend on `systemctl --user` units. Services such as
the panels, the bt-agent and the lock watcher need runit / turnstile user
services or a plain `exec-once` instead.
