import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland

// One of these is instantiated per screen (see shell.qml's Variants). Sits
// flush against the bar's bottom edge with square top corners, right-
// aligned with the same right margin as Waybar (10px) -- but only as wide
// as its content, i.e. it spans from the icon cluster (sound/network/
// bluetooth/display, whichever opened it) to the bar's right edge, not the
// full bar width. Reads as that cluster of the bar extending downward into
// a shelf, not a separate floating card and not a full-width curtain.
PanelWindow {
    id: panel
    property var theme: ({ background: "#1a1b26", darkBackground: "#13141c", lighterBackground: "#24283b", foreground: "#a9b1d6", darkForeground: "#565f89", accent: "#7aa2f7", selection: "#292e42", muted: "#414868", red: "#f7768e", orange: "#eb927b", yellow: "#e0af68", green: "#9ece6a", cyan: "#449dab", blue: "#7aa2f7", magenta: "#ad8ee6" })
    property string currentPanel: "" // "", "sound", "network", "bluetooth", "display", "notifications"
    property var notifications: null // NotificationState, passthrough to NotificationContent
    // HyprlandMonitor* captured by shell.qml at the moment currentPanel was
    // set -- compared by identity against this screen's own monitor so only
    // the monitor the user actually clicked on shows the shelf, instead of
    // every screen reacting to the one shared currentPanel string at once.
    property var currentPanelMonitor: null
    // Content asked to close the shelf (e.g. Esc in NetworkContent).
    signal closeRequested()
    readonly property bool isTargetMonitor: Hyprland.monitorFor(panel.screen) === panel.currentPanelMonitor

    visible: currentPanel !== "" && isTargetMonitor
    color: "transparent"
    surfaceFormat.opaque: false
    exclusiveZone: 0
    // Layer.Top (same as Waybar itself), NOT Layer.Overlay. Overlay is the
    // layer app-launcher-style surfaces (rofi/wofi) use specifically so
    // Hyprland auto-grants them keyboard focus the instant they map, even
    // with OnDemand -- which is exactly wrong here: it silently stole
    // keyboard/pointer focus from Waybar every time any icon was clicked,
    // and Waybar (GTK) doesn't get its hover/click state resynced until a
    // real pointer-motion event arrives, hence "icon needs a mouse move
    // before it's clickable again" after every open. Top still composites
    // above regular app windows (same as Waybar does today), so this loses
    // nothing visually; OnDemand keyboard focus still works correctly at
    // this layer via explicit requests (see NetworkContent's wifi-password
    // TextInput `focus:` binding) -- it just stops auto-grabbing on map.
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "panels-menu"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

    // No margins.top here: this surface anchors to the top edge *after*
    // Waybar's own reserved (exclusive-zone) space, which already equals
    // its margin-top(6) + height(32) = 38px -- adding our own top margin
    // on top of that pushed the panel a further 38px down, leaving a
    // visible gap. Zero top margin puts us flush against the bar.
    anchors.top: true
    anchors.right: true
    margins.right: 10

    // Height is the only animated dimension: anchored top, so growing it
    // reads as the shelf dropping down from the underside of the bar.
    // Deliberately fast (90ms, was 160ms) -- this is a quick reveal, not a
    // showcase animation.
    implicitHeight: Math.min(440, (loader.item ? loader.item.implicitHeight : 0) + 28)
    Behavior on implicitHeight {
        NumberAnimation { duration: 90; easing.type: Easing.OutCubic }
    }

    // Width hugs the content (same 14px margin on each side the content
    // Item below already uses) instead of spanning the full bar -- this is
    // what confines the shelf to "icon cluster -> right edge" rather than
    // the whole bar width. Deliberately NOT animated: it should already be
    // at its final width the instant it appears, so the open animation
    // reads as a clean drop from the top, not a diagonal grow from a
    // corner.
    implicitWidth: (loader.item ? loader.item.width : 0) + 28

    Rectangle {
        anchors.fill: parent
        color: theme.background
        topLeftRadius: 0
        topRightRadius: 0
        bottomLeftRadius: 12
        bottomRightRadius: 12
        border.width: 1
        border.color: theme.selection
        clip: true

        Item {
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: 14
            width: loader.item ? loader.item.width : 0

            Loader {
                id: loader
                anchors.top: parent.top
                anchors.right: parent.right
                // Loader is a focus scope: without this the loaded content
                // never gets active focus, so its Keys handlers never fire.
                focus: true
                sourceComponent: {
                    if (panel.currentPanel === "sound") return soundComp
                    if (panel.currentPanel === "network") return networkComp
                    if (panel.currentPanel === "bluetooth") return bluetoothComp
                    if (panel.currentPanel === "display") return displayComp
                    if (panel.currentPanel === "notifications") return notificationsComp
                    return null
                }
            }
        }
    }

    Connections {
        target: loader.item
        ignoreUnknownSignals: true
        function onCloseRequested() { panel.closeRequested() }
    }

    Component { id: soundComp; SoundContent { theme: panel.theme } }
    Component { id: networkComp; NetworkContent { theme: panel.theme } }
    Component { id: bluetoothComp; BluetoothContent { theme: panel.theme } }
    Component { id: displayComp; DisplayContent { theme: panel.theme } }
    Component { id: notificationsComp; NotificationContent { theme: panel.theme; state: panel.notifications } }
}
