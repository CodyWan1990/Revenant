import QtQuick
import Quickshell.Io
import "../../lib" as Lib
import "../../services" as Services

/// The Settings controls approve one provider. Only a committed theme can publish.
QtObject {
    id: root
    readonly property string pluginId: "gtk-theme"
    readonly property string name: "GTK Theme"
    readonly property string description: "Apply colours to running GTK3 apps through a reviewed xsettingsd. New compatible libadwaita apps can use a manual CSS import."
    readonly property var policy: Services.Settings.gtkTheme
    readonly property bool enabled: policy?.enabled === true && /^[a-f0-9]{64}$/.test(policy?.token ?? "")
    readonly property string hookPolicy: JSON.stringify(Services.Settings.themeHooksDisabled)
    readonly property string permission: enabled && Services.Settings.i3PolicyReadable
        && JSON.stringify(policy) === Services.Settings.savedGtkTheme ? JSON.stringify(policy) : ""
    readonly property bool busy: worker.running
    readonly property string status: reviewStatus || Services.Settings.gtkThemeSaveError
        || (policy?.enabled === true && !enabled ? "Blocked: turn off the unreviewed GTK grant, then review again." : "")
        || (enabled && !permission ? "Waiting for saved GTK consent…" : "")
        || (enabled ? outcome || "Enabled for future explicit theme applies."
                    : "Off. Files and selection are left in place." + (outcome ? "\nLast apply: " + outcome : ""))
    property string reviewStatus: ""
    property var reviewPlan: null
    property string outcome: ""
    property var recovery: []
    property int reviewEpoch: 0
    property int workingReview: 0
    property int commit: 0
    property var pending: null
    property var active: null

    onPermissionChanged: {
        commit = 0;
        pending = null;
    }
    onHookPolicyChanged: {
        cancelReview();
        pending = null;
        if (Services.Settings.gtkApprovalReview) disable();
    }

    function disable(): void {
        cancelReview();
        Services.Settings.gtkApprovalReview = null;
        Services.Settings.gtkTheme = { enabled: false };
    }

    function requestReview(): void {
        if (policy?.enabled === true || busy || !Services.Settings.ready) return;
        cancelReview();
        workingReview = reviewEpoch;
        reviewStatus = "Reviewing GTK files and the active XSETTINGS provider…";
        worker.run("inspect", [Services.Paths.configDir, hookPolicy]);
    }

    function cancelReview(): void {
        reviewEpoch++;
        reviewPlan = null;
        reviewStatus = "";
    }

    function enableReviewed(): void {
        if (!reviewPlan || busy || policy?.enabled === true) return;
        const plan = reviewPlan;
        cancelReview();
        Services.Settings.gtkApprovalReview = { token: plan.token, hooks: Services.Settings.themeHooksDisabled.slice() };
        Services.Settings.gtkTheme = plan.policy;
    }

    function pump(): void {
        if (!pending || busy) return;
        active = pending;
        pending = null;
        if (!authorised()) {
            active = null;
            return;
        }
        worker.run("publish", [Services.Paths.configDir, active.hooks, active.palette, active.permission]);
    }

    function authorised(): bool {
        return !!active && !!permission && active.permission === permission && active.serial === commit && active.hooks === hookPolicy;
    }

    readonly property Connections themeCommits: Connections {
        target: Services.Theme
        function onThemeCommitStarted(serial) {
            root.pending = null;
            root.commit = root.permission ? serial : 0;
        }
        function onThemeCommitted(serial, slug, themePath, palette) {
            if (root.commit !== serial || !root.permission) return;
            root.pending = { serial: serial, palette: palette, permission: root.permission, hooks: root.hookPolicy };
            Qt.callLater(root.pump);
        }
    }

    readonly property Lib.JsonScript worker: Lib.JsonScript {
        script: "theming/gtk-integration.py"
        fallbackError: "Could not verify GTK publication. Check the worker log and any retained recovery files."
        proc.stdinEnabled: true
        proc.stderr: handshake
        onRunningChanged: if (!running) Qt.callLater(root.pump)
        onSucceeded: (result, operation) => {
            if (operation === "publish") {
                root.active = null;
                root.recovery = result.recovery ?? [];
                if (result.status === "published") root.outcome = "GTK3 selection verified: " + result.active
                    + ". Reopen compatible libadwaita apps to use the updated import.";
                else if (result.status === "unchanged") root.outcome = "The active GTK palette already matches. Nothing was written or signalled.";
                else root.outcome = "Blocked: " + (result.reason || "GTK publication was not confirmed.")
                    + (result.status === "partial" ? " Recovery was not confirmed: " + (result.rollback ?? []).join("; ") : "");
            } else if (root.workingReview === root.reviewEpoch) {
                root.reviewStatus = "";
                if (result.status === "reviewed" && /^[a-f0-9]{64}$/.test(result.token)
                        && result.policy?.enabled === true && /^[a-f0-9]{64}$/.test(result.policy.token)) root.reviewPlan = result;
                else root.reviewStatus = "Blocked: " + (result.reason || "The GTK plan could not be verified.");
            }
        }
        onFailed: (message, operation) => {
            if (operation === "publish") {
                root.active = null;
                root.outcome = "Blocked: " + message;
            } else if (root.workingReview === root.reviewEpoch) root.reviewStatus = "Blocked: " + message;
        }
    }

    readonly property SplitParser handshake: SplitParser {
        onRead: line => {
            let action = "";
            if (line === "REVENANT_GTK-STAGE_READY") action = "gtk-stage";
            else if (line === "REVENANT_GTK-RELOAD_READY") action = "gtk-reload";
            else if (line === "REVENANT_GTK-SIGNAL_READY") action = "gtk-signal";
            if (action && root.worker.operation === "publish")
                root.worker.proc.write((root.authorised() ? action : "cancel") + "\n");
            else if (line) console.warn("GTK integration worker:", line);
        }
    }
}
