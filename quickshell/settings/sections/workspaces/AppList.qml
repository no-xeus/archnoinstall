import QtQuick
import Quickshell
import Quickshell.Widgets

// "Applications" list of the Workspaces layout: every installed app
// (panels/scripts/list-apps.py) with a search field, its state relative to
// the shown desktop, and a pin toggle. Replaces the icon-only AppIconList
// (2026-09-27 relayout); same hand-rolled drag protocol -- press/move/
// release reported in `dragLayer` coords rather than Drag/DropArea, since
// the ghost has to escape this list's clip and the section does its own
// hit-test against the canvas and the tiled strip.
//   pin / click   -> add in the section's default mode (pinToggled/activated)
//   double-click  -> add floating, full size
//   drag          -> drop on canvas (float at drop point) or tiled strip
//   pin on a pinned row -> remove from this desktop
Column {
    id: list
    property var theme
    property var apps: []
    // appId -> { kind: "here" | "open" | "elsewhere", text }; missing = not
    // placed anywhere. Supplied by WorkspacesSection (appStatus).
    property var status: ({})
    property Item dragLayer
    property bool compact: false      // narrow column: smaller icon/pin, tighter

    signal activated(var app, bool floating)
    signal pinToggled(var app, bool pinned)
    signal dragMoved(var app, point pos)
    signal dragEnded(var app, point pos)

    spacing: 8

    property string query: ""
    readonly property var filtered: {
        const q = list.query.trim().toLowerCase()
        const rank = { here: 0, open: 1, elsewhere: 2 }
        const out = q ? list.apps.filter(a => a.name.toLowerCase().includes(q) || a.id.toLowerCase().includes(q)) : list.apps.slice()
        return out.sort((a, b) => {
            const sa = list.status[a.id], sb = list.status[b.id]
            const ra = sa ? rank[sa.kind] : 3, rb = sb ? rank[sb.kind] : 3
            return (ra - rb) || a.name.localeCompare(b.name)
        })
    }

    // Search
    Rectangle {
        width: list.width
        height: 38
        radius: 8
        color: list.theme.background
        border.width: 1
        border.color: searchInput.activeFocus ? list.theme.accent : list.theme.selection
        Text {
            id: searchIcon
            anchors.left: parent.left
            anchors.leftMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            text: "\uf002" // magnifying-glass
            font.family: "Font Awesome 7 Free"
            font.weight: Font.Black
            font.pixelSize: 12
            color: list.theme.darkForeground
        }
        TextInput {
            id: searchInput
            anchors.left: searchIcon.right
            anchors.right: parent.right
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            color: list.theme.foreground
            font.pixelSize: 13
            clip: true
            onTextChanged: list.query = text
            Keys.onEscapePressed: text = ""
            Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: searchInput.text === ""
                text: "Search apps..."
                color: list.theme.darkForeground
                font.pixelSize: 13
            }
        }
    }

    ListView {
        id: view
        width: list.width
        height: list.height - 46
        clip: true
        spacing: 2
        model: list.filtered
        boundsBehavior: Flickable.StopAtBounds
        interactive: false // wheel only; mouse drags are app drags

        WheelHandler {
            onWheel: (event) => {
                view.contentY = Math.max(0, Math.min(view.contentHeight - view.height, view.contentY - event.angleDelta.y / 2))
            }
        }

        delegate: Rectangle {
            id: row
            required property var modelData
            readonly property var st: list.status[modelData.id] || null
            readonly property bool pinned: !!st && st.kind === "here"
            width: view.width
            height: list.compact ? 44 : 54
            radius: 8
            color: rowArea.containsMouse || pinArea.containsMouse ? list.theme.selection : "transparent"

            IconImage {
                id: appIcon
                anchors.left: parent.left
                anchors.leftMargin: list.compact ? 2 : 6
                anchors.verticalCenter: parent.verticalCenter
                readonly property bool hasIcon: !!row.modelData.icon
                visible: hasIcon && status !== Image.Error
                source: hasIcon ? Quickshell.iconPath(row.modelData.icon, "") : ""
                implicitSize: list.compact ? 26 : 34
            }
            // No icon: first letter.
            Rectangle {
                visible: !appIcon.visible
                anchors.centerIn: appIcon
                width: appIcon.implicitSize; height: appIcon.implicitSize; radius: 8
                color: list.theme.selection
                Text {
                    anchors.centerIn: parent
                    text: (row.modelData.name || "?").charAt(0).toUpperCase()
                    color: list.theme.foreground
                    font.pixelSize: 16
                    font.bold: true
                }
            }

            Column {
                anchors.left: appIcon.right
                anchors.leftMargin: list.compact ? 8 : 12
                anchors.right: pinBtn.left
                anchors.rightMargin: list.compact ? 2 : 8
                anchors.verticalCenter: parent.verticalCenter
                spacing: 3
                Text {
                    width: parent.width
                    text: row.modelData.name
                    elide: Text.ElideRight
                    color: list.theme.foreground
                    font.pixelSize: list.compact ? 12 : 13
                }
                Text {
                    width: parent.width
                    text: row.st ? row.st.text : "Unpinned"
                    elide: Text.ElideRight
                    color: row.pinned ? list.theme.accent : (row.st && row.st.kind === "open" ? list.theme.green : list.theme.darkForeground)
                    font.pixelSize: 11
                }
            }

            MouseArea {
                id: rowArea
                anchors.fill: parent
                hoverEnabled: true
                preventStealing: true
                property point pressAt
                property bool dragging: false

                function layerPos(mouse) {
                    return rowArea.mapToItem(list.dragLayer, mouse.x, mouse.y)
                }
                onPressed: (mouse) => { pressAt = Qt.point(mouse.x, mouse.y); dragging = false }
                onPositionChanged: (mouse) => {
                    if (!pressed) return
                    if (!dragging && Math.abs(mouse.x - pressAt.x) + Math.abs(mouse.y - pressAt.y) > 6) dragging = true
                    if (dragging) list.dragMoved(row.modelData, layerPos(mouse))
                }
                onReleased: (mouse) => {
                    if (dragging) list.dragEnded(row.modelData, layerPos(mouse))
                }
                onCanceled: if (dragging) list.dragEnded(row.modelData, Qt.point(-1, -1))
                // Single click waits out the double-click window so a
                // double-click doesn't first add (and draft) a default entry.
                onClicked: if (!dragging) clickTimer.restart()
                onDoubleClicked: { clickTimer.stop(); list.activated(row.modelData, true) }
                Timer { id: clickTimer; interval: 220; onTriggered: list.activated(row.modelData, false) }
            }

            // Pin toggle (above rowArea).
            Rectangle {
                id: pinBtn
                anchors.right: parent.right
                anchors.rightMargin: list.compact ? 0 : 6
                anchors.verticalCenter: parent.verticalCenter
                width: list.compact ? 22 : 32; height: 32; radius: 8
                color: pinArea.containsMouse ? list.theme.background : "transparent"
                Text {
                    anchors.centerIn: parent
                    text: row.pinned ? "\uf08d" : "\ue68f" // thumbtack / thumbtack-slash
                    font.family: "Font Awesome 7 Free"
                    font.weight: Font.Black
                    font.pixelSize: 14
                    color: row.pinned ? list.theme.accent : (pinArea.containsMouse ? list.theme.foreground : list.theme.muted)
                }
                MouseArea {
                    id: pinArea
                    anchors.fill: parent
                    hoverEnabled: true
                    onClicked: list.pinToggled(row.modelData, row.pinned)
                }
            }
        }
    }
}
