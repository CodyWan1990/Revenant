import QtQuick
import Quickshell
import "lib" as Lib
import "panels/settings/pages" as Pages
import "services" as Services

/// Regression test for Settings → Bluetooth, Monitors and Keyboard with the
/// fakes in tests/bin (canned xrandr, logging xset; Bluetooth is only read,
/// never switched or scanned): Monitors counts unapplied changes, labels
/// rates as "165 Hz" (whole Hz on the map tiles), walks monitors with
/// Left/Right on the map, and offers "at every login" whenever nothing is
/// pending. Failed Apply and rollback use the real 15-second deadline.
/// Keyboard's Reset goes back to session.py's defaults.
/// Run with scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: root
    property int failures: 0
    property int recoveryFailures: 0
    property bool rollbackReleased: false
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }
    function named(item, name) {
        let out = item.objectName === name ? [item] : [];
        for (const child of item.children ?? []) out = out.concat(named(child, name));
        return out;
    }
    function button(item, text) {
        if (item.keyActivate && item.text === text) return item;
        for (const child of item.children ?? []) {
            const found = button(child, text);
            if (found) return found;
        }
        return null;
    }

    FloatingWindow {
        implicitWidth: 900; implicitHeight: 900
        Pages.MonitorsPage { id: monitors; width: 440; height: 900 }
        Pages.KeyboardPage { id: keyboard; x: 450; width: 440; height: 450 }
        // pageShown false: no Bluetooth discovery hold.
        Pages.BluetoothPage { id: bluetooth; x: 450; y: 450; width: 440; height: 450; pageShown: false }
    }

    Connections {
        target: monitors
        function onMessageChanged() {
            if (monitors.message.includes("fixture rollback refused")) root.recoveryFailures++;
        }
    }
    Lib.QueuedProcess {
        id: releaseRollback
        onFinished: code => {
            root.check(code === 0, "the rollback fixture was released");
            root.rollbackReleased = true;
        }
    }

    property int step: 0
    function advance() {
        switch (step) {
        case 0: {
            if (monitors.draft.length === 0 || !Services.Session.ready) return false;
            check(monitors.draft.map(o => o.name).join() === "DP-0,DP-1", "the canned layout is read");
            check(monitors.rateLabel("165.00") === "165 Hz" && monitors.rateLabel("59.94") === "59.94 Hz", "rates read as Hz without .00");
            check(monitors.tileRateLabel("164.96") === "165 Hz" && monitors.tileRateLabel("59.94") === "60 Hz",
                  "map tiles round rates to whole Hz");
            check(monitors.modeLabel("3440x1440") === "3440 × 1440", "resolutions read with ×");
            check(!monitors.dirty && monitors.changeCount === 0, "nothing to apply at first");
            check(monitors.canSaveForLogin, "at every login is offered when nothing is pending");
            monitors.outputName = "DP-0";
            monitors.update({ rate: "144.00" });
            check(monitors.dirty && monitors.changeCount === 1, "one rate change is one change");
            check(!monitors.canSaveForLogin, "but not while changes are unapplied");
            monitors.deadline = Date.now() + 60000;
            monitors.draft = monitors.saved;
            check(!monitors.canSaveForLogin, "nor while a countdown runs");
            monitors.deadline = 0;
            monitors.update({ rate: "144.00" });
            monitors.draft = monitors.draft.map(o => Object.assign({}, o, { primary: o.name === "DP-1" }));
            check(monitors.changeCount === 2, "moving Main counts once (" + monitors.changeCount + ")");
            monitors.draft = monitors.saved;
            check(monitors.walkOrder.map(o => o.name).join() === "DP-1,DP-0", "the map walks monitors left to right");
            monitors.pickNext(-1);
            check(monitors.outputName === "DP-1", "Left on the map picks the monitor to the left");

            check(Services.Session.values.KEY_REPEAT_DELAY === 200, "key repeat starts at its default");
            Services.Session.set("KEY_REPEAT_DELAY", 450);
            Services.Session.set("KEY_REPEAT_RATE", 20);
            check(!keyboard.atDefaults && named(keyboard, "resetButton")[0].enabled, "Reset is offered after a change");
            named(keyboard, "resetButton")[0].keyActivate();
            check(Services.Session.values.KEY_REPEAT_DELAY === 200 && Services.Session.values.KEY_REPEAT_RATE === 35,
                  "Reset sets 0.20 s and 35/s");
            check(keyboard.atDefaults && !named(keyboard, "resetButton")[0].enabled, "and then has nothing to do");

            check(bluetooth.myDevices.every(d => d.paired || d.connected)
                  && bluetooth.nearbyDevices.every(d => !d.paired && !d.connected),
                  "Bluetooth splits my devices from new ones");
            break;
        }
        case 1:
            if (Services.Session.script.running || Object.keys(Services.Session.pending).length) return false;
            check(Services.Session.values.KEY_REPEAT_DELAY === 200 && Services.Session.values.KEY_REPEAT_RATE === 35,
                  "the reset is what session.py saved");
            monitors.deadline = Date.now() + 60000;
            monitors.run("revert");
            break;
        case 2:
            if (!monitors.message) return false;
            check(!monitors.awaitingConfirmation && monitors.messageKind === "warn"
                  && monitors.message.includes("No layout is waiting"),
                  "a stale revert reports the current layout, not a successful rollback");
            monitors.outputName = "DP-0";
            monitors.update({ rate: "144.00" });  // the fake fails the post-apply query
            monitors.run("apply");
            break;
        case 3: {
            if (!monitors.message) return false;
            check(monitors.messageKind === "error" && monitors.message.includes("RandR readback failed"),
                  "a failed Apply readback reports the actual error");
            const restore = button(monitors, "Revert now");
            check(monitors.awaitingConfirmation && restore?.visible && restore.enabled,
                  "failed Apply readback shows an immediate recovery button");
            check(!button(monitors, "Yes, keep it")?.enabled && !monitors.canSaveForLogin,
                  "an unverified layout cannot be kept or saved");
            break;
        }
        case 4:
            if (monitors.awaitingConfirmation && Date.now() < monitors.deadline + 3000) return false;
            check(!monitors.awaitingConfirmation && monitors.messageKind === "ok"
                  && !monitors.message.includes("RandR readback failed"),
                  "the stale failed-Apply banner clears at the deadline without a click");
            if (monitors.awaitingConfirmation) return finish();
            monitors.outputName = "DP-0";
            monitors.update({ rate: "60.00" });
            monitors.run("apply");
            break;
        case 5:
            if (!monitors.message) return false;
            monitors.run("read");  // the same helper read a newly opened page makes
            break;
        case 6:
            if (!button(monitors, "Revert now")?.enabled) return false;
            check(monitors.awaitingConfirmation && monitors.rollbackOnly && !monitors.message
                  && !button(monitors, "Yes, keep it")?.enabled,
                  "reading before expiry restores the rollback-only banner without the local Apply error");
            break;
        case 7:
            if (!monitors.message || Date.now() < monitors.deadline + 1500) return false;
            check(monitors.awaitingConfirmation && recoveryFailures === 1 && monitors.messageKind === "error",
                  "one deadline reconciliation reports failed rollback without spinning");
            check(button(monitors, "Retry rollback")?.enabled && !button(monitors, "Yes, keep it")?.enabled,
                  "failed automatic rollback leaves manual Retry but not Keep enabled");
            releaseRollback.run(["rm", "-f", Quickshell.env("HOME") + "/xrandr-fail-rollback"]);
            break;
        case 8: {
            if (!rollbackReleased) return false;
            const retry = button(monitors, "Retry rollback");
            if (!retry?.enabled) return finish();
            retry.keyActivate();
            break;
        }
        case 9:
            if (!monitors.message) return false;
            check(!monitors.awaitingConfirmation && monitors.messageKind === "ok",
                  "manual Retry clears the transaction after recovery succeeds");
            return finish();
        }
        step++;
        return true;
    }

    function finish() {
        console.warn(failures === 0 ? "RESULT: all device-page tests passed"
                                    : "RESULT: " + failures + " device-page test(s) FAILED");
        poll.stop();
        return true;
    }

    Timer {
        id: poll
        interval: 150
        repeat: true
        running: true
        property int ticks: 0
        onTriggered: {
            if (++ticks > 280) { console.warn("RESULT: device-page tests FAILED — timed out at step " + root.step); stop(); return; }
            try { root.advance(); }
            catch (error) { console.warn("RESULT: device-page tests FAILED with " + error); stop(); }
        }
    }
}
