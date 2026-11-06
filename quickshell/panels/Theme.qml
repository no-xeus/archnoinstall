import QtQuick
import Quickshell.Io

// Plain (non-singleton) component: instantiated once in shell.qml and
// passed down to every panel as a property. Reads
// ~/.config/quickshell/panels/colors.json, which the Omarchy theme
// pipeline regenerates on every `omarchy-theme-set` (see
// ~/.config/omarchy/themed/panels-colors.json.tpl). FileView watches the
// file directly, so panels re-color live with no reload signal needed.
QtObject {
    id: root

    property color background: "#1a1b26"
    property color darkBackground: "#13141c"
    property color lighterBackground: "#24283b"
    property color foreground: "#a9b1d6"
    property color darkForeground: "#565f89"
    property color accent: "#7aa2f7"
    property color selection: "#292e42"
    property color muted: "#414868"
    property color red: "#f7768e"
    property color orange: "#eb927b"
    property color yellow: "#e0af68"
    property color green: "#9ece6a"
    property color cyan: "#449dab"
    property color blue: "#7aa2f7"
    property color magenta: "#ad8ee6"

    property FileView _colorsFile: FileView {
        path: Qt.resolvedUrl("colors.json")
        watchChanges: true
        onFileChanged: reload()
        onLoaded: root._apply(JSON.parse(text()))
    }

    function _apply(data) {
        if (data.background) background = data.background
        if (data.darkBackground) darkBackground = data.darkBackground
        if (data.lighterBackground) lighterBackground = data.lighterBackground
        if (data.foreground) foreground = data.foreground
        if (data.darkForeground) darkForeground = data.darkForeground
        if (data.accent) accent = data.accent
        if (data.selection) selection = data.selection
        if (data.muted) muted = data.muted
        if (data.red) red = data.red
        if (data.orange) orange = data.orange
        if (data.yellow) yellow = data.yellow
        if (data.green) green = data.green
        if (data.cyan) cyan = data.cyan
        if (data.blue) blue = data.blue
        if (data.magenta) magenta = data.magenta
    }
}
