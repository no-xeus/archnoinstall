import QtQuick

// Select box. `options` = [{ value, label }]; picked(value) on choice, the
// caller writes it back into `value`. The list is parented to the window's
// content item (same trick as workspaces/HelpIcon.qml) so card clipping
// and the page Flickable can't cut it off; a full-window catcher closes it
// on any outside click.
Rectangle {
    id: dd
    property var theme
    property var options: []
    property var value
    property string placeholder: "Choose…"
    property bool active: true
    property bool open: false
    signal picked(var value)

    readonly property var current: options.find(o => o.value === value)

    width: 180; height: 30; radius: 7
    opacity: active ? 1 : 0.4
    color: area.containsMouse || open ? theme.selection : theme.background
    border.width: 1
    border.color: open ? theme.accent : theme.selection

    Text {
        anchors.left: parent.left; anchors.leftMargin: 10
        anchors.right: chevron.left; anchors.rightMargin: 6
        anchors.verticalCenter: parent.verticalCenter
        text: dd.current ? dd.current.label : dd.placeholder
        color: dd.current ? dd.theme.foreground : dd.theme.darkForeground
        font.pixelSize: 12
        elide: Text.ElideRight
    }
    Text {
        id: chevron
        anchors.right: parent.right; anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        text: "\uf078" // chevron-down
        font.family: "Font Awesome 7 Free"; font.weight: Font.Black
        font.pixelSize: 9
        color: dd.theme.darkForeground
        rotation: dd.open ? 180 : 0
    }
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        enabled: dd.active
        cursorShape: Qt.PointingHandCursor
        onClicked: dd.open = !dd.open
    }

    MouseArea {
        visible: dd.open
        parent: dd.Window.contentItem
        anchors.fill: parent
        z: 199
        onClicked: dd.open = false
    }
    Rectangle {
        id: list
        visible: dd.open
        parent: dd.Window.contentItem
        z: 200
        readonly property point at: visible ? dd.mapToItem(parent, 0, dd.height + 4) : Qt.point(0, 0)
        // Opens upward when there's no room below.
        readonly property bool up: parent && at.y + height > parent.height - 8
        x: at.x
        y: up ? at.y - dd.height - 8 - height : at.y
        width: dd.width
        height: listCol.implicitHeight + 8
        radius: 7
        color: dd.theme.background
        border.width: 1
        border.color: dd.theme.selection

        Column {
            id: listCol
            x: 4; y: 4
            width: parent.width - 8
            Repeater {
                model: dd.options
                delegate: Rectangle {
                    required property var modelData
                    width: listCol.width; height: 28; radius: 5
                    color: optArea.containsMouse ? dd.theme.selection : "transparent"
                    Text {
                        anchors.left: parent.left; anchors.leftMargin: 8
                        anchors.right: check.left
                        anchors.verticalCenter: parent.verticalCenter
                        text: modelData.label
                        color: dd.theme.foreground
                        font.pixelSize: 12
                        elide: Text.ElideRight
                    }
                    Text {
                        id: check
                        anchors.right: parent.right; anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        visible: modelData.value === dd.value
                        text: "\uf00c" // check
                        font.family: "Font Awesome 7 Free"; font.weight: Font.Black
                        font.pixelSize: 10
                        color: dd.theme.accent
                    }
                    MouseArea {
                        id: optArea
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: { dd.open = false; dd.picked(modelData.value) }
                    }
                }
            }
        }
    }
}
