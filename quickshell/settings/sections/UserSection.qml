import QtQuick
import Quickshell
import Quickshell.Io

// User account section. Scoped with the user (2026-09-05) to exactly two
// things, deliberately not the full "user configuration" space the old stub
// flagged as ambiguous:
//   - Display name + avatar via AccountsService (org.freedesktop.Accounts
//     over D-Bus, shelled through busctl -- no native QML D-Bus binding,
//     same "shell out" convention as DisplaySection's hyprctl calls).
//     Changing your OWN RealName/IconFile is polkit
//     `org.freedesktop.accounts.change-own-user-data`, confirmed
//     "implicit any: yes" on this box via `pkaction --verbose` -- no auth
//     prompt needed. (AccountsService.SetAutomaticLogin exists too, but it
//     needs admin auth AND has no consumer here -- see below -- so it's
//     not used at all.)
//   - Autologin: this box has no display manager/greeter installed
//     (checked: sddm/gdm/lightdm/greetd all absent, no
//     /etc/systemd/system/display-manager.service) -- Hyprland is started
//     manually from a TTY. "Autologin" here means systemd getty@tty1
//     autologin + auto-exec'ing Hyprland from the shell profile, which is a
//     new boot-path change touching root-owned files outside ~/.config, not
//     a toggle on something that already exists. Per explicit direction
//     this section only *displays* the exact commands -- it never shells
//     out as root itself.
Column {
    id: content
    property var theme: ({ background: "#1a1b26", darkBackground: "#13141c", lighterBackground: "#24283b", foreground: "#a9b1d6", darkForeground: "#565f89", accent: "#7aa2f7", selection: "#292e42", muted: "#414868", red: "#f7768e", orange: "#eb927b", yellow: "#e0af68", green: "#9ece6a", cyan: "#449dab", blue: "#7aa2f7", magenta: "#ad8ee6" })
    spacing: 16

    readonly property string username: Quickshell.env("USER") || ""

    property string userPath: ""
    property string realName: ""
    property string iconFile: ""
    property string nameDraft: ""
    property string iconDraft: ""
    property string statusText: ""

    // busctl prints properties/return values as `s "value"` or
    // `o "/obj/path"` -- names and filesystem paths here don't contain
    // literal quotes in practice, so a plain first-match is enough.
    function parseBusctlString(text) {
        const m = text.match(/"([^"]*)"/)
        return m ? m[1] : ""
    }

    function refresh() {
        if (content.username.length === 0) return
        findUserProc.running = true
    }
    Component.onCompleted: refresh()

    Process {
        id: findUserProc
        command: ["busctl", "--system", "call", "org.freedesktop.Accounts", "/org/freedesktop/Accounts", "org.freedesktop.Accounts", "FindUserByName", "s", content.username]
        stdout: StdioCollector {
            onStreamFinished: {
                content.userPath = content.parseBusctlString(text)
                if (content.userPath.length > 0) {
                    realNameProc.running = true
                    iconFileProc.running = true
                }
            }
        }
    }

    Process {
        id: realNameProc
        command: ["busctl", "--system", "get-property", "org.freedesktop.Accounts", content.userPath, "org.freedesktop.Accounts.User", "RealName"]
        stdout: StdioCollector {
            onStreamFinished: {
                content.realName = content.parseBusctlString(text)
                content.nameDraft = content.realName
            }
        }
    }

    Process {
        id: iconFileProc
        command: ["busctl", "--system", "get-property", "org.freedesktop.Accounts", content.userPath, "org.freedesktop.Accounts.User", "IconFile"]
        stdout: StdioCollector {
            onStreamFinished: {
                content.iconFile = content.parseBusctlString(text)
                content.iconDraft = content.iconFile
            }
        }
    }

    function saveRealName() {
        if (content.userPath.length === 0) return
        setNameProc.command = ["busctl", "--system", "call", "org.freedesktop.Accounts", content.userPath, "org.freedesktop.Accounts.User", "SetRealName", "s", content.nameDraft]
        content.statusText = "Saving name…"
        setNameProc.running = true
    }
    Process {
        id: setNameProc
        onExited: function (exitCode) {
            content.statusText = exitCode === 0 ? "Name saved." : "Failed (exit " + exitCode + ") -- see journalctl --user -u quickshell-settings"
            if (exitCode === 0) content.refresh()
        }
    }

    function saveIconFile() {
        if (content.userPath.length === 0 || content.iconDraft.trim().length === 0) return
        setIconProc.command = ["busctl", "--system", "call", "org.freedesktop.Accounts", content.userPath, "org.freedesktop.Accounts.User", "SetIconFile", "s", content.iconDraft.trim()]
        content.statusText = "Setting avatar…"
        setIconProc.running = true
    }
    Process {
        id: setIconProc
        onExited: function (exitCode) {
            content.statusText = exitCode === 0 ? "Avatar updated." : "Failed (exit " + exitCode + ") -- check the path exists, is readable, and is an image"
            if (exitCode === 0) content.refresh()
        }
    }

    // wl-copy takes the text to copy as a single positional argument (see
    // `wl-copy --help`) -- no stdin piping, no shell, no escaping needed,
    // since Quickshell.execDetached passes each array element as one argv
    // string untouched by any shell.
    function copyToClipboard(text) {
        Quickshell.execDetached(["wl-copy", text])
    }

    // Avatar picker: zenity's file chooser (goes through
    // xdg-desktop-portal-gtk; confirmed Hyprland floats it, so it doesn't
    // open hidden behind this floating window). Cancel exits non-zero with
    // empty stdout -- only a non-empty path is applied.
    Process {
        id: avatarPickProc
        command: ["zenity", "--file-selection", "--title=Choose avatar",
            "--file-filter=Images | *.png *.jpg *.jpeg *.webp *.PNG *.JPG *.JPEG *.WEBP"]
        stdout: StdioCollector {
            onStreamFinished: {
                const path = text.trim()
                if (path.length === 0) return
                content.iconDraft = path
                content.saveIconFile()
            }
        }
    }

    // Password: never handled in-process -- opens passwd in kitty (the
    // terminal bindings.lua's SUPER+A uses) and waits for a keypress so the
    // result stays readable instead of the window vanishing on exit.
    function changePassword() {
        Quickshell.execDetached(["kitty", "--title", "Change password", "bash", "-c",
            'passwd; echo; read -rsn1 -p "Press any key to close"'])
    }

    Text { text: "User"; color: theme.foreground; font.pixelSize: 16; font.bold: true }
    Text {
        text: content.username.length > 0 ? content.username : "(could not read $USER)"
        color: theme.darkForeground
        font.pixelSize: 11
    }

    // -- Display name --------------------------------------------------
    Text { text: "Display name"; color: theme.foreground; font.pixelSize: 13; font.bold: true }
    Row {
        spacing: 8
        Rectangle {
            width: 220; height: 28; radius: 6
            color: theme.darkBackground
            border.width: 1
            border.color: theme.selection
            TextInput {
                anchors.fill: parent
                anchors.margins: 7
                color: theme.foreground
                font.pixelSize: 12
                text: content.nameDraft
                onTextChanged: content.nameDraft = text
            }
        }
        Rectangle {
            width: 60; height: 28; radius: 6
            color: theme.accent
            Text { anchors.centerIn: parent; text: "Save"; color: theme.background; font.pixelSize: 11 }
            MouseArea { anchors.fill: parent; onClicked: content.saveRealName() }
        }
    }

    // -- Avatar ----------------------------------------------------------
    Text { text: "Avatar"; color: theme.foreground; font.pixelSize: 13; font.bold: true }
    Row {
        spacing: 10
        Rectangle {
            width: 48; height: 48; radius: 8
            color: theme.selection
            clip: true
            Image {
                id: avatarPreview
                anchors.fill: parent
                fillMode: Image.PreserveAspectCrop
                source: content.iconFile.length > 0 ? "file://" + content.iconFile : ""
                visible: source != "" && status === Image.Ready
            }
            Text {
                anchors.centerIn: parent
                visible: !avatarPreview.visible
                text: (content.realName || content.username || "?").charAt(0).toUpperCase()
                color: theme.foreground
                font.pixelSize: 18
                font.bold: true
            }
        }
        Column {
            spacing: 6
            width: 260
            Rectangle {
                width: parent.width; height: 28; radius: 6
                color: theme.darkBackground
                border.width: 1
                border.color: theme.selection
                TextInput {
                    anchors.fill: parent
                    anchors.margins: 7
                    color: theme.foreground
                    font.pixelSize: 11
                    text: content.iconDraft
                    onTextChanged: content.iconDraft = text
                }
            }
            Row {
                spacing: 8
                Rectangle {
                    width: 60; height: 26; radius: 6
                    color: theme.accent
                    Text { anchors.centerIn: parent; text: "Set"; color: theme.background; font.pixelSize: 11 }
                    MouseArea { anchors.fill: parent; onClicked: content.saveIconFile() }
                }
                Rectangle {
                    width: 70; height: 26; radius: 6
                    color: theme.selection
                    Text { anchors.centerIn: parent; text: "Browse…"; color: theme.foreground; font.pixelSize: 11 }
                    MouseArea { anchors.fill: parent; onClicked: if (!avatarPickProc.running) avatarPickProc.running = true }
                }
                Text {
                    text: "Or paste a path (PNG/JPG/WebP)."
                    color: theme.darkForeground
                    font.pixelSize: 10
                    anchors.verticalCenter: parent.verticalCenter
                }
            }
        }
    }

    Text {
        visible: content.statusText.length > 0
        text: content.statusText
        color: theme.darkForeground
        font.pixelSize: 10
    }

    Rectangle { width: parent.width; height: 1; color: theme.selection }

    // -- Password ----------------------------------------------------------
    Text { text: "Password"; color: theme.foreground; font.pixelSize: 13; font.bold: true }
    Row {
        spacing: 10
        Rectangle {
            width: 140; height: 28; radius: 6
            color: theme.selection
            Text { anchors.centerIn: parent; text: "Change password…"; color: theme.foreground; font.pixelSize: 11 }
            MouseArea { anchors.fill: parent; onClicked: content.changePassword() }
        }
        Text {
            text: "Opens passwd in a terminal."
            color: theme.darkForeground
            font.pixelSize: 10
            anchors.verticalCenter: parent.verticalCenter
        }
    }

    Rectangle { width: parent.width; height: 1; color: theme.selection }

    // -- Autologin (display-only, see file header) ----------------------
    Text { text: "Autologin"; color: theme.foreground; font.pixelSize: 13; font.bold: true }
    Text {
        text: "No display manager is installed on this system, so autologin here means TTY autologin on tty1 plus auto-launching Hyprland from your shell profile -- a new boot-path change, not a toggle on something that already exists. Settings won't touch root-owned files for this; run the commands below yourself in a terminal."
        color: theme.darkForeground
        font.pixelSize: 11
        width: parent.width
        wrapMode: Text.WordWrap
    }

    readonly property string gettyOverride:
        "sudo mkdir -p /etc/systemd/system/getty@tty1.service.d\n" +
        "sudo tee /etc/systemd/system/getty@tty1.service.d/override.conf > /dev/null << 'EOF'\n" +
        "[Service]\n" +
        "ExecStart=\n" +
        "ExecStart=-/usr/bin/agetty --autologin " + content.username + " --noreset --noclear - $TERM\n" +
        "EOF\n" +
        "sudo systemctl daemon-reload\n" +
        "sudo systemctl restart getty@tty1"

    readonly property string profileSnippet:
        "if [ -z \"$DISPLAY\" ] && [ \"$(tty)\" = \"/dev/tty1\" ]; then\n" +
        "  exec Hyprland\n" +
        "fi"

    Column {
        width: parent.width
        spacing: 4
        Text { text: "1. Getty autologin (run as root):"; color: theme.darkForeground; font.pixelSize: 11 }
        Rectangle {
            width: parent.width
            height: gettyText.implicitHeight + 16
            radius: 6
            color: theme.darkBackground
            border.width: 1
            border.color: theme.selection
            Text {
                id: gettyText
                anchors.fill: parent
                anchors.margins: 8
                text: content.gettyOverride
                color: theme.foreground
                font.family: "monospace"
                font.pixelSize: 10
                wrapMode: Text.WrapAnywhere
            }
        }
        Rectangle {
            width: 130; height: 24; radius: 6
            color: theme.muted
            Text { anchors.centerIn: parent; text: "Copy commands"; color: theme.foreground; font.pixelSize: 10 }
            MouseArea { anchors.fill: parent; onClicked: content.copyToClipboard(content.gettyOverride) }
        }
    }

    Column {
        width: parent.width
        spacing: 4
        Text { text: "2. Auto-launch Hyprland on tty1 (add to ~/.bash_profile):"; color: theme.darkForeground; font.pixelSize: 11 }
        Rectangle {
            width: parent.width
            height: profileText.implicitHeight + 16
            radius: 6
            color: theme.darkBackground
            border.width: 1
            border.color: theme.selection
            Text {
                id: profileText
                anchors.fill: parent
                anchors.margins: 8
                text: content.profileSnippet
                color: theme.foreground
                font.family: "monospace"
                font.pixelSize: 10
                wrapMode: Text.WrapAnywhere
            }
        }
        Rectangle {
            width: 110; height: 24; radius: 6
            color: theme.muted
            Text { anchors.centerIn: parent; text: "Copy snippet"; color: theme.foreground; font.pixelSize: 10 }
            MouseArea { anchors.fill: parent; onClicked: content.copyToClipboard(content.profileSnippet) }
        }
    }

    Text {
        text: "An existing tty1 session already logged in won't be affected until you log out or reboot."
        color: theme.darkForeground
        font.pixelSize: 10
        width: parent.width
        wrapMode: Text.WordWrap
    }
}
