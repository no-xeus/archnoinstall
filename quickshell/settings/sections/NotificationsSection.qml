import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import "workspaces"
import "notifications"

// Settings > Notifications. This process (qs -c settings) cannot own a
// second NotificationServer -- that would fight qs -c panels for
// org.freedesktop.Notifications -- so everything here is either:
//   - the display mode, owned by panels: read from notifications-status.json,
//     changed through `qs ipc -c panels call notifications setMode|clearAll`.
//     Master off = "muted", Notification banners off = "minimal" (same three
//     modes the waybar bell toggles, so the two never disagree), or
//   - notifications-prefs.json, written ONLY by this page (instantly, no
//     Save step) and watched by ../panels/panels/NotificationState.qml,
//     which enforces DND / schedule / fullscreen quieting, per-app
//     priority/banner/sound/mute, the DND bypass list, history length,
//     grouping, sound and toast routing (NotificationToast.qml).
// The app table lists apps that have notified (`apps` in the status file,
// kept by panels).
Column {
    id: page
    property var theme: ({ background: "#1a1b26", darkBackground: "#13141c", lighterBackground: "#24283b", foreground: "#a9b1d6", darkForeground: "#565f89", accent: "#7aa2f7", selection: "#292e42", muted: "#414868", red: "#f7768e", orange: "#eb927b", yellow: "#e0af68", green: "#9ece6a", cyan: "#449dab", blue: "#7aa2f7", magenta: "#ad8ee6" })
    spacing: 14

    readonly property bool compact: width < 1100
    readonly property string stateDir: Quickshell.env("HOME") + "/.local/state/quickshell"

    // ---- panels-owned status ---------------------------------------------
    property string mode: "display"
    property int unread: 0
    property var apps: []   // [{ name, icon, last }], most recent first

    FileView {
        path: "file://" + page.stateDir + "/notifications-status.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            try {
                const data = JSON.parse(text())
                if (data.mode) page.mode = data.mode
                if (typeof data.unread === "number") page.unread = data.unread
                page.apps = data.apps || []
            } catch (e) {
                // Missing/corrupt -- keep defaults.
            }
        }
    }

    function setMode(m) {
        page.mode = m // optimistic; the status file confirms a moment later
        Quickshell.execDetached(["qs", "ipc", "-c", "panels", "call", "notifications", "setMode", m])
    }
    function clearAll() {
        Quickshell.execDetached(["qs", "ipc", "-c", "panels", "call", "notifications", "clearAll"])
    }

    // ---- page-owned prefs --------------------------------------------------
    // Same defaults as NotificationState.qml's defaultPrefs.
    function defaults() {
        return {
            v: 1,
            dnd: { on: false, until: 0, choice: "off" },
            schedule: { on: false, from: "22:00", to: "07:00" },
            quietFullscreen: false,
            sound: false,
            soundFile: "",
            grouping: "off",
            historyDays: 0,
            routing: "all",
            routingDisplay: "",
            apps: {},
            bypassDnd: []
        }
    }
    function normalized(data) {
        const d = page.defaults()
        const p = Object.assign(d, data || {})
        p.dnd = Object.assign(page.defaults().dnd, (data && data.dnd) || {})
        p.schedule = Object.assign(page.defaults().schedule, (data && data.schedule) || {})
        p.apps = (data && data.apps) || {}
        p.bypassDnd = (data && data.bypassDnd) || []
        return p
    }
    property var prefs: normalized(null)

    FileView {
        id: prefsFile
        path: "file://" + page.stateDir + "/notifications-prefs.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            try { page.prefs = page.normalized(JSON.parse(text())) } catch (e) { page.prefs = page.normalized(null) }
        }
    }

    // Every control goes through here: shallow-merges `patch`, drops a DND
    // whose `until` already passed, writes the file right away.
    function save(patch) {
        const next = Object.assign({}, page.prefs, patch)
        if (next.dnd.on && next.dnd.until && next.dnd.until <= Date.now())
            next.dnd = { on: false, until: 0, choice: next.dnd.choice }
        page.prefs = next
        prefsFile.setText(JSON.stringify(next, null, 2))
    }

    function appPrefs(name) {
        return page.prefs.apps[name] || {}
    }
    function setAppPref(name, key, val) {
        const apps = Object.assign({}, page.prefs.apps)
        const entry = Object.assign({}, apps[name] || {})
        entry[key] = val
        // Keep entries minimal: drop keys back at their default.
        if (entry.priority === "normal") delete entry.priority
        for (const k of ["banner", "sound"]) if (entry[k] === true) delete entry[k]
        if (entry.muted === false) delete entry.muted
        if (Object.keys(entry).length === 0) delete apps[name]
        else apps[name] = entry
        page.save({ apps: apps })
    }
    function bypasses(name) {
        return page.prefs.bypassDnd.indexOf(name) !== -1
    }
    function setBypass(name, on) {
        const list = page.prefs.bypassDnd.filter(n => n !== name)
        if (on) list.push(name)
        page.save({ bypassDnd: list })
    }

    // ---- DND ---------------------------------------------------------------
    // Ticks so an expiring DND flips to "Off" on screen without a reload.
    property double now: Date.now()
    Timer { interval: 15000; running: true; repeat: true; onTriggered: page.now = Date.now() }

    readonly property bool dndActive: prefs.dnd.on && (!prefs.dnd.until || prefs.dnd.until > now)

    function pad2(n) { return (n < 10 ? "0" : "") + n }
    function hhmm(ms) { const d = new Date(ms); return page.pad2(d.getHours()) + ":" + page.pad2(d.getMinutes()) }
    // Next wall-clock occurrence of "HH:MM" after now.
    function nextAt(hm) {
        const m = /^(\d{1,2}):(\d{2})$/.exec(hm || "")
        if (!m) return 0
        const d = new Date()
        d.setHours(parseInt(m[1]), parseInt(m[2]), 0, 0)
        if (d.getTime() <= Date.now()) d.setDate(d.getDate() + 1)
        return d.getTime()
    }
    readonly property var dndChoices: [
        { value: "off", label: "Until turned off" },
        { value: "1h", label: "For 1 hour" },
        { value: "3h", label: "For 3 hours" },
        { value: "morning", label: "Until 07:00" },
        { value: "schedule", label: "Until end of quiet hours (" + prefs.schedule.to + ")" }
    ]
    function untilFor(choice) {
        if (choice === "1h") return Date.now() + 3600000
        if (choice === "3h") return Date.now() + 3 * 3600000
        if (choice === "morning") return page.nextAt("07:00")
        if (choice === "schedule") return page.nextAt(page.prefs.schedule.to)
        return 0
    }
    function setDnd(on, choice) {
        const c = choice || page.prefs.dnd.choice || "off"
        page.save({ dnd: { on: on, until: on ? page.untilFor(c) : 0, choice: c } })
    }

    // ---- sound file picker (zenity, same as UserSection's avatar) ----------
    Process {
        id: soundPickProc
        command: ["zenity", "--file-selection", "--title=Choose notification sound",
            "--file-filter=Sounds | *.oga *.ogg *.wav *.flac *.mp3 *.opus"]
        stdout: StdioCollector {
            onStreamFinished: {
                const path = text.trim()
                if (path.length > 0) page.save({ soundFile: path, sound: true })
            }
        }
    }
    function testSound() {
        if (page.prefs.soundFile) Quickshell.execDetached(["pw-play", page.prefs.soundFile])
    }
    function baseName(p) { return (p || "").split("/").pop() }

    // ---- reset (two-click arm, like Bluetooth's Forget) ---------------------
    property bool resetArmed: false
    Timer { id: resetDisarm; interval: 3000; onTriggered: page.resetArmed = false }
    function reset() {
        if (!page.resetArmed) { page.resetArmed = true; resetDisarm.restart(); return }
        page.resetArmed = false
        page.save(page.defaults())
        page.setMode("display")
    }

    // =======================================================================
    // Header
    Item {
        width: parent.width
        height: 56
        Rectangle {
            id: headIcon
            width: 52; height: 52; radius: 26
            anchors.verticalCenter: parent.verticalCenter
            color: page.theme.selection
            Text {
                anchors.centerIn: parent
                text: "\uf0f3" // bell
                font.family: "Font Awesome 7 Free"; font.weight: Font.Black
                font.pixelSize: 22
                color: page.theme.accent
            }
        }
        Column {
            anchors.left: headIcon.right; anchors.leftMargin: 16
            anchors.verticalCenter: parent.verticalCenter
            spacing: 3
            Text { text: "Notifications"; color: page.theme.foreground; font.pixelSize: 22; font.weight: Font.DemiBold }
            Text { text: "Control how and when your apps get your attention."; color: page.theme.darkForeground; font.pixelSize: 12 }
        }
    }

    // Master + DND
    Grid {
        width: parent.width
        columns: page.compact ? 1 : 2
        columnSpacing: 14
        rowSpacing: 14
        readonly property real cellW: page.compact ? width : (width - columnSpacing) / 2

        Card {
            theme: page.theme
            width: parent.cellW
            height: page.compact ? implicitHeight : Math.max(implicitHeight, dndCard.implicitHeight)
            SettingRow {
                width: parent.width
                theme: page.theme
                icon: "\uf0f3" // bell
                title: "Notifications"
                subtitle: page.mode === "muted"
                    ? "Off: everything is logged silently, no banners, no bell flicker."
                    : "Allow apps to show notifications, banners and sounds."
                divider: false
                Toggle {
                    theme: page.theme
                    checked: page.mode !== "muted"
                    onToggled: on => page.setMode(on ? "display" : "muted")
                }
            }
            Item {
                width: parent.width
                height: 26
                Text {
                    anchors.left: parent.left; anchors.leftMargin: 46
                    anchors.verticalCenter: parent.verticalCenter
                    text: page.unread > 0 ? page.unread + " unread" : "No unread notifications"
                    color: page.theme.darkForeground
                    font.pixelSize: 11
                }
                SmallButton {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    theme: page.theme
                    label: "Clear all"
                    tip: "Empty the notification history"
                    onClicked: page.clearAll()
                }
            }
        }

        Card {
            id: dndCard
            theme: page.theme
            width: parent.cellW
            SettingRow {
                width: parent.width
                theme: page.theme
                icon: "\uf186" // moon
                title: "Focus / Do Not Disturb"
                subtitle: "Hold back banners and sounds; the bell still flickers. Critical, high-priority and allowed apps get through."
                divider: false
                Toggle {
                    theme: page.theme
                    checked: page.dndActive
                    onToggled: on => page.setDnd(on)
                }
            }
            Row {
                width: parent.width
                spacing: 8
                Rectangle {
                    width: parent.width - dndDrop.width - parent.spacing
                    height: 30; radius: 7
                    color: page.theme.background
                    border.width: 1
                    border.color: page.theme.selection
                    Row {
                        anchors.left: parent.left; anchors.leftMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 8
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "\uf017" // clock
                            font.family: "Font Awesome 7 Free"; font.weight: Font.Black
                            font.pixelSize: 11
                            color: page.dndActive ? page.theme.accent : page.theme.darkForeground
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: !page.dndActive ? "Off"
                                : page.prefs.dnd.until ? "On until " + page.hhmm(page.prefs.dnd.until)
                                : "On"
                            color: page.theme.foreground
                            font.pixelSize: 12
                        }
                    }
                }
                Dropdown {
                    id: dndDrop
                    theme: page.theme
                    width: Math.min(230, parent.width * 0.55)
                    options: page.prefs.schedule.on ? page.dndChoices : page.dndChoices.filter(c => c.value !== "schedule")
                    value: page.prefs.dnd.choice || "off"
                    // Picking a duration while DND is off also turns it on.
                    onPicked: v => page.setDnd(true, v)
                }
            }
        }
    }

    // Automatic quieting
    Card {
        theme: page.theme
        width: parent.width
        SettingRow {
            width: parent.width
            theme: page.theme
            icon: "\uf1f6" // bell-slash
            title: "Automatic quieting"
            subtitle: "Hold back banners and sounds in these situations (same rules as Do Not Disturb)."
            divider: false
        }
        Grid {
            id: quietGrid
            width: parent.width
            columns: page.compact ? 1 : 2
            columnSpacing: 10
            rowSpacing: 10
            readonly property real cellW: (width - columnSpacing * (columns - 1)) / columns

            Chip {
                theme: page.theme
                width: quietGrid.cellW
                icon: "\uf017" // clock
                title: "Scheduled times"
                caption: "Every day " + page.prefs.schedule.from + " – " + page.prefs.schedule.to
                selected: page.prefs.schedule.on
                clickable: false
                Toggle {
                    theme: page.theme
                    checked: page.prefs.schedule.on
                    onToggled: on => page.save({ schedule: Object.assign({}, page.prefs.schedule, { on: on }) })
                }
            }
            Chip {
                theme: page.theme
                width: quietGrid.cellW
                icon: "\uf065" // expand
                title: "Fullscreen"
                caption: "While the focused screen shows a fullscreen window (games, video)."
                selected: page.prefs.quietFullscreen
                clickable: false
                Toggle {
                    theme: page.theme
                    checked: page.prefs.quietFullscreen
                    onToggled: on => page.save({ quietFullscreen: on })
                }
            }
        }
        // Schedule editor (only while the schedule is on).
        Row {
            visible: page.prefs.schedule.on
            spacing: 10
            Text { anchors.verticalCenter: parent.verticalCenter; text: "Quiet from"; color: page.theme.darkForeground; font.pixelSize: 12 }
            Repeater {
                model: ["from", "to"]
                delegate: Row {
                    required property string modelData
                    required property int index
                    spacing: 10
                    Text {
                        visible: index === 1
                        anchors.verticalCenter: parent.verticalCenter
                        text: "to"; color: page.theme.darkForeground; font.pixelSize: 12
                    }
                    Rectangle {
                        width: 70; height: 30; radius: 7
                        color: page.theme.background
                        border.width: 1
                        border.color: timeInput.activeFocus ? (timeInput.acceptableInput ? page.theme.accent : page.theme.red) : page.theme.selection
                        TextInput {
                            id: timeInput
                            anchors.fill: parent
                            horizontalAlignment: TextInput.AlignHCenter
                            verticalAlignment: TextInput.AlignVCenter
                            color: page.theme.foreground
                            font.pixelSize: 12
                            selectByMouse: true
                            validator: RegularExpressionValidator { regularExpression: /^([01]?\d|2[0-3]):[0-5]\d$/ }
                            text: page.prefs.schedule[modelData]
                            // Commit on Enter / focus loss; an invalid entry snaps back.
                            function commit() {
                                if (!acceptableInput) { text = page.prefs.schedule[modelData]; return }
                                const parts = text.split(":")
                                const v = page.pad2(parseInt(parts[0])) + ":" + parts[1]
                                if (v === page.prefs.schedule[modelData]) return
                                const sc = Object.assign({}, page.prefs.schedule)
                                sc[modelData] = v
                                page.save({ schedule: sc })
                            }
                            onEditingFinished: commit()
                            onActiveFocusChanged: if (!activeFocus) commit()
                        }
                    }
                }
            }
        }
    }

    // Behavior + Routing | Applications
    Grid {
        id: mainGrid
        width: parent.width
        columns: page.compact ? 1 : 2
        columnSpacing: 14
        rowSpacing: 14
        readonly property real leftW: page.compact ? width : Math.floor((width - columnSpacing) * 0.47)
        readonly property real rightW: page.compact ? width : width - columnSpacing - leftW

        Column {
            width: mainGrid.leftW
            spacing: 14

            Card {
                theme: page.theme
                width: parent.width
                spacing: 0
                SettingRow {
                    width: parent.width
                    theme: page.theme
                    icon: "\uf013" // gear
                    title: "Behavior"
                    subtitle: "How notifications appear and behave."
                }
                SettingRow {
                    width: parent.width
                    theme: page.theme
                    iconBox: 28
                    icon: "\uf2d0" // window-maximize
                    title: "Notification banners"
                    subtitle: page.mode === "minimal"
                        ? "Off: only the bell flickers (Minimal mode)."
                        : "Show a popup at the top right of the screen."
                    Toggle {
                        theme: page.theme
                        active: page.mode !== "muted"
                        checked: page.mode === "display"
                        onToggled: on => page.setMode(on ? "display" : "minimal")
                    }
                }
                SettingRow {
                    width: parent.width
                    theme: page.theme
                    iconBox: 28
                    icon: "\uf028" // volume-high
                    title: "Sound"
                    subtitle: page.prefs.soundFile
                        ? "Plays " + page.baseName(page.prefs.soundFile) + " with each banner."
                        : "No sound file chosen yet (none are installed) -- pick one to hear anything."
                    SmallButton {
                        anchors.verticalCenter: parent.verticalCenter
                        theme: page.theme
                        label: "▶"
                        tip: "Play it"
                        active: page.prefs.soundFile !== ""
                        onClicked: page.testSound()
                    }
                    SmallButton {
                        anchors.verticalCenter: parent.verticalCenter
                        theme: page.theme
                        label: "Choose…"
                        onClicked: soundPickProc.running = true
                    }
                    Toggle {
                        anchors.verticalCenter: parent.verticalCenter
                        theme: page.theme
                        active: page.prefs.soundFile !== ""
                        checked: page.prefs.sound && page.prefs.soundFile !== ""
                        onToggled: on => page.save({ sound: on })
                    }
                }
                SettingRow {
                    width: parent.width
                    theme: page.theme
                    iconBox: 28
                    icon: "\uf5fd" // layer-group
                    title: "Grouping"
                    subtitle: "How the bell's history list is ordered."
                    Dropdown {
                        theme: page.theme
                        width: 150
                        options: [{ value: "app", label: "By app" }, { value: "off", label: "Newest first" }]
                        value: page.prefs.grouping
                        onPicked: v => page.save({ grouping: v })
                    }
                }
                SettingRow {
                    width: parent.width
                    theme: page.theme
                    iconBox: 28
                    icon: "\uf1da" // clock-rotate-left
                    title: "Notification history"
                    subtitle: "How long notifications stay in the list (50 at most)."
                    divider: false
                    Dropdown {
                        theme: page.theme
                        width: 150
                        options: [
                            { value: 1, label: "1 day" },
                            { value: 7, label: "7 days" },
                            { value: 30, label: "30 days" },
                            { value: 0, label: "Latest 50" }
                        ]
                        value: page.prefs.historyDays
                        onPicked: v => page.save({ historyDays: v })
                    }
                }
            }

            Card {
                theme: page.theme
                width: parent.width
                SettingRow {
                    width: parent.width
                    theme: page.theme
                    icon: "\uf4d7" // route
                    title: "Routing"
                    subtitle: "Which screen shows the banners."
                    divider: false
                }
                Grid {
                    id: routeGrid
                    width: parent.width
                    columns: width > 560 ? 4 : 2
                    columnSpacing: 8
                    rowSpacing: 8
                    readonly property real cellW: (width - columnSpacing * (columns - 1)) / columns
                    Repeater {
                        model: [
                            { value: "all", icon: "\uf009", title: "All displays", caption: "Every screen." },
                            { value: "focused", icon: "\uf390", title: "Focused display", caption: "The screen you're on." },
                            { value: "display", icon: "\uf108", title: "Specific display", caption: "Always one screen." },
                            { value: "follow", icon: "\uf05b", title: "Follow app", caption: "The sender's window screen." }
                        ]
                        delegate: Chip {
                            required property var modelData
                            theme: page.theme
                            width: routeGrid.cellW
                            height: Math.max(implicitHeight, routeGrid.maxH)
                            icon: modelData.icon
                            title: modelData.title
                            caption: modelData.caption
                            selected: page.prefs.routing === modelData.value
                            onClicked: {
                                const patch = { routing: modelData.value }
                                if (modelData.value === "display" && !page.prefs.routingDisplay && Quickshell.screens.length > 0)
                                    patch.routingDisplay = Quickshell.screens[0].name
                                page.save(patch)
                            }
                        }
                    }
                    // Equal-height tiles regardless of caption wrapping.
                    property real maxH: 0
                    onWidthChanged: Qt.callLater(fitHeights)
                    Component.onCompleted: Qt.callLater(fitHeights)
                    function fitHeights() {
                        let h = 0
                        for (let i = 0; i < children.length; i++)
                            if (children[i].implicitHeight) h = Math.max(h, children[i].implicitHeight)
                        maxH = h
                    }
                }
                Row {
                    visible: page.prefs.routing === "display"
                    spacing: 10
                    Text { anchors.verticalCenter: parent.verticalCenter; text: "Display"; color: page.theme.darkForeground; font.pixelSize: 12 }
                    Dropdown {
                        theme: page.theme
                        width: 200
                        options: Quickshell.screens.map(s => ({ value: s.name, label: s.name + (s.model ? "  ·  " + s.model : "") }))
                        value: page.prefs.routingDisplay
                        onPicked: v => page.save({ routingDisplay: v })
                    }
                }
            }
        }

        Card {
            theme: page.theme
            width: mainGrid.rightW
            spacing: 0
            SettingRow {
                width: parent.width
                theme: page.theme
                icon: "\uf009" // grid
                title: "Applications"
                subtitle: "Per-app behavior. Lists every app that has sent a notification."
                divider: false
                Rectangle {
                    width: Math.min(220, page.compact ? 160 : 220); height: 30; radius: 7
                    color: page.theme.background
                    border.width: 1
                    border.color: searchInput.activeFocus ? page.theme.accent : page.theme.selection
                    Text {
                        id: searchGlyph
                        x: 10; anchors.verticalCenter: parent.verticalCenter
                        text: "\uf002" // magnifying-glass
                        font.family: "Font Awesome 7 Free"; font.weight: Font.Black
                        font.pixelSize: 11
                        color: page.theme.darkForeground
                    }
                    TextInput {
                        id: searchInput
                        anchors.left: searchGlyph.right; anchors.leftMargin: 8
                        anchors.right: parent.right; anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        color: page.theme.foreground
                        font.pixelSize: 12
                        clip: true
                        Text {
                            visible: !parent.text && !parent.activeFocus
                            text: "Search apps…"
                            color: page.theme.darkForeground
                            font.pixelSize: 12
                        }
                    }
                }
            }

            // Column header
            Item {
                id: appHeader
                width: parent.width
                height: 34
                readonly property real colW: page.compact ? 46 : 58
                readonly property var cols: [
                    { icon: "\uf0f3", tip: "Allowed -- off = logged silently, no bell flicker" },
                    { icon: "\uf2d0", tip: "Banners -- off = bell flicker only" },
                    { icon: "\uf028", tip: "Sound with its banners" },
                    { icon: "\uf186", tip: "Gets through Do Not Disturb / quiet hours / fullscreen" }
                ]
                Text { anchors.verticalCenter: parent.verticalCenter; x: 4; text: "App"; color: page.theme.darkForeground; font.pixelSize: 11 }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    x: parent.width - appHeader.colW * 4 - 96
                    text: "Priority"; color: page.theme.darkForeground; font.pixelSize: 11
                }
                Row {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    Repeater {
                        model: appHeader.cols
                        delegate: Item {
                            required property var modelData
                            width: appHeader.colW; height: 20
                            Text {
                                anchors.centerIn: parent
                                text: modelData.icon
                                font.family: "Font Awesome 7 Free"; font.weight: Font.Black
                                font.pixelSize: 12
                                color: colTip.containsMouse ? page.theme.accent : page.theme.darkForeground
                            }
                            MouseArea { id: colTip; anchors.fill: parent; hoverEnabled: true }
                            Rectangle {
                                visible: colTip.containsMouse
                                parent: page.Window.contentItem
                                z: 100
                                readonly property point at: visible ? colTip.mapToItem(parent, 0, colTip.height + 6) : Qt.point(0, 0)
                                x: Math.max(8, Math.min(at.x - width / 2 + colTip.width / 2, (parent ? parent.width : 0) - width - 8))
                                y: at.y
                                width: tipText.implicitWidth + 16; height: 24; radius: 5
                                color: page.theme.background
                                border.width: 1; border.color: page.theme.selection
                                Text { id: tipText; anchors.centerIn: parent; text: modelData.tip; color: page.theme.foreground; font.pixelSize: 11 }
                            }
                        }
                    }
                }
                Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: page.theme.selection }
            }

            Repeater {
                model: page.apps.filter(a => !searchInput.text || a.name.toLowerCase().indexOf(searchInput.text.toLowerCase()) !== -1)
                delegate: Item {
                    id: appRow
                    required property var modelData
                    readonly property var ap: page.appPrefs(modelData.name)
                    readonly property bool allowed: ap.muted !== true
                    readonly property string prio: ap.priority || "normal"
                    width: parent.width
                    height: 50

                    Item {
                        id: appIcon
                        width: 28; height: 28
                        x: 4
                        anchors.verticalCenter: parent.verticalCenter
                        readonly property string src: {
                            const i = appRow.modelData.icon || ""
                            if (i.startsWith("file://") || i.startsWith("image://")) return i
                            if (i.startsWith("/")) return "file://" + i
                            const n = appRow.modelData.name.toLowerCase()
                            return Quickshell.hasThemeIcon(n) ? Quickshell.iconPath(n) : ""
                        }
                        IconImage {
                            id: appIconImg
                            anchors.fill: parent
                            source: appIcon.src
                            visible: appIcon.src !== "" && status !== Image.Error
                            implicitSize: 28
                        }
                        Rectangle {
                            anchors.fill: parent
                            radius: 14
                            visible: !appIconImg.visible
                            color: page.theme.selection
                            Text {
                                anchors.centerIn: parent
                                text: (appRow.modelData.name || "?").charAt(0).toUpperCase()
                                color: page.theme.foreground
                                font.pixelSize: 13
                                font.bold: true
                            }
                        }
                    }
                    Text {
                        anchors.left: appIcon.right; anchors.leftMargin: 12
                        anchors.right: prioPill.left; anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        text: appRow.modelData.name
                        color: page.theme.foreground
                        opacity: appRow.allowed ? 1 : 0.5
                        font.pixelSize: 12
                        elide: Text.ElideRight
                    }
                    // Priority: click cycles High -> Normal -> Low.
                    Rectangle {
                        id: prioPill
                        x: parent.width - appHeader.colW * 4 - 96
                        anchors.verticalCenter: parent.verticalCenter
                        width: 64; height: 24; radius: 6
                        readonly property color tone: appRow.prio === "high" ? page.theme.green
                            : appRow.prio === "low" ? page.theme.magenta : page.theme.darkForeground
                        color: Qt.rgba(tone.r, tone.g, tone.b, 0.16)
                        border.width: 1
                        border.color: Qt.rgba(tone.r, tone.g, tone.b, 0.45)
                        Text {
                            anchors.centerIn: parent
                            text: appRow.prio.charAt(0).toUpperCase() + appRow.prio.slice(1)
                            color: appRow.prio === "normal" ? page.theme.foreground : prioPill.tone
                            font.pixelSize: 11
                        }
                        MouseArea {
                            id: prioArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: page.setAppPref(appRow.modelData.name, "priority",
                                appRow.prio === "high" ? "normal" : appRow.prio === "normal" ? "low" : "high")
                        }
                        Rectangle {
                            visible: prioArea.containsMouse
                            parent: page.Window.contentItem
                            z: 100
                            readonly property point at: visible ? prioPill.mapToItem(parent, 0, prioPill.height + 6) : Qt.point(0, 0)
                            x: at.x; y: at.y
                            width: prioTip.implicitWidth + 16; height: 24; radius: 5
                            color: page.theme.background
                            border.width: 1; border.color: page.theme.selection
                            Text {
                                id: prioTip
                                anchors.centerIn: parent
                                text: "High: gets through DND · Low: logged only, no banner · click to change"
                                color: page.theme.foreground; font.pixelSize: 11
                            }
                        }
                    }
                    Row {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        Item {
                            width: appHeader.colW; height: 22
                            Toggle {
                                anchors.centerIn: parent
                                theme: page.theme
                                checked: appRow.allowed
                                onToggled: on => page.setAppPref(appRow.modelData.name, "muted", !on)
                            }
                        }
                        Item {
                            width: appHeader.colW; height: 22
                            Toggle {
                                anchors.centerIn: parent
                                theme: page.theme
                                active: appRow.allowed && appRow.prio !== "low"
                                checked: appRow.ap.banner !== false
                                onToggled: on => page.setAppPref(appRow.modelData.name, "banner", on)
                            }
                        }
                        Item {
                            width: appHeader.colW; height: 22
                            Toggle {
                                anchors.centerIn: parent
                                theme: page.theme
                                active: appRow.allowed && appRow.prio !== "low" && page.prefs.sound
                                checked: appRow.ap.sound !== false
                                onToggled: on => page.setAppPref(appRow.modelData.name, "sound", on)
                            }
                        }
                        Item {
                            width: appHeader.colW; height: 22
                            Toggle {
                                anchors.centerIn: parent
                                theme: page.theme
                                active: appRow.allowed && appRow.prio === "normal"
                                // High priority always gets through.
                                checked: appRow.prio === "high" || page.bypasses(appRow.modelData.name)
                                onToggled: on => page.setBypass(appRow.modelData.name, on)
                            }
                        }
                    }
                    Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: page.theme.selection }
                }
            }

            Text {
                visible: page.apps.length === 0
                width: parent.width
                topPadding: 16; bottomPadding: 8
                horizontalAlignment: Text.AlignHCenter
                text: "No app has sent a notification yet."
                color: page.theme.darkForeground
                font.pixelSize: 12
            }

            SettingRow {
                width: parent.width
                theme: page.theme
                iconBox: 28
                icon: "\uf005" // star
                title: "Priority apps and Do Not Disturb"
                subtitle: "High priority apps and apps with the moon column on still show banners during Do Not Disturb, quiet hours and fullscreen. Critical notifications always do."
                divider: false
            }
        }
    }

    // Footer
    Item {
        width: parent.width
        height: 40
        Rectangle {
            width: resetRow.implicitWidth + 28; height: 36; radius: 8
            color: resetArea.containsMouse ? page.theme.selection : page.theme.darkBackground
            border.width: 1
            border.color: page.resetArmed ? page.theme.red : page.theme.selection
            Row {
                id: resetRow
                anchors.centerIn: parent
                spacing: 10
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "\uf2ea" // rotate-left
                    font.family: "Font Awesome 7 Free"; font.weight: Font.Black
                    font.pixelSize: 12
                    color: page.resetArmed ? page.theme.red : page.theme.foreground
                }
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: page.resetArmed ? "Click again to reset everything" : "Reset notification settings"
                    color: page.resetArmed ? page.theme.red : page.theme.foreground
                    font.pixelSize: 12
                }
            }
            MouseArea {
                id: resetArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: page.reset()
            }
        }
    }
}
