**Implemented 2026-08-22 — see `~/.config/waybar/README.md`'s "notification
center" section for the as-built writeup (gotchas hit, deviations, what got
verified live). This file is kept as historical design context, not
up-to-date reference — the README is authoritative now.**

# Notification center — implementation plan

Target: bell button on the waybar top bar (top-right cluster) opening a
Quickshell shelf panel (same family as sound/network/bluetooth/display) that
shows notification history and lets the user control how notifications are
presented: **display** (normal), **minimal** (bell-icon flicker only, no
popup), **muted** (silent, nothing shown, just logged).

Read `~/.config/waybar/README.md` in full first — it is the authoritative
dev-notes doc for this whole bar+shelf system (components, file map,
interaction map, theme pipeline, 10 numbered gotchas from prior work). This
plan only covers what's new/different for notifications; don't duplicate
patterns already established there, reuse them.

A live Hyprland compositor + running `qs -c panels`/`qs -c settings`
systemd --user services ARE available in this environment (confirmed
2026-08-22, `hyprctl monitors`, `systemctl --user is-active` both returned
active) — unlike some prior sessions noted in the README as compositor-less.
Test interactively (`hyprctl layers`, `grim` screenshots, real clicks via
`qs ipc`) rather than assuming.

## 0. Required prerequisite: mako → Quickshell as the notification daemon

Confirmed via `busctl --user list`: `org.freedesktop.Notifications` is
currently owned by `mako` (PID from `pgrep -af mako`, autostarted by
`~/.config/hypr/autostart.lua`: `o.exec_on_start("mako")`). Only one process
can own that D-Bus name at a time — apps call `notify-send`/libnotify, which
sends a `Notify` D-Bus method call to whoever owns that name. For Quickshell
to receive anything, it must become that owner, which means mako can't also
be running.

Steps:
1. `pkill mako` (or `systemctl --user stop mako` if it's a service — check
   both; the autostart.lua line is a plain `exec_on_start`, not a systemd
   unit, so `pkill` is likely sufficient).
2. Edit `~/.config/hypr/autostart.lua`: remove/comment the
   `o.exec_on_start("mako")` line and its preceding comment block. Replace
   with a short comment noting Quickshell's `NotificationServer` (in
   `qs -c panels`) now owns `org.freedesktop.Notifications` instead, dated.
3. This is a real infra swap (matches the caution already written into the
   stub `~/.config/quickshell/settings/sections/NotificationsSection.qml`,
   which currently says "ask before installing a daemon" — mako already
   being installed/running satisfies that ask; this step just swaps who
   owns the D-Bus name, not installing new packages).
4. After panels are rebuilt with a `NotificationServer` (module import
   `Quickshell.Services.Notifications`, type `NotificationServer`,
   instantiated once — see §2), restart the panels service
   (`systemctl --user restart quickshell-panels.service`) and confirm via
   `busctl --user list | grep -i notif` that the owner is now the qs
   process, then test with `notify-send "test" "body"` and confirm it shows
   up in the new panel (§3) instead of a mako popup.

## 1. Quickshell.Services.Notifications API (this box's build, 0.3.0)

Confirmed present: `/usr/lib/qt6/qml/Quickshell/Services/Notifications/`.

```qml
import Quickshell.Services.Notifications
```

- **`NotificationServer`** — instantiate once (not a singleton import).
  Relevant properties/signals:
  - `signal notification(Notification* notification)` — fires per incoming
    notification. **Set `notification.tracked = true` immediately** inside
    this handler if you want it to persist past its natural close/expiry
    (goes into `trackedNotifications`, an `UntypedObjectModel*`).
  - Capability flags to set `true` before first use so senders know what's
    supported: `bodySupported`, `bodyMarkupSupported`, `actionsSupported`,
    `imageSupported`, `persistenceSupported`. Leave
    `inlineReplySupported`/`actionIconsSupported` off unless building that
    (not required here).
  - `trackedNotifications` — live model of tracked `Notification*`.
    **Verify empirically** (no compositor-free way to check this from
    static analysis) whether items drop out of this model on
    close/expire even with `tracked: true`, or whether they persist until
    the app itself calls something. If they can still disappear, don't
    bind history UI directly to `trackedNotifications` — instead snapshot
    each notification's fields into your own JS array on arrival (see §2)
    so history survives regardless of what the live model does.
- **`Notification`** (per-notification object, all read-only from QML side
  except `tracked`): `id` (uint), `appName`, `appIcon`, `summary`, `body`,
  `urgency` (`NotificationUrgency.Low/Normal/Critical`), `image` (path/url
  string), `actions` (`list<NotificationAction>`, each has `identifier`,
  `text`, method `invoke()`), `expireTimeout` (double, ms; `-1` likely means
  "server default" — verify), `resident`, `transient`, `hints`
  (`QVariantMap` — raw hint map if you need something not exposed as a named
  property). Methods: `expire()`, `dismiss()`. Signal:
  `closed(NotificationCloseReason.Enum reason)` where reason is one of
  `Expired`/`Dismissed`/`CloseRequested`.

## 2. New: shared notification state component

New file: `~/.config/quickshell/panels/panels/NotificationState.qml`

A `QtObject` instantiated once in `shell.qml` (same pattern as `Theme` /
`LauncherHistory` — see shell.qml lines ~54-55), passed down to `MenuPanel`
(and, if §5 toasts are built, to those too) as a property. Owns:

- The `NotificationServer` instance itself.
- `property var history: []` — JS array of plain snapshot objects (NOT
  live `Notification*` refs alone — copy `id, appName, appIcon, summary,
  body, urgency, image, actions` (action id+text only, actions still need
  a way to `invoke()` — keep the live ref *alongside* the snapshot: `{ ...
  snapshot fields, receivedAt: Date.now(), read: false, ref: notification
  }` is fine, `ref` just shouldn't be the *only* copy of the display
  data). Cap at 50, FIFO-drop oldest — same convention as
  `LauncherHistory.maxEntries`.
- `property string mode: "display"` — one of `"display" | "minimal" |
  "muted"`.
- `readonly property int unreadCount: history.filter(n => !n.read).length`
- Persistence + waybar bridge: write
  `~/.local/state/quickshell/notifications-status.json` (dir already
  exists — created for `launcher-history.json`, don't need to create it)
  every time `mode`, `unreadCount`, or a transient `flicker` flag changes.
  Shape: `{"mode": "display", "unread": 3, "flicker": false}`. Use
  `FileView.setText(JSON.stringify(...))`, same as
  `LauncherHistory.record()`. On load (`FileView.onLoaded`), parse and
  restore `mode` only (unread/flicker are derived/transient, don't restore
  those into a stale flicker=true).
- After every write, signal waybar to re-poll immediately rather than wait
  for its `interval`: spawn `pkill -RTMIN+8 waybar` via `Quickshell.Io
  Process` (`8` picked arbitrarily — confirmed via
  `~/.config/waybar/config.jsonc` that no existing module uses a `signal`
  attribute yet, so any number is free; keep it `8` unless you find a
  conflict).
- `flicker` handling: on a new notification when `mode !== "muted"` (both
  `display` and `minimal` flicker — display *also* pops a toast if §5 is
  built; muted does neither): set `flicker: true`, write+signal, start a
  one-shot `Timer` (~1800ms), on trigger set `flicker: false`, write+signal
  again. This produces one flicker pulse per notification without needing
  waybar-side state.
- Functions to expose (called from `shell.qml`'s new IpcHandler, §4, and
  from the panel UI, §3): `setMode(mode)`, `clearAll()` (empties `history`,
  does NOT touch live un-closed notifications — just the local log),
  `markAllRead()` (called when the panel opens), `dismiss(entry)` (calls
  `entry.ref.dismiss()` if the ref is still valid — wrap in try/catch, it
  may have already closed server-side — then splices it out of `history`
  regardless).

## 3. New: panel content (the dropdown itself)

New file: `~/.config/quickshell/panels/panels/NotificationContent.qml`

Same shape as `SoundContent.qml`/`BluetoothContent.qml`/`NetworkContent.qml`
(`Column`, `property var theme`, fixed `width: 340`, instantiated by
`MenuPanel`'s `Loader` — see §4). Layout, top to bottom:

1. **Header row**: "Notifications" label + a 3-segment mode switcher
   (Display / Minimal / Muted — small pill buttons, active one highlighted
   with `theme.accent`, same visual language as the enabled/disabled toggle
   in `BluetoothContent.qml` lines 32-46) calling
   `state.setMode("display"|"minimal"|"muted")`. Put a "Clear all" text
   button at the row's right edge calling `state.clearAll()`.
2. **Divider** — `Rectangle { height: 1; color: theme.selection }`, same as
   `BluetoothContent.qml` line 49.
3. **List** — `Repeater` over `state.history` (most-recent-first — reverse
   or unshift on insert, your call, just be consistent), each delegate a
   card: appIcon (via `Quickshell.iconPath(entry.appIcon)`, fallback to
   generic bell glyph if empty/unresolvable — same
   `Quickshell.iconPath()`/`hasThemeIcon()` mechanism already used
   elsewhere per the README's "icon theme" section; the `//@ pragma
   IconTheme Adwaita` pin in `shell.qml` already applies globally, no
   extra work needed), appName + relative timestamp (small,
   `theme.darkForeground`), summary (bold-ish, `theme.foreground`), body
   (elided, `theme.darkForeground`, `wrapMode: Text.WordWrap` capped at
   ~2 lines), a thin left accent bar colored by urgency
   (`Critical → theme.red`, `Low → theme.darkForeground`, `Normal →
   theme.accent` or no accent bar), action buttons if `entry.actions.length
   > 0` (small row of pill buttons, each calling that action's `invoke()`),
   and a small "×" dismiss glyph top-right of the card calling
   `state.dismiss(entry)`.
4. **Empty state**: `Text { visible: state.history.length === 0; text: "No
   notifications" }`, same convention as `BluetoothContent.qml` line
   100-104.

Call `state.markAllRead()` when the panel becomes visible (e.g. an
`onVisibleChanged`/`Component.onCompleted` hook wired from `MenuPanel`, or a
property binding on `panel.currentPanel === "notifications"` — match
whatever mechanism is cleanest given `MenuPanel`'s existing structure).

## 4. Wiring into the existing shelf system

Edit `~/.config/quickshell/panels/shell.qml`:
- Instantiate `NotificationState { id: notifState }` alongside `Theme`/
  `LauncherHistory` (~line 54-55).
- Pass `notifications: notifState` into each `MenuPanel` in the `Variants`
  block (~line 81-88), same as `theme`/`currentPanel` are passed today.
- Add a second `IpcHandler { target: "notifications" ... }` block (the
  existing one is `target: "panels"`, generic open/close — reuse that for
  opening: `currentPanel` is already a free-form string, so
  `qs ipc -c panels call panels toggle notifications` works with zero
  changes to the existing `toggle`/`hideAll` functions) with:
  - `function toggleMute(): void` — flips between `"muted"` and whatever
    `notifState.mode` was before muting (remember the last non-muted mode
    in one more property, e.g. `lastActiveMode`, default `"display"`).
    This is what the bar's right-click (§6) calls.
  - `function setMode(mode: string): void` → `notifState.setMode(mode)`.
  - `function clearAll(): void` → `notifState.clearAll()`.

Edit `~/.config/quickshell/panels/panels/MenuPanel.qml`:
- Add `property var notifications: null` (passthrough prop, same pattern
  as none currently exists but mirrors how `theme` is threaded).
- In the `Loader.sourceComponent` chain (~lines 92-98), add:
  `if (panel.currentPanel === "notifications") return notificationsComp`.
- Add `Component { id: notificationsComp; NotificationContent { theme:
  panel.theme; state: panel.notifications } }` near the other `Component`
  declarations (~line 103-106).

No changes needed to the `implicitWidth`/`implicitHeight`/anchoring logic
in `MenuPanel.qml` — it already hugs content generically via
`loader.item.width`/`implicitHeight`, same mechanism that already sizes
sound/network/bluetooth/display shelves individually.

## 5. Optional but expected: toast popups for "display" mode

Without this, "display" and "minimal" only differ by whether the bell
flickers — there's no actual on-screen popup. Build this to make the three
modes meaningfully distinct (matches what mako currently does, which this
whole change is replacing).

New file: `~/.config/quickshell/panels/panels/NotificationToast.qml` — a
`PanelWindow`, one instantiated per screen via `Variants` in `shell.qml`
(same `model: Quickshell.screens` pattern as `MenuPanel`/`LauncherPanel`,
~lines 79-108). Differences from `MenuPanel`'s shelf pattern:
- Anchor `top: true; right: true` (or a corner of your choice, top-right
  matches "top right" placement already established for everything else),
  but **not** flush against the bar like `MenuPanel` — this is a detached
  floating stack, not a bar extension, so a small gap/margin below the bar
  is fine and arguably correct (visually distinct from the click-shelf).
- Stack multiple toasts vertically (a `Column`/`ListView` inside, one card
  per active toast, newest on top or bottom — pick one, be consistent).
- Only show a toast when `state.mode === "display"` — gate at the point
  where a new notification arrives in `NotificationState.qml` (§2), not
  inside the toast component itself, so `minimal`/`muted` never even
  construct one.
- Auto-dismiss timer per toast honoring `notification.expireTimeout` when
  it's a sane positive value, falling back to a default (e.g. 5000ms) when
  it's `-1`/unset — **verify** what `-1` actually means on this Quickshell
  build empirically (send a test notification with
  `notify-send -t 0 "persistent"` vs no `-t` flag and observe).
- Pause the auto-dismiss timer on hover (`HoverHandler`), same spirit as
  the center-launcher's 220ms close-timer-skip-on-focus pattern described
  in the README's "the center launcher" section.
- Clicking a toast body (not a button) could open the panel and/or invoke
  the notification's default action if one exists — your call, not
  strictly required; dismissing via a small × or via `expire()` when the
  timer fires is the must-have.
- `WlrLayershell.layer: WlrLayer.Top`, `keyboardFocus:
  WlrKeyboardFocus.None` (toasts should never take focus at all — stricter
  than `MenuPanel`'s `OnDemand`, since nothing in a toast should need
  keyboard input). Use `exclusiveZone: -1` (per README gotcha 9) so it
  overlaps rather than reserving screen space / pushing other surfaces
  down.

## 6. Waybar module (the bell button)

New file: `~/.config/waybar/scripts/notifications.sh` (same shape as
`scripts/sound.sh` — `status` subcommand outputs one JSON line, other
subcommands are quick actions):

```
status)       reads ~/.local/state/quickshell/notifications-status.json,
              outputs {"text": <bell glyph>, "tooltip": "<n> unread" or
              "No notifications", "class": [...]}. class includes "muted"
              when mode==muted, "flicker" when flicker==true, "unread"
              when unread>0. Missing/unparsable file -> sane empty default,
              don't crash (mirror sound.sh's `set -euo pipefail` +
              graceful JSON error object on failure, lines 18-22).
toggle-mute)  exec qs ipc -c panels call notifications toggleMute
```

Icon glyphs (Font Awesome 7 Free **Solid**, confirmed present via
`fc-query --format='%{charset}' <the installed Solid otf>`):
- fa-bell: `U+F0F3` (confirmed in font's `f0f0-f0fe` charset range)
- fa-bell-slash (muted state icon): `U+F1F6` (confirmed in font's
  `f1f6-f1fe` charset range)
Inject both via the same `python3 -c "... chr(0xF0F3) ..."` method used
throughout this codebase (README gotcha #2 — raw UTF-8 typed/pasted through
file-edit tooling has silently dropped before; **`icon: "" ` in
`~/.config/quickshell/settings/SettingsWindow.qml`'s existing
`"notifications"` nav entry (line ~26) is already an unnoticed instance of
this exact bug** — the glyph is empty, confirmed by hex-dumping the file.
Fix that one too while in the area, same injection method, `chr(0xF0F3)`.

Edit `~/.config/waybar/config.jsonc` — add to `modules-right`, in the
utility-icon cluster (after `custom/display`, before `group/app-menu` —
keep it grouped with the other icon-only utility modules per the README's
"icon-only convention" section):

```jsonc
"custom/notifications": {
  "exec": "~/.config/waybar/scripts/notifications.sh status",
  "return-type": "json",
  "signal": 8,
  "interval": 3600,   // signal-driven; interval is just a slow fallback
  "tooltip-format": "{tooltip}",
  "on-click": "qs ipc -c panels call panels toggle notifications",
  "on-click-right": "~/.config/waybar/scripts/notifications.sh toggle-mute"
}
```

Edit `~/.config/waybar/style.css` — add `#custom-notifications` rule
matching the other icon-only modules (`font-family: "Font Awesome 7 Free";
font-weight: 900; padding: 0 10px; color: @foreground;`, see existing
`#custom-sound, #network, #custom-display, #custom-app-menu` block). Add:
- `.muted` state → dimmed (`color: @dark_foreground`, same treatment as
  `#network.disconnected`).
- `.unread` state → a small badge dot, e.g. a `::after` pseudo-element,
  `background-color: @red` (or `@accent`), small circle, positioned
  top-right of the glyph via `position: relative` on the parent — GTK CSS
  supports this in waybar.
- `.flicker` state → a CSS animation, bounded iteration count so it stops
  on its own without needing a class removal to look clean:
  `animation: notif-flicker 0.3s ease-in-out 4;` with a `@keyframes
  notif-flicker { 0%, 100% { opacity: 1; } 50% { opacity: 0.2; } }`. (The
  QML-side flicker Timer in §2 clearing the `flicker` flag after ~1800ms is
  what removes the class on the *next* signal-driven poll — the CSS
  iteration count here just makes sure the animation itself doesn't run
  forever if the two timings drift slightly.)

## 7. Settings app parity (optional, do last)

`~/.config/quickshell/settings/sections/NotificationsSection.qml` is
currently a stub ("no daemon installed, ask before installing one" — no
longer true after §0). This file is a **separate copy**, not a shared
import — confirmed `diff` between
`settings/sections/SoundContent.qml` and `panels/panels/SoundContent.qml`
is empty, i.e. the settings app duplicates panel content files rather than
importing them (separate `qs -c settings` process, can't share a live QML
singleton instance with `qs -c panels` anyway). Replace the stub with a
mode switcher (same 3-way control as §3) plus a "Clear all" button, but
since this is a different process it **cannot** instantiate its own
`NotificationServer` (would conflict with the one in `qs -c panels` for the
same D-Bus name) — instead:
- Read current mode via a `FileView` on
  `~/.local/state/quickshell/notifications-status.json`
  (`watchChanges: true`, same live-reload pattern as `Theme.qml`'s
  `colors.json` watch) — read-only, display-only.
- Write changes via the cross-process IPC call, same pattern already used
  by the launcher for settings deep-links (`qs ipc -c settings call
  settings open <section>`, described in the README's "the center
  launcher" section): shell out `qs ipc -c panels call notifications
  setMode <mode>` / `qs ipc -c panels call notifications clearAll` via a
  `Quickshell.Io Process`.

## Verification checklist before calling this done

- `busctl --user list | grep -i notif` shows the `qs -c panels` process
  (not mako) owning `org.freedesktop.Notifications`.
- `notify-send "Test" "hello"` while mode=`display`: toast appears (if §5
  built) + bell shows unread badge + entry appears in the panel.
- Same in mode=`minimal`: no toast, bell flickers once (~1.8s) then
  settles with unread badge still present, entry still logged.
- Same in mode=`muted`: no toast, no flicker, badge still increments
  (silent logging, not full suppression — re-confirm this is the intended
  interpretation of "muted" if ambiguous, it's the one this plan assumed).
- Opening the panel (bar click) marks unread back to 0 and the bell badge
  clears on next waybar poll.
- Right-click on bell toggles mute and back, verified via the panel's mode
  switcher reflecting the change live (`FileView.watchChanges` doing its
  job).
- `hyprctl layers` shows the new toast surfaces (if built) at `Layer.Top`,
  `panels-*` namespace convention, not overlapping/breaking the existing
  shelf or launcher hit-regions.
- Update `~/.config/waybar/README.md`'s file map + interaction map tables
  and component table with the new files/rows, and its "icon-only
  convention" section with the new bell glyph, following the doc's own
  existing style (dated notes for anything non-obvious, per its own
  conventions) — this doc is the single source of truth for this system,
  don't leave it stale.
