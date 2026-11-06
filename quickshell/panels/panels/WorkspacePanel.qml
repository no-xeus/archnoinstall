import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Widgets

// Left-of-bar monitor/desktop switcher: one per screen (see shell.qml's
// Variants), replacing Waybar's own `hyprland/workspaces` module (removed
// from ~/.config/waybar/config.jsonc). Every bar shows a button for *every*
// monitor -- not just its own workspaces, which is what the Waybar module
// did -- so any desktop on any screen is reachable from wherever you are.
// Per-monitor desktops (2026-09-27): monitor numbers and each monitor's
// desktops 1..X come from Settings > Workspaces
// (~/.local/state/quickshell/settings-desktops.json, watched live) --
// monitor k owns the global workspace ids (k-1)*10 + 1..X, see
// settings/sections/WorkspacesSection.qml and ~/.config/hypr/desktops.lua.
//
//   - Right-click a monitor button: toggle a grid under it listing that
//     monitor's desktops 1..X (the count is set in Settings), plus any
//     other workspace currently on that screen, labeled with its owner
//     (e.g. "2~Desktop1" after a monitor was unplugged). Right-clicking
//     the other button switches the grid over. No hover trigger (removed 2026-09-26 at the user's request);
//     the grid only closes on its own when the mouse leaves the surface,
//     as the click-outside dismiss (this surface can't see clicks outside).
//   - Left-click a monitor button: jump to that monitor's current desktop.
//   - Click a tile: switch to that desktop.
//   Both clicks also put the mouse on the target monitor (see _go).
//   - Scroll over the buttons: next/previous desktop on the focused
//     monitor (m+1/m-1, never crossing to the other screen).
//
// Same layering trick as LauncherPanel: exclusiveZone -1 lets this surface
// sit ON Waybar's row (Waybar's left module slot is now empty underneath).
// Width is fixed at the grid's width, open or closed -- only the height
// changes. Resizing horizontally on open/close (68 <-> 274px) made the
// monitor numbers flicker as the surface was reconfigured. The extra width
// only covers Waybar's empty left slot, so it blocks nothing clickable.
PanelWindow {
    id: panel
    property var theme: ({ background: "#1a1b26", darkBackground: "#13141c", lighterBackground: "#24283b", foreground: "#a9b1d6", darkForeground: "#565f89", accent: "#7aa2f7", selection: "#292e42", muted: "#414868", red: "#f7768e", orange: "#eb927b", yellow: "#e0af68", green: "#9ece6a", cyan: "#449dab", blue: "#7aa2f7", magenta: "#ad8ee6" })
    property var usage: null // AppUsage from shell.qml -- window class -> app icon

    readonly property int barRowHeight: 32
    readonly property int barMarginTop: 6
    readonly property int stripPadding: 4
    readonly property int buttonWidth: 30
    readonly property int tileWidth: 124
    readonly property int tileHeight: 50
    readonly property int tileSpacing: 6
    readonly property int dropPadding: 10
    readonly property int dropWidth: 2 * tileWidth + tileSpacing + 2 * dropPadding

    // Monitor numbering = the order saved in Settings > Workspaces;
    // monitors it doesn't know yet follow, left to right.
    // Two-step on purpose: a binding straight to a freshly sorted array
    // hands the Repeater a *new* model on every re-evaluation, and a
    // Repeater rebuilds every delegate on any model reassignment. monitorKey
    // is a string, so it only notifies on a real add/remove/reorder, and
    // only then is `monitors` reassigned. The HyprlandMonitor objects inside
    // stay live, so per-button state (focused) still updates in place.
    function _rank(mon) {
        const i = panel.layout.findIndex(m => m.name === mon.name)
        return i >= 0 ? i : Infinity
    }
    function _sortedMonitors() {
        return Hyprland.monitors.values.slice().sort((a, b) => {
            const ra = panel._rank(a), rb = panel._rank(b)
            if (ra !== rb) return ra < rb ? -1 : 1
            return a.x - b.x || a.y - b.y
        })
    }
    readonly property string monitorKey: panel._sortedMonitors().map(m => m.name).join(",")
    property var monitors: []
    onMonitorKeyChanged: panel.monitors = panel._sortedMonitors()
    readonly property int stripWidth: 2 * stripPadding + monitors.length * buttonWidth

    // Index into monitors of the open grid, -1 = closed.
    property int openIndex: -1
    readonly property bool open: openIndex >= 0 && openIndex < monitors.length

    // [{ name, count }] in monitor order, from Settings (see header).
    readonly property int stride: 10
    property var layout: []
    property FileView _desktopsFile: FileView {
        path: Quickshell.env("HOME") + "/.local/state/quickshell/settings-desktops.json"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            try {
                const d = JSON.parse(text())
                panel.layout = (d.monitors || []).map(m => ({ name: m.name, count: m.count | 0 }))
            } catch (e) {}
        }
    }

    // Hidden while this monitor shows a fullscreen window -- the surface
    // is on the Overlay layer (below), which would otherwise draw over it.
    readonly property var ownMonitor: Hyprland.monitorFor(panel.screen)
    visible: !(panel.ownMonitor && panel.ownMonitor.activeWorkspace && panel.ownMonitor.activeWorkspace.hasFullscreen)
    color: "transparent"
    surfaceFormat.opaque: false
    exclusiveZone: -1
    // Overlay, not Top (unlike LauncherPanel): this strip draws real
    // content over Waybar's row, and on the same Top layer Waybar wins
    // whenever it maps after us (any `pkill -SIGUSR2 waybar` reload), so
    // the buttons vanished under the bar. The focus-grab reason Top is
    // used elsewhere doesn't apply: keyboardFocus is None, never OnDemand.
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "panels-workspaces"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None // mouse-only; never steals typing

    anchors.top: true
    anchors.left: true
    margins.top: panel.barMarginTop
    margins.left: 10 // Waybar's margin-left

    // Always flush with the bar's left edge -- following the open button
    // made the grid jump sideways when switching monitors. Which monitor it
    // belongs to is shown by that button's highlight instead.
    readonly property int dropX: 0
    implicitWidth: Math.max(panel.stripWidth, panel.dropX + panel.dropWidth)
    // The surface never resizes on open/close: every layer-surface resize
    // is a reconfigure Hyprland redraws, and even a height-only resize
    // (animated, so ~6 of them per open/close) still made the monitor
    // numbers flicker. Instead the surface is sized for the tallest grid
    // any monitor currently needs (min 4 rows), the grid reveals itself
    // inside it (dropBox's height animation), and `mask` below keeps the
    // transparent remainder click-through. The size only changes when a
    // monitor's desktop count crosses a row boundary -- rare.
    readonly property int gridRows: Math.max(4, Math.ceil(Math.max(0, ...panel.monitors.map(m => panel.desktopsFor(m).length)) / 2))
    implicitHeight: panel.barRowHeight + 2 * panel.dropPadding + panel.gridRows * panel.tileHeight + (panel.gridRows - 1) * panel.tileSpacing

    // Input region: just the button strip while closed (so the empty
    // transparent area below and beside it passes clicks through to
    // windows/Waybar), strip + grid while open.
    Item {
        id: maskItem
        width: panel.open ? panel.implicitWidth : panel.stripWidth
        height: panel.barRowHeight + (panel.open ? dropBox.height : 0)
    }
    mask: Region { item: maskItem }

    // Last opened monitor index -- kept through the close animation so the
    // grid's labels/tiles don't blank out while it's still sliding shut.
    property int shownIndex: 0
    onOpenIndexChanged: if (openIndex >= 0) shownIndex = openIndex

    onOpenChanged: {
        if (!open) return
        // HyprlandToplevel.lastIpcObject (for window classes -> tile icons)
        // is only filled in by an explicit refresh.
        Hyprland.refreshToplevels()
    }

    // ---- data -------------------------------------------------------------

    // Tile label: <owner monitor number>~Desktop<n>, from the id alone
    // (id 12 = monitor 2, desktop 2). Named workspaces show their name.
    function _label(id, name) {
        if (name && name !== String(id)) return name
        const k = Math.floor((id - 1) / panel.stride)
        return (k + 1) + "~Desktop" + (id - k * panel.stride)
    }
    // Tiles for one monitor: its desktops 1..X (persistent, so they exist;
    // "missing" = not created yet, dimmed), then any other workspace on
    // that screen. Plain data only (no workspace objects) so it can be
    // compared by value -- see tilesKey.
    function desktopsFor(mon) {
        const all = Hyprland.workspaces.values.filter(w => w.id > 0)
        const k = panel.layout.findIndex(m => m.name === mon.name)
        const out = []
        if (k >= 0) {
            for (let n = 1; n <= panel.layout[k].count; n++) {
                const id = k * panel.stride + n
                const w = all.find(x => x.id === id)
                out.push({ kind: w ? "ws" : "missing", id: id, label: panel._label(id, w ? w.name : "") })
            }
        }
        for (const w of all) {
            if (w.monitor === mon && !out.some(t => t.id === w.id))
                out.push({ kind: "ws", id: w.id, label: panel._label(w.id, w.name) })
        }
        return out
    }

    // Same key-gating as monitorKey: the tile list only gets reassigned
    // (and the tiles rebuilt) when desktops are actually added, removed,
    // renamed or moved between monitors -- not on every workspace event.
    // Live per-tile state comes from each tile's own `ws` binding instead.
    // Empty while closed, but `tiles` keeps its last value then (only a
    // non-empty key is applied) so the closing animation still has content.
    readonly property string tilesKey: panel.open ? JSON.stringify(panel.desktopsFor(panel.monitors[panel.openIndex])) : ""
    property var tiles: []
    onTilesKeyChanged: if (panel.tilesKey) panel.tiles = JSON.parse(panel.tilesKey)

    function _wsById(id) {
        return id > 0 ? (Hyprland.workspaces.values.find(w => w.id === id) || null) : null
    }

    // ---- actions ----------------------------------------------------------

    function _center(mon) {
        const s = mon.scale || 1
        return { x: Math.round(mon.x + mon.width / s / 2), y: Math.round(mon.y + mon.height / s / 2) }
    }

    // One `hyprctl --batch` per action. Lua-form dispatches -- this
    // Hyprland is Lua-patched and rejects classic `dispatch workspace N`
    // (see ~/.config/waybar/README.md gotcha #1).
    function _dispatch(exprs) {
        Quickshell.execDetached(["hyprctl", "--batch", exprs.map(e => "dispatch " + e).join(" ; ")])
    }

    // Focus a desktop and make sure the mouse ends up on its monitor.
    // cursor.warp_on_change_workspace (looknfeel.lua) already warps to the
    // desktop's window when the active workspace actually changes, so the
    // explicit center-warp is only added when that won't happen: an empty
    // desktop, or one that's already showing (only monitor focus changes).
    function _go(mon, wsId, hasWindows, alreadyActive) {
        const exprs = ['hl.dsp.focus({ monitor = "' + mon.name + '" })']
        if (wsId > 0) exprs.push('hl.dsp.focus({ workspace = "' + wsId + '" })')
        if (!hasWindows || alreadyActive || wsId <= 0) {
            const c = panel._center(mon)
            exprs.push("hl.dsp.cursor.move({ x = " + c.x + ", y = " + c.y + " })")
        }
        panel._dispatch(exprs)
        panel.openIndex = -1
    }

    // Already there (focused monitor / its showing desktop): just close --
    // re-dispatching would only snap the cursor to the screen center.
    function activateMonitor(mon) {
        if (mon.focused) { panel.openIndex = -1; return }
        panel._go(mon, 0, false, true)
    }

    function activateTile(mon, tile, ws) {
        if (ws && ws.active && mon.focused) {
            panel.openIndex = -1
        } else {
            const hasWindows = ws ? ws.toplevels.values.length > 0 : false
            panel._go(mon, tile.id, hasWindows, ws ? ws.active : false)
        }
    }

    Component.onCompleted: panel.monitors = panel._sortedMonitors()

    // Windows opened while the grid is up would otherwise show as "empty"
    // until the next open -- their lastIpcObject.class needs a refresh.
    Connections {
        target: Hyprland
        enabled: panel.open
        function onRawEvent(event) {
            if (event.name === "openwindow") Qt.callLater(Hyprland.refreshToplevels)
        }
    }

    // ---- open / close -----------------------------------------------------

    function toggleGrid(i) {
        panel.openIndex = panel.openIndex === i ? -1 : i
    }

    // Close-on-leave, standing in for click-outside. Every hover-enabled
    // MouseArea here (this one, the buttons', the tiles') stops closeTimer
    // on enter and restarts it on exit. That alone isn't enough: when the
    // *enter* on the newly hovered area arrives before the *exit* on the old
    // one (hoverArea -> button, tile -> tile), the exit's restart lands last
    // and the grid closed 400ms later with the mouse still on it. So the
    // timer only arms a check -- it closes only if no area here actually
    // contains the mouse when it fires.
    function _enter() { closeTimer.stop() }
    function _leave() { if (panel.open) closeTimer.restart() }
    function _hovered() {
        if (hoverArea.containsMouse) return true
        for (const r of [btnRepeater, tileRepeater]) {
            for (let i = 0; i < r.count; i++) {
                const it = r.itemAt(i)
                if (it && it.hovered) return true
            }
        }
        return false
    }

    function _wheel(wheel) {
        panel._dispatch(['hl.dsp.focus({ workspace = "' + (wheel.angleDelta.y > 0 ? "m+1" : "m-1") + '" })'])
    }

    // Declared first (backmost) so the buttons' and tiles' own MouseAreas
    // get click priority -- same arrangement as LauncherPanel's hoverArea.
    MouseArea {
        id: hoverArea
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.NoButton
        onEntered: panel._enter()
        onExited: panel._leave()
        onWheel: (wheel) => panel._wheel(wheel)
    }
    Timer { id: closeTimer; interval: 400; onTriggered: if (!panel._hovered()) panel.openIndex = -1 }

    // ---- monitor buttons --------------------------------------------------

    Row {
        x: panel.stripPadding
        y: 0
        height: panel.barRowHeight

        Repeater {
            id: btnRepeater
            model: panel.monitors
            delegate: Item {
                id: monBtn
                required property var modelData
                required property int index
                readonly property bool isFocused: monBtn.modelData.focused
                readonly property bool hovered: btnArea.containsMouse
                width: panel.buttonWidth
                height: panel.barRowHeight

                Rectangle {
                    anchors.fill: parent
                    anchors.topMargin: 4
                    anchors.bottomMargin: 4
                    radius: 6
                    // selection, not lighterBackground: some Omarchy themes
                    // (the current one included) set lighterBackground equal
                    // to background, which made this highlight invisible.
                    color: panel.theme.selection
                    opacity: btnArea.containsMouse || panel.openIndex === monBtn.index ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 90 } }
                }
                Text {
                    anchors.centerIn: parent
                    text: String(monBtn.index + 1)
                    color: monBtn.isFocused ? panel.theme.accent : panel.theme.foreground
                    font.family: "sans-serif"
                    font.pixelSize: 13
                }
                // Same "active" marker as Waybar's old #workspaces
                // button.active (2px accent underline).
                Rectangle {
                    anchors.bottom: parent.bottom
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: parent.width - 8
                    height: 2
                    color: panel.theme.accent
                    visible: monBtn.isFocused
                }
                MouseArea {
                    id: btnArea
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    onEntered: panel._enter()
                    onExited: panel._leave()
                    onClicked: (mouse) => {
                        if (mouse.button === Qt.RightButton) panel.toggleGrid(monBtn.index)
                        else panel.activateMonitor(monBtn.modelData)
                    }
                    onWheel: (wheel) => panel._wheel(wheel)
                }
            }
        }
    }

    // ---- desktop grid -----------------------------------------------------

    Rectangle {
        id: dropBox
        // Open/close = this height sliding between 0 and full, inside the
        // fixed-size surface (see implicitHeight above) -- no resize.
        visible: height > 0
        clip: true
        x: panel.dropX
        y: panel.barRowHeight
        width: panel.dropWidth
        implicitHeight: grid.implicitHeight + 2 * panel.dropPadding
        height: panel.open ? implicitHeight : 0
        Behavior on height { NumberAnimation { duration: 90; easing.type: Easing.OutCubic } }
        color: panel.theme.background
        topLeftRadius: 0
        topRightRadius: 0
        bottomLeftRadius: 12
        bottomRightRadius: 12
        border.width: 1
        border.color: panel.theme.selection

        readonly property var mon: panel.monitors[panel.shownIndex] || null

        Grid {
            id: grid
            x: panel.dropPadding
            y: panel.dropPadding
            columns: 2
            spacing: panel.tileSpacing

            Repeater {
                id: tileRepeater
                model: panel.tiles
                delegate: Rectangle {
                    id: tile
                    required property var modelData
                    readonly property var ws: panel._wsById(tile.modelData.id)
                    readonly property bool isFocused: tile.ws ? tile.ws.focused : false
                    readonly property bool isActive: tile.ws ? tile.ws.active : false
                    readonly property bool hovered: tileArea.containsMouse
                    readonly property var classes: tile.ws ? tile.ws.toplevels.values.map(t => (t.lastIpcObject && t.lastIpcObject.class) || "").filter(c => c) : []
                    width: panel.tileWidth
                    height: panel.tileHeight
                    radius: 8
                    opacity: tile.modelData.kind === "missing" ? 0.55 : 1
                    // Hover = fill only; accent border = showing on its
                    // monitor; focused = accent border + fill + accent label.
                    color: (tile.isFocused || tileArea.containsMouse) ? panel.theme.selection : panel.theme.darkBackground
                    border.width: 1
                    border.color: (tile.isFocused || tile.isActive) ? panel.theme.accent : panel.theme.selection

                    Column {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 4

                        Text {
                            width: parent.width
                            // Sketch format: <monitor number>~Desktop<N>, see _label.
                            text: tile.modelData.label
                            color: tile.isFocused ? panel.theme.accent : panel.theme.foreground
                            font.pixelSize: 11
                            elide: Text.ElideRight
                        }

                        Row {
                            spacing: 4
                            height: 16
                            Repeater {
                                // 4 + "+N" fits the tile's 108px content width.
                                model: tile.classes.slice(0, 4)
                                delegate: Item {
                                    required property var modelData
                                    width: 16; height: 16
                                    readonly property string iconSrc: Quickshell.iconPath(panel.usage ? panel.usage.iconFor(modelData) : modelData.toLowerCase(), "")
                                    IconImage {
                                        id: winIcon
                                        anchors.fill: parent
                                        visible: parent.iconSrc !== "" && status !== Image.Error
                                        source: parent.iconSrc
                                        implicitSize: 16
                                    }
                                    // No resolvable icon: small dot so the
                                    // window still counts visually.
                                    Rectangle {
                                        anchors.centerIn: parent
                                        visible: !winIcon.visible
                                        width: 6; height: 6; radius: 3
                                        color: panel.theme.darkForeground
                                    }
                                }
                            }
                            Text {
                                visible: tile.classes.length > 4
                                text: "+" + (tile.classes.length - 4)
                                color: panel.theme.darkForeground
                                font.pixelSize: 10
                                anchors.verticalCenter: parent.verticalCenter
                            }
                            Text {
                                visible: tile.classes.length === 0
                                text: "empty"
                                color: panel.theme.darkForeground
                                font.pixelSize: 10
                                anchors.verticalCenter: parent.verticalCenter
                            }
                        }
                    }

                    MouseArea {
                        id: tileArea
                        anchors.fill: parent
                        hoverEnabled: true
                        onEntered: panel._enter()
                        onExited: panel._leave()
                        onClicked: panel.activateTile(dropBox.mon, tile.modelData, tile.ws)
                    }
                }
            }
        }
    }
}
