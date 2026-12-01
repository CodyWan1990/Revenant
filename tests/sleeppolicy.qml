import QtQuick
import Quickshell
import Quickshell.Io
import "services" as Services
import "services/power" as Power
import "panels/settings/pages" as Pages

/// Test the real Settings page and JSON worker, with worker host access disabled.
ShellRoot {
    id: root
    property int step: 0
    property int ticks: 0
    property int failures: 0
    property int revision: -1
    property var originalDpms

    FloatingWindow {
        implicitWidth: 900
        implicitHeight: 800
        visible: true
        Pages.ScreenPowerPage { id: page }
    }
    FileView {
        id: config
        path: Services.Paths.settingsPath
        blockLoading: true
        atomicWrites: true
        printErrors: false
    }

    function named(node, name) {
        for (const child of node.children ?? []) {
            if (child.objectName === name) return child;
            const found = named(child, name);
            if (found) return found;
        }
        return null;
    }
    function check(ok, message) {
        if (ok) console.warn("  ok: " + message);
        else { console.warn("FAIL: " + message); failures++; }
    }
    function advance() {
        const ac = named(page.contentItem, "acSleepChoice");
        const battery = named(page.contentItem, "batterySleepChoice");
        const status = Power.SleepPolicy.status;
        if (step === 0) {
            if (!ac || !battery) throw Error("AC and battery suspend settings are missing");
            if (!Services.Settings.ready || !Services.Session.ready || !status) return false;
            const onlyOverrides = [ac, battery].every(choice => choice.count === 2
                && choice.textAt(0) === "System default" && choice.textAt(1) === "Never");
            check(onlyOverrides, "both sources offer only System default and Never, with no custom delay");
            if (!onlyOverrides) throw Error("unexpected idle choices");
            check(ac.currentValue === "default" && battery.currentValue === "default",
                "legacy/no-key defaults leave both sources under system control");
            check(ac.visible && !battery.visible, "desktop shows AC but not Battery controls");
            check(!status.active && !status.idleHeld && !status.lidHeld,
                "page read-only discovery reaches the real worker, which refuses all host access in tests");
            check(!named(page.contentItem, "lidChoice").visible, "unproven lid is hidden");
            originalDpms = Services.Session.values.DPMS;
            revision = status.revision;
            ac.keyAdjust(1);
            page.pageShown = false;
        } else if (step === 1) {
            if (!status || status.revision <= revision || Services.Settings.internal.saving) return false;
            config.reload();
            const saved = JSON.parse(config.text() || "{}");
            if (saved.power?.idleAcMinutes !== 0) return false;
            check(ac.currentValue === "never" && battery.currentValue === "default" && saved.power?.idleBatteryMinutes === -1,
                "AC Never saves independently and keeps the worker running after the page closes");
            check(Services.Session.values.DPMS === originalDpms, "system suspend does not edit monitor DPMS");

            page.pageShown = true;
            revision = status.revision;
            config.setText(JSON.stringify({ power: { idleAcMinutes: 23, idleBatteryMinutes: 0 } }));
        } else if (step === 2) {
            if (Services.Settings.idleAcMinutes !== 23 || Services.Settings.idleBatteryMinutes !== 0
                    || !status || status.revision <= revision) return false;
            check(ac.currentValue === "default" && battery.currentValue === "never",
                "reload applies Battery Never independently and treats a stale AC delay as System default");
            revision = status.revision;
            config.setText(JSON.stringify({ power: { idleAcMinutes: 60, idleBatteryMinutes: 2.5 } }));
        } else if (step === 3) {
            if (Services.Settings.idleBatteryMinutes !== 2.5 || !status || status.revision <= revision) return false;
            check(ac.currentValue === "default" && battery.currentValue === "default" && !Power.SleepPolicy.optedIn,
                "unsupported values do not opt into sleep overrides");
            config.setText("{}");
        } else if (step === 4) {
            if (Services.Settings.idleAcMinutes !== -1 || Services.Settings.idleBatteryMinutes !== -1) return false;
            check(!status?.idleHeld && !status?.lidHeld && Services.Session.values.DPMS === originalDpms,
                "deleting power settings leaves both policies at default without touching DPMS");
            page.pageShown = false;
        } else {
            if (status || Power.SleepPolicy.worker.running || Power.SleepPolicy.started) return false;
            check(!Power.SleepPolicy.wanted, "page close stops the worker when all settings are default");
            console.warn(failures ? "RESULT: sleep policy FAILED" : "RESULT: all sleep policy tests passed");
            poll.stop();
            return false;
        }
        return true;
    }
    Timer {
        id: poll
        interval: 100
        running: true
        repeat: true
        onTriggered: {
            try {
                if (++root.ticks > 150) throw Error("stuck at step " + root.step);
                if (root.advance()) root.step++;
            } catch (err) { console.warn("RESULT: sleep policy FAILED — " + err); stop(); }
        }
    }
}
