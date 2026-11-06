import QtQuick
import Quickshell.Bluetooth
import Quickshell.Services.UPower

Column {
    id: content
    property var theme: ({ background: "#1a1b26", darkBackground: "#13141c", lighterBackground: "#24283b", foreground: "#a9b1d6", darkForeground: "#565f89", accent: "#7aa2f7", selection: "#292e42", muted: "#414868", red: "#f7768e", orange: "#eb927b", yellow: "#e0af68", green: "#9ece6a", cyan: "#449dab", blue: "#7aa2f7", magenta: "#ad8ee6" })
    width: 340
    spacing: 10

    readonly property var adapter: Bluetooth.defaultAdapter
    // modelData.name is BlueZ's Alias -- empty for almost every
    // freshly-discovered device, so fall back to deviceName (the advertised
    // name) rather than showing a blank row.
    function displayName(d) {
        return d.name !== "" ? d.name : d.deviceName
    }

    // Bluetooth Classic HID gamepads (DualShock/DualSense included) report
    // battery through the kernel's power_supply/UPower, not BlueZ's
    // Battery1 -- d.batteryAvailable stays false for them even though a
    // level exists. UPower's per-device nativePath embeds the device's own
    // Bluetooth address (e.g. "ps-controller-battery-d0:27:88:4b:02:91"),
    // which is the only linkage available -- there's no shared device id.
    function upowerDeviceFor(d) {
        const addr = d.address.toLowerCase()
        const list = UPower.devices.values
        for (let i = 0; i < list.length; i++) {
            if (list[i].nativePath && list[i].nativePath.toLowerCase().indexOf(addr) !== -1) return list[i]
        }
        return null
    }
    function batteryAvailable(d) {
        if (d.batteryAvailable) return true
        const u = content.upowerDeviceFor(d)
        return u !== null && u.isPresent
    }
    function batteryValue(d) {
        if (d.batteryAvailable) return d.battery
        const u = content.upowerDeviceFor(d)
        return u ? u.percentage : 0
    }
    readonly property var devices: adapter ? adapter.devices.values.slice().sort((a, b) => {
        if (a.connected !== b.connected) return a.connected ? -1 : 1
        if (a.paired !== b.paired) return a.paired ? -1 : 1
        return content.displayName(a).localeCompare(content.displayName(b))
    }) : []

    // Inline rename: at most one row editing at a time, same pattern as the
    // panel widget's editingAddress.
    property string editingAddress: ""

    // Forget needs a second click on the same row within a few seconds --
    // it drops the pairing, so re-connecting means re-pairing the device.
    property string forgetConfirmAddress: ""
    Timer {
        id: forgetConfirmReset
        interval: 3000
        onTriggered: content.forgetConfirmAddress = ""
    }

    // Scan: only stops discovery it started itself (not one bluetoothctl or
    // the bar panel started), after 30s or when this section is unloaded
    // (tab switch) -- discovery left running slows connected devices down.
    property bool startedScan: false
    function setScanning(on) {
        if (!content.adapter) return
        content.adapter.discovering = on
        content.startedScan = on
        if (on) scanStopTimer.restart()
        else scanStopTimer.stop()
    }
    Timer {
        id: scanStopTimer
        interval: 30000
        onTriggered: content.setScanning(false)
    }
    Component.onDestruction: if (content.startedScan && content.adapter) content.adapter.discovering = false

    Row {
        width: parent.width
        spacing: 8
        visible: content.adapter !== null
        Text {
            id: adapterIcon
            text: "" // fa-bluetooth-b
            font.family: "Font Awesome 7 Brands"
            color: theme.foreground
            anchors.verticalCenter: parent.verticalCenter
        }
        Text {
            id: adapterName
            text: content.adapter ? content.adapter.name : "No adapter"
            color: theme.foreground
            font.pixelSize: 12
            anchors.verticalCenter: parent.verticalCenter
        }
        Item {
            // 38 = adapter toggle width; Row skips the hidden scan button
            // (adapter off), so only count it and its spacing when shown.
            width: Math.max(8, parent.width - adapterIcon.width - adapterName.width - 38 - parent.spacing * 3
                - (scanBtn.visible ? scanBtn.width + parent.spacing : 0))
            height: 1
        }
        Rectangle {
            id: scanBtn
            readonly property bool scanning: content.adapter !== null && content.adapter.discovering
            width: scanLabel.implicitWidth + 20
            height: 22
            radius: 6
            anchors.verticalCenter: parent.verticalCenter
            visible: content.adapter !== null && content.adapter.enabled
            color: scanning ? theme.accent : theme.selection
            Text {
                id: scanLabel
                anchors.centerIn: parent
                text: scanBtn.scanning ? "Scanning…" : "Scan"
                color: scanBtn.scanning ? theme.background : theme.foreground
                font.pixelSize: 11
            }
            MouseArea {
                anchors.fill: parent
                onClicked: content.setScanning(!scanBtn.scanning)
            }
        }
        Rectangle {
            width: 38; height: 20; radius: 10
            color: (content.adapter && content.adapter.enabled) ? theme.accent : theme.muted
            Rectangle {
                width: 16; height: 16; radius: 8
                color: theme.background
                x: (content.adapter && content.adapter.enabled) ? parent.width - width - 2 : 2
                anchors.verticalCenter: parent.verticalCenter
                Behavior on x { NumberAnimation { duration: 120 } }
            }
            MouseArea {
                anchors.fill: parent
                onClicked: if (content.adapter) content.adapter.enabled = !content.adapter.enabled
            }
        }
    }

    Rectangle { width: parent.width; height: 1; color: theme.selection }

    Repeater {
        model: content.devices
        delegate: Rectangle {
            id: devRow
            required property var modelData
            readonly property bool editing: content.editingAddress === modelData.address
            // Trust + Forget icons, paired devices only.
            readonly property int extraIconsWidth: modelData.paired && !editing ? (16 + 8) * 2 : 0
            onEditingChanged: if (editing) {
                renameInput.text = content.displayName(modelData)
                renameInput.selectAll()
                renameInput.forceActiveFocus()
            }
            width: content.width
            height: 40
            radius: 6
            color: modelData.connected ? theme.selection : "transparent"

            Connections {
                target: modelData
                // If pair() gets rejected by bluetoothd because the device had
                // already reconnected at the link layer between the click and
                // the D-Bus call landing (seen with a controller that
                // auto-reconnects before bonding completes), fall back to
                // connect() instead of leaving it looking like a dead end.
                function onPairingChanged() {
                    if (!modelData.pairing && !modelData.paired && !modelData.bonded && modelData.connected) {
                        modelData.connect()
                    }
                }
            }

            // Declared before the row content so it sits underneath in
            // stacking order -- the rename pencil and inline text field
            // below claim clicks in their own small areas first; anywhere
            // else on the row falls through to this.
            MouseArea {
                anchors.fill: parent
                enabled: !devRow.editing
                onClicked: {
                    if (modelData.connected) modelData.disconnect()
                    else if (modelData.paired) modelData.connect()
                    else modelData.pair()
                }
            }

            Row {
                anchors.fill: parent
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                spacing: 8

                Column {
                    width: parent.width - 70 - 20 - devRow.extraIconsWidth
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !devRow.editing
                    Text {
                        text: content.displayName(modelData) !== "" ? content.displayName(modelData) : "Unknown device"
                        color: theme.foreground
                        font.pixelSize: 12
                        elide: Text.ElideRight
                        width: parent.width
                    }
                    Text {
                        text: {
                            let status = modelData.connected ? "Connected" : (modelData.paired ? "Paired" : "Available")
                            if (content.batteryAvailable(modelData)) status += " · " + Math.round(content.batteryValue(modelData) * 100) + "%"
                            return status
                        }
                        color: theme.darkForeground
                        font.pixelSize: 10
                    }
                }

                Rectangle {
                    width: parent.width - 70 - 20 - devRow.extraIconsWidth
                    height: 22
                    anchors.verticalCenter: parent.verticalCenter
                    visible: devRow.editing
                    radius: 4
                    color: theme.darkBackground
                    border.width: 1
                    border.color: theme.accent

                    TextInput {
                        id: renameInput
                        anchors.fill: parent
                        anchors.leftMargin: 6
                        anchors.rightMargin: 6
                        verticalAlignment: TextInput.AlignVCenter
                        color: theme.foreground
                        font.pixelSize: 12
                        clip: true
                        selectByMouse: true
                        Keys.onReturnPressed: {
                            devRow.modelData.name = renameInput.text.trim()
                            content.editingAddress = ""
                        }
                        Keys.onEnterPressed: {
                            devRow.modelData.name = renameInput.text.trim()
                            content.editingAddress = ""
                        }
                        Keys.onEscapePressed: content.editingAddress = ""
                        onActiveFocusChanged: if (!activeFocus && devRow.editing) content.editingAddress = ""
                    }
                }

                Rectangle {
                    id: renameBtn
                    width: 16; height: 16; radius: 4
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !devRow.editing
                    color: "transparent"
                    opacity: renameMouse.containsMouse ? 0.9 : 0.35
                    Behavior on opacity { NumberAnimation { duration: 100 } }
                    Text {
                        anchors.centerIn: parent
                        text: "✎"
                        font.pixelSize: 11
                        color: theme.foreground
                    }
                    MouseArea {
                        id: renameMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: content.editingAddress = modelData.address
                    }
                }
                // Trust: trusted devices may reconnect on their own without
                // a prompt. Highlighted when on.
                Rectangle {
                    width: 16; height: 16; radius: 4
                    anchors.verticalCenter: parent.verticalCenter
                    visible: modelData.paired && !devRow.editing
                    color: "transparent"
                    opacity: modelData.trusted ? 1 : (trustMouse.containsMouse ? 0.9 : 0.35)
                    Behavior on opacity { NumberAnimation { duration: 100 } }
                    Text {
                        anchors.centerIn: parent
                        text: "" // fa-shield-halved
                        font.family: "Font Awesome 7 Free"; font.weight: Font.Black
                        font.pixelSize: 10
                        color: modelData.trusted ? theme.green : theme.foreground
                    }
                    MouseArea {
                        id: trustMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: modelData.trusted = !modelData.trusted
                    }
                }
                // Forget: first click arms (turns red), second click within
                // 3s forgets.
                Rectangle {
                    readonly property bool armed: content.forgetConfirmAddress === modelData.address
                    width: 16; height: 16; radius: 4
                    anchors.verticalCenter: parent.verticalCenter
                    visible: modelData.paired && !devRow.editing
                    color: armed ? theme.red : "transparent"
                    opacity: armed ? 1 : (forgetMouse.containsMouse ? 0.9 : 0.35)
                    Behavior on opacity { NumberAnimation { duration: 100 } }
                    Text {
                        anchors.centerIn: parent
                        text: "" // fa-trash
                        font.family: "Font Awesome 7 Free"; font.weight: Font.Black
                        font.pixelSize: 10
                        color: parent.armed ? theme.background : theme.foreground
                    }
                    MouseArea {
                        id: forgetMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: {
                            if (parent.armed) {
                                content.forgetConfirmAddress = ""
                                forgetConfirmReset.stop()
                                modelData.forget()
                            } else {
                                content.forgetConfirmAddress = modelData.address
                                forgetConfirmReset.restart()
                            }
                        }
                    }
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !devRow.editing
                    text: modelData.pairing ? "…" : (modelData.connected ? "" : "")
                    font.family: "Font Awesome 7 Free"; font.weight: Font.Black
                    color: modelData.connected ? theme.red : theme.accent
                }
            }
        }
    }

    Text {
        visible: content.devices.length === 0
        text: "No devices found"
        color: theme.darkForeground
        font.pixelSize: 11
    }
}
