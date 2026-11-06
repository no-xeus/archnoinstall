import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Widgets

// The center-bar launcher's dropdown body: a bare search box + app results
// list, nothing else. Hosted by LauncherPanel.qml (the layer-shell shell /
// hover trigger); this file owns the app data (scripts/list-apps.py) and
// search/launch logic, same split as MenuPanel.qml vs Sound/Network/
// BluetoothContent.qml.
//
// Deliberately app-search-focused (2026-09-05): an earlier version also
// covered Settings-app sections, recent files, a live filesystem search,
// a quick theme switcher, and self-tracked launch history. All of that was
// stripped back down to just "type, see matching apps, hit enter".
// One thing re-added since (2026-09-26): a row of up to 6 "recent apps"
// icons under the search box while it's empty, ranked by AppUsage.qml
// (opens + focused time across all of Hyprland, not just launches from
// here) and skipping apps already bound to a Hyprland key.
Item {
    id: content

    property var theme: ({ background: "#1a1b26", darkBackground: "#13141c", lighterBackground: "#24283b", foreground: "#a9b1d6", darkForeground: "#565f89", accent: "#7aa2f7", selection: "#292e42", muted: "#414868", red: "#f7768e", orange: "#eb927b", yellow: "#e0af68", green: "#9ece6a", cyan: "#449dab", blue: "#7aa2f7", magenta: "#ad8ee6" })
    // Set true by the panel while it's open. Triggers a data refresh and
    // resets the query so every hover-open starts from a clean slate.
    property bool active: false
    // Set by LauncherPanel when the panel is open for a deliberate reason
    // (SUPER+R, or hover that has dwelled -- not a mere pass-over). May flip
    // true after opening, so it's handled on change as well as on open.
    property bool autoFocusOnOpen: false
    onAutoFocusOnOpenChanged: if (active && autoFocusOnOpen) autoFocusTimer.restart()

    // Close-on-focus-loss: once the field has actually held keyboard focus,
    // the surface losing it (user clicked another window) closes the panel
    // -- even with a typed query, which otherwise keeps it open on mouse-
    // away. Debounced so a momentary focus hand-off doesn't count.
    readonly property bool windowActive: Window.active
    property bool _hadFocus: false
    onSearchFocusedChanged: if (searchFocused && windowActive) _hadFocus = true
    onWindowActiveChanged: {
        if (windowActive) { focusLostTimer.stop(); if (searchFocused) _hadFocus = true }
        else if (active && _hadFocus) focusLostTimer.restart()
    }
    Timer { id: focusLostTimer; interval: 150; onTriggered: if (content.active && !content.windowActive) content.activated() }
    signal activated()            // emitted after a pick (launch) -- panel closes on this
    readonly property bool searchFocused: searchField.activeFocus
    // Drives searchField's `focus:` binding declaratively rather than
    // calling forceActiveFocus() imperatively from a mouse handler -- the
    // one pattern in this codebase confirmed to actually hand real Wayland
    // keyboard focus to a WlrKeyboardFocus.OnDemand layer surface.
    property bool searchWantsFocus: false

    width: 440
    implicitHeight: mainColumn.implicitHeight
    readonly property string appGlyph: "" // fallback tile when an app's Icon= fails to resolve/decode

    property var apps: []
    property string query: ""
    property var appRows: []

    // Recent-apps row (shown only while the query is empty). usage is the
    // shared AppUsage tracker from shell.qml, via LauncherPanel.
    property var usage: null
    readonly property int recentCount: 6
    property var recentApps: []
    // Separate from selectedIndex: the two lists are never on screen at the
    // same time, and each resets on its own terms.
    property int recentIndex: -1
    readonly property bool showRecent: content.query.length === 0 && content.recentApps.length > 0

    // Keyboard navigation over appRows, by plain integer index -- not an
    // indexOf(modelData) reference lookup (an earlier version of this file
    // needed that because it flattened several different row arrays into
    // one nav order and each Repeater only knew its own local index; now
    // there's only ever the one appRows list, so the Repeater's own index
    // already *is* the nav position).
    property int selectedIndex: -1
    // The Flickable hosting this item, injected by LauncherPanel.qml -- the
    // dropdown is height-capped (see maxDropHeight) and scrolls internally
    // once results overflow it, so arrow-key navigation needs to actively
    // scroll the selected row into that viewport rather than just moving a
    // highlight that can walk off-screen. null-checked throughout since this
    // component has no Flickable of its own to fall back on.
    property Flickable scrollArea: null

    function _moveSelection(delta) {
        const rows = content.appRows
        if (rows.length === 0) { content.selectedIndex = -1; return }
        content.selectedIndex = content.selectedIndex === -1
            ? (delta > 0 ? 0 : rows.length - 1)
            : Math.max(0, Math.min(rows.length - 1, content.selectedIndex + delta))
    }

    onSelectedIndexChanged: _ensureSelectedVisible()

    // Scrolls scrollArea just enough to bring the selected row fully into
    // view -- mapped via the Flickable's own contentItem (not the Flickable
    // itself) so the row's position is independent of the current scroll
    // offset. Snaps instantly rather than animating: this fires on every
    // arrow-key press, and an animated chase here would hit the same
    // "retriggered mid-flight" judder the panel's own resize animation was
    // fixed for (see LauncherPanel.qml's _animatingTransition).
    function _ensureSelectedVisible() {
        if (!content.scrollArea || content.selectedIndex < 0) return
        const item = resultsRepeater.itemAt(content.selectedIndex)
        if (!item) return
        const top = item.mapToItem(content.scrollArea.contentItem, 0, 0).y
        const bottom = top + item.height
        if (top < content.scrollArea.contentY) {
            content.scrollArea.contentY = top
        } else if (bottom > content.scrollArea.contentY + content.scrollArea.height) {
            content.scrollArea.contentY = bottom - content.scrollArea.height
        }
    }

    // Grabs keyboard focus on open when autoFocusOnOpen is already set
    // (SUPER+R); hover gets it later via onAutoFocusOnOpenChanged above.
    onActiveChanged: {
        if (active) {
            appsProc.running = true
            searchField.text = ""
            content.query = ""
            content.searchWantsFocus = false
            content._hadFocus = false
            content.selectedIndex = -1
            content.recentIndex = -1
            if (content.usage) content.usage.refresh()
            // The panel's Wayland surface may still be mapping/configuring
            // in the same instant this item is created -- setting
            // searchWantsFocus synchronously here races that and the
            // request gets silently dropped. autoFocusTimer pushes the
            // actual request a tick later, after the surface has had a
            // chance to map.
            if (content.autoFocusOnOpen) autoFocusTimer.restart()
        } else {
            autoFocusTimer.stop()
            focusLostTimer.stop()
            content.searchWantsFocus = false
            content._hadFocus = false
        }
    }

    onQueryChanged: {
        content.selectedIndex = -1
        // Explicit reset, not just relying on onSelectedIndexChanged above --
        // selectedIndex is already -1 between searches (no change, no signal),
        // so without this a list scrolled down by a previous longer result
        // set would stay scrolled down under a new, shorter one.
        if (content.scrollArea) content.scrollArea.contentY = 0
        _recompute()
    }

    function _norm(s) { return (s || "").toLowerCase() }

    // Guards against reassigning appRows to a new-but-equal array --
    // Repeater treats any reassignment as a full model reset (destroys/
    // recreates every delegate) regardless of whether the content actually
    // differs, and apps re-scans on every hover-open, so without this the
    // result rows visibly flash on every open even when nothing changed.
    function _sameRows(a, b) {
        if (a.length !== b.length) return false
        return JSON.stringify(a) === JSON.stringify(b)
    }

    function _matchApps(q) {
        if (q.length === 0) return []
        return content.apps.filter(a => content._norm(a.name).includes(q) || content._norm(a.genericName).includes(q)).slice(0, 8)
    }

    function _recomputeRecent() {
        const u = content.usage
        const rows = u ? u.topApps(content.apps, u.boundIds, content.recentCount)
            .map(a => ({ icon: Quickshell.iconPath(a.icon, ""), glyph: content.appGlyph, text: a.name, payload: a })) : []
        if (!content._sameRows(content.recentApps, rows)) {
            content.recentApps = rows
            if (content.recentIndex >= rows.length) content.recentIndex = rows.length - 1
        }
    }

    // Usage/keybind data updates independently of this item (window events,
    // list-bound-apps.py finishing after the panel opened).
    Connections {
        target: content.usage
        function onRevisionChanged() { content._recomputeRecent() }
        function onBoundIdsChanged() { content._recomputeRecent() }
    }

    function _moveRecent(delta) {
        const n = content.recentApps.length
        if (n === 0) { content.recentIndex = -1; return }
        content.recentIndex = content.recentIndex === -1
            ? (delta > 0 ? 0 : n - 1)
            : Math.max(0, Math.min(n - 1, content.recentIndex + delta))
    }

    function _recompute() {
        content._recomputeRecent()
        const q = content._norm(content.query.trim())
        const rows = content._matchApps(q).map(a => ({ icon: Quickshell.iconPath(a.icon, ""), glyph: content.appGlyph, text: a.name, payload: a }))
        if (!content._sameRows(content.appRows, rows)) content.appRows = rows
    }

    function _activate(row) {
        content._launchApp(row.payload)
    }

    // Fire-and-forget via Quickshell.execDetached(), not a local
    // Process{running:true} -- this is immediately followed by
    // content.activated(), which LauncherPanel.qml responds to by closing
    // (destroying the Loader hosting this item, and any Process it owns)
    // essentially synchronously. A Process here would get torn down before
    // it actually finished spawning.
    function _launchApp(app) {
        Quickshell.execDetached(["gtk-launch", app.id])
        content.activated()
    }

    Process { id: appsProc; command: ["python3", Quickshell.env("HOME") + "/.config/quickshell/panels/scripts/list-apps.py"]
        stdout: StdioCollector { onStreamFinished: { try { content.apps = JSON.parse(text) } catch (e) { content.apps = [] }; content._recompute() } } }
    // See the autoFocusOnOpen branch in onActiveChanged above -- gives the
    // panel's Wayland surface a moment to actually map/configure before it
    // requests keyboard focus for it.
    Timer { id: autoFocusTimer; interval: 30; onTriggered: content.searchWantsFocus = true }

    Component {
        id: rowComp
        Rectangle {
            id: row
            required property var modelData
            required property int index
            property bool isSelected: row.index === content.selectedIndex
            width: mainColumn.width
            height: 40
            radius: 8
            color: (rowArea.containsMouse || row.isSelected) ? content.theme.selection : "transparent"

            Row {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: 8
                spacing: 10

                Item {
                    width: 22; height: 22
                    anchors.verticalCenter: parent.verticalCenter
                    property bool hasIcon: row.modelData.icon && row.modelData.icon.length > 0
                    // Some icon names resolve to a path via
                    // Quickshell.iconPath but then fail to actually decode
                    // -- fall back to the glyph tile in that case too, not
                    // just when iconPath came back empty.
                    IconImage {
                        id: iconImg
                        anchors.fill: parent
                        visible: parent.hasIcon && status !== Image.Error
                        source: row.modelData.icon || ""
                        implicitSize: 22
                    }
                    Text {
                        anchors.centerIn: parent
                        visible: !parent.hasIcon || iconImg.status === Image.Error
                        text: row.modelData.glyph || ""
                        color: content.theme.darkForeground
                        font.family: "Font Awesome 7 Free"
                        font.weight: Font.Black
                        font.pixelSize: 14
                    }
                }

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 32
                    text: row.modelData.text
                    color: content.theme.foreground
                    font.pixelSize: 12
                    elide: Text.ElideRight
                }
            }

            MouseArea {
                id: rowArea
                anchors.fill: parent
                hoverEnabled: true
                onClicked: content._activate(row.modelData)
            }
        }
    }

    Column {
        id: mainColumn
        width: content.width
        spacing: 10

        // Search field
        Rectangle {
            width: parent.width
            height: 36
            radius: 8
            color: content.theme.darkBackground
            border.width: searchField.activeFocus ? 1 : 0
            border.color: content.theme.accent

            Row {
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                spacing: 8

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: ""
                    color: content.theme.darkForeground
                    font.family: "Font Awesome 7 Free"
                    font.weight: Font.Black
                    font.pixelSize: 12
                }

                Item {
                    width: parent.width - 30
                    height: parent.height
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        visible: searchField.text.length === 0
                        text: "Search apps…"
                        color: content.theme.darkForeground
                        font.pixelSize: 11
                    }
                    TextInput {
                        id: searchField
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width
                        color: content.theme.foreground
                        font.pixelSize: 12
                        clip: true
                        focus: content.searchWantsFocus
                        onTextChanged: content.query = text
                        Keys.onEscapePressed: {
                            if (text.length > 0) { text = ""; } else { content.activated() }
                        }
                        // One general Keys.onPressed, not the per-key
                        // convenience signals -- this is the interception
                        // point Qt documents as running before TextInput's
                        // own key handling.
                        Keys.onPressed: (event) => {
                            // Empty query: Left/Right walk the (horizontal)
                            // recent-apps row -- only intercepted with no
                            // text, so cursor movement is never affected.
                            if (content.showRecent && (event.key === Qt.Key_Left || event.key === Qt.Key_Right)) {
                                content._moveRecent(event.key === Qt.Key_Left ? -1 : 1)
                                event.accepted = true
                            } else if (event.key === Qt.Key_Up) {
                                content._moveSelection(-1)
                                event.accepted = true
                            } else if (event.key === Qt.Key_Down) {
                                content._moveSelection(1)
                                event.accepted = true
                            }
                        }
                        onAccepted: {
                            if (content.showRecent) {
                                content._activate(content.recentApps[Math.max(0, content.recentIndex)])
                                return
                            }
                            const rows = content.appRows
                            if (rows.length === 0) return
                            const idx = content.selectedIndex >= 0 && content.selectedIndex < rows.length ? content.selectedIndex : 0
                            content._activate(rows[idx])
                        }
                    }
                }
            }

            // A click also (re-)grabs keyboard focus, on top of the
            // auto-focus in onActiveChanged above. Forwards the press
            // (mouse.accepted = false) so a click landing inside the
            // TextInput's own bounds still positions the cursor normally.
            MouseArea {
                anchors.fill: parent
                onPressed: (mouse) => { content.searchWantsFocus = true; mouse.accepted = false }
            }
        }

        // Recent apps: evenly spread circular tiles across the full width,
        // with the hovered/selected app's name in a small label beneath.
        Column {
            width: parent.width
            spacing: 6
            visible: content.showRecent

            Row {
                id: recentRow
                readonly property int tile: 52
                // Spacing sized for a full row of recentCount tiles, and the
                // row centered -- so a shorter list (fresh install, few
                // tracked apps) stays centered instead of hugging the left.
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: content.recentCount > 1 ? (content.width - content.recentCount * tile) / (content.recentCount - 1) : 0
                property int hoveredIndex: -1

                Repeater {
                    model: content.recentApps
                    delegate: Rectangle {
                        id: tile
                        required property var modelData
                        required property int index
                        readonly property bool lit: tileArea.containsMouse || tile.index === content.recentIndex
                        width: recentRow.tile
                        height: recentRow.tile
                        radius: width / 2
                        color: tile.lit ? content.theme.selection : content.theme.darkBackground
                        border.width: 1
                        border.color: tile.lit ? content.theme.accent : content.theme.selection

                        Item {
                            anchors.centerIn: parent
                            width: 28; height: 28
                            property bool hasIcon: tile.modelData.icon && tile.modelData.icon.length > 0
                            IconImage {
                                id: tileIcon
                                anchors.fill: parent
                                visible: parent.hasIcon && status !== Image.Error
                                source: tile.modelData.icon || ""
                                implicitSize: 28
                            }
                            Text {
                                anchors.centerIn: parent
                                visible: !parent.hasIcon || tileIcon.status === Image.Error
                                text: tile.modelData.glyph || ""
                                color: content.theme.darkForeground
                                font.family: "Font Awesome 7 Free"
                                font.weight: Font.Black
                                font.pixelSize: 16
                            }
                        }

                        MouseArea {
                            id: tileArea
                            anchors.fill: parent
                            hoverEnabled: true
                            onContainsMouseChanged: {
                                if (containsMouse) recentRow.hoveredIndex = tile.index
                                else if (recentRow.hoveredIndex === tile.index) recentRow.hoveredIndex = -1
                            }
                            onClicked: content._activate(tile.modelData)
                        }
                    }
                }
            }

            Text {
                readonly property int shown: recentRow.hoveredIndex >= 0 ? recentRow.hoveredIndex : content.recentIndex
                width: parent.width
                height: 14
                text: shown >= 0 && shown < content.recentApps.length ? content.recentApps[shown].text : ""
                color: content.theme.darkForeground
                font.pixelSize: 11
                elide: Text.ElideRight
                horizontalAlignment: Text.AlignHCenter
            }
        }

        // Results
        Column {
            width: parent.width
            spacing: 2
            visible: content.appRows.length > 0
            Repeater { id: resultsRepeater; model: content.appRows; delegate: rowComp }
        }

        Text {
            width: parent.width
            visible: content.query.length > 0 && content.appRows.length === 0
            text: "No results"
            color: content.theme.darkForeground
            font.pixelSize: 11
            horizontalAlignment: Text.AlignHCenter
            topPadding: 10
        }
    }
}
