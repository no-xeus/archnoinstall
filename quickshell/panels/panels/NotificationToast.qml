import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Widgets
import Quickshell.Services.Notifications

// One instantiated per screen (see shell.qml's Variants), same family as
// MenuPanel.qml but a detached floating stack, not a bar-flush shelf: a
// small gap below the bar (margins.top, unlike MenuPanel's deliberate 0 --
// see waybar README gotcha 4) is correct here, since this isn't meant to
// read as a bar extension. Only ever populated while
// NotificationState.mode === "display" -- that gating happens at the
// source (NotificationState only emits `toast` in display mode), so
// minimal/muted never even reach this file.
PanelWindow {
    id: panel
    property var theme: ({ background: "#1a1b26", darkBackground: "#13141c", lighterBackground: "#24283b", foreground: "#a9b1d6", darkForeground: "#565f89", accent: "#7aa2f7", selection: "#292e42", muted: "#414868", red: "#f7768e", orange: "#eb927b", yellow: "#e0af68", green: "#9ece6a", cyan: "#449dab", blue: "#7aa2f7", magenta: "#ad8ee6" })
    property var state: null

    readonly property int toastWidth: 380
    readonly property int defaultTimeout: 5000

    // Rows are { toastId, expireAt, remaining, paused }. expireAt/remaining
    // are wall-clock (Date.now()) based, not a per-delegate Timer, so
    // hover-pause can suspend and resume counting exactly rather than
    // restarting the full duration on every hover-out. A ListModel (not a
    // reassigned JS array) so add/remove/pause are incremental -- a
    // Repeater treats any array reassignment as a full model reset, which
    // rebuilt every card on each hover-in/out and each expiry.
    ListModel { id: toastModel }
    // toastId -> entry. Kept outside the ListModel since it holds a live
    // Notification QObject ref, which ListModel roles can't store reliably.
    property var _entries: ({})

    visible: toastModel.count > 0
    color: "transparent"
    surfaceFormat.opaque: false
    exclusiveZone: -1
    WlrLayershell.layer: WlrLayer.Top
    WlrLayershell.namespace: "panels-toast"
    // Toasts should never take focus, period -- stricter than MenuPanel's
    // OnDemand (nothing here needs keyboard input at all).
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    anchors.top: true
    anchors.right: true
    margins.right: 10
    margins.top: 16

    implicitWidth: toastWidth + 28
    implicitHeight: toastColumn.implicitHeight + (toastModel.count > 0 ? 28 : 0)
    Behavior on implicitHeight {
        NumberAnimation { duration: 90; easing.type: Easing.OutCubic }
    }

    Connections {
        target: panel.state
        function onToast(entry) { panel._addToast(entry) }
    }

    // Routing pref (Settings > Notifications): every screen's instance
    // gets every toast signal and keeps only the ones meant for it.
    // "display" falls back to all screens when that output is gone.
    function _routedHere(entry) {
        const prefs = panel.state ? panel.state.prefs : null
        const routing = prefs ? prefs.routing : "all"
        const own = panel.screen ? panel.screen.name : ""
        if (routing === "focused") {
            const m = Hyprland.focusedMonitor
            return !m || m.name === own
        }
        if (routing === "display") {
            const target = prefs.routingDisplay || ""
            if (!Quickshell.screens.some(s => s.name === target)) return true
            return target === own
        }
        if (routing === "follow") return !entry.routeMonitor || entry.routeMonitor === own
        return true
    }

    function _addToast(entry) {
        if (!panel._routedHere(entry)) return
        const timeout = (entry.ref && entry.ref.expireTimeout > 0) ? entry.ref.expireTimeout : panel.defaultTimeout
        const toastId = entry.id + "-" + entry.receivedAt
        panel._entries[toastId] = entry
        toastModel.append({
            toastId: toastId,
            expireAt: Date.now() + timeout,
            remaining: timeout,
            paused: false
        })

        // The underlying Notification can close server-side (natural
        // expiry, sender cancelling it) independently of this toast's own
        // timer -- calling expire() on it afterwards logs a "Cannot close
        // destroyed notification" error that a JS try/catch does NOT
        // suppress (emitted C++-side, not a catchable JS exception). Track
        // closed-ness explicitly so _removeToast can skip the call
        // entirely instead of relying on try/catch alone.
        if (entry.ref) {
            entry.ref.closed.connect(function () {
                panel._closedToastIds[toastId] = true
            })
        }
    }

    property var _closedToastIds: ({})

    function _indexOf(toastId) {
        for (let i = 0; i < toastModel.count; i++)
            if (toastModel.get(i).toastId === toastId) return i
        return -1
    }

    function _removeToast(toastId) {
        const idx = panel._indexOf(toastId)
        if (idx === -1) return
        const entry = panel._entries[toastId]
        if (entry && entry.ref && !panel._closedToastIds[toastId]) {
            try { entry.ref.expire() } catch (e) {
                // Already closed server-side -- fine.
            }
        }
        toastModel.remove(idx)
        delete panel._entries[toastId]
        delete panel._closedToastIds[toastId]
    }

    function _setPaused(toastId, paused) {
        const idx = panel._indexOf(toastId)
        if (idx === -1) return
        const t = toastModel.get(idx)
        if (t.paused === paused) return
        if (paused) toastModel.set(idx, { paused: true, remaining: t.expireAt - Date.now() })
        else toastModel.set(idx, { paused: false, expireAt: Date.now() + t.remaining })
    }

    Timer {
        interval: 250
        running: toastModel.count > 0
        repeat: true
        onTriggered: {
            const now = Date.now()
            const expired = []
            for (let i = 0; i < toastModel.count; i++) {
                const t = toastModel.get(i)
                if (!t.paused && t.expireAt <= now) expired.push(t.toastId)
            }
            for (const id of expired) panel._removeToast(id)
        }
    }

    Column {
        id: toastColumn
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.margins: 14
        spacing: 8
        width: panel.toastWidth

        Repeater {
            model: toastModel
            delegate: Rectangle {
                id: card
                required property string toastId
                // Resolved once at creation -- _entries is mutated in
                // place, never reassigned, so this doesn't re-evaluate.
                readonly property var entry: panel._entries[toastId] || ({})
                width: toastColumn.width
                implicitHeight: cardColumn.implicitHeight + 16
                radius: 8
                color: theme.background
                border.width: 1
                border.color: theme.selection
                transformOrigin: Item.Center
                scale: cardHover.hovered ? 1.05 : 1.0
                z: cardHover.hovered ? 1 : 0
                Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

                HoverHandler {
                    id: cardHover
                    onHoveredChanged: panel._setPaused(card.toastId, hovered)
                }

                // Right-edge strip: the thin accent Rectangle is the
                // urgency-color indicator, but the clickable/hoverable
                // zone is this wider Item around it -- clicking anywhere
                // in it closes this toast and blocks this app for the
                // rest of the session (NotificationState.blockApp() --
                // not persisted, resets on restart).
                Item {
                    id: blockZone
                    width: 14
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    anchors.right: parent.right

                    Rectangle {
                        width: 3
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        anchors.right: parent.right
                        color: card.entry.urgency === NotificationUrgency.Critical ? theme.red
                             : card.entry.urgency === NotificationUrgency.Low ? theme.darkForeground
                             : theme.accent
                    }

                    MouseArea {
                        id: blockZoneArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            panel.state.blockApp(card.entry.appName)
                            panel._removeToast(card.toastId)
                        }
                    }

                    Text {
                        anchors.right: parent.right
                        anchors.rightMargin: 5
                        anchors.verticalCenter: parent.verticalCenter
                        visible: blockZoneArea.containsMouse
                        text: "🚫"
                        font.pixelSize: 10
                    }
                }

                Column {
                    id: cardColumn
                    anchors.left: parent.left
                    anchors.right: blockZone.left
                    anchors.top: parent.top
                    anchors.margins: 8
                    anchors.leftMargin: 11
                    anchors.rightMargin: 6
                    spacing: 3

                    Row {
                        id: headerRow
                        width: parent.width
                        spacing: 6

                        Item {
                            id: iconItem
                            width: 14; height: 14
                            anchors.verticalCenter: parent.verticalCenter
                            property bool hasIcon: card.entry.appIcon && card.entry.appIcon.length > 0

                            IconImage {
                                id: toastIconImg
                                anchors.fill: parent
                                visible: parent.hasIcon && status !== Image.Error
                                source: card.entry.appIcon || ""
                                implicitSize: 14
                            }
                            Text {
                                anchors.centerIn: parent
                                visible: !parent.hasIcon || toastIconImg.status === Image.Error
                                text: "" // fa-bell (generic fallback glyph)
                                font.family: "Font Awesome 7 Free"; font.weight: Font.Black
                                color: theme.foreground
                                opacity: 0.85
                                font.pixelSize: 11
                            }
                        }
                        Text {
                            // Width is whatever's left after the icon and
                            // close button take their natural size -- not a
                            // hardcoded guess at the row's total width. That
                            // guess silently overflowed (pushing the close
                            // button off the visible toast) once the row's
                            // actual available width changed, e.g. the
                            // right-side block strip eating into it.
                            text: card.entry.appName || "Notification"
                            color: theme.foreground
                            opacity: 0.85
                            font.pixelSize: 10
                            elide: Text.ElideRight
                            width: headerRow.width - iconItem.width - closeText.implicitWidth - headerRow.spacing * 2
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        Text {
                            id: closeText
                            text: "×"
                            color: theme.foreground
                            opacity: 0.85
                            font.pixelSize: 13
                            anchors.verticalCenter: parent.verticalCenter
                            MouseArea {
                                anchors.fill: parent
                                anchors.margins: -4
                                onClicked: panel._removeToast(card.toastId)
                            }
                        }
                    }

                    Text {
                        text: card.entry.summary
                        color: theme.foreground
                        font.pixelSize: 12
                        font.bold: true
                        width: parent.width
                        elide: Text.ElideRight
                    }
                    Text {
                        text: card.entry.body
                        color: theme.foreground
                        opacity: 0.85
                        font.pixelSize: 11
                        width: parent.width
                        wrapMode: Text.WordWrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                        visible: text !== ""
                    }

                    Image {
                        // The freedesktop "image" hint (screenshots, chat
                        // avatars, etc) -- distinct from the small appIcon
                        // glyph above, worth showing full-size when present.
                        source: card.entry.image || ""
                        visible: source !== ""
                        width: parent.width
                        height: 48
                        fillMode: Image.PreserveAspectCrop
                        clip: true
                    }

                    Row {
                        spacing: 4
                        visible: card.entry.actions && card.entry.actions.length > 0
                        Repeater {
                            model: card.entry.actions || []
                            delegate: Rectangle {
                                required property var modelData
                                width: actionLabel.implicitWidth + 14
                                height: 20
                                radius: 5
                                color: theme.muted
                                Text {
                                    id: actionLabel
                                    anchors.centerIn: parent
                                    text: modelData.text
                                    color: theme.foreground
                                    font.pixelSize: 10
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: {
                                        const ref = card.entry.ref
                                        if (ref) {
                                            const action = ref.actions.find(a => a.identifier === modelData.identifier)
                                            if (action) action.invoke()
                                        }
                                        panel._removeToast(card.toastId)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
