//@ pragma UseQApplication
import QtQuick
import Quickshell
import "lib" as Lib
import "panels" as Panels
import "services" as Services

/// Open through the real Settings window; tests/bin/xinput owns all input writes.
ShellRoot {
    id: root
    Panels.SettingsWindow { id: win; closeOnFocusLoss: false }
    Lib.QueuedProcess {
        id: fixture
        onFinished: (code, argv) => root.check(code === 0, "fixture: " + argv[0])
    }

    readonly property string home: Services.Paths.home
    readonly property string marker: home + "/pending"
    readonly property var page: win.loadedPage
    property int failures: 0
    property int step: 0
    property int ticks: 0

    function check(condition, what) {
        if (condition) console.warn("  ok: " + what);
        else { console.warn("FAIL: " + what); failures++; }
        return condition;
    }
    function finish() {
        poll.stop();
        console.warn(failures === 0 ? "RESULT: all touchpad tests passed" : "RESULT: touchpad tests FAILED");
    }
    function find(parent, name) {
        if (parent.objectName === name) return parent;
        for (const item of parent.children ?? []) {
            const hit = find(item, name);
            if (hit) return hit;
        }
        return null;
    }
    function seed(devices, extra) {
        fixture.run(["sh", "-c", 'test "$DISPLAY" = :fixture && printf "%s" "$1" > "$2"', "fixture",
            JSON.stringify(Object.assign({ devices: devices }, extra)), home + "/.touchpad-fixture.json"]);
    }
    function advance() {
        if (fixture.busy) return;
        if (step === 0) {
            const ids = Services.SettingsTabs.pages.map(p => p.id);
            if (!check(ids[ids.indexOf("keyboard") + 1] === "touchpad"
                       && Services.SettingsTabs.pageById("touchpad")?.category === "Devices",
                       "Touchpad is registered beside Keyboard under Devices")) { finish(); return; }
            seed({ "91": ["Fixture Touchpad", { "libinput Tapping Enabled": 0,
                 "libinput Natural Scrolling Enabled": 1 }] }, { delayWrite: marker });
        } else if (step === 1) {
            win.openPage("touchpad");
        } else if (step === 2) {
            const tap = page && find(page, "tapToClick");
            if (!tap?.enabled) return;
            const natural = find(page, "naturalScrolling");
            const dwt = find(page, "disableWhileTyping");
            check(!tap.checked && natural.enabled && natural.checked, "switches show live on/off values");
            check(!dwt.enabled && dwt.description.includes("Not supported"), "unsupported is not a writable switch");
            tap.keyActivate();
            fixture.run(["sh", "-c", 'for n in $(seq 1 100); do test ! -f "$1" || exit 0; sleep .01; done; exit 1', "fixture", marker]);
        } else if (step === 3) {
            const tap = find(page, "tapToClick");
            check(!tap.enabled && !tap.checked, "a pending write is disabled and not optimistic");
            page.setOption("tapToClick", false);
            win.openPage("fonts");
        } else if (step === 4) {
            if (!page || win.pageId !== "fonts" || find(page, "tapToClick")) return;
            win.openPage("touchpad");
        } else if (step === 5) {
            const tap = page && find(page, "tapToClick");
            if (!tap) return;
            check(find(page, "touchpadStatus").text === "Applying change…" && !tap.enabled && !tap.checked,
                  "the new page sees the original write pending after navigation");
            page.setOption("tapToClick", false);
            win.close();
        } else if (step === 6) {
            if (win.visible) return;
            win.openPage("touchpad");
        } else if (step === 7) {
            const tap = find(page, "tapToClick");
            check(win.isOpen && find(page, "touchpadStatus").text === "Applying change…" && !tap.enabled,
                  "reopening the closed Settings window still shows the pending write");
            fixture.run(["python3", "-B", "-c", `
import json
from pathlib import Path
import sys
import time

home = Path.home()
saved_file = Path(sys.argv[1])
Path(sys.argv[2]).touch()
deadline = time.monotonic() + 2
while not saved_file.exists() and time.monotonic() < deadline:
    time.sleep(0.01)

device = "Fixture Touchpad"
prop = "libinput Tapping Enabled"
live = json.loads((home / ".touchpad-fixture.json").read_text())["devices"]["91"]
assert live == [device, {prop: 1, "libinput Natural Scrolling Enabled": 1}], live
saved = json.loads(saved_file.read_text())
assert saved == {device: {"tapToClick": True}}, saved
writes = [json.loads(line) for line in (home / ".touchpad-writes").read_text().splitlines()]
assert writes == [[device, prop, "1"]], writes
`, Services.Paths.configDir + "/touchpad.json", marker + ".release"]);
        } else if (step === 8) {
            const tap = find(page, "tapToClick");
            if (!tap.enabled) return;
            check(tap.checked, "the read-back wins over conflicting requests from both page instances");
            win.close();
            seed({ "93": ["Fixture Touchpad", { "libinput Tapping Enabled": 0 }] }, { failure: "reject" });
        } else if (step === 9) {
            win.openPage("touchpad");
        } else if (step === 10) {
            const tap = page && find(page, "tapToClick");
            if (!tap?.enabled || tap.checked) return;
            check(!find(page, "naturalScrolling").enabled, "reopening reprobes the changed live properties");
            tap.keyActivate();
        } else if (step === 11) {
            const tap = find(page, "tapToClick");
            if (!tap.enabled) return;
            check(!tap.checked && find(page, "touchpadStatus").text.includes("fixture rejected"),
                  "failed edits refresh live state without hiding the failure");
            win.close();
            seed({ "12": ["Fixture Mouse", { "libinput Natural Scrolling Enabled": 1 }] }, {});
        } else if (step === 12) {
            win.openPage("touchpad");
        } else if (step === 13) {
            if (!page || !find(page, "touchpadStatus")?.text.includes("No libinput touchpad")) return;
            check(!find(page, "tapToClick").enabled, "no-touchpad state is clear and read-only");
            finish();
        }
        step++;
    }

    Timer {
        id: poll
        interval: 50
        running: true
        repeat: true
        onTriggered: {
            if (++root.ticks > 200) { root.check(false, "timed out at step " + root.step); root.finish(); }
            else root.advance();
        }
    }
}
