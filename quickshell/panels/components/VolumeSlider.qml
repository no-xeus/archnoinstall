import QtQuick

// Minimal drag-to-set slider, value in [0, 1]. Deliberately not
// QtQuick.Controls.Slider to avoid depending on a controls style.
Item {
    id: root
    property real value: 0
    property color fillColor: "#7aa2f7"
    property color trackColor: "#414868"
    signal moved(real value)

    implicitHeight: 20

    Rectangle {
        id: track
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width
        height: 6
        radius: 3
        color: root.trackColor

        Rectangle {
            width: track.width * Math.max(0, Math.min(1, root.value))
            height: track.height
            radius: track.radius
            color: root.fillColor
        }
    }

    MouseArea {
        anchors.fill: parent
        function updateFromX(x) {
            const v = Math.max(0, Math.min(1, x / width))
            root.value = v
            root.moved(v)
        }
        onPressed: (mouse) => updateFromX(mouse.x)
        onPositionChanged: (mouse) => { if (pressed) updateFromX(mouse.x) }
    }
}
