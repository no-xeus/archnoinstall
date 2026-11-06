import QtQuick
import Quickshell.Io

// Deliberate small duplicate of ../panels/Theme.qml's QtObject definition --
// Quickshell's qmlscanner refuses to load a type whose file lives outside
// the running config's own folder (confirmed: "Module path ... is outside
// of the config folder" / "Theme is not a type" when this imported
// ../panels directly), so the *type* can't be shared across the two `qs -c`
// instances. What IS shared, deliberately, is the underlying data file:
// this points at the same absolute colors.json the panels app watches, so
// there is exactly one theme pipeline output and both front ends re-theme
// from it live -- only the ~50-line property/FileView boilerplate is
// duplicated, not the theme data itself.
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
        path: "/home/anza/.config/quickshell/panels/colors.json"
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
