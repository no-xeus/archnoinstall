import QtQuick
import Quickshell
import Quickshell.Widgets

// One desktop's "Application Placement" area, drawn at its monitor's aspect
// ratio. Float apps are rectangles on a cols x rows grid of the monitor's
// usable area (below Waybar's reserved band); the grid is shown as dots at
// the cell intersections and every move/resize snaps to them. Rects are in
// grid cells, not pixels -- WorkspacesSection converts them per monitor when
// generating rules, so a layout survives a resolution/scale change.
//
// Edits are local while dragging (`live` on each box) and only reported on
// release (rectEdited). `dragging` lets the section hold back live-follow
// updates, which would otherwise rebuild the boxes mid-drag.
//
// Entry flags (set by WorkspacesSection's view list):
//   live    -- the app has a window on this desktop right now (box = its
//              real geometry unless pending)
//   tiled   -- that window is tiled (small "tiled" tag)
//   pending -- edited here, not applied to the real window yet (orange)
//   extra   -- open window that isn't part of the layout: dim outline,
//              click to add it (addRequested), not draggable
//   not live and not extra = a saved placement whose app isn't open (ghost)
Item {
    id: cv
    property var theme
    property int cols: 48
    property int rows: 28
    property real bandTopFrac: 0     // reserved (bar) fraction of the height, top
    property real bandBottomFrac: 0
    property var entries: []         // float entries of this desktop
    property string selectedId: ""
    property bool dropHighlight: false
    property bool emptyHint: true    // false = the parent draws its own

    signal rectEdited(string appId, var rect)
    signal picked(string appId)
    signal removeRequested(string appId)
    signal addRequested(string appId)

    property int _drags: 0
    readonly property bool dragging: _drags > 0

    readonly property real bandTop: height * bandTopFrac
    readonly property real bandBottom: height * bandBottomFrac
    readonly property real gridH: height - bandTop - bandBottom
    readonly property real cellW: width / cols
    readonly property real cellH: gridH / rows

    // Point in cv coords -> nearest cell intersection (clamped).
    function cellAt(px, py) {
        return {
            x: Math.max(0, Math.min(cols, Math.round(px / cellW))),
            y: Math.max(0, Math.min(rows, Math.round((py - bandTop) / cellH))),
        }
    }
    function clampRect(r) {
        const w = Math.max(2, Math.min(cols, r.w)), h = Math.max(2, Math.min(rows, r.h))
        return { x: Math.max(0, Math.min(cols - w, r.x)), y: Math.max(0, Math.min(rows - h, r.y)), w: w, h: h }
    }

    Rectangle {
        anchors.fill: parent
        radius: 10
        color: cv.theme.darkBackground
        border.width: 1
        border.color: cv.dropHighlight ? cv.theme.accent : cv.theme.selection
    }

    // Reserved bands (Waybar): not placeable, shown so the grid's top edge
    // visibly means "just under the bar".
    Rectangle {
        visible: cv.bandTop > 0
        x: 1; y: 1
        width: parent.width - 2
        height: cv.bandTop - 1
        topLeftRadius: 9; topRightRadius: 9
        color: cv.theme.selection
        opacity: 0.6
        Text {
            anchors.centerIn: parent
            text: "bar"
            color: cv.theme.darkForeground
            font.pixelSize: Math.min(9, parent.height - 1)
            visible: parent.height >= 8
        }
    }
    Rectangle {
        visible: cv.bandBottom > 0
        x: 1; y: parent.height - cv.bandBottom
        width: parent.width - 2
        height: cv.bandBottom - 1
        bottomLeftRadius: 9; bottomRightRadius: 9
        color: cv.theme.selection
        opacity: 0.6
    }

    // Dot grid: one point per cell intersection. Only repaints on resize /
    // theme change, never while dragging.
    Canvas {
        id: dots
        anchors.fill: parent
        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            ctx.fillStyle = cv.theme.muted
            for (let i = 0; i <= cv.cols; i++) {
                for (let j = 0; j <= cv.rows; j++) {
                    const px = i * cv.cellW, py = cv.bandTop + j * cv.cellH
                    // Major dots every 4 cells so quarters/thirds are easy to find.
                    const s = (i % 4 === 0 && j % 4 === 0) ? 2 : 1.2
                    ctx.fillRect(px - s / 2, py - s / 2, s, s)
                }
            }
        }
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        Connections {
            target: cv
            function onThemeChanged() { dots.requestPaint() }
            function onBandTopFracChanged() { dots.requestPaint() }
        }
    }

    // Empty-area click: deselect, take keyboard focus.
    MouseArea {
        anchors.fill: parent
        onPressed: { cv.forceActiveFocus(); cv.picked("") }
    }

    Text {
        visible: cv.emptyHint && cv.entries.length === 0
        anchors.centerIn: parent
        text: "Drag an app here to place it floating,\nor below to tile it on this desktop"
        horizontalAlignment: Text.AlignHCenter
        color: cv.theme.darkForeground
        font.pixelSize: 11
    }

    Repeater {
        model: cv.entries
        delegate: Rectangle {
            id: box
            required property var modelData
            property var live: box.modelData.rect
            readonly property bool sel: cv.selectedId === box.modelData.appId && !box.modelData.extra
            readonly property bool extra: !!box.modelData.extra
            readonly property bool pending: !!box.modelData.pending
            readonly property bool ghost: !box.modelData.live && !box.extra
            // Press state for the active drag: pointer (cv coords) + rect.
            property var start: null
            Component.onDestruction: if (box.start) cv._drags--

            z: sel ? 3 : (extra ? 0 : 1)
            x: live.x * cv.cellW
            y: cv.bandTop + live.y * cv.cellH
            width: live.w * cv.cellW
            height: live.h * cv.cellH
            radius: 6
            color: extra ? "transparent" : (sel ? cv.theme.selection : cv.theme.background)
            opacity: extra ? 0.6 : (ghost ? 0.45 : 0.95)
            border.width: sel || pending ? 1.5 : 1
            border.color: pending ? cv.theme.orange : (sel ? cv.theme.accent : cv.theme.muted)

            function begin(mouse, area) {
                cv.forceActiveFocus()
                cv.picked(box.modelData.appId)
                const p = area.mapToItem(cv, mouse.x, mouse.y)
                if (!box.start) cv._drags++
                box.start = { px: p.x, py: p.y, r: Object.assign({}, box.live) }
            }
            // edges: which sides follow the pointer; all four = move.
            function drag(mouse, area, l, t, r, b) {
                if (!box.start) return
                const p = area.mapToItem(cv, mouse.x, mouse.y)
                const dx = Math.round((p.x - box.start.px) / cv.cellW)
                const dy = Math.round((p.y - box.start.py) / cv.cellH)
                const s = box.start.r
                let n
                if (l && t && r && b) {
                    n = { x: Math.max(0, Math.min(cv.cols - s.w, s.x + dx)), y: Math.max(0, Math.min(cv.rows - s.h, s.y + dy)), w: s.w, h: s.h }
                } else {
                    let x0 = s.x, y0 = s.y, x1 = s.x + s.w, y1 = s.y + s.h
                    if (l) x0 = Math.max(0, Math.min(x1 - 2, s.x + dx))
                    if (r) x1 = Math.min(cv.cols, Math.max(x0 + 2, s.x + s.w + dx))
                    if (t) y0 = Math.max(0, Math.min(y1 - 2, s.y + dy))
                    if (b) y1 = Math.min(cv.rows, Math.max(y0 + 2, s.y + s.h + dy))
                    n = { x: x0, y: y0, w: x1 - x0, h: y1 - y0 }
                }
                if (n.x !== box.live.x || n.y !== box.live.y || n.w !== box.live.w || n.h !== box.live.h) box.live = n
            }
            function end() {
                if (!box.start) return
                const s = box.start.r, n = box.live
                box.start = null
                cv._drags--
                if (n.x !== s.x || n.y !== s.y || n.w !== s.w || n.h !== s.h)
                    cv.rectEdited(box.modelData.appId, n)
                box.live = Qt.binding(() => box.modelData.rect)
            }

            Column {
                anchors.centerIn: parent
                spacing: 3
                visible: box.width > 24 && box.height > 20
                IconImage {
                    anchors.horizontalCenter: parent.horizontalCenter
                    readonly property bool hasIcon: !!box.modelData.icon
                    visible: hasIcon && status !== Image.Error && box.height > 38
                    source: hasIcon ? Quickshell.iconPath(box.modelData.icon, "") : ""
                    implicitSize: Math.min(22, box.height / 3)
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.min(implicitWidth, box.width - 8)
                    text: (box.extra ? "+ " : "") + box.modelData.name + (box.pending ? " •" : "")
                    elide: Text.ElideRight
                    color: box.pending ? cv.theme.orange : (box.sel ? cv.theme.accent : cv.theme.foreground)
                    font.pixelSize: 10
                }
            }
            Text {
                visible: box.modelData.live && box.modelData.tiled && !box.extra && box.height > 30 && box.width > 40
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.margins: 4
                text: "tiled"
                color: cv.theme.darkForeground
                font.pixelSize: 9
            }

            MouseArea {
                id: bodyArea
                anchors.fill: parent
                preventStealing: true // the settings Flickable would take the drag
                cursorShape: box.extra ? Qt.PointingHandCursor : (pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor)
                onPressed: (mouse) => { if (!box.extra) box.begin(mouse, bodyArea) }
                onClicked: if (box.extra) cv.addRequested(box.modelData.appId)
                onPositionChanged: (mouse) => box.drag(mouse, bodyArea, true, true, true, true)
                onReleased: box.end()
                onCanceled: box.end()
            }

            // 8 handles (corners + edge midpoints), selected box only.
            Repeater {
                model: box.sel ? [
                    { fx: 0, fy: 0, l: 1, t: 1, r: 0, b: 0, c: Qt.SizeFDiagCursor },
                    { fx: 0.5, fy: 0, l: 0, t: 1, r: 0, b: 0, c: Qt.SizeVerCursor },
                    { fx: 1, fy: 0, l: 0, t: 1, r: 1, b: 0, c: Qt.SizeBDiagCursor },
                    { fx: 1, fy: 0.5, l: 0, t: 0, r: 1, b: 0, c: Qt.SizeHorCursor },
                    { fx: 1, fy: 1, l: 0, t: 0, r: 1, b: 1, c: Qt.SizeFDiagCursor },
                    { fx: 0.5, fy: 1, l: 0, t: 0, r: 0, b: 1, c: Qt.SizeVerCursor },
                    { fx: 0, fy: 1, l: 1, t: 0, r: 0, b: 1, c: Qt.SizeBDiagCursor },
                    { fx: 0, fy: 0.5, l: 1, t: 0, r: 0, b: 0, c: Qt.SizeHorCursor },
                ] : []
                delegate: Rectangle {
                    required property var modelData
                    width: 7; height: 7; radius: 1
                    x: modelData.fx * box.width - width / 2
                    y: modelData.fy * box.height - height / 2
                    color: cv.theme.background
                    border.width: 1.5
                    border.color: cv.theme.accent
                    MouseArea {
                        id: handleArea
                        anchors.fill: parent
                        anchors.margins: -4
                        preventStealing: true
                        cursorShape: modelData.c
                        onPressed: (mouse) => box.begin(mouse, handleArea)
                        onPositionChanged: (mouse) => box.drag(mouse, handleArea, modelData.l, modelData.t, modelData.r, modelData.b)
                        onReleased: box.end()
                        onCanceled: box.end()
                    }
                }
            }
        }
    }

    // Selected rect: arrows nudge one cell, Shift+arrows resize, Delete removes.
    Keys.onPressed: (event) => {
        const e = cv.entries.find(x => x.appId === cv.selectedId && !x.extra)
        if (!e) return
        if (event.key === Qt.Key_Delete || event.key === Qt.Key_Backspace) {
            cv.removeRequested(e.appId); event.accepted = true; return
        }
        const d = { [Qt.Key_Left]: [-1, 0], [Qt.Key_Right]: [1, 0], [Qt.Key_Up]: [0, -1], [Qt.Key_Down]: [0, 1] }[event.key]
        if (!d) return
        const r = e.rect
        const n = (event.modifiers & Qt.ShiftModifier)
            ? cv.clampRect({ x: r.x, y: r.y, w: r.w + d[0], h: r.h + d[1] })
            : cv.clampRect({ x: r.x + d[0], y: r.y + d[1], w: r.w, h: r.h })
        cv.rectEdited(e.appId, n)
        event.accepted = true
    }
}
