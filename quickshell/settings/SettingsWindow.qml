import QtQuick
import Quickshell
import "sections"

// The single popup window. Title is matched by the Hyprland window rule in
// ~/.config/hypr/hyprland.lua ("^Omarchy Settings$") to float + center it --
// see gotcha notes in README.md if the window ever stops centering.
FloatingWindow {
    id: win
    title: "Omarchy Settings"
    implicitWidth: 1880
    implicitHeight: 1002
    color: "transparent"
    surfaceFormat.opaque: false

    property var theme
    // ShellRoot from shell.qml -- owns state that must outlive a section's
    // Loader (e.g. Sound's "Listen to input").
    property var shell
    property string currentSection: "wifi"
    signal closeRequested()

    // Font Awesome 7 codepoints (Solid unless brand: true -- bluetooth-b only
    // exists in the Brands face). All confirmed present in the installed
    // OTFs via fc-query.
    readonly property var sections: [
        { id: "wifi", label: "Wi-Fi", icon: "\uf1eb" },                      // wifi
        { id: "bluetooth", label: "Bluetooth", icon: "\uf294", brand: true }, // bluetooth-b
        { id: "sound", label: "Sound", icon: "\uf028" },                     // volume-high
        { id: "display", label: "Displays", icon: "\uf390" },                // display
        { id: "themes", label: "Themes", icon: "\uf53f" },                   // palette
        { id: "workspaces", label: "Workspaces", icon: "\uf5fd" },           // layer-group
        { id: "notifications", label: "Notifications", icon: "\uf0f3" },     // bell
        { id: "user", label: "User", icon: "\uf007" }                        // user
    ]

    Rectangle {
        anchors.fill: parent
        radius: 14
        color: win.theme.background
        border.width: 1
        border.color: win.theme.selection
        clip: true

        // Esc closes. Holds focus by default; key events a focused child
        // (e.g. a TextInput) doesn't accept propagate up to here, while
        // children that handle Esc themselves (Bluetooth rename) keep it.
        focus: true
        Keys.onEscapePressed: win.closeRequested()

        // Top bar: full-width title bar, close button anchored to its right
        // edge. Replaces the old floating "notch" backdrop behind the ×
        // (opaque circle drawn just under the button) -- this bar is opaque
        // for its whole width, so scrolled content never shows through
        // anywhere along the top, not just behind the button.
        Rectangle {
            id: topBar
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: 40
            color: win.theme.darkBackground

            Text {
                text: "Settings"
                color: win.theme.foreground
                font.pixelSize: 15
                font.bold: true
                anchors.left: parent.left
                anchors.leftMargin: 16
                anchors.verticalCenter: parent.verticalCenter
            }

            Rectangle {
                width: 24; height: 24; radius: 12
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.rightMargin: 10
                color: closeArea.containsMouse ? win.theme.red : "transparent"
                Text {
                    anchors.centerIn: parent
                    text: "×"
                    color: closeArea.containsMouse ? win.theme.background : win.theme.darkForeground
                    font.pixelSize: 15
                }
                MouseArea {
                    id: closeArea
                    anchors.fill: parent
                    hoverEnabled: true
                    onClicked: win.closeRequested()
                }
            }
        }

        Rectangle { anchors.top: topBar.bottom; anchors.left: parent.left; anchors.right: parent.right; height: 1; color: win.theme.selection }

        Row {
            anchors.top: topBar.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: 1
            anchors.topMargin: 0

            // Sidebar
            Rectangle {
                width: 190
                height: parent.height
                color: win.theme.darkBackground

                Column {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: 10
                    anchors.topMargin: 12
                    spacing: 2

                    Repeater {
                        model: win.sections
                        delegate: Rectangle {
                            required property var modelData
                            width: parent.width
                            height: 34
                            radius: 8
                            color: win.currentSection === modelData.id ? win.theme.selection : "transparent"

                            Text {
                                id: navIcon
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.leftMargin: 10
                                width: 16
                                horizontalAlignment: Text.AlignHCenter
                                text: modelData.icon
                                font.family: modelData.brand ? "Font Awesome 7 Brands" : "Font Awesome 7 Free"
                                font.weight: modelData.brand ? Font.Normal : Font.Black
                                font.pixelSize: 12
                                color: win.currentSection === modelData.id ? win.theme.accent : win.theme.darkForeground
                            }
                            Text {
                                anchors.left: navIcon.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.leftMargin: 10
                                text: modelData.label
                                color: win.currentSection === modelData.id ? win.theme.foreground : win.theme.darkForeground
                                font.pixelSize: 12
                            }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: win.currentSection = modelData.id
                            }
                        }
                    }
                }
            }

            Rectangle { width: 1; height: parent.height; color: win.theme.selection }

            // Content
            Flickable {
                width: parent.width - 191
                height: parent.height
                contentWidth: width
                contentHeight: contentColumn.implicitHeight + 40
                clip: true

                Column {
                    id: contentColumn
                    x: 24
                    y: 20
                    width: parent.width - 48
                    spacing: 12

                    Loader {
                        width: parent.width
                        sourceComponent: {
                            switch (win.currentSection) {
                            case "wifi": return wifiComp
                            case "bluetooth": return bluetoothComp
                            case "sound": return soundComp
                            case "display": return displayComp
                            case "themes": return themesComp
                            case "workspaces": return workspacesComp
                            case "notifications": return notificationsComp
                            case "user": return userComp
                            default: return null
                            }
                        }
                    }
                }
            }
        }
    }

    Component { id: wifiComp; NetworkContent { theme: win.theme; settingsMode: true; width: parent ? parent.width : 340 } }
    Component { id: bluetoothComp; BluetoothContent { theme: win.theme; width: parent ? parent.width : 340 } }
    Component { id: soundComp; SoundContent { theme: win.theme; shell: win.shell; width: parent ? parent.width : 340 } }
    Component { id: displayComp; DisplaySection { theme: win.theme; width: parent ? parent.width : 340 } }
    Component { id: themesComp; ThemesSection { theme: win.theme; width: parent ? parent.width : 340 } }
    Component { id: workspacesComp; WorkspacesSection { theme: win.theme; width: parent ? parent.width : 340 } }
    Component { id: notificationsComp; NotificationsSection { theme: win.theme; width: parent ? parent.width : 340 } }
    Component { id: userComp; UserSection { theme: win.theme; width: parent ? parent.width : 340 } }
}
