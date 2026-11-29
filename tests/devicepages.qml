import QtQuick
import Quickshell
import "panels/settings/pages" as Pages
import "services" as Services

/// Regression test for Settings → Bluetooth, Monitors and Keyboard with the
/// fakes in tests/bin (canned xrandr, logging xset; Bluetooth is only read,
/// never switched or scanned): Monitors counts unapplied changes, labels
/// rates as "165 Hz" (whole Hz on the map tiles), walks monitors with
/// Left/Right on the map, and offers "at every login" whenever nothing is
/// pending (no unapplied edits, no countdown); Keyboard's Reset goes back to
/// session.py's defaults. Run with scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: root
    property int failures: 0
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }
    function named(item, name) {
        let out = item.objectName === name ? [item] : [];
        for (const child of item.children ?? []) out = out.concat(named(child, name));
        return out;
    }

    FloatingWindow {
        implicitWidth: 900; implicitHeight: 900
        Pages.MonitorsPage { id: monitors; width: 440; height: 900 }
        Pages.KeyboardPage { id: keyboard; x: 450; width: 440; height: 450 }
        // pageShown false: no Bluetooth discovery hold.
        Pages.BluetoothPage { id: bluetooth; x: 450; y: 450; width: 440; height: 450; pageShown: false }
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
            console.warn(failures === 0 ? "RESULT: all device-page tests passed"
                                        : "RESULT: " + failures + " device-page test(s) FAILED");
            poll.stop();
            return true;
        }
        step++;
        return true;
    }

    Timer {
        id: poll
        interval: 150
        repeat: true
        running: true
        property int ticks: 0
        onTriggered: {
            if (++ticks > 150) { console.warn("RESULT: device-page tests FAILED — timed out at step " + root.step); stop(); return; }
            try { root.advance(); }
            catch (error) { console.warn("RESULT: device-page tests FAILED with " + error); stop(); }
        }
    }
}
