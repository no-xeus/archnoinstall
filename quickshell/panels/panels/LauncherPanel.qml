import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland

// Center-bar launcher: one per screen (see shell.qml's Variants), hover-
// triggered rather than click-triggered like MenuPanel.qml's shelf. Two
// parts share this one PanelWindow, both fixed at the same width (no
// width animation, same "already at its final width the instant it
// appears" convention as MenuPanel.qml -- only height animates):
//   - a transparent "catcher" strip exactly matching the bar's own row
//     (same margins.top(6)/height(32) as Waybar), horizontally centered,
//     that does nothing but detect hover -- it deliberately draws nothing
//     of its own so Waybar's own `hyprland/window` title underneath is
//     what's actually seen at rest; only a hover highlight is drawn.
//   - a dropdown that grows downward from that row when hovered, same
//     "extends from the bar" language as the shelf, capped so it can never
//     reach past the screen's vertical midpoint (scrolls internally past
//     that instead of growing further).
//
// exclusiveZone: -1 (not 0 like MenuPanel) is the load-bearing difference
// from the shelf: 0 gets pushed below Waybar's own reserved 38px (see
// waybar README gotcha #4); -1 tells the compositor this surface has no
// opinion about exclusive zones and may overlap them, which is required
// for the catcher to sit ON the bar's row instead of below it.
PanelWindow {
    id: panel
    property var theme: ({ background: "#1a1b26", darkBackground: "#13141c", lighterBackground: "#24283b", foreground: "#a9b1d6", darkForeground: "#565f89", accent: "#7aa2f7", selection: "#292e42", muted: "#414868", red: "#f7768e", orange: "#eb927b", yellow: "#e0af68", green: "#9ece6a", cyan: "#449dab", blue: "#7aa2f7", magenta: "#ad8ee6" })

    readonly property int barRowHeight: 32
    readonly property int barMarginTop: 6
    readonly property int panelWidth: 468 // 440 content + 28 (14px margin each side)

    // Two independent open reasons: hoverOpen (mouse-driven, this file's
    // own MouseArea below) and forceOpen (SUPER+R, bound in from shell.qml
    // -- see the "panels" IpcHandler's toggleLauncher()). Kept separate
    // rather than one flag because they close differently: forceOpen must
    // survive the mouse never having entered the panel at all (no hover to
    // "leave"), and hoverOpen's close-hysteresis (closeTimer) shouldn't
    // apply to a keybind-opened panel just because the mouse happens to
    // drift across it.
    property bool hoverOpen: false
    property bool forceOpen: false
    // HyprlandMonitor* shell.qml captured at the moment forceOpen was set
    // true -- forceOpen alone is shared across every screen (SUPER+R has no
    // notion of "which monitor"), so without this every screen would open
    // *and* every screen's LauncherContent would call forceActiveFocus() on
    // its own search field, racing for the one keyboard focus a wlr-layer-
    // shell session can actually grant. Gating by identity against this
    // screen's own monitor means only the screen the user was actually on
    // ever sets forceOpenHere, so only its search field grabs focus.
    property var forceOpenMonitor: null
    readonly property bool forceOpenHere: panel.forceOpen && Hyprland.monitorFor(panel.screen) === panel.forceOpenMonitor
    readonly property bool open: hoverOpen || forceOpenHere
    property var usage: null // AppUsage from shell.qml, for LauncherContent's recent-apps row
    signal closeRequested() // tells shell.qml to clear forceOpen too, on pick/Escape

    visible: true // the catcher itself is always mapped (it's how hover is detected); dropdown visibility is separate
    color: "transparent"
    surfaceFormat.opaque: false
    exclusiveZone: -1
    WlrLayershell.layer: WlrLayer.Top // see gotcha #8 in the waybar README -- Overlay auto-grabs focus on map
    WlrLayershell.namespace: "panels-launcher"
    // OnDemand (the passive default, used while merely hovered) turns out
    // to only actually get granted by Hyprland alongside a real pointer
    // event reaching this surface -- fine for hover (which IS one), but an
    // async property change from the SUPER+R keybind's `qs ipc` call has
    // no pointer event behind it at all, so OnDemand alone silently never
    // grabs real keyboard focus for that path (confirmed: the layer opens
    // on the right monitor, but kitty/whatever was focused stays focused).
    // Exclusive is an unconditional compositor-level grab that doesn't
    // depend on any such event -- switching to it specifically while
    // forceOpenHere is the reason this panel is open (an explicit keybind
    // press, unlike incidental hover) fixes that path without changing
    // hover's existing (working, less disruptive) OnDemand behavior.
    WlrLayershell.keyboardFocus: panel.forceOpenHere ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.OnDemand

    anchors.top: true // no left/right -- unanchored horizontal axis centers automatically (wlr-layer-shell protocol)
    margins.top: panel.barMarginTop

    readonly property real maxDropHeight: Math.max(120, panel.screen.height / 2 - panel.barMarginTop - panel.barRowHeight)

    implicitWidth: panel.panelWidth
    implicitHeight: panel.barRowHeight + (panel.open ? Math.min(panel.maxDropHeight, dropLoader.item ? dropLoader.item.implicitHeight + 28 : 0) : 0)
    // Animate only the open/close transition itself, not every implicitHeight
    // change that happens while already open -- the result list (and so
    // dropLoader.item.implicitHeight) recomputes on every keystroke, and at
    // normal typing speed each keystroke lands well inside the previous
    // tween's 90ms, so without this guard the animation never gets to settle:
    // it keeps chasing a moving target and the window visibly judders/
    // overshoots instead of smoothly resizing. Scoping the Behavior to just
    // the transition window (same "Timer-gated boolean" pattern as
    // closeTimer/autoFocusTimer below) keeps the nice grow-from-the-bar/
    // shrink-back animation on open/close, while a same-state resize from
    // typing just snaps to the new size immediately.
    property bool _animatingTransition: false
    onOpenChanged: {
        _animatingTransition = true
        transitionAnimGuard.restart()
        if (!open) hoverDwelled = false
    }
    Behavior on implicitHeight {
        enabled: panel._animatingTransition
        NumberAnimation { duration: 90; easing.type: Easing.OutCubic }
    }
    Timer { id: transitionAnimGuard; interval: 90; onTriggered: panel._animatingTransition = false }

    // Hover hysteresis: a short close-delay so moving from the catcher row
    // down into the dropdown content doesn't flicker-close between the
    // two, but skipped entirely while the search field has keyboard focus
    // -- once the user is actively typing, mouse-away should not yank the
    // panel shut under them.
    //
    // MouseArea{hoverEnabled:true}, not HoverHandler: every other
    // interactive surface in this codebase (MenuPanel and its Sound/
    // Network/Bluetooth/DisplayContent) uses MouseArea, proven to receive
    // real pointer input on this compositor; HoverHandler was untested
    // (this build only ever forced `open` via a property override, never
    // a real hover) and turned out not to actually receive hover here --
    // switched to the proven pattern. Declared first (backmost) so the
    // dropdown's own row/swatch MouseAreas, declared after, still get
    // click priority over this one where they overlap it.
    MouseArea {
        id: hoverArea
        anchors.fill: parent
        hoverEnabled: true
        onEntered: {
            closeTimer.stop()
            // Hover-intent delay rather than opening on first contact: the
            // strip sits mid-bar, so the pointer crossing it on the way to
            // the tray/clock/workspaces used to pop the panel open every
            // time. Re-entering during the close grace period (already
            // open) just cancels the close, no delay.
            if (panel.hoverOpen) focusDwellTimer.restart()
            else openDelayTimer.restart()
        }
        onExited: {
            openDelayTimer.stop()
            focusDwellTimer.stop()
            // Gated on an actually-typed query: once the user is mid-search,
            // mouse-away shouldn't yank it shut. The other way out of that
            // state is focus loss (clicking another window) -- see
            // LauncherContent's focusLost.
            if (!dropLoader.item || dropLoader.item.query.length === 0) closeTimer.restart()
        }
    }
    Timer {
        id: openDelayTimer
        interval: 200
        onTriggered: {
            panel.hoverOpen = true
            focusDwellTimer.restart()
        }
    }
    Timer {
        id: closeTimer
        interval: 220
        onTriggered: {
            if (!dropLoader.item || dropLoader.item.query.length === 0) panel.hoverOpen = false
        }
    }
    // Keyboard focus is only taken deliberately: immediately for SUPER+R or
    // a click into the field, but for hover only once the pointer has
    // rested on the open panel for a moment -- so passing over it no longer
    // silently redirects typing away from the focused window.
    // Reset on close in onOpenChanged above.
    property bool hoverDwelled: false
    Timer {
        id: focusDwellTimer
        interval: 300
        onTriggered: if (panel.hoverOpen && hoverArea.containsMouse) panel.hoverDwelled = true
    }

    Rectangle {
        // Catcher row -- only paints a hover highlight, otherwise
        // transparent so Waybar's own title text shows through.
        anchors.horizontalCenter: parent.horizontalCenter
        y: 0
        width: panel.panelWidth
        height: panel.barRowHeight
        radius: 8
        color: panel.theme.lighterBackground
        opacity: hoverArea.containsMouse && !panel.open ? 0.55 : 0
        Behavior on opacity { NumberAnimation { duration: 90 } }
    }

    Rectangle {
        visible: panel.open
        anchors.horizontalCenter: parent.horizontalCenter
        y: panel.barRowHeight
        width: panel.panelWidth
        height: Math.max(0, panel.height - panel.barRowHeight)
        color: panel.theme.background
        topLeftRadius: 0
        topRightRadius: 0
        bottomLeftRadius: 12
        bottomRightRadius: 12
        border.width: 1
        border.color: panel.theme.selection
        clip: true

        Flickable {
            id: dropFlickable
            anchors.fill: parent
            anchors.margins: 14
            contentWidth: width
            contentHeight: dropLoader.item ? dropLoader.item.implicitHeight : 0
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Loader {
                id: dropLoader
                width: parent.width
                active: panel.open
                sourceComponent: LauncherContent {
                    theme: panel.theme
                    usage: panel.usage
                    active: panel.open
                    // Lets arrow-key navigation scroll the selected row into
                    // view once there are more results than fit in the
                    // height-capped dropdown -- see LauncherContent's
                    // _ensureSelectedVisible.
                    scrollArea: dropFlickable
                    // Grab keyboard focus for SUPER+R right away, and for
                    // hover only after the dwell above (see hoverDwelled).
                    autoFocusOnOpen: panel.forceOpenHere || panel.hoverDwelled
                    onActivated: {
                        closeTimer.stop()
                        // Deferred: this signal is still unwinding inside a
                        // MouseArea.onClicked belonging to the very item
                        // (LauncherContent, hosted by this Loader) that's
                        // about to be torn down -- setting hoverOpen here
                        // synchronously would deactivate the Loader mid-
                        // click. Qt.callLater pushes the actual close to
                        // the next event loop turn instead.
                        Qt.callLater(() => {
                            panel.hoverOpen = false
                            panel.closeRequested()
                        })
                    }
                }
            }
        }
    }
}
