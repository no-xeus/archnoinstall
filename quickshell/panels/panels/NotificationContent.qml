import QtQuick
import Quickshell
import Quickshell.Widgets
import Quickshell.Services.Notifications

// Same shape as Sound/Bluetooth/NetworkContent.qml -- Column, fixed width,
// instantiated by MenuPanel's Loader. `state` is the shared
// NotificationState instance (see shell.qml).
Column {
    id: content
    property var theme: ({ background: "#1a1b26", darkBackground: "#13141c", lighterBackground: "#24283b", foreground: "#a9b1d6", darkForeground: "#565f89", accent: "#7aa2f7", selection: "#292e42", muted: "#414868", red: "#f7768e", orange: "#eb927b", yellow: "#e0af68", green: "#9ece6a", cyan: "#449dab", blue: "#7aa2f7", magenta: "#ad8ee6" })
    property var state: null
    width: 340
    spacing: 10

    Component.onCompleted: if (content.state) content.state.markAllRead()

    // Settings > Notifications > Grouping "By app": entries of one app sit
    // together under a header, groups ordered by their newest entry (the
    // history is already newest-first, so first sight = group order).
    readonly property bool grouped: !!(content.state && content.state.prefs.grouping === "app")
    readonly property var shownHistory: {
        const list = content.state ? content.state.history : []
        if (!content.grouped) return list
        const order = [], byApp = {}
        for (const n of list) {
            const key = n.appName || "Notification"
            if (!byApp[key]) { byApp[key] = []; order.push(key) }
            byApp[key].push(n)
        }
        return order.reduce((acc, k) => acc.concat(byApp[k]), [])
    }

    Row {
        width: parent.width
        spacing: 8

        Text {
            text: "Notifications"
            color: theme.foreground
            font.pixelSize: 13
            font.bold: true
            anchors.verticalCenter: parent.verticalCenter
        }

        Item { width: 8; height: 1 }

        // 3-segment mode switcher: Display / Minimal / Muted.
        Row {
            spacing: 2
            anchors.verticalCenter: parent.verticalCenter

            Repeater {
                model: [
                    { id: "display", label: "Display" },
                    { id: "minimal", label: "Minimal" },
                    { id: "muted", label: "Muted" }
                ]
                delegate: Rectangle {
                    required property var modelData
                    readonly property bool active: content.state && content.state.mode === modelData.id
                    width: modeLabel.implicitWidth + 14
                    height: 20
                    radius: 6
                    color: active ? theme.accent : theme.selection

                    Text {
                        id: modeLabel
                        anchors.centerIn: parent
                        text: modelData.label
                        font.pixelSize: 10
                        color: parent.active ? theme.background : theme.foreground
                        opacity: parent.active ? 1.0 : 0.85
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: if (content.state) content.state.setMode(modelData.id)
                    }
                }
            }
        }

        Item { width: 88; height: 1 }

        Text {
            text: "Clear all"
            color: theme.foreground
            opacity: 0.85
            font.pixelSize: 10
            anchors.verticalCenter: parent.verticalCenter
            MouseArea {
                anchors.fill: parent
                anchors.margins: -4
                onClicked: if (content.state) content.state.clearAll()
            }
        }
    }

    Rectangle { width: parent.width; height: 1; color: theme.selection }

    Repeater {
        model: content.shownHistory
        delegate: Column {
            id: groupWrap
            required property var modelData
            required property int index
            width: content.width
            spacing: 6

            Text {
                // Group header: first entry of each app's run.
                visible: content.grouped && (groupWrap.index === 0
                    || (content.shownHistory[groupWrap.index - 1].appName || "Notification") !== (groupWrap.modelData.appName || "Notification"))
                topPadding: groupWrap.index === 0 ? 0 : 4
                text: groupWrap.modelData.appName || "Notification"
                color: theme.foreground
                opacity: 0.7
                font.pixelSize: 10
                font.bold: true
            }

            Rectangle {
                id: card
                readonly property var modelData: groupWrap.modelData
                width: content.width
                implicitHeight: cardColumn.implicitHeight + 16
                radius: 6
                color: theme.selection
                transformOrigin: Item.Center
                scale: cardHover.hovered ? 1.05 : 1.0
                z: cardHover.hovered ? 1 : 0
                Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

                HoverHandler { id: cardHover }

                // Right-edge strip: the thin accentBar is the urgency-color
                // indicator, but the clickable/hoverable zone is this wider
                // Item around it -- clicking anywhere in it closes this
                // notification and blocks this app for the rest of the
                // session (NotificationState.blockApp() -- not persisted,
                // resets on restart).
                Item {
                    id: blockZone
                    width: 14
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    anchors.right: parent.right

                    Rectangle {
                        id: accentBar
                        width: 3
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        anchors.right: parent.right
                        color: card.modelData.urgency === NotificationUrgency.Critical ? theme.red
                             : card.modelData.urgency === NotificationUrgency.Low ? theme.darkForeground
                             : theme.accent
                    }

                    MouseArea {
                        id: blockZoneArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            content.state.blockApp(card.modelData.appName)
                            content.state.dismiss(card.modelData)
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
                    anchors.leftMargin: 10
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
                            property bool hasIcon: card.modelData.appIcon && card.modelData.appIcon.length > 0

                            IconImage {
                                id: appIconImg
                                anchors.fill: parent
                                visible: parent.hasIcon && status !== Image.Error
                                source: card.modelData.appIcon || ""
                                implicitSize: 14
                            }
                            Text {
                                anchors.centerIn: parent
                                visible: !parent.hasIcon || appIconImg.status === Image.Error
                                text: "" // fa-bell (generic fallback glyph)
                                font.family: "Font Awesome 7 Free"; font.weight: Font.Black
                                color: theme.foreground
                                opacity: 0.85
                                font.pixelSize: 11
                            }
                        }
                        Text {
                            // Width is whatever's left after the icon, timestamp,
                            // and close button take their natural size -- not a
                            // hardcoded guess at the row's total width. That
                            // guess silently overflowed (pushing timestamp/close
                            // off the visible card) once the row's actual
                            // available width changed, e.g. the right-side block
                            // strip eating into it.
                            text: card.modelData.appName || "Notification"
                            color: theme.foreground
                            opacity: 0.85
                            font.pixelSize: 10
                            elide: Text.ElideRight
                            width: headerRow.width - iconItem.width - timestampText.implicitWidth - closeText.implicitWidth - headerRow.spacing * 3
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        Text {
                            id: timestampText
                            text: {
                                const ageMs = Date.now() - card.modelData.receivedAt
                                const mins = Math.floor(ageMs / 60000)
                                if (mins < 1) return "now"
                                if (mins < 60) return mins + "m"
                                const hrs = Math.floor(mins / 60)
                                if (hrs < 24) return hrs + "h"
                                return Math.floor(hrs / 24) + "d"
                            }
                            color: theme.foreground
                            opacity: 0.85
                            font.pixelSize: 10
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
                                onClicked: content.state.dismiss(card.modelData)
                            }
                        }
                    }

                    Text {
                        text: card.modelData.summary
                        color: theme.foreground
                        font.pixelSize: 12
                        font.bold: true
                        width: parent.width
                        elide: Text.ElideRight
                    }
                    Text {
                        text: card.modelData.body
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
                        source: card.modelData.image || ""
                        visible: source !== ""
                        width: parent.width
                        height: 48
                        fillMode: Image.PreserveAspectCrop
                        clip: true
                    }

                    Row {
                        spacing: 4
                        visible: card.modelData.actions && card.modelData.actions.length > 0
                        Repeater {
                            model: card.modelData.actions || []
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
                                        if (card.modelData.ref) {
                                            const action = card.modelData.ref.actions.find(a => a.identifier === modelData.identifier)
                                            if (action) action.invoke()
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

    Text {
        visible: !content.state || content.state.history.length === 0
        text: "No notifications"
        color: theme.foreground
        opacity: 0.85
        font.pixelSize: 11
    }
}
