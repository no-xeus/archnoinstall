import QtQuick

// Small circled "?" with a wrapped hover tip below it. The tip is parented
// to the window's content item so a card's clip/z-order doesn't cut it off.
Rectangle {
    id: help
    property var theme
    property string tip: ""
    property int tipWidth: 320

    width: 16; height: 16; radius: 8
    color: "transparent"
    border.width: 1
    border.color: area.containsMouse ? theme.accent : theme.darkForeground
    Text {
        anchors.centerIn: parent
        text: "?"
        color: area.containsMouse ? help.theme.accent : help.theme.darkForeground
        font.pixelSize: 10
        font.bold: true
    }
    MouseArea { id: area; anchors.fill: parent; anchors.margins: -3; hoverEnabled: true }

    Rectangle {
        id: bubble
        visible: area.containsMouse && help.tip !== ""
        parent: help.Window.contentItem
        z: 100
        readonly property point at: visible ? help.mapToItem(parent, 0, help.height + 6) : Qt.point(0, 0)
        x: Math.max(8, Math.min(at.x - 8, (parent ? parent.width : 0) - width - 8))
        y: at.y
        width: Math.min(help.tipWidth, tipText.implicitWidth + 20)
        height: tipText.implicitHeight + 14
        radius: 6
        color: help.theme.background
        border.width: 1
        border.color: help.theme.selection
        Text {
            id: tipText
            x: 10; y: 7
            width: help.tipWidth - 20
            text: help.tip
            wrapMode: Text.WordWrap
            color: help.theme.foreground
            font.pixelSize: 11
        }
    }
}
