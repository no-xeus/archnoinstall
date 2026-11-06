import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

// Per-app usage tracker behind the launcher's recent-apps row. Instantiated
// once in shell.qml (same pattern as NotificationState) and passed down to
// every LauncherPanel -> LauncherContent.
//
// Watches Hyprland's raw event stream, not the launcher itself, so apps
// opened any other way (terminal, another menu, autostart) count too:
//   - openwindow: +1 open, but only for an app's *first* window -- a second
//     browser window isn't a second "open".
//   - activewindow: focused time accrues to whichever app has focus.
// Window classes are mapped back to .desktop ids via list-apps.py's
// wmClass/id/exec fields (see _resolve); unmapped classes (org.quickshell,
// etc.) are ignored.
//
// Scores fade with a 7-day half-life (so usage from ~2 weeks ago is mostly
// gone), applied lazily: every entry stores its values as of `last`, and is
// decayed forward whenever it's touched or read.
//
// Also owns boundIds -- apps already reachable through a live Hyprland
// keybind (scripts/list-bound-apps.py), which the recent-apps row skips.
QtObject {
    id: root

    readonly property real halfLifeMs: 7 * 24 * 3600 * 1000
    // Longest single focus spell that gets credited -- a window left
    // focused under the lock screen / while away shouldn't win the row.
    readonly property real maxSpellMs: 30 * 60 * 1000

    // { id: { opens, activeMs, last } } -- values as of `last` (epoch ms).
    property var usage: ({})
    property var apps: []
    property var binds: []
    property var boundIds: ({})

    // Bumped on every usage change so bindings over topApps() re-evaluate.
    property int revision: 0

    // address -> desktop id ("" when unmapped), for "first window of this
    // app?" checks and resolving activewindowv2-less focus changes.
    property var _windows: ({})
    property string _focusedId: ""
    property real _focusStart: 0
    property real _spellCredited: 0

    function refresh() {
        root._appsProc.running = true
        root._bindsProc.running = true
    }

    function _decay(e, now) {
        const f = Math.pow(0.5, Math.max(0, now - e.last) / root.halfLifeMs)
        return { opens: e.opens * f, activeMs: e.activeMs * f, last: now }
    }

    function _bump(id, opens, activeMs) {
        if (!id) return
        const now = Date.now()
        const cur = root.usage[id] ? root._decay(root.usage[id], now) : { opens: 0, activeMs: 0, last: now }
        cur.opens += opens
        cur.activeMs += activeMs
        root.usage[id] = cur
        root.revision++
        root._persist()
    }

    function score(id) {
        const e = root.usage[id]
        if (!e) return 0
        const d = root._decay(e, Date.now())
        return d.opens + d.activeMs / 600000 // 10 focused minutes == 1 open
    }

    function topApps(apps, excludeIds, n) {
        return apps
            .filter(a => !excludeIds[a.id] && root.score(a.id) > 0.05)
            .sort((a, b) => root.score(b.id) - root.score(a.id))
            .slice(0, n)
    }

    function _lastSeg(id) {
        const parts = (id || "").split(".")
        return parts[parts.length - 1].toLowerCase()
    }

    // Execs shared by several entries (every Steam game's Exec is `steam`)
    // can't identify one app -- only unique ones are used for matching.
    function _uniqueExecs() {
        const count = {}
        for (const a of root.apps) if (a.exec) count[a.exec.toLowerCase()] = (count[a.exec.toLowerCase()] || 0) + 1
        return count
    }

    // Icon name for a window class, via the same class -> .desktop mapping
    // the tracker uses (WorkspacePanel's desktop tiles). Falls back to the
    // lowercased class itself, which is often an icon name too.
    function iconFor(cls) {
        const id = root._resolve(cls)
        const app = id ? root.apps.find(a => a.id === id) : null
        return app && app.icon ? app.icon : (cls || "").toLowerCase()
    }

    function _resolve(cls) {
        const c = (cls || "").toLowerCase()
        if (!c) return ""
        // Steam games: class steam_app_<appid>, .desktop Icon=steam_icon_<appid>.
        const steam = c.match(/^steam_app_(\d+)$/)
        if (steam) {
            const g = root.apps.find(a => a.icon === "steam_icon_" + steam[1])
            return g ? g.id : ""
        }
        const execs = root._uniqueExecs()
        const tests = [
            a => (a.wmClass || "").toLowerCase() === c,
            a => a.id.toLowerCase() === c,
            a => root._lastSeg(a.id) === c,
            a => a.exec && execs[a.exec.toLowerCase()] === 1 && a.exec.toLowerCase() === c,
        ]
        for (const t of tests) {
            const hit = root.apps.find(t)
            if (hit) return hit.id
        }
        return ""
    }

    function _computeBound() {
        const execs = root._uniqueExecs()
        const out = {}
        for (const a of root.apps) {
            const keys = [a.id.toLowerCase(), root._lastSeg(a.id), (a.name || "").toLowerCase(), (a.wmClass || "").toLowerCase()]
            if (a.exec && execs[a.exec.toLowerCase()] === 1) keys.push(a.exec.toLowerCase())
            for (const b of root.binds) {
                if ((a.cmd && b.cmd === a.cmd) || b.tokens.some(t => t && keys.includes(t.toLowerCase()))) {
                    out[a.id] = true
                    break
                }
            }
        }
        root.boundIds = out
    }

    // Credits the running focus spell up to now (capped at maxSpellMs per
    // spell), without ending it -- called on focus change and by the
    // periodic flush so a crash/restart loses at most a minute.
    function _flushFocus() {
        if (!root._focusedId || root._focusStart <= 0) return
        const total = Math.min(Date.now() - root._focusStart, root.maxSpellMs)
        const credit = total - root._spellCredited
        if (credit > 0) {
            root._spellCredited = total
            root._bump(root._focusedId, 0, credit)
        }
    }

    function _setFocus(id) {
        root._flushFocus()
        root._focusedId = id
        root._focusStart = Date.now()
        root._spellCredited = 0
    }

    property Connections _hypr: Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (event.name === "openwindow") {
                const f = event.parse(4) // addr, workspace, class, title
                const id = root._resolve(f[2])
                const firstWindow = id && !Object.values(root._windows).includes(id)
                root._windows[f[0]] = id
                if (firstWindow) root._bump(id, 1, 0)
            } else if (event.name === "closewindow") {
                delete root._windows[event.data]
            } else if (event.name === "activewindow") {
                const f = event.parse(2) // class, title
                const id = root._resolve(f[0])
                if (id !== root._focusedId) root._setFocus(id)
            }
        }
    }

    property Timer _flushTimer: Timer {
        interval: 60000
        running: true
        repeat: true
        onTriggered: root._flushFocus()
    }

    property Process _appsProc: Process {
        command: ["python3", Quickshell.env("HOME") + "/.config/quickshell/panels/scripts/list-apps.py"]
        stdout: StdioCollector {
            onStreamFinished: {
                try { root.apps = JSON.parse(text) } catch (e) { root.apps = [] }
                root._computeBound()
                // Seed the window map / focus once the class->id mapping
                // exists; windows opened before this shell started are
                // known, just never counted as "opens".
                if (!root._seeded) { root._seeded = true; root._clientsProc.running = true }
            }
        }
    }
    property bool _seeded: false

    property Process _bindsProc: Process {
        command: ["python3", Quickshell.env("HOME") + "/.config/quickshell/panels/scripts/list-bound-apps.py"]
        stdout: StdioCollector {
            onStreamFinished: {
                try { root.binds = JSON.parse(text) } catch (e) { root.binds = [] }
                root._computeBound()
            }
        }
    }

    property Process _clientsProc: Process {
        command: ["sh", "-c", "hyprctl clients -j; printf '\\036'; hyprctl activewindow -j"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parts = text.split("\x1e")
                    const clients = JSON.parse(parts[0])
                    const w = {}
                    for (const c of clients) w[c.address] = root._resolve(c.class)
                    root._windows = w
                    const active = JSON.parse(parts[1] || "{}")
                    if (active && active.class) root._setFocus(root._resolve(active.class))
                } catch (e) {
                    // hyprctl hiccup -- events will fill the map in as they come.
                }
            }
        }
    }

    property FileView _file: FileView {
        path: "file://" + Quickshell.env("HOME") + "/.local/state/quickshell/launcher-usage.json"
        watchChanges: false
        printErrors: false
        onLoaded: {
            try {
                // Merge rather than replace -- events may already have
                // bumped something before the file finished loading.
                const saved = JSON.parse(text())
                for (const id in saved) if (!root.usage[id]) root.usage[id] = saved[id]
                root.revision++
            } catch (e) {
                // Missing/corrupt -- start fresh.
            }
            root._loaded = true
        }
        onLoadFailed: root._loaded = true // first run
    }

    property Timer _persistTimer: Timer {
        interval: 2000
        onTriggered: root._persistNow()
    }

    function _persist() {
        root._persistTimer.restart()
    }

    // Never write before the saved file has been read back in -- an early
    // event would otherwise overwrite the whole history with just itself.
    property bool _loaded: false

    function _persistNow() {
        if (!root._loaded) { root._persistTimer.restart(); return }
        const now = Date.now()
        const out = {}
        for (const id in root.usage) {
            const d = root._decay(root.usage[id], now)
            if (d.opens + d.activeMs / 600000 >= 0.05) out[id] = root.usage[id] // prune faded entries
        }
        root.usage = out
        root._file.setText(JSON.stringify(out))
    }

    Component.onCompleted: root.refresh()
}
