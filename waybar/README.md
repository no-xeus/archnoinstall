# top bar — dev notes

Reference doc, not prose. For an agent/future-self picking this back up, not for a leisurely read.

## system

- Arch + Omarchy (Hyprland Lua config layer), "standalone Hyprland-only" install — `omarchy-shell`/caelestia-shell deliberately removed by user (unfinished/laggy/limited). Do not reinstall or treat as a dependency.
- Dual monitor: `DP-2` (1920,0 1920x1080), `HDMI-A-2` (0,0 1920x1080), scale 1.0 both.
- `/usr/share/omarchy` is **not pacman-managed** here — hand-trimmed local tree, safe to edit directly with sudo (`omarchy-theme-set` already hand-edited once before this work started).

## components

| component | role | tech |
|---|---|---|
| Waybar | the actual bar surface (`layer: top`) | GTK3/C++, JSON+CSS |
| `qs -c panels` (Quickshell) | popout menu shelf for sound/network/bluetooth/display/notifications, + notification toasts | QML/Qt6 |
| `soundctl` | audio backend for bar readout | Go CLI, `~/Projects/soundctl` |
| Omarchy theme pipeline | pushes palette to both of the above on theme switch | bash |

Notification daemon: **`qs -c panels`'s own `NotificationServer`** owns
`org.freedesktop.Notifications` (2026-08-22, replacing mako -- see
"notification center" section below). Not a separate component/process.

Waybar autostarts directly from `~/.config/hypr/autostart.lua`. `qs -c panels`
runs as a systemd --user service (2026-08-21: `~/.config/systemd/user/
quickshell-panels.service`, `Restart=on-failure`) instead, so a QML crash
gets restarted instead of leaving the shelf dead until the next Hyprland
reload — Hyprland's autostart just does `systemctl --user restart` on it.
Works because the default autostart chain already runs
`dbus-update-activation-environment --systemd --all` on `hyprland.start`,
so the systemd user manager has `WAYLAND_DISPLAY`/
`HYPRLAND_INSTANCE_SIGNATURE` before this unit is started.

## file map

```
~/.config/waybar/
  config.jsonc            bar layout, modules, click/scroll bindings
  style.css                GTK CSS; @imports colors.css; bottom corners
                            deliberately square (border-radius: 10px 10px 0 0)
                            so the Quickshell shelf reads as one continuous
                            shape with the bar, not a floating card
  colors.css                GENERATED, do not hand-edit (Omarchy pipeline)
  scripts/sound.sh          soundctl wrapper -> waybar custom/sound JSON
  scripts/db-meter.py       live peak-dBFS readout of the default sink's
                             monitor stream (parec raw PCM -> struct.unpack
                             peak -> 20*log10 dBFS), streamed continuously
                             as custom/db-meter JSON lines (~100ms cadence,
                             no polling interval) -- a real signal-level
                             number, distinct from custom/sound's volume %
  scripts/bluetooth-toggle.sh   bluetoothctl power on/off toggle
  scripts/notifications.sh  reads ~/.local/state/quickshell/
                             notifications-status.json -> waybar
                             custom/notifications JSON; toggle-mute calls
                             the "notifications" IPC target below

~/.config/quickshell/panels/
  shell.qml                 ShellRoot; IpcHandler target "panels"; Variants
                             over Quickshell.screens -> one MenuPanel per
                             monitor, all driven by one shared currentPanel
                             string (mutual exclusivity) gated per-screen by
                             currentPanelMonitor (a HyprlandMonitor* captured
                             at open time) so only the monitor the click
                             happened on actually shows it -- see "the
                             center launcher" below (same pattern reused for
                             launcherForceOpen/launcherForceOpenMonitor)
  Theme.qml                 QtObject, color properties w/ hex defaults,
                             FileView(colors.json, watchChanges) -> live
                             re-theme, no signal needed (unlike Waybar's
                             CSS @import which needs an explicit SIGUSR2)
  colors.json                GENERATED, do not hand-edit
  components/VolumeSlider.qml   drag-to-set bar, no QtQuick.Controls dep
  panels/MenuPanel.qml       PanelWindow, one per screen; the shelf shape.
                             anchors top+right only (no anchors.left) --
                             implicitWidth hugs content, so the shape runs
                             from wherever the icon cluster sits to the
                             bar's right edge, not the full bar width (see
                             "why a shelf" below, updated 2026-08-21).
  panels/SoundContent.qml    Quickshell.Services.Pipewire, default sink+source
  panels/NetworkContent.qml  Quickshell.Networking (needs NetworkManager
                             daemon active; graceful fallback text if not)
  panels/BluetoothContent.qml   Quickshell.Bluetooth
  panels/DisplayContent.qml     Quickshell.Hyprland monitors (read-only) +
                             Process launching nwg-displays for edits
  panels/NotificationState.qml  QtObject, owns the NotificationServer
                             (Quickshell.Services.Notifications) instance
                             + self-snapshotted history (JS array, NOT a
                             direct binding to trackedNotifications -- see
                             notification center section) + mode
                             ("display"/"minimal"/"muted") +
                             ~/.local/state/quickshell/
                             notifications-status.json bridge to waybar
  panels/NotificationContent.qml   Shelf content: mode switcher, clear-all,
                             history list. Same shape as Sound/Network/
                             BluetoothContent.qml
  panels/NotificationToast.qml  PanelWindow, one per screen -- detached
                             floating popup stack (NOT bar-flush like
                             MenuPanel), display-mode-only toasts
  panels/LauncherPanel.qml      PanelWindow, one per screen; the CENTER-bar
                             hover launcher (bare app search + launch only,
                             see 2026-09-05 note below). Own state, not
                             folded into shell.qml's currentPanel -- see
                             "the center launcher" below.
  panels/LauncherContent.qml    Search box + one result list + the
                             data/process wiring (apps only). Self-contained
                             same as Sound/Network/BluetoothContent.qml.
  scripts/list-apps.py          Hand-rolled .desktop scan -> JSON (no
                             Quickshell.Services.Applications module exists
                             in this box's Quickshell 0.3.0 build)
  scripts/list-themes.py        Omarchy themes' colors.toml -> JSON
                             (accent/background swatch colors + current);
                             used by the settings app's ThemesSection, not
                             the launcher (which dropped theme switching)

/usr/share/omarchy/bin/omarchy-theme-set   EDITED (root, no pacman) —
  copies rendered waybar-colors.css + panels-colors.json into place,
  SIGUSR2's waybar, on every theme switch
~/.config/omarchy/themed/waybar-colors.css.tpl    Omarchy template -> colors.css
~/.config/omarchy/themed/panels-colors.json.tpl   Omarchy template -> colors.json
```

## db-meter (2026-09-06)

`custom/db-meter` (`scripts/db-meter.py`), placed directly right of
`custom/sound` in `modules-right`. The one deliberate exception to the
icon-only convention below -- its entire purpose is showing a live number,
so it's a plain text readout, not an icon. Computes real peak dBFS of the
default sink's own output signal (`parec -d <sink>.monitor`, raw s16le PCM,
`peak/32768` -> `20*log10`, no numpy -- plain `struct.unpack` + Python's
built-in `max`), **not** derived from the volume/gain percentage
`custom/sound` already shows -- muting or lowering volume actually silences
the monitored signal, so it correctly reads `-∞` in that case rather than
just tracking the slider. Streams a fresh JSON line every ~100ms on its own
(no waybar polling `interval`); floor-clamped at -60 dBFS, classes
`normal`/`loud`(>-12dB)/`clip`(>-1dB)/`floor`(silence)/`error` (see
style.css). Re-checks the default sink every ~2s and restarts `parec`
against the new monitor if the output device changed, so it keeps tracking
correctly across device switches without a bar reload.

## interaction map

| module | click | right-click | scroll |
|---|---|---|---|
| _(left slot, empty — Quickshell `WorkspacePanel.qml` draws here)_ | jump to that monitor | open/close its desktop grid | `hl.dsp.focus({workspace:"e±1"})` |
| `custom/sound` | open sound shelf | toggle mute | ±5% volume |
| `custom/db-meter` | — (read-only) | — | — |
| `network` | open network shelf | — | — |
| `bluetooth` | open bluetooth shelf | power toggle | — |
| `custom/display` | open display shelf | — | — |
| `custom/notifications` | open notifications shelf | toggle mute (restores prior mode on un-mute) | — |
| `group/app-menu` (native waybar drawer, NOT quickshell) | reveal system tray (Steam/Discord/etc), click again to hide | — | — |
| center bar (`hyprland/window`) | — (hover-triggered, see below) | — | — |

Rule of thumb established mid-build: **left-click opens the Quickshell panel for anything that has one; right-click is a fast one-step action that doesn't open it.** The center-bar launcher is the one deliberate exception — see below.

## the center launcher

Hover-triggered app search/launcher over the middle of the bar
(`LauncherPanel.qml` + `LauncherContent.qml`). **Stripped to bare app
search on 2026-09-05** — an earlier version also covered Settings-app
sections, recent files, a live filesystem search, a quick theme switcher,
and self-tracked launch history (`LauncherHistory.qml`); all of that (and
the `#app@`/`#settings@`/`#file@` scope syntax, `scripts/search-files.py`,
`scripts/list-recent-files.py`) was removed as unwanted scope creep, kept
out deliberately rather than re-added if this needs to grow again later.
What's left: type, see up to 8 matching installed apps, hit enter or click
to launch. Distinct enough from the click-driven shelf (MenuPanel) that it
isn't just another `currentPanel` value:

- **Hover, not click, opens it.** A `LauncherPanel` is always mapped (transparent,
  `exclusiveZone: -1` so it can overlap Waybar's own row instead of being
  pushed below it like the shelf is — see gotcha 4) as an invisible
  hit-region the same size/position as Waybar's `hyprland/window` module.
  A `HoverHandler` flips `open`; a 220ms close-timer gives room to move
  from the strip into the dropdown without flicker, but is skipped
  entirely while the search field has keyboard focus (see next point).
- **Hover never grabs keyboard focus.** `WlrKeyboardFocus.OnDemand` only
  requests focus on an explicit ask (same as NetworkContent's wifi-password
  field, gotcha 8) — `LauncherContent` deliberately does that only on a
  *click* into the search box, not on `active` becoming true. Auto-focusing
  on hover would silently steal keyboard input from whatever window the
  user is actually typing in the instant the mouse crosses the bar.
- **`hoverOpen` is per-screen state, not `root.currentPanel`/`launcherForceOpen`.**
  Mouse position is incidental — folding it into shared root state would pop
  the launcher open on a monitor the user isn't even looking at, the same
  problem `currentPanel`/`launcherForceOpen` had for a deliberate click/keybind
  (see next point).
- **Monitor-gated, not just shared.** `currentPanel` (the shelf) and
  `launcherForceOpen` (SUPER+R) are still single shared flags in `shell.qml` —
  one click or keypress toggles the same state everywhere, giving mutual
  exclusivity and "one` source of truth" — but `shell.qml` also captures
  `Hyprland.focusedMonitor` into `currentPanelMonitor`/`launcherForceOpenMonitor`
  at the moment each is opened, and every per-screen `MenuPanel`/`LauncherPanel`
  compares that (by identity, via `Hyprland.monitorFor(panel.screen)`) before
  actually rendering. Without this, every monitor opened the panel at once —
  for the launcher specifically, every screen's `LauncherContent` also called
  `forceActiveFocus()` on its own search field simultaneously
  (`autoFocusOnOpen: panel.forceOpen`), racing for the one keyboard focus a
  wlr-layer-shell session can actually grant. Fixed by gating `open`/
  `autoFocusOnOpen` on `forceOpenHere` (`forceOpen && monitorFor(screen) ===
  forceOpenMonitor`) instead of the raw shared `forceOpen`, so only one
  screen's `LauncherContent` ever exists while force-opened. The captured
  monitor is intentionally **not** live-tracked against focus after opening —
  it's set once at open time so a shelf/launcher already open doesn't
  vanish/teleport just because window focus drifts to another monitor while
  the user is still reading it.
- **Height-capped, not width-capped.** Per-user spec: the dropdown may
  never reach past the screen's vertical midpoint. `maxDropHeight:
  screen.height / 2 - barMarginTop - barRowHeight`; a `Flickable` scrolls
  internally past that instead of growing further. Width is fixed (440 +
  28 padding, not animated — same "already at final width" convention as
  MenuPanel) and was **not** asked to be capped.
- **Search:** a bare query fuzzy-matches name/generic-name against the
  installed-apps list only (`scripts/list-apps.py`), capped at 8 results.
  Empty query shows nothing (no idle-state history/recent list anymore).
  No scope syntax, no filesystem walk, no debounce needed — it's a plain
  in-memory array filter.
- **Launching goes through `gtk-launch <desktop-id>`**, not a hand-rolled
  `Exec=` invocation — correctly handles `Terminal=true` and field codes
  without this code needing to parse them.
- **No `Quickshell.Services.Applications`/`DesktopEntries` module exists**
  in this box's Quickshell 0.3.0 build (checked
  `/usr/lib/qt6/qml/Quickshell/Services` — only Greetd/Mpris/
  Notifications/Pam/Pipewire/Polkit/SystemTray/UPower), hence
  `scripts/list-apps.py` hand-scanning `.desktop` files instead. Icons
  resolve via `Quickshell.iconPath()`, which *does* exist.

## why a shelf, not a floating popup

Original ask: bar should "react as one element" when a menu opens, not spawn a detached card. `MenuPanel.qml` therefore:

- anchors `top+right` only, with the **same right margin as the bar** (10, no top margin — see gotcha below) → flush against the bar's right edge and underside on that screen.
- `implicitWidth` hugs content (`loader.item.width + 28`) instead of spanning the full bar — **changed 2026-08-21**: it originally anchored `left+right` too (identical width/x-position as the whole Waybar surface), but that read as an oversized curtain dropping under the entire bar for a ~340px sliver of content. Now the shelf's horizontal extent *is* the content's extent: it runs from wherever the icon cluster (sound/network/bluetooth/display) sits to the bar's right edge, sized per-panel (network/bluetooth shelves are narrower than display's).
- square top corners, rounded bottom, same `theme.background` → still reads as continuous with the bar directly above it, just over a narrower span.
- one shared `currentPanel` string in `shell.qml`, not per-panel local state → opening one closes any other. Gated per-screen by `currentPanelMonitor` (see "the center launcher" above) so it renders only on the monitor that was focused when it was opened, not every monitor at once.
- Only `implicitHeight` is animated (`Behavior`, 90ms `OutCubic`, was 160ms). Anchored top, so growing height reads as the shelf dropping down from the bar's underside — "opens from the top of the bar." `implicitWidth` is deliberately **not** animated: it's already at its final content width the instant the panel appears, so open/switch doesn't look like a diagonal grow from the top-right corner.

## gotchas hit during build (read before touching this again)

1. **Hyprland here is Lua-patched.** `hyprctl dispatch workspace e+1` fails (`hl.dispatch` expects Lua, not classic syntax). Correct form: `hyprctl dispatch 'hl.dsp.focus({ workspace = "e+1" })'`. Confirmed via `~/.config/hypr/bindings/tiling.lua`.
2. **Font Awesome PUA glyphs typed directly sometimes silently drop** when written through the file-edit tooling — file ends up with an empty string instead of the intended icon, no error. Symptom: icon renders blank. Fix used throughout: inject via `python3 -c "... chr(0xF0C9) ..."` and verify with `cat -A` (look for `M-oM-...` triplets), never trust a visual placeholder alone.
3. **QML id/property name self-shadowing.** `Theme { id: theme }` + `Foo { theme: theme }` where `Foo` also declares `property var theme` → the RHS `theme` resolves to `Foo`'s own (unset) property, not the outer id. Silent — no error, just `undefined`, colors fall back to white. Fixed by renaming the outer id (`themeInstance`). If any *ChildContent.qml* is ever added with a `theme` prop assigned from an identically-named outer id, expect this again.
4. **Quickshell `margins.top` is on top of the anchored edge's exclusive-zone offset, not the raw screen edge.** Waybar reserves `margin-top(6) + height(32) = 38px` at the top edge; the panel's own `anchors.top` already starts *after* that reservation. Setting `margins.top: 38` on the panel double-applied it (landed at y=76 instead of y=38). Fix: `margins.top` omitted entirely (0), only `margins.left/right: 10` set. Verify with `hyprctl layers` (compare `namespace: waybar` vs `namespace: panels-menu` y-values) — don't trust a screenshot alone for pixel-exact gaps.
5. **`Quickshell.Networking` needs the NetworkManager daemon actually running** (`systemctl is-active NetworkManager`), not just the `nmcli`/`nmtui` binaries installed. This box manages `eno1` without NM active, so the module logs `Could not find an available backend` and `Networking.devices` stays empty — handled with a visible in-panel message, not a crash. Enabling NM would unlock Wi-Fi list/connect but wasn't done (would change how the box's existing wired connection is managed — a deliberate choice, ask before flipping it).
6. **`qs`/`pkill` launched via this session's shell tooling often reports a spurious non-zero exit code** even on success (backgrounding quirk of the sandboxed bash tool, not a real quickshell failure). Always re-verify with a separate `pgrep -af "qs -c panels"` / log tail rather than trusting the launch command's own exit code.
7. **`soundctl` gained `sink-status`/`source-status`** (`~/Projects/soundctl/main.go`) specifically so the Waybar script wouldn't have to screen-scrape `soundctl list`'s human-formatted output — tab-separated `index\tpct\tmuted\tlabel`, rebuilt with `go build -o soundctl .`.
8. **`WlrLayer.Overlay` + `WlrKeyboardFocus.OnDemand` auto-grabs keyboard focus on map, in Hyprland.** `MenuPanel.qml` originally used `Overlay` (the layer rofi/wofi-style app-launchers use, precisely so Hyprland grants them focus the instant they appear even with on-demand semantics). Symptom this caused: **every Waybar icon needed a real mouse move before it was clickable again** after opening the shelf — Hyprland silently handed keyboard/pointer focus to the panel on map, Waybar (GTK) never got a proper leave/enter to resync its hover+click state, and only a genuine pointer-motion event forced a refocus recompute. Fixed by moving the panel to `WlrLayer.Top` (same layer as Waybar itself, still composites above regular app windows) — `OnDemand` at `Top` only grants focus on an explicit request (see `NetworkContent`'s wifi-password `TextInput.focus:` binding), not merely on becoming visible. Confirmed via `hyprctl layers`: `panels-menu` now lists under "Layer level 2 (top)" next to `waybar`, not "Layer level 3 (overlay)".
9. **`exclusiveZone: -1` (not `0`) is what lets a layer-shell surface overlap another surface's reserved space instead of being pushed past it.** `0` (MenuPanel's value) still gets shoved below Waybar's 38px reservation (gotcha 4); `-1` tells the compositor this surface has no opinion about exclusive zones at all and may overlap them freely — exactly what `LauncherPanel`'s hover-catcher needs to sit *on* the bar's own row. Per the wlr-layer-shell protocol, an unanchored horizontal axis (anchoring `top` only, no `left`/`right`) also centers the surface automatically — confirmed via `hyprctl layers` (`x` landed exactly at `(screen_width - panel_width) / 2` on both monitors with zero extra positioning code).
10. **A `required property` on a `Component` cannot be satisfied by `Loader { onLoaded: item.prop = ... }`.** Assigning after `onLoaded` fires is too late for QML's required-property check at construction time — logs `Required property <x> was not initialized` on every instantiation (harmless-looking WARN, easy to miss, but the property silently stays unset/default forever). Only `Repeater`/`ListView` delegates get to set `required` model-role properties this way (they use a different, earlier initial-property-binding path). Fix: don't mark it `required`, just give it a default (`property string headerText: ""`).
11. **A D-Bus-activatable service (`SystemdService=` in a `/usr/share/dbus-1/services/*.service` file) comes back even after `pkill`ing its process and removing it from autostart.** Hit this replacing mako (see "notification center" section below): `pkill mako` + editing `hypr/autostart.lua`'s `exec_on_start("mako")` line looked sufficient, but mako has its own systemd user unit (`/usr/lib/systemd/user/mako.service`, `BusName=org.freedesktop.Notifications`) wired to D-Bus activation via `fr.emersion.mako.service`. The instant *anything* calls the `Notify` method (or even just queries the name) while it's unclaimed, systemd/dbus auto-respawns it — caught this happening within ~10s of a manual `pkill`, mid-restart of `qs -c panels`, almost certainly triggered by an unrelated app's own notification attempt. Killing the process is not enough for a D-Bus-activatable daemon; the fix is `systemctl --user mask <unit>` (not just `stop`), which is what actually stops the D-Bus activation path. Check `systemctl --user status <name>.service` and `grep SystemdService /usr/share/dbus-1/services/*.service` for any daemon you mean to permanently retire this way.
12. **GTK's CSS engine (waybar's) is not browser CSS** — no `position`/`::before`/`::after`/`content`, despite `@keyframes`/`animation` being supported. A `#custom-notifications.unread::after { content: ""; position: absolute; ... }` badge-dot attempt failed waybar's CSS parse outright (`'position' is not a valid property name`), confirmed the hard way (see notification center section). Also: `@keyframes` rejects a comma-combined selector list (`0%, 100% { ... }` → "Expected closing bracket after keyframes block") — write each percentage as its own block instead. State that can't be conveyed by icon shape (§ icon-only convention) or `color`/`background-color` genuinely has no positioned-badge option here; don't reach for one.
13. **QML/JS object-spread (`{ ...obj, key: val }`) crashes both `qmllint` (silent, exit 255, zero output — a real trap, looks like a tool hang/environment issue, not a syntax error) and this Quickshell build's own JS engine** (`Unexpected token '...'` in the qs log, config fails to load). Array spread (`[a, ...b]`) is fine — only the object form breaks. Use `Object.assign({}, obj, { key: val })` instead; confirmed clean in both qmllint and at runtime. If `qmllint` ever exits 255 with literally no stdout/stderr on a file that looks syntactically fine, suspect this before assuming the tool itself is broken (it also does this on `IpcHandler`'s typed function signatures, e.g. `function f(x: string): void` — a separate, pre-existing qmllint limitation unrelated to real bugs; both are why qmllint is at best a partial check for this codebase, not a gate).

## theme reactivity flow

```
omarchy-theme-set <name>
  -> omarchy-theme-set-templates renders *.tpl (default + ~/.config/omarchy/themed)
     using colors.toml token substitution ({{ token }}, _rgb, _strip, mix(), gradients)
  -> waybar-colors.css.tpl  -> current/theme/waybar-colors.css
  -> panels-colors.json.tpl -> current/theme/panels-colors.json
  -> omarchy-theme-set copies both into ~/.config/waybar/colors.css
     and ~/.config/quickshell/panels/colors.json
  -> waybar: pkill -SIGUSR2 waybar            (explicit reload; GTK CSS
                                                @import isn't file-watched)
  -> quickshell: Theme.qml's FileView(watchChanges: true) picks it up on
     its own, no signal needed
```

## icon-only convention (sound/network/bluetooth/display)

All four utility modules show **icon only**, no text label, on the bar
itself (`custom/db-meter`, added 2026-09-06 right next to `custom/sound`,
is the deliberate exception -- see "db-meter" section below -- since its
whole point is to show a live number, not a state icon) — device/connection detail (essid, ifname, device alias, IP,
volume %) lives in the tooltip instead. State (muted/disconnected/off/
connected) is conveyed by icon shape (sound) or CSS color (network/
bluetooth, existing `.disconnected`/`.disabled`/`.off`/`.connected`
classes), not by swapping in a different icon per state — kept it to
verified glyphs only rather than hunting for a "disabled" variant of each.
Icons: fa-volume-{off,down,up} (`sound.sh`, Free Solid), fa-wifi/
fa-ethernet (`network`, Free Solid), fa-bluetooth-b (`bluetooth`, **Brands**
face, not Free — see `#bluetooth` in style.css), fa-desktop (`custom/display`,
Free Solid, was already icon-only before this pass — just invisible in a
plain-text file view since it's a PUA glyph), fa-bell / fa-bell-slash
(`custom/notifications`, Free Solid — bell-slash is the muted-state icon,
swapped in by `notifications.sh` itself rather than by CSS, since the
bell's *shape* should change when muted, not just its color — the one
utility module that signals state this way; see the notification center
section below).

Glyphs were injected as JSON `\uXXXX` escapes in `config.jsonc` (verified
present in the installed `.otf`s via `fc-query --format='%{charset}'`)
specifically to sidestep gotcha #2 below — raw UTF-8 bytes typed/pasted
through file-edit tooling have silently dropped before.

## icon theme (2026-08-21)

`panels/shell.qml` now starts with `//@ pragma IconTheme Adwaita`. Found and
fixed while adding a `.desktop` entry for the Settings app (see
`~/.config/quickshell/settings/README.md`): `org.gnome.desktop.interface
icon-theme` is set to `Papirus-Dark`, which isn't actually installed on this
box, and `QIcon::fromTheme()` (what `Quickshell.iconPath()`/`hasThemeIcon()`
both call) doesn't fall back to `hicolor`/`Adwaita` here on its own --
confirmed with a throwaway `qs -p some.qml` script calling
`Quickshell.hasThemeIcon()` directly, which returned `false` for *every*
name tried, standard ones included (`network-wired`, `steam`). This was
already silently breaking things before this session: the `Could not load
icon "steam_icon_..."/"com.discordapp.Discord"/"network-wired"` WARNs
already sitting in the qs log (see gotcha 6 area) are this same root cause,
not per-app problems. The pragma pins icon resolution to Adwaita (actually
installed, AdwaitaLegacy backing its non-symbolic icons) app-wide -- fixes
tray/app/launcher icons generally, not just the one that surfaced it.
Re-verified after: every name that failed before now resolves.

Also: this session actually had a **live Hyprland compositor** available
(previous sessions building this app did not, per every "no live
compositor" caveat below) -- `qs ipc -c panels call panels toggleLauncher`
was driven for real and screenshotted successfully (`grim`), confirming the
force-open path itself works end-to-end. Still not a literal mouse
hover/click though, so the caveats below about that specifically still
stand.

## notification center (2026-08-22)

Bell button (`custom/notifications`) opens a shelf (same family as sound/
network/bluetooth/display) showing notification history, with three modes:
**display** (popup toast + bell flicker), **minimal** (flicker only, no
popup), **muted** (silent, still logged, bell dimmed). Full writeup;
see `panels/NotificationState.qml` at the top of the file map above for
the file list.

- **Prerequisite: mako → Quickshell as the notification daemon.** Only one
  process can own `org.freedesktop.Notifications` at a time. Stopping mako
  needed more than `pkill` + removing it from `hypr/autostart.lua` — see
  gotcha 11 above (D-Bus activation via `mako.service` respawns it). Fixed
  with `systemctl --user stop mako.service && systemctl --user mask
  mako.service`. Verify with `busctl --user list | grep -i notif` — should
  show the `qs` process, not `mako`.
- **`NotificationState.qml` snapshots every field on arrival** rather than
  binding UI directly to `NotificationServer.trackedNotifications` — the
  live model's behavior on close/expire wasn't something to trust blind
  (per the original plan's own caution here), so history is a plain JS
  array of `{ id, appName, appIcon, summary, body, urgency, image, actions,
  receivedAt, read, ref }`, capped at 50 FIFO. `ref` (the live
  `Notification*`) is kept *alongside* the snapshot for `dismiss()`/action
  `invoke()`, never as the only copy of display data.
- **`ref` is nulled out the moment the underlying notification closes**
  (`notification.closed.connect(...)`, both in `NotificationState` for the
  shelf history and independently in `NotificationToast` for its own local
  toast list) — calling `dismiss()`/`expire()` on an already-closed
  `Notification*` logs a C++-side `Cannot close destroyed notification`
  error that a JS `try`/`catch` does **not** suppress (confirmed: it still
  printed with the catch in place). Tracking closed-ness explicitly and
  skipping the call entirely was the actual fix, not the `try`/`catch`
  (kept anyway as a second line of defense).
- **Toast auto-dismiss is wall-clock (`Date.now()`) based, not a per-card
  `Timer`** — a single shared 250ms-tick `Timer` compares each toast's
  `expireAt` against now, and hover-pause stores `remaining =
  expireAt - now()` then recomputes `expireAt` on un-hover. A per-card
  `Timer{running: false on hover}` would "pause" by resetting to the full
  duration on every hover-out instead of actually resuming — this avoids
  that.
- **Toasts show on every screen**, unlike the shelf (which is gated to
  whichever monitor was focused at the moment it was opened, same as
  sound/network/bluetooth/display). A notification isn't "opened on" a
  monitor the way a click is, so there's no natural single target — see
  `shell.qml`'s toast `Variants` block.
- **Waybar bridge is one-way, file + signal.** `NotificationState._persist()`
  writes `~/.local/state/quickshell/notifications-status.json`
  (`{mode, unread, flicker}`) and `Quickshell.execDetached(["pkill",
  "-RTMIN+8", "waybar"])` on every mode/unread/flicker change;
  `scripts/notifications.sh status` reads that file (never touches D-Bus)
  and `custom/notifications` in `config.jsonc` uses `"signal": 8` so
  waybar updates immediately instead of waiting out its `interval`
  fallback. Settings-app parity (`settings/sections/
  NotificationsSection.qml`) reads the same file with `FileView
  {watchChanges: true}` for live cross-process reflection, and writes
  changes back via `qs ipc -c panels call notifications setMode|clearAll`
  (that process can't run its own `NotificationServer` — would fight
  `qs -c panels` for the D-Bus name).
- **No positioned unread-badge dot** — see gotcha 12 (GTK CSS has no
  `position`/`::after`/`content`). Unread state is conveyed by recoloring
  the bell glyph itself (`@red`) instead, muted takes visual priority over
  unread when both classes apply (CSS rule order, `.muted` declared after
  `.unread` in `style.css`) so a muted bell never reads as an active alert
  even though muted mode still counts unread silently underneath.
- **Muted mode still logs and counts unread** — chosen interpretation of
  "muted" per the original plan (silent logging, not full suppression);
  re-confirm with whoever's using this if that ever feels wrong in
  practice.
- Verified end-to-end on this session's live compositor: mako→qs
  ownership swap, all three modes' toast/flicker/badge combinations,
  mute-toggle + restore, shelf open marking unread back to 0, settings-app
  live cross-process reflection (`FileView.watchChanges` picking up a
  mode change made via the shelf). **Not verified: a real mouse
  click/hover on the bell itself or on shelf/toast buttons** — same
  standing caveat as the rest of this system (see "known limitations"
  below), driven via the same IPC calls a click would trigger instead.

### prefs from Settings > Notifications (2026-09-27)

`~/.local/state/quickshell/notifications-prefs.json` is written ONLY by the
settings app (`settings/sections/NotificationsSection.qml`, instant apply)
and watched by `NotificationState.qml` (`prefs`, `defaultPrefs`). The mode
stays in the status file and the bell keeps working unchanged: settings'
master switch = `muted`, its "Notification banners" switch = `minimal`.
- `_outcome(entry, appPrefs)` -> "banner" (toast + optional sound) /
  "quiet" (bell flicker only) / "silent" (logged only). Order: muted mode
  or app `muted` -> silent (entry stored as read); app `priority: "low"`
  -> silent; minimal mode or app `banner: false` -> quiet; then DND
  (`dnd.on`, `dnd.until` ms or 0), quiet hours (`schedule` from/to,
  wraps midnight) and `quietFullscreen` (focused monitor's
  `activeWorkspace.hasFullscreen`) -> quiet, unless critical urgency,
  app `priority: "high"` or the app is in `bypassDnd`.
- Sound: `pw-play <soundFile>` per banner when `sound` is on and the app's
  `sound` isn't false. No sound theme is installed on this box, the
  file is picked with zenity in the settings page.
- `historyDays` prunes on arrival and hourly (0 = only the 50 cap);
  `grouping: "app"` groups the shelf list under per-app headers
  (NotificationContent.qml `shownHistory`).
- Routing (NotificationToast.qml `_routedHere`): every screen's toast
  window still gets every toast and keeps only its own: `all`, `focused`,
  `display` (+ `routingDisplay`, all screens if that output is gone),
  `follow` (entry.routeMonitor, resolved on arrival from
  Hyprland.toplevels appId/class matching the appName, else focused).
- Status file gained `apps: [{ name, icon, last }]` (40 max, restored at
  start) -- the settings page's per-app table. An icon-less notification
  keeps the icon seen before.
- Verified with notify-send + hand-written prefs (toast layer per output
  via `hyprctl layers -j`): baseline, DND, DND + critical, DND + bypass,
  expired DND, low priority, focused, specific display, quiet hours
  in/out, follow (kitty -> its monitor, not-running app -> focused),
  fullscreen quieting. Not verified: sound (no file on the box), history
  pruning by age, grouping render in the shelf.

## known limitations / not done

- Network panel: read/toggle-only until NetworkManager service is enabled (see gotcha 5).
- Display panel: monitor list is read-only (Hyprland QML API has no monitor write methods); actual rearranging still goes through `nwg-displays` via the button inside the panel, not a drag UI.
- No synthetic-input testing available in this environment — click/drag paths verified by driving the same IPC/property calls a click would trigger and confirming via screenshots (`grim`) + `hyprctl layers`, not literal mouse events. Worth a manual click-through after any future change here.
- Center launcher: built and verified the same way (forced `open`/`query` values temporarily, screenshotted, reverted — never a real hover or keystroke). **The actual hover-open and click-to-focus-search interactions have not been driven by a real mouse in this environment; do a manual hover + type-a-query + click-a-result pass before trusting this unattended.**
- `currentPanelMonitor`/`launcherForceOpenMonitor` (the per-monitor gating added 2026-08-21, see "the center launcher" above): verified by reading `Quickshell.Hyprland`'s C++ source (`HyprlandIpcQml::monitorFor`/`focusedMonitor` in `ipc/qml.hpp`, `ipc/monitor.hpp`) to confirm `Hyprland.monitorFor(screen)` and `Hyprland.focusedMonitor` exist, are reactive, and compare by stable object identity — no live compositor was available to actually press SUPER+R across two real monitors or click a bar icon while a different monitor had focus. **Do a real two-monitor pass (SUPER+R from each monitor, clicking a shelf icon on the non-focused monitor) before trusting this unattended.**
- Center launcher's app list is a flat scan of `/usr/share/applications`, `/usr/local/share/applications`, `~/.local/share/applications`, and the two Flatpak export dirs (skipped if absent) — no live-reload if an app is installed/removed mid-session; it re-scans on every `active` transition (i.e. every hover-open), which is cheap enough (<20ms measured) that this hasn't mattered in practice.
- That re-scan-on-every-hover-open is also what caused a flicker (added 2026-08-21, see `LauncherContent.qml`'s `_sameRows`): `appsProc`'s completion handler was reassigning `content.appRows` to a **new** array every time, even when the data was byte-identical to last time (the common case). `appRows` feeds a `Repeater` directly, and `Repeater` treats any reassignment as a full model reset regardless of whether the content actually changed, so results visibly flashed on essentially every hover. Fixed by comparing (`JSON.stringify`, the array is tiny) before writing, so a reassignment only happens when the data genuinely differs. No live compositor to visually confirm the flash is gone — worth a real hover-open pass.
