//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Io
import "services" as Services
import "panels" as Panels

ShellRoot {
    id: root
    property int step: 0
    property int checks: 0
    property int failures: 0
    property int attemptsBefore: 0
    property string savedBefore: ""
    property string publishedBeforeCancel: ""
    property string v1Policy: ""
    readonly property var plugin: Services.PluginCatalog.i3Settings
    readonly property var worker: plugin.integrationWorker

    Panels.ThemePicker { id: picker; closeOnFocusLoss: false }
    Panels.SettingsWindow { id: win; closeOnFocusLoss: false }
    FileView { id: current; path: Services.Theme.statePath; blockAllReads: true; printErrors: false }
    FileView { id: attempts; path: Services.Paths.home + "/attempts"; blockAllReads: true; printErrors: false }
    FileView { id: saved; path: Services.Paths.home + "/saved-palette"; blockAllReads: true; printErrors: false }
    FileView { id: settings; path: Services.Paths.settingsPath; blockAllReads: true; printErrors: false }
    FileView { id: settingsControl; path: Services.Paths.home + "/settings-control"; blockWrites: true }
    FileView { id: settingsStarted; path: Services.Paths.home + "/settings-started"; blockAllReads: true; printErrors: false }
    FileView { id: afterHeldWrite; path: Services.Paths.home + "/disk-after-held-write"; blockAllReads: true; printErrors: false }
    FileView { id: publishControl; path: Services.Paths.home + "/publish-control"; blockWrites: true }
    FileView { id: themeControl; path: Services.Paths.home + "/theme-control"; blockWrites: true }
    FileView { id: reloadControl; path: Services.Paths.home + "/reload-control"; blockWrites: true }
    FileView { id: finalGraph; path: Services.Paths.home + "/reload-final-graph"; blockAllReads: true; printErrors: false }
    FileView { id: dispatch; path: Services.Paths.home + "/reload-dispatch"; blockAllReads: true; printErrors: false }
    FileView { id: jobs; path: Services.Paths.home + "/i3-jobs"; blockAllReads: true; printErrors: false }
    FileView { id: recovery; path: Services.Paths.home + "/previous-colours"; blockAllReads: true; printErrors: false }
    FileView { id: failedRecovery; path: Services.Paths.home + "/retained palette #2"; blockAllReads: true; printErrors: false }

    function read(file) {
        file.reload(); file.waitForJob();
        const text = file.text();
        return file === saved || file === recovery ? text : text.trim();
    }
    function count() { return read(attempts).split("\n").filter(Boolean).length; }
    function savedPlugin() { return JSON.parse(read(settings)).plugins?.i3Settings; }
    function check(ok, note) {
        checks++;
        if (ok) console.log("  ok:", note);
        else { console.warn("FAIL:", note); failures++; }
    }
    function named(item, name) {
        if (item?.objectName === name) return item;
        for (const child of item?.children ?? []) {
            const found = named(child, name);
            if (found) return found;
        }
        return null;
    }
    function click(name) { named(win.loadedPage, "i3Settings" + name).keyActivate(); }
    function outcome() { return plugin.integrationWriteOutcome; }
    function apply(slug) {
        picker.audition(slug);
        named(picker.contentItem, "applyThemePreview").keyActivate();
    }
    function holdThemeSave() {
        themeControl.setText("hold");
        Services.Theme.internal.writeProc.run(["sh", "-c", "while [ \"$(cat \"$1\")\" = hold ]; do sleep 0.02; done",
            "sh", Services.Paths.home + "/theme-control"]);
    }

    Timer {
        interval: 60; repeat: true; running: true
        property int ticks: 0
        onTriggered: {
            if (++ticks > 240) {
                console.warn("FAIL: automatic publication test stalled at step", root.step,
                    JSON.stringify(win.loadedPage?.plan), win.loadedPage?.pageShown, win.loadedPage?.message);
                console.warn("RESULT: automatic publication FAILED"); stop(); return;
            }
            if (!Services.Settings.ready || !Services.Wm.has("i3Config") || Services.Theme.loading) return;
            switch (root.step) {
            case 0:
                win.openPage("plugins"); root.step++; break;
            case 1:
                if (!win.loadedPage?.pageShown || !root.plugin.policySaved) return;
                root.check(root.plugin.publishEnabled && !root.plugin.reloadId && root.count() === 0,
                    "publish-only v1 starts with no work and no reload consent");
                publishControl.setText("go"); picker.open(); picker.audition("dracula");
                root.check(Services.Colors.previewSlug === "dracula" && root.read(current) === "nord" && root.count() === 0,
                    "preview alone does not write state or publish");
                root.apply("dracula"); root.step++; break;
            case 2:
                if (root.count() !== 1 || root.worker.running || !root.outcome()) return;
                root.check(root.read(dispatch) === "" && root.outcome().kind === "ok" && root.read(saved) !== "",
                    "publish-only commit writes colours without reload");
                root.attemptsBefore = root.count();
                root.savedBefore = root.read(saved);
                publishControl.setText("hold"); root.apply("nord"); root.step++; break;
            case 3:
                if (!root.worker.running || root.count() !== root.attemptsBefore + 1) return;
                root.apply("dracula"); root.step++; break;
            case 4:
                if (!root.plugin.pendingCommit) return;
                root.holdThemeSave();
                // A second caller replaces the picker's pending commit.
                Services.Theme.apply("gruvbox"); publishControl.setText("go"); root.step++; break;
            case 5:
                if (root.worker.running) return;
                root.check(root.count() === root.attemptsBefore + 1 && root.read(current) === "dracula",
                    "superseded commit is never sent while the newest theme save is held");
                root.check(root.read(saved) === root.savedBefore && root.outcome().kind === "error"
                    && root.outcome().message.includes("live publish permission withdrawn"),
                    "the in-flight older palette cannot publish after a newer Apply");
                themeControl.setText("go"); root.step++; break;
            case 6:
                if (root.read(current) !== "gruvbox" || root.worker.running || root.plugin.pendingCommit || root.count() < root.attemptsBefore + 2) return;
                root.savedBefore = root.read(saved);
                root.check(root.count() === root.attemptsBefore + 2 && JSON.parse(root.savedBefore).bg === "#282828"
                    && root.outcome().kind === "ok" && root.read(dispatch) === "",
                    "only the in-flight and newest palettes are attempted, with disk-only result");
                root.attemptsBefore = root.count();
                publishControl.setText("wrong-result"); root.holdThemeSave();
                root.apply("nord"); picker.audition("dracula");
                themeControl.setText("go"); root.step++; break;
            case 7:
                if (root.read(current) !== "nord" || root.worker.running || root.count() !== root.attemptsBefore + 1) return;
                root.check(picker.previewSlug === "dracula" && root.named(picker.contentItem, "applyThemePreview").enabled,
                    "older commit completion preserves newer preview");
                root.check(root.read(saved) === root.savedBefore && root.outcome().kind === "error",
                    "a plan-shaped zero-exit reply is not reported as a write");
                root.attemptsBefore = root.count();
                publishControl.setText("hold"); root.apply("gruvbox"); root.step++; break;
            case 8:
                if (!root.worker.running || root.count() !== root.attemptsBefore + 1) return;
                root.apply("dracula"); root.step++; break;
            case 9:
                if (!root.plugin.pendingCommit) return;
                settingsControl.setText("hold"); root.click("Toggle"); publishControl.setText("go"); root.step++; break;
            case 10:
                if (root.worker.running) return;
                root.check(!root.plugin.pendingCommit && root.savedPlugin()?.enabled !== false &&
                    root.count() === root.attemptsBefore + 1 && root.read(saved) === root.savedBefore
                    && root.outcome().message.includes("live publish permission withdrawn"),
                    "Off drops queued work and cancels active pre-exchange permission while old setting remains on disk");
                settingsControl.setText("go"); picker.close(); root.step++; break;
            case 11:
                if (root.savedPlugin()?.enabled !== false) return;
                root.check(root.savedPlugin()?.integration?.approval?.id === "a".repeat(32), "Off retains v1 publish ID");
                root.click("Toggle"); root.step++; break;
            case 12:
                if (!root.plugin.reviewPlan) return;
                root.check(root.savedPlugin()?.integration?.reload !== true && root.read(dispatch) === "",
                    "On reviews the existing hub but cannot upgrade publish-only by itself");
                root.v1Policy = JSON.stringify(root.savedPlugin().integration);
                settingsControl.setText("hold-hook"); root.click("Confirm"); root.step++; break;
            case 13:
                if (!root.plugin.reloadId || root.read(settingsStarted) !== "hold-hook") return;
                win.openPage("theme_hooks"); root.step++; break;
            case 14:
                const hook = win.loadedPage?.hooks?.find(h => h.id === "i3");
                if (!hook) return;
                root.check(!hook.builtin && hook.executable && hook.path === Services.Paths.configDir + "/hooks/theme.d/10-i3.sh"
                    && Services.Settings.themeHooksDisabled.includes("i3")
                    && JSON.stringify(root.savedPlugin().integration) === root.v1Policy,
                    "the real Settings writer is held with a reviewed, disabled custom i3 hook and the original v1 grant on disk");
                win.loadedPage.setEnabled("i3", true);
                settingsControl.setText("go"); root.step++; break;
            case 15:
                const updated = JSON.parse(root.read(settings));
                const snapshot = root.read(afterHeldWrite);
                if (updated.theme?.hooksDisabled?.includes("i3") || !snapshot) return;
                const heldPolicy = JSON.parse(snapshot).plugins?.i3Settings?.integration;
                const savedPolicy = updated.plugins?.i3Settings?.integration;
                root.check(JSON.stringify(heldPolicy) === root.v1Policy && JSON.stringify(savedPolicy) === root.v1Policy
                    && !root.plugin.reloadId && JSON.stringify(root.plugin.policy) === root.v1Policy,
                    "re-enabling the competing hook cancels the held grant without changing v1, even transiently: " + JSON.stringify(heldPolicy));
                if (root.failures) {
                    console.warn("RESULT: automatic publication FAILED"); stop(); break;
                }
                win.loadedPage.setEnabled("i3", false); win.openPage("plugins"); root.step++; break;
            case 16:
                if (!JSON.parse(root.read(settings)).theme?.hooksDisabled?.includes("i3") || !root.named(win.loadedPage, "i3SettingsReview")) return;
                root.click("Review"); root.step++; break;
            case 17:
                if (!root.plugin.reviewPlan) return;
                root.click("Confirm"); root.step++; break;
            case 18:
                if (!root.plugin.policySaved || root.savedPlugin()?.integration?.reload !== true) return;
                root.check(root.savedPlugin().integration.approval.id === "a".repeat(32) && root.read(dispatch) === ""
                    && root.count() === root.attemptsBefore + 1, "explicit upgrade preserves v1 publish ID without catch-up");
                root.attemptsBefore = root.count();
                publishControl.setText("hold"); reloadControl.setText("go"); picker.open(); root.apply("nord"); root.step++; break;
            case 19:
                if (root.count() !== root.attemptsBefore + 1) return;
                Services.Theme.apply("gruvbox"); root.step++; break;
            case 20:
                if (!root.plugin.pendingCommit) return;
                publishControl.setText("go"); root.step++; break;
            case 21:
                if (root.count() !== root.attemptsBefore + 2 || root.worker.running || root.plugin.activeCommit) return;
                root.check(root.read(dispatch).split("\n").length === 1 && JSON.parse(root.read(dispatch)).bg === "#282828"
                    && root.outcome().message.includes("verified in the reloaded"),
                    "only newest changed publication reloads, with verified acknowledgement");
                root.check(root.read(jobs).split("\n").every(job => job === "auto-publish"),
                    "each Apply that reaches i3 starts one worker, with no separate reload worker");
                root.savedBefore = root.read(saved);
                publishControl.setText("noop"); root.apply("dracula"); root.step++; break;
            case 22:
                if (root.count() !== root.attemptsBefore + 3 || root.worker.running) return;
                root.check(root.read(dispatch) === root.savedBefore && root.outcome().message.includes("Nothing was written or reloaded"),
                    "unchanged publication does not send another reload");
                publishControl.setText("go"); reloadControl.setText("hold"); root.apply("nord"); root.step++; break;
            case 23:
                const reloadChecks = root.read(finalGraph).split("\n").filter(Boolean);
                if (!root.worker.running || !reloadChecks.length
                        || JSON.parse(reloadChecks[reloadChecks.length - 1]).bg !== "#2e3440") return;
                root.publishedBeforeCancel = root.read(saved);
                settingsControl.setText("hold"); root.click("Toggle");
                root.check(root.savedPlugin()?.enabled !== false && root.savedPlugin()?.integration?.reload === true
                    && !root.plugin.enabled && root.read(dispatch) === root.savedBefore,
                    "Off closes the live gate during final graph verification while the saved grant still allows reload");
                win.openPage("about"); root.step++; break;
            case 24:
                if (win.pageId !== "about" || root.named(win.loadedPage, "i3SettingsToggle")
                        || root.read(settingsStarted) !== "hold") return;
                root.check(root.worker.running, "Plugins unloads while the reload worker is held");
                reloadControl.setText("go"); root.step++; break;
            case 25:
                if (root.worker.running || root.plugin.activeCommit) return;
                const dispatches = root.read(dispatch).split("\n").filter(Boolean).length - 1;
                root.check(dispatches === 0 && root.read(dispatch) === root.savedBefore && root.outcome().kind === "error"
                    && root.savedPlugin()?.enabled !== false && root.savedPlugin()?.integration?.reload === true
                    && root.outcome().message.includes("Live reload permission was withdrawn or unavailable; no reload sent."),
                    "final reload permission refused with the old saved grant; fixture dispatches for this Apply: " + dispatches);
                root.check(JSON.parse(root.publishedBeforeCancel).bg === "#2e3440" && root.read(saved) === root.publishedBeforeCancel
                    && root.outcome().recovery === recovery.path && root.read(recovery) === root.savedBefore,
                    "Off leaves completed publication and the recovery copy intact");
                settingsControl.setText("go"); win.openPage("i3_integration"); root.step++; break;
            case 26:
                if (root.savedPlugin()?.enabled !== false || !root.named(win.loadedPage, "i3SettingsToggle")) return;
                root.check(root.savedPlugin().integration.reload === true && !root.plugin.enabled, "durable Off preserves both grants");
                const field = root.named(win.loadedPage, "i3IntegrationRecovery");
                root.check(field && !field.visible && root.named(win.loadedPage, "i3SettingsStatus").text.includes("permission was withdrawn"),
                    "recovery is collapsed by default but the actual error is visible");
                root.named(win.loadedPage, "i3SettingsDetails").keyActivate();
                root.check(win.pageId === "plugins" && field?.visible && field.text === recovery.path
                    && field.readOnly && field.selectByMouse && root.read(recovery) === root.savedBefore,
                    "old route reopens Plugins with the exact selectable path and unchanged retained bytes");
                root.attemptsBefore = root.count();
                root.click("Toggle"); root.step++; break;
            case 27:
                if (!Services.Settings.savedI3Enabled || root.worker.running || root.plugin.reviewRequested) return;
                root.check(root.savedPlugin().integration.reloadApproval.id === "c".repeat(32) && !root.plugin.reviewPlan
                    && root.count() === root.attemptsBefore && root.read(dispatch) === root.savedBefore,
                    "explicit On reuses valid full approval without catch-up, a new grant, or a new confirmation");
                const retained = root.named(win.loadedPage, "i3IntegrationRecovery");
                root.check(retained?.visible && retained.text === recovery.path && root.read(recovery) === root.savedBefore
                    && root.outcome().message.includes("Live reload permission was withdrawn"),
                    "re-enabling leaves the latest write outcome and recovery visible");
                root.check(!root.named(win.loadedPage, "i3SettingsReview").visible,
                    "a live reload refusal with valid consent does not suggest reapproving");
                root.named(win.loadedPage, "i3SettingsDetails").keyActivate();
                publishControl.setText("contended"); Services.Theme.apply("dracula"); root.step++; break;
            case 28:
                if (root.count() !== root.attemptsBefore + 1 || root.worker.running) return;
                root.check(root.named(win.loadedPage, "i3SettingsStatus").text.includes("write is in progress")
                    && !root.named(win.loadedPage, "i3SettingsReview").visible && root.read(saved) === root.publishedBeforeCancel,
                    "a write conflict shows the real error without suggesting Review or changing colours");
                publishControl.setText("rolled-back"); Services.Theme.apply("gruvbox"); root.step++; break;
            case 29:
                if (root.count() !== root.attemptsBefore + 2 || root.worker.running) return;
                const details = root.named(win.loadedPage, "i3SettingsDetails");
                const failedField = root.named(win.loadedPage, "i3IntegrationRecovery");
                const failedStatus = root.named(win.loadedPage, "i3SettingsStatus");
                root.check(failedStatus.text === "Publication refused and the displaced entry restored: fixture sync failed."
                    && failedStatus.kind === "error" && root.read(saved) === root.publishedBeforeCancel
                    && root.read(dispatch) === root.savedBefore, "publication rollback shows the short error without changing colours or reloading");
                root.check(details.visible && !failedField.visible, "publication rollback offers collapsed Details");
                details.keyActivate();
                root.check(failedField.visible && failedField.text === failedRecovery.path
                    && failedField.readOnly && failedField.selectByMouse && root.read(failedRecovery) === root.read(attempts).split("\n").pop(),
                    "Details shows the exact selectable recovery path for the failed publication");
                publishControl.setText("stale-pin"); Services.Theme.apply("dracula"); root.step++; break;
            case 30:
                if (root.count() !== root.attemptsBefore + 3 || root.worker.running) return;
                root.check(root.named(win.loadedPage, "i3SettingsStatus").text.includes("The pinned settings path does not match the linked root."),
                    "real worker rejects the old pin after retargeting the folded Settings directory");
                root.check(root.named(win.loadedPage, "i3SettingsReview").visible && root.read(saved) === root.publishedBeforeCancel
                    && root.read(dispatch) === root.savedBefore && root.savedPlugin().integration.reloadApproval.id === "c".repeat(32),
                    "a stale pin offers Review without writing colours, dispatching reload, or changing the grant");
                console.warn(root.failures ? "RESULT: automatic publication FAILED" : "RESULT: all " + root.checks + " assertions passed");
                stop(); break;
            }
        }
    }
}
