import QtQuick

// Compact pill button for the Workspaces section's toolbars. `active`
// false = dimmed and unclickable; `primary` = accent fill; `danger` = red
// label. `tip` is shown as a hover hint below the button.
Rectangle {
    id: btn
    property var theme
    property string label: ""
    property string tip: ""
    property bool active: true
    property bool primary: false
    property bool danger: false
    signal clicked()

    width: btnLabel.implicitWidth + 18
    height: 24
    radius: 6
    opacity: active ? 1 : 0.4
    color: primary ? theme.accent : (area.containsMouse ? theme.selection : theme.darkBackground)
    border.width: primary ? 0 : 1
    border.color: theme.selection

    Text {
        id: btnLabel
        anchors.centerIn: parent
        text: btn.label
        color: btn.primary ? btn.theme.background : (btn.danger ? btn.theme.red : btn.theme.foreground)
        font.pixelSize: 11
    }
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        enabled: btn.active
        onClicked: btn.clicked()
    }
    Rectangle {
        visible: btn.tip !== "" && area.containsMouse
        z: 10
        anchors.top: parent.bottom
        anchors.topMargin: 4
        anchors.right: parent.right
        width: tipLabel.implicitWidth + 12
        height: 20
        radius: 4
        color: btn.theme.background
        border.width: 1
        border.color: btn.theme.selection
        Text { id: tipLabel; anchors.centerIn: parent; text: btn.tip; color: btn.theme.foreground; font.pixelSize: 10 }
    }
}
