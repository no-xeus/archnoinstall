# settings app — dev notes

Reference doc, not prose. Companion to `~/.config/quickshell/panels/README.md`
(the bar-shelf half) and `~/.config/waybar/README.md` (full system map).

## what this is

A "Settings" app (a normal tiled window), separate from the bar shelf (`qs -c
panels`). Own Quickshell instance (`qs -c settings`), own IPC target
(`settings`, not `panels`). Toggled with `SUPER + I` or
`qs ipc -c settings call settings toggle [section]`.

Runs as its own systemd --user service (2026-08-21:
`~/.config/systemd/user/quickshell-settings.service`, `Restart=on-failure`,
same pattern as the bar shelf — see `~/.config/waybar/README.md`), started/
restarted from `~/.config/hypr/autostart.lua` via `systemctl --user
restart`. Check `journalctl --user -u quickshell-settings -f` for QML
errors instead of a bare terminal.

A normal toplevel (`FloatingWindow`), not `PanelWindow`/layer-shell like the
bar shelf. Since 2026-09-27 it has NO Hyprland window rule: it tiles like
any other app (it used to be floated + centered by a title rule,
`^Omarchy Settings$`, 860x580 and briefly near full screen). The title is
still "Omarchy Settings" -- Quickshell toplevels all share class
`org.quickshell`, so a title match is the only way to target it with a rule
again. The Workspaces section has a compact layout for narrow (tiled)
widths, see its entry below.

## file map

```
shell.qml              ShellRoot; IpcHandler target "settings"
                        (toggle/open/hide); owns settingsVisible +
                        currentSection state, single source of truth.
                        Also owns anything that must outlive a section
                        (the content Loader destroys a section on every
                        tab switch) or run at startup (2026-09-24):
                          - sourdine/QuickSound shortcut handlers
                          - "Listen to input" pw-loopback (was in
                            SoundContent.qml, died on tab switch)
                          - login restore of per-screen wallpapers from
                            settings-wallpaper.json (Omarchy's autostart
                            swaybg only knows one image), skipped if the
                            background symlink is newer than the JSON
                          - login restore of voice isolation when its
                            flag file exists
                        Needs `import QtQuick` for Timer/Connections --
                        missing it crash-loops the service ("Timer is not
                        a type"), and plain `qmllint shell.qml` exits 255
                        with no output rather than saying so.
SettingsWindow.qml      FloatingWindow; sidebar nav + content Loader.
                        implicit 1880x1002 -- only a hint now that
                        Hyprland tiles the window (no rule, see above).
                        Section components live in ./sections/ -- own
                        copies, NOT relative imports of ../panels/
                        (qmlscanner refuses types outside the config
                        folder, see Theme.qml's header). Copies have
                        drifted from ../panels/panels/ (Sound, Bluetooth).
                        Passes `shell: root` to sections needing shell.qml
                        state (Sound).
                        2026-09-24: sidebar icons (FA7 codepoints written
                        as \uXXXX escapes -- literal private-use glyphs
                        are invisible in most editors/diffs; only the
                        bell was set before), Esc closes the window
                        (Keys on the root Rectangle, children that accept
                        Esc themselves -- Bluetooth rename -- keep it).
  BluetoothContent.qml   2026-09-24 additions: Scan button
                         (adapter.discovering; auto-stops after 30s or on
                         tab switch, only if this section started it),
                         Trust toggle (device.trusted) and two-click Forget
                         (device.forget(), arms red for 3s) on paired rows.
                         API confirmed writable in quickshell-bluetooth.
                         qmltypes. Rendered + screenshotted; clicks not
                         driven.
                        Top bar (2026-08-21): full-width opaque header
                        (40px, theme.darkBackground) holding the "Settings"
                        title on the left and the × close button on the
                        right, sidebar+content Row anchored below it.
                        Replaced the earlier floating circular "notch"
                        backdrop that sat only behind the button -- the bar
                        is opaque across its whole width so scrolled content
                        (e.g. Themes grid tiles) never shows through
                        anywhere along the top, not just behind the ×.
sections/
  DisplaySection.qml    NEW, fully read+write. Self-contained: doesn't use
                         Quickshell.Hyprland's monitor objects at all
                         (no confirmed write methods and availableModes
                         wasn't verified present there), instead shells
                         hyprctl directly:
                           - `hyprctl monitors -j` for state (incl. modes)
                           - `hyprctl keyword monitor "name,res@rate,x y,scale"`
                             to apply live
                           - rewrites ~/.config/hypr/monitors.lua after
                             every apply (hl.monitor({...}) blocks, same
                             format nwg-displays already generates there)
                             so changes survive a Hyprland restart.
                         "Advanced editor" button still launches
                         nwg-displays for drag-based rearranging -- this
                         section adds direct mode/position edits, not a
                         drag canvas.
                         Persist fixes (2026-09-24): persist() used to run
                         right after the async refresh, writing the
                         PRE-apply state; now deferred to the next
                         monitorsProc result via pendingPersist. It also
                         rewrote blocks with only mode/position/scale,
                         dropping nwg-displays' vrr/cm/bitdepth/mirror;
                         now re-reads monitors.lua first and carries every
                         non-managed key over verbatim (managed: output,
                         mode, position, scale, transform, disabled --
                         same key names nwg-displays' settings_applier.py
                         writes). Uses `monitors all -j` so disabled
                         outputs stay in the file as `disabled = true`.
                         Writer dry-run against live state reproduced the
                         existing file exactly; live apply still not
                         click-tested (see known gaps).
  ThemesSection.qml      WIRED (2026-08-21), replaced the earlier
                         WallpaperSection.qml (same day). Two parts:
                           - Theme grid: every installed theme with its
                             default wallpaper thumbnail, via
                             ../panels/scripts/list-themes.py (extended
                             with a "wallpaper" field -- one script, two
                             front ends, same as the launcher's quick
                             theme-switcher which also reads it). Click
                             applies `omarchy-theme-set <id>`, same call
                             the launcher's _setTheme makes.
                           - "Wallpaper by screen": per-monitor override
                             on top of whatever the theme set, picked from
                             the active theme's own backgrounds/*. Applied
                             as one `swaybg` process with repeated
                             `-o <name> -i <path> -m fill` groups (one
                             process, N outputs -- confirmed this is real
                             swaybg CLI behavior, not assumed). Overrides
                             persist in
                             ~/.local/state/quickshell/settings-wallpaper.json
                             (this app's own state, not part of the
                             Omarchy pipeline) and are deliberately
                             cleared every time a theme is applied, since
                             omarchy-theme-set already resets every output
                             to the new theme's default on its own --
                             leaving a stale override in place would lie
                             about what's actually on screen.
                           - Custom wallpapers (2026-11-06): an "Add
                             image…" tile at the end of each screen's
                             picker opens `zenity --file-selection`,
                             copies the pick into
                             ~/.local/share/quickshell/wallpapers/ (a copy
                             so it survives the original moving; reuses an
                             identical file, suffixes -N on a name clash)
                             and assigns it to that screen. Library images
                             show in every screen's picker after the
                             theme's own; hover × deletes one and drops
                             any assignment to it. Login restore needs no
                             change -- it already replays whatever paths
                             settings-wallpaper.json holds.
                         Needed `import Quickshell` (not just
                         `Quickshell.Io`) for `Quickshell.env("HOME")` --
                         missing it fails silently into an empty theme
                         list with only a WARN in the qs log, no visible
                         QML error; caught via log inspection, not
                         obvious from the screenshot alone.
  WorkspacesSection.qml  WIRED (2026-08-21). Per-workspace monitor pin,
                         writes hl.workspace_rule({...}) blocks to
                         ~/.config/hypr/workspaces.lua (regenerated
                         wholesale on every change, own small regex parses
                         it back to restore UI state -- fine since the
                         file's shape is fully self-generated) and
                         hyprctl reload's. workspaces.lua didn't exist
                         before this -- reintroduced and
                         require("hypr.workspaces") added to hyprland.lua
                         (after require("hypr.monitors")); had been
                         dropped as unused during the caelestia->omarchy
                         migration (see omarchy-hypr-migration-README.md).

                         Apps per workspace (2026-08-22, same file): NOT
                         called "workspace layout" anywhere -- Omarchy
                         already owns that term for a workspace's tiling
                         algorithm (dwindle vs scrolling), see
                         bin/omarchy-hyprland-workspace-layout-toggle.
                         Click "+" on a workspace row to assign an app;
                         it becomes a persistent
                         o.window("<class>", { workspace = "N" }) rule so
                         future launches of that app auto-route there --
                         already-open windows are never retroactively
                         moved. Source of truth is JSON at
                         ~/.local/state/quickshell/settings-workspace-apps.json
                         (per-entry appId/class/resolvedFrom), NOT
                         re-parsed back from the generated
                         ~/.config/hypr/workspace-apps.lua the way
                         workspaces.lua is -- that file is one-way
                         generated wholesale on every change, new
                         require("hypr.workspace-apps") added to
                         hyprland.lua (after require("hypr.workspaces")).
                         Window-class resolution: most .desktop files
                         don't declare StartupWMClass (checked: 4/24 on
                         this box), so adding a currently-running app
                         resolves its real class live from
                         `hyprctl clients -j` (preferring initialClass)
                         and anchors it exactly; a not-running app falls
                         back to an unanchored id-based guess, marked
                         "guess" vs "live" in both the JSON and a trailing
                         comment on the generated rule so a bad guess is a
                         one-line fix. Assigning an app already pinned to
                         a different workspace moves it rather than
                         leaving two conflicting rules. "Launch now" opens
                         everything assigned to that workspace immediately
                         via `hyprctl dispatch exec "[workspace N silent]
                         gtk-launch <id>"` -- verified end-to-end with a
                         hand-written state file + a real generated rule
                         (`o.window("^kitty$", { workspace = "3" })`,
                         confirmed accepted by `hyprctl reload` with no
                         errors, and confirmed already-open kitty windows
                         correctly stayed put).

                         UI rework (2026-09-05): the original flat list of
                         10 identical rows (unpin-by-reclicking-the-active-
                         pill, no count control, inline picker that pushed
                         later rows down the page) was reworked for
                         usability:
                           - Workspaces are now grouped by the monitor
                             they're pinned to, plus a trailing "Unpinned
                             (default)" group with an in-app hint
                             explaining Hyprland's default behavior
                             applies there. Grouping is a plain reactive
                             `groups` property (`groupedWorkspaces()`) --
                             QML recomputes it automatically off
                             monitors/assignments/workspaceCount, same
                             implicit-binding mechanism the file already
                             used for `appEntries`.
                           - Each row's monitor pills gained an explicit
                             "Default" option (`pinOptions`, `name: ""`)
                             so unpinning is a selectable state instead of
                             re-clicking the already-active pill.
                             `setAssignment` now takes `monitorName === ""`
                             as that sentinel.
                           - `workspaceCount` (how many rows this UI
                             displays/manages -- Hyprland itself has no
                             workspace-count concept, workspaces are
                             created on demand) is now a persisted,
                             user-editable setting (−/+ stepper in the UI,
                             bounds 1-20, default 10) instead of a
                             hardcoded 10. Persisted as a sibling key in
                             the same JSON state file:
                             `{ "workspaceCount": N, "apps": {...} }`
                             (was a bare `{ "1": [...], ... }` map --
                             `readAppAssignmentsProc` falls back to
                             treating an old bare-map file as `apps` with
                             `workspaceCount: 10` so an existing file on
                             disk keeps loading). Critically, `persist()`
                             and `generateWorkspaceAppsLua()`'s write
                             loops were changed from `1..workspaceCount` to
                             iterating the actual keys present in
                             `assignments`/`appAssignments` -- otherwise
                             shrinking the displayed count would silently
                             and permanently drop any pin/app-rule above
                             the new bound (monitor pins have no
                             independent backing beyond re-parsing
                             workspaces.lua, so this would have been
                             destructive). Shrinking the count now only
                             hides rows; growing it back reveals whatever
                             was already there, untouched.
                           - The "+" app picker moved from a per-row inline
                             expand (which pushed every later workspace row
                             down) to a single shared instance at the
                             section root, gated on `appPickerFor !== ""`.
                             Also removed the old need for a picker-model
                             guard against invisible-Column still
                             instantiating all rows' picker delegates --
                             only one picker instance exists now.
                         `qmllint` passes; verified rendering against real
                         monitors (DP-3, HDMI-A-1) and hand-written test
                         state (a workspaces.lua with pins on both real
                         monitor names, and a workspace-apps JSON with a
                         non-default workspaceCount and an app entry) --
                         screenshotted the grouped layout, stepper, and the
                         highlighted Default chip rendering correctly; the
                         second (test-state) screenshot attempt was blocked
                         by an unrelated fullscreen window covering the
                         settings window on that output, so that specific
                         render wasn't re-confirmed visually, and all test
                         state was reverted after. Same standing caveat as
                         the rest of this doc: the picker/chip/stepper
                         click interactions themselves have NOT been
                         click-tested with real mouse input -- no synthetic
                         input available in this environment. Do a manual
                         pass (stepper, pin/unpin via Default, add/remove/
                         launch apps through the shared picker) when the
                         desktop is free.

                         Placement editor (2026-09-26) REPLACES the grouped
                         list/stepper/picker above (from the user's sketch):
                         monitor tabs (bar numbering) + "Unpinned", desktop
                         tabs per monitor ("+" pins the next free number),
                         a pin row per desktop, then sections/workspaces/
                         AppIconList.qml (now AppList.qml; search + icon list; click = tile,
                         double-click = full float, drag = drop) beside
                         PlacementCanvas.qml (monitor aspect, 48x28 dot
                         grid under the bar's reserved band, snapping
                         move/resize with 8 handles, arrows/Shift/Del), a
                         "Tiled here" strip, and an inspector (Float/Tile,
                         15 presets, px readout). JSON v2 entries carry
                         mode + rect in grid cells; v0/v1 load as tile,
                         workspaceCount dropped. Float rules:
                         float/size/move in logical px, move monitor-
                         relative (verified), reserved band + gaps +
                         border added by hand -- a left-half float lands
                         at 12,50 941x1018, same as a tiled half. Unpinned
                         desktops get monitor_w/h expressions. "Capture
                         current" snapshots a desktop's layout: every open
                         window (hyprctl clients -j, minus the Settings
                         window itself) becomes a float at its current
                         geometry, tiled ones included; "Launch
                         apps" is plain gtk-launch (the rules place them;
                         the old classic `dispatch exec [workspace N]` was
                         rejected by this Lua-patched Hyprland). shell.qml
                         gained `//@ pragma IconTheme Adwaita` -- without it
                         no icon in this instance ever loaded. Verified via
                         a temp IPC hook (migration, rule output, real
                         kitty placement, tile switch, capture, render);
                         drag/click paths NOT mouse-tested.

                         Live layout (2026-09-26, same file): edits go to
                         per-desktop `drafts`; only "Save layout" writes
                         JSON + rules ("Revert" drops drafts and pauses
                         Live). "Live" polls hyprctl clients -j (600ms +
                         raw events) for the shown desktop: layout apps
                         show their real geometry and follow floating
                         state; open windows outside the layout are
                         "+ name" outlines (click to add, never
                         auto-added). Canvas edits to an open app are
                         `pending` (orange) until "Apply to windows":
                         hl.dsp.window.float/resize/move by address --
                         move takes GLOBAL coords, unlike the rule's
                         monitor-relative move. Canvas model is
                         key-gated and held while dragging. "Capture
                         current" became "Float all open" (draft only).
                         Verified via temp IPC hook on real windows
                         (follow, apply float + exact px, apply back to
                         tile, save, revert); mouse paths not tested.

                         Per-monitor desktops (2026-09-27) REPLACE the
                         global-number pins + Unpinned tab: every monitor
                         has desktops 1..X. Monitor k (saved order = bar
                         numbering) owns global ids (k-1)*10+1..X (DP-3
                         1..X, HDMI-A-1 11..1X). Inside the section a
                         desktop is "MON:n", never an id -- ids only exist
                         at save time, so reorder/count edits renumber
                         without losing apps. Source of truth:
                         ~/.local/state/quickshell/settings-desktops.json
                         (v3: monitors[] {name, desc, count, desktops{n:
                         {apps}}}); settings-workspace-apps.json is now
                         legacy (read once for the migration, left as is).
                         One draft/Save pipeline for everything (order ◀▶,
                         desktop −/+ stepper 1..10 -- can't go below the
                         highest desktop with apps, apps, placements):
                         Save writes JSON + ~/.config/hypr/{workspaces,
                         workspace-apps,desktops-data}.lua via tmp+mv,
                         `hyprctl reload config-only`, then moves open
                         windows whose desktop got a new id BY ADDRESS
                         (hl.dsp.workspace.change_id keeps the tiling but
                         silently no-ops on persistent workspaces --
                         tested), then a post pass `hl.dsp.workspace.move
                         { workspace, monitor }` for desktops left on the
                         wrong screen, focus desktop 1 where a monitor
                         shows a foreign one, restore focus + cursor, and
                         shows `hyprctl configerrors`. workspaces.lua rules
                         are persistent, default on desktop 1.
                         ~/.config/hypr/desktops.lua (hand-written,
                         require'd after hypr.bindings; no-op without
                         desktops-data.lua) rebinds SUPER(+SHIFT)(+ALT)+1..0
                         to desktop N of the FOCUSED monitor, SUPER+TAB/
                         scroll to m±1, SUPER+F1..F4 focus monitor k
                         (+cursor center), SUPER+SHIFT+F1..F4 send window
                         to monitor k, SUPER+SHIFT+ALT+arrows send window
                         (not workspace) to the adjacent monitor. Global
                         `qs_desktops` for `hyprctl repl` testing.
                         Migration (no state file): per monitor, its live
                         ws (live monitor wins over pin) + pins + app ids,
                         sorted -> 1,2,..; banner preview, applied by Save,
                         .bak-<date> of the old hypr files. Ran it
                         2026-09-27: DP-3 1,4 -> 1,2; HDMI 2,3 -> 11,12;
                         windows stayed on their screens, both on desktop 1.
                         Verified via temp IPC hooks (removed): generator
                         dry-run, migration, count 2->3->2 (ws 13 created/
                         removed, bar updated live through its FileView),
                         monitor swap + swap back (all windows kept their
                         screen), qs_desktops.focus/monitor per monitor.
                         NOT tested: real key presses, mouse clicks on the
                         new tabs/stepper/◀▶.

                         Relayout (2026-09-27, UI only -- no logic touched),
                         from the user's mockup + two rounds of markup.
                         Current layout, top to bottom:
                           - Header: title, unsaved pill (hover = what's
                             unsaved), Guide, Save layout, Revert. Wraps
                             under the title when narrow.
                           - StepGuide (1 Desktop -> 4 Window behavior):
                             HIDDEN by default, "Guide" toggles it
                             (`showGuide`, not persisted). Current step is
                             derived from state; clicking a step flashes
                             the matching Card (`flashStep`).
                           - "Desktops" card: monitor tabs, monitor block
                             (picture + number, name, W×H), desktop buttons
                             (count, orange dot = unsaved; "+" adds, hover
                             × on the last removes = the old −/+ stepper),
                             left/right-hand hint from x, ◀▶ renumber.
                           - "Applications" (AppList): ALL installed apps,
                             status line Pinned / Open here / Pinned to
                             Desktop n · MON / Unpinned, pinned first, pin
                             toggle (open-here app -> addLiveWindow, keeps
                             its geometry). Click = add in `newAppMode`,
                             double-click = float full, drag = drop.
                           - Toolbar: Live, Float all open, Apply now, Save
                             layout (captions under each), "Layout"
                             dropdown = `newAppMode` (tile|float), the mode
                             a click/pin adds an app in -- UI only, not
                             persisted; drops still decide by target.
                           - "Apps on this desktop": canvas fitted to the
                             free height at the monitor's aspect; empty
                             desktop = drop hint (+ "Example" only when
                             the canvas is >= 600px wide); tiled strip;
                             footer = inspector for the selected app
                             (Float/Tile, presets, px readout, Remove,
                             Done), else a legend.
                         The page fills the window: `fitHeight` from
                         Window.window.height, scrolls below
                         minEditorHeight (560).
                         `compact` (section < 1100px -- the normal case now
                         that the window tiles, ~700px at half a 1080p
                         screen): Desktops card goes full width above the
                         editor (one Component, desktopsComp, loaded into
                         either slot), Applications is a 190px column with
                         tighter rows (AppList `compact`), toolbar is one
                         row (ToolButton `compact`, labels "Float all" /
                         "Apply" / "Tiled|Floating", no captions, no
                         duplicate Save), legend hidden (its text is in the
                         "?" help of "Apps on this desktop"), trailing
                         "Desktop n · Monitor k" label hidden.
                         Verified: qmllint, journal clean (no binding
                         loops), screenshots wide (temp Timer hook,
                         removed: live outlines, empty overlay, pinned-
                         first list, tiled chip, inspector) and compact
                         (tiled 941×1018). Mouse paths NOT driven: pin
                         toggle, drag from the new list, Layout menu, Guide
                         / stepper flash, + / × desktops, "?" tips.
                         Known nit: in compact the canvas (monitor aspect)
                         leaves a gap above the tiled strip.
  workspaces/            Helpers of WorkspacesSection.qml (imported as
                         "workspaces"):
    PlacementCanvas.qml  dot-grid canvas, snapping move/resize, live /
                         pending / extra boxes; `emptyHint: false` when the
                         section draws its own empty state.
    AppList.qml          Applications list (see above); replaced the icon-
                         only AppIconList.qml (deleted).
    Card.qml             rounded panel: title, "?" help, `trailing` items,
                         `highlight` flash; children go into its Column.
    ToolButton.qml       icon/dot + label button, optional caption,
                         primary / checked / active / compact.
    HelpIcon.qml         "?" with a wrapped tip; bubble parented to the
                         window's contentItem so card clipping/z-order
                         can't cut it off.
    StepGuide.qml        the 4-step strip.
    SmallButton.qml      small pill button (◀▶, Launch/Clear apps,
                         Remove, Done).
                         Icons everywhere are FA7 Solid `\uXXXX` escapes;
                         check no literal private-use glyph slipped in with
                         `grep -P '[\x{e000}-\x{f8ff}]'`.
  SoundContent.qml       WIRED (2026-08-27). Own copy, not shared with
                         ../panels/panels/SoundContent.qml (identical
                         base -- the quick-panel version wasn't touched).
                         Added on top of the existing output/input
                         volume+mute:
                           - Output/input device pickers: "Change output"/
                             "Change input" expand a list of every
                             non-stream Pipewire audio node
                             (`Pipewire.nodes.values.filter(n => n.audio &&
                             ...)`, `isSink` distinguishes output vs input),
                             clicking one sets
                             `Pipewire.preferredDefaultAudioSink/Source`.
                           - "Listen to input": spawns
                             `pw-loopback -C <default source> -P <default
                             sink>`, killed (SIGTERM via `running = false`)
                             on toggle-off; restarts itself if the default
                             source/sink changes while active.
                           - Sound cards (2026-09-25): per-card profile
                             picker via `pactl -f json list cards` /
                             `pactl set-card-profile` (Quickshell's
                             Pipewire module has no device/profile API).
                             Lists only available profiles + the active
                             one, by pactl priority.
                           - Mute icons (output, input, per-app) were
                             empty strings in this copy -- glyphs lost
                             when copied from ../panels/panels/; restored
                             as \uXXXX escapes (mic row uses microphone
                             glyphs, not the panel's speaker).
                           - "Listen to input" state/process moved to
                             shell.qml 2026-09-24 (survives tab switches;
                             intentionally not restored at login).
                           - Voice isolation NOW (2026-09-24): runtime
                             `pactl load-module module-echo-cancel`, not
                             the drop-in described below. Runtime modules
                             vanish on reboot, so enabling touches
                             ~/.local/state/quickshell/settings-voice-
                             isolation.enabled and shell.qml re-loads the
                             module at startup (waits up to 20s for
                             pipewire-pulse). A bare pipewire restart
                             mid-session still drops it until the next
                             settings-service start. The original
                             drop-in approach, for history:
                           - "Experimental" → "Voice isolation": writes a
                             `libpipewire-module-echo-cancel` drop-in to
                             `~/.config/pipewire/pipewire.conf.d/omarchy-
                             settings-voice-isolation.conf` (library.name =
                             aec/libspa-aec-webrtc, confirmed installed at
                             /usr/lib/spa-0.2/aec/libspa-aec-webrtc.so;
                             aec.args turns on webrtc gain_control,
                             noise_suppression, high_pass_filter,
                             voice_detection) and
                             `systemctl --user restart pipewire
                             wireplumber pipewire-pulse` to load it;
                             disabling removes the file and restarts the
                             same services. Toggle state is read back on
                             load by checking whether the conf file exists.
                             Creates a "Voice Isolation (Experimental)"
                             virtual source -- deliberately not auto-set as
                             default, the user picks it from "Change
                             input" once enabled, reusing the picker above
                             instead of a second code path.
                           - NOT click-tested end-to-end: toggling voice
                             isolation restarts the user's real pipewire/
                             wireplumber/pipewire-pulse services, which
                             would audibly interrupt whatever audio is
                             playing right now -- deliberately not
                             exercised unattended, same caution as the
                             Display section's live-apply path. `aec.args`
                             SPA-JSON syntax and the drop-in location/
                             filename (`~/.config/pipewire/pipewire.conf.d/
                             *.conf`) are per
                             `man libpipewire-module-echo-cancel`'s own
                             example config, not verified by loading it.
                             qmllint passes on the file; no synthetic mouse
                             input available in this environment to
                             actually click the new toggles/pickers.
  NotificationsSection.qml   REBUILT 2026-09-27 from the user's mockup,
                         only features with a real backend (no lock
                         screen, badges, gaming, presentation). Writes
                         ~/.local/state/quickshell/notifications-prefs.json
                         instantly (no Save; Reset = two-click arm) which
                         ../panels/panels/NotificationState.qml watches and
                         enforces -- logic + schema in the waybar README's
                         "prefs from Settings > Notifications". Mode still
                         via `qs ipc -c panels call notifications setMode`:
                         master off = muted, banners off = minimal, so the
                         waybar bell and this page never disagree. Cards:
                         master (+ unread, Clear all), DND (+ duration),
                         Automatic quieting (quiet hours with HH:MM fields,
                         fullscreen), Behavior (banners, sound file via
                         zenity + play, grouping, history), Routing (all /
                         focused / specific display / follow app),
                         Applications (apps from the status file's `apps`;
                         priority pill cycles, columns allowed / banner /
                         sound / gets through DND). Stacks below 1100px
                         (`compact`). Helpers in sections/notifications/:
                         Toggle, SettingRow, Dropdown (list parented to the
                         window contentItem), Chip.
                         Verified: qmllint, journals clean, wide screenshot
                         (1896px) with real apps. NOT verified: compact
                         render, mouse clicks on any control.
  UserSection.qml        WIRED (2026-09-05), scoped with the user to
                         exactly two things rather than the full "user
                         configuration" space the old stub flagged as
                         ambiguous:
                           - Display name + avatar via AccountsService
                             (org.freedesktop.Accounts over D-Bus, shelled
                             through busctl -- no native QML D-Bus binding,
                             same "shell out" convention as DisplaySection's
                             hyprctl calls). FindUserByName resolves the
                             own user's object path from $USER rather than
                             hardcoding /User1000. Confirmed end-to-end by
                             hand (busctl get/set RealName round-tripped,
                             reverted after) that changing your OWN
                             RealName/IconFile needs no auth prompt --
                             `org.freedesktop.accounts.change-own-user-data`
                             is "implicit any: yes" per `pkaction
                             --verbose` on this box.
                             AccountsService.SetAutomaticLogin exists on
                             the User object too but is deliberately unused
                             -- it needs admin auth AND has no consumer
                             here (see Autologin below), so wiring it up
                             would flip a property nothing reads.
                           - Autologin: this box has no display manager or
                             greeter installed at all (checked: sddm/gdm/
                             lightdm/greetd all absent, no
                             /etc/systemd/system/display-manager.service --
                             confirmed live, not assumed) -- Hyprland is
                             started manually from a TTY. "Autologin" here
                             means systemd getty@tty1 autologin
                             (`agetty --autologin`) plus auto-exec'ing
                             Hyprland from ~/.bash_profile, a new boot-path
                             change touching root-owned files outside
                             ~/.config, not a toggle on something that
                             already exists. Per explicit direction this
                             section only *displays* the exact commands in
                             a monospace block with a "Copy" button --
                             it never shells out as root itself.
                           - Copy-to-clipboard uses `wl-copy "<text>"`
                             (text as a single positional arg, confirmed
                             via `wl-copy --help` and a live paste test) --
                             no stdin piping, no shell, no escaping needed.
                           - NOT click-tested end-to-end: the Settings
                             window briefly opened via `qs ipc -c settings
                             call settings open user` during this session
                             but closed again within ~1s (a live Arma
                             Reforger session was running on this desktop
                             at the time -- most likely the user closed it
                             themselves rather than a crash, since the qs
                             process kept running with no errors in
                             `journalctl --user -u quickshell-settings`
                             other than the expected "Cannot open:
                             file:///home/anza/.face" WARN for the default
                             icon path not existing yet, which the Image's
                             `visible: status === Image.Ready` guard
                             already handles -- falls back to the
                             initial-letter avatar). `qmllint` passes.
                             Verified directly instead: the busctl
                             FindUserByName/get-property/SetRealName round
                             trip (set to a test value, read back, reverted
                             to empty) and the wl-copy positional-arg
                             clipboard behavior with embedded newlines.
                             Actual clicks on the Save/Set/Copy
                             buttons/text fields have not been driven by a
                             real mouse -- same standing caveat as
                             everywhere else in this doc; do a manual pass
                             when the desktop is free.
```

## theme

Same `Theme.qml` instance pattern as the bar shelf: `FileView(colors.json,
watchChanges: true)`, regenerated by the Omarchy theme pipeline on every
`omarchy-theme-set`. This app reads `../panels/colors.json` via the relative
import — no separate colors.json, no separate theme-reactivity wiring to
maintain.

## known gaps / not done

- WiFi section needs NetworkManager active -- as of 2026-09-24 it is
  (systemd-networkd inactive), so the old "networkd manages eno1" gap is
  resolved.
- Display section: read path (`hyprctl monitors -j`, populating both
  monitor cards with live mode/position/scale) confirmed against real
  hardware 2026-08-21 — matches the actual DP-2+HDMI-A-2 layout. The
  live-apply path (`hyprctl keyword monitor` / monitors.lua rewrite) is
  still **not** click-tested end-to-end — deliberately not exercised
  unattended since a bad resolution/position write can leave a monitor in
  an unusable mode with no one at the desk to recover it. Click-test once
  per monitor with the user present before trusting it.
- Themes and Workspaces sections: wired 2026-08-21, see file map above.
  Verified end-to-end against the live session (not just QML-loaded):
  screenshotted the theme grid rendering all 22 real thumbnails with the
  active theme (solitude) correctly accent-highlighted (window rule
  temporarily bumped to 860×1400 to see the whole grid without scrolling —
  no synthetic input available in this environment to actually drive the
  Flickable, reverted after); all-10-workspaces × both-monitors grid,
  empty state matching the fresh workspaces.lua. Ran each section's exact
  apply command by hand: theme-grid's per-output swaybg invocation
  (`swaybg -o DP-2 -i a -m fill -o HDMI-A-2 -i b -m fill`) confirmed via
  `pgrep`/screenshot to actually put two different images on two
  monitors; the per-screen JSON override write+read round-trip confirmed
  by writing a test assignment by hand, restarting `qs -c settings`, and
  screenshotting the "Custom" label + correct thumbnail rendering for
  that monitor; workspaces.lua write + `hyprctl reload` + `hyprctl
  workspacerules -j` — confirmed the rule actually took effect. All test
  state (wallpaper, workspaces.lua, window rule size) reverted after.
  Actual mouse clicks on the tiles/pills themselves still weren't driven
  (no synthetic input in this environment) — same caveat as everywhere
  else in this doc.
- Notifications section: rebuilt 2026-09-27 (see file map). No sound file
  is installed on this box, so Sound stays silent until one is chosen.
- User section additions (2026-09-25): avatar "Browse…" (zenity
  --file-selection via xdg-desktop-portal-gtk -- confirmed Hyprland
  floats it, so it doesn't hide behind this window; the chosen path is
  applied straight through saveIconFile()) and "Change password…"
  (opens `passwd` in kitty, waits for a keypress so the result stays
  readable -- the password is never handled by QML). Rendered +
  screenshotted; clicks not driven.
- User section: scoped 2026-09-05 to display name/avatar (AccountsService)
  and a display-only autologin how-to (no display manager installed on
  this box, so it's TTY autologin instructions, not a toggle) — see file
  map above for exactly what was and wasn't verified.
- Sound section: device pickers and "Listen to input" only touch existing
  Pipewire nodes/processes, low risk. The new "Experimental" voice
  isolation toggle restarts pipewire/wireplumber/pipewire-pulse to load or
  unload its filter-chain module — not click-tested live for the reason
  above (would interrupt real audio), see sections/SoundContent.qml entry
  above for exactly what was and wasn't verified.

## app-launcher entry (2026-08-21)

`~/.local/share/applications/omarchy-settings.desktop` makes Settings show
up in the center-bar launcher's APPLICATIONS/RECENT list (scanned by
`../panels/scripts/list-apps.py`), not just reachable via the `#settings@`
deep-link. `Name=Settings` (not "Omarchy Settings" -- that's only the
window title, matched by the Hyprland float/center rule).
`Exec=qs ipc -c settings call settings toggle ""` -- the trailing `""` is
required, not decorative: `shell.qml`'s `IpcHandler.toggle(section:
string)` has no default value, so `qs ipc` rejects a bare no-arg call with
"Too few arguments provided". This was already silently broken on the
`SUPER + I` keybind in `~/.config/hypr/bindings.lua` before this session --
fixed there too, same empty-string fix.

`Icon=emblem-system` -- a real gear/cog glyph (confirmed by rendering the
candidate SVGs to PNG and looking at them; `preferences-system` is a
wrench+screwdriver in Adwaita, not a gear). Getting here required fixing a
real, pre-existing, system-wide bug: `org.gnome.desktop.interface
icon-theme` is set to `Papirus-Dark`, which **isn't installed** on this
box, and `QIcon::fromTheme()` doesn't fall back to `hicolor`/`Adwaita` on
its own here -- confirmed with a throwaway `qs -p` script calling
`Quickshell.hasThemeIcon()`, which returned `false` for *every* name
tried, including long-installed ones (`network-wired`, `steam`) --
matching the `Could not load icon ...` WARNs already sitting in the qs
log before this session touched anything. Fixed app-wide (not just for
this one icon) with `//@ pragma IconTheme Adwaita` as the first line of
`../panels/shell.qml` (Adwaita is actually installed, with AdwaitaLegacy
providing the non-symbolic fallback) -- re-tested `hasThemeIcon` after and
everything resolves now, including icons that were broken before.

`~/.local/state/quickshell/launcher-history.json` had a stale test entry
(`omarchy-settings` with an old absolute-path icon value from an
intermediate version of this work) picked up during testing -- corrected
in place to `emblem-system` rather than left inconsistent with the real
`.desktop` file.
