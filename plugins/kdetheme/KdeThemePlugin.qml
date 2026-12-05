import QtQuick
import Quickshell.Io
import "../../lib" as Lib
import "../../services" as Services

QtObject {
    id: root
    readonly property string pluginId: "kde-theme"
    readonly property string name: "KDE Theme"
    readonly property string description: "On the next committed theme Apply, use plasma-apply-colorscheme to save the scheme and colour entries in KDE’s kdeglobals. The tool requests a KWin transition and sends a session palette-change notification; it may also export desktop colours. Apps may not repaint. Turning this off leaves KDE’s current settings and the generated files in place."
    readonly property bool enabled: Services.Settings.kdeTheme
    readonly property bool permitted: enabled && Services.Settings.savedKdeTheme
    readonly property string hookPolicy: JSON.stringify(Services.Settings.themeHooksDisabled)
    readonly property string status: Services.Settings.kdeThemeSaveError ? "Blocked: " + Services.Settings.kdeThemeSaveError
        : !enabled ? "Off. Enabling only saves your preference."
        : !permitted ? "Waiting for the saved KDE setting…"
        : worker.running ? "Applying the KDE scheme…" : outcome || "On. Apply a theme to update KDE."

    property string outcome: ""
    property int eligibleSerial: 0
    property var pending: null
    property var active: null

    onPermittedChanged: invalidate()
    onHookPolicyChanged: invalidate()

    function invalidate(): void {
        eligibleSerial = 0;
        pending = null;
    }

    function setEnabled(value: bool): void {
        if (!Services.Settings.ready || enabled === value) return;
        outcome = "";
        Services.Settings.kdeTheme = value;
    }

    function pump(): void {
        if (!pending || worker.running) return;
        active = pending;
        pending = null;
        worker.run("apply", [Services.Paths.configDir, hookPolicy, active.palette]);
    }

    readonly property Connections commits: Connections {
        target: Services.Theme
        function onThemeCommitStarted(serial) {
            root.pending = null;
            root.eligibleSerial = root.permitted ? serial : 0;
        }
        function onThemeCommitted(serial, slug, themePath, palette) {
            if (!root.permitted || root.eligibleSerial !== serial) return;
            root.pending = { serial: serial, palette: palette };
            Qt.callLater(root.pump);
        }
    }

    readonly property Lib.JsonScript worker: Lib.JsonScript {
        script: "theming/kde-integration.py"
        fallbackError: "Could not verify selection of the KDE scheme."
        proc.stdinEnabled: true
        proc.stderr: SplitParser {
            onRead: line => {
                if (line === "REVENANT_KDE-WRITE_READY" || line === "REVENANT_KDE-DISPATCH_READY") {
                    const action = line === "REVENANT_KDE-WRITE_READY" ? "kde-write" : "kde-dispatch";
                    const allowed = root.permitted && root.active?.serial === root.eligibleSerial;
                    root.worker.proc.write((allowed ? action : "cancel") + "\n");
                } else if (line) console.warn("KDE integration worker:", line);
            }
        }
        onRunningChanged: if (!running) Qt.callLater(root.pump)
        onSucceeded: result => {
            if (result.status === "selected") root.outcome = "Selected " + result.scheme + " in kdeglobals. App repaint was not verified.";
            else if (result.status === "unchanged") root.outcome = "The active KDE scheme is unchanged. No palette change was requested.";
            else root.outcome = "Blocked: KDE scheme selection was not confirmed.";
        }
        onFailed: message => {
            root.outcome = "Blocked: " + message;
            console.warn("KDE Theme:", message);
        }
    }
}
