import QtQuick
import Quickshell.Io
import "../../lib" as Lib
import "../../services" as Services

/// Publishes committed colours to a managed include, not Kitty's config.
QtObject {
    id: root
    readonly property string pluginId: "kitty-theme"
    readonly property string name: "Kitty theme"
    readonly property string description: "Keep a managed Kitty include in sync with committed colours."
    readonly property var policy: Services.Settings.kittyTheme
    readonly property var approval: policy?.approval
    readonly property bool enabled: policy?.enabled === true && approval?.version === 1
        && /^[a-f0-9]{32}$/.test(approval?.id) && /^[a-f0-9]{64}$/.test(approval?.root)
        && typeof approval?.parent === "string" && /^(|[a-f0-9]{64})$/.test(approval.parent)
    readonly property bool saved: enabled && Services.Settings.savedKittyTheme === JSON.stringify(policy)
    readonly property bool checked: enabled || !!enableIntent
    readonly property string hooksSetting: JSON.stringify(Services.Settings.themeHooksDisabled)
    readonly property string eligibility: Services.Settings.ready && Services.Settings.i3PolicyReadable && saved
        ? JSON.stringify([approval, hooksSetting]) : ""
    readonly property string includeLine: "include " + Services.Paths.configDir + "/integrations/kitty/revenant.conf"
    readonly property string setup: "Once Revenant creates the file, add this line to your Kitty config after base colours and before overrides. Remove any conflicting theme include yourself. Kitty's native watcher can reload existing includes; otherwise reload Kitty manually. Revenant does not edit or signal Kitty."
    readonly property string status: Services.Settings.kittyThemeSaveError || enableError
        || (!checked && outcome?.recovery ? outcome.message : "")
        || (enableIntent ? (enabled || waitingForOffSave ? "Saving…" : "Checking the managed path…")
            : saved ? (outcome?.message || "Ready for the next explicit theme apply.")
            : enabled ? "Saving…" : "Off — existing files are kept.")

    property var enableIntent: null
    property var preparing: null
    property bool waitingForOffSave: false
    property string enableError: ""
    property var outcome: null
    property int lastStartedSerial: 0
    property int eligibleSerial: 0
    property string pendingPalette: ""
    property int activeEpoch: -1
    property int gateEpoch: 0

    onEligibilityChanged: {
        eligibleSerial = 0;
        pendingPalette = "";
        gateEpoch++;
    }
    onHooksSettingChanged: if (enableIntent) setEnabled(false)

    function setEnabled(value: bool): void {
        if (value && (checked || !Services.Settings.ready)) return;
        enableError = "";
        if (!value) {
            waitingForOffSave = waitingForOffSave || enabled;
            enableIntent = null;
            Services.Settings.kittyEnableRequest = null;
            Services.Settings.kittyTheme = { enabled: false };
            return;
        }
        enableIntent = {};
        Qt.callLater(root.pump);
    }

    function pump(): void {
        if (worker.running) return;
        if (enableIntent && !enabled) {
            // The enable token covers the Settings bytes. Don't prepare it
            // against a snapshot that our own pending Off save will replace.
            if (waitingForOffSave) return;
            preparing = enableIntent;
            worker.run("enable", [Services.Paths.configDir, hooksSetting]);
        } else if (pendingPalette && eligibility) {
            const palette = pendingPalette;
            pendingPalette = "";
            activeEpoch = gateEpoch;
            worker.run("publish", [Services.Paths.configDir, hooksSetting, approval.id, palette]);
        }
    }

    readonly property Connections settingsSave: Connections {
        target: Services.Settings
        function onKittyThemeSaveErrorChanged() {
            if (!Services.Settings.kittyThemeSaveError) return;
            root.enableIntent = null;
            root.waitingForOffSave = false;
        }
        function onKittyThemeSaved() {
            if (root.waitingForOffSave && !root.enabled) {
                root.waitingForOffSave = false;
                Qt.callLater(root.pump);
                return;
            }
            if (!root.enableIntent || root.enableIntent.id !== root.approval?.id) return;
            root.enableIntent = null;
            if (!root.eligibility) return;
            // The first Apply may still be saving, with no committed palette to seed.
            root.eligibleSerial = root.lastStartedSerial;
            const palette = Services.Theme.lastCommittedPalette;
            if (!palette) return;
            const values = JSON.parse(palette);
            if (!values || !Object.values(values).every(value => /^#[0-9a-f]{6}$/i.test(value))) return;
            root.pendingPalette = palette;
            Qt.callLater(root.pump);
        }
    }

    readonly property Connections themeCommits: Connections {
        target: Services.Theme
        function onThemeCommitStarted(serial) {
            root.lastStartedSerial = serial;
            root.pendingPalette = "";
            root.gateEpoch++;
            root.eligibleSerial = root.eligibility ? serial : 0;
        }
        function onThemeCommitted(serial, slug, themePath, palette) {
            if (root.eligibleSerial !== serial || !root.eligibility) return;
            root.gateEpoch++;  // A seed started while this commit was saving may still be in flight.
            root.pendingPalette = palette;
            Qt.callLater(root.pump);
        }
    }

    readonly property Lib.JsonScript worker: Lib.JsonScript {
        script: "theming/kitty-integration.py"
        fallbackError: "Could not verify Kitty publication or the managed path."
        proc.stdinEnabled: true
        proc.stderr: handshake
        onRunningChanged: if (!running) Qt.callLater(root.pump)
        onSucceeded: (result, operation) => {
            if (operation === "publish") {
                const message = result.status === "created" || result.status === "updated"
                    ? "Colours published to disk."
                    : result.status === "unchanged" ? "Published colours already match."
                    : "Blocked: " + (result.reason || "Publication was not confirmed.");
                root.outcome = { status: result.status, message: message, recovery: result.recovery ?? "" };
                return;
            }
            if (!root.enableIntent || root.preparing !== root.enableIntent) return;
            if (result.status === "prepared" && /^[a-f0-9]{64}$/.test(result.token)
                    && result.policy?.enabled === true) {
                root.enableIntent = { id: result.policy.approval.id };
                Services.Settings.kittyEnableRequest = { token: result.token, hooks: JSON.parse(root.hooksSetting) };
                Services.Settings.kittyTheme = result.policy;
            } else {
                root.enableIntent = null;
                root.enableError = "Blocked: " + (result.reason || "The managed Kitty path could not be verified.");
            }
        }
        onFailed: (message, operation) => {
            if (operation === "publish") {
                root.outcome = { status: "blocked", message: "Blocked: " + message, recovery: "" };
            } else if (root.enableIntent && root.preparing === root.enableIntent) {
                root.enableIntent = null;
                root.enableError = "Blocked: " + message;
            }
        }
    }

    readonly property SplitParser handshake: SplitParser {
        onRead: line => {
            let action = "";
            if (line === "REVENANT_KITTY-STAGE_READY") action = "kitty-stage";
            else if (line === "REVENANT_KITTY-PUBLISH_READY") action = "kitty-publish";
            if (root.worker.operation === "publish" && action)
                root.worker.proc.write((root.eligibility && root.activeEpoch === root.gateEpoch ? action : "cancel") + "\n");
            else if (line) console.warn("Kitty integration worker:", line);
        }
    }
}
