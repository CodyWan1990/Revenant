import QtQuick
import Quickshell.Io
import "../../lib" as Lib
import "../../services" as Services

/// Contributions for editing i3 configuration; not a window-manager backend.
QtObject {
    id: root
    readonly property string pluginId: "i3-settings"
    readonly property string name: "i3 Settings"
    readonly property string description: "Edit keybinds and window options and use a loaded i3 include hub for theme colours."
    readonly property string requires: "i3Config"
    property bool enabled: true
    readonly property var policy: Services.Settings.i3Integration
    readonly property var approval: policy?.approval
    readonly property bool publishEnabled: policy?.publish === true && approval?.version === 1
        && typeof approval?.main === "string" && typeof approval?.pin === "string"
        && typeof approval?.id === "string" && typeof approval?.fingerprint === "string"
        && /^[0-9a-f]{32}$/.test(approval?.id) && /^[0-9a-f]{64}$/.test(approval?.fingerprint)
    readonly property bool available: Services.Wm.has(requires)
    readonly property bool policyReadable: Services.Settings.ready && Services.Settings.i3PolicyReadable
    readonly property string hooksSetting: JSON.stringify(Services.Settings.themeHooksDisabled)
    readonly property string eligibility: policyReadable && enabled && available && publishEnabled
        ? JSON.stringify([approval, hooksSetting]) : ""
    readonly property bool policySaved: Services.Settings.savedI3Integration === JSON.stringify(policy)
    readonly property bool canReview: enabled && available && policyReadable
    readonly property bool needsReview: !reloadId || approvalInvalid
    property bool approvalInvalid: false
    property int reviewEpoch: 0
    property int workerReviewEpoch: -1
    property bool reviewRequested: false
    property var reviewPlan: null
    property string reviewStatus: ""
    property var previousPolicy: null
    readonly property string status: !enabled ? "Off — existing files are kept."
        : !available ? "Blocked: requires an active i3 session."
        : !policyReadable ? "Blocked: save valid Settings before reviewing."
        : Services.Settings.i3IntegrationSaveError || reviewStatus || integrationWriteOutcome?.message
            || (reloadId ? (policySaved ? "Publication and reload approved." : "Saving approval…")
                : publishEnabled ? "Disk publication only — live reload not approved."
                : "Setup approval needed — requires a loaded include hub.")
    readonly property string reloadId: publishEnabled && policy?.reload === true && policy.reloadApproval?.version === 1
        && policy.reloadApproval.publishId === approval.id && policy.reloadApproval.fingerprint === approval.fingerprint
        && typeof policy.reloadApproval.id === "string" && /^[0-9a-f]{32}$/.test(policy.reloadApproval.id)
        && policy.reloadApproval.id !== approval.id ? policy.reloadApproval.id : ""
    property string commitReloadId: ""
    property var activeCommit: null
    property int gateEpoch: 0
    property var pendingCommit: null
    property int eligibleSerial: 0

    onEligibilityChanged: {
        eligibleSerial = 0;
        pendingCommit = null;
        gateEpoch++;
    }
    onCanReviewChanged: if (!canReview) {
        cancelReview();
        cancelPendingApproval();
    }
    onHooksSettingChanged: {
        cancelReview();
        // Invalidate the save token too: the writer may still be waiting for
        // permission to commit an approval under the previous hook policy.
        cancelPendingApproval();
    }
    onPolicyChanged: {
        approvalInvalid = false;
        cancelReview();
    }
    onPolicySavedChanged: {
        if (policySaved) previousPolicy = null;
        Qt.callLater(root.pump);
    }
    readonly property Connections settingsWatch: Connections {
        target: Services.Settings
        function onSavedI3EnabledChanged() { Qt.callLater(root.pump); }
    }

    function cancelReview() {
        reviewEpoch++;
        reviewRequested = false;
        reviewPlan = null;
        reviewStatus = "";
    }

    function cancelPendingApproval() {
        if (!previousPolicy || policySaved) return;
        Services.Settings.cancelI3Approval(previousPolicy);
        previousPolicy = null;
    }

    function setEnabled(value) {
        cancelReview();
        if (!value) cancelPendingApproval();
        Services.Settings.i3SettingsEnabled = value;
        if (value && needsReview) requestReview();
    }

    function requestReview() {
        if (!canReview || !needsReview) return;
        cancelReview();
        reviewStatus = "Checking the loaded i3 config…";
        reviewRequested = true;
        pump();
    }

    function confirmReview() {
        if (!reviewPlan || !canReview || integrationWorker.running) return;
        const token = reviewPlan.token;
        reviewPlan = null;
        workerReviewEpoch = reviewEpoch;
        reviewStatus = "Rechecking the loaded i3 config…";
        integrationWorker.run("confirm-hub", [Services.Paths.configDir, "", "", "null", token]);
    }

    function pump() {
        if (integrationWorker.running) return;
        if (reviewRequested && canReview && Services.Settings.savedI3Enabled && !Services.Theme.i3HookBusy) {
            reviewRequested = false;
            workerReviewEpoch = reviewEpoch;
            if (integrationWorker.run("review-hub", [Services.Paths.configDir, "", "", "null", ""])) return;
        }
        if (!pendingCommit || !policySaved || !Services.Settings.savedI3Enabled || Services.Theme.i3HookBusy) return;
        const request = pendingCommit;
        pendingCommit = null;
        if (!eligibility || request.approval !== eligibility) return;
        activeCommit = request;
        const args = [Services.Paths.configDir, approval.main, approval.pin, request.palette, approval.id];
        if (mayReload()) args.push(request.reloadId);
        Services.Theme.i3PublishInFlight = true;
        if (!integrationWorker.run("auto-publish", args)) finishCommit();
    }

    function mayPublish() {
        return !!activeCommit && !!eligibility && activeCommit.epoch === gateEpoch
            && activeCommit.serial === eligibleSerial && activeCommit.approval === eligibility
            && policySaved && Services.Settings.savedI3Enabled && !Services.Theme.i3HookBusy;
    }

    function mayReload() {
        return mayPublish() && !!reloadId && activeCommit.reloadId === reloadId;
    }

    function finishCommit() {
        activeCommit = null;
        Services.Theme.i3PublishInFlight = false;
    }

    readonly property Connections themeCommits: Connections {
        target: Services.Theme
        function onThemeCommitStarted(serial) {
            root.pendingCommit = null;
            root.cancelReview();
            root.eligibleSerial = root.eligibility ? serial : 0;
            root.commitReloadId = root.reloadId;
        }
        function onThemeCommitted(serial, slug, themePath, palette) {
            if (!root.eligibility || root.eligibleSerial !== serial) return;
            const committed = JSON.parse(palette);
            const colours = committed === null ? null : {
                bg: committed.bg, fg: committed.fg, selection: committed.selection, blue: committed.blue, red: committed.red
            };
            root.pendingCommit = { approval: root.eligibility, palette: JSON.stringify(colours), serial: serial,
                reloadId: root.commitReloadId, epoch: root.gateEpoch };
            Qt.callLater(root.pump);
        }
        function onI3HookBusyChanged() { Qt.callLater(root.pump); }
    }

    readonly property var pages: [
        { id: "keybinds", text: "Keybinds", nerd: "", material: "keyboard_capslock",
          source: Qt.resolvedUrl("KeybindEditorPage.qml"), plugin: root.pluginId },
        { id: "i3_options", text: "Windows & gaps", nerd: "", material: "tune",
          source: Qt.resolvedUrl("I3OptionsPage.qml"), plugin: root.pluginId }
    ]
    // Keep an explicit write alive when the Settings page unloads. Visibility
    // grants no permission and merely constructing this object runs nothing.
    readonly property var integrationWriteOutcome: integrationWorker.writeOutcome
    readonly property Lib.JsonScript integrationWorker: Lib.JsonScript {
        id: integrationWorker
        script: "i3/integration.py"
        fallbackError: "Could not verify or publish the i3 integration. Review the files and plan again."

        proc.stdinEnabled: true
        proc.stderr: operation === "auto-publish" ? handshake : stderr
        environment: ({ REVENANT_I3_LIVE: "1", REVENANT_I3_HOOKS_DISABLED: root.hooksSetting })

        // Reviews replace JsonScript.lastResult, not the latest write outcome.
        property var writeOutcome: null
        onRunningChanged: if (!running) Qt.callLater(root.pump)
        onSucceeded: (result, operation) => {
            if (operation === "review-hub" || operation === "confirm-hub") {
                if (!root.canReview || root.workerReviewEpoch !== root.reviewEpoch) return;
                root.reviewStatus = "";
                if (result.status === "active") {
                    root.approvalInvalid = false;
                    return;
                }
                if (operation === "review-hub" && result.status === "hub-reviewed" && result.token) {
                    root.reviewPlan = result;
                } else if (operation === "confirm-hub" && result.status === "hub-confirmed"
                           && result.integration?.publish === true && result.integration?.reload === true
                           && /^\d+:\d+:[0-9a-f]{64}$/.test(result.settingsDigest)) {
                    root.previousPolicy = Services.Settings.savedI3Integration
                        ? JSON.parse(Services.Settings.savedI3Integration) : { publish: false };
                    Services.Settings.i3ApprovalSettingsDigest = result.settingsDigest;
                    Services.Settings.i3Integration = result.integration;
                } else root.reviewStatus = "Blocked: could not verify the i3 approval.";
                return;
            }
            const confirmed = operation === "auto-publish" && (result.status === "published" || result.status === "unchanged");
            if (!confirmed) {
                if (operation === "auto-publish") root.finishCommit();
                writeOutcome = { kind: "error", message: "The i3 integration worker did not confirm the requested write.", recovery: "" };
                return;
            }
            const published = result.status === "published";
            let message;
            if (result.reloadError) {
                if (root.activeCommit?.approval === root.eligibility && result.reloadRequiresReview === true)
                    root.approvalInvalid = true;
                console.warn("i3 automatic reload:", result.reloadError);
                message = "Colours remain on disk. i3 reload failed or was not confirmed: " + result.reloadError;
            } else if (result.reloaded === true) {
                message = (published ? "Colours published to disk" : "Colours already on disk")
                    + " and verified in the reloaded i3 config.";
            } else {
                message = published ? "Colours published to disk. Revenant did not reload i3."
                    : "The colours on disk already match. Nothing was written or reloaded.";
            }
            writeOutcome = { kind: result.reloadError ? "error" : "ok", message: message, recovery: result.recovery ?? "" };
            root.finishCommit();
        }
        onFailed: (message, operation) => {
            if (operation === "review-hub" || operation === "confirm-hub") {
                if (root.workerReviewEpoch === root.reviewEpoch && root.canReview)
                    root.reviewStatus = "Blocked: " + message;
                return;
            }
            if (operation === "auto-publish") {
                if (root.activeCommit?.approval === root.eligibility && lastResult?.requiresReview === true)
                    root.approvalInvalid = true;
                root.finishCommit();
                console.warn("i3 automatic publication:", message);
            }
            writeOutcome = { kind: "error", message: message, recovery: lastResult?.recovery ?? "" };
        }
    }
    readonly property SplitParser handshake: SplitParser {
        onRead: line => {
            if (line === "REVENANT_RELOAD_READY")
                integrationWorker.proc.write(root.mayReload() ? "reload\n" : "cancel\n");
            else if (line === "REVENANT_PUBLISH_READY")
                integrationWorker.proc.write(root.mayPublish() ? "publish\n" : "cancel\n");
            else if (line) console.warn("i3 integration worker:", line);
        }
    }
    readonly property var aliases: ({
        keybinds_default_apps: { page: "keybinds", section: "Default Apps",
                                 keywords: ["default app shortcuts"], clearSearchOnAction: true }
    })
    readonly property string dexHint: "In your i3 config, add an `exec --no-startup-id` line with that command. "
}
