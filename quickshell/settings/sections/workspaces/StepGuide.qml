import QtQuick

// "1 Desktop -> 2 Monitor -> 3 Arrange apps -> 4 Window behavior" strip.
// Steps up to `current` are accent-filled; the section derives `current`
// from its state. Clicking a step emits stepClicked so the section can
// flash the card that step is about.
Item {
    id: guide
    property var theme
    property int current: 1
    property var steps: [
        { title: "Desktop", sub: "Choose a desktop" },
        { title: "Monitor", sub: "Choose a monitor" },
        { title: "Arrange apps", sub: "Drag and drop" },
        { title: "Window behavior", sub: "Pinning & rules" },
    ]
    signal stepClicked(int step)

    implicitHeight: 64

    Row {
        anchors.fill: parent
        Repeater {
            model: guide.steps
            delegate: Item {
                id: step
                required property var modelData
                required property int index
                readonly property int num: index + 1
                readonly property bool reached: num <= guide.current
                width: guide.width / guide.steps.length
                height: guide.height

                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    x: 8
                    spacing: 12
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 36; height: 36; radius: 18
                        color: step.reached ? guide.theme.accent : guide.theme.selection
                        border.width: stepArea.containsMouse ? 2 : 0
                        border.color: guide.theme.foreground
                        Text {
                            anchors.centerIn: parent
                            text: step.num
                            color: step.reached ? guide.theme.background : guide.theme.foreground
                            font.pixelSize: 16
                            font.bold: true
                        }
                    }
                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 3
                        Text { text: step.modelData.title; color: guide.theme.foreground; font.pixelSize: 14; font.weight: Font.DemiBold }
                        Text { text: step.modelData.sub; color: guide.theme.darkForeground; font.pixelSize: 11 }
                    }
                }
                // Arrow toward the next step.
                Text {
                    visible: step.index < guide.steps.length - 1
                    anchors.right: parent.right
                    anchors.rightMargin: 18
                    anchors.verticalCenter: parent.verticalCenter
                    text: "\uf061" // arrow-right
                    font.family: "Font Awesome 7 Free"
                    font.weight: Font.Black
                    font.pixelSize: 13
                    color: guide.theme.muted
                }
                MouseArea {
                    id: stepArea
                    width: parent.width - 40
                    height: parent.height
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: guide.stepClicked(step.num)
                }
            }
        }
    }
}
