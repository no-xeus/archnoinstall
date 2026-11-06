import QtQuick
import Quickshell
import Quickshell.Io

// Replaces the old Wallpaper stub/section (2026-08-21). Two parts:
//   1. Theme grid -- every installed Omarchy theme with its default
//      wallpaper thumbnail (via panels/scripts/list-themes.py, extended to
//      emit a "wallpaper" field alongside the accent/background swatch
//      already used by the launcher's quick theme-switcher -- one script,
//      two front ends, same pattern as everything else shared with
//      ../panels/). Click applies via `omarchy-theme-set <id>`, same as the
//      launcher (LauncherContent.qml's _setTheme).
//   2. "Wallpaper by screen" -- per-monitor override on top of whatever the
//      active theme set. Picks from the active theme's own backgrounds/*
//      pool (same pool the old Wallpaper section listed), assigns one
//      image per output. Applied as a single swaybg process with repeated
//      -o/-i/-m groups (confirmed working: `swaybg -o DP-2 -i a -m fill -o
//      HDMI-A-2 -i b -m fill` renders two different images, one per
//      output -- swaybg's own -h lists -o/-i/-m as repeatable per-output
//      groups). Overrides persist in
//      ~/.local/state/quickshell/settings-wallpaper.json (this app's own
//      state, not part of the Omarchy pipeline) and are intentionally
//      cleared on every theme switch, since omarchy-theme-set resets every
//      output to the new theme's default background on its own -- keeping
//      a stale per-screen override around after that would silently lie
//      about what's actually on screen.
//   3. Custom wallpapers (2026-11-06) -- the per-screen picker also offers
//      the user's own images. "Add image…" opens a zenity file picker and
//      copies the pick into ~/.local/share/quickshell/wallpapers/ (a copy,
//      so it survives the original being moved/deleted), then assigns it to
//      that screen. Library images show in every screen's picker after the
//      theme's own backgrounds and can be removed with the × badge; removing
//      one drops any assignment pointing at it.
Column {
    id: content
    property var theme: ({ background: "#1a1b26", darkBackground: "#13141c", lighterBackground: "#24283b", foreground: "#a9b1d6", darkForeground: "#565f89", accent: "#7aa2f7", selection: "#292e42", muted: "#414868", red: "#f7768e", orange: "#eb927b", yellow: "#e0af68", green: "#9ece6a", cyan: "#449dab", blue: "#7aa2f7", magenta: "#ad8ee6" })
    spacing: 14

    readonly property string stateFile: "$HOME/.local/state/quickshell/settings-wallpaper.json"
    readonly property string libraryDir: Quickshell.env("HOME") + "/.local/share/quickshell/wallpapers"
    readonly property string imageFind: "\\( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' -o -iname '*.gif' -o -iname '*.bmp' \\)"

    property var themesList: []
    property var monitors: []
    property string currentBackground: ""
    property var activeBackgrounds: []
    property var customBackgrounds: []
    // theme backgrounds first, then the user's library
    readonly property var pickerImages: activeBackgrounds.map(p => ({ path: p, custom: false }))
        .concat(customBackgrounds.map(p => ({ path: p, custom: true })))
    // monitor name -> image path override, "" / absent = use currentBackground
    property var assignments: ({})
    property string expandedFor: ""
    property string statusText: ""

    function refresh() {
        themesProc.running = true
        monitorsProc.running = true
        currentBgProc.running = true
        activeBackgroundsProc.running = true
        customBackgroundsProc.running = true
        assignmentsProc.running = true
    }
    Component.onCompleted: refresh()

    Process {
        id: themesProc
        command: ["python3", Quickshell.env("HOME") + "/.config/quickshell/panels/scripts/list-themes.py"]
        stdout: StdioCollector {
            onStreamFinished: {
                try { content.themesList = JSON.parse(text) } catch (e) { content.themesList = [] }
            }
        }
    }

    Process {
        id: monitorsProc
        command: ["hyprctl", "monitors", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                try { content.monitors = JSON.parse(text) } catch (e) { content.monitors = [] }
            }
        }
    }

    Process {
        id: currentBgProc
        command: ["bash", "-c", "readlink -f \"$HOME/.local/state/omarchy/current/background\" 2>/dev/null"]
        stdout: StdioCollector {
            onStreamFinished: content.currentBackground = text.trim()
        }
    }

    Process {
        id: activeBackgroundsProc
        command: ["bash", "-c", "find -L \"$HOME/.local/state/omarchy/current/theme/backgrounds\" -maxdepth 1 -type f \\( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' -o -iname '*.gif' -o -iname '*.bmp' \\) 2>/dev/null | sort"]
        stdout: StdioCollector {
            onStreamFinished: {
                const t = text.trim()
                content.activeBackgrounds = t.length > 0 ? t.split("\n") : []
            }
        }
    }

    Process {
        id: customBackgroundsProc
        command: ["bash", "-c", "find \"$1\" -maxdepth 1 -type f " + content.imageFind + " 2>/dev/null | sort", "bash", content.libraryDir]
        stdout: StdioCollector {
            onStreamFinished: {
                const t = text.trim()
                content.customBackgrounds = t.length > 0 ? t.split("\n") : []
            }
        }
    }

    // zenity picker -> copy into the library (suffixing on name clash) ->
    // print the library path. Exit 1 = cancelled, nothing printed.
    property string addingFor: ""
    function addCustomWallpaper(monitorName) {
        if (addCustomProc.running) return
        content.addingFor = monitorName
        content.statusText = "Choose an image…"
        addCustomProc.command = ["bash", "-c",
            'src=$(zenity --file-selection --title="Choose wallpaper" ' +
            '--file-filter="Images | *.jpg *.jpeg *.png *.webp *.gif *.bmp *.JPG *.JPEG *.PNG *.WEBP" 2>/dev/null) || exit 1; ' +
            '[ -f "$src" ] || exit 2; mkdir -p "$1" || exit 3; ' +
            'case "$src" in "$1"/*) printf "%s" "$src"; exit 0;; esac; ' +
            'name=$(basename -- "$src"); base=${name%.*}; ext=${name##*.}; dest="$1/$name"; n=1; ' +
            'while [ -e "$dest" ]; do cmp -s "$src" "$dest" && break; dest="$1/$base-$n.$ext"; n=$((n+1)); done; ' +
            '[ -e "$dest" ] || cp -- "$src" "$dest" || exit 3; printf "%s" "$dest"',
            "bash", content.libraryDir]
        addCustomProc.running = true
    }
    Process {
        id: addCustomProc
        stdout: StdioCollector { id: addCustomOut }
        onExited: function(exitCode) {
            const path = addCustomOut.text.trim()
            if (exitCode === 1) { content.statusText = ""; return }
            if (exitCode !== 0 || path === "") {
                content.statusText = "Couldn't add image (exit " + exitCode + ")"
                return
            }
            customBackgroundsProc.running = true
            const next = Object.assign({}, content.assignments)
            next[content.addingFor] = path
            content.assignments = next
            content.persistAssignments()
            content.applyWallpapers()
        }
    }

    function removeCustomWallpaper(path) {
        if (!path.startsWith(content.libraryDir + "/")) return
        removeCustomProc.command = ["rm", "-f", "--", path]
        removeCustomProc.running = true
        content.customBackgrounds = content.customBackgrounds.filter(p => p !== path)
        const next = {}
        let changed = false
        for (const k in content.assignments) {
            if (content.assignments[k] === path) changed = true
            else next[k] = content.assignments[k]
        }
        if (changed) {
            content.assignments = next
            content.persistAssignments()
            content.applyWallpapers()
        }
    }
    Process { id: removeCustomProc }

    Process {
        id: assignmentsProc
        command: ["bash", "-c", "mkdir -p \"$HOME/.local/state/quickshell\" && cat \"" + content.stateFile + "\" 2>/dev/null"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text)
                    content.assignments = (parsed && typeof parsed === "object") ? parsed : {}
                } catch (e) {
                    content.assignments = {}
                }
            }
        }
    }

    function persistAssignments() {
        const body = JSON.stringify(content.assignments)
        writeAssignmentsProc.command = ["bash", "-c", 'printf "%s" "$1" > "' + content.stateFile + '"', "bash", body]
        writeAssignmentsProc.running = true
    }
    Process { id: writeAssignmentsProc }

    function applyWallpapers() {
        if (content.monitors.length === 0) return
        let args = []
        for (const m of content.monitors) {
            const path = content.assignments[m.name] || content.currentBackground
            if (!path) continue
            args.push("-o", m.name, "-i", path, "-m", "fill")
        }
        if (args.length === 0) return
        content.statusText = "Applying…"
        applyWallpapersProc.command = ["bash", "-c",
            'pkill swaybg 2>/dev/null; (swaybg "$@" >/dev/null 2>&1 &)', "bash"].concat(args)
        applyWallpapersProc.running = true
    }
    Process {
        id: applyWallpapersProc
        onExited: function(exitCode) {
            content.statusText = exitCode === 0 ? "Applied." : "Failed (exit " + exitCode + ")"
        }
    }

    function setScreenWallpaper(monitorName, path) {
        const next = Object.assign({}, content.assignments)
        if (content.assignments[monitorName] === path) {
            delete next[monitorName]
        } else {
            next[monitorName] = path
        }
        content.assignments = next
        content.persistAssignments()
        content.applyWallpapers()
    }

    function applyTheme(id) {
        content.statusText = "Applying theme…"
        themeApplyProc.command = ["omarchy-theme-set", id]
        themeApplyProc.running = true
    }
    Process {
        id: themeApplyProc
        onExited: function(exitCode) {
            if (exitCode !== 0) {
                content.statusText = "Theme apply failed (exit " + exitCode + ")"
                return
            }
            // omarchy-theme-set already reset every output to the new
            // theme's default background and restarted swaybg itself --
            // any per-screen override is now stale, drop it rather than
            // silently keep claiming a screen is customized.
            content.assignments = {}
            content.persistAssignments()
            content.statusText = "Theme applied."
            content.refresh()
        }
    }

    Text { text: "Themes"; color: theme.foreground; font.pixelSize: 16; font.bold: true }
    Text {
        text: "Click a theme to apply it everywhere -- colors, and this default wallpaper on every screen."
        color: theme.darkForeground
        font.pixelSize: 11
        width: parent.width
        wrapMode: Text.WordWrap
    }

    Grid {
        width: parent.width
        columns: 3
        columnSpacing: 10
        rowSpacing: 10

        Repeater {
            model: content.themesList
            delegate: Rectangle {
                required property var modelData
                width: (content.width - 20) / 3
                height: width * 9 / 16
                radius: 8
                color: theme.darkBackground
                border.width: modelData.current ? 2 : 1
                border.color: modelData.current ? theme.accent : theme.selection
                clip: true

                Image {
                    anchors.fill: parent
                    anchors.margins: 2
                    visible: modelData.wallpaper !== ""
                    source: modelData.wallpaper !== "" ? "file://" + modelData.wallpaper : ""
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    sourceSize.width: 240
                    sourceSize.height: 135
                }

                Rectangle {
                    visible: modelData.wallpaper === ""
                    anchors.fill: parent
                    anchors.margins: 2
                    color: modelData.background
                }

                Rectangle {
                    anchors.left: parent.left
                    anchors.bottom: parent.bottom
                    anchors.right: parent.right
                    height: 22
                    color: "#00000099"

                    Row {
                        anchors.left: parent.left
                        anchors.leftMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 5
                        Rectangle { width: 8; height: 8; radius: 4; anchors.verticalCenter: parent.verticalCenter; color: modelData.accent }
                        Text { text: modelData.id; color: "#ffffff"; font.pixelSize: 10 }
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: content.applyTheme(modelData.id)
                }
            }
        }
    }

    Rectangle { width: parent.width; height: 1; color: theme.selection }

    Text { text: "Wallpaper by screen"; color: theme.foreground; font.pixelSize: 16; font.bold: true }
    Text {
        text: "Override the active theme's wallpaper on a single monitor -- pick one of the theme's backgrounds or add your own image. Click an image again to revert to the theme default."
        color: theme.darkForeground
        font.pixelSize: 11
        width: parent.width
        wrapMode: Text.WordWrap
    }

    Column {
        width: parent.width
        spacing: 8

        Repeater {
            model: content.monitors
            delegate: Column {
                id: monRow
                required property var modelData
                property string assignedPath: content.assignments[modelData.name] || ""
                width: content.width
                spacing: 4

                Rectangle {
                    width: parent.width
                    height: 46
                    radius: 8
                    color: theme.darkBackground

                    Row {
                        anchors.left: parent.left
                        anchors.leftMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 8

                        Rectangle {
                            width: 60; height: 34; radius: 5
                            clip: true
                            color: theme.selection
                            Image {
                                anchors.fill: parent
                                property string shown: monRow.assignedPath || content.currentBackground
                                visible: shown !== ""
                                source: shown !== "" ? "file://" + shown : ""
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                sourceSize.width: 120
                                sourceSize.height: 68
                            }
                        }

                        Column {
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 2
                            Text { text: monRow.modelData.name; color: theme.foreground; font.pixelSize: 12; font.bold: true }
                            Text {
                                text: monRow.assignedPath !== "" ? "Custom" : "Theme default"
                                color: theme.darkForeground
                                font.pixelSize: 10
                            }
                        }
                    }

                    Rectangle {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.rightMargin: 10
                        width: 100; height: 26; radius: 6
                        color: theme.selection
                        Text {
                            anchors.centerIn: parent
                            text: content.expandedFor === monRow.modelData.name ? "Close" : "Choose…"
                            color: theme.foreground
                            font.pixelSize: 10
                        }
                        MouseArea {
                            anchors.fill: parent
                            onClicked: content.expandedFor = (content.expandedFor === monRow.modelData.name ? "" : monRow.modelData.name)
                        }
                    }
                }

                Grid {
                    width: parent.width
                    visible: content.expandedFor === monRow.modelData.name
                    columns: 5
                    columnSpacing: 8
                    rowSpacing: 8
                    topPadding: 2
                    bottomPadding: 4

                    Repeater {
                        model: content.pickerImages
                        delegate: Rectangle {
                            id: tile
                            required property var modelData
                            property bool active: modelData.path === monRow.assignedPath
                            width: (monRow.width - 32) / 5
                            height: width * 9 / 16
                            radius: 6
                            color: theme.darkBackground
                            border.width: active ? 2 : 1
                            border.color: active ? theme.accent : theme.selection
                            clip: true

                            Image {
                                anchors.fill: parent
                                anchors.margins: 2
                                source: "file://" + tile.modelData.path
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                sourceSize.width: 160
                                sourceSize.height: 90
                            }

                            MouseArea {
                                id: tileMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                onClicked: content.setScreenWallpaper(monRow.modelData.name, tile.modelData.path)
                            }

                            // custom images: remove from library
                            Rectangle {
                                visible: tile.modelData.custom && (tileMouse.containsMouse || removeMouse.containsMouse)
                                anchors.top: parent.top
                                anchors.right: parent.right
                                anchors.margins: 4
                                width: 18; height: 18; radius: 9
                                color: removeMouse.containsMouse ? theme.red : "#000000aa"
                                Text { anchors.centerIn: parent; text: "×"; color: "#ffffff"; font.pixelSize: 12 }
                                MouseArea {
                                    id: removeMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onClicked: content.removeCustomWallpaper(tile.modelData.path)
                                }
                            }
                        }
                    }

                    // "Add image…" tile -- always last
                    Rectangle {
                        width: (monRow.width - 32) / 5
                        height: width * 9 / 16
                        radius: 6
                        color: addMouse.containsMouse ? theme.selection : theme.darkBackground
                        border.width: 1
                        border.color: theme.muted
                        Column {
                            anchors.centerIn: parent
                            spacing: 2
                            Text { anchors.horizontalCenter: parent.horizontalCenter; text: "+"; color: theme.foreground; font.pixelSize: 18 }
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: addCustomProc.running ? "Choosing…" : "Add image…"
                                color: theme.darkForeground
                                font.pixelSize: 10
                            }
                        }
                        MouseArea {
                            id: addMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: content.addCustomWallpaper(monRow.modelData.name)
                        }
                    }
                }
            }
        }

        Text {
            visible: content.monitors.length === 0
            text: "No monitors detected"
            color: theme.darkForeground
            font.pixelSize: 11
        }
    }

    Text {
        visible: content.statusText !== ""
        text: content.statusText
        color: theme.darkForeground
        font.pixelSize: 10
    }
}
