import QtQuick
import Quickshell.Io
import "../../lib" as Lib
import "../../services" as Services

QtObject {
    id: root
    readonly property string pluginId: "qt-theme"
    readonly property string name: "Qt Theme"
    readonly property string description: "Publish committed colours and notify compatible qt5ct and qt6ct apps by changing their existing config directories’ modification times. No Qt settings are edited."
    readonly property bool enabled: Services.Settings.qtTheme
    readonly property bool permission: enabled && Services.Settings.savedQtTheme && !awaitingSave
    readonly property bool busy: worker.running
    readonly property string status: Services.Settings.qtThemeSaveError
        || (outcome ? outcome + (retry ? " Apply this theme again to retry only the missed refreshes." : "") : "")
        || (permission ? "On for committed themes." : enabled ? "Waiting for saved Qt setting…" : "Off. Existing files are left in place.")
    property bool awaitingSave: false
    property string outcome: ""
    property int serial: 0
    property int committedSerial: 0
    property int permissionEpoch: 0
    property var active: null
    property var pending: null
    property string explicitApplyKey: ""
    property var retry: null
    property var recovery: []
    readonly property string hookPolicy: JSON.stringify(Services.Settings.themeHooksDisabled)

    onEnabledChanged: if (!enabled) awaitingSave = false
    onPermissionChanged: {
        permissionEpoch++;
        pending = null;
        retry = null;
    }
    onHookPolicyChanged: {
        permissionEpoch++;
        pending = null;
        retry = null;
    }

    function setEnabled(value: bool): void {
        if (!Services.Settings.ready || enabled === value) return;
        outcome = "";
        awaitingSave = value;
        Services.Settings.qtTheme = value;
    }

    function enqueue(palette: string, key: string): void {
        if (!permission || !palette) return;
        const missed = key && retry?.key === key ? retry.proof : null;
        retry = null;
        pending = { serial: serial, palette: palette, epoch: permissionEpoch, hooks: hookPolicy, key: key, missed: missed };
        Qt.callLater(pump);
    }

    function pump(): void {
        if (!pending || busy) return;
        active = pending;
        pending = null;
        if (!authorised()) {
            active = null;
            return;
        }
        const args = [Services.Paths.configDir, active.hooks, active.palette];
        if (active.missed) worker.run("retry", args.concat(JSON.stringify(active.missed)));
        else worker.run("publish", args);
    }

    function authorised(): bool {
        return !!active && permission && active.epoch === permissionEpoch && active.serial === serial
            && active.hooks === hookPolicy;
    }

    readonly property Connections commits: Connections {
        target: Services.Theme
        function onThemeCommitStarted(serial, explicitApplyKey) {
            root.serial = serial;
            root.pending = null;
            root.explicitApplyKey = explicitApplyKey;
            if (root.retry?.key !== explicitApplyKey) root.retry = null;
        }
        function onThemeCommitted(serial, slug, themePath, palette) {
            root.committedSerial = serial;
            root.enqueue(palette, root.explicitApplyKey);
        }
    }
    readonly property Connections saved: Connections {
        target: Services.Settings
        function onQtThemeSaved() {
            if (!root.awaitingSave) return;
            root.awaitingSave = false;
            if (root.committedSerial === root.serial) root.enqueue(Services.Theme.lastCommittedPalette, "");
        }
    }
    readonly property Lib.JsonScript worker: Lib.JsonScript {
        script: "theming/qt-integration.py"
        fallbackError: "Could not verify Qt palette publication."
        proc.stdinEnabled: true
        proc.stderr: handshake
        onRunningChanged: if (!running) Qt.callLater(root.pump)
        onSucceeded: (result, operation) => {
            if (result.recovery?.length) root.recovery = result.recovery;
            if (result.status === "partial" && result.retry && root.authorised() && root.active.key)
                root.retry = { key: root.active.key, proof: result.retry };
            root.active = null;
            if (result.status === "requested") root.outcome = "Qt refresh requested:\n" + result.directories.join("\n");
            else if (result.status === "published") root.outcome = "Qt palette published. No compatible provider was notified.";
            else if (result.status === "unchanged") root.outcome = "Qt palette unchanged. No refresh requested.";
            else if (result.status === "partial") root.outcome = (operation === "retry" ? "Blocked: refresh retry; " : "Blocked: palette published; ")
                + (result.directories.length ? "refresh requested for " + result.directories.join(", ") : "no refresh requested")
                + ". " + result.reason;
            else root.outcome = "Blocked: Qt publication was not confirmed.";
        }
        onFailed: message => {
            if (worker.lastResult?.recovery?.length) root.recovery = worker.lastResult.recovery;
            root.active = null;
            root.outcome = "Blocked: " + message;
        }
    }
    readonly property SplitParser handshake: SplitParser {
        onRead: line => {
            if (line === "REVENANT_QT-WRITE_READY" || line === "REVENANT_QT-REFRESH_READY") {
                const action = line === "REVENANT_QT-WRITE_READY" ? "qt-write" : "qt-refresh";
                root.worker.proc.write((root.authorised() ? action : "cancel") + "\n");
            } else if (line) console.warn("Qt integration worker:", line);
        }
    }
}
