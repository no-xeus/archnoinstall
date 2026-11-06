import QtQuick
import Quickshell.Io
import Quickshell.Hyprland

Column {
    id: content
    property var theme: ({ background: "#1a1b26", darkBackground: "#13141c", lighterBackground: "#24283b", foreground: "#a9b1d6", darkForeground: "#565f89", accent: "#7aa2f7", selection: "#292e42", muted: "#414868", red: "#f7768e", orange: "#eb927b", yellow: "#e0af68", green: "#9ece6a", cyan: "#449dab", blue: "#7aa2f7", magenta: "#ad8ee6" })
    width: 340
    spacing: 10

    Process {
        id: openEditor
        command: ["nwg-displays"]
        running: false
    }

    Repeater {
        model: Hyprland.monitors ? Hyprland.monitors.values : []
        delegate: Rectangle {
            required property var modelData
            width: content.width
            height: 54
            radius: 8
            color: theme.darkBackground
            border.width: modelData.focused ? 1 : 0
            border.color: theme.accent

            Column {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: 10
                spacing: 2
                Row {
                    spacing: 6
                    Text {
                        text: modelData.name
                        color: theme.foreground
                        font.pixelSize: 12
                        font.bold: true
                    }
                    Text {
                        text: modelData.focused ? "active" : ""
                        color: theme.accent
                        font.pixelSize: 10
                    }
                }
                Text {
                    text: modelData.width + "x" + modelData.height
                          + "  @" + modelData.scale.toFixed(2) + "x"
                          + "   pos " + modelData.x + "," + modelData.y
                    color: theme.darkForeground
                    font.pixelSize: 10
                }
            }
        }
    }

    Text {
        visible: !Hyprland.monitors || Hyprland.monitors.values.length === 0
        text: "No monitors detected"
        color: theme.darkForeground
        font.pixelSize: 11
    }

    Rectangle { width: parent.width; height: 1; color: theme.selection }

    Rectangle {
        width: parent.width
        height: 32
        radius: 8
        color: theme.selection
        Text {
            anchors.centerIn: parent
            text: "Open display editor"
            color: theme.foreground
            font.pixelSize: 12
        }
        MouseArea {
            anchors.fill: parent
            onClicked: openEditor.running = true
        }
    }
}
