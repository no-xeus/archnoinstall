import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Networking
import Quickshell.Bluetooth
import "qrcode.js" as QR

// Shared between the panels shelf (panels/panels/) and the settings window
// (settings/sections/) -- the two copies are kept identical; edit here and
// copy over (qrcode.js travels with it). settingsMode swaps the "Settings"
// chip for "Advanced" (nmtui) and shows the visible-rows preference.
Column {
    id: content
    property var theme: ({ background: "#1a1b26", darkBackground: "#13141c", lighterBackground: "#24283b", foreground: "#a9b1d6", darkForeground: "#565f89", accent: "#7aa2f7", selection: "#292e42", muted: "#414868", red: "#f7768e", orange: "#eb927b", yellow: "#e0af68", green: "#9ece6a", cyan: "#449dab", blue: "#7aa2f7", magenta: "#ad8ee6" })
    property bool settingsMode: false
    signal closeRequested()

    width: 340
    spacing: 10
    focus: true

    readonly property int toggleCenterOffset: 27
    readonly property int rowHeight: 38
    readonly property string iconFont: "Font Awesome 7 Free"

    // ---------------------------------------------------------------- devices

    readonly property var wiredDevice: {
        const list = Networking.devices ? Networking.devices.values : []
        for (const d of list) if (d.type === DeviceType.Wired) return d
        return null
    }
    readonly property var wifiDevice: {
        const list = Networking.devices ? Networking.devices.values : []
        for (const d of list) if (d.type === DeviceType.Wifi) return d
        return null
    }
    readonly property var btAdapter: Bluetooth.defaultAdapter
    readonly property bool airplaneMode: !Networking.wifiEnabled && (!content.btAdapter || !content.btAdapter.enabled)
    readonly property bool hotspotActive: content.wifiDevice !== null && content.wifiDevice.mode === WifiDeviceMode.AccessPoint

    // --------------------------------------------------------------- networks

    // signalStrength is documented as 0-1 but treat 0-100 the same way.
    function strengthPct(n) {
        const s = n ? n.signalStrength : 0
        return s <= 1 ? Math.round(s * 100) : Math.round(s)
    }
    function rank(n) {
        return (n.connected ? 1000 : 0) + (n.known ? 500 : 0) + content.strengthPct(n)
    }
    function isOpenSecurity(n) {
        return n.security === WifiSecurityType.Open || n.security === WifiSecurityType.Owe
    }
    function isEapSecurity(n) {
        return n.security === WifiSecurityType.Wpa2Eap || n.security === WifiSecurityType.WpaEap
            || n.security === WifiSecurityType.Wpa3SuiteB192 || n.security === WifiSecurityType.DynamicWep
            || n.security === WifiSecurityType.Leap
    }

    // One row per SSID (several access points can share a name), hidden
    // SSIDs dropped; connected first, then saved, then by signal.
    readonly property var wifiNetworks: {
        if (!wifiDevice || !wifiDevice.networks) return []
        const best = {}
        for (const n of wifiDevice.networks.values) {
            if (!n || !n.name) continue
            const cur = best[n.name]
            if (!cur || content.rank(n) > content.rank(cur)) best[n.name] = n
        }
        return Object.values(best).sort((a, b) => content.rank(b) - content.rank(a))
    }
    property string searchText: ""
    readonly property bool searchVisible: content.wifiNetworks.length > 6 || content.searchText !== ""
    readonly property var liveNetworks: {
        const q = content.searchText.trim().toLowerCase()
        if (q === "") return content.wifiNetworks
        return content.wifiNetworks.filter(n => n.name.toLowerCase().indexOf(q) !== -1)
    }

    // While a row is expanded the order is frozen: re-sorting on every signal
    // tick would recreate the delegates and yank focus out of the password
    // field mid-typing. Networks that vanish are still dropped.
    property var displayNetworks: []
    readonly property bool freezeList: content.expandedSsid !== ""
    onLiveNetworksChanged: {
        if (!content.freezeList) content.displayNetworks = content.liveNetworks
        else content.displayNetworks = content.displayNetworks.filter(n => n && content.liveNetworks.indexOf(n) !== -1)
    }
    onFreezeListChanged: if (!content.freezeList) content.displayNetworks = content.liveNetworks

    readonly property bool searching: content.wifiDevice !== null && Networking.wifiEnabled
                                       && content.wifiNetworks.length === 0 && !content.noNetworksElapsed
    property bool noNetworksElapsed: false

    property var freqBySsid: ({})
    function freqLabel(ssid) {
        const f = content.freqBySsid[ssid]
        if (f === undefined || isNaN(f)) return ""
        if (f < 3000) return "2.4 GHz"
        if (f < 5925) return "5 GHz"
        return "6 GHz"
    }

    // ------------------------------------------------------ expanded row state

    // expandMode: "psk" (password), "eap" (enterprise login), "details"
    // (connected/saved network info + actions), "share" (QR code).
    property string expandedSsid: ""
    property string expandMode: ""
    property real expandedExtra: 0
    readonly property var expandedNetwork: content.wifiNetworks.find(n => n.name === content.expandedSsid) || null
    readonly property bool formOpen: content.expandMode === "psk" || content.expandMode === "eap" || content.otherFormOpen

    property string pskText: ""
    property string formError: ""
    property bool formBusy: false

    property int eapMethod: 0
    readonly property var eapMethods: [
        { label: "PEAP", eap: "peap", phase2: "mschapv2" },
        { label: "TTLS / PAP", eap: "ttls", phase2: "pap" },
        { label: "TTLS / MSCHAPv2", eap: "ttls", phase2: "mschapv2" }
    ]
    property string eapIdentity: ""
    property string eapPassword: ""
    property string eapCaCert: ""

    property var details: ({})
    // Saved Wi-Fi profiles from NetworkManager: { uuid, ssid, autoconnect,
    // metered, keyMgmt, hidden, state }. Covers hidden / out-of-range
    // networks that never show up in the scan list.
    property var savedProfiles: []
    readonly property var activeProfile: content.savedProfiles.find(p => p.ssid === content.expandedSsid) || null
    readonly property var offscreenProfiles: content.savedProfiles.filter(p => !content.wifiNetworks.some(n => n.name === p.ssid))
    property bool savedExpanded: false
    property string newPassword: ""
    property bool passwordSaved: false
    property string sharePassword: ""
    property bool shareLoaded: false

    function openExpand(ssid, mode) {
        content.otherFormOpen = false
        content.expandedSsid = ssid
        content.expandMode = mode
        content.pskText = ""
        content.formError = ""
        content.formBusy = false
        content.eapIdentity = ""
        content.eapPassword = ""
        content.eapCaCert = ""
        content.details = ({})
        content.newPassword = ""
        content.passwordSaved = false
        content.sharePassword = ""
        content.shareLoaded = false
        if (mode === "details") content.loadDetails()
    }
    function toggleExpand(ssid, mode) {
        if (content.expandedSsid === ssid && content.expandMode === mode) content.closeExpand()
        else content.openExpand(ssid, mode)
    }
    function closeExpand() {
        content.expandedSsid = ""
        content.expandMode = ""
        content.expandedExtra = 0
        content.pskText = ""
        content.eapPassword = ""
        content.sharePassword = ""
        content.newPassword = ""
        content.formError = ""
        content.formBusy = false
        content.forceActiveFocus()
    }

    function activate(n) {
        if (!n || n.stateChanging) return
        if (n.connected) content.toggleExpand(n.name, "details")
        else if (n.known || content.isOpenSecurity(n)) n.connect()
        else if (content.isEapSecurity(n)) content.toggleExpand(n.name, "eap")
        else content.toggleExpand(n.name, "psk")
    }

    function submitPsk() {
        if (content.expandedNetwork && content.pskText !== "") {
            content.formError = ""
            content.expandedNetwork.connectWithPsk(content.pskText)
        }
    }

    Connections {
        target: content.expandedNetwork
        function onConnectionFailed(reason) {
            if (content.expandMode === "psk") content.formError = ConnectionFailReason.toString(reason)
        }
        function onConnectedChanged() {
            if (content.expandedNetwork && content.expandedNetwork.connected && content.expandMode === "psk")
                content.closeExpand()
        }
    }

    // --------------------------------------------------------- process helper

    // Runs a command (stderr folded into stdout) and calls back with
    // (exitCode, output). Secrets go through `env`, never the argv here, so
    // they don't end up in Quickshell's logs.
    Component {
        id: jobComponent
        Process {
            id: job
            property var callback: null
            stdout: StdioCollector {
                onStreamFinished: {
                    const m = text.match(/__EXIT:(\d+)\s*$/)
                    const code = m ? parseInt(m[1]) : -1
                    const out = m ? text.slice(0, m.index) : text
                    if (job.callback) job.callback(code, out.trim())
                    job.destroy()
                }
            }
        }
    }
    function run(args, callback, env) {
        const job = jobComponent.createObject(content, {
            command: ["sh", "-c", "\"$@\" 2>&1; echo \"__EXIT:$?\"", "sh"].concat(args),
            callback: callback || null,
            environment: env || ({})
        })
        job.running = true
    }
    function unescapeNm(s) { return s.replace(/\\(.)/g, "$1") }
    function splitTerse(line) {
        const parts = []
        let cur = ""
        for (let i = 0; i < line.length; i++) {
            const c = line[i]
            if (c === "\\" && i + 1 < line.length) { cur += line[++i]; continue }
            if (c === ":") { parts.push(cur); cur = ""; continue }
            cur += c
        }
        parts.push(cur)
        return parts
    }
    function nmError(out) {
        const lines = out.split("\n").filter(l => l.trim() !== "")
        const err = lines.reverse().find(l => l.indexOf("Error") !== -1) || lines[0] || "Failed"
        return err.replace(/^Error:\s*/, "")
    }

    // Adds a Wi-Fi connection profile (props are nmcli property/value pairs;
    // the literal "@SECRET@" is swapped for $NM_SECRET inside the script) and
    // activates it, deleting the profile again if activation fails.
    readonly property string addAndActivateScript: [
        'n=$#; i=0',
        'while [ $i -lt $n ]; do a=$1; shift; [ "$a" = "@SECRET@" ] && a=$NM_SECRET; set -- "$@" "$a"; i=$((i+1)); done',
        'out=$(nmcli connection add type wifi "$@" 2>&1) || { printf "%s\\n" "$out"; exit 1; }',
        'uuid=$(printf "%s" "$out" | sed -n "s/.*(\\([0-9a-f-]\\{36\\}\\)).*/\\1/p")',
        'nmcli --wait 45 connection up uuid "$uuid" && exit 0',
        'nmcli connection delete uuid "$uuid" >/dev/null 2>&1',
        'exit 1'
    ].join("\n")
    function addAndActivate(props, secret) {
        content.formBusy = true
        content.formError = ""
        content.run(["sh", "-c", content.addAndActivateScript, "sh"].concat(props), (code, out) => {
            content.formBusy = false
            if (code === 0) {
                content.otherFormOpen = false
                content.closeExpand()
            } else {
                content.formError = content.nmError(out)
            }
        }, { NM_SECRET: secret || "" })
    }

    function submitEap() {
        if (!content.wifiDevice || content.eapIdentity === "") return
        const m = content.eapMethods[content.eapMethod]
        const props = ["con-name", content.expandedSsid, "ifname", content.wifiDevice.name, "ssid", content.expandedSsid,
                       "wifi-sec.key-mgmt", "wpa-eap", "802-1x.eap", m.eap, "802-1x.phase2-auth", m.phase2,
                       "802-1x.identity", content.eapIdentity, "802-1x.password", "@SECRET@"]
        const ca = content.eapCaCert.trim().replace(/^~\//, Quickshell.env("HOME") + "/")
        if (ca !== "") props.push("802-1x.ca-cert", ca)
        content.addAndActivate(props, content.eapPassword)
    }

    // --------------------------------------------------- hidden network form

    property bool otherFormOpen: false
    property string otherSsid: ""
    property int otherSecurity: 1 // 0 open, 1 WPA/WPA2, 2 WPA3
    property string otherPassword: ""
    function openOtherForm() {
        content.closeExpand()
        content.otherFormOpen = true
        content.otherSsid = ""
        content.otherPassword = ""
        content.otherSecurity = 1
        content.formError = ""
    }
    function closeOtherForm() {
        content.otherFormOpen = false
        content.otherPassword = ""
        content.formError = ""
        content.formBusy = false
        content.forceActiveFocus()
    }
    function submitOther() {
        if (!content.wifiDevice || content.otherSsid === "") return
        const props = ["con-name", content.otherSsid, "ifname", content.wifiDevice.name, "ssid", content.otherSsid,
                       "802-11-wireless.hidden", "yes"]
        if (content.otherSecurity === 1) props.push("wifi-sec.key-mgmt", "wpa-psk", "wifi-sec.psk", "@SECRET@")
        if (content.otherSecurity === 2) props.push("wifi-sec.key-mgmt", "sae", "wifi-sec.psk", "@SECRET@")
        content.addAndActivate(props, content.otherPassword)
    }

    // ------------------------------------------------ details / saved profile

    function loadSavedProfiles() {
        content.run(["sh", "-c",
            "nmcli -g UUID,TYPE connection show | grep ':802-11-wireless$' | cut -d: -f1 | while read -r u; do "
            + "printf '%s\\t' \"$u\"; nmcli -g 802-11-wireless.ssid,connection.autoconnect,connection.metered,802-11-wireless-security.key-mgmt,802-11-wireless.hidden connection show uuid \"$u\" | tr '\\n' '\\t'; echo; done; "
            + "echo ---; nmcli -g UUID,STATE connection show --active"], (code, out) => {
            if (code !== 0) return
            const halves = out.split("---")
            const states = {}
            for (const line of (halves[1] || "").trim().split("\n")) {
                const f = content.splitTerse(line)
                if (f.length >= 2) states[f[0]] = f[1]
            }
            const list = []
            for (const line of (halves[0] || "").trim().split("\n")) {
                const f = line.split("\t")
                if (f.length < 6 || f[0] === "") continue
                list.push({ uuid: f[0], ssid: content.unescapeNm(f[1]), autoconnect: f[2] === "yes", metered: f[3] === "yes",
                            keyMgmt: f[4], hidden: f[5] === "yes", state: states[f[0]] || "" })
            }
            // Reassigning recreates the delegates (and drops a half-typed
            // password), so only do it when something actually changed.
            if (JSON.stringify(list) !== JSON.stringify(content.savedProfiles)) content.savedProfiles = list
        })
    }
    function updateProfile(uuid, patch) {
        content.savedProfiles = content.savedProfiles.map(p => p.uuid === uuid ? Object.assign({}, p, patch) : p)
    }
    function securityLabel(keyMgmt) {
        switch (keyMgmt) {
        case "": case "none": return "Open"
        case "owe": return "Enhanced Open"
        case "wpa-psk": return "WPA/WPA2"
        case "sae": return "WPA3"
        case "wpa-eap": case "wpa-eap-suite-b-192": return "Enterprise"
        default: return keyMgmt
        }
    }
    readonly property bool expandedIsActive: (content.expandedNetwork !== null && content.expandedNetwork.connected)
                                             || (content.activeProfile !== null && content.activeProfile.state === "activated")

    function loadDetails() {
        const ssid = content.expandedSsid
        if (!content.expandedIsActive || !content.wifiDevice) return
        content.run(["sh", "-c",
            'nmcli -g IP4.ADDRESS,IP4.GATEWAY,IP4.DNS,GENERAL.HWADDR device show "$1"; echo ---; '
            + 'nmcli -g IN-USE,CHAN,FREQ,RATE device wifi list ifname "$1" --rescan no | grep "^\\*"',
            "sh", content.wifiDevice.name], (code, out) => {
            if (content.expandedSsid !== ssid) return
            const halves = out.split("---")
            const dev = (halves[0] || "").trim().split("\n")
            const wifi = content.splitTerse(((halves[1] || "").trim().split("\n")[0]) || "")
            content.details = {
                ip: (dev[0] || "").split(" | ").join(", "),
                gateway: dev[1] || "",
                dns: (dev[2] || "").split(" | ").join(", "),
                mac: content.unescapeNm(dev[3] || ""),
                channel: wifi[1] || "",
                rate: wifi[3] || ""
            }
        })
    }
    function setProfileFlag(key, nmKey, value) {
        const p = content.activeProfile
        if (!p) return
        const patch = {}
        patch[key] = value
        content.updateProfile(p.uuid, patch)
        content.run(["nmcli", "connection", "modify", "uuid", p.uuid, nmKey, value ? "yes" : "no"])
    }
    function changePassword() {
        const p = content.activeProfile
        if (!p || content.newPassword === "") return
        content.formBusy = true
        content.formError = ""
        content.run(["sh", "-c", 'nmcli connection modify uuid "$1" wifi-sec.psk "$NM_SECRET"', "sh", p.uuid], (code, out) => {
            content.formBusy = false
            if (code === 0) {
                content.newPassword = ""
                content.passwordSaved = true
            } else {
                content.formError = content.nmError(out)
            }
        }, { NM_SECRET: content.newPassword })
    }
    function profileUp(p) {
        content.updateProfile(p.uuid, { state: "activating" })
        content.run(["nmcli", "connection", "up", "uuid", p.uuid], () => content.loadSavedProfiles())
    }
    function profileDown(p) {
        content.updateProfile(p.uuid, { state: "deactivating" })
        content.run(["nmcli", "connection", "down", "uuid", p.uuid], () => content.loadSavedProfiles())
    }
    function forgetProfile(p) {
        content.savedProfiles = content.savedProfiles.filter(x => x.uuid !== p.uuid)
        content.run(["nmcli", "connection", "delete", "uuid", p.uuid], () => content.loadSavedProfiles())
    }
    function openShare() {
        const ssid = content.expandedSsid
        const p = content.activeProfile
        content.expandMode = "share"
        content.shareLoaded = false
        content.sharePassword = ""
        if (!p || content.shareSecurity() === "nopass") {
            content.shareLoaded = true
            return
        }
        content.run(["nmcli", "-s", "-g", "802-11-wireless-security.psk", "connection", "show", "uuid", p.uuid], (code, out) => {
            if (content.expandedSsid !== ssid) return
            content.sharePassword = code === 0 ? content.unescapeNm(out) : ""
            content.shareLoaded = true
        })
    }
    function shareSecurity() {
        const k = content.activeProfile ? content.activeProfile.keyMgmt : ""
        if (k === "" || k === "none" || k === "owe") return "nopass"
        return k === "sae" ? "SAE" : "WPA"
    }

    // ------------------------------------------------------------------ wired

    property string wiredIp: ""
    property bool wiredBusy: false
    function loadWiredIp() {
        if (!content.wiredDevice || !content.wiredDevice.connected) { content.wiredIp = ""; return }
        content.run(["nmcli", "-g", "IP4.ADDRESS", "device", "show", content.wiredDevice.name], (code, out) => {
            content.wiredIp = code === 0 ? out.split(" | ")[0] : ""
        })
    }
    onWiredDeviceChanged: content.loadWiredIp()
    Connections {
        target: content.wiredDevice
        function onConnectedChanged() { content.loadWiredIp() }
    }
    function toggleWired() {
        const d = content.wiredDevice
        if (!d) return
        if (d.connected) { d.disconnect(); return }
        content.wiredBusy = true
        content.run(["nmcli", "device", "connect", d.name], () => { content.wiredBusy = false })
    }

    // -------------------------------------------------------------------- VPN

    property var vpns: []
    property var vpnBusy: ({})
    function loadVpns() {
        content.run(["nmcli", "-t", "-f", "NAME,UUID,TYPE,ACTIVE", "connection", "show"], (code, out) => {
            if (code !== 0) return
            const list = []
            for (const line of out.split("\n")) {
                const f = content.splitTerse(line)
                if (f.length < 4 || (f[2] !== "vpn" && f[2] !== "wireguard")) continue
                list.push({ name: f[0], uuid: f[1], type: f[2], active: f[3] === "yes" })
            }
            if (JSON.stringify(list) !== JSON.stringify(content.vpns)) content.vpns = list
        })
    }
    function toggleVpn(v) {
        const busy = Object.assign({}, content.vpnBusy)
        busy[v.uuid] = true
        content.vpnBusy = busy
        content.run(["nmcli", "connection", v.active ? "down" : "up", "uuid", v.uuid], () => {
            const b = Object.assign({}, content.vpnBusy)
            delete b[v.uuid]
            content.vpnBusy = b
            content.loadVpns()
        })
    }
    Timer {
        interval: 4000
        repeat: true
        running: true
        onTriggered: {
            content.loadVpns()
            content.loadSavedProfiles()
        }
    }

    // ---------------------------------------------------------------- hotspot

    property bool hotspotBusy: false
    property string hotspotSsid: ""
    property string hotspotPassword: ""
    property bool hotspotShowPassword: false
    property bool hotspotShowQr: false
    function loadHotspot() {
        if (!content.hotspotActive || !content.wifiDevice) return
        content.run(["sh", "-c",
            'c=$(nmcli -g GENERAL.CONNECTION device show "$1"); nmcli -s -g 802-11-wireless.ssid,802-11-wireless-security.psk connection show id "$c"',
            "sh", content.wifiDevice.name], (code, out) => {
            if (code !== 0) return
            const l = out.split("\n")
            content.hotspotSsid = content.unescapeNm(l[0] || "")
            content.hotspotPassword = content.unescapeNm(l[1] || "")
        })
    }
    onHotspotActiveChanged: {
        content.hotspotShowQr = false
        content.hotspotShowPassword = false
        content.loadHotspot()
    }
    function toggleHotspot() {
        if (!content.wifiDevice) return
        content.hotspotBusy = true
        const done = () => { content.hotspotBusy = false; content.loadHotspot() }
        if (content.hotspotActive) {
            content.run(["sh", "-c", 'c=$(nmcli -g GENERAL.CONNECTION device show "$1"); nmcli connection down id "$c"',
                         "sh", content.wifiDevice.name], done)
        } else {
            // Reuse an existing "Hotspot" profile, otherwise create one named
            // after the host with a random password.
            content.run(["sh", "-c",
                'if [ "$(nmcli radio wifi)" != enabled ]; then nmcli radio wifi on; sleep 3; fi; '
                + 'if nmcli -g NAME connection show | grep -qx Hotspot; then nmcli connection up id Hotspot ifname "$1"; '
                + 'else nmcli device wifi hotspot ifname "$1" con-name Hotspot ssid "$(cat /proc/sys/kernel/hostname)" '
                + 'password "$(tr -dc A-Za-z0-9 </dev/urandom | head -c 12)"; fi',
                "sh", content.wifiDevice.name], done)
        }
    }

    // ----------------------------------------------------------------- misc

    function setAirplane(on) {
        Networking.wifiEnabled = !on
        if (content.btAdapter) content.btAdapter.enabled = !on
    }

    property bool rescanning: false
    function rescan() {
        if (!content.wifiDevice || content.rescanning) return
        content.rescanning = true
        content.wifiDevice.scannerEnabled = false
        content.wifiDevice.scannerEnabled = true
        content.run(["nmcli", "device", "wifi", "rescan"])
        rescanTimer.restart()
    }
    Timer {
        id: rescanTimer
        interval: 3500
        onTriggered: { content.rescanning = false; freqProc.running = true }
    }

    function openSettings() {
        if (content.settingsMode) {
            Quickshell.execDetached(["sh", "-c", '${TERMINAL:-kitty} -e nmtui'])
        } else {
            Quickshell.execDetached(["qs", "ipc", "-c", "settings", "call", "settings", "open", "wifi"])
            content.closeRequested()
        }
    }

    // Visible rows preference, shared by the shelf and the settings window.
    property int maxRows: 5
    FileView {
        id: prefsFile
        path: "file://" + Quickshell.env("HOME") + "/.local/state/quickshell/network-panel.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            try {
                const d = JSON.parse(text())
                if (d.visibleRows >= 3 && d.visibleRows <= 8) content.maxRows = d.visibleRows
            } catch (e) {
                // Missing/corrupt -- keep default.
            }
        }
    }
    function setMaxRows(n) {
        content.maxRows = n
        prefsFile.setText(JSON.stringify({ visibleRows: n }) + "\n")
    }

    // ------------------------------------------------------------- lifecycle

    property bool scanTriggered: false
    function _maybeScanOnOpen() {
        if (content.wifiDevice && !content.scanTriggered) {
            content.scanTriggered = true
            content.wifiDevice.scannerEnabled = false
            content.wifiDevice.scannerEnabled = true
            freqProc.running = true
        }
    }
    onWifiDeviceChanged: content._maybeScanOnOpen()
    Component.onCompleted: {
        content.displayNetworks = content.liveNetworks
        content._maybeScanOnOpen()
        content.loadVpns()
        content.loadSavedProfiles()
        content.loadWiredIp()
        content.loadHotspot()
        if (Networking.canCheckConnectivity && Networking.connectivityCheckEnabled) Networking.checkConnectivity()
    }

    property bool freqFetched: false
    onWifiNetworksChanged: {
        if (content.wifiNetworks.length > 0 && !content.freqFetched) {
            content.freqFetched = true
            freqProc.running = true
        }
    }

    Timer {
        interval: 7500
        running: content.wifiDevice !== null && Networking.wifiEnabled && content.wifiNetworks.length === 0
        onTriggered: content.noNetworksElapsed = true
        onRunningChanged: if (running) content.noNetworksElapsed = false
    }

    Process {
        id: freqProc
        command: ["nmcli", "-t", "-f", "FREQ,SSID", "device", "wifi", "list"]
        stdout: StdioCollector {
            onStreamFinished: {
                const map = {}
                const lines = text.split("\n")
                for (const line of lines) {
                    if (!line) continue
                    const idx = line.indexOf(":")
                    if (idx < 0) continue
                    const freq = parseInt(line.substring(0, idx))
                    const ssid = line.substring(idx + 1)
                    if (!ssid || map[ssid] !== undefined) continue
                    map[ssid] = freq
                }
                content.freqBySsid = map
            }
        }
    }

    // ---------------------------------------------------------------- keyboard

    property int kbIndex: -1
    property bool kbActive: false
    onDisplayNetworksChanged: if (content.kbIndex >= content.displayNetworks.length) content.kbIndex = content.displayNetworks.length - 1
    function moveKb(delta) {
        const count = content.displayNetworks.length
        if (count === 0) return
        content.kbActive = true
        content.kbIndex = content.kbIndex < 0 ? (delta > 0 ? 0 : count - 1)
                                              : Math.max(0, Math.min(count - 1, content.kbIndex + delta))
        networkFlick.positionViewAtIndex(content.kbIndex, ListView.Contain)
    }
    Keys.onPressed: (event) => {
        if (event.key === Qt.Key_Escape) {
            if (content.otherFormOpen) content.closeOtherForm()
            else if (content.expandedSsid !== "") content.closeExpand()
            else if (content.searchText !== "") { content.searchText = ""; searchField.text = ""; content.forceActiveFocus() }
            else content.closeRequested()
            event.accepted = true
            return
        }
        if (content.formOpen) return
        if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
            content.moveKb(event.key === Qt.Key_Down ? 1 : -1)
            event.accepted = true
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            if (content.kbIndex >= 0) content.activate(content.displayNetworks[content.kbIndex])
            event.accepted = true
        } else if (content.searchVisible && !searchField.input.activeFocus && event.text.length === 1 && event.text.trim() !== "") {
            searchField.input.forceActiveFocus()
            searchField.text += event.text
            event.accepted = true
        }
    }

    // ------------------------------------------------------ reusable widgets

    component Pill: Rectangle {
        id: pill
        property var t
        property bool checked: false
        property bool interactive: true
        signal toggled()
        width: 38; height: 20; radius: 10
        color: checked ? t.accent : t.muted
        opacity: interactive ? 1 : 0.4
        Rectangle {
            width: 16; height: 16; radius: 8
            color: pill.t.background
            x: pill.checked ? pill.width - width - 2 : 2
            anchors.verticalCenter: parent.verticalCenter
            Behavior on x { NumberAnimation { duration: 120 } }
        }
        MouseArea {
            anchors.fill: parent
            enabled: pill.interactive
            cursorShape: Qt.PointingHandCursor
            onClicked: pill.toggled()
        }
    }

    component Btn: Rectangle {
        id: btn
        property var t
        property string text: ""
        property string icon: ""
        property string kind: "normal" // "normal" | "primary" | "danger"
        property bool interactive: true
        signal clicked()
        readonly property color fg: kind === "primary" ? t.background : (kind === "danger" ? t.red : t.foreground)
        width: Math.max(56, btnRow.implicitWidth + 20)
        height: 26
        radius: 6
        color: kind === "primary" ? t.accent : (btnMouse.containsMouse ? t.selection : t.muted)
        opacity: interactive ? 1 : 0.5
        Row {
            id: btnRow
            anchors.centerIn: parent
            spacing: 5
            Text {
                visible: btn.icon !== ""
                anchors.verticalCenter: parent.verticalCenter
                text: btn.icon
                font.family: "Font Awesome 7 Free"; font.weight: Font.Black; font.pixelSize: 10
                color: btn.fg
            }
            Text { text: btn.text; font.pixelSize: 11; color: btn.fg; anchors.verticalCenter: parent.verticalCenter }
        }
        MouseArea {
            id: btnMouse
            anchors.fill: parent
            hoverEnabled: true
            enabled: btn.interactive
            cursorShape: Qt.PointingHandCursor
            onClicked: btn.clicked()
        }
    }

    component Field: Rectangle {
        id: field
        property var t
        property alias text: textInput.text
        property alias input: textInput
        property string placeholder: ""
        property bool secret: false
        property bool error: false
        property bool revealed: false
        signal accepted()
        height: 28
        radius: 6
        color: t.darkBackground
        border.width: 1
        border.color: error ? t.red : (textInput.activeFocus ? t.accent : t.selection)
        TextInput {
            id: textInput
            anchors.left: parent.left
            anchors.right: eye.left
            anchors.leftMargin: 8
            anchors.rightMargin: 6
            anchors.verticalCenter: parent.verticalCenter
            color: field.t.foreground
            selectionColor: field.t.selection
            font.pixelSize: 12
            clip: true
            selectByMouse: true
            echoMode: field.secret && !field.revealed ? TextInput.Password : TextInput.Normal
            onAccepted: field.accepted()
            Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: textInput.text === ""
                text: field.placeholder
                color: field.t.darkForeground
                font.pixelSize: 11
            }
        }
        Text {
            id: eye
            visible: field.secret
            width: visible ? implicitWidth : 0
            anchors.right: parent.right
            anchors.rightMargin: visible ? 8 : 0
            anchors.verticalCenter: parent.verticalCenter
            text: field.revealed ? "" : "" // fa-eye-slash / fa-eye
            font.family: "Font Awesome 7 Free"; font.weight: Font.Black; font.pixelSize: 11
            color: eyeMouse.containsMouse ? field.t.foreground : field.t.darkForeground
            MouseArea {
                id: eyeMouse
                anchors.fill: parent
                anchors.margins: -4
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: field.revealed = !field.revealed
            }
        }
    }

    component Segmented: Row {
        id: seg
        property var t
        property var options: []
        property int current: 0
        signal picked(int index)
        spacing: 4
        Repeater {
            model: seg.options
            delegate: Rectangle {
                required property int index
                required property var modelData
                width: segText.implicitWidth + 16
                height: 22
                radius: 5
                color: index === seg.current ? seg.t.accent : seg.t.muted
                Text {
                    id: segText
                    anchors.centerIn: parent
                    text: modelData
                    font.pixelSize: 10
                    color: index === seg.current ? seg.t.background : seg.t.foreground
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: seg.picked(index)
                }
            }
        }
    }

    component Chip: Rectangle {
        id: chip
        property var t
        property string icon: ""
        property string text: ""
        property bool active: false
        property bool interactive: true
        signal clicked()
        height: 30
        radius: 8
        color: active ? t.accent : (chipMouse.containsMouse ? t.selection : t.lighterBackground)
        opacity: interactive ? 1 : 0.4
        Row {
            anchors.centerIn: parent
            spacing: 6
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: chip.icon
                font.family: "Font Awesome 7 Free"; font.weight: Font.Black; font.pixelSize: 11
                color: chip.active ? chip.t.background : chip.t.foreground
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: chip.text
                font.pixelSize: 11
                color: chip.active ? chip.t.background : chip.t.foreground
            }
        }
        MouseArea {
            id: chipMouse
            anchors.fill: parent
            hoverEnabled: true
            enabled: chip.interactive
            cursorShape: Qt.PointingHandCursor
            onClicked: chip.clicked()
        }
    }

    component QrView: Rectangle {
        id: qr
        property string payload: ""
        width: 132
        height: 132
        radius: 6
        color: "white"
        onPayloadChanged: qrCanvas.requestPaint()
        Canvas {
            id: qrCanvas
            anchors.fill: parent
            anchors.margins: 10
            onPaint: {
                const ctx = getContext("2d")
                ctx.reset()
                const m = QR.encode(qr.payload)
                if (!m) return
                const cell = Math.floor(width / m.length)
                const off = Math.floor((width - cell * m.length) / 2)
                ctx.fillStyle = "black"
                for (let y = 0; y < m.length; y++)
                    for (let x = 0; x < m.length; x++)
                        if (m[y][x]) ctx.fillRect(off + x * cell, off + y * cell, cell, cell)
            }
        }
    }

    component InfoLine: Row {
        id: info
        property var t
        property string label: ""
        property string value: ""
        visible: value !== ""
        spacing: 8
        Text { width: 58; text: info.label; color: info.t.darkForeground; font.pixelSize: 10 }
        Text { width: 230; text: info.value; color: info.t.foreground; font.pixelSize: 10; elide: Text.ElideRight }
    }

    // Details/settings for the expanded network (scan row or saved-profile
    // row -- both key off expandedSsid, see activeProfile).
    Component {
        id: profileDetailsComp
        Column {
            spacing: 6
            readonly property var prof: content.activeProfile
            readonly property var net: content.expandedNetwork
            readonly property bool pskProfile: prof !== null && (prof.keyMgmt === "wpa-psk" || prof.keyMgmt === "sae")

            Column {
                visible: content.expandedIsActive
                spacing: 2
                InfoLine { t: content.theme; label: "IP address"; value: content.details.ip || "" }
                InfoLine { t: content.theme; label: "Gateway"; value: content.details.gateway || "" }
                InfoLine { t: content.theme; label: "DNS"; value: content.details.dns || "" }
                InfoLine { t: content.theme; label: "MAC"; value: content.details.mac || "" }
                InfoLine {
                    t: content.theme
                    label: "Channel"
                    value: content.details.channel ? content.details.channel + (content.freqLabel(content.expandedSsid) ? " (" + content.freqLabel(content.expandedSsid) + ")" : "") : ""
                }
                InfoLine { t: content.theme; label: "Link rate"; value: content.details.rate || "" }
                InfoLine { t: content.theme; label: "Signal"; value: parent.parent.net ? content.strengthPct(parent.parent.net) + "%" : "" }
            }
            InfoLine {
                t: content.theme
                label: "Security"
                value: parent.prof ? content.securityLabel(parent.prof.keyMgmt) : ""
            }

            Item {
                visible: parent.prof !== null
                width: parent.width
                height: 22
                Text { anchors.verticalCenter: parent.verticalCenter; text: "Connect automatically"; color: theme.foreground; font.pixelSize: 11 }
                Pill {
                    t: content.theme
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    checked: content.activeProfile !== null && content.activeProfile.autoconnect
                    onToggled: content.setProfileFlag("autoconnect", "connection.autoconnect", !checked)
                }
            }
            Item {
                visible: parent.prof !== null
                width: parent.width
                height: 22
                Text { anchors.verticalCenter: parent.verticalCenter; text: "Metered connection"; color: theme.foreground; font.pixelSize: 11 }
                Pill {
                    t: content.theme
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    checked: content.activeProfile !== null && content.activeProfile.metered
                    onToggled: content.setProfileFlag("metered", "connection.metered", !checked)
                }
            }
            Item {
                visible: parent.prof !== null
                width: parent.width
                height: 22
                Text { anchors.verticalCenter: parent.verticalCenter; text: "Hidden network"; color: theme.foreground; font.pixelSize: 11 }
                Pill {
                    t: content.theme
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    checked: content.activeProfile !== null && content.activeProfile.hidden
                    onToggled: content.setProfileFlag("hidden", "802-11-wireless.hidden", !checked)
                }
            }

            // Change the stored password
            Row {
                visible: parent.pskProfile
                width: parent.width
                spacing: 6
                Field {
                    id: newPwField
                    t: content.theme
                    width: parent.width - savePwBtn.width - 6
                    secret: true
                    placeholder: content.passwordSaved ? "Password updated" : "New password"
                    error: content.formError !== ""
                    onTextChanged: { content.newPassword = text; content.formError = ""; if (text !== "") content.passwordSaved = false }
                    onAccepted: content.changePassword()
                    Connections {
                        target: content
                        function onPasswordSavedChanged() { if (content.passwordSaved) newPwField.text = "" }
                    }
                }
                Btn {
                    id: savePwBtn
                    t: content.theme
                    text: content.formBusy ? "Saving…" : "Save"
                    interactive: !content.formBusy && content.newPassword !== ""
                    onClicked: content.changePassword()
                }
            }
            Text {
                visible: content.formError !== ""
                text: content.formError
                color: theme.red
                font.pixelSize: 10
                width: parent.width
                wrapMode: Text.WordWrap
            }

            Row {
                spacing: 6
                Btn {
                    t: content.theme
                    text: content.expandedIsActive ? "Disconnect" : "Connect"
                    interactive: parent.parent.prof !== null || parent.parent.net !== null
                    onClicked: {
                        const p = content.activeProfile, n = content.expandedNetwork
                        if (content.expandedIsActive) {
                            if (n && n.connected) n.disconnect()
                            else if (p) content.profileDown(p)
                        } else {
                            if (p) content.profileUp(p)
                            else if (n) n.connect()
                        }
                        content.closeExpand()
                    }
                }
                Btn {
                    t: content.theme
                    visible: parent.parent.prof !== null
                    icon: "" // fa-qrcode
                    text: "Share"
                    onClicked: content.openShare()
                }
                Btn {
                    t: content.theme
                    visible: parent.parent.prof !== null || (parent.parent.net !== null && parent.parent.net.known)
                    kind: "danger"
                    text: "Forget"
                    onClicked: {
                        const p = content.activeProfile, n = content.expandedNetwork
                        if (p) content.forgetProfile(p)
                        else if (n) n.forget()
                        content.closeExpand()
                    }
                }
            }
            Item { width: 1; height: 4 }
        }
    }

    Component {
        id: shareComp
        Column {
            id: shareCol
            spacing: 6
            property bool reveal: false
            QrView {
                visible: content.shareLoaded
                anchors.horizontalCenter: parent.horizontalCenter
                payload: content.shareLoaded ? QR.wifiPayload(content.expandedSsid, content.sharePassword, content.shareSecurity()) : ""
            }
            Text {
                visible: !content.shareLoaded
                text: "Loading…"
                color: theme.darkForeground
                font.pixelSize: 10
            }
            Row {
                visible: content.sharePassword !== ""
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: 8
                Text {
                    text: shareCol.reveal ? content.sharePassword : "Password: ••••••••"
                    color: theme.foreground
                    font.pixelSize: 10
                }
                Text {
                    text: shareCol.reveal ? "" : ""
                    font.family: content.iconFont; font.weight: Font.Black; font.pixelSize: 10
                    color: theme.darkForeground
                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -4
                        cursorShape: Qt.PointingHandCursor
                        onClicked: shareCol.reveal = !shareCol.reveal
                    }
                }
            }
            Btn {
                t: content.theme
                icon: "" // fa-arrow-left
                text: "Back"
                onClicked: { content.sharePassword = ""; content.expandMode = "details" }
            }
            Item { width: 1; height: 4 }
        }
    }

    // ================================================================ layout

    Column {
        width: parent.width
        spacing: 4
        visible: content.wiredDevice === null && content.wifiDevice === null
        Text {
            text: "NetworkManager isn't running"
            color: theme.foreground
            font.pixelSize: 12
        }
        Text {
            text: "Wi-Fi/wired management here needs the NetworkManager\nservice active (sudo systemctl enable --now NetworkManager)."
            color: theme.darkForeground
            font.pixelSize: 10
            width: parent.width
            wrapMode: Text.WordWrap
        }
    }

    // Wired status + toggle
    Item {
        width: parent.width
        height: 30
        visible: content.wiredDevice !== null

        Row {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "" // fa-ethernet
                font.family: content.iconFont; font.weight: Font.Black
                color: content.wiredDevice && content.wiredDevice.connected ? theme.green : theme.darkForeground
            }
            Column {
                anchors.verticalCenter: parent.verticalCenter
                Text {
                    text: content.wiredDevice ? content.wiredDevice.name : ""
                    color: theme.foreground
                    font.pixelSize: 12
                }
                Text {
                    readonly property var d: content.wiredDevice
                    text: !d ? ""
                          : content.wiredBusy ? "Connecting…"
                          : d.connected ? ["Connected", content.wiredIp, d.linkSpeed > 0 ? d.linkSpeed + " Mb/s" : ""].filter(s => s !== "").join(" · ")
                          : (d.hasLink === false ? "Cable unplugged" : "Disconnected")
                    color: theme.darkForeground
                    font.pixelSize: 10
                }
            }
        }

        Pill {
            t: content.theme
            anchors.right: parent.right
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            checked: content.wiredDevice !== null && content.wiredDevice.connected
            interactive: content.wiredDevice !== null && !content.wiredBusy && (content.wiredDevice.connected || content.wiredDevice.hasLink !== false)
            onToggled: content.toggleWired()
        }
    }

    Rectangle { width: parent.width; height: 1; color: theme.selection; visible: content.wiredDevice !== null }

    // Wi-Fi header: icon, label, rescan, toggle
    Item {
        width: parent.width
        height: 20
        visible: content.wifiDevice !== null

        Row {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8
            Text {
                id: wifiIcon
                text: "" // fa-wifi
                font.family: content.iconFont; font.weight: Font.Black
                color: theme.foreground

                SequentialAnimation {
                    loops: Animation.Infinite
                    running: content.searching || content.rescanning
                    onRunningChanged: if (!running) wifiIcon.opacity = 1
                    NumberAnimation { target: wifiIcon; property: "opacity"; from: 1.0; to: 0.3; duration: 500; easing.type: Easing.InOutQuad }
                    NumberAnimation { target: wifiIcon; property: "opacity"; from: 0.3; to: 1.0; duration: 500; easing.type: Easing.InOutQuad }
                }
            }
            Text {
                text: "Wi-Fi"
                color: theme.foreground
                font.pixelSize: 12
            }
        }

        Text {
            id: rescanIcon
            anchors.right: wifiPill.left
            anchors.rightMargin: 12
            anchors.verticalCenter: parent.verticalCenter
            visible: Networking.wifiEnabled && !content.hotspotActive
            text: "" // fa-arrows-rotate
            font.family: content.iconFont; font.weight: Font.Black; font.pixelSize: 11
            color: rescanMouse.containsMouse ? theme.foreground : theme.darkForeground
            RotationAnimator on rotation {
                running: content.rescanning
                loops: Animation.Infinite
                from: 0; to: 360; duration: 900
                onRunningChanged: if (!running) rescanIcon.rotation = 0
            }
            MouseArea {
                id: rescanMouse
                anchors.fill: parent
                anchors.margins: -5
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: content.rescan()
            }
        }

        Pill {
            id: wifiPill
            t: content.theme
            anchors.right: parent.right
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            checked: Networking.wifiEnabled
            interactive: Networking.wifiHardwareEnabled
            onToggled: Networking.wifiEnabled = !Networking.wifiEnabled
        }
    }

    Text {
        visible: content.wifiDevice !== null && !Networking.wifiHardwareEnabled
        text: "Wi-Fi is disabled by a hardware switch (rfkill)"
        color: theme.red
        font.pixelSize: 10
    }

    // Captive portal
    Rectangle {
        width: parent.width
        height: 34
        radius: 8
        visible: Networking.connectivity === NetworkConnectivity.Portal
        color: theme.lighterBackground
        border.width: 1
        border.color: theme.yellow
        Row {
            anchors.left: parent.left
            anchors.leftMargin: 10
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "" // fa-triangle-exclamation
                font.family: content.iconFont; font.weight: Font.Black; font.pixelSize: 11
                color: theme.yellow
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "This network needs you to sign in"
                color: theme.foreground
                font.pixelSize: 11
            }
        }
        Btn {
            t: content.theme
            anchors.right: parent.right
            anchors.rightMargin: 4
            anchors.verticalCenter: parent.verticalCenter
            kind: "primary"
            text: "Sign in"
            onClicked: {
                Quickshell.execDetached(["xdg-open", "http://neverssl.com"])
                content.closeRequested()
            }
        }
    }

    // Hotspot card (replaces the network list while the adapter is an AP)
    Rectangle {
        width: parent.width
        height: hotspotCol.implicitHeight + 20
        radius: 8
        visible: content.hotspotActive
        color: theme.lighterBackground

        Column {
            id: hotspotCol
            x: 10; y: 10
            width: parent.width - 20
            spacing: 6

            Row {
                spacing: 8
                Text {
                    text: "" // fa-tower-broadcast
                    font.family: content.iconFont; font.weight: Font.Black; font.pixelSize: 11
                    color: theme.accent
                }
                Text { text: "Hotspot is on"; color: theme.foreground; font.pixelSize: 12 }
            }
            InfoLine { t: content.theme; label: "Network"; value: content.hotspotSsid }
            Row {
                spacing: 8
                visible: content.hotspotPassword !== ""
                Text { width: 58; text: "Password"; color: theme.darkForeground; font.pixelSize: 10 }
                Text {
                    text: content.hotspotShowPassword ? content.hotspotPassword : "••••••••••"
                    color: theme.foreground
                    font.pixelSize: 10
                }
                Text {
                    text: content.hotspotShowPassword ? "" : ""
                    font.family: content.iconFont; font.weight: Font.Black; font.pixelSize: 10
                    color: theme.darkForeground
                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -4
                        cursorShape: Qt.PointingHandCursor
                        onClicked: content.hotspotShowPassword = !content.hotspotShowPassword
                    }
                }
            }
            QrView {
                visible: content.hotspotShowQr
                anchors.horizontalCenter: parent.horizontalCenter
                payload: QR.wifiPayload(content.hotspotSsid, content.hotspotPassword, content.hotspotPassword === "" ? "nopass" : "WPA")
            }
            Row {
                spacing: 6
                Btn {
                    t: content.theme
                    icon: "" // fa-qrcode
                    text: content.hotspotShowQr ? "Hide QR" : "Show QR"
                    interactive: content.hotspotSsid !== ""
                    onClicked: content.hotspotShowQr = !content.hotspotShowQr
                }
                Btn {
                    t: content.theme
                    kind: "danger"
                    text: content.hotspotBusy ? "Stopping…" : "Turn off"
                    interactive: !content.hotspotBusy
                    onClicked: content.toggleHotspot()
                }
            }
        }
    }

    // Network list
    Column {
        width: parent.width
        spacing: 6
        visible: content.wifiDevice !== null && Networking.wifiEnabled && !content.hotspotActive

        Field {
            id: searchField
            t: content.theme
            width: parent.width
            visible: content.searchVisible
            placeholder: "Search networks"
            onTextChanged: { content.searchText = text; content.kbIndex = -1 }
            onAccepted: {
                if (content.displayNetworks.length === 0) return
                content.activate(content.displayNetworks[Math.max(0, content.kbIndex)])
            }
        }

        Text {
            visible: content.wifiNetworks.length === 0 && content.noNetworksElapsed
            text: "No networks found"
            color: theme.darkForeground
            font.pixelSize: 11
        }
        Text {
            visible: content.wifiNetworks.length > 0 && content.displayNetworks.length === 0
            text: "No networks match \"" + content.searchText + "\""
            color: theme.darkForeground
            font.pixelSize: 11
        }

        Item {
            id: listViewport
            visible: content.displayNetworks.length > 0
            width: parent.width
            readonly property int rowSpacing: 4
            readonly property int visibleRows: Math.min(content.displayNetworks.length, content.maxRows)
            height: Math.min(networkFlick.contentHeight,
                             visibleRows * content.rowHeight + Math.max(0, visibleRows - 1) * rowSpacing + content.expandedExtra)

            ListView {
                id: networkFlick
                anchors.fill: parent
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: content.displayNetworks
                spacing: listViewport.rowSpacing
                delegate: Rectangle {
                    id: netRow
                    required property var modelData
                    required property int index
                    readonly property bool valid: modelData !== null && modelData !== undefined
                    readonly property string ssid: valid ? modelData.name : ""
                    readonly property bool isConnected: valid && modelData.connected
                    readonly property bool isKnown: valid && modelData.known
                    readonly property bool isOpen: valid && content.isOpenSecurity(modelData)
                    readonly property bool busy: valid && modelData.stateChanging
                    readonly property bool expanded: content.expandedSsid !== "" && content.expandedSsid === ssid
                    readonly property bool dimmed: content.expandedSsid !== "" && !netRow.expanded
                    readonly property bool kbFocused: content.kbActive && content.kbIndex === index
                    readonly property int strength: content.strengthPct(modelData)
                    readonly property int bars: strength >= 80 ? 4 : (strength >= 55 ? 3 : (strength >= 30 ? 2 : 1))
                    width: networkFlick.width
                    height: rowLayout.height
                    radius: 6
                    color: isConnected
                           ? (headerMouse.containsMouse ? Qt.darker(theme.selection, 130) : theme.selection)
                           : (headerMouse.containsMouse ? "#33000000" : "transparent")
                    border.width: kbFocused ? 1 : 0
                    border.color: theme.accent
                    clip: true
                    opacity: netRow.dimmed ? 0.55 : 1.0
                    Behavior on height { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                    Behavior on opacity { NumberAnimation { duration: 150 } }
                    onHeightChanged: {
                        if (!netRow.expanded) return
                        content.expandedExtra = Math.max(0, height - content.rowHeight)
                        networkFlick.positionViewAtIndex(index, ListView.Contain)
                    }

                    Column {
                        id: rowLayout
                        width: parent.width

                        Item {
                            id: headerArea
                            width: parent.width
                            height: content.rowHeight

                            Column {
                                anchors.left: parent.left
                                anchors.leftMargin: 8
                                anchors.right: trailing.left
                                anchors.rightMargin: 8
                                anchors.verticalCenter: parent.verticalCenter
                                Row {
                                    width: parent.width
                                    spacing: 5
                                    Text {
                                        id: lockIcon
                                        visible: !netRow.isOpen
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "" // fa-lock
                                        font.family: content.iconFont; font.weight: Font.Black; font.pixelSize: 8
                                        color: theme.darkForeground
                                    }
                                    Text {
                                        width: parent.width - (lockIcon.visible ? lockIcon.width + 5 : 0)
                                        text: netRow.ssid
                                        color: theme.foreground
                                        font.pixelSize: 12
                                        elide: Text.ElideRight
                                    }
                                }
                                Text {
                                    text: {
                                        if (!netRow.valid) return ""
                                        if (netRow.busy)
                                            return netRow.modelData.state === ConnectionState.Disconnecting ? "Disconnecting…" : "Connecting…"
                                        const parts = []
                                        if (netRow.isConnected) parts.push("Connected")
                                        else if (netRow.isKnown) parts.push("Saved")
                                        parts.push(WifiSecurityType.toString(netRow.modelData.security))
                                        const f = content.freqLabel(netRow.ssid)
                                        if (f !== "") parts.push(f)
                                        return parts.join(" · ")
                                    }
                                    color: theme.darkForeground
                                    font.pixelSize: 10
                                    width: parent.width
                                    elide: Text.ElideRight
                                }
                            }

                            Row {
                                id: trailing
                                anchors.right: parent.right
                                anchors.rightMargin: content.toggleCenterOffset - signalBars.width / 2
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 8

                                // Info: details, settings, share, forget.
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: (netRow.isKnown || netRow.isConnected) && !netRow.busy
                                    text: "\uf05a" // fa-circle-info
                                    font.family: content.iconFont; font.weight: Font.Black; font.pixelSize: 12
                                    color: infoMouse.containsMouse || (netRow.expanded && content.expandMode !== "psk") ? theme.accent : theme.darkForeground
                                    MouseArea {
                                        id: infoMouse
                                        anchors.fill: parent
                                        anchors.margins: -6
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: content.toggleExpand(netRow.ssid, "details")
                                    }
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: netRow.isConnected && !netRow.busy
                                    text: "" // fa-check
                                    font.family: content.iconFont; font.weight: Font.Black
                                    color: theme.green
                                }
                                Item {
                                    id: signalBars
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 18
                                    height: 13
                                    Row {
                                        visible: !netRow.busy
                                        anchors.bottom: parent.bottom
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        spacing: 2
                                        Repeater {
                                            model: 4
                                            delegate: Rectangle {
                                                required property int index
                                                width: 3
                                                height: 4 + index * 3
                                                anchors.bottom: parent.bottom
                                                radius: 1
                                                color: index < netRow.bars ? theme.accent : theme.muted
                                            }
                                        }
                                    }
                                    Row {
                                        visible: netRow.busy
                                        anchors.centerIn: parent
                                        spacing: 4
                                        Repeater {
                                            model: 3
                                            delegate: Rectangle {
                                                required property int index
                                                width: 6; height: 6; radius: 3
                                                anchors.verticalCenter: parent.verticalCenter
                                                color: [theme.accent, theme.magenta, theme.cyan][index]
                                                SequentialAnimation on scale {
                                                    loops: Animation.Infinite
                                                    running: netRow.busy
                                                    PauseAnimation { duration: index * 130 }
                                                    NumberAnimation { from: 0.4; to: 1.4; duration: 260; easing.type: Easing.OutQuad }
                                                    NumberAnimation { from: 1.4; to: 0.4; duration: 260; easing.type: Easing.InQuad }
                                                    PauseAnimation { duration: (2 - index) * 130 }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            MouseArea {
                                id: headerMouse
                                anchors.fill: parent
                                z: -1
                                enabled: !netRow.busy
                                hoverEnabled: true
                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                onClicked: (mouse) => {
                                    content.kbIndex = netRow.index
                                    if (mouse.button === Qt.RightButton) {
                                        if (netRow.isKnown || netRow.isConnected) content.toggleExpand(netRow.ssid, "details")
                                        return
                                    }
                                    content.activate(netRow.modelData)
                                }
                            }
                        }

                        // Password form
                        Loader {
                            x: 8
                            width: parent.width - 16
                            active: netRow.expanded && content.expandMode === "psk"
                            visible: active
                            sourceComponent: Column {
                                spacing: 6
                                Field {
                                    t: content.theme
                                    width: parent.width
                                    secret: true
                                    placeholder: "Password"
                                    error: content.formError !== ""
                                    Component.onCompleted: input.forceActiveFocus()
                                    onTextChanged: { content.pskText = text; content.formError = "" }
                                    onAccepted: content.submitPsk()
                                }
                                Text {
                                    visible: content.formError !== ""
                                    text: content.formError
                                    color: theme.red
                                    font.pixelSize: 10
                                    width: parent.width
                                    wrapMode: Text.WordWrap
                                }
                                Row {
                                    spacing: 6
                                    Btn { t: content.theme; text: "Cancel"; onClicked: content.closeExpand() }
                                    Btn { t: content.theme; kind: "primary"; text: "Join"; interactive: content.pskText !== ""; onClicked: content.submitPsk() }
                                }
                                Item { width: 1; height: 4 }
                            }
                        }

                        // WPA-Enterprise (802.1X) form
                        Loader {
                            x: 8
                            width: parent.width - 16
                            active: netRow.expanded && content.expandMode === "eap"
                            visible: active
                            sourceComponent: Column {
                                spacing: 6
                                Segmented {
                                    t: content.theme
                                    options: content.eapMethods.map(m => m.label)
                                    current: content.eapMethod
                                    onPicked: (i) => content.eapMethod = i
                                }
                                Field {
                                    t: content.theme
                                    width: parent.width
                                    placeholder: "Username"
                                    Component.onCompleted: input.forceActiveFocus()
                                    onTextChanged: { content.eapIdentity = text; content.formError = "" }
                                    onAccepted: content.submitEap()
                                }
                                Field {
                                    t: content.theme
                                    width: parent.width
                                    secret: true
                                    placeholder: "Password"
                                    error: content.formError !== ""
                                    onTextChanged: { content.eapPassword = text; content.formError = "" }
                                    onAccepted: content.submitEap()
                                }
                                Field {
                                    t: content.theme
                                    width: parent.width
                                    placeholder: "CA certificate path (optional)"
                                    onTextChanged: content.eapCaCert = text
                                    onAccepted: content.submitEap()
                                }
                                Text {
                                    visible: content.formError !== ""
                                    text: content.formError
                                    color: theme.red
                                    font.pixelSize: 10
                                    width: parent.width
                                    wrapMode: Text.WordWrap
                                }
                                Row {
                                    spacing: 6
                                    Btn { t: content.theme; text: "Cancel"; interactive: !content.formBusy; onClicked: content.closeExpand() }
                                    Btn {
                                        t: content.theme
                                        kind: "primary"
                                        text: content.formBusy ? "Connecting…" : "Join"
                                        interactive: !content.formBusy && content.eapIdentity !== ""
                                        onClicked: content.submitEap()
                                    }
                                }
                                Item { width: 1; height: 4 }
                            }
                        }

                        Loader {
                            x: 8
                            width: parent.width - 16
                            active: netRow.expanded && (content.expandMode === "details" || content.expandMode === "share")
                            visible: active
                            sourceComponent: content.expandMode === "share" ? shareComp : profileDetailsComp
                        }
                    }
                }
            }

            Rectangle {
                visible: networkFlick.contentHeight > listViewport.height + 1
                width: 3
                radius: 1.5
                color: theme.darkForeground
                opacity: 0.6
                anchors.right: parent.right
                anchors.rightMargin: 2
                readonly property real maxContentY: Math.max(1, networkFlick.contentHeight - listViewport.height)
                height: Math.max(20, (listViewport.height / networkFlick.contentHeight) * listViewport.height)
                y: (networkFlick.contentY / maxContentY) * (listViewport.height - height)
            }
        }

        // Hidden network
        Text {
            visible: !content.otherFormOpen
            leftPadding: 8
            text: "Join other network…"
            color: otherMouse.containsMouse ? theme.foreground : theme.darkForeground
            font.pixelSize: 11
            MouseArea {
                id: otherMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: content.openOtherForm()
            }
        }
        Loader {
            width: parent.width
            active: content.otherFormOpen
            visible: active
            sourceComponent: Column {
                spacing: 6
                Text { text: "Join a hidden network"; color: theme.foreground; font.pixelSize: 12 }
                Field {
                    t: content.theme
                    width: parent.width
                    placeholder: "Network name (SSID)"
                    Component.onCompleted: input.forceActiveFocus()
                    onTextChanged: { content.otherSsid = text; content.formError = "" }
                    onAccepted: content.submitOther()
                }
                Segmented {
                    t: content.theme
                    options: ["Open", "WPA/WPA2", "WPA3"]
                    current: content.otherSecurity
                    onPicked: (i) => content.otherSecurity = i
                }
                Field {
                    t: content.theme
                    width: parent.width
                    visible: content.otherSecurity !== 0
                    secret: true
                    placeholder: "Password"
                    error: content.formError !== ""
                    onTextChanged: { content.otherPassword = text; content.formError = "" }
                    onAccepted: content.submitOther()
                }
                Text {
                    visible: content.formError !== ""
                    text: content.formError
                    color: theme.red
                    font.pixelSize: 10
                    width: parent.width
                    wrapMode: Text.WordWrap
                }
                Row {
                    spacing: 6
                    Btn { t: content.theme; text: "Cancel"; interactive: !content.formBusy; onClicked: content.closeOtherForm() }
                    Btn {
                        t: content.theme
                        kind: "primary"
                        text: content.formBusy ? "Connecting…" : "Join"
                        interactive: !content.formBusy && content.otherSsid !== "" && (content.otherSecurity === 0 || content.otherPassword !== "")
                        onClicked: content.submitOther()
                    }
                }
            }
        }
        // Saved networks that aren't in the scan list (hidden SSIDs, out of
        // range) -- otherwise there'd be no way to reach their settings.
        Column {
            width: parent.width
            spacing: 2
            visible: content.offscreenProfiles.length > 0
            readonly property bool open: content.savedExpanded || content.offscreenProfiles.some(p => p.state !== "")

            Item {
                width: parent.width
                height: 20
                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Saved networks (" + content.offscreenProfiles.length + ")"
                    color: savedHeaderMouse.containsMouse ? theme.foreground : theme.darkForeground
                    font.pixelSize: 11
                }
                Text {
                    anchors.right: parent.right
                    anchors.rightMargin: content.toggleCenterOffset - width / 2
                    anchors.verticalCenter: parent.verticalCenter
                    text: parent.parent.open ? "" : "" // fa-chevron-up / down
                    font.family: content.iconFont; font.weight: Font.Black; font.pixelSize: 9
                    color: theme.darkForeground
                }
                MouseArea {
                    id: savedHeaderMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: content.savedExpanded = !content.savedExpanded
                }
            }

            Repeater {
                model: parent.open ? content.offscreenProfiles : []
                delegate: Rectangle {
                    id: savedRow
                    required property var modelData
                    readonly property bool expanded: content.expandedSsid === modelData.ssid
                    readonly property bool isActive: modelData.state === "activated"
                    readonly property bool busy: modelData.state === "activating" || modelData.state === "deactivating"
                    width: parent.width
                    height: savedCol.implicitHeight
                    radius: 6
                    clip: true
                    color: isActive ? theme.selection : (savedMouse.containsMouse ? "#33000000" : "transparent")
                    opacity: content.expandedSsid !== "" && !expanded ? 0.55 : 1.0
                    Behavior on opacity { NumberAnimation { duration: 150 } }

                    Column {
                        id: savedCol
                        width: parent.width

                        Item {
                            width: parent.width
                            height: 34

                            MouseArea {
                                id: savedMouse
                                anchors.fill: parent
                                enabled: !savedRow.busy
                                hoverEnabled: true
                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                onClicked: (mouse) => {
                                    if (mouse.button === Qt.RightButton || savedRow.isActive) content.toggleExpand(savedRow.modelData.ssid, "details")
                                    else content.profileUp(savedRow.modelData)
                                }
                            }
                            Column {
                                anchors.left: parent.left
                                anchors.leftMargin: 8
                                anchors.right: savedTrailing.left
                                anchors.rightMargin: 8
                                anchors.verticalCenter: parent.verticalCenter
                                Text {
                                    width: parent.width
                                    text: savedRow.modelData.ssid
                                    color: theme.foreground
                                    font.pixelSize: 12
                                    elide: Text.ElideRight
                                }
                                Text {
                                    width: parent.width
                                    text: savedRow.busy
                                          ? (savedRow.modelData.state === "activating" ? "Connecting…" : "Disconnecting…")
                                          : [savedRow.isActive ? "Connected" : (savedRow.modelData.hidden ? "Hidden" : "Not in range"),
                                             content.securityLabel(savedRow.modelData.keyMgmt)].join(" · ")
                                    color: theme.darkForeground
                                    font.pixelSize: 10
                                    elide: Text.ElideRight
                                }
                            }
                            Row {
                                id: savedTrailing
                                anchors.right: parent.right
                                anchors.rightMargin: content.toggleCenterOffset - savedInfo.width / 2
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 8
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: savedRow.isActive
                                    text: "" // fa-check
                                    font.family: content.iconFont; font.weight: Font.Black
                                    color: theme.green
                                }
                                Text {
                                    id: savedInfo
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "" // fa-circle-info
                                    font.family: content.iconFont; font.weight: Font.Black; font.pixelSize: 12
                                    color: savedInfoMouse.containsMouse || savedRow.expanded ? theme.accent : theme.darkForeground
                                    MouseArea {
                                        id: savedInfoMouse
                                        anchors.fill: parent
                                        anchors.margins: -6
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: content.toggleExpand(savedRow.modelData.ssid, "details")
                                    }
                                }
                            }
                        }
                        Loader {
                            x: 8
                            width: parent.width - 16
                            active: savedRow.expanded && (content.expandMode === "details" || content.expandMode === "share")
                            visible: active
                            sourceComponent: content.expandMode === "share" ? shareComp : profileDetailsComp
                        }
                    }
                }
            }
        }
    }

    // VPN
    Column {
        width: parent.width
        spacing: 4
        visible: content.vpns.length > 0

        Rectangle { width: parent.width; height: 1; color: theme.selection }
        Text { text: "VPN"; color: theme.darkForeground; font.pixelSize: 10; topPadding: 4 }

        Repeater {
            model: content.vpns
            delegate: Item {
                required property var modelData
                readonly property bool busy: content.vpnBusy[modelData.uuid] === true
                width: parent.width
                height: 30
                Row {
                    anchors.left: parent.left
                    anchors.leftMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 8
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "" // fa-shield-halved
                        font.family: content.iconFont; font.weight: Font.Black; font.pixelSize: 11
                        color: modelData.active ? theme.green : theme.darkForeground
                    }
                    Column {
                        anchors.verticalCenter: parent.verticalCenter
                        Text { text: modelData.name; color: theme.foreground; font.pixelSize: 12 }
                        Text {
                            text: busy ? (modelData.active ? "Disconnecting…" : "Connecting…")
                                       : (modelData.type === "wireguard" ? "WireGuard" : "VPN") + (modelData.active ? " · Connected" : "")
                            color: theme.darkForeground
                            font.pixelSize: 10
                        }
                    }
                }
                Pill {
                    t: content.theme
                    anchors.right: parent.right
                    anchors.rightMargin: 8
                    anchors.verticalCenter: parent.verticalCenter
                    checked: modelData.active
                    interactive: !busy
                    onToggled: content.toggleVpn(modelData)
                }
            }
        }
    }

    // Quick toggles
    Row {
        width: parent.width
        spacing: 8
        readonly property real chipWidth: (width - spacing * 2) / 3

        Chip {
            t: content.theme
            width: parent.chipWidth
            icon: "" // fa-plane
            text: "Airplane"
            active: content.airplaneMode
            onClicked: content.setAirplane(!content.airplaneMode)
        }
        Chip {
            t: content.theme
            width: parent.chipWidth
            icon: "" // fa-tower-broadcast
            text: content.hotspotBusy ? "Hotspot…" : "Hotspot"
            active: content.hotspotActive
            interactive: content.wifiDevice !== null && Networking.wifiHardwareEnabled && !content.hotspotBusy
            onClicked: content.toggleHotspot()
        }
        Chip {
            t: content.theme
            width: parent.chipWidth
            icon: content.settingsMode ? "" : "" // fa-terminal / fa-gear
            text: content.settingsMode ? "Advanced" : "Settings"
            onClicked: content.openSettings()
        }
    }

    // Visible rows preference (settings window only)
    Item {
        visible: content.settingsMode
        width: parent.width
        height: 24
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: "Networks shown before scrolling"
            color: theme.foreground
            font.pixelSize: 11
        }
        Segmented {
            t: content.theme
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            options: ["3", "4", "5", "6", "7", "8"]
            current: content.maxRows - 3
            onPicked: (i) => content.setMaxRows(i + 3)
        }
    }
}
