//@ pragma DropExpensiveFonts
//@ pragma IconTheme Adwaita
// GTK's configured icon-theme (org.gnome.desktop.interface icon-theme =
// "Papirus-Dark") isn't actually installed on this box -- QIcon::fromTheme
// silently fails for *every* name when that happens (confirmed: even
// long-standing icons like "network-wired" and app-tray icons were dark/
// missing before this, matching the "Could not load icon ..." WARNs already
// in the qs log). Adwaita is actually installed (with AdwaitaLegacy as its
// non-symbolic fallback) so pinning to it fixes icon resolution app-wide,
// not just for whatever triggered this investigation (the Settings app's
// new .desktop entry, see ~/.local/share/applications/omarchy-settings.desktop).
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import "panels"

ShellRoot {
    id: root

    // "", "sound", "network", or "bluetooth" -- single source of truth so
    // a click on any monitor's icon is one reactive event, not independent
    // per-screen popups each tracking their own on/off state.
    property string currentPanel: ""
    // Which monitor currentPanel should actually render on -- captured at
    // the moment it's opened (see IpcHandler.toggle below), not live-tracked
    // against focus afterwards: opening a shelf always happens wherever the
    // user just clicked, but it shouldn't vanish/teleport mid-read just
    // because window focus moves to another monitor while it's still open.
    // HyprlandMonitor* (or null) -- each MenuPanel compares this by identity
    // against Hyprland.monitorFor(its own screen) to decide whether it's the
    // one that should actually show.
    property var currentPanelMonitor: null

    // Shared across screens like currentPanel above (not per-screen like
    // LauncherPanel's own hoverOpen) -- SUPER+R is a deliberate keypress,
    // not incidental mouse position, so it gets the same "one shared open
    // reason" treatment as a click panel. See bindings.lua: SUPER+R
    // used to launch fuzzel directly; rebound to this instead now that the
    // center launcher covers the same ground (app search/launch), so the
    // two searches weren't stepping on each other with SUPER+R only ever
    // opening one of them.
    property bool launcherForceOpen: false
    // Same "captured at open time" monitor-gating as currentPanelMonitor
    // above, and for the same two reasons: (1) SUPER+R should only pop the
    // launcher open on the monitor the user is actually on, not every
    // screen at once, and (2) LauncherContent.autoFocusOnOpen calls
    // forceActiveFocus() on its search field whenever this is the reason
    // the panel is open -- with forceOpen shared and ungated, every
    // screen's search field raced for wlr-layer-shell keyboard focus
    // simultaneously. Gating which screen is actually "open" by monitor
    // means only one LauncherContent ever exists while force-opened, so
    // only one field ever calls forceActiveFocus().
    property var launcherForceOpenMonitor: null

    Theme { id: themeInstance }
    NotificationState { id: notifState }
    // One shared tracker for the launcher's recent-apps row -- listens to
    // Hyprland window events for the whole session, not per screen.
    AppUsage { id: appUsage }

    IpcHandler {
        target: "panels"

        function toggle(name: string): void {
            if (root.currentPanel === name) {
                root.currentPanel = ""
            } else {
                root.currentPanel = name
                root.currentPanelMonitor = Hyprland.focusedMonitor
            }
        }

        function hideAll(): void {
            root.currentPanel = ""
        }

        function toggleLauncher(): void {
            root.launcherForceOpen = !root.launcherForceOpen
            if (root.launcherForceOpen) root.launcherForceOpenMonitor = Hyprland.focusedMonitor
        }
    }

    // Separate IPC target from "panels" above -- opening the notifications
    // shelf itself still goes through the existing generic
    // `panels toggle notifications` call (currentPanel is already a
    // free-form string), this target is just for the notification-specific
    // actions the bell module's right-click and the settings app need.
    IpcHandler {
        target: "notifications"

        function toggleMute(): void {
            notifState.toggleMute()
        }

        function setMode(mode: string): void {
            notifState.setMode(mode)
        }

        function clearAll(): void {
            notifState.clearAll()
        }
    }

    Variants {
        model: Quickshell.screens
        MenuPanel {
            required property var modelData
            screen: modelData
            theme: themeInstance
            currentPanel: root.currentPanel
            currentPanelMonitor: root.currentPanelMonitor
            notifications: notifState
            onCloseRequested: root.currentPanel = ""
        }
    }

    NetworkNotifier {}

    // Toast popups (display-mode only, gated at the source in
    // NotificationState -- see its `toast` signal). One per screen, same
    // Variants-over-Quickshell.screens shape as MenuPanel, but not
    // monitor-gated the way currentPanel is: a notification isn't tied to
    // "whichever monitor was focused when a click happened," so it's shown
    // on every screen equally.
    Variants {
        model: Quickshell.screens
        NotificationToast {
            required property var modelData
            screen: modelData
            theme: themeInstance
            state: notifState
        }
    }

    // Left-of-bar monitor buttons + per-monitor desktop grid (replaces
    // Waybar's hyprland/workspaces module). Per-screen, no shared state:
    // the open grid is purely local to the bar it was right-clicked on.
    Variants {
        model: Quickshell.screens
        WorkspacePanel {
            required property var modelData
            screen: modelData
            theme: themeInstance
            usage: appUsage
        }
    }

    // Hover-triggered center-bar launcher (bare app search + launch only).
    // hoverOpen (mouse-driven) stays per-screen state inside LauncherPanel
    // itself, not folded into root state: hovering the launcher on one
    // monitor must not also pop it open on the other. forceOpen (SUPER+R)
    // is shared (see launcherForceOpen above) but each LauncherPanel gates
    // it against launcherForceOpenMonitor so it only actually opens on the
    // monitor that was focused when SUPER+R fired.
    Variants {
        model: Quickshell.screens
        LauncherPanel {
            required property var modelData
            screen: modelData
            theme: themeInstance
            forceOpen: root.launcherForceOpen
            forceOpenMonitor: root.launcherForceOpenMonitor
            usage: appUsage
            onCloseRequested: root.launcherForceOpen = false
        }
    }
}
