//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Io
import "services" as Services
import "panels" as Panels

ShellRoot {
    id: root
    readonly property var plugin: Services.PluginCatalog.i3Settings
    readonly property bool restarted: Quickshell.env("REVENANT_TEST_I3_RESTART") === "1"
    property int step: 0
    property int failures: 0
    property string before: ""

    Panels.SettingsWindow { id: win; closeOnFocusLoss: false }
    FileView { id: disk; path: Services.Paths.settingsPath; blockAllReads: true; blockWrites: true }
    FileView { id: calls; path: Services.Paths.home + "/reviews"; blockAllReads: true; printErrors: false }
    FileView { id: attempts; path: Services.Paths.home + "/attempts"; blockAllReads: true; printErrors: false }
    FileView { id: checkpoint; path: Services.Paths.home + "/restart-checkpoint"; blockAllReads: true; blockWrites: true; printErrors: false }
    FileView { id: control; path: Services.Paths.home + "/settings-control"; blockWrites: true }
    FileView { id: started; path: Services.Paths.home + "/settings-started"; blockAllReads: true; printErrors: false }
    FileView { id: afterHeldWrite; path: Services.Paths.home + "/disk-after-held-write"; blockAllReads: true; printErrors: false }

    function read(file) { file.reload(); file.waitForJob(); return file.text(); }
    function savedPolicy() { return JSON.parse(read(disk)).plugins?.i3Settings?.integration; }
    function find(item, name) {
        if (item?.objectName === name) return item;
        for (const child of item?.children ?? []) {
            const found = find(child, name);
            if (found) return found;
        }
        return null;
    }
    function click(name) { find(win.loadedPage, "i3Settings" + name).keyActivate(); }
    function check(ok, message) {
        console.warn((ok ? "  ok: " : "FAIL: ") + message);
        if (!ok) failures++;
    }

    Component.onCompleted: win.openPage("i3_integration")

    Timer {
        interval: 80; repeat: true; running: true
        property int ticks: 0
        onTriggered: {
            if (++ticks > 180) {
                console.warn("FAIL: consent flow stalled at step", root.step, root.plugin.status);
                console.warn("RESULT: i3 approval FAILED"); stop(); return;
            }
            if (!Services.Settings.ready || !win.loadedPage) return;
            if (root.restarted) {
                if (ticks < 10 || !root.plugin.available) return;
                const snapshot = JSON.parse(root.read(checkpoint));
                root.check(root.plugin.policySaved && !!root.plugin.reloadId && root.plugin.enabled
                    && root.read(disk) === snapshot.disk && root.read(calls) === snapshot.calls && !root.read(attempts),
                    "new shell instance preserves the exact full grant without review, save, publication or reload");
                console.warn(root.failures ? "RESULT: i3 restart FAILED" : "RESULT: all i3 restart tests passed");
                stop(); return;
            }
            switch (root.step) {
            case 0:
                if (!root.plugin.available) return;
                root.before = root.read(disk);
                root.check(win.pageId === "plugins" && root.plugin.enabled && !root.plugin.publishEnabled
                    && !root.read(calls) && !root.read(attempts), "default-on old route is visibility only; opening it does not call the worker");
                root.click("Review"); root.step++; break;
            case 1:
                if (!root.plugin.reviewPlan) return;
                root.check(root.plugin.reviewPlan.config.endsWith("/i3-fake/config") && root.read(disk) === root.before,
                    "review shows a resolved target without granting or writing anything");
                root.click("Cancel"); root.step++; break;
            case 2:
                root.check(!root.plugin.reviewPlan && root.read(disk) === root.before, "Cancel drops the plan and leaves disk unchanged");
                root.click("Review"); root.step++; break;
            case 3:
                if (!root.plugin.reviewPlan) return;
                win.openPage("about"); root.step++; break;
            case 4:
                root.check(!root.plugin.reviewPlan && root.read(disk) === root.before, "leaving Plugins invalidates the pending plan");
                win.openPage("plugins"); root.step++; break;
            case 5:
                if (!root.find(win.loadedPage, "i3SettingsToggle")) return;
                root.click("Review"); root.step++; break;
            case 6:
                if (!root.plugin.reviewPlan) return;
                disk.setText(root.before + " ");
                root.click("Confirm"); root.step++; break;
            case 7:
                if (root.plugin.integrationWorker.running) return;
                root.check(root.plugin.status.includes("plan changed") && !root.savedPolicy()?.publish,
                    "a stale plan refuses confirmation without approval");
                root.click("Review"); root.step++; break;
            case 8:
                if (!root.plugin.reviewPlan) return;
                control.setText("hold"); root.click("Confirm"); root.step++; break;
            case 9:
                if (!root.plugin.reloadId || root.read(started).trim() !== "hold") return;
                root.check(!root.savedPolicy()?.publish && !root.read(attempts), "confirmed approval is ineligible until actual disk readback");
                disk.setText(root.before + "  ");
                control.setText("go"); root.step++; break;
            case 10:
                if (!Services.Settings.i3IntegrationSaveError) return;
                root.check(!root.savedPolicy()?.publish && root.plugin.status.includes("changed after i3 approval"),
                    "Settings compare-and-save rejects an external edit before commit");
                root.click("Review"); root.step++; break;
            case 11:
                if (!root.plugin.reviewPlan) return;
                control.setText("hold-off"); root.click("Confirm"); root.step++; break;
            case 12:
                if (!root.plugin.reloadId || root.read(started).trim() !== "hold-off") return;
                root.click("Toggle"); control.setText("go"); root.step++; break;
            case 13:
                if (Services.Settings.savedI3Enabled) return;
                const held = root.read(afterHeldWrite);
                root.check(held && !JSON.parse(held).plugins?.i3Settings?.integration?.publish
                    && !root.savedPolicy()?.publish && !root.plugin.enabled,
                    "Off during a held approval save prevents even a transient grant from reaching disk");
                root.click("Toggle"); root.step++; break;
            case 14:
                if (!root.plugin.reviewPlan) return;
                root.click("Confirm"); root.step++; break;
            case 15:
                if (!root.plugin.policySaved || root.savedPolicy()?.reload !== true) return;
                root.check(!root.read(attempts) && !!root.savedPolicy()?.approval?.id,
                    "confirmation saves both grants without a catch-up publication or reload");
                root.before = root.read(disk);
                root.check(!root.find(win.loadedPage, "i3SettingsReview").visible,
                    "valid saved consent does not offer Review");
                root.step++; break;
            case 16:
                if (root.plugin.integrationWorker.running) return;
                root.check(!root.plugin.reviewPlan && root.read(disk) === root.before,
                    "a valid full grant is preserved byte-for-byte, with no confirmation or reload");
                root.click("Toggle"); root.step++; break;
            case 17:
                if (Services.Settings.savedI3Enabled) return;
                root.check(root.savedPolicy()?.reload === true && !root.plugin.enabled && !root.read(attempts),
                    "Off persists and keeps both grant IDs with no attempt");
                Services.Settings.wmBackend = "none";
                root.click("Toggle"); root.step++; break;
            case 18:
                if (!Services.Settings.savedI3Enabled) return;
                root.check(!root.plugin.available && root.plugin.status.includes("active i3") && !root.plugin.reviewPlan,
                    "no i3 capability cannot mint consent");
                Services.Settings.wmBackend = "i3"; root.step++; break;
            case 19:
                if (!root.plugin.available) return;
                root.check(!root.find(win.loadedPage, "i3SettingsReview").visible,
                    "returning to i3 with preserved approval does not offer Review");
                root.step++; break;
            case 20:
                if (root.plugin.integrationWorker.running || JSON.parse(root.read(disk)).wm?.backend !== "i3") return;
                root.check(root.savedPolicy()?.reload === true && !root.plugin.reviewPlan,
                    "re-enabling i3 leaves old grant fields untouched");
                checkpoint.setText(JSON.stringify({ disk: root.read(disk), calls: root.read(calls) }));
                console.warn(root.failures ? "RESULT: i3 approval FAILED" : "RESULT: all i3 approval tests passed");
                stop(); break;
            }
        }
    }
}
