import QtQuick

// Icon + title + subtitle on the left, `trailing` controls on the right,
// optional divider under it. Rows of the Behavior card and the two top
// cards.
Item {
    id: row
    property var theme
    property string icon: ""
    property string title: ""
    property string subtitle: ""
    property bool divider: true
    property int iconBox: 34
    default property alias trailing: trailingRow.data

    implicitHeight: Math.max(iconBox, textCol.implicitHeight) + 18

    Rectangle {
        id: iconRect
        visible: row.icon !== ""
        width: row.iconBox; height: row.iconBox; radius: row.iconBox / 2
        anchors.verticalCenter: parent.verticalCenter
        color: row.theme.selection
        Text {
            anchors.centerIn: parent
            text: row.icon
            font.family: "Font Awesome 7 Free"; font.weight: Font.Black
            font.pixelSize: row.iconBox * 0.42
            color: row.theme.foreground
        }
    }
    Column {
        id: textCol
        anchors.left: iconRect.visible ? iconRect.right : parent.left
        anchors.leftMargin: iconRect.visible ? 12 : 0
        anchors.right: trailingRow.left
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2
        Text {
            width: parent.width
            text: row.title
            color: row.theme.foreground
            font.pixelSize: 13
            font.weight: Font.DemiBold
            elide: Text.ElideRight
        }
        Text {
            width: parent.width
            visible: text !== ""
            text: row.subtitle
            color: row.theme.darkForeground
            font.pixelSize: 11
            wrapMode: Text.WordWrap
        }
    }
    Row {
        id: trailingRow
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: 8
    }
    Rectangle {
        visible: row.divider
        anchors.bottom: parent.bottom
        width: parent.width; height: 1
        color: row.theme.selection
    }
}
