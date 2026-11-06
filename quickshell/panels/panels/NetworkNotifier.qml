import QtQuick
import Quickshell
import Quickshell.Networking

// Desktop notifications for Wi-Fi connect/disconnect/failure. Instantiated
// once in shell.qml rather than inside NetworkContent, because the shelf's
// Loader destroys NetworkContent as soon as the panel closes -- which is
// exactly when a "connected"/"wrong password" notice is useful.
Scope {
    id: root

    readonly property var wifiDevice: {
        const list = Networking.devices ? Networking.devices.values : []
        for (const d of list) if (d.type === DeviceType.Wifi) return d
        return null
    }
    readonly property string activeSsid: {
        if (!root.wifiDevice || !root.wifiDevice.networks) return ""
        for (const n of root.wifiDevice.networks.values) if (n && n.connected) return n.name
        return ""
    }

    function notify(summary, body, icon) {
        Quickshell.execDetached(["notify-send", "-a", "Network", "-i", icon, summary, body])
    }

    // Skip whatever state NetworkManager reports while the shell starts up.
    property bool ready: false
    property string lastSsid: ""
    Timer {
        interval: 3000
        running: true
        onTriggered: {
            root.lastSsid = root.activeSsid
            root.ready = true
        }
    }

    onActiveSsidChanged: {
        if (!root.ready || root.activeSsid === root.lastSsid) return
        if (root.activeSsid !== "") root.notify("Wi-Fi connected", "Connected to " + root.activeSsid, "network-wireless")
        else root.notify("Wi-Fi disconnected", "Disconnected from " + root.lastSsid, "network-wireless-offline")
        root.lastSsid = root.activeSsid
    }

    Instantiator {
        model: root.wifiDevice ? root.wifiDevice.networks : null
        delegate: Connections {
            required property var modelData
            target: modelData
            function onConnectionFailed(reason) {
                root.notify("Couldn't connect to " + modelData.name, ConnectionFailReason.toString(reason), "network-wireless-offline")
            }
        }
    }
}
