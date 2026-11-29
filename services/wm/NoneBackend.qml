import QtQuick
import Quickshell
import Quickshell.Io
import ".." as Services
import "../../lib" as Lib

/// Fallback backend for services/Wm.qml (the contract is WmBackend.qml): used
/// when no supported window manager is running. It knows no workspaces or
/// windows, every feature is off, and the functions are the base's no-ops
/// except quit(). While active it only asks xrandr for the primary output.
WmBackend {
    id: root

    ready: active

    /// No focus information without a WM, and no pointer tracking either: always
    /// the primary output's screen, else the first screen, whichever monitor
    /// you are working on. Panels open there.
    focusedScreen: Quickshell.screens.find(s => s.name === primaryOutput)
        ?? Quickshell.screens[0] ?? null

    /// Ends this login session through logind (systemd or elogind):
    /// XDG_SESSION_ID, else `auto` (the caller's session, falling back to the
    /// user's graphical one). Never the user's other sessions (ssh, tty).
    /// A failure is logged and notified; there is no further fallback.
    function quit() {
        internal.quitProc.run(["sh", "-c", internal.quitScript]);
    }

    onActiveChanged: if (active) internal.readPrimary()
    Component.onCompleted: if (active) internal.readPrimary()

    readonly property Connections screenWatch: Connections {
        target: Quickshell
        function onScreensChanged() { if (root.active) internal.readPrimary(); }
    }

    readonly property QtObject internal: QtObject {
        id: internal

        // Through sh, so a missing loginctl is an exit code, not a silent no-start.
        readonly property string quitScript: 'exec loginctl terminate-session "${XDG_SESSION_ID:-auto}"'

        function readPrimary() { monitorsProc.run(["xrandr", "--listmonitors"]); }

        /// `xrandr --listmonitors` -> the output marked `*` (the line's last
        /// field: " 0: +*DP-1 2560/597x1440/336+0+0  DP-1"), "" when none is.
        function parsePrimary(text) {
            for (const line of String(text).split("\n")) {
                const m = line.match(/^\s*\d+:\s+\+?\*\S+\s+\S+\s+(\S+)\s*$/);
                if (m) return m[1];
            }
            return "";
        }

        property Lib.QueuedProcess monitorsProc: Lib.QueuedProcess {
            stdout: StdioCollector {
                onStreamFinished: root.primaryOutput = internal.parsePrimary(text)
            }
            onFinished: code => {  // qmllint disable signal-handler-parameters
                if (code !== 0) console.warn("Wm (none): xrandr --listmonitors exited with code " + code);
            }
        }

        property Lib.QueuedProcess quitProc: Lib.QueuedProcess {
            stderr: StdioCollector { id: quitErr }
            onFinished: code => {  // qmllint disable signal-handler-parameters
                if (code === 0) return;
                const why = quitErr.text.trim() || "loginctl exited with code " + code;
                console.warn("Wm (none): could not end the session:", why);
                Quickshell.execDetached(["notify-send", "-a", Services.Paths.shellName, "-u", "critical",
                    "Logout", "Could not end the session: " + why]);
            }
        }
    }
}
