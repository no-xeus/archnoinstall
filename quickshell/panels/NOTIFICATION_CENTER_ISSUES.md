# Notification center — known issues / follow-up work

Filed 2026-08-22, right after initial implementation (see
`NOTIFICATION_CENTER_PLAN.md` and `~/.config/waybar/README.md`'s
"notification center" section for what already exists). Each item below is
a distinct piece of follow-up work — not necessarily in priority order.

## 1. App icons don't display — render as a broken-image error instead

**Symptom:** notification cards show an error/broken-image glyph where the
app icon should be, instead of either the real icon or the bell fallback.

**Root cause (found while filing this):** `NotificationState.qml:46` does
```qml
appIcon: Quickshell.iconPath(notification.appIcon, ""),
```
`Quickshell.iconPath()` resolves **icon-theme names** (e.g. `"firefox"`,
`"dialog-information"`) via `QIcon::fromTheme()` — it is not meant to
resolve an already-absolute file path. Several real senders hand us an
absolute path directly as the icon hint, not a theme name — confirmed via
`/etc/xdg/quickshell/HyprQuickFrame/shell.qml:143`, which calls
`notify-send -a "HyprQuickFrame" -i <path-to-png> -h string:image-path:<path> "Screenshot Saved" ...`.
For that case `notification.appIcon` is already a real filesystem path to
a PNG; running it through `iconPath()` a second time is either a no-op
that happens to work or (per the existing gotcha already documented for
`LauncherContent.qml` — "some icon names resolve to a path via
`Quickshell.iconPath` but then fail to actually decode") produces a path
`IconImage` can't load, landing on its **error** visual instead of falling
back to the bell glyph the way empty-icon notifications already do
correctly (`NotificationContent.qml:131`,
`visible: !parent.hasIcon || appIconImg.status === Image.Error` — the
fallback *text* is gated correctly, but nothing hides `IconImage`'s own
error-state visual, which is what actually appears to render as a
worse-looking failure than the plain fallback).

**Fix direction:**
- In `NotificationState.qml`, don't blindly run every `appIcon` through
  `Quickshell.iconPath()`. If the hint already looks like an absolute path
  that exists on disk (`appIcon.startsWith("/")`, or check
  `notification.image`/hints for `image-path`/`image_path` per the
  freedesktop spec — that's the *intended* channel for a literal image,
  separate from the themed app icon), use it directly as the `source`;
  only route bare names through `iconPath()`.
- Also render `entry.image` (currently captured in the snapshot,
  `NotificationState.qml`'s entry object, but **never displayed** by either
  `NotificationContent.qml` or `NotificationToast.qml`) — for
  screenshot-style notifications this is the actual thumbnail worth
  showing, distinct from a generic app icon.
- Explicitly set `IconImage.visible: false` (not just rely on the fallback
  Text's visibility) whenever `status === Image.Error`, in both
  `NotificationContent.qml` and `NotificationToast.qml`, so a failed load
  never shows Qt's own broken-image placeholder.

## 2. Screenshot notifications should open the screenshots folder

**Ask:** clicking a "Screenshot Saved" notification (from HyprQuickFrame,
see `/etc/xdg/quickshell/HyprQuickFrame/shell.qml`) should open its
containing folder in a file manager. Confirmed the real target directory:
`$XDG_PICTURES_DIR/Screenshots`, which resolves to `~/Pictures/Screenshots`
on this box (`XDG_PICTURES_DIR` is unset; HyprQuickFrame's own fallback is
`$HOME/Pictures`) — real files already there from today's session.

**Blocker:** **no file manager is installed right now.**
`xdg-mime query default inode/directory` → `kitty-open.desktop` (a
terminal fallback, not a real GUI explorer). Checked
nautilus/thunar/nemo/pcmanfm/dolphin — none present.

**Fix direction (forward-compatible, do this now so it "just works" once a
file manager exists):**
- Add a click handler on notification cards from `appName === "HyprQuickFrame"`
  (or more generally, any notification carrying an `image`/`image-path`
  hint that points at a real file) that runs
  `Quickshell.execDetached(["xdg-open", dirOf(path)])` — **`xdg-open`, not
  a hardcoded file-manager binary** — so it automatically picks up whatever
  gets registered as the `inode/directory` handler later, no code change
  needed when a file manager is installed.
- Until then this will do whatever `kitty-open.desktop` does with a
  directory (open a terminal there) — acceptable placeholder, strictly
  better than doing nothing, and self-upgrading later.
- Consider surfacing this as an explicit action button ("Show in folder")
  via `entry.actions` rather than making the whole card clickable, so it
  doesn't conflict with dismiss/other card interactions — mirrors how
  `NotificationContent.qml`/`NotificationToast.qml` already render
  `entry.actions` as pill buttons.
- HyprQuickFrame's own notification doesn't include an action for this
  (checked `shell.qml:143` — it's a plain two-line `notify-send`, no
  `-A`/actions), so this has to be synthesized on our side by pattern-
  matching the app name and/or the `image-path` hint, not something we get
  for free from the sender.

## 3. Notification text is hard to read (theme-dependent contrast)

**Root cause:** confirmed against the live theme actually in use right
now (`~/.config/quickshell/panels/colors.json`):
```
"selection":      "#343d41"   <- card background
"darkForeground": "#4b4e55"   <- used for appName, timestamp, body text
```
These two are nearly the same luminance — body/appName/timestamp text
(`NotificationContent.qml` lines 70, 134, 140, 157, 163, 184, 230, and the
matching spots in `NotificationToast.qml`) all use `theme.darkForeground`
on a `theme.selection`-colored card, which is a solid, readable pairing in
*some* Omarchy themes but close to invisible in this one. This is a
systemic risk, not a one-off typo: `darkForeground` and `selection` are two
independent theme tokens with no guaranteed contrast relationship between
them, and every theme author can pick them without knowing they'll share a
surface here.

**Fix direction (pick one, document the choice when implemented):**
- **Preferred:** stop pairing two independent low-contrast tokens.
  Anchor secondary text to `theme.foreground` (guaranteed high-contrast
  against the card by every theme's own design intent, since it's the
  primary-text/background pairing) with reduced opacity (e.g. `opacity:
  0.65`) instead of a separate `darkForeground` color token — contrast
  then degrades gracefully with whatever `foreground` actually is, instead
  of depending on an unrelated token.
- **Alternative:** compute the card background as a fixed offset from
  `theme.background` (e.g. lighten by a set amount) rather than reusing
  `theme.selection` directly, so the card is guaranteed to differ in
  luminance from whatever `darkForeground` is. More invasive (touches the
  established shelf-card look shared with other panels).
- Whichever direction is picked, sanity-check the resulting contrast ratio
  against **this** theme's actual values (`darkForeground` `#4b4e55` on
  `selection` `#343d41` today) as the worst-case test, not just the
  default placeholder colors baked into each `.qml` file's `property var
  theme` fallback.
- Worth checking whether this same pairing is already weak elsewhere
  (`BluetoothContent.qml`'s "Connected"/"Paired" secondary text uses the
  same `darkForeground`-on-`selection` combination) — if so, the real fix
  is a shared convention, not a notification-only patch.

## 4. Users should be able to delete a notification

**Current state:** this is already implemented — a per-card "×" in
`NotificationContent.qml` calls `state.dismiss(entry)`
(`NotificationState.qml`'s `dismiss()`), and a header "Clear all" calls
`state.clearAll()`. Both were verified working via IPC-driven calls during
the initial build, but — per this whole codebase's standing limitation
(see `~/.config/waybar/README.md`'s "known limitations" section) — **no
real mouse click has ever been driven against the × in this environment**
(no synthetic input available; every prior check used
`qs ipc -c panels call ...` directly, not an actual click).

**Follow-up:**
- Do a real click pass on the × (per-card) and confirm it removes just
  that entry, not the whole list.
- The × hit-target is currently small (`anchors.margins: -4` around a
  13px glyph, `NotificationContent.qml`) — consider enlarging it now that
  real-mouse testing is possible, rather than only after a report of
  missed clicks.
- Consider whether dismiss should also work from the toast popup (it
  already has its own × — same "never real-click-tested" caveat applies
  there too).

## 5. Per-app enable/disable toggle (Settings → Notifications)

**Ask:** let the user block a specific app's notifications from the
Settings app's Notifications page (`settings/sections/
NotificationsSection.qml`), separate from the global display/minimal/muted
mode.

**Not implemented yet.** Needs:
- A persisted block-list, e.g. a new
  `~/.local/state/quickshell/notifications-app-prefs.json` (`{"blocked":
  ["Discord", "Steam"]}`) — separate file from `notifications-status.json`
  since this is per-app config, not live bar-readout state, and doesn't
  need to survive being cleared the way unread/flicker do.
- `NotificationState.qml`'s `onNotification` handler needs to check
  `notification.appName` against the block-list *before* logging to
  history / flickering / toasting — a blocked app should produce nothing
  at all (unlike "muted" mode, which still logs silently — a per-app block
  is closer to "don't even record this").
- The list of apps to toggle has to come from somewhere real — simplest:
  derive it from `history` (every distinct `appName` seen so far), plus
  let the always-empty case be a manually-typed entry, since there's no
  registry of "installed apps that might notify" to enumerate up front.
- `NotificationsSection.qml` (settings app) needs UI for this: a list of
  known app names with a toggle each, reading/writing the new prefs file
  the same cross-process way it already does for mode
  (`Quickshell.execDetached(["qs", "ipc", "-c", "panels", "call",
  "notifications", ...])` — will need a new IPC function, e.g.
  `setAppBlocked(appName, blocked)`, added to `shell.qml`'s `"notifications"`
  `IpcHandler` target alongside `setMode`/`clearAll`).

## 6. Notification card should scale up ~10% on hover

**Ask:** hovering a notification "block" (card) should grow it by about
10%, presumably for both the shelf list (`NotificationContent.qml`) and
the toast popups (`NotificationToast.qml`) — the toast card already has a
`HoverHandler` wired for pause-on-hover (`NotificationToast.qml`, used to
suspend auto-dismiss), so the same handler's `hovered` property can drive
this without adding a second hit-region.

**Not implemented yet.** Needs:
- `scale: hovered ? 1.1 : 1.0` with `transformOrigin: Item.Center` (or
  explicit `transform: Scale`) plus a `Behavior on scale` for a smooth
  grow/shrink, on the card `Rectangle` in both files.
- Scaling up inside a `Column` (both the shelf list and the toast stack
  use one) will visually overlap the neighboring card above/below unless
  something accounts for the extra size — either accept the overlap
  (scaled card draws on top, fine for a hover effect) or bump the
  `Column`'s `spacing` dynamically, or reserve headroom. Decide which
  before implementing; a naive `scale` alone will make the hovered card
  clip against its neighbors' hit regions.
- `NotificationContent.qml`'s cards don't currently have a `HoverHandler`
  at all (only per-button `MouseArea`s) — one needs to be added there
  specifically for this, separate from the toast's existing one.
