pragma Singleton

import QtQuick
import "." as Services

/// Deprecated: use Services.Wm. Kept so users' own widgets that still say
/// `Services.I3` keep working; the shell itself doesn't use it
/// (scripts/dev/check-architecture.sh). Same members as before, forwarded to
/// Services.Wm; run() reaches i3 only while the i3 backend is selected.
QtObject {
    id: root

    readonly property var workspaces: Services.Wm.workspaces
    readonly property var windows: Services.Wm.windows
    readonly property string focusedWindowTitle: Services.Wm.focusedWindowTitle
    readonly property string primaryOutput: Services.Wm.primaryOutput
    readonly property var focusedScreen: Services.Wm.focusedScreen
    signal focusMoved()

    function focusWorkspace(idx) { Services.Wm.focusWorkspace(idx); }
    function focusWindow(id) { Services.Wm.focusWindow(id); }
    function quit() { Services.Wm.quit(); }
    /// One i3 command, while the i3 backend is selected; otherwise a no-op
    /// (warned about once).
    function run(cmd) {
        if (Services.Wm.backend === "i3") { Services.Wm.i3.run(cmd); return; }
        if (!warnedRun) console.warn("Services.I3.run: i3 isn't the running window manager");
        warnedRun = true;
    }
    property bool warnedRun: false

    readonly property Connections wmSignals: Connections {
        target: Services.Wm
        function onFocusMoved() { root.focusMoved(); }
    }
}
