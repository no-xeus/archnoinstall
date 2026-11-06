import QtQuick

// Pill switch. `checked` is driven by the caller (bind it to state); a
// click only emits toggled(!checked) so the page's saved state stays the
// single source of truth.
Rectangle {
    id: sw
    property var theme
    property bool checked: false
    property bool active: true
    signal toggled(bool on)

    width: 40; height: 22; radius: 11
    opacity: active ? 1 : 0.4
    color: checked ? theme.accent : theme.selection
    border.width: checked ? 0 : 1
    border.color: theme.muted
    Behavior on color { ColorAnimation { duration: 120 } }

    Rectangle {
        width: 16; height: 16; radius: 8
        anchors.verticalCenter: parent.verticalCenter
        x: sw.checked ? sw.width - width - 3 : 3
        color: sw.checked ? sw.theme.background : sw.theme.darkForeground
        Behavior on x { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
    }
    MouseArea {
        anchors.fill: parent
        anchors.margins: -4
        enabled: sw.active
        cursorShape: Qt.PointingHandCursor
        onClicked: sw.toggled(!sw.checked)
    }
}
