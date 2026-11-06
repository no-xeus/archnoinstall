import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Widgets
import "workspaces"

// Per-monitor desktops (2026-09-27, replaces the global-number pins): every
// monitor has its own desktops 1..X. Hyprland only has global workspace
// ids, so monitor k (1-based, `layout` order = the bar's numbering) owns
// the ids (k-1)*10 + 1 .. (k-1)*10 + X -- DP-3 = 1..X, the second monitor
// = 11..1X. Inside this file a desktop is a key "MON:n" (see dkey), never a
// global id, so reordering monitors or changing X only renumbers ids at
// save time; apps stay on their desktop.
//
// Source of truth: ~/.local/state/quickshell/settings-desktops.json
//   { version: 3, stride: 10, monitors: [ { name, desc, count,
//     desktops: { "n": { apps: [...] } } } ] }
// Array order = monitor number. The bar (panels/panels/WorkspacePanel.qml)
// watches the same file. Every Save regenerates, atomically (tmp + mv):
//   ~/.config/hypr/workspaces.lua      persistent hl.workspace_rule per desktop
//   ~/.config/hypr/workspace-apps.lua  o.window rules for apps per desktop
//   ~/.config/hypr/desktops-data.lua   monitor table for hypr/desktops.lua
//                                       (hand-written: SUPER+N = desktop N of
//                                       the focused monitor, SUPER+F1..F4 =
//                                       focus monitor k, ...)
// then `hyprctl reload config-only`, moves open windows whose desktop got a
// new id (by address -- hl.dsp.workspace.change_id would keep the tiling
// but silently refuses persistent workspaces, checked 2026-09-27), fixes
// any desktop left on the wrong monitor (hl.dsp.workspace.move { workspace,
// monitor }) and shows `hyprctl configerrors`.
//
// Migration: without the state file, the old pins (workspaces.lua) + live
// workspaces + settings-workspace-apps.json are turned into a proposal:
// per monitor, the ids on it sorted -> desktops 1, 2, ... (live position
// wins over a pin, so windows stay on their screen). It's shown as a
// banner and only applied by Save; old files get a .bak-<date> copy.
//
// Apps per desktop: NOT called "workspace layout" -- Omarchy owns that term
// for a workspace's tiling algorithm (omarchy-hyprland-workspace-layout-
// toggle). Each app is either
//   - tile:  o.window(cls, { workspace = id }) -- opens there, tiled
//   - float: + float/size/move -- opens there at the drawn rectangle.
// Rules only affect NEW windows as they map. Window-class resolution: most
// .desktop files lack StartupWMClass, so a running app's class is read live
// from `hyprctl clients -j` (initialClass) and anchored; a not-running app
// falls back to an id-based guess, marked live/guess in the rule comment.
// Rects are in cells of a GRID_COLS x GRID_ROWS grid over the monitor's
// usable area (below the bar's `reserved` band), converted to pixels only
// when generating rules: `move` is monitor-relative (verified 2026-09-26:
// move {100,200} on DP-3 at x=1920 mapped at 2020,200) and does NOT account
// for reserved space by itself, so the band is added here. Edges are inset
// by gaps_out on screen borders and gaps_in inside, so floats line up the
// way tiled windows would.
Item {
    id: content
    property var theme: ({ background: "#1a1b26", darkBackground: "#13141c", lighterBackground: "#24283b", foreground: "#a9b1d6", darkForeground: "#565f89", accent: "#7aa2f7", selection: "#292e42", muted: "#414868", red: "#f7768e", orange: "#eb927b", yellow: "#e0af68", green: "#9ece6a", cyan: "#449dab", blue: "#7aa2f7", magenta: "#ad8ee6" })
    implicitHeight: mainCol.implicitHeight

    readonly property int gridCols: 48
    readonly property int gridRows: 28
    readonly property int stride: 10
    readonly property int maxDesktops: 10
    // Desktops given to a monitor seen for the first time.
    readonly property int newMonitorCount: 4

    property var monitors: []
    property string statusText: ""
    property int gapsIn: 5
    property int gapsOut: 10
    property int borderSize: 2

    readonly property string home: Quickshell.env("HOME")
    readonly property string stateFile: home + "/.local/state/quickshell/settings-desktops.json"
    readonly property string legacyAppsFile: home + "/.local/state/quickshell/settings-workspace-apps.json"
    property var installedApps: []
    // "MON:n" -> [{ appId, name, icon, class, resolvedFrom, mode, rect }]
    property var appAssignments: ({})
    property bool _appsLoaded: false
    // { ws, app, mode, rect } awaiting hyprctl clients -j to resolve a class
    property var pendingAdd: null

    // Saved monitor order + desktop counts, [{ name, desc, count }], and
    // unsaved edits of the same (null = none).
    property var savedLayout: []
    property var layoutDraft: null
    // Pending migration from global-number pins (null = none):
    // { map: { oldId: "MON:n" }, layout, lines: [text] }
    property var migration: null
    property var _legacyPins: null
    property var _legacyApps: null

    // UI selection.
    property string currentMonitor: ""
    property bool _monitorChosen: false
    property string currentWs: "" // "MON:n"
    property string selectedId: ""

    function refresh() {
        monitorsProc.running = true
        appsProc.running = true
        stateProc.running = true
        gapsProc.running = true
    }
    Component.onCompleted: refresh()

    // ---- desktops: keys, ids, layout --------------------------------------

    function dkey(mon, n) { return mon + ":" + n }
    function dmon(key) { return key.slice(0, key.lastIndexOf(":")) }
    function dnum(key) { return parseInt(key.slice(key.lastIndexOf(":") + 1)) }

    // Saved (or draft) monitors, plus connected ones not listed yet
    // (left to right, newMonitorCount desktops) -- they get rules on Save.
    readonly property var layout: {
        const out = (content.layoutDraft || content.savedLayout).map(m => Object.assign({}, m))
        const extra = content.monitors.filter(m => !out.some(o => o.name === m.name))
            .sort((a, b) => (a.x - b.x) || (a.y - b.y))
        for (const m of extra) out.push({ name: m.name, desc: m.description || "", count: content.newMonitorCount })
        return out
    }
    readonly property bool layoutDirty: content._appsLoaded
        && JSON.stringify(content.layout) !== JSON.stringify(content.savedLayout)

    // Global id of a desktop under a layout, 0 = no such desktop.
    function _idIn(layout, key) {
        const k = layout.findIndex(m => m.name === content.dmon(key))
        const n = content.dnum(key)
        return (k < 0 || !(n >= 1) || n > layout[k].count) ? 0 : k * content.stride + n
    }
    function wsIdOf(key) { return content._idIn(content.layout, key) }
    // Id the desktop has in Hyprland right now (saved layout, or the old
    // global number while a migration is pending).
    function liveIdOf(key) {
        if (content.migration) {
            for (const id in content.migration.map) if (content.migration.map[id] === key) return Number(id)
            return 0
        }
        return content._idIn(content.savedLayout, key)
    }
    // Live global id -> "MON:n" ("" = not one of ours). Loose on the count:
    // a desktop above X that still exists keeps its owner.
    function oldKeyOf(id) {
        if (content.migration) return content.migration.map[String(id)] || ""
        const k = Math.floor((id - 1) / content.stride), n = id - k * content.stride
        return (id > 0 && k < content.savedLayout.length) ? content.dkey(content.savedLayout[k].name, n) : ""
    }

    function monitorNum(name) {
        const i = content.layout.findIndex(m => m.name === name)
        return i >= 0 ? i + 1 : 0
    }
    function _monitor(name) {
        return content.monitors.find(m => m.name === name) || null
    }
    // Connected monitors in layout order.
    readonly property var sortedMonitors: content.layout.map(l => content._monitor(l.name)).filter(m => m)

    // Opens on the focused monitor.
    onMonitorsChanged: {
        if (!content._monitorChosen && content.monitors.length) {
            content._monitorChosen = true
            content.currentMonitor = (content.monitors.find(m => m.focused) || content.monitors[0]).name
        }
    }

    function desktopsFor(mon) {
        const l = content.layout.find(m => m.name === mon)
        const out = []
        for (let n = 1; l && n <= l.count; n++) out.push(content.dkey(mon, n))
        return out
    }
    readonly property var currentDesktops: content.desktopsFor(content.currentMonitor)
    onCurrentDesktopsChanged: {
        if (!content.currentDesktops.includes(content.currentWs))
            content.currentWs = content.currentDesktops.length ? content.currentDesktops[0] : ""
    }

    function desktopLabel(key) {
        return (content.monitorNum(content.dmon(key)) || "·") + "~Desktop" + content.dnum(key)
    }
    function desktopName(key) {
        return "desktop " + content.dnum(key) + " on " + content.dmon(key)
    }

    // Order/count edits go to layoutDraft, dropped again once equal to the
    // saved layout.
    function _setLayout(next) {
        content.layoutDraft = JSON.stringify(next) === JSON.stringify(content.savedLayout) ? null : next
    }
    // Lowest count allowed: the highest desktop with apps on it.
    function minCount(mon) {
        let n = 1
        for (const key in content.workingAll) if (content.dmon(key) === mon) n = Math.max(n, content.dnum(key))
        return n
    }
    function setCount(mon, count) {
        const next = content.layout.map(m => Object.assign({}, m))
        const m = next.find(x => x.name === mon)
        if (!m) return
        const lo = content.minCount(mon)
        if (count < lo) { content.statusText = "Desktop " + lo + " has apps -- clear it first to go below " + lo + "."; return }
        m.count = Math.max(1, Math.min(content.maxDesktops, count))
        content._setLayout(next)
    }
    // Renumber a monitor (swap with its neighbor in the order).
    function moveMonitor(mon, dir) {
        const next = content.layout.map(m => Object.assign({}, m))
        const i = next.findIndex(m => m.name === mon), j = i + dir
        if (i < 0 || j < 0 || j >= next.length) return
        const t = next[i]; next[i] = next[j]; next[j] = t
        content._setLayout(next)
    }

    // Logical geometry + usable area (minus Waybar's reserved band) of a
    // monitor; disconnected falls back to the first monitor, then to a
    // plain 1080p screen so the canvas still has a shape.
    function geom(name) {
        const m = content._monitor(name) || content.sortedMonitors[0] || null
        const s = m ? (m.scale || 1) : 1
        const W = m ? Math.round(m.width / s) : 1920, H = m ? Math.round(m.height / s) : 1080
        const r = (m && m.reserved) ? m.reserved : [0, 0, 0, 0] // left, top, right, bottom
        return { name: m ? m.name : "", W: W, H: H, L: r[0], T: r[1], R: r[2], B: r[3], uw: W - r[0] - r[2], uh: H - r[1] - r[3] }
    }

    // Gap + border inset of each edge of a grid rect: gaps_out on screen
    // edges, gaps_in inside, plus the border -- window size/position exclude
    // the border, the same as tiled windows (checked against a tiled kitty:
    // right half of 1080p at x = 960 + gaps_in 5 + border 2 = 967).
    function _insets(rect) {
        const b = content.borderSize
        return {
            x0: (rect.x === 0 ? content.gapsOut : content.gapsIn) + b,
            y0: (rect.y === 0 ? content.gapsOut : content.gapsIn) + b,
            x1: (rect.x + rect.w === content.gridCols ? content.gapsOut : content.gapsIn) + b,
            y1: (rect.y + rect.h === content.gridRows ? content.gapsOut : content.gapsIn) + b,
        }
    }
    // Grid rect -> monitor-relative pixel rect with gaps applied.
    function rectToPx(rect, g) {
        const ins = content._insets(rect)
        const gx0 = ins.x0, gy0 = ins.y0, gx1 = ins.x1, gy1 = ins.y1
        const x0 = g.L + rect.x / content.gridCols * g.uw, x1 = g.L + (rect.x + rect.w) / content.gridCols * g.uw
        const y0 = g.T + rect.y / content.gridRows * g.uh, y1 = g.T + (rect.y + rect.h) / content.gridRows * g.uh
        return { x: Math.round(x0 + gx0), y: Math.round(y0 + gy0), w: Math.round(x1 - x0 - gx0 - gx1), h: Math.round(y1 - y0 - gy0 - gy1) }
    }
    // Monitor-relative pixel rect (a live window) -> nearest grid rect.
    function pxToRect(px, g) {
        const x0 = Math.round((px.x - g.L) / g.uw * content.gridCols)
        const y0 = Math.round((px.y - g.T) / g.uh * content.gridRows)
        const x1 = Math.round((px.x + px.w - g.L) / g.uw * content.gridCols)
        const y1 = Math.round((px.y + px.h - g.T) / g.uh * content.gridRows)
        const w = Math.max(2, Math.min(content.gridCols, x1 - x0)), h = Math.max(2, Math.min(content.gridRows, y1 - y0))
        return { x: Math.max(0, Math.min(content.gridCols - w, x0)), y: Math.max(0, Math.min(content.gridRows - h, y0)), w: w, h: h }
    }

    Process {
        id: monitorsProc
        command: ["hyprctl", "monitors", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                try { content.monitors = JSON.parse(text) } catch (e) { content.monitors = [] }
                content._maybeMigrate()
            }
        }
    }

    Process {
        id: gapsProc
        command: ["bash", "-c", "hyprctl getoption general:gaps_in -j; echo; hyprctl getoption general:gaps_out -j; echo; hyprctl getoption general:border_size -j"]
        stdout: StdioCollector {
            onStreamFinished: {
                const nums = [], re = /"css":\s*"(\d+)/g // no String.matchAll in QML's JS
                let m
                while ((m = re.exec(text)) !== null) nums.push(parseInt(m[1]))
                if (nums.length === 2) { content.gapsIn = nums[0]; content.gapsOut = nums[1] }
                const b = text.match(/"int":\s*(\d+)/)
                if (b) content.borderSize = parseInt(b[1])
            }
        }
    }

    // ---- load / migrate -----------------------------------------------------

    function _normEntries(list) {
        return (Array.isArray(list) ? list : []).map(e => Object.assign({ mode: "tile", rect: null }, e))
    }

    Process {
        id: stateProc
        command: ["cat", content.stateFile]
        stdout: StdioCollector {
            onStreamFinished: {
                let parsed = null
                try { parsed = JSON.parse(text) } catch (e) {}
                if (!parsed || parsed.version !== 3 || !Array.isArray(parsed.monitors)) {
                    // No state yet: build a migration from the old files.
                    legacyPinsProc.running = true
                    legacyAppsProc.running = true
                    return
                }
                const layout = [], apps = {}
                for (const m of parsed.monitors) {
                    if (!m || typeof m.name !== "string") continue
                    layout.push({ name: m.name, desc: m.desc || "", count: Math.max(1, Math.min(content.maxDesktops, m.count | 0)) })
                    for (const n in (m.desktops || {})) {
                        const list = content._normEntries((m.desktops[n] || {}).apps)
                        if (list.length) apps[content.dkey(m.name, n)] = list
                    }
                }
                content.savedLayout = layout
                content.appAssignments = apps
                content._appsLoaded = true
            }
        }
    }

    // Old format, read only for the migration.
    Process {
        id: legacyPinsProc
        command: ["cat", content.home + "/.config/hypr/workspaces.lua"]
        stdout: StdioCollector {
            onStreamFinished: {
                const next = {}
                const re = /hl\.workspace_rule\(\{([^}]*)\}\)/g
                let m
                while ((m = re.exec(text)) !== null) {
                    const ws = m[1].match(/workspace\s*=\s*"(\d+)"/)
                    const mon = m[1].match(/monitor\s*=\s*"([^"]+)"/)
                    if (ws && mon) next[ws[1]] = mon[1]
                }
                content._legacyPins = next
                content._maybeMigrate()
            }
        }
    }
    Process {
        id: legacyAppsProc
        command: ["cat", content.legacyAppsFile]
        stdout: StdioCollector {
            onStreamFinished: {
                // v2 { version, apps }, v1 { workspaceCount, apps }, v0 bare map.
                let apps = {}
                try {
                    const parsed = JSON.parse(text)
                    if (parsed && typeof parsed === "object")
                        apps = (parsed.apps && typeof parsed.apps === "object") ? parsed.apps : parsed
                } catch (e) {}
                const next = {}
                for (const ws in apps) if (/^\d+$/.test(ws) && Array.isArray(apps[ws])) next[ws] = content._normEntries(apps[ws])
                content._legacyApps = next
                content._maybeMigrate()
            }
        }
    }

    // Old global ids -> per-monitor desktops. Where an id lives: its live
    // monitor (windows stay on their screen), else its pin, else the first
    // monitor. Monitor order: lowest pin, then lowest live id, then x --
    // the numbering the bar used until now.
    function _maybeMigrate() {
        if (content._appsLoaded || content._legacyPins === null || content._legacyApps === null || !content.monitors.length) return
        const pins = content._legacyPins, legacyApps = content._legacyApps
        const names = content.monitors.map(m => m.name)
        const live = Hyprland.workspaces.values.filter(w => w.id > 0 && w.monitor && names.includes(w.monitor.name))
        const home = {}
        for (const w of live) home[String(w.id)] = w.monitor.name
        for (const id in pins) if (!home[id]) home[id] = names.includes(pins[id]) ? pins[id] : names[0]
        for (const id in legacyApps) if (!home[id]) home[id] = names[0]

        const rank = mon => {
            const p = Object.keys(pins).filter(id => pins[id] === mon.name).map(Number)
            const l = live.filter(w => w.monitor.name === mon.name).map(w => w.id)
            return [p.length ? Math.min(...p) : Infinity, l.length ? Math.min(...l) : Infinity]
        }
        const order = content.monitors.slice().sort((a, b) => {
            const ra = rank(a), rb = rank(b)
            return (ra[0] - rb[0]) || (ra[1] - rb[1]) || (a.x - b.x) || (a.y - b.y)
        })

        const layout = [], map = {}, apps = {}, lines = []
        for (const mon of order) {
            const ids = Object.keys(home).filter(id => home[id] === mon.name).map(Number).sort((a, b) => a - b)
                .slice(0, content.maxDesktops)
            layout.push({ name: mon.name, desc: mon.description || "", count: Math.max(1, ids.length) })
            const parts = []
            ids.forEach((id, i) => {
                const key = content.dkey(mon.name, i + 1)
                map[String(id)] = key
                if (legacyApps[String(id)]) apps[key] = legacyApps[String(id)]
                const w = live.find(x => x.id === id)
                const nw = w ? w.toplevels.values.length : 0
                parts.push(id + " → " + (i + 1) + (nw ? " (" + nw + " window" + (nw === 1 ? "" : "s") + ")" : ""))
            })
            lines.push("Monitor " + layout.length + " " + mon.name + ": " + (parts.length ? parts.join(", ") : "desktop 1 (new)"))
        }
        content.migration = { map: map, layout: layout, lines: lines }
        content.savedLayout = []
        content.layoutDraft = layout
        content.appAssignments = apps
        content._appsLoaded = true
        content.statusText = "Per-monitor desktops: review the proposal above, then Save to apply it."
    }

    // ---- apps per desktop ----------------------------------------------------

    Process {
        id: appsProc
        command: ["python3", Quickshell.env("HOME") + "/.config/quickshell/panels/scripts/list-apps.py"]
        stdout: StdioCollector {
            onStreamFinished: {
                try { content.installedApps = JSON.parse(text) } catch (e) { content.installedApps = [] }
            }
        }
    }

    Process {
        id: clientsProc
        command: ["hyprctl", "clients", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                let clients = []
                try { clients = JSON.parse(text) } catch (e) { clients = [] }
                if (content.pendingAdd) {
                    const p = content.pendingAdd
                    content.pendingAdd = null
                    content._commitAppAssignment(p.ws, p.app, content.resolveClass(p.app, clients), p.mode, p.rect)
                }
            }
        }
    }

    function _escapeRegex(s) {
        return s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")
    }

    function resolveClass(app, clients) {
        const idNorm = (app.id || "").toLowerCase()
        const nameNorm = (app.name || "").toLowerCase()
        const wmNorm = (app.wmClass || "").toLowerCase()
        for (const c of clients) {
            const cls = (c.initialClass || c.class || "").toLowerCase()
            if (cls && (cls === wmNorm || cls === idNorm || cls === nameNorm || cls === content._lastSeg(app.id)))
                return { className: "^" + content._escapeRegex(c.initialClass || c.class) + "$", resolvedFrom: "live" }
        }
        for (const c of clients) {
            const cls = c.initialClass || c.class || ""
            const clsNorm = cls.toLowerCase()
            if (clsNorm.length > 0 && (clsNorm.includes(idNorm) || idNorm.includes(clsNorm) || clsNorm.includes(nameNorm))) {
                return { className: "^" + content._escapeRegex(cls) + "$", resolvedFrom: "live" }
            }
        }
        if (app.wmClass) return { className: "^" + content._escapeRegex(app.wmClass) + "$", resolvedFrom: "desktop" }
        return { className: app.id, resolvedFrom: "guess" }
    }

    // Window class -> .desktop app, same order as panels/panels/AppUsage.qml
    // _resolve (StartupWMClass, id, last dotted id segment, unique exec).
    function _lastSeg(id) {
        const parts = (id || "").split(".")
        return parts[parts.length - 1].toLowerCase()
    }
    function appForClass(cls) {
        const c = (cls || "").toLowerCase()
        if (!c) return null
        const apps = content.installedApps
        const steam = c.match(/^steam_app_(\d+)$/)
        if (steam) return apps.find(a => a.icon === "steam_icon_" + steam[1]) || null
        const count = {}
        for (const a of apps) if (a.exec) count[a.exec.toLowerCase()] = (count[a.exec.toLowerCase()] || 0) + 1
        const tests = [
            a => (a.wmClass || "").toLowerCase() === c,
            a => a.id.toLowerCase() === c,
            a => content._lastSeg(a.id) === c,
            a => a.exec && count[a.exec.toLowerCase()] === 1 && a.exec.toLowerCase() === c,
        ]
        for (const t of tests) {
            const hit = apps.find(t)
            if (hit) return hit
        }
        return null
    }

    // ---- live layout: drafts, follow, apply, save --------------------------
    //
    // Nothing below writes to disk except saveAll(). Every edit goes to
    // `drafts` (ws -> entries, same shape as appAssignments plus `pending`);
    // a desktop only has a draft while it differs from the saved layout or
    // has pending edits (_setWorking drops clean ones), so drafts' keys are
    // exactly the desktops with unsaved changes.
    //
    // Live follow (windows -> canvas): while `live` is on, the current
    // desktop's windows are polled (resize has no Hyprland event) and kept
    // in `liveWins` (appId -> address/floating/rect/monitor). Layout entries
    // with an open window show its real geometry and follow its floating
    // state; open windows that aren't in the layout show as "+ name"
    // outlines to click-add -- never auto-added, or removing an open app
    // would undo itself on the next poll.
    // Canvas -> windows: edits to an app with an open window mark the entry
    // `pending` (orange); "Apply to windows" moves the real windows (tiled
    // ones are floated first) through Lua dispatchers by address. Verified
    // 2026-09-26: hl.dsp.window.move({ x, y, window }) takes GLOBAL layout
    // coords (unlike the window rule's monitor-relative `move`),
    // hl.dsp.window.resize({ x, y, window }) is the size.
    property var drafts: ({})
    property var liveWins: ({})
    property bool live: true
    // Off = the canvas shows the layout itself, not the windows' state.
    onLiveChanged: if (content.live) pollSoon.restart(); else content.liveWins = ({})
    readonly property int dirtyCount: Object.keys(content.drafts).length

    function _rectEq(a, b) {
        return !!a && !!b && a.x === b.x && a.y === b.y && a.w === b.w && a.h === b.h
    }
    // Saved-shape comparison: a tiled app's rect doesn't matter.
    function _sig(list) {
        return JSON.stringify((list || []).map(e => [e.appId, e.class, e.mode || "tile",
            (e.mode === "float" && e.rect) ? [e.rect.x, e.rect.y, e.rect.w, e.rect.h] : null]).sort())
    }
    function _working() {
        const out = {}
        const keys = Object.keys(content.appAssignments).concat(Object.keys(content.drafts))
        for (const k of keys) {
            const src = content.drafts[k] !== undefined ? content.drafts[k] : content.appAssignments[k]
            if (src && src.length) out[k] = src.map(e => Object.assign({}, e))
        }
        return out
    }
    function _setWorking(next) {
        const d = {}
        const keys = Object.keys(next).concat(Object.keys(content.appAssignments), Object.keys(content.drafts))
        for (const k of keys) {
            const w = next[k] || []
            if (content._sig(w) !== content._sig(content.appAssignments[k]) || w.some(e => e.pending)) d[k] = w
        }
        content.drafts = d
    }
    // Pending = the entry's placement differs from its open window's.
    function _markPending(e) {
        const lw = content.liveWins[e.appId]
        e.pending = !!lw && ((e.mode === "float") !== lw.floating || (e.mode === "float" && !content._rectEq(e.rect, lw.rect)))
    }

    // mode "float" needs a rect; "tile" keeps any rect it already had so
    // flipping back to float restores the last drawn placement.
    function requestAddApp(ws, app, mode, rect) {
        if (!ws) { content.statusText = "Add a desktop first (+)."; return }
        content.pendingAdd = { ws: ws, app: app, mode: mode || "tile", rect: rect || null }
        clientsProc.running = true
    }

    // An app lives on one desktop only: adding it elsewhere moves it.
    function _place(next, ws, entry) {
        let movedFrom = ""
        for (const key in next) {
            const idx = next[key].findIndex(e => e.appId === entry.appId)
            if (idx === -1) continue
            if (!entry.rect && next[key][idx].rect) entry.rect = next[key][idx].rect
            next[key].splice(idx, 1)
            if (next[key].length === 0) delete next[key]
            if (key !== ws) movedFrom = key
        }
        if (!next[ws]) next[ws] = []
        next[ws].push(entry)
        return movedFrom
    }

    function _commitAppAssignment(ws, app, resolved, mode, rect) {
        const next = content._working()
        const movedFrom = content._place(next, ws, {
            appId: app.id, name: app.name, icon: app.icon,
            class: resolved.className, resolvedFrom: resolved.resolvedFrom,
            mode: mode, rect: rect,
        })
        const entry = next[ws].find(e => e.appId === app.id)
        if (entry.mode === "float" && !entry.rect) entry.rect = { x: 0, y: 0, w: content.gridCols, h: content.gridRows }
        if (ws === content.currentWs) content._markPending(entry)
        content._setWorking(next)
        content.selectedId = app.id
        content.statusText = (movedFrom !== "" ? "Moved " + app.name + " from " + content.desktopName(movedFrom) + " to " : "Added " + app.name + " to ")
            + content.desktopName(ws) + (entry.mode === "float" ? " (floating)" : " (tiled)") + " -- not saved yet."
    }

    // Open window that isn't in the layout ("+ name" outline): add it as
    // it is now, so nothing is pending.
    function addLiveWindow(appId) {
        const lw = content.liveWins[appId]
        if (!lw) return
        const next = content._working()
        content._place(next, content.currentWs, {
            appId: appId, name: lw.name, icon: lw.icon,
            class: "^" + content._escapeRegex(lw.cls) + "$", resolvedFrom: "live",
            mode: lw.floating ? "float" : "tile", rect: lw.rect,
        })
        content._setWorking(next)
        content.selectedId = appId
        content.statusText = "Added " + lw.name + " to the layout -- not saved yet."
    }

    // patch: { mode?, rect? }
    function updatePlacement(ws, appId, patch) {
        const next = content._working()
        const e = (next[ws] || []).find(x => x.appId === appId)
        if (!e) return
        // Starting point for a tiled app switched to float: where its
        // window is now, else its last rect, else centered.
        if (patch.mode === "float" && !patch.rect && content.liveWins[appId] && ws === content.currentWs)
            e.rect = content.liveWins[appId].rect
        Object.assign(e, patch)
        if (e.mode === "float" && !e.rect) e.rect = { x: 8, y: 5, w: 32, h: 18 }
        if (ws === content.currentWs) content._markPending(e)
        content._setWorking(next)
    }

    function removeAppFromWorkspace(ws, appId) {
        const next = content._working()
        if (next[ws]) {
            next[ws] = next[ws].filter(e => e.appId !== appId)
            if (next[ws].length === 0) delete next[ws]
        }
        if (content.selectedId === appId) content.selectedId = ""
        content._setWorking(next)
        content.statusText = "Removed from " + content.desktopName(ws) + " -- not saved yet."
    }

    function clearDesktop(ws) {
        const next = content._working()
        delete next[ws]
        content.selectedId = ""
        content._setWorking(next)
        content.statusText = "Cleared " + content.desktopName(ws) + " -- not saved yet."
    }

    // "Float all": every open window on the desktop becomes (or stays) a
    // layout entry floating at its current geometry; tiled ones are pending
    // until applied. One entry per app -- liveWins keeps the largest window.
    function captureDesktop(ws) {
        const ids = Object.keys(content.liveWins)
        if (ids.length === 0) { content.statusText = "No windows open on " + content.desktopName(ws) + "."; return }
        const next = content._working()
        for (const id of ids) {
            const lw = content.liveWins[id]
            const old = (next[ws] || []).find(e => e.appId === id)
            content._place(next, ws, {
                appId: id, name: old ? old.name : lw.name, icon: old ? old.icon : lw.icon,
                class: old ? old.class : "^" + content._escapeRegex(lw.cls) + "$", resolvedFrom: old ? old.resolvedFrom : "live",
                mode: "float", rect: lw.rect, pending: !lw.floating,
            })
        }
        content._setWorking(next)
        content.selectedId = ""
        content.statusText = "Set " + ids.length + " open app" + (ids.length === 1 ? "" : "s") + " to float at their current geometry -- Apply to float the tiled ones now, Save to keep."
    }

    // Canvas -> windows, for the current desktop's pending entries.
    function applyToWindows() {
        const ws = content.currentWs
        const next = content._working()
        const exprs = []
        let n = 0
        for (const e of (next[ws] || [])) {
            const lw = content.liveWins[e.appId]
            if (!e.pending || !lw) continue
            const w = 'window = "address:' + lw.address + '"'
            if (e.mode === "float") {
                const m = content._monitor(lw.monitor) || content.sortedMonitors[0]
                const px = content.rectToPx(e.rect, content.geom(m ? m.name : ""))
                if (!lw.floating) exprs.push('hl.dsp.window.float({ ' + w + ', action = "enable" })')
                exprs.push("hl.dsp.window.resize({ x = " + px.w + ", y = " + px.h + ", " + w + " })")
                exprs.push("hl.dsp.window.move({ x = " + ((m ? m.x : 0) + px.x) + ", y = " + ((m ? m.y : 0) + px.y) + ", " + w + " })")
            } else if (lw.floating) {
                exprs.push('hl.dsp.window.float({ ' + w + ', action = "disable" })')
            }
            e.pending = false
            n++
        }
        if (n === 0) return
        Quickshell.execDetached(["hyprctl", "--batch", exprs.map(x => "dispatch " + x).join(" ; ")])
        content._setWorking(next)
        content.statusText = "Moved " + n + " window" + (n === 1 ? "" : "s") + ". Save to keep it for next time."
        pollSoon.restart()
    }

    // Back to the saved state (or the untouched migration proposal). Live
    // follow is paused too -- otherwise the next poll would pull the
    // windows' current state straight back in.
    function revertAll() {
        content.drafts = {}
        content.layoutDraft = content.migration ? content.migration.layout : null
        content.live = false
        content.selectedId = ""
        content.statusText = "Reverted to the saved layout. Live follow paused -- turn it back on to track the windows again."
    }

    // ---- follow --------------------------------------------------------------

    readonly property bool _pollActive: content.live && content.currentWs !== "" && content.visible
        && !!content.Window.window && content.Window.window.visible
    Timer { id: pollTimer; interval: 600; repeat: true; running: content._pollActive; triggeredOnStart: true; onTriggered: content._poll() }
    Timer { id: pollSoon; interval: 120; onTriggered: content._poll() }
    function _poll() {
        if (content._pollActive && !pollProc.running) pollProc.running = true
    }
    onCurrentWsChanged: { content.selectedId = ""; content.liveWins = ({}); pollSoon.restart() }
    Connections {
        target: Hyprland
        enabled: content._pollActive
        function onRawEvent(event) {
            if (["openwindow", "closewindow", "movewindow", "movewindowv2", "changefloatingmode", "workspace", "focusedmon"].includes(event.name))
                pollSoon.restart()
        }
    }
    Process {
        id: pollProc
        command: ["hyprctl", "clients", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                let clients = []
                try { clients = JSON.parse(text) } catch (e) { return }
                content._follow(clients)
            }
        }
    }

    function _follow(clients) {
        const ws = content.currentWs
        if (!ws || !content.live) return
        const entries = (content._working()[ws] || [])
        // org.quickshell = this Settings window, never part of a layout.
        const wins = clients.filter(c => c.workspace && c.workspace.id === content.liveIdOf(ws) && c.mapped && !c.hidden
                && (c.initialClass || c.class) && (c.initialClass || c.class) !== "org.quickshell")
            .sort((a, b) => a.size[0] * a.size[1] - b.size[0] * b.size[1]) // largest last, wins
        const map = {}
        for (const c of wins) {
            const cls = c.initialClass || c.class
            // Layout entry first (its class rule matches this window), then
            // the .desktop app for the class, then the bare class.
            const byRule = entries.find(e => { try { return new RegExp(e.class).test(cls) } catch (x) { return false } })
            const app = byRule ? null : content.appForClass(cls)
            const id = byRule ? byRule.appId : (app ? app.id : cls)
            const cm = content.monitors.find(m => m.id === c.monitor) || null
            const cg = content.geom(cm ? cm.name : "")
            map[id] = {
                address: c.address, floating: !!c.floating, monitor: cm ? cm.name : "", cls: cls,
                name: byRule ? byRule.name : (app ? app.name : (c.initialTitle || cls)),
                icon: byRule ? byRule.icon : (app ? app.icon : cls.toLowerCase()),
                rect: content.pxToRect({ x: c.at[0] - (cm ? cm.x : 0), y: c.at[1] - (cm ? cm.y : 0), w: c.size[0], h: c.size[1] }, cg),
            }
        }
        if (JSON.stringify(map) !== JSON.stringify(content.liveWins)) content.liveWins = map

        // Layout entries follow their open window (unless edited here).
        const next = content._working()
        let changed = false
        for (const e of (next[ws] || [])) {
            const lw = map[e.appId]
            if (!lw || e.pending) continue
            if (lw.floating && (e.mode !== "float" || !content._rectEq(e.rect, lw.rect))) {
                e.mode = "float"; e.rect = lw.rect; changed = true
            } else if (!lw.floating && e.mode === "float") {
                e.mode = "tile"; changed = true
            }
        }
        if (changed) content._setWorking(next)
    }

    // ---- save: state JSON + generated Lua, reload, fix up live state ------

    function _luaStr(s) {
        return '"' + String(s).replace(/\\/g, "\\\\").replace(/"/g, '\\"') + '"'
    }
    function _fix(n) {
        return Number(n.toFixed(4))
    }

    function floatRule(key, e) {
        const mon = content._monitor(content.dmon(key))
        if (mon) {
            const p = content.rectToPx(e.rect, content.geom(mon.name))
            return { size: "{ " + p.w + ", " + p.h + " }", move: "{ " + p.x + ", " + p.y + " }" }
        }
        // Monitor disconnected right now: expressions, so the rule still
        // fits whichever screen the desktop falls back to.
        const g = content.geom("")
        const r = e.rect, C = content.gridCols, R = content.gridRows
        const uw = "(monitor_w-" + (g.L + g.R) + ")", uh = "(monitor_h-" + (g.T + g.B) + ")"
        const ins = content._insets(r)
        const gx0 = ins.x0, gy0 = ins.y0, gx1 = ins.x1, gy1 = ins.y1
        return {
            size: '{ "(' + uw + "*" + content._fix(r.w / C) + "-" + (gx0 + gx1) + ')", "(' + uh + "*" + content._fix(r.h / R) + "-" + (gy0 + gy1) + ')" }',
            move: '{ "(' + (g.L + gx0) + "+" + uw + "*" + content._fix(r.x / C) + ')", "(' + (g.T + gy0) + "+" + uh + "*" + content._fix(r.y / R) + ')" }',
        }
    }

    readonly property var _generatedHeader: [
        "-- Generated by Omarchy Settings (Quickshell), Workspaces section.",
        "-- Source of truth: ~/.local/state/quickshell/settings-desktops.json --",
        "-- this file is rewritten wholesale on every Save there; edit the JSON",
        "-- (or use the Settings app) if you want changes to stick.",
    ]

    function _stateJson(layout, apps) {
        return JSON.stringify({ version: 3, stride: content.stride, monitors: layout.map(m => {
            const desktops = {}
            for (const key in apps) if (content.dmon(key) === m.name) desktops[String(content.dnum(key))] = { apps: apps[key] }
            return { name: m.name, desc: m.desc || "", count: m.count, desktops: desktops }
        }) }, null, 1)
    }

    function _workspacesLua(layout) {
        const lines = content._generatedHeader.concat([
            "-- Per-monitor desktops: monitor k owns the global workspace ids",
            "-- (k-1)*" + content.stride + " + 1..X, all persistent so every desktop always exists;",
            "-- desktop 1 is the one a monitor shows at startup. Keybinds for these",
            "-- live in hypr/desktops.lua.",
            "",
        ])
        layout.forEach((m, k) => {
            lines.push("-- Monitor " + (k + 1) + ": " + m.name + (m.desc ? " (" + m.desc + ")" : "") + ", desktops 1-" + m.count)
            for (let n = 1; n <= m.count; n++)
                lines.push("hl.workspace_rule({ workspace = \"" + (k * content.stride + n) + "\", monitor = " + content._luaStr(m.name)
                    + ", persistent = true" + (n === 1 ? ", default = true" : "") + " })")
            lines.push("")
        })
        return lines.join("\n")
    }

    function _appsLua(layout, apps) {
        const lines = content._generatedHeader.concat([
            "-- Apps per desktop. Rules only affect NEW windows as they map;",
            "-- already-open windows are never retroactively moved. Floating",
            "-- placements: size/move in logical px, move relative to the monitor,",
            "-- below the bar, gaps applied.",
            "",
        ])
        layout.forEach((m, k) => {
            for (let n = 1; n <= m.count; n++) {
                const key = content.dkey(m.name, n), id = k * content.stride + n
                const entries = apps[key] || []
                if (!entries.length) continue
                lines.push("-- Monitor " + (k + 1) + " " + m.name + ", desktop " + n + " (workspace " + id + ")")
                for (const e of entries) {
                    let rules = 'workspace = "' + id + '"'
                    if (e.mode === "float" && e.rect) {
                        const f = content.floatRule(key, e)
                        rules += ", float = true, size = " + f.size + ", move = " + f.move
                    }
                    lines.push("o.window(" + content._luaStr(e.class) + ", { " + rules + " }) -- "
                        + e.appId + " (" + e.resolvedFrom + ", " + (e.mode || "tile") + ")")
                }
                lines.push("")
            }
        })
        return lines.join("\n")
    }

    function _dataLua(layout) {
        const lines = content._generatedHeader.concat([
            "-- Monitor order + desktop counts for hypr/desktops.lua.",
            "",
            "return {",
            "  stride = " + content.stride + ",",
            "  monitors = {",
        ])
        layout.forEach((m, k) => lines.push("    { name = " + content._luaStr(m.name) + ", base = " + (k * content.stride) + ", count = " + m.count + " },"))
        lines.push("  },", "}", "")
        return lines.join("\n")
    }

    property bool saving: false
    property var _saveCtx: null
    readonly property bool anyUnsaved: content.dirtyCount > 0 || content.layoutDirty || content.migration !== null

    function saveAll() {
        if (!content._appsLoaded || content.saving) return
        content.saving = true
        content.statusText = "Saving…"
        saveProbeProc.running = true
    }
    Process {
        id: saveProbeProc
        command: ["bash", "-c", "hyprctl clients -j; echo '@@'; hyprctl cursorpos -j; echo '@@'; hyprctl monitors -j"]
        stdout: StdioCollector { onStreamFinished: content._save(text) }
    }

    function _save(text) {
        let clients, cursor, mons
        try {
            const p = text.split("@@")
            clients = JSON.parse(p[0]); cursor = JSON.parse(p[1]); mons = JSON.parse(p[2])
        } catch (e) {
            content.saving = false
            content.statusText = "Save failed: couldn't read Hyprland's state."
            return
        }
        const layout = content.layout
        const working = content._working()
        const apps = {}
        for (const key in working) {
            const list = working[key].map(e => { const c = Object.assign({}, e); delete c.pending; return c })
            if (list.length) apps[key] = list
        }
        // Open windows whose desktop gets a new id -- or no longer exists
        // (above the new count: they go to the monitor's last desktop).
        const moves = []
        for (const c of clients) {
            const id = c.workspace ? c.workspace.id : 0
            const key = id > 0 ? content.oldKeyOf(id) : ""
            if (!key) continue
            const k = layout.findIndex(m => m.name === content.dmon(key))
            if (k < 0) continue
            const nid = k * content.stride + Math.min(content.dnum(key), layout[k].count)
            if (nid !== id) moves.push('dispatch hl.dsp.window.move({ workspace = "' + nid + '", follow = false, window = "address:' + c.address + '" })')
        }
        const focused = mons.find(m => m.focused)
        content._saveCtx = { layout: layout, apps: apps, migrating: content.migration !== null,
            focused: focused ? focused.name : "", cursor: cursor, moved: moves.length }
        const hypr = content.home + "/.config/hypr/"
        saveProc.command = ["bash", "-c", content._saveScript, "bash",
            content.migration ? "1" : "", moves.join(" ; "),
            content.stateFile, content._stateJson(layout, apps),
            hypr + "workspaces.lua", content._workspacesLua(layout),
            hypr + "workspace-apps.lua", content._appsLua(layout, apps),
            hypr + "desktops-data.lua", content._dataLua(layout)]
        saveProc.running = true
    }

    // $1 = backup old files first (migration), $2 = window-move batch, then
    // path/content pairs. Rules before moves: the reload creates the
    // persistent desktops on their monitors, so moved windows land there.
    // Prints "@@OK" + configerrors, or "@@FAIL <why>".
    readonly property string _saveScript: `
        backup="$1"; batch="$2"; shift 2
        if [ -n "$backup" ]; then
            d=$(date +%F)
            for f in "$HOME/.config/hypr/workspaces.lua" "$HOME/.config/hypr/workspace-apps.lua"; do
                [ -f "$f" ] && cp -n "$f" "$f.bak-$d"
            done
        fi
        mkdir -p "$HOME/.local/state/quickshell"
        while [ $# -ge 2 ]; do
            printf "%s" "$2" > "$1.tmp" && mv -f "$1.tmp" "$1" || { echo "@@FAIL writing $1"; exit 0; }
            shift 2
        done
        hyprctl reload config-only >/dev/null || { echo "@@FAIL hyprctl reload"; exit 0; }
        sleep 0.3
        [ -n "$batch" ] && hyprctl --batch "$batch" >/dev/null
        echo "@@OK"
        hyprctl configerrors
    `
    Process {
        id: saveProc
        stdout: StdioCollector {
            onStreamFinished: {
                const out = text.trim()
                if (!out.startsWith("@@OK")) {
                    content.saving = false
                    content.statusText = "Save failed: " + (out.replace(/^@@FAIL\s*/, "") || "no output")
                    return
                }
                const ctx = content._saveCtx
                content._saveErrors = out.slice(4).trim()
                content.savedLayout = ctx.layout
                content.layoutDraft = null
                content.migration = null
                content.appAssignments = ctx.apps
                content.drafts = {}
                postProc.running = true
            }
        }
    }
    property string _saveErrors: ""

    // After the reload: desktops sitting on the wrong monitor go home, a
    // monitor showing a desktop that isn't its own shows its desktop 1 (all
    // monitors do after a migration), then focus + mouse go back to where
    // they were.
    Process {
        id: postProc
        command: ["bash", "-c", "hyprctl workspaces -j; echo '@@'; hyprctl monitors -j"]
        stdout: StdioCollector { onStreamFinished: content._post(text) }
    }
    function _post(text) {
        const ctx = content._saveCtx
        const exprs = []
        try {
            const p = text.split("@@")
            const wss = JSON.parse(p[0]), mons = JSON.parse(p[1])
            ctx.layout.forEach((m, k) => {
                const mon = mons.find(x => x.name === m.name)
                if (!mon) return
                const base = k * content.stride
                for (let n = 1; n <= m.count; n++) {
                    const w = wss.find(x => x.id === base + n)
                    if (w && w.monitor !== m.name)
                        exprs.push('hl.dsp.workspace.move({ workspace = "' + (base + n) + '", monitor = ' + content._luaStr(m.name) + ' })')
                }
                const act = mon.activeWorkspace ? mon.activeWorkspace.id : 0
                if (ctx.migrating || !(act > base && act <= base + m.count))
                    exprs.push('hl.dsp.focus({ workspace = "' + (base + 1) + '" })')
            })
        } catch (e) {}
        if (exprs.length) {
            if (ctx.focused) exprs.push('hl.dsp.focus({ monitor = ' + content._luaStr(ctx.focused) + ' })')
            if (ctx.cursor) exprs.push("hl.dsp.cursor.move({ x = " + ctx.cursor.x + ", y = " + ctx.cursor.y + " })")
            Quickshell.execDetached(["hyprctl", "--batch", exprs.map(x => "dispatch " + x).join(" ; ")])
        }
        content.saving = false
        content.statusText = content._saveErrors
            ? "Saved, but Hyprland reports config errors: " + content._saveErrors
            : "Saved and applied" + (ctx.moved ? " -- moved " + ctx.moved + " open window" + (ctx.moved === 1 ? "" : "s") + " to their new desktop" : "") + "."
        pollSoon.restart()
    }

    // Plain gtk-launch: the generated rules do the routing + placement, so
    // what opens is exactly what the rules do. (The old
    // `hyprctl dispatch exec "[workspace N silent] ..."` was classic
    // dispatch syntax, which this Lua-patched Hyprland rejects, and
    // hl.dsp.exec_cmd takes no inline rules.)
    function launchWorkspaceApps(ws) {
        const entries = content.appAssignments[ws] || []
        for (const e of entries) {
            if (!content.installedApps.some(a => a.id === e.appId)) continue // captured, no .desktop
            Quickshell.execDetached(["gtk-launch", e.appId])
        }
        content.statusText = "Launching " + entries.length + " app" + (entries.length === 1 ? "" : "s") + " on " + content.desktopName(ws) + "."
    }

    // ---- derived view state ------------------------------------------------

    // Working layout = saved + drafts (re-evaluates on either).
    readonly property var workingAll: content._working()
    readonly property var currentEntries: content.workingAll[content.currentWs] || []
    readonly property var selectedEntry: content.currentEntries.find(e => e.appId === content.selectedId) || null
    readonly property var placedIds: {
        const out = {}
        for (const ws in content.workingAll) for (const e of content.workingAll[ws]) out[e.appId] = true
        return out
    }
    readonly property int pendingCount: content.currentEntries.filter(e => e.pending && content.liveWins[e.appId]).length

    // Canvas boxes: layout entries at their open window's geometry (or the
    // edited rect while pending, or the saved float rect when not open),
    // plus open windows outside the layout as click-to-add outlines.
    readonly property var viewList: {
        const out = []
        for (const e of content.currentEntries) {
            const lw = content.liveWins[e.appId]
            const rect = e.pending ? e.rect : (lw ? lw.rect : (e.mode === "float" ? e.rect : null))
            if (!rect) continue
            out.push({ appId: e.appId, name: e.name, icon: e.icon, rect: rect, live: !!lw,
                tiled: lw ? !lw.floating : e.mode !== "float", pending: !!e.pending, extra: false })
        }
        for (const id in content.liveWins) {
            if (content.currentEntries.some(e => e.appId === id)) continue
            const lw = content.liveWins[id]
            out.push({ appId: id, name: lw.name, icon: lw.icon, rect: lw.rect, live: true, tiled: !lw.floating, pending: false, extra: true })
        }
        return out
    }
    // Key-gated like WorkspacePanel's tilesKey: the canvas Repeater only
    // gets a new model when something visible changed, and never mid-drag
    // (a rebuild would drop the box being dragged).
    readonly property string viewKey: JSON.stringify(content.viewList)
    property var canvasEntries: []
    onViewKeyChanged: content._applyView()
    function _applyView() {
        if (!placement.dragging) content.canvasEntries = JSON.parse(content.viewKey)
    }
    // Tiled strip: layout entries with no box on the canvas.
    readonly property var tileEntries: content.currentEntries.filter(e => !content.viewList.some(v => v.appId === e.appId))
    // Monitor the current desktop's canvas is drawn for.
    readonly property var canvasGeom: content.geom(content.currentMonitor)

    readonly property var presets: [
        { label: "Full", r: [0, 0, 48, 28] },
        { label: "Left ½", r: [0, 0, 24, 28] },
        { label: "Right ½", r: [24, 0, 24, 28] },
        { label: "Top ½", r: [0, 0, 48, 14] },
        { label: "Bottom ½", r: [0, 14, 48, 14] },
        { label: "↖ ¼", r: [0, 0, 24, 14] },
        { label: "↗ ¼", r: [24, 0, 24, 14] },
        { label: "↙ ¼", r: [0, 14, 24, 14] },
        { label: "↘ ¼", r: [24, 14, 24, 14] },
        { label: "Left ⅓", r: [0, 0, 16, 28] },
        { label: "Mid ⅓", r: [16, 0, 16, 28] },
        { label: "Right ⅓", r: [32, 0, 16, 28] },
        { label: "Left ⅔", r: [0, 0, 32, 28] },
        { label: "Right ⅔", r: [16, 0, 32, 28] },
        { label: "Center", r: [8, 5, 32, 18] },
    ]

    // ---- drag & drop (from AppList) ---------------------------------------

    property var dragApp: null
    property point dragPos: Qt.point(0, 0)
    // "canvas" | "tiles" | ""
    readonly property string dropTarget: content.dragApp ? content._targetAt(content.dragPos) : ""

    function _inside(item, p) {
        const q = item.mapFromItem(content, p.x, p.y)
        return q.x >= 0 && q.y >= 0 && q.x <= item.width && q.y <= item.height
    }
    function _targetAt(p) {
        if (!content.currentWs) return ""
        if (content._inside(placement, p)) return "canvas"
        if (content._inside(tileStrip, p)) return "tiles"
        return ""
    }
    function _drop(app, p) {
        const target = content._targetAt(p)
        content.dragApp = null
        if (target === "tiles") content.requestAddApp(content.currentWs, app, "tile", null)
        else if (target === "canvas") {
            const q = placement.mapFromItem(content, p.x, p.y)
            const c = placement.cellAt(q.x, q.y)
            content.requestAddApp(content.currentWs, app, "float", placement.clampRect({ x: c.x - 8, y: c.y - 5, w: 16, h: 10 }))
        }
    }

    // ---- UI helpers (2026-09-27 relayout) ----------------------------------

    // Mode a click / pin adds an app in ("Layout" dropdown). Drops decide by
    // target instead: grid = float at the drop point, strip = tile.
    property string newAppMode: "tile"
    function addApp(app, floating) {
        const f = floating || content.newAppMode === "float"
        content.requestAddApp(content.currentWs, app, f ? "float" : "tile", f ? { x: 0, y: 0, w: content.gridCols, h: content.gridRows } : null)
    }
    function togglePin(app, pinned) {
        if (pinned) content.removeAppFromWorkspace(content.currentWs, app.id)
        else if (content.liveWins[app.id]) content.addLiveWindow(app.id) // open here: keep it as it is
        else content.addApp(app, false)
    }

    // appId -> { kind, text } for the Applications list:
    //   here      -- in this desktop's layout ("Pinned")
    //   open      -- window open on this desktop, not in its layout
    //   elsewhere -- in another desktop's layout
    readonly property var appStatus: {
        const out = {}
        const where = key => "Desktop " + content.dnum(key) + " · " + content.dmon(key)
        for (const key in content.workingAll) {
            for (const e of content.workingAll[key]) {
                out[e.appId] = key === content.currentWs
                    ? { kind: "here", text: "Pinned · " + (e.mode === "float" ? "floating" : "tiled") + (e.pending ? " · edited" : "") }
                    : { kind: "elsewhere", where: where(key), text: "Pinned to " + where(key) }
            }
        }
        for (const id in content.liveWins) {
            const o = out[id]
            if (o && o.kind === "here") continue
            out[id] = { kind: "open", text: "Open here · unpinned" + (o ? " (pinned to " + o.where + ")" : "") }
        }
        return out
    }

    readonly property string unsavedText: {
        const parts = []
        if (content.migration) parts.push("migration pending")
        else if (content.layoutDirty) parts.push("monitor order / desktop counts")
        if (content.dirtyCount) parts.push("apps on " + content.dirtyCount + " desktop" + (content.dirtyCount === 1 ? "" : "s"))
        return parts.join(", ")
    }

    // Where the current monitor sits among the connected ones (by x).
    readonly property string handHint: {
        const byX = content.monitors.slice().sort((a, b) => (a.x - b.x) || (a.y - b.y))
        const i = byX.findIndex(m => m.name === content.currentMonitor)
        if (i < 0) return "Not connected right now"
        if (byX.length === 1) return "Your only monitor"
        if (i === 0) return "Your left-hand monitor"
        if (i === byX.length - 1) return "Your right-hand monitor"
        return "Monitor " + (i + 1) + " from the left"
    }

    // StepGuide: how far along the current desktop is, and which card a
    // clicked step flashes.
    readonly property int step: !content.currentWs ? 1 : content.selectedEntry ? 4 : content.currentEntries.length ? 3 : 2
    property int flashStep: 0
    // Step strip is a beginner's guide: hidden unless "Guide" is on.
    property bool showGuide: false
    Timer { id: flashTimer; interval: 1100; onTriggered: content.flashStep = 0 }
    function flash(n) { content.flashStep = n; flashTimer.restart() }

    // Height the page can use without scrolling: the Settings window minus
    // its title bar (40) and the content column's margins (20 + 20). Below
    // minEditorHeight the page scrolls instead of squeezing the canvas.
    readonly property real fitHeight: (content.Window.window ? content.Window.window.height : 1000) - 80
    readonly property int minEditorHeight: 560
    // Narrow window (e.g. tiled at half a 1080p screen): Desktops card
    // moves above the editor, Applications becomes a narrow column beside
    // the canvas, toolbar captions go away and things wrap.
    readonly property bool compact: content.width < 1100
    readonly property string fa: "Font Awesome 7 Free"

    // ---- UI ----------------------------------------------------------------

    Column {
        id: mainCol
        width: parent.width
        spacing: 16

        // Header: title, unsaved state, Save / Revert (wraps under the
        // title when narrow)
        Item {
            width: parent.width
            readonly property bool wrap: headerTitle.implicitWidth + headerBtns.implicitWidth + 24 > width
            height: wrap ? headerTitle.implicitHeight + headerBtns.implicitHeight + 12 : 56

            Column {
                id: headerTitle
                y: parent.wrap ? 0 : (56 - implicitHeight) / 2
                spacing: 6
                Text { text: "Workspaces"; color: theme.foreground; font.pixelSize: 24; font.weight: Font.DemiBold }
                Text { text: "Decide where apps open on this desktop."; color: theme.darkForeground; font.pixelSize: 13 }
            }

            Row {
                id: headerBtns
                x: parent.width - implicitWidth
                y: parent.wrap ? headerTitle.implicitHeight + 12 : (56 - implicitHeight) / 2
                spacing: 12

                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    width: pillRow.implicitWidth + 28
                    height: 34
                    radius: 17
                    color: "transparent"
                    border.width: 1
                    border.color: content.anyUnsaved ? theme.orange : theme.selection
                    Row {
                        id: pillRow
                        anchors.centerIn: parent
                        spacing: 8
                        Rectangle {
                            anchors.verticalCenter: parent.verticalCenter
                            width: 9; height: 9; radius: 5
                            color: content.anyUnsaved ? theme.orange : theme.green
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: content.saving ? "Saving…" : content.anyUnsaved ? "Unsaved changes" : "All saved"
                            color: content.anyUnsaved ? theme.orange : theme.darkForeground
                            font.pixelSize: 12
                        }
                    }
                    MouseArea { id: pillArea; anchors.fill: parent; hoverEnabled: true }
                    Rectangle {
                        visible: pillArea.containsMouse && content.unsavedText !== ""
                        z: 10
                        anchors.top: parent.bottom
                        anchors.topMargin: 6
                        anchors.right: parent.right
                        width: pillTip.implicitWidth + 16
                        height: 24
                        radius: 5
                        color: theme.background
                        border.width: 1
                        border.color: theme.selection
                        Text { id: pillTip; anchors.centerIn: parent; text: "Unsaved: " + content.unsavedText; color: theme.foreground; font.pixelSize: 11 }
                    }
                }
                ToolButton {
                    theme: content.theme
                    icon: "\uf05a" // circle-info
                    label: "Guide"
                    checked: content.showGuide
                    buttonHeight: 42
                    onClicked: content.showGuide = !content.showGuide
                }
                ToolButton {
                    theme: content.theme
                    icon: "\uf0c7" // floppy-disk
                    label: "Save layout"
                    primary: true
                    buttonHeight: 42
                    active: content.anyUnsaved && !content.saving
                    onClicked: content.saveAll()
                }
                ToolButton {
                    theme: content.theme
                    icon: "\uf2ea" // rotate-left
                    label: "Revert"
                    buttonHeight: 42
                    active: (content.dirtyCount > 0 || content.layoutDirty) && !content.saving
                    onClicked: content.revertAll()
                }
            }
        }

        // Migration proposal (see "Migration" at the top)
        Card {
            visible: content.migration !== null
            width: parent.width
            theme: content.theme
            border.color: theme.orange
            title: "Switching to per-monitor desktops"
            spacing: 4
            Text {
                width: parent.width
                wrapMode: Text.WordWrap
                text: "Old workspace numbers become desktops of the monitor they're on. Save applies it: open windows stay on their screen and move to their new desktop, then every screen shows its desktop 1. The old hypr files get a .bak copy."
                color: theme.darkForeground
                font.pixelSize: 11
            }
            Repeater {
                model: content.migration ? content.migration.lines : []
                delegate: Text { required property string modelData; text: modelData; color: theme.foreground; font.pixelSize: 11 }
            }
        }

        Card {
            visible: content.showGuide
            width: parent.width
            theme: content.theme
            padding: 8
            StepGuide {
                width: parent.width
                theme: content.theme
                current: content.step
                onStepClicked: (n) => content.flash(n)
            }
        }

        Text {
            visible: content.monitors.length === 0
            text: "No monitors detected"
            color: theme.darkForeground
            font.pixelSize: 12
        }

        Loader {
            width: parent.width
            active: content.compact
            visible: active
            sourceComponent: desktopsComp
        }

        // Editor: left column (desktops, applications) | right column
        // (toolbar, apps on this desktop). Fills the window's height.
        Row {
            id: editorRow
            width: parent.width
            height: Math.max(content.minEditorHeight, content.fitHeight - y - (statusLine.visible ? statusLine.height + mainCol.spacing : 0))
            spacing: 16
            readonly property int leftWidth: content.compact ? 190 : Math.min(380, Math.max(300, Math.round(width * 0.24)))

            // ---- left column ----
            Column {
                id: leftCol
                width: editorRow.leftWidth
                height: parent.height
                spacing: 16

                Loader {
                    id: desktopsWide
                    width: parent.width
                    active: !content.compact
                    visible: active
                    sourceComponent: desktopsComp
                }

                Card {
                    id: appsListCard
                    width: parent.width
                    height: parent.height - (desktopsWide.visible ? desktopsWide.height + parent.spacing : 0)
                    theme: content.theme
                    title: "Applications"
                    help: "Pin puts an app on this desktop in the default mode (Layout menu); pin again removes it. Double-click adds it floating, full size. Drag it onto the grid to float it at that spot, or onto the strip below the grid to tile it."
                    highlight: content.flashStep === 3
                    AppList {
                        width: parent.width
                        height: appsListCard.height - 2 * appsListCard.padding - 32
                        theme: content.theme
                        apps: content.installedApps
                        status: content.appStatus
                        dragLayer: content
                        compact: content.compact
                        enabled: content.currentWs !== ""
                        onActivated: (app, floating) => content.addApp(app, floating)
                        onPinToggled: (app, pinned) => content.togglePin(app, pinned)
                        onDragMoved: (app, pos) => { content.dragApp = app; content.dragPos = pos }
                        onDragEnded: (app, pos) => content._drop(app, pos)
                    }
                }
            }

            // ---- right column ----
            Column {
                id: rightCol
                width: editorRow.width - editorRow.leftWidth - editorRow.spacing
                height: parent.height
                spacing: 16

                // Toolbar (z above the apps card so the Layout menu overlaps it)
                Card {
                    id: toolbar
                    z: 2
                    width: parent.width
                    theme: content.theme
                    Item {
                        width: parent.width
                        height: Math.max(toolRow.height, content.compact ? 30 : 36)
                        Flow {
                            id: toolRow
                            width: parent.width - modeBtn.width - 18
                            spacing: content.compact ? 8 : 18
                            ToolButton {
                                theme: content.theme
                                dot: true
                                compact: content.compact
                                checked: content.live
                                label: "Live"
                                help: "Live follows this desktop's open windows: layout apps show their real position and follow floating/tiled changes; open windows that aren't in the layout show as \"+ name\" outlines (click to add). Off = the grid shows the saved layout only."
                                caption: content.compact ? "" : "Follows the windows open on this desktop as you move them."
                                onClicked: content.live = !content.live
                            }
                            ToolButton {
                                theme: content.theme
                                icon: "\uf2d2" // window-restore
                                label: content.compact ? "Float all" : "Float all open"
                                compact: content.compact
                                caption: content.compact ? "" : "Sets every open window here to float where it is now."
                                active: Object.keys(content.liveWins).length > 0
                                onClicked: content.captureDesktop(content.currentWs)
                            }
                            ToolButton {
                                theme: content.theme
                                icon: "\uf04b" // play
                                compact: content.compact
                                label: (content.compact ? "Apply" : "Apply now") + (content.pendingCount ? " (" + content.pendingCount + ")" : "")
                                caption: content.compact ? "" : "Moves open windows to the edited placement now."
                                checked: content.pendingCount > 0
                                active: content.pendingCount > 0
                                onClicked: content.applyToWindows()
                            }
                            ToolButton {
                                theme: content.theme
                                icon: "\uf0c7" // floppy-disk
                                label: content.saving ? "Saving…" : "Save layout"
                                visible: !content.compact // header has one
                                primary: true
                                caption: content.compact ? "" : "Remembers this arrangement for future windows."
                                active: content.anyUnsaved && !content.saving
                                onClicked: content.saveAll()
                            }
                        }

                        // "Layout" = mode new apps get (see newAppMode)
                        Rectangle {
                            id: modeBtn
                            anchors.right: parent.right
                            anchors.top: parent.top
                            property bool open: false
                            width: modeRow.implicitWidth + (content.compact ? 20 : 28)
                            height: content.compact ? 30 : 36
                            radius: 8
                            color: modeArea.containsMouse || open ? theme.selection : theme.background
                            border.width: 1
                            border.color: open ? theme.accent : theme.selection
                            readonly property var options: [{ m: "tile", label: "Tiled (grid)" }, { m: "float", label: "Floating" }]
                            Row {
                                id: modeRow
                                anchors.centerIn: parent
                                spacing: 12
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: content.compact ? (content.newAppMode === "float" ? "Floating" : "Tiled")
                                        : "Layout: " + modeBtn.options.find(o => o.m === content.newAppMode).label
                                    color: theme.foreground
                                    font.pixelSize: content.compact ? 12 : 13
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "\uf078" // chevron-down
                                    font.family: content.fa
                                    font.weight: Font.Black
                                    font.pixelSize: 10
                                    color: theme.darkForeground
                                    rotation: modeBtn.open ? 180 : 0
                                }
                            }
                            MouseArea { id: modeArea; anchors.fill: parent; hoverEnabled: true; onClicked: modeBtn.open = !modeBtn.open }

                            Rectangle {
                                visible: modeBtn.open
                                anchors.top: parent.bottom
                                anchors.topMargin: 4
                                anchors.right: parent.right
                                width: Math.max(parent.width, 240)
                                height: modeMenu.implicitHeight + 8
                                radius: 8
                                color: theme.background
                                border.width: 1
                                border.color: theme.selection
                                HoverHandler { id: menuHover; onHoveredChanged: if (!hovered) menuClose.restart(); else menuClose.stop() }
                                Timer { id: menuClose; interval: 500; onTriggered: if (!modeArea.containsMouse) modeBtn.open = false }
                                Column {
                                    id: modeMenu
                                    x: 4; y: 4
                                    width: parent.width - 8
                                    Repeater {
                                        model: modeBtn.options
                                        delegate: Rectangle {
                                            required property var modelData
                                            width: modeMenu.width
                                            height: optCol.implicitHeight + 14
                                            radius: 6
                                            color: optArea.containsMouse ? theme.selection : "transparent"
                                            Column {
                                                id: optCol
                                                x: 10; y: 7
                                                width: parent.width - 20
                                                spacing: 2
                                                Text {
                                                    text: (content.newAppMode === modelData.m ? "✓  " : "    ") + modelData.label
                                                    color: content.newAppMode === modelData.m ? theme.accent : theme.foreground
                                                    font.pixelSize: 13
                                                }
                                                Text {
                                                    width: parent.width
                                                    wrapMode: Text.WordWrap
                                                    text: modelData.m === "tile" ? "New apps open tiled on this desktop." : "New apps open floating, full size -- resize them on the grid."
                                                    color: theme.darkForeground
                                                    font.pixelSize: 10
                                                    leftPadding: 18
                                                }
                                            }
                                            MouseArea {
                                                id: optArea
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                onClicked: { content.newAppMode = modelData.m; modeBtn.open = false }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // Apps on this desktop: grid canvas, tiled strip, inspector/legend
                Card {
                    id: appsCard
                    width: parent.width
                    height: parent.height - toolbar.height - parent.spacing
                    theme: content.theme
                    title: "Apps on this desktop"
                    help: "Drag apps onto the grid: there they open floating at that spot; on the strip below they open tiled. Drag a box to move it, its edges/corners to resize (arrows move, Shift+arrows resize, Del removes). Nothing changes until Save; rules only affect new windows (Apply now moves the ones already open). Pinned = opens on this desktop; unpinned = opens wherever the app is launched."
                    highlight: content.flashStep === 3 || content.flashStep === 4
                    trailing: [
                        Text {
                            visible: !content.compact
                            anchors.verticalCenter: parent.verticalCenter
                            text: content.currentWs ? "Desktop " + content.dnum(content.currentWs) + " · Monitor " + (content.monitorNum(content.currentMonitor) || "?") + "   " : ""
                            color: theme.darkForeground
                            font.pixelSize: 12
                        },
                        SmallButton { theme: content.theme; label: "Launch apps"; active: content.currentEntries.length > 0; onClicked: content.launchWorkspaceApps(content.currentWs) },
                        SmallButton { theme: content.theme; label: "Clear apps"; danger: true; active: content.currentEntries.length > 0; onClicked: content.clearDesktop(content.currentWs) }
                    ]

                    // Canvas area: the canvas keeps the monitor's aspect and
                    // fits whichever side is tighter.
                    Item {
                        id: canvasBox
                        width: parent.width
                        height: appsCard.height - 2 * appsCard.padding - 32 - tileStrip.height - footer.height - 2 * appsCard.spacing
                        readonly property real aspect: content.canvasGeom.H / content.canvasGeom.W

                        PlacementCanvas {
                            id: placement
                            visible: content.currentWs !== ""
                            width: Math.min(canvasBox.width, canvasBox.height / canvasBox.aspect)
                            height: Math.round(width * canvasBox.aspect)
                            anchors.horizontalCenter: parent.horizontalCenter
                            theme: content.theme
                            cols: content.gridCols
                            rows: content.gridRows
                            bandTopFrac: content.canvasGeom.T / content.canvasGeom.H
                            bandBottomFrac: content.canvasGeom.B / content.canvasGeom.H
                            entries: content.canvasEntries
                            selectedId: content.selectedId
                            dropHighlight: content.dropTarget === "canvas"
                            emptyHint: false
                            onPicked: (appId) => content.selectedId = appId
                            // Any box edit means float at that rect -- a dragged tiled
                            // window gets floated there on Apply.
                            onRectEdited: (appId, rect) => content.updatePlacement(content.currentWs, appId, { mode: "float", rect: rect })
                            onAddRequested: (appId) => content.addLiveWindow(appId)
                            onDraggingChanged: if (!dragging) content._applyView()
                            onRemoveRequested: (appId) => content.removeAppFromWorkspace(content.currentWs, appId)

                            // Empty desktop: drop hint left, example right.
                            // No MouseArea -- clicks and drops go to the canvas.
                            Item {
                                id: emptyOverlay
                                visible: content.canvasEntries.length === 0
                                // Drop hint + example side by side only when both fit.
                                readonly property bool split: width >= 600
                                anchors.fill: parent
                                anchors.topMargin: placement.bandTop

                                Rectangle { visible: emptyOverlay.split; x: parent.width / 2; y: 12; width: 1; height: parent.height - 24; color: theme.selection }

                                Column {
                                    width: emptyOverlay.split ? parent.width / 2 - 40 : Math.min(320, parent.width - 32)
                                    x: emptyOverlay.split ? 20 : (parent.width - width) / 2
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 12
                                    Rectangle {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        width: 48; height: 48; radius: 8
                                        color: theme.background
                                        border.width: 1
                                        border.color: content.dropTarget === "canvas" ? theme.accent : theme.foreground
                                        Text {
                                            anchors.centerIn: parent
                                            text: "\uf067" // plus
                                            font.family: content.fa
                                            font.weight: Font.Black
                                            font.pixelSize: 18
                                            color: theme.foreground
                                        }
                                    }
                                    Text {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        text: "Drop an app here"
                                        color: theme.foreground
                                        font.pixelSize: 17
                                    }
                                    Text {
                                        width: parent.width
                                        horizontalAlignment: Text.AlignHCenter
                                        wrapMode: Text.WordWrap
                                        text: "Drag an app from the left to float it at that spot, or pin it to add it " + (content.newAppMode === "float" ? "floating." : "tiled.")
                                        color: theme.darkForeground
                                        font.pixelSize: 12
                                    }
                                }

                                Column {
                                    visible: emptyOverlay.split
                                    width: parent.width / 2 - 40
                                    x: parent.width / 2 + 20
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 12
                                    Row {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        spacing: 6
                                        Rectangle {
                                            width: 110; height: 72; radius: 4
                                            color: theme.background
                                            border.width: 1
                                            border.color: theme.muted
                                            Rectangle {
                                                anchors.centerIn: parent
                                                width: 26; height: 26; radius: 13
                                                color: theme.selection
                                                Text {
                                                    anchors.centerIn: parent
                                                    text: "\uf04b" // play
                                                    font.family: content.fa
                                                    font.weight: Font.Black
                                                    font.pixelSize: 10
                                                    color: theme.foreground
                                                }
                                            }
                                        }
                                        Rectangle {
                                            width: 52; height: 62; radius: 4
                                            color: theme.background
                                            border.width: 1
                                            border.color: theme.muted
                                            Column {
                                                x: 8; y: 12
                                                spacing: 6
                                                Repeater {
                                                    model: [30, 24, 34, 18]
                                                    delegate: Rectangle { required property int modelData; width: modelData; height: 3; radius: 1; color: theme.muted }
                                                }
                                            }
                                        }
                                    }
                                    Text {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        text: "Example"
                                        color: theme.foreground
                                        font.pixelSize: 14
                                    }
                                    Text {
                                        width: parent.width
                                        horizontalAlignment: Text.AlignHCenter
                                        wrapMode: Text.WordWrap
                                        text: "Apps will be placed in the grid and can be resized by dragging their edges."
                                        color: theme.darkForeground
                                        font.pixelSize: 12
                                    }
                                }
                            }
                        }

                        Text {
                            visible: content.currentWs === ""
                            anchors.centerIn: parent
                            text: "Pick a desktop on the left"
                            color: theme.darkForeground
                            font.pixelSize: 13
                        }
                    }

                    // Tiled strip: drop target + chips for tile-mode apps.
                    Rectangle {
                        id: tileStrip
                        width: parent.width
                        height: Math.max(44, tileFlow.implicitHeight + 16)
                        radius: 8
                        color: theme.background
                        border.width: 1
                        border.color: content.dropTarget === "tiles" ? theme.accent : theme.selection

                        Flow {
                            id: tileFlow
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 6
                            Text {
                                height: 28
                                verticalAlignment: Text.AlignVCenter
                                text: "Tiled here:"
                                color: theme.darkForeground
                                font.pixelSize: 12
                            }
                            Text {
                                visible: content.tileEntries.length === 0
                                height: 28
                                verticalAlignment: Text.AlignVCenter
                                text: "drop apps here to open them tiled on this desktop"
                                color: theme.muted
                                font.pixelSize: 12
                            }
                            Repeater {
                                model: content.tileEntries
                                delegate: Rectangle {
                                    required property var modelData
                                    readonly property bool sel: content.selectedId === modelData.appId
                                    height: 28
                                    radius: 14
                                    width: chipRow.implicitWidth + 20
                                    color: sel ? theme.selection : theme.darkBackground
                                    border.width: 1
                                    border.color: sel ? theme.accent : theme.selection
                                    MouseArea { anchors.fill: parent; onClicked: content.selectedId = modelData.appId }
                                    Row {
                                        id: chipRow
                                        anchors.centerIn: parent
                                        spacing: 6
                                        IconImage {
                                            anchors.verticalCenter: parent.verticalCenter
                                            readonly property bool hasIcon: !!modelData.icon
                                            visible: hasIcon && status !== Image.Error
                                            source: hasIcon ? Quickshell.iconPath(modelData.icon, "") : ""
                                            implicitSize: 16
                                        }
                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: modelData.name
                                            color: theme.foreground
                                            font.pixelSize: 12
                                        }
                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: "×"
                                            color: theme.darkForeground
                                            font.pixelSize: 14
                                            MouseArea {
                                                anchors.fill: parent
                                                anchors.margins: -4
                                                onClicked: content.removeAppFromWorkspace(content.currentWs, modelData.appId)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Footer: inspector for the selected app, else the legend.
                    Item {
                        id: footer
                        width: parent.width
                        height: content.selectedEntry ? inspCol.implicitHeight + 16 : (content.compact ? 0 : 52)

                        Rectangle { visible: parent.height > 0; width: parent.width; height: 1; color: theme.selection }

                        // Legend (wide layout only; its info is also in the "?" help)
                        Flow {
                            visible: !content.selectedEntry && !content.compact
                            y: 12
                            width: parent.width
                            Repeater {
                                model: [
                                    { icon: "\uf08d", bold: "Pinned:", text: "Opens on this desktop" },
                                    { icon: "\ue68f", bold: "Unpinned:", text: "Opens wherever the app is launched" },
                                    { icon: "\uf05a", bold: "", text: "Rules only affect windows opened after Save; Apply now moves the ones already open." },
                                ]
                                delegate: Item {
                                    required property var modelData
                                    required property int index
                                    width: content.compact ? parent.width : parent.width / 3
                                    height: content.compact ? 30 : 40
                                    Rectangle { visible: index > 0 && !content.compact; width: 1; height: 28; anchors.verticalCenter: parent.verticalCenter; color: theme.selection }
                                    Row {
                                        x: index > 0 && !content.compact ? 18 : 4
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: parent.width - x - 8
                                        spacing: 10
                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: modelData.icon
                                            font.family: content.fa
                                            font.weight: Font.Black
                                            font.pixelSize: 14
                                            color: theme.foreground
                                        }
                                        Text {
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: parent.width - 24
                                            wrapMode: Text.WordWrap
                                            textFormat: Text.StyledText
                                            text: (modelData.bold ? "<b>" + modelData.bold + "</b> " : "") + modelData.text
                                            color: theme.darkForeground
                                            font.pixelSize: 11
                                        }
                                    }
                                }
                            }
                        }

                        // Inspector for the selected app
                        Column {
                            id: inspCol
                            visible: !!content.selectedEntry
                            y: 12
                            width: parent.width
                            spacing: 8
                            readonly property var e: content.selectedEntry
                            readonly property bool isFloat: !!e && e.mode === "float"

                            Row {
                                spacing: 10
                                IconImage {
                                    anchors.verticalCenter: parent.verticalCenter
                                    readonly property bool hasIcon: !!inspCol.e && !!inspCol.e.icon
                                    visible: hasIcon && status !== Image.Error
                                    source: hasIcon ? Quickshell.iconPath(inspCol.e.icon, "") : ""
                                    implicitSize: 22
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: inspCol.e ? inspCol.e.name : ""
                                    color: theme.foreground
                                    font.pixelSize: 14
                                    font.weight: Font.DemiBold
                                }
                                // Float | Tile
                                Row {
                                    anchors.verticalCenter: parent.verticalCenter
                                    Repeater {
                                        model: [{ m: "float", label: "Float" }, { m: "tile", label: "Tile" }]
                                        delegate: Rectangle {
                                            required property var modelData
                                            required property int index
                                            readonly property bool on: (inspCol.isFloat ? "float" : "tile") === modelData.m
                                            width: modeLabel.implicitWidth + 20
                                            height: 26
                                            topLeftRadius: index === 0 ? 6 : 0; bottomLeftRadius: index === 0 ? 6 : 0
                                            topRightRadius: index === 1 ? 6 : 0; bottomRightRadius: index === 1 ? 6 : 0
                                            color: on ? theme.accent : theme.selection
                                            Text {
                                                id: modeLabel
                                                anchors.centerIn: parent
                                                text: modelData.label
                                                color: parent.on ? theme.background : theme.foreground
                                                font.pixelSize: 12
                                            }
                                            MouseArea {
                                                anchors.fill: parent
                                                onClicked: if (!parent.on) content.updatePlacement(content.currentWs, inspCol.e.appId, { mode: modelData.m })
                                            }
                                        }
                                    }
                                }
                                SmallButton { anchors.verticalCenter: parent.verticalCenter; theme: content.theme; label: "Remove"; danger: true; onClicked: content.removeAppFromWorkspace(content.currentWs, inspCol.e.appId) }
                                SmallButton { anchors.verticalCenter: parent.verticalCenter; theme: content.theme; label: "Done"; onClicked: content.selectedId = "" }
                            }

                            // Presets: pick one on a tiled app to switch it to float there.
                            Flow {
                                width: parent.width
                                spacing: 4
                                Repeater {
                                    model: content.presets
                                    delegate: Rectangle {
                                        required property var modelData
                                        readonly property bool on: inspCol.isFloat && !!inspCol.e.rect
                                            && inspCol.e.rect.x === modelData.r[0] && inspCol.e.rect.y === modelData.r[1]
                                            && inspCol.e.rect.w === modelData.r[2] && inspCol.e.rect.h === modelData.r[3]
                                        width: presetLabel.implicitWidth + 14
                                        height: 24
                                        radius: 5
                                        color: on ? theme.accent : (presetArea.containsMouse ? theme.selection : theme.background)
                                        border.width: 1
                                        border.color: theme.selection
                                        Text {
                                            id: presetLabel
                                            anchors.centerIn: parent
                                            text: modelData.label
                                            color: parent.on ? theme.background : theme.foreground
                                            font.pixelSize: 11
                                        }
                                        MouseArea {
                                            id: presetArea
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            onClicked: content.updatePlacement(content.currentWs, inspCol.e.appId, {
                                                mode: "float",
                                                rect: { x: modelData.r[0], y: modelData.r[1], w: modelData.r[2], h: modelData.r[3] },
                                            })
                                        }
                                    }
                                }
                            }

                            Text {
                                width: parent.width
                                wrapMode: Text.WordWrap
                                color: theme.darkForeground
                                font.pixelSize: 11
                                text: {
                                    const e = inspCol.e
                                    if (!e) return ""
                                    let s = "Window class " + e.class + " (" + e.resolvedFrom + ")"
                                    if (inspCol.isFloat) {
                                        const g = content.canvasGeom
                                        const p = content.rectToPx(e.rect, g)
                                        s += "  ·  opens at " + p.x + "," + p.y + "  " + p.w + "×" + p.h + " px on " + (g.name || "?")
                                            + "  ·  arrows move, Shift+arrows resize, Del removes"
                                    } else {
                                        s += "  ·  opens tiled on " + content.desktopName(content.currentWs)
                                    }
                                    const lw = content.liveWins[e.appId]
                                    s += lw ? "  ·  open now (" + (lw.floating ? "floating" : "tiled") + ")" : "  ·  not open"
                                    if (e.pending) s += "  ·  edited: Apply now moves it there"
                                    if (e.resolvedFrom === "guess") s += "  ·  class is a guess: open the app once and re-add it to capture the real one"
                                    return s
                                }
                            }
                        }
                    }
                }
            }
        }

        Text {
            id: statusLine
            visible: content.statusText !== ""
            width: parent.width
            elide: Text.ElideRight
            text: content.statusText
            color: theme.darkForeground
            font.pixelSize: 11
        }
    }

    // Desktops card: one definition, loaded into the left column (wide) or
    // above the editor (compact). All its state lives on `content`.
    Component {
        id: desktopsComp
                Card {
                    id: desktopsCard
                    theme: content.theme
                    title: "Desktops"
                    help: "Every monitor has its own desktops 1..X. SUPER+1..0 opens desktop N of the focused monitor, SUPER+F1..F4 focuses monitor 1..4. The monitor number is its place in the bar; ◀ ▶ changes it."
                    highlight: content.flashStep === 1 || content.flashStep === 2

                    // Monitor tabs + add desktop
                    Flow {
                        width: parent.width
                        spacing: 8
                        Repeater {
                            model: content.layout.map((m, i) => ({ name: m.name, num: i + 1, connected: !!content._monitor(m.name) }))
                            delegate: Rectangle {
                                id: monTab
                                required property var modelData
                                readonly property bool on: content.currentMonitor === modelData.name
                                width: monTabRow.implicitWidth + 24
                                height: 38
                                radius: 8
                                opacity: modelData.connected ? 1 : 0.55
                                color: on ? Qt.alpha(theme.accent, 0.18) : (monTabArea.containsMouse ? theme.selection : theme.background)
                                border.width: on ? 2 : 1
                                border.color: on ? theme.accent : theme.selection
                                Row {
                                    id: monTabRow
                                    anchors.centerIn: parent
                                    spacing: 8
                                    Rectangle {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 20; height: 20; radius: 5
                                        color: monTab.on ? theme.accent : theme.selection
                                        Text {
                                            anchors.centerIn: parent
                                            text: modelData.num
                                            color: monTab.on ? theme.background : theme.foreground
                                            font.pixelSize: 11
                                            font.bold: true
                                        }
                                    }
                                    Text {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: modelData.name + (modelData.connected ? "" : "  (off)")
                                        color: theme.foreground
                                        font.pixelSize: 13
                                        font.weight: monTab.on ? Font.DemiBold : Font.Normal
                                    }
                                }
                                MouseArea {
                                    id: monTabArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    onClicked: content.currentMonitor = modelData.name
                                }
                            }
                        }
                    }

                    // Selected monitor: picture, name, desktops
                    Rectangle {
                        id: monBlock
                        visible: monBlock.entry !== null
                        width: parent.width
                        height: monBlockCol.implicitHeight + 24
                        radius: 8
                        color: theme.background
                        border.width: 1
                        border.color: theme.selection
                        readonly property var entry: content.layout.find(m => m.name === content.currentMonitor) || null
                        readonly property int num: content.monitorNum(content.currentMonitor)
                        readonly property int count: entry ? entry.count : 0
                        readonly property var g: content.geom(content.currentMonitor)

                        Column {
                            id: monBlockCol
                            x: 12; y: 12
                            width: parent.width - 24
                            spacing: 12

                            Row {
                                spacing: 14
                                // Monitor picture with its number
                                Item {
                                    width: 78; height: 60
                                    Rectangle {
                                        width: 78; height: 50; radius: 4
                                        color: Qt.alpha(theme.accent, 0.15)
                                        border.width: 2
                                        border.color: theme.accent
                                        Text { anchors.centerIn: parent; text: monBlock.num; color: theme.foreground; font.pixelSize: 16; font.bold: true }
                                    }
                                    Rectangle { x: 35; y: 50; width: 8; height: 6; color: theme.accent }
                                    Rectangle { x: 25; y: 56; width: 28; height: 4; radius: 2; color: theme.accent }
                                }
                                Column {
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 4
                                    Text { text: "Monitor " + monBlock.num; color: theme.foreground; font.pixelSize: 15; font.weight: Font.DemiBold }
                                    Text {
                                        text: content.currentMonitor + (content._monitor(content.currentMonitor) ? " · " + monBlock.g.W + "×" + monBlock.g.H : " · disconnected")
                                        color: theme.darkForeground
                                        font.pixelSize: 12
                                    }
                                }
                            }

                            // Desktop buttons; × on the last one removes it,
                            // + adds one.
                            Flow {
                                id: deskFlow
                                width: parent.width
                                spacing: 8
                                readonly property real cellW: (width - spacing * 3) / 4
                                Repeater {
                                    model: content.currentDesktops
                                    delegate: Rectangle {
                                        id: deskBtn
                                        required property string modelData
                                        required property int index
                                        readonly property bool on: content.currentWs === modelData
                                        readonly property int apps: (content.workingAll[modelData] || []).length
                                        readonly property bool dirty: content.drafts[modelData] !== undefined
                                        readonly property bool removable: index === monBlock.count - 1 && monBlock.count > content.minCount(content.currentMonitor)
                                        width: deskFlow.cellW
                                        height: 42
                                        radius: 8
                                        color: on ? theme.accent : (deskArea.containsMouse ? theme.selection : theme.darkBackground)
                                        border.width: on ? 0 : 1
                                        border.color: theme.selection
                                        Text {
                                            anchors.centerIn: parent
                                            text: content.dnum(deskBtn.modelData)
                                            color: deskBtn.on ? theme.background : theme.foreground
                                            font.pixelSize: 15
                                            font.weight: Font.DemiBold
                                        }
                                        // apps count
                                        Text {
                                            visible: deskBtn.apps > 0
                                            anchors.left: parent.left
                                            anchors.bottom: parent.bottom
                                            anchors.margins: 4
                                            text: deskBtn.apps
                                            color: deskBtn.on ? theme.background : theme.darkForeground
                                            font.pixelSize: 9
                                        }
                                        // unsaved edits
                                        Rectangle {
                                            visible: deskBtn.dirty
                                            anchors.right: parent.right
                                            anchors.bottom: parent.bottom
                                            anchors.margins: 5
                                            width: 6; height: 6; radius: 3
                                            color: theme.orange
                                        }
                                        MouseArea {
                                            id: deskArea
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            onClicked: content.currentWs = deskBtn.modelData
                                        }
                                        Rectangle {
                                            visible: deskBtn.removable && (deskArea.containsMouse || rmDeskArea.containsMouse)
                                            anchors.right: parent.right
                                            anchors.top: parent.top
                                            anchors.margins: 3
                                            width: 16; height: 16; radius: 8
                                            color: rmDeskArea.containsMouse ? theme.red : theme.selection
                                            Text {
                                                anchors.centerIn: parent
                                                text: "\uf00d" // xmark
                                                font.family: content.fa
                                                font.weight: Font.Black
                                                font.pixelSize: 8
                                                color: rmDeskArea.containsMouse ? theme.background : theme.foreground
                                            }
                                            MouseArea {
                                                id: rmDeskArea
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                onClicked: content.setCount(content.currentMonitor, monBlock.count - 1)
                                            }
                                        }
                                    }
                                }
                                Rectangle {
                                    visible: monBlock.count < content.maxDesktops
                                    width: deskFlow.cellW
                                    height: 42
                                    radius: 8
                                    color: addDeskArea.containsMouse ? theme.selection : "transparent"
                                    border.width: 1
                                    border.color: theme.selection
                                    Text {
                                        anchors.centerIn: parent
                                        text: "\uf067" // plus
                                        font.family: content.fa
                                        font.weight: Font.Black
                                        font.pixelSize: 13
                                        color: theme.darkForeground
                                    }
                                    MouseArea {
                                        id: addDeskArea
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        onClicked: content.setCount(content.currentMonitor, monBlock.count + 1)
                                    }
                                }
                            }

                            // Position hint + renumber
                            Item {
                                width: parent.width
                                height: 24
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: content.handHint
                                    color: theme.accent
                                    font.pixelSize: 12
                                }
                                Row {
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 4
                                    SmallButton { theme: content.theme; label: "◀"; tip: "Make this monitor number " + (monBlock.num - 1); active: monBlock.num > 1; onClicked: content.moveMonitor(content.currentMonitor, -1) }
                                    SmallButton { theme: content.theme; label: "▶"; tip: "Make this monitor number " + (monBlock.num + 1); active: monBlock.num < content.layout.length; onClicked: content.moveMonitor(content.currentMonitor, 1) }
                                }
                            }
                        }
                    }
                }
    }

    // ---- overlays (outside mainCol so the Column doesn't position them) ----

    // Drag ghost
    Rectangle {
        visible: content.dragApp !== null
        x: content.dragPos.x - width / 2
        y: content.dragPos.y - height / 2
        z: 30
        width: 44; height: 44; radius: 8
        color: theme.selection
        border.width: 1
        border.color: content.dropTarget !== "" ? theme.accent : theme.muted
        opacity: 0.9
        IconImage {
            anchors.centerIn: parent
            readonly property bool hasIcon: !!content.dragApp && !!content.dragApp.icon
            visible: hasIcon && status !== Image.Error
            source: hasIcon ? Quickshell.iconPath(content.dragApp.icon, "") : ""
            implicitSize: 28
        }
    }
}
