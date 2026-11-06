import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import "../components"

Column {
    id: content
    property var theme: ({ background: "#1a1b26", darkBackground: "#13141c", lighterBackground: "#24283b", foreground: "#a9b1d6", darkForeground: "#565f89", accent: "#7aa2f7", selection: "#292e42", muted: "#414868", red: "#f7768e", orange: "#eb927b", yellow: "#e0af68", green: "#9ece6a", cyan: "#449dab", blue: "#7aa2f7", magenta: "#ad8ee6" })
    width: 340
    spacing: 16

    property string expandedPicker: "" // "output" | "input" | ""
    // ShellRoot (settings/shell.qml), which owns "Listen to input" so the
    // loopback survives this section being unloaded on a tab switch.
    property var shell: null
    readonly property bool listenToInput: shell ? shell.listenToInput : false
    property bool voiceIsolationEnabled: false
    property bool voiceIsolationBusy: false
    property string voiceIsolationStatus: ""
    property string voiceIsolationModuleId: ""
    readonly property string voiceIsolationMarker: "source_name=omarchy_voice_isolation_source"

    readonly property string soundctlBin: "/home/anza/Projects/soundctl/soundctl"
    property bool outputSurroundEnabled: false
    property bool outputSurroundBusy: false
    property int outputSurroundGainPct: 5
    property string outputSurroundStatusText: ""

    property var outputDevices: Pipewire.nodes.values.filter(n => n.audio && n.isSink && !n.isStream)
    property var inputDevices: Pipewire.nodes.values.filter(n => n.audio && !n.isSink && !n.isStream)
    // Playback streams (one per app currently making sound) -- AudioOutStream
    // nodes carry both the Sink and Stream flags, see Quickshell's PwNodeType.
    property var appStreams: Pipewire.nodes.values.filter(n => n.audio && n.isStream && n.isSink)
    property int expandedAppStreamId: -1
    property string appRouteStatus: ""

    PwObjectTracker {
        // Streams need to be bound too -- audio.muted/volume read as garbage
        // on an unbound node (see PwNodeAudioIface's WARNING in Quickshell's
        // own docs).
        objects: [Pipewire.defaultAudioSink, Pipewire.defaultAudioSource].concat(content.appStreams).filter(n => n !== null)
    }

    // Per-app output routing lives on pipewire's "default" metadata object as
    // the well-known "target.node" key (same mechanism pavucontrol/wireplumber
    // use to move a single playback stream) -- there's no move-stream call on
    // the Quickshell Pipewire QML API, so this shells out like the voice
    // isolation / output-surround toggles above. sinkId -1 clears the
    // override and lets normal default-sink routing take back over.
    function moveStreamToSink(streamId, sinkId) {
        content.appRouteStatus = ""
        moveStreamProc.command = ["pw-metadata", "-n", "default", String(streamId), "target.node", String(sinkId)]
        moveStreamProc.running = true
    }

    Process {
        id: moveStreamProc
        onExited: function(exitCode) {
            if (exitCode !== 0) content.appRouteStatus = "Failed to move (exit " + exitCode + ")"
        }
    }

    // Picking a new system default (below) only changes which device *new*
    // streams land on -- an app that was already playing/recording stays on
    // whatever device it was already connected to (confirmed: switching
    // default output while Brave was mid-playback left it on the old sink
    // until this was added). So the default-output/default-input pickers
    // also drag every currently-live stream over explicitly, the same
    // per-stream pw-metadata move the per-app "Change output" rows already
    // use -- just applied to all of them at once instead of one at a time.
    // One shell call for the whole batch (not one Process start per stream)
    // since restarting the same Process object mid-flight for each item in
    // a tight loop isn't reliable; ";" (not "&&") between commands so one
    // stream that's already gone doesn't stop the rest from moving.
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

    Component.onCompleted: {
        voiceIsolationDetectProc.running = true
        outputSurroundDetectProc.running = true
        content.refreshQuicksound()
        cardsProc.running = true
    }

    // ------------------------------------------------------------ card profiles
    // Per-card profile (e.g. HDMI 3 vs HDMI 4 output, analog duplex vs
    // output-only, pro-audio). Quickshell's Pipewire module exposes nodes,
    // not devices/profiles, so this shells out to `pactl -f json list cards`
    // (pipewire-pulse) / `pactl set-card-profile`, same as voice isolation.
    // Only profiles pactl reports available are listed, plus the active one.
    property var cards: []
    property string expandedCard: ""
    property string cardStatus: ""

    Process {
        id: cardsProc
        command: ["pactl", "-f", "json", "list", "cards"]
        stdout: StdioCollector {
            onStreamFinished: {
                let parsed = []
                try { parsed = JSON.parse(text) } catch (e) { parsed = [] }
                content.cards = parsed.map(c => {
                    const profiles = Object.keys(c.profiles || {})
                        .map(k => ({ name: k, description: c.profiles[k].description, available: c.profiles[k].available, priority: c.profiles[k].priority }))
                        .filter(p => p.available || p.name === c.active_profile)
                        .sort((a, b) => b.priority - a.priority)
                    const activeProfile = profiles.find(p => p.name === c.active_profile)
                    return {
                        name: c.name,
                        description: (c.properties && c.properties["device.description"]) || c.name,
                        active: c.active_profile,
                        activeDescription: activeProfile ? activeProfile.description : c.active_profile,
                        profiles: profiles
                    }
                })
            }
        }
    }

    function setCardProfile(card, profile) {
        content.cardStatus = "Switching…"
        setCardProfileProc.command = ["pactl", "set-card-profile", card, profile]
        setCardProfileProc.running = true
    }
    Process {
        id: setCardProfileProc
        onExited: function(exitCode) {
            content.cardStatus = exitCode === 0 ? "" : "Failed to switch profile (exit " + exitCode + ")"
            cardsProc.running = true
        }
    }

    // -- Shortcuts (Discord-style mic-mute/sourdine hotkey) -----------------
    // Output mute has no shortcut, only mic mute (sourdine). State is JSON
    // at shortcutsStateFile (source of truth, shared with the mirrored
    // panels/panels/SoundContent.qml copy and read live by settings/
    // shell.qml, which is the process that actually executes the bound key
    // via ~/.config/hypr/audio-shortcuts.lua -- see that file's
    // sourdineShortcut() IPC handler for why the mode/holdAction fields
    // below exist). This section only records the key combo, persists the
    // JSON, regenerates the Lua bind file, and reloads Hyprland.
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

    function setVoiceIsolation(enabled) {
        content.voiceIsolationBusy = true
        content.voiceIsolationStatus = enabled ? "Enabling…" : "Disabling…"
        if (enabled) {
            voiceIsolationLoadProc.command = ["pactl", "load-module", "module-echo-cancel",
                "source_name=omarchy_voice_isolation_source",
                "source_properties=node.description=Voice-Isolation-Experimental",
                "sink_name=omarchy_voice_isolation_sink",
                "sink_properties=node.description=Voice-Isolation-Sink-Experimental",
                "aec_method=webrtc",
                'aec_args="webrtc.gain_control=1 webrtc.noise_suppression=1 webrtc.high_pass_filter=1 webrtc.voice_detection=1"']
            voiceIsolationLoadProc.running = true
        } else if (content.voiceIsolationModuleId !== "") {
            voiceIsolationUnloadProc.command = ["pactl", "unload-module", content.voiceIsolationModuleId]
            voiceIsolationUnloadProc.running = true
        } else {
            content.voiceIsolationBusy = false
            content.voiceIsolationStatus = "Not currently loaded"
        }
    }

    // `pactl load-module` is runtime-only, so the module is gone after a
    // reboot/pipewire restart. This flag file is what settings/shell.qml
    // checks at startup to load it again -- keep its path and the load
    // arguments above in sync with voiceIsolationRestoreProc there.
    readonly property string voiceIsolationFlagFile: Quickshell.env("HOME") + "/.local/state/quickshell/settings-voice-isolation.enabled"
    function setVoiceIsolationFlag(enabled) {
        Quickshell.execDetached(enabled
            ? ["bash", "-c", 'mkdir -p "$(dirname "$1")" && touch "$1"', "bash", content.voiceIsolationFlagFile]
            : ["rm", "-f", content.voiceIsolationFlagFile])
    }

    function parseVoiceIsolationModuleId(listOutput) {
        const line = listOutput.split("\n").find(l => l.indexOf(content.voiceIsolationMarker) !== -1)
        return line ? line.trim().split(/\s+/)[0] : ""
    }

    Process {
        id: voiceIsolationDetectProc
        command: ["pactl", "list", "modules", "short"]
        stdout: StdioCollector {
            onStreamFinished: {
                const id = content.parseVoiceIsolationModuleId(text)
                content.voiceIsolationModuleId = id
                content.voiceIsolationEnabled = id !== ""
            }
        }
    }

    Process {
        id: voiceIsolationLoadProc
        stdout: StdioCollector {
            onStreamFinished: {
                const id = text.trim()
                content.voiceIsolationBusy = false
                if (/^\d+$/.test(id)) {
                    content.voiceIsolationModuleId = id
                    content.voiceIsolationEnabled = true
                    content.voiceIsolationStatus = ""
                    content.setVoiceIsolationFlag(true)
                } else {
                    content.voiceIsolationStatus = "Failed to enable"
                }
            }
        }
    }

    Process {
        id: voiceIsolationUnloadProc
        onExited: function(exitCode) {
            content.voiceIsolationBusy = false
            if (exitCode === 0) {
                content.voiceIsolationModuleId = ""
                content.voiceIsolationEnabled = false
                content.voiceIsolationStatus = ""
                content.setVoiceIsolationFlag(false)
            } else {
                content.voiceIsolationStatus = "Failed to disable (exit " + exitCode + ")"
            }
        }
    }

    // experimental-outputsurround: delegates entirely to the soundctl CLI
    // (already handles the filter-chain drop-in, filter-chain.service, and
    // gain persistence) rather than reimplementing that logic here.
    function setOutputSurround(enabled) {
        content.outputSurroundBusy = true
        content.outputSurroundStatusText = enabled ? "Enabling…" : "Disabling…"
        if (enabled) {
            outputSurroundOnProc.running = true
        } else {
            outputSurroundOffProc.running = true
        }
    }

    function parseOutputSurroundStatus(text) {
        content.outputSurroundEnabled = /:\s*on\s*\(/.test(text)
        const m = text.match(/gain=([\d.]+)/)
        if (m) content.outputSurroundGainPct = Math.round(parseFloat(m[1]) * 100)
    }

    Process {
        id: outputSurroundDetectProc
        command: [content.soundctlBin, "experimental-outputsurround", "status"]
        stdout: StdioCollector {
            onStreamFinished: content.parseOutputSurroundStatus(text)
        }
    }

    Process {
        id: outputSurroundOnProc
        command: [content.soundctlBin, "experimental-outputsurround", "on"]
        onExited: function(exitCode) {
            content.outputSurroundBusy = false
            if (exitCode === 0) {
                content.outputSurroundEnabled = true
                content.outputSurroundStatusText = ""
            } else {
                content.outputSurroundStatusText = "Failed to enable (exit " + exitCode + ")"
            }
        }
    }

    Process {
        id: outputSurroundOffProc
        command: [content.soundctlBin, "experimental-outputsurround", "off"]
        onExited: function(exitCode) {
            content.outputSurroundBusy = false
            if (exitCode === 0) {
                content.outputSurroundEnabled = false
                content.outputSurroundStatusText = ""
            } else {
                content.outputSurroundStatusText = "Failed to disable (exit " + exitCode + ")"
            }
        }
    }

    Process { id: outputSurroundGainProc }

    Timer {
        id: outputSurroundGainTimer
        interval: 150
        onTriggered: {
            outputSurroundGainProc.command = [content.soundctlBin, "experimental-outputsurround",
                "gain", (content.outputSurroundGainPct / 100).toFixed(3)]
            outputSurroundGainProc.running = true
        }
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
                      ? "\uf026" : "\uf028" // fa-volume-off / fa-volume-high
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
                      ? "\uf131" : "\uf130" // fa-microphone-slash / fa-microphone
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
        Row {
            width: parent.width
            spacing: 8
            Text {
                text: "Listen to input"
                color: theme.foreground
                font.pixelSize: 11
                anchors.verticalCenter: parent.verticalCenter
            }
            Rectangle {
                width: 34; height: 18; radius: 9
                anchors.verticalCenter: parent.verticalCenter
                color: content.listenToInput ? theme.accent : theme.muted
                Rectangle {
                    width: 14; height: 14; radius: 7
                    color: theme.background
                    anchors.verticalCenter: parent.verticalCenter
                    x: content.listenToInput ? parent.width - width - 2 : 2
                    Behavior on x { NumberAnimation { duration: 120 } }
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: if (content.shell) content.shell.setListenToInput(!content.listenToInput)
                }
            }
        }
    }

    Rectangle { width: parent.width; height: 1; color: theme.selection; visible: content.cards.length > 0 }

    Column {
        width: parent.width
        spacing: 6
        visible: content.cards.length > 0
        Text { text: "Sound cards"; color: theme.foreground; font.pixelSize: 13; font.bold: true }
        Text {
            text: "Choose what each card exposes, e.g. which HDMI port or analog in+out vs output only. \"Off\" hides the card's devices."
            color: theme.darkForeground
            font.pixelSize: 10
            wrapMode: Text.WordWrap
            width: parent.width
        }

        Repeater {
            model: content.cards
            delegate: Column {
                id: cardRow
                required property var modelData
                readonly property bool expanded: content.expandedCard === modelData.name
                width: parent.width
                spacing: 1

                Rectangle {
                    width: parent.width
                    height: 40
                    radius: 6
                    color: theme.darkBackground
                    Column {
                        anchors.left: parent.left
                        anchors.right: cardBtn.left
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        Text {
                            text: cardRow.modelData.description
                            color: theme.foreground
                            font.pixelSize: 11
                            elide: Text.ElideRight
                            width: parent.width
                        }
                        Text {
                            text: cardRow.modelData.activeDescription
                            color: theme.darkForeground
                            font.pixelSize: 10
                            elide: Text.ElideRight
                            width: parent.width
                        }
                    }
                    Rectangle {
                        id: cardBtn
                        anchors.right: parent.right
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        width: 110; height: 22; radius: 6
                        color: theme.selection
                        Text {
                            anchors.centerIn: parent
                            text: cardRow.expanded ? "Hide profiles" : "Change profile"
                            color: theme.foreground
                            font.pixelSize: 10
                        }
                        MouseArea {
                            anchors.fill: parent
                            onClicked: content.expandedCard = (cardRow.expanded ? "" : cardRow.modelData.name)
                        }
                    }
                }

                Repeater {
                    model: cardRow.expanded ? cardRow.modelData.profiles : []
                    delegate: Rectangle {
                        required property var modelData
                        width: cardRow.width
                        height: 24
                        radius: 4
                        color: modelData.name === cardRow.modelData.active ? theme.selection : "transparent"
                        Text {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.leftMargin: 8
                            anchors.rightMargin: 8
                            anchors.verticalCenter: parent.verticalCenter
                            elide: Text.ElideRight
                            text: modelData.description
                            color: theme.foreground
                            font.pixelSize: 10
                        }
                        MouseArea {
                            anchors.fill: parent
                            onClicked: {
                                if (modelData.name !== cardRow.modelData.active)
                                    content.setCardProfile(cardRow.modelData.name, modelData.name)
                                content.expandedCard = ""
                            }
                        }
                    }
                }
            }
        }

        Text {
            visible: content.cardStatus !== ""
            text: content.cardStatus
            color: content.cardStatus.indexOf("Failed") === 0 ? theme.red : theme.darkForeground
            font.pixelSize: 10
        }
    }

    Rectangle { width: parent.width; height: 1; color: theme.selection; visible: content.appStreams.length > 0 }

    Column {
        width: parent.width
        spacing: 10
        visible: content.appStreams.length > 0
        Text { text: "Applications"; color: theme.foreground; font.pixelSize: 13; font.bold: true }
        Text {
            text: "Send one app's sound to a different output without changing the system default."
            color: theme.darkForeground
            font.pixelSize: 10
            wrapMode: Text.WordWrap
            width: parent.width
        }

        Repeater {
            model: content.appStreams
            delegate: Column {
                id: appRow
                required property var modelData
                width: parent.width
                spacing: 6

                property bool expanded: content.expandedAppStreamId === modelData.id
                property int currentTargetId: {
                    const groups = Pipewire.linkGroups.values
                    for (const g of groups) {
                        if (g.source && g.source.id === appRow.modelData.id && g.target) return g.target.id
                    }
                    return -1
                }

                Text {
                    text: appRow.modelData.properties["application.name"] || appRow.modelData.description || appRow.modelData.name
                    color: theme.darkForeground
                    font.pixelSize: 11
                    elide: Text.ElideRight
                    width: parent.width
                }
                Row {
                    width: parent.width
                    spacing: 10
                    Text {
                        text: (appRow.modelData.audio && appRow.modelData.audio.muted) ? "\uf026" : "\uf028" // fa-volume-off / fa-volume-high
                        color: theme.foreground
                        font.family: "Font Awesome 7 Free"
                        font.weight: Font.Black
                        width: 18
                        MouseArea {
                            anchors.fill: parent
                            onClicked: appRow.modelData.audio.muted = !appRow.modelData.audio.muted
                        }
                    }
                    VolumeSlider {
                        width: parent.width - 60
                        anchors.verticalCenter: parent.verticalCenter
                        fillColor: theme.accent
                        trackColor: theme.muted
                        value: appRow.modelData.audio ? appRow.modelData.audio.volume : 0
                        onMoved: (v) => { if (appRow.modelData.audio) appRow.modelData.audio.volume = v }
                    }
                    Text {
                        text: appRow.modelData.audio ? Math.round(appRow.modelData.audio.volume * 100) + "%" : "--"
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
                        text: appRow.expanded ? "Hide devices" : "Change output"
                        color: theme.foreground
                        font.pixelSize: 10
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: content.expandedAppStreamId = (appRow.expanded ? -1 : appRow.modelData.id)
                    }
                }
                Column {
                    width: parent.width
                    visible: appRow.expanded
                    spacing: 1
                    topPadding: 2
                    Rectangle {
                        width: parent.width
                        height: 24
                        radius: 4
                        color: appRow.currentTargetId === -1 ? theme.selection : "transparent"
                        Text {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.leftMargin: 8
                            text: "Default (system output)"
                            color: theme.darkForeground
                            font.pixelSize: 10
                        }
                        MouseArea {
                            anchors.fill: parent
                            onClicked: {
                                content.moveStreamToSink(appRow.modelData.id, -1)
                                content.expandedAppStreamId = -1
                            }
                        }
                    }
                    Repeater {
                        model: content.outputDevices
                        delegate: Rectangle {
                            required property var modelData
                            width: parent.width
                            height: 24
                            radius: 4
                            color: appRow.currentTargetId === modelData.id ? theme.selection : "transparent"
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
                                    content.moveStreamToSink(appRow.modelData.id, modelData.id)
                                    content.expandedAppStreamId = -1
                                }
                            }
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

    Rectangle { width: parent.width; height: 1; color: theme.selection }

    // -- QuickSound (soundboard -> virtual mic) ------------------------------
    // Talks entirely to the quicksoundctl CLI/daemon (analogous to how
    // Experimental's outputsurround delegates to soundctl below) -- this
    // section never touches PipeWire directly. Per-slot hotkeys reuse the
    // exact same JSON -> Lua bind file -> hyprctl reload pipeline as the
    // sourdine Shortcuts above, generalized to N slots and routed through a
    // new quicksoundTrigger IPC handler in shell.qml instead of
    // sourdineShortcut. Library/slot-assignment management lives in the
    // standalone quicksound-gui app ("Manage sounds…" below) rather than
    // being duplicated here.
    readonly property string quicksoundctlBin: "/home/anza/Projects/quicksound/target/release/quicksoundctl"
    readonly property string quicksoundGuiBin: "/home/anza/Projects/quicksound/target/release/quicksound-gui"
    readonly property int quicksoundSlotCount: 9
    property var quicksoundClips: []
    property var quicksoundAssignments: ({})
    property string quicksoundStatus: ""

    readonly property string quicksoundShortcutsFile: "$HOME/.local/state/quickshell/settings-quicksound-shortcuts.json"
    property var quicksoundShortcuts: ({})
    property int quicksoundRecordingSlot: -1
    property string quicksoundShortcutsStatus: ""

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

    FileView {
        id: quicksoundShortcutsFileView
        path: "file://" + Quickshell.env("HOME") + "/.local/state/quickshell/settings-quicksound-shortcuts.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            try { content.quicksoundShortcuts = JSON.parse(text()) } catch (e) {
                // Missing/corrupt -- keep {}.
            }
        }
    }

    function quicksoundSetShortcut(slot, key) {
        const next = Object.assign({}, content.quicksoundShortcuts)
        if (key) next[String(slot)] = key
        else delete next[String(slot)]
        content.quicksoundShortcuts = next
        content.persistQuicksoundShortcuts()
    }

    function persistQuicksoundShortcuts() {
        const body = JSON.stringify(content.quicksoundShortcuts)
        writeQuicksoundShortcutsProc.command = ["bash", "-c",
            'mkdir -p "$HOME/.local/state/quickshell" && printf "%s" "$1" > "' + content.quicksoundShortcutsFile + '"',
            "bash", body]
        writeQuicksoundShortcutsProc.running = true
    }

    Process {
        id: writeQuicksoundShortcutsProc
        onExited: function(exitCode) {
            if (exitCode !== 0) {
                content.quicksoundShortcutsStatus = "Write failed (exit " + exitCode + ")"
                return
            }
            content.generateQuicksoundShortcutsLua()
        }
    }

    function generateQuicksoundShortcutsLua() {
        let lines = [
            "-- Managed by Omarchy Settings (Quickshell) -- QuickSound slot",
            "-- hotkeys. Source of truth is the JSON state at",
            "-- ~/.local/state/quickshell/settings-quicksound-shortcuts.json --",
            "-- regenerated wholesale on every change in Settings > Sound >",
            "-- QuickSound. Hand edits here work but the next UI-driven change",
            "-- overwrites them -- edit the JSON if you want changes to stick.",
            ""
        ]
        for (const slot in content.quicksoundShortcuts) {
            const key = content.quicksoundShortcuts[slot]
            if (!key) continue
            const clipId = content.quicksoundAssignments[slot] || ""
            const found = content.quicksoundClips.find(c => c.id === clipId)
            const label = "QuickSound: " + (found ? found.name : ("slot " + slot))
            lines.push('o.bind("' + key + '", "' + label + '", \'qs ipc -c settings call settings quicksoundTrigger ' + slot + '\')')
        }
        const body = lines.join("\n") + "\n"
        writeQuicksoundShortcutsLuaProc.command = ["bash", "-c",
            'printf "%s" "$1" > "$HOME/.config/hypr/quicksound-shortcuts.lua"', "bash", body]
        writeQuicksoundShortcutsLuaProc.running = true
    }

    Process {
        id: writeQuicksoundShortcutsLuaProc
        onExited: function(exitCode) {
            if (exitCode !== 0) {
                content.quicksoundShortcutsStatus = "Write failed (exit " + exitCode + ")"
                return
            }
            quicksoundShortcutsReloadProc.running = true
        }
    }

    Process {
        id: quicksoundShortcutsReloadProc
        command: ["hyprctl", "reload"]
        onExited: function(exitCode) {
            content.quicksoundShortcutsStatus = exitCode === 0 ? "Applied." : "hyprctl reload exited " + exitCode
        }
    }

    // Reuses keyEventToName/isModifierKey defined above for the sourdine
    // shortcut -- same key-capture rules, different target state.
    function handleQuicksoundRecordKey(event) {
        if (content.quicksoundRecordingSlot < 0) return
        if (event.key === Qt.Key_Escape) {
            content.quicksoundRecordingSlot = -1
            content.quicksoundShortcutsStatus = "Recording cancelled."
            event.accepted = true
            return
        }
        if (content.isModifierKey(event.key)) { event.accepted = true; return }
        const name = content.keyEventToName(event)
        event.accepted = true
        if (name === "") {
            content.quicksoundShortcutsStatus = "Unsupported key -- try a letter, digit, F-key, or arrow."
            return
        }
        const parts = []
        if (event.modifiers & Qt.MetaModifier) parts.push("SUPER")
        if (event.modifiers & Qt.ControlModifier) parts.push("CTRL")
        if (event.modifiers & Qt.AltModifier) parts.push("ALT")
        if (event.modifiers & Qt.ShiftModifier) parts.push("SHIFT")
        parts.push(name)
        content.quicksoundSetShortcut(content.quicksoundRecordingSlot, parts.join(" + "))
        content.quicksoundRecordingSlot = -1
    }

    Item {
        // Invisible focus sink used only while recording a QuickSound slot's
        // hotkey -- same pattern as the sourdine recorder's focus sink above.
        width: 0; height: 0
        focus: content.quicksoundRecordingSlot >= 0
        Keys.onPressed: (event) => content.handleQuicksoundRecordKey(event)
    }

    Column {
        width: parent.width
        spacing: 10
        Text { text: "QuickSound"; color: theme.foreground; font.pixelSize: 13; font.bold: true }
        Text {
            text: "Play clips from your sound library through \"QuickSound Mic\" (pick it as your input in Discord/OBS/etc). Manage the library and slot assignments in the standalone QuickSound app."
            color: theme.darkForeground
            font.pixelSize: 10
            wrapMode: Text.WordWrap
            width: parent.width
        }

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
                    height: 40
                    radius: 6
                    color: content.quicksoundRecordingSlot === slotTile.index ? theme.accent : theme.selection
                    border.width: content.quicksoundRecordingSlot === slotTile.index ? 1 : 0
                    border.color: theme.foreground
                    Text {
                        anchors.centerIn: parent
                        width: parent.width - 8
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideRight
                        wrapMode: Text.WordWrap
                        color: content.quicksoundRecordingSlot === slotTile.index ? theme.background : theme.foreground
                        font.pixelSize: 10
                        text: content.quicksoundRecordingSlot === slotTile.index
                            ? "Press a key…"
                            : slotTile.clipName + (content.quicksoundShortcuts[String(slotTile.index)] ? ("\n" + content.quicksoundShortcuts[String(slotTile.index)]) : "")
                    }
                    MouseArea {
                        anchors.fill: parent
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        onClicked: (mouse) => {
                            if (mouse.button === Qt.RightButton) {
                                content.quicksoundRecordingSlot = (content.quicksoundRecordingSlot === slotTile.index) ? -1 : slotTile.index
                                content.quicksoundShortcutsStatus = ""
                                return
                            }
                            if (slotTile.clipId) content.quicksoundPlay(slotTile.clipId)
                        }
                    }
                }
            }
        }
        Text {
            text: "Left-click a slot to play it. Right-click to record or clear its hotkey. Assign clips to slots from the standalone app."
            color: theme.darkForeground
            font.pixelSize: 9
            wrapMode: Text.WordWrap
            width: parent.width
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
            Rectangle {
                width: 60; height: 22; radius: 6
                color: theme.selection
                Text { anchors.centerIn: parent; text: "Refresh"; color: theme.foreground; font.pixelSize: 10 }
                MouseArea { anchors.fill: parent; onClicked: content.refreshQuicksound() }
            }
        }
        Text {
            visible: content.quicksoundStatus !== ""
            text: content.quicksoundStatus
            color: theme.darkForeground
            font.pixelSize: 10
        }
        Text {
            visible: content.quicksoundShortcutsStatus !== ""
            text: content.quicksoundShortcutsStatus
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

    Rectangle { width: parent.width; height: 1; color: theme.selection }

    Column {
        width: parent.width
        spacing: 6
        Text {
            text: "Experimental"
            color: theme.darkForeground
            font.pixelSize: 11
            font.bold: true
        }
        Row {
            width: parent.width
            spacing: 8
            Column {
                width: parent.width - 42
                spacing: 2
                Text {
                    text: "Voice isolation (reduce echo & background noise)"
                    color: theme.foreground
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
                Text {
                    text: "Adds a filtered input device using echo cancellation, noise suppression, and auto gain, so only your voice comes through. Appears/disappears instantly — no restart, no effect on other apps. Pick it from \"Change input\" above to actually use it as your mic."
                    color: theme.darkForeground
                    font.pixelSize: 9
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
            }
            Rectangle {
                width: 34; height: 18; radius: 9
                opacity: content.voiceIsolationBusy ? 0.5 : 1.0
                color: content.voiceIsolationEnabled ? theme.accent : theme.muted
                Rectangle {
                    width: 14; height: 14; radius: 7
                    color: theme.background
                    anchors.verticalCenter: parent.verticalCenter
                    x: content.voiceIsolationEnabled ? parent.width - width - 2 : 2
                    Behavior on x { NumberAnimation { duration: 120 } }
                }
                MouseArea {
                    anchors.fill: parent
                    enabled: !content.voiceIsolationBusy
                    onClicked: content.setVoiceIsolation(!content.voiceIsolationEnabled)
                }
            }
        }
        Text {
            visible: content.voiceIsolationStatus !== ""
            text: content.voiceIsolationStatus
            color: theme.darkForeground
            font.pixelSize: 10
        }

        Row {
            width: parent.width
            spacing: 8
            topPadding: 8
            Column {
                width: parent.width - 42
                spacing: 2
                Text {
                    text: "Anti-noise headphone mix (Razer mic, NOT real ANC)"
                    color: theme.foreground
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
                Text {
                    text: "Phase-inverts the raw Razer Seiren mic and mixes it into your headphone output. Real acoustic cancellation needs sub-millisecond timing this can't reach, so expect no real noise cancellation. Feedback risk: the mic can pick up headphone bleed, so louder headphone content (a call, music) can loop back as crackling — keep gain low, and turn it off during calls."
                    color: theme.darkForeground
                    font.pixelSize: 9
                    wrapMode: Text.WordWrap
                    width: parent.width
                }
            }
            Rectangle {
                width: 34; height: 18; radius: 9
                opacity: content.outputSurroundBusy ? 0.5 : 1.0
                color: content.outputSurroundEnabled ? theme.accent : theme.muted
                Rectangle {
                    width: 14; height: 14; radius: 7
                    color: theme.background
                    anchors.verticalCenter: parent.verticalCenter
                    x: content.outputSurroundEnabled ? parent.width - width - 2 : 2
                    Behavior on x { NumberAnimation { duration: 120 } }
                }
                MouseArea {
                    anchors.fill: parent
                    enabled: !content.outputSurroundBusy
                    onClicked: content.setOutputSurround(!content.outputSurroundEnabled)
                }
            }
        }
        Row {
            width: parent.width
            spacing: 10
            Text {
                text: "Gain"
                color: theme.foreground
                font.pixelSize: 11
                width: 32
                anchors.verticalCenter: parent.verticalCenter
            }
            VolumeSlider {
                width: parent.width - 84
                anchors.verticalCenter: parent.verticalCenter
                fillColor: theme.accent
                trackColor: theme.muted
                value: content.outputSurroundGainPct / 100
                onMoved: (v) => {
                    content.outputSurroundGainPct = Math.round(v * 100)
                    outputSurroundGainTimer.restart()
                }
            }
            Text {
                text: content.outputSurroundGainPct + "%"
                color: theme.foreground
                font.pixelSize: 12
                width: 32
            }
        }
        Text {
            visible: content.outputSurroundStatusText !== ""
            text: content.outputSurroundStatusText
            color: theme.darkForeground
            font.pixelSize: 10
        }
    }
}
