import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import "../components"

Item {
    id: root
    property alias theme: content.theme
    // Content can now outgrow MenuPanel's 440px shelf cap once the output/
    // input device pickers are expanded -- clamp our own height to the same
    // budget (440 minus MenuPanel's 28px margin) and let a Flickable + thin
    // thumb (same visual treatment as Bluetooth/NetworkContent's device-list
    // scrollbars) take over instead of the bottom silently getting clipped.
    readonly property int maxViewportHeight: 412
    width: 340
    implicitHeight: Math.min(content.implicitHeight, root.maxViewportHeight)
    height: implicitHeight

    Flickable {
        id: flick
        anchors.fill: parent
        contentWidth: width
        contentHeight: content.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds

    Column {
    id: content
    property var theme: ({ background: "#1a1b26", darkBackground: "#13141c", lighterBackground: "#24283b", foreground: "#a9b1d6", darkForeground: "#565f89", accent: "#7aa2f7", selection: "#292e42", muted: "#414868", red: "#f7768e", orange: "#eb927b", yellow: "#e0af68", green: "#9ece6a", cyan: "#449dab", blue: "#7aa2f7", magenta: "#ad8ee6" })
    width: flick.width
    spacing: 16

    PwObjectTracker {
        objects: [Pipewire.defaultAudioSink, Pipewire.defaultAudioSource].filter(n => n !== null)
    }

    // -- Output/input device pickers -----------------------------------
    // Same feature as settings/sections/SoundContent.qml -- keep in sync,
    // including moveAllStreamsToSink below (picking a new default output
    // only routes *new* streams there; without this, anything already
    // playing -- a browser tab, Spotify -- keeps coming out of the old
    // device until it's explicitly moved).
    property string expandedPicker: "" // "output" | "input" | ""
    property var outputDevices: Pipewire.nodes.values.filter(n => n.audio && n.isSink && !n.isStream)
    property var inputDevices: Pipewire.nodes.values.filter(n => n.audio && !n.isSink && !n.isStream)
    property var appStreams: Pipewire.nodes.values.filter(n => n.audio && n.isStream && n.isSink)
    property string appRouteStatus: ""

    function moveAllStreamsToSink(sinkId) {
        content.appRouteStatus = ""
        const ids = content.appStreams.map(s => s.id)
        if (ids.length === 0) return
        const cmd = ids.map(id => "pw-metadata -n default " + id + " target.node " + sinkId).join(" ; ")
        moveAllStreamsProc.command = ["bash", "-c", cmd]
        moveAllStreamsProc.running = true
    }

    Process {
        id: moveAllStreamsProc
        onExited: function(exitCode) {
            if (exitCode !== 0) content.appRouteStatus = "Failed to move some streams (exit " + exitCode + ")"
        }
    }

    // -- Shortcuts (Discord-style mic-mute/sourdine hotkey) -----------------
    // Same feature as settings/sections/SoundContent.qml -- keep in sync.
    // Output mute has no shortcut, only mic mute (sourdine). State is JSON
    // at shortcutsStateFile (source of truth, shared between both copies)
    // and read live by settings/shell.qml, which is the process that
    // actually executes the bound key via ~/.config/hypr/audio-shortcuts.lua.
    // This section only records the key combo, persists the JSON,
    // regenerates the Lua bind file, and reloads Hyprland.
    readonly property string shortcutsStateFile: "$HOME/.local/state/quickshell/settings-audio-shortcuts.json"
    readonly property var defaultShortcuts: ({ enabled: false, key: "", mode: "toggle", holdAction: "unmute" })
    property var shortcuts: content.defaultShortcuts
    property string shortcutsStatus: ""
    property bool recordingShortcut: false

    FileView {
        id: shortcutsFile
        path: "file://" + Quickshell.env("HOME") + "/.local/state/quickshell/settings-audio-shortcuts.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            try {
                const data = JSON.parse(text())
                content.shortcuts = Object.assign({}, content.defaultShortcuts, data)
            } catch (e) {
                // Missing/corrupt -- keep defaults.
            }
        }
    }

    // Non-alnum keysyms xkbcommon only matches lowercase (see
    // ~/.config/hypr/bindings.lua's SUPER+COMMA gotcha comment) -- single
    // letters/digits and F-keys stay uppercase, matching existing binds
    // like "SUPER + I" and "F9".
    readonly property var specialKeyNames: ({
        32: "space", 44: "comma", 46: "period", 47: "slash",
        45: "minus", 61: "equal", 91: "bracketleft", 93: "bracketright",
        16777235: "up", 16777237: "down", 16777234: "left", 16777236: "right"
    })

    function keyEventToName(event) {
        const key = event.key
        if (key >= Qt.Key_F1 && key <= Qt.Key_F35) return "F" + (key - Qt.Key_F1 + 1)
        if (content.specialKeyNames[key] !== undefined) return content.specialKeyNames[key]
        const t = (event.text || "").trim()
        if (t.length === 1 && /[a-zA-Z0-9]/.test(t)) return t.toUpperCase()
        return ""
    }

    function isModifierKey(key) {
        return key === Qt.Key_Control || key === Qt.Key_Shift
            || key === Qt.Key_Alt || key === Qt.Key_Meta
    }

    function handleRecordKey(event) {
        if (!content.recordingShortcut) return
        if (event.key === Qt.Key_Escape) {
            content.recordingShortcut = false
            content.shortcutsStatus = "Recording cancelled."
            event.accepted = true
            return
        }
        if (content.isModifierKey(event.key)) { event.accepted = true; return }
        const name = content.keyEventToName(event)
        event.accepted = true
        if (name === "") {
            content.shortcutsStatus = "Unsupported key -- try a letter, digit, F-key, or arrow."
            return
        }
        const parts = []
        if (event.modifiers & Qt.MetaModifier) parts.push("SUPER")
        if (event.modifiers & Qt.ControlModifier) parts.push("CTRL")
        if (event.modifiers & Qt.AltModifier) parts.push("ALT")
        if (event.modifiers & Qt.ShiftModifier) parts.push("SHIFT")
        parts.push(name)
        content.setShortcutField("key", parts.join(" + "))
        content.recordingShortcut = false
    }

    function setShortcutField(field, value) {
        const next = Object.assign({}, content.shortcuts)
        next[field] = value
        content.shortcuts = next
        content.persistShortcuts()
    }

    function clearShortcutKey() {
        content.setShortcutField("key", "")
    }

    function persistShortcuts() {
        const body = JSON.stringify(content.shortcuts)
        writeShortcutsProc.command = ["bash", "-c",
            'mkdir -p "$HOME/.local/state/quickshell" && printf "%s" "$1" > "' + content.shortcutsStateFile + '"',
            "bash", body]
        writeShortcutsProc.running = true
    }

    Process {
        id: writeShortcutsProc
        onExited: function(exitCode) {
            if (exitCode !== 0) {
                content.shortcutsStatus = "Write failed (exit " + exitCode + ")"
                return
            }
            content.generateShortcutsLua()
        }
    }

    function generateShortcutsLua() {
        let lines = [
            "-- Managed by Omarchy Settings (Quickshell) -- mic-mute (sourdine)",
            "-- shortcut. Source of truth is the JSON state at",
            "-- ~/.local/state/quickshell/settings-audio-shortcuts.json -- this file is",
            "-- regenerated wholesale from that JSON on every change made in the",
            "-- Settings app's Sound > Shortcuts section (or the bar-shelf's mirrored",
            "-- copy). Hand edits here work but the next UI-driven change overwrites",
            "-- them -- edit the JSON if you want changes to stick.",
            ""
        ]
        const cfg = content.shortcuts
        const label = "Mute microphone (sourdine)"
        if (cfg.enabled && cfg.key) {
            if (cfg.mode === "press") {
                lines.push('o.bind("' + cfg.key + '", "' + label + ' (hold)", \'qs ipc -c settings call settings sourdineShortcut press\')')
                lines.push('o.bind("' + cfg.key + '", "' + label + ' (release)", \'qs ipc -c settings call settings sourdineShortcut release\', { release = true })')
            } else {
                lines.push('o.bind("' + cfg.key + '", "' + label + ' (toggle)", \'qs ipc -c settings call settings sourdineShortcut toggle\')')
            }
        }
        const body = lines.join("\n") + "\n"
        writeShortcutsLuaProc.command = ["bash", "-c",
            'printf "%s" "$1" > "$HOME/.config/hypr/audio-shortcuts.lua"', "bash", body]
        writeShortcutsLuaProc.running = true
    }

    Process {
        id: writeShortcutsLuaProc
        onExited: function(exitCode) {
            if (exitCode !== 0) {
                content.shortcutsStatus = "Write failed (exit " + exitCode + ")"
                return
            }
            shortcutsReloadProc.running = true
        }
    }

    Process {
        id: shortcutsReloadProc
        command: ["hyprctl", "reload"]
        onExited: function(exitCode) {
            content.shortcutsStatus = exitCode === 0 ? "Applied." : "hyprctl reload exited " + exitCode
        }
    }

    Item {
        // Invisible focus sink used only while recording the shortcut --
        // grabs keyboard focus so Keys.onPressed sees the next combo.
        width: 0; height: 0
        focus: content.recordingShortcut
        Keys.onPressed: (event) => content.handleRecordKey(event)
    }

    Column {
        width: parent.width
        spacing: 6
        visible: Pipewire.defaultAudioSink !== null
        Text {
            text: "Output — " + (Pipewire.defaultAudioSink ? Pipewire.defaultAudioSink.description : "")
            color: theme.darkForeground
            font.pixelSize: 11
            elide: Text.ElideRight
            width: parent.width
        }
        Row {
            width: parent.width
            spacing: 10
            Text {
                text: (Pipewire.defaultAudioSink && Pipewire.defaultAudioSink.audio.muted)
                      ? "" : ""
                color: theme.foreground
                font.family: "Font Awesome 7 Free"
                font.weight: Font.Black
                width: 18
                MouseArea {
                    anchors.fill: parent
                    onClicked: Pipewire.defaultAudioSink.audio.muted = !Pipewire.defaultAudioSink.audio.muted
                }
            }
            VolumeSlider {
                width: parent.width - 60
                anchors.verticalCenter: parent.verticalCenter
                fillColor: theme.accent
                trackColor: theme.muted
                value: Pipewire.defaultAudioSink ? Pipewire.defaultAudioSink.audio.volume : 0
                onMoved: (v) => { if (Pipewire.defaultAudioSink) Pipewire.defaultAudioSink.audio.volume = v }
            }
            Text {
                text: Pipewire.defaultAudioSink ? Math.round(Pipewire.defaultAudioSink.audio.volume * 100) + "%" : "--"
                color: theme.foreground
                font.pixelSize: 12
                width: 32
            }
        }
        Rectangle {
            width: 130; height: 22; radius: 6
            color: theme.selection
            Text {
                anchors.centerIn: parent
                text: content.expandedPicker === "output" ? "Hide devices" : "Change output"
                color: theme.foreground
                font.pixelSize: 10
            }
            MouseArea {
                anchors.fill: parent
                onClicked: content.expandedPicker = (content.expandedPicker === "output" ? "" : "output")
            }
        }
        Column {
            width: parent.width
            visible: content.expandedPicker === "output"
            spacing: 1
            topPadding: 2
            Repeater {
                model: content.outputDevices
                delegate: Rectangle {
                    required property var modelData
                    width: parent.width
                    height: 24
                    radius: 4
                    color: (Pipewire.defaultAudioSink && Pipewire.defaultAudioSink.id === modelData.id) ? theme.selection : "transparent"
                    Text {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: 8
                        anchors.right: parent.right
                        anchors.rightMargin: 8
                        elide: Text.ElideRight
                        text: modelData.description || modelData.name
                        color: theme.foreground
                        font.pixelSize: 10
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            Pipewire.preferredDefaultAudioSink = modelData
                            content.moveAllStreamsToSink(modelData.id)
                            content.expandedPicker = ""
                        }
                    }
                }
            }
        }
        Text {
            visible: content.appRouteStatus !== ""
            text: content.appRouteStatus
            color: theme.darkForeground
            font.pixelSize: 10
        }
    }

    Column {
        width: parent.width
        spacing: 6
        visible: Pipewire.defaultAudioSource !== null
        Text {
            text: "Input — " + (Pipewire.defaultAudioSource ? Pipewire.defaultAudioSource.description : "")
            color: theme.darkForeground
            font.pixelSize: 11
            elide: Text.ElideRight
            width: parent.width
        }
        Row {
            width: parent.width
            spacing: 10
            Text {
                text: (Pipewire.defaultAudioSource && Pipewire.defaultAudioSource.audio.muted)
                      ? "" : ""
                color: theme.foreground
                font.family: "Font Awesome 7 Free"
                font.weight: Font.Black
                width: 18
                MouseArea {
                    anchors.fill: parent
                    onClicked: Pipewire.defaultAudioSource.audio.muted = !Pipewire.defaultAudioSource.audio.muted
                }
            }
            VolumeSlider {
                width: parent.width - 60
                anchors.verticalCenter: parent.verticalCenter
                fillColor: theme.accent
                trackColor: theme.muted
                value: Pipewire.defaultAudioSource ? Pipewire.defaultAudioSource.audio.volume : 0
                onMoved: (v) => { if (Pipewire.defaultAudioSource) Pipewire.defaultAudioSource.audio.volume = v }
            }
            Text {
                text: Pipewire.defaultAudioSource ? Math.round(Pipewire.defaultAudioSource.audio.volume * 100) + "%" : "--"
                color: theme.foreground
                font.pixelSize: 12
                width: 32
            }
        }
        Rectangle {
            width: 130; height: 22; radius: 6
            color: theme.selection
            Text {
                anchors.centerIn: parent
                text: content.expandedPicker === "input" ? "Hide devices" : "Change input"
                color: theme.foreground
                font.pixelSize: 10
            }
            MouseArea {
                anchors.fill: parent
                onClicked: content.expandedPicker = (content.expandedPicker === "input" ? "" : "input")
            }
        }
        Column {
            width: parent.width
            visible: content.expandedPicker === "input"
            spacing: 1
            topPadding: 2
            Repeater {
                model: content.inputDevices
                delegate: Rectangle {
                    required property var modelData
                    width: parent.width
                    height: 24
                    radius: 4
                    color: (Pipewire.defaultAudioSource && Pipewire.defaultAudioSource.id === modelData.id) ? theme.selection : "transparent"
                    Text {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.leftMargin: 8
                        anchors.right: parent.right
                        anchors.rightMargin: 8
                        elide: Text.ElideRight
                        text: modelData.description || modelData.name
                        color: theme.foreground
                        font.pixelSize: 10
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            Pipewire.preferredDefaultAudioSource = modelData
                            content.expandedPicker = ""
                        }
                    }
                }
            }
        }
    }

    Rectangle { width: parent.width; height: 1; color: theme.selection }

    // -- QuickSound (soundboard -> virtual mic) ------------------------------
    // Quick-trigger only: same feature as settings/sections/SoundContent.qml,
    // but deliberately lighter here -- hotkey recording and slot assignment
    // are settings-app tasks (see that file's fuller QuickSound section);
    // this bar-shelf popup just needs to play/stop already-assigned slots.
    readonly property string quicksoundctlBin: "/home/anza/Projects/quicksound/target/release/quicksoundctl"
    readonly property string quicksoundGuiBin: "/home/anza/Projects/quicksound/target/release/quicksound-gui"
    readonly property int quicksoundSlotCount: 9
    property var quicksoundClips: []
    property var quicksoundAssignments: ({})
    property string quicksoundStatus: ""

    function refreshQuicksound() {
        quicksoundListProc.running = true
    }

    Process {
        id: quicksoundListProc
        command: [content.quicksoundctlBin, "list", "--json"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text)
                    content.quicksoundClips = parsed[0]
                    content.quicksoundAssignments = parsed[1]
                    content.quicksoundStatus = ""
                } catch (e) {
                    content.quicksoundStatus = "quicksound daemon not reachable"
                }
            }
        }
    }

    Process {
        id: quicksoundPlayProc
        onExited: function(exitCode) {
            if (exitCode !== 0) content.quicksoundStatus = "Play failed (exit " + exitCode + ")"
        }
    }
    function quicksoundPlay(id) {
        quicksoundPlayProc.command = [content.quicksoundctlBin, "play", id]
        quicksoundPlayProc.running = true
    }

    Process { id: quicksoundStopProc; command: [content.quicksoundctlBin, "stop"] }
    Process { id: quicksoundGuiProc; command: [content.quicksoundGuiBin] }

    Component.onCompleted: content.refreshQuicksound()

    Column {
        width: parent.width
        spacing: 10
        Text { text: "QuickSound"; color: theme.foreground; font.pixelSize: 13; font.bold: true }

        Grid {
            width: parent.width
            columns: 3
            columnSpacing: 6
            rowSpacing: 6
            Repeater {
                model: content.quicksoundSlotCount
                delegate: Rectangle {
                    id: slotTile
                    required property int index
                    property string clipId: content.quicksoundAssignments[String(slotTile.index)] || ""
                    property string clipName: {
                        if (!slotTile.clipId) return "(empty)"
                        const found = content.quicksoundClips.find(c => c.id === slotTile.clipId)
                        return found ? found.name : "(missing)"
                    }
                    width: (parent.width - 12) / 3
                    height: 36
                    radius: 6
                    color: theme.selection
                    Text {
                        anchors.centerIn: parent
                        width: parent.width - 8
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideRight
                        color: theme.foreground
                        font.pixelSize: 10
                        text: slotTile.clipName
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: if (slotTile.clipId) content.quicksoundPlay(slotTile.clipId)
                    }
                }
            }
        }

        Row {
            width: parent.width
            spacing: 8
            Rectangle {
                width: 90; height: 22; radius: 6
                color: theme.selection
                Text { anchors.centerIn: parent; text: "Stop all"; color: theme.foreground; font.pixelSize: 10 }
                MouseArea { anchors.fill: parent; onClicked: quicksoundStopProc.running = true }
            }
            Rectangle {
                width: 150; height: 22; radius: 6
                color: theme.selection
                Text { anchors.centerIn: parent; text: "Manage sounds…"; color: theme.foreground; font.pixelSize: 10 }
                MouseArea { anchors.fill: parent; onClicked: quicksoundGuiProc.running = true }
            }
        }
        Text {
            visible: content.quicksoundStatus !== ""
            text: content.quicksoundStatus
            color: theme.darkForeground
            font.pixelSize: 10
        }
    }

    Rectangle { width: parent.width; height: 1; color: theme.selection }

    Column {
        width: parent.width
        spacing: 10
        Text { text: "Shortcuts"; color: theme.foreground; font.pixelSize: 13; font.bold: true }
        Text {
            text: "Discord-style hotkeys. Toggle flips mute on each press; Hold changes it only while the key is held, then restores whatever it was before."
            color: theme.darkForeground
            font.pixelSize: 10
            wrapMode: Text.WordWrap
            width: parent.width
        }

        Column {
            width: parent.width
            spacing: 6

            Row {
                width: parent.width
                spacing: 8
                Text {
                    text: "Mute microphone (sourdine)"
                    color: theme.foreground
                    font.pixelSize: 11
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 42
                }
                Rectangle {
                    width: 34; height: 18; radius: 9
                    anchors.verticalCenter: parent.verticalCenter
                    color: content.shortcuts.enabled ? theme.accent : theme.muted
                    Rectangle {
                        width: 14; height: 14; radius: 7
                        color: theme.background
                        anchors.verticalCenter: parent.verticalCenter
                        x: content.shortcuts.enabled ? parent.width - width - 2 : 2
                        Behavior on x { NumberAnimation { duration: 120 } }
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: content.setShortcutField("enabled", !content.shortcuts.enabled)
                    }
                }
            }

            Row {
                width: parent.width
                spacing: 6

                Rectangle {
                    width: 54; height: 20; radius: 6
                    color: content.shortcuts.mode === "toggle" ? theme.accent : theme.selection
                    Text {
                        anchors.centerIn: parent
                        text: "Toggle"
                        font.pixelSize: 9
                        color: content.shortcuts.mode === "toggle" ? theme.background : theme.foreground
                    }
                    MouseArea { anchors.fill: parent; onClicked: content.setShortcutField("mode", "toggle") }
                }
                Rectangle {
                    width: 46; height: 20; radius: 6
                    color: content.shortcuts.mode === "press" ? theme.accent : theme.selection
                    Text {
                        anchors.centerIn: parent
                        text: "Hold"
                        font.pixelSize: 9
                        color: content.shortcuts.mode === "press" ? theme.background : theme.foreground
                    }
                    MouseArea { anchors.fill: parent; onClicked: content.setShortcutField("mode", "press") }
                }

                Text {
                    visible: content.shortcuts.mode === "press"
                    text: "While held:"
                    color: theme.darkForeground
                    font.pixelSize: 9
                    anchors.verticalCenter: parent.verticalCenter
                    leftPadding: 6
                }
                Rectangle {
                    visible: content.shortcuts.mode === "press"
                    width: 46; height: 20; radius: 6
                    color: content.shortcuts.holdAction === "mute" ? theme.accent : theme.selection
                    Text {
                        anchors.centerIn: parent
                        text: "Mute"
                        font.pixelSize: 9
                        color: content.shortcuts.holdAction === "mute" ? theme.background : theme.foreground
                    }
                    MouseArea { anchors.fill: parent; onClicked: content.setShortcutField("holdAction", "mute") }
                }
                Rectangle {
                    visible: content.shortcuts.mode === "press"
                    width: 58; height: 20; radius: 6
                    color: content.shortcuts.holdAction === "unmute" ? theme.accent : theme.selection
                    Text {
                        anchors.centerIn: parent
                        text: "Unmute"
                        font.pixelSize: 9
                        color: content.shortcuts.holdAction === "unmute" ? theme.background : theme.foreground
                    }
                    MouseArea { anchors.fill: parent; onClicked: content.setShortcutField("holdAction", "unmute") }
                }
            }

            Row {
                width: parent.width
                spacing: 6
                Rectangle {
                    width: 150; height: 22; radius: 6
                    color: content.recordingShortcut ? theme.accent : theme.selection
                    border.width: content.recordingShortcut ? 1 : 0
                    border.color: theme.foreground
                    Text {
                        anchors.centerIn: parent
                        text: content.recordingShortcut ? "Press a key… (Esc to cancel)"
                            : (content.shortcuts.key ? content.shortcuts.key : "Not set")
                        color: content.recordingShortcut ? theme.background : theme.foreground
                        font.pixelSize: 10
                        elide: Text.ElideRight
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            content.recordingShortcut = !content.recordingShortcut
                            content.shortcutsStatus = ""
                        }
                    }
                }
                Text {
                    visible: content.shortcuts.key !== ""
                    text: "×"
                    color: theme.darkForeground
                    font.pixelSize: 13
                    anchors.verticalCenter: parent.verticalCenter
                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -4
                        onClicked: content.clearShortcutKey()
                    }
                }
            }
        }

        Text {
            visible: content.shortcutsStatus !== ""
            text: content.shortcutsStatus
            color: theme.darkForeground
            font.pixelSize: 10
        }
    }
    }
    }

    Rectangle {
        visible: flick.contentHeight > flick.height + 1
        width: 3
        radius: 1.5
        color: content.theme.darkForeground
        opacity: 0.6
        anchors.top: flick.top
        anchors.right: flick.right
        anchors.rightMargin: 2
        readonly property real maxContentY: Math.max(1, flick.contentHeight - flick.height)
        height: Math.max(20, (flick.height / flick.contentHeight) * flick.height)
        y: (flick.contentY / maxContentY) * (flick.height - height)
    }
}
