import QtQuick
import Quickshell.Bluetooth
import Quickshell.Services.UPower

Column {
    id: content
    property var theme: ({ background: "#1a1b26", darkBackground: "#13141c", lighterBackground: "#24283b", foreground: "#a9b1d6", darkForeground: "#565f89", accent: "#7aa2f7", selection: "#292e42", muted: "#414868", red: "#f7768e", orange: "#eb927b", yellow: "#e0af68", green: "#9ece6a", cyan: "#449dab", blue: "#7aa2f7", magenta: "#ad8ee6" })
    width: 340
    spacing: 10

    readonly property var adapter: Bluetooth.defaultAdapter
    // Devices with no real name are almost always noise (unidentified BLE
    // beacons/peripherals nearby, not something the user meant to pick out
    // of a list) -- hidden by default, only surfaced via the danger toggle
    // below. `name` is BlueZ's Alias (a user-set override, empty for almost
    // every freshly-discovered device); the advertised name a freshly seen
    // device actually has lives in `deviceName` -- checking only `name` hid
    // every not-yet-paired device regardless of whether it had a name. A
    // resolved "name" that's just the MAC address printed back (bluez's own
    // fallback when it has no real name for the device) doesn't count as a
    // real name either, and belongs behind the same toggle. Seen in both
    // colon- and hyphen-separated form (e.g. "88-C6-26-B5-07-49"), and the
    // two separators aren't required to be consistent within one address.
    readonly property var macNameRegex: /^([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}$/
    function displayName(d) {
        return d.name !== "" ? d.name : d.deviceName
    }
    function hasRealName(d) {
        const n = content.displayName(d)
        return n !== "" && !content.macNameRegex.test(n)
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
    property bool showUnnamedDevices: false
    readonly property var devices: adapter ? adapter.devices.values.filter(d => {
        return content.showUnnamedDevices || content.hasRealName(d)
    }).sort((a, b) => {
        if (a.connected !== b.connected) return a.connected ? -1 : 1
        if (a.paired !== b.paired) return a.paired ? -1 : 1
        return content.displayName(a).localeCompare(content.displayName(b))
    }) : []

    // Mirrors NetworkContent's "searching" pulse: only animate while a scan
    // is actively running and hasn't turned up anything yet, not for the
    // entire time discovery happens to be on.
    readonly property bool searching: content.adapter !== null && content.adapter.enabled
                                       && content.adapter.discovering && content.devices.length === 0
                                       && !content.noDevicesElapsed
    property bool noDevicesElapsed: false

    Timer {
        interval: 7500
        running: content.adapter !== null && content.adapter.enabled && content.devices.length === 0
        onTriggered: content.noDevicesElapsed = true
        onRunningChanged: if (running) content.noDevicesElapsed = false
    }

    // Kick off discovery once when the shelf opens (and again if the user
    // just flipped the adapter on) -- same one-shot-per-availability shape
    // as NetworkContent's _maybeScanOnOpen for the wifi scanner.
    property bool scanTriggered: false
    function _maybeScanOnOpen() {
        if (content.adapter && content.adapter.enabled && !content.scanTriggered) {
            content.scanTriggered = true
            content.adapter.discovering = true
        }
    }
    onAdapterChanged: content._maybeScanOnOpen()
    Component.onCompleted: content._maybeScanOnOpen()

    Connections {
        target: content.adapter
        function onEnabledChanged() {
            if (content.adapter && content.adapter.enabled) {
                content.scanTriggered = false
                content._maybeScanOnOpen()
            }
        }
    }

    // "Precise search": normal discovery is one-shot (started above, then
    // left to whatever bluez/the adapter does with it, including quietly
    // timing out). While the danger toggle is on, keep re-asserting
    // discovering so scanning restarts immediately instead of going stale.
    Binding {
        target: content.adapter
        property: "discovering"
        value: true
        when: content.adapter !== null && content.adapter.enabled && content.showUnnamedDevices
        restoreMode: Binding.RestoreNone
    }

    // A device needs pairing before it can connect -- pair() alone doesn't
    // connect it, so once pairing actually lands (paired/bonded goes true)
    // this follows up with connect() automatically. If pairing instead ends
    // without success (cancelled, rejected, timed out), pairing goes back to
    // false without paired/bonded ever being true, so the pending state
    // clears instead of leaving a stale connect queued.
    // Looked up against the adapter's raw device list, not the filtered
    // content.devices -- turning the danger toggle off mid-pair must not
    // drop a nameless device out from under an in-flight pair/connect just
    // because it also fell out of the visible list.
    // Inline rename: at most one device row is in edit mode at a time,
    // tracked by address the same way pendingPairAddress tracks the
    // in-flight pair. modelData.name is BlueZ's Alias -- writable, and
    // what displayName() prefers over the advertised deviceName.
    property string editingAddress: ""

    property string pendingPairAddress: ""
    readonly property var pendingPairDevice: (content.adapter
        ? content.adapter.devices.values.find(d => d.address === content.pendingPairAddress)
        : null) || null

    Connections {
        target: content.pendingPairDevice
        function onPairedChanged() {
            if (content.pendingPairDevice && (content.pendingPairDevice.paired || content.pendingPairDevice.bonded)) {
                content.pendingPairDevice.connect()
                content.pendingPairAddress = ""
            }
        }
        function onPairingChanged() {
            if (content.pendingPairDevice && !content.pendingPairDevice.pairing
                && !content.pendingPairDevice.paired && !content.pendingPairDevice.bonded) {
                // Pairing can be rejected by bluetoothd ("Authentication attempt
                // without agent") when the device had already reconnected at
                // the link layer between the click and the pair() call
                // actually reaching D-Bus (seen with a controller that
                // auto-reconnects on power-on before bonding completes). In
                // that case bonding never happens but the link is already up,
                // so fall back to connect() instead of leaving it looking
                // like a dead end.
                if (content.pendingPairDevice.connected) {
                    content.pendingPairDevice.connect()
                }
                content.pendingPairAddress = ""
            }
        }
    }

    Item {
        width: parent.width
        height: 20
        visible: content.adapter !== null

        Row {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8
            Text {
                id: btIcon
                text: "" // fa-bluetooth-b
                font.family: "Font Awesome 7 Brands"
                color: theme.foreground

                SequentialAnimation {
                    loops: Animation.Infinite
                    running: content.searching
                    onRunningChanged: if (!running) btIcon.opacity = 1
                    NumberAnimation { target: btIcon; property: "opacity"; from: 1.0; to: 0.3; duration: 500; easing.type: Easing.InOutQuad }
                    NumberAnimation { target: btIcon; property: "opacity"; from: 0.3; to: 1.0; duration: 500; easing.type: Easing.InOutQuad }
                }
            }
            Text {
                text: content.adapter ? content.adapter.name : "No adapter"
                color: theme.foreground
                font.pixelSize: 12
            }
        }

        Row {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8

            // Danger toggle: shows unnamed devices and forces continuous
            // (re-asserted) discovery instead of a single scan pass. Off by
            // default and drawn at low opacity -- an outline, not a filled
            // control -- so it doesn't read as a normal setting to flip
            // casually; connecting to an unidentified device is the risky
            // path this exists to gate.
            Rectangle {
                id: dangerToggle
                width: 20; height: 20; radius: 6
                color: content.showUnnamedDevices ? theme.red : "transparent"
                border.width: 1
                border.color: theme.red
                opacity: content.showUnnamedDevices ? 1.0 : 0.4
                Behavior on opacity { NumberAnimation { duration: 120 } }
                Behavior on color { ColorAnimation { duration: 120 } }
                Text {
                    anchors.centerIn: parent
                    text: "" // fa-triangle-exclamation
                    font.family: "Font Awesome 7 Free"; font.weight: Font.Black
                    font.pixelSize: 10
                    color: content.showUnnamedDevices ? theme.background : theme.red
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: content.showUnnamedDevices = !content.showUnnamedDevices
                }
            }

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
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
    }

    Rectangle { width: parent.width; height: 1; color: theme.selection }

    Item {
        id: listViewport
        visible: content.devices.length > 0
        width: parent.width
        readonly property int rowSpacing: 4
        readonly property int visibleRows: Math.min(content.devices.length, 5)
        height: visibleRows * 40 + Math.max(0, visibleRows - 1) * rowSpacing

        ListView {
            id: deviceFlick
            anchors.fill: parent
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: content.devices
            spacing: listViewport.rowSpacing
            delegate: Rectangle {
            id: devRow
            required property var modelData
            readonly property bool busy: modelData.pairing
                                          || modelData.state === BluetoothDeviceState.Connecting
                                          || modelData.state === BluetoothDeviceState.Disconnecting
            readonly property bool editing: content.editingAddress === modelData.address
            onEditingChanged: if (editing) {
                renameInput.text = content.displayName(modelData)
                renameInput.selectAll()
                renameInput.forceActiveFocus()
            }
            width: deviceFlick.width
            height: 40
            radius: 6
            color: modelData.connected
                   ? (devMouse.containsMouse ? Qt.darker(theme.selection, 130) : theme.selection)
                   : (devMouse.containsMouse ? "#33000000" : "transparent")

            // Declared before the row content below so it sits underneath in
            // stacking order -- the rename pencil and inline text field are
            // nested inside that content and need first claim on clicks in
            // their own small areas; anywhere else on the row still falls
            // through to this for the normal pair/connect/disconnect click.
            MouseArea {
                id: devMouse
                anchors.fill: parent
                enabled: !devRow.busy && !devRow.editing
                hoverEnabled: true
                onClicked: {
                    if (modelData.connected) {
                        modelData.disconnect()
                    } else if (modelData.paired || modelData.bonded) {
                        modelData.connect()
                    } else {
                        content.pendingPairAddress = modelData.address
                        modelData.pair()
                    }
                }
            }

            Row {
                anchors.fill: parent
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                spacing: 8

                Column {
                    width: parent.width - 40 - 24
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
                            if (devRow.busy) {
                                return modelData.pairing ? "Pairing…" : (modelData.state === BluetoothDeviceState.Disconnecting ? "Disconnecting…" : "Connecting…")
                            }
                            let status = modelData.connected ? "Connected" : ((modelData.paired || modelData.bonded) ? "Paired" : "Available")
                            if (content.batteryAvailable(modelData)) status += " · " + Math.round(content.batteryValue(modelData) * 100) + "%"
                            return status
                        }
                        color: theme.darkForeground
                        font.pixelSize: 10
                    }
                }

                // Inline rename field, swapped in for the Column above while
                // editing. Not a floating overlay -- it takes the same slot
                // in this Row, so it never overlaps the pencil/status icons
                // to its right.
                Rectangle {
                    width: parent.width - 40 - 24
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

                // Low-key pencil affordance -- outline until hovered, same
                // "don't read as a normal control" treatment as the danger
                // toggle above. Renaming writes BlueZ's Alias, which is what
                // displayName()/the sort above already prefer.
                Rectangle {
                    id: renameBtn
                    width: 16; height: 16; radius: 4
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !devRow.busy && !devRow.editing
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

                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 4
                    visible: devRow.busy
                    Repeater {
                        model: 3
                        delegate: Rectangle {
                            required property int index
                            width: 6; height: 6; radius: 3
                            anchors.verticalCenter: parent.verticalCenter
                            color: [theme.accent, theme.magenta, theme.cyan][index]
                            SequentialAnimation on scale {
                                loops: Animation.Infinite
                                running: devRow.busy
                                PauseAnimation { duration: index * 130 }
                                NumberAnimation { from: 0.4; to: 1.4; duration: 260; easing.type: Easing.OutQuad }
                                NumberAnimation { from: 1.4; to: 0.4; duration: 260; easing.type: Easing.InQuad }
                                PauseAnimation { duration: (2 - index) * 130 }
                            }
                        }
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !devRow.busy && modelData.connected
                    text: "" // fa-check
                    font.family: "Font Awesome 7 Free"; font.weight: Font.Black
                    color: theme.green
                }
            }
            }
        }

        Rectangle {
            visible: deviceFlick.contentHeight > listViewport.height + 1
            width: 3
            radius: 1.5
            color: theme.darkForeground
            opacity: 0.6
            anchors.right: parent.right
            anchors.rightMargin: 2
            readonly property real maxContentY: Math.max(1, deviceFlick.contentHeight - listViewport.height)
            height: Math.max(20, (listViewport.height / deviceFlick.contentHeight) * listViewport.height)
            y: (deviceFlick.contentY / maxContentY) * (listViewport.height - height)
        }
    }

    Text {
        visible: content.devices.length === 0 && content.noDevicesElapsed
        text: "No devices found"
        color: theme.darkForeground
        font.pixelSize: 11
    }
}
