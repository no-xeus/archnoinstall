import QtQuick

// Selectable tile: icon + title on top, caption under it. Automatic
// quieting and Routing use these; `trailing` holds an optional switch.
Rectangle {
    id: chip
    property var theme
    property string icon: ""
    property string title: ""
    property string caption: ""
    property bool selected: false
    property bool clickable: true
    default property alias trailing: trailingRow.data
    signal clicked()

    implicitHeight: col.implicitHeight + 20
    radius: 9
    color: selected ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.14) : (area.containsMouse && clickable ? theme.selection : theme.background)
    border.width: 1
    border.color: selected ? theme.accent : theme.selection

    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        enabled: chip.clickable
        cursorShape: chip.clickable ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: chip.clicked()
    }
    Column {
        id: col
        x: 12; y: 10
        width: parent.width - 24
        spacing: 4
        Row {
            width: parent.width
            spacing: 8
            Text {
                id: glyph
                anchors.verticalCenter: parent.verticalCenter
                text: chip.icon
                font.family: "Font Awesome 7 Free"; font.weight: Font.Black
                font.pixelSize: 13
                color: chip.selected ? chip.theme.accent : chip.theme.foreground
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - glyph.width - trailingRow.width - 16
                text: chip.title
                color: chip.theme.foreground
                font.pixelSize: 12
                font.weight: Font.DemiBold
                elide: Text.ElideRight
            }
            Row { id: trailingRow; anchors.verticalCenter: parent.verticalCenter; spacing: 6 }
        }
        Text {
            width: parent.width
            visible: text !== ""
            text: chip.caption
            color: chip.theme.darkForeground
            font.pixelSize: 11
            wrapMode: Text.WordWrap
        }
    }
}
