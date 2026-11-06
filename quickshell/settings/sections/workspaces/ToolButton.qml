import QtQuick

// Icon + label button of the Workspaces layout, with an optional caption
// underneath explaining what it does. `icon` is a Font Awesome 7 Solid
// codepoint (\uXXXX, same convention as SettingsWindow's sidebar).
//   primary -- accent fill (Save)
//   checked -- toggled on (Live): accent dot + accent border
//   active  -- false = dimmed, unclickable
Column {
    id: tb
    property var theme
    property string icon: ""
    property string label: ""
    property string caption: ""
    property string help: ""          // "?" after the label
    property bool primary: false
    property bool checked: false
    property bool active: true
    property bool dot: false          // leading status dot instead of the icon
    property bool compact: false      // narrow layout: smaller, tighter
    property int buttonHeight: compact ? 30 : 36
    signal clicked()

    spacing: 6

    Rectangle {
        id: face
        width: faceRow.implicitWidth + (tb.compact ? 16 : 28)
        height: tb.buttonHeight
        radius: 8
        opacity: tb.active ? 1 : 0.45
        color: tb.primary ? (area.containsMouse ? Qt.lighter(tb.theme.accent, 1.1) : tb.theme.accent)
            : (area.containsMouse ? tb.theme.selection : tb.theme.background)
        border.width: tb.primary ? 0 : 1
        border.color: tb.checked ? tb.theme.accent : tb.theme.selection

        Row {
            id: faceRow
            anchors.centerIn: parent
            spacing: 8
            Rectangle {
                visible: tb.dot
                anchors.verticalCenter: parent.verticalCenter
                width: 10; height: 10; radius: 5
                color: tb.checked ? tb.theme.accent : tb.theme.muted
            }
            Text {
                visible: !tb.dot && tb.icon !== ""
                anchors.verticalCenter: parent.verticalCenter
                text: tb.icon
                font.family: "Font Awesome 7 Free"
                font.weight: Font.Black
                font.pixelSize: tb.compact ? 11 : 13
                color: tb.primary ? tb.theme.background : tb.theme.foreground
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: tb.label
                color: tb.primary ? tb.theme.background : tb.theme.foreground
                font.pixelSize: tb.compact ? 12 : 13
                font.weight: tb.primary ? Font.DemiBold : Font.Normal
            }
            Item {
                visible: tb.help !== ""
                anchors.verticalCenter: parent.verticalCenter
                width: 16; height: 16
            }
        }
        MouseArea {
            id: area
            anchors.fill: parent
            hoverEnabled: true
            enabled: tb.active
            onClicked: tb.clicked()
        }
        // Outside faceRow's MouseArea coverage so hovering it shows the tip
        // without the button stealing it.
        HelpIcon {
            visible: tb.help !== ""
            theme: tb.theme
            tip: tb.help
            anchors.verticalCenter: parent.verticalCenter
            anchors.right: parent.right
            anchors.rightMargin: tb.compact ? 8 : 14
        }
    }

    Text {
        visible: tb.caption !== ""
        width: Math.max(face.width, 150)
        text: tb.caption
        wrapMode: Text.WordWrap
        color: tb.theme.darkForeground
        font.pixelSize: 10
        lineHeight: 1.15
    }
}
