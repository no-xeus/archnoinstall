import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Notifications
import Quickshell.Hyprland

// Shared notification state, instantiated once in shell.qml (same pattern
// as Theme) and passed down to MenuPanel + NotificationToast.
// Owns the NotificationServer itself, a self-snapshotted history (NOT a
// direct binding to trackedNotifications -- entries need to survive
// whatever the live model does on close/expiry), the display mode, and the
// waybar bridge file.
QtObject {
    id: root

    // "display" (popup + flicker), "minimal" (flicker only), "muted"
    // (silent, logged only).
    property string mode: "display"
    // Remembered so right-click mute-toggle (waybar) can restore whatever
    // mode was active before muting, not just hardcode back to "display".
    property string lastActiveMode: "display"
    property bool flicker: false
    property int maxEntries: 50

    // Most-recent-first. Each entry: { id, appName, appIcon, summary, body,
    // urgency, image, actions: [{identifier, text}], receivedAt, read, ref }
    // -- ref is the live Notification* (for dismiss()/action invoke()), kept
    // *alongside* the snapshot fields, never the only copy of display data,
    // since trackedNotifications is not trusted to keep it alive/accessible.
    property var history: []

    readonly property int unreadCount: history.filter(n => !n.read).length

    // Apps that have notified, { appName: { icon, last } } -- the Settings
    // app's Notifications page builds its per-app table from this (written
    // into the status file as `apps`, most recent first, capped at 40).
    property var seenApps: ({})

    // Written by the Settings app (qs -c settings), read-only here -- see
    // _prefsFile below. Missing keys fall back to these defaults.
    readonly property var defaultPrefs: ({
        v: 1,
        dnd: { on: false, until: 0 },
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
    })
    property var prefs: defaultPrefs

    // Session-only block list -- deliberately NOT persisted to disk (see
    // _persist()/_statusFile below, which only ever writes mode/unread/
    // flicker): resets to empty on every restart of this shell, unlike the
    // full per-app-prefs-file design considered for a permanent block list.
    property var blockedApps: ({})

    function blockApp(appName) {
        if (!appName || root.blockedApps[appName]) return
        root.blockedApps = Object.assign({}, root.blockedApps, { [appName]: true })
    }

    // Quickshell.iconPath() only resolves icon-theme *names* via
    // QIcon::fromTheme() -- handed an absolute path (several senders, e.g.
    // HyprQuickFrame's notify-send -i <path>, do this) it doesn't fail
    // loudly, it silently returns a synthesized "missing icon" pixmap
    // (IconImageProvider::missingPixmap), so IconImage never even sees
    // Image.Error and just renders the broken-image glyph as if it loaded
    // fine. A literal path/URI is meant to be used directly as the image
    // source instead of round-tripped through the theme resolver -- and a
    // bare "/..." path needs an explicit file:// scheme, since QML this
    // shell's own .qml is loaded from a qrc: resource, so an unscoped
    // absolute-looking path resolves against that qrc: base instead of the
    // real filesystem (confirmed live: "/usr/lib/kitty/logo/kitty.png"
    // became "qrc:/usr/lib/kitty/logo/kitty.png" and failed to load).
    function _resolveAppIcon(appIcon) {
        if (!appIcon) return ""
        if (appIcon.startsWith("file://")) return appIcon
        if (appIcon.startsWith("/")) return "file://" + appIcon
        return Quickshell.iconPath(appIcon, "")
    }

    property NotificationServer server: NotificationServer {
        bodySupported: true
        bodyMarkupSupported: true
        actionsSupported: true
        imageSupported: true
        persistenceSupported: true

        onNotification: function (notification) {
            const appPrefs = root.prefs.apps[notification.appName] || {}
            if (root.blockedApps[notification.appName]) {
                try { notification.dismiss() } catch (e) {
                    // Already closed server-side -- fine.
                }
                return
            }

            notification.tracked = true

            const entry = {
                id: notification.id,
                appName: notification.appName,
                appIcon: root._resolveAppIcon(notification.appIcon),
                summary: notification.summary,
                body: notification.body,
                urgency: notification.urgency,
                image: notification.image,
                actions: notification.actions.map(a => ({ identifier: a.identifier, text: a.text })),
                receivedAt: Date.now(),
                read: appPrefs.muted === true,
                ref: notification,
                // Output name the toast goes to under routing "follow" --
                // resolved now, while the sender's window is most likely
                // still the one that matches.
                routeMonitor: root.prefs.routing === "follow" ? root._monitorOfApp(notification.appName) : ""
            }

            let next = [entry, ...root._pruned(root.history)]
            if (next.length > root.maxEntries) next = next.slice(0, root.maxEntries)
            root.history = next
            root._noteApp(notification.appName, entry.appIcon)

            // The underlying C++ Notification can be destroyed by the
            // server (natural expiry, the sending app cancelling it, etc)
            // independently of anything this history entry's `ref` is used
            // for -- calling dismiss()/expire() on it afterwards logs a
            // "Cannot close destroyed notification" error that a JS
            // try/catch does NOT suppress (it's emitted from the C++ side,
            // not thrown as a catchable exception). Null out `ref` as soon
            // as it closes so dismiss()/toast-expiry skip it instead.
            notification.closed.connect(function () {
                root.history = root.history.map(n =>
                    (n.id === entry.id && n.receivedAt === entry.receivedAt) ? Object.assign({}, n, { ref: null }) : n)
            })

            const outcome = root._outcome(entry, appPrefs)
            if (outcome !== "silent") root._pulseFlicker()
            if (outcome === "banner") {
                root.toast(entry)
                if (root.prefs.sound && appPrefs.sound !== false && root.prefs.soundFile)
                    Quickshell.execDetached(["pw-play", root.prefs.soundFile])
            }

            root._persist()
        }
    }

    // "banner" (toast + optional sound), "quiet" (logged + bell flicker,
    // the old "minimal" behavior) or "silent" (logged only). The global
    // mode is applied first so the bell's display/minimal/muted keep
    // working exactly as before; prefs only ever quiet things further,
    // except that critical urgency, high-priority and bypass-DND apps skip
    // the DND/schedule/fullscreen quieting.
    function _outcome(entry, appPrefs) {
        if (root.mode === "muted" || appPrefs.muted === true) return "silent"
        if (appPrefs.priority === "low") return "silent"
        if (root.mode === "minimal") return "quiet"
        if (appPrefs.banner === false) return "quiet"
        const critical = entry.urgency === NotificationUrgency.Critical
        const bypass = critical || appPrefs.priority === "high"
            || (root.prefs.bypassDnd || []).indexOf(entry.appName) !== -1
        if (!bypass && root._quietNow()) return "quiet"
        return "banner"
    }

    function _dndActive() {
        const d = root.prefs.dnd || {}
        return d.on === true && (!d.until || d.until > Date.now())
    }

    function _minutes(hhmm) {
        const m = /^(\d{1,2}):(\d{2})$/.exec(hhmm || "")
        return m ? (parseInt(m[1]) * 60 + parseInt(m[2])) : -1
    }

    function _inSchedule() {
        const sc = root.prefs.schedule || {}
        if (sc.on !== true) return false
        const from = root._minutes(sc.from), to = root._minutes(sc.to)
        if (from < 0 || to < 0 || from === to) return false
        const d = new Date()
        const now = d.getHours() * 60 + d.getMinutes()
        // Wraps midnight when from > to (22:00 -> 07:00).
        return from < to ? (now >= from && now < to) : (now >= from || now < to)
    }

    function _fullscreenNow() {
        if (root.prefs.quietFullscreen !== true) return false
        const m = Hyprland.focusedMonitor
        return !!(m && m.activeWorkspace && m.activeWorkspace.hasFullscreen)
    }

    function _quietNow() {
        return root._dndActive() || root._inSchedule() || root._fullscreenNow()
    }

    // Monitor name of the sender's window (appId / class matched against
    // the notification's appName, case-insensitive; the activated window
    // wins), else the focused monitor.
    function _monitorOfApp(appName) {
        const want = (appName || "").toLowerCase()
        let hit = null
        if (want) {
            for (const t of Hyprland.toplevels.values) {
                const ids = [t.wayland ? t.wayland.appId : "",
                             t.lastIpcObject ? t.lastIpcObject.class : "",
                             t.lastIpcObject ? t.lastIpcObject.initialClass : ""]
                if (!ids.some(id => id && (id.toLowerCase() === want
                        || id.toLowerCase().endsWith("." + want)))) continue
                if (!hit || t.activated) hit = t
            }
        }
        const m = (hit && hit.monitor) || Hyprland.focusedMonitor
        return m ? m.name : ""
    }

    function _noteApp(appName, icon) {
        if (!appName) return
        const next = Object.assign({}, root.seenApps)
        // An icon-less notification keeps the icon seen before.
        next[appName] = { icon: icon || (next[appName] ? next[appName].icon : ""), last: Date.now() }
        const names = Object.keys(next).sort((a, b) => next[b].last - next[a].last)
        for (const n of names.slice(40)) delete next[n]
        root.seenApps = next
    }

    // historyDays 0 = no age limit (maxEntries still caps the list).
    function _pruned(list) {
        const days = root.prefs.historyDays | 0
        if (days <= 0) return list
        const cutoff = Date.now() - days * 86400000
        return list.filter(n => n.receivedAt >= cutoff)
    }

    property Timer _pruneTimer: Timer {
        interval: 3600000
        running: true
        repeat: true
        onTriggered: {
            const kept = root._pruned(root.history)
            if (kept.length === root.history.length) return
            root.history = kept
            root._persist()
        }
    }

    property FileView _prefsFile: FileView {
        path: "file://" + Quickshell.env("HOME") + "/.local/state/quickshell/notifications-prefs.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            try {
                const data = JSON.parse(text())
                const p = Object.assign({}, root.defaultPrefs, data)
                p.dnd = Object.assign({}, root.defaultPrefs.dnd, data.dnd || {})
                p.schedule = Object.assign({}, root.defaultPrefs.schedule, data.schedule || {})
                p.apps = data.apps || {}
                p.bypassDnd = data.bypassDnd || []
                root.prefs = p
            } catch (e) {
                root.prefs = root.defaultPrefs
            }
        }
        onLoadFailed: root.prefs = root.defaultPrefs
    }

    // Emitted for NotificationToast to pick up -- kept out of the history
    // write path so muted/minimal modes never even construct a toast.
    signal toast(var entry)

    property Timer _flickerTimer: Timer {
        interval: 1800
        onTriggered: {
            root.flicker = false
            root._persist()
        }
    }

    function _pulseFlicker() {
        root.flicker = true
        root._persist()
        root._flickerTimer.restart()
    }

    function setMode(newMode) {
        if (root.mode !== "muted") root.lastActiveMode = root.mode
        root.mode = newMode
        root._persist()
    }

    function toggleMute() {
        if (root.mode === "muted") setMode(root.lastActiveMode)
        else setMode("muted")
    }

    function clearAll() {
        root.history = []
        root._persist()
    }

    function markAllRead() {
        if (root.unreadCount === 0) return
        root.history = root.history.map(n => n.read ? n : Object.assign({}, n, { read: true }))
        root._persist()
    }

    function dismiss(entry) {
        try {
            if (entry.ref) entry.ref.dismiss()
        } catch (e) {
            // Already closed server-side -- fine, just drop it locally below.
        }
        root.history = root.history.filter(n => n.id !== entry.id || n.receivedAt !== entry.receivedAt)
        root._persist()
    }

    property FileView _statusFile: FileView {
        path: "file://" + Quickshell.env("HOME") + "/.local/state/quickshell/notifications-status.json"
        watchChanges: false
        printErrors: false
        onLoaded: {
            try {
                const data = JSON.parse(text())
                if (data.mode) {
                    root.mode = data.mode
                    root.lastActiveMode = data.mode === "muted" ? "display" : data.mode
                }
                const seen = {}
                for (const a of (data.apps || [])) if (a && a.name) seen[a.name] = { icon: a.icon || "", last: a.last || 0 }
                root.seenApps = seen
            } catch (e) {
                // Missing/corrupt -- keep the "display" default.
            }
        }
        onLoadFailed: {} // first run, file doesn't exist yet -- fine
    }

    // Coalesces bursts (a new notification alone calls _persist() for the
    // history write and again for the flicker pulse) into one file write and
    // one waybar signal.
    property Timer _persistTimer: Timer {
        interval: 50
        onTriggered: root._persistNow()
    }

    function _persist() {
        root._persistTimer.restart()
    }

    function _persistNow() {
        root._statusFile.setText(JSON.stringify({
            mode: root.mode,
            unread: root.unreadCount,
            flicker: root.flicker,
            apps: Object.keys(root.seenApps)
                .sort((a, b) => root.seenApps[b].last - root.seenApps[a].last)
                .map(n => ({ name: n, icon: root.seenApps[n].icon, last: root.seenApps[n].last }))
        }))
        // Signal 8 is free (confirmed via ~/.config/waybar/config.jsonc --
        // no existing module used a `signal` attribute yet) -- wakes the
        // waybar bell module immediately instead of waiting out its
        // interval fallback. execDetached (not a local Process{running:true})
        // since this state object outlives any one caller and shouldn't hold
        // a Process child around between calls.
        Quickshell.execDetached(["pkill", "-RTMIN+8", "waybar"])
    }
}
