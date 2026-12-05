//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Io
import "services" as Services
import "panels" as Panels

/// Regression test for services/Settings.qml reloading settings.json: a key
/// deleted from the file goes back to its compiled default (it used to keep
/// the old value, and the next save wrote that back). A key the file never
/// had is left alone, and a default that follows another setting
/// (shellRadius ← barRadius) gets its binding back.
/// Run with scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: root
    property int failures: 0
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }
    readonly property var s: Services.Settings
    function load(obj) { s.internal.loadFromText(JSON.stringify(obj)); }

    function run() {
        const home = Quickshell.env("HOME");

        console.warn("— a deleted key goes back to its default");
        load({ osd: { timeoutMs: 4000 }, screenshots: { askName: true, nameFormat: "x_%H",
            directory: "/tmp/shots" } });
        check(s.osdTimeoutMs === 4000 && s.screenshotAskName && s.screenshotNameFormat === "x_%H",
              "values load");
        load({ osd: { timeoutMs: 4000 } });
        check(s.screenshotAskName === false, "bool back to default");
        check(s.screenshotNameFormat === "Screenshot_%Y-%m-%d_%H-%M-%S", "string back to default");
        check(s.screenshotDir === home + "/Pictures/Screenshots", "env-derived default restored");
        check(s.osdTimeoutMs === 4000, "keys still present are untouched");

        console.warn("— only keys the file had are reset");
        s.osdMic = false;   // set in memory, never in the file
        load({ osd: { timeoutMs: 4000 } });
        check(s.osdMic === false, "a key absent from both loads keeps its value");

        console.warn("— arrays and maps restore as fresh copies");
        load({ launcher: { recentApps: ["a", "b"] } });
        check(s.launcherRecentApps.length === 2, "array loads");
        load({});
        check(Array.isArray(s.launcherRecentApps) && s.launcherRecentApps.length === 0, "array back to []");
        s.launcherRecentApps.push("leak");
        load({ launcher: { recentApps: ["c"] } });
        load({});
        check(s.launcherRecentApps.length === 0, "mutating the restored array doesn't touch the default");

        console.warn("— a bound default is bound again");
        load({ bar: { radius: 0 }, appearance: { radius: 3 } });
        check(s.shellRadius === 3, "stored shellRadius wins over the binding");
        load({ bar: { radius: 0 } });
        check(s.shellRadius === 12, "deleted: back to the default (barRadius 0 → 12)");
        load({ bar: { radius: 7 } });
        check(s.shellRadius === 7, "and follows barRadius again");
        s.barRadius = 0;
    }

    Panels.SettingsWindow {
        id: win
        closeOnFocusLoss: false
        onVisibleChanged: {
            if (!visible && root.step === 2)
                root.check(root.readDisk() === root.seed, "Settings unmaps before its debounced write");
        }
    }
    function askNameToggle(item) {
        if (!item) return null;
        if (item.label === "Ask for a name each time") return item;
        for (const child of item.children ?? []) {
            const found = askNameToggle(child);
            if (found) return found;
        }
        return null;
    }

    FileView {
        id: peer
        path: Services.Paths.settingsPath
        blockWrites: true
        printErrors: false
        onSaveFailed: error => root.finish("fixture write failed: " + FileViewError.toString(error))
    }
    function readDisk() {
        peer.reload();
        peer.waitForJob();
        return peer.text();
    }
    function finish(error) {
        poll.stop();
        if (error) check(false, String(error));
        console.warn(failures === 0 ? "RESULT: all settings-reload tests passed"
                                    : "RESULT: " + failures + " settings-reload test(s) FAILED");
    }

    property int step: 0
    property string original: ""
    readonly property string seed: "{}"
    readonly property string external: '{"osd":{"timeoutMs":4321}}'
    // Wait for a real disk change, then replace it in the same watcher callback.
    FileView {
        path: root.step >= 3 ? Services.Paths.settingsPath : ""
        watchChanges: true
        preload: false
        onFileChanged: {
            if (root.step !== 6) return;
            const raw = root.readDisk();
            const disk = JSON.parse(raw);
            if (disk.bar?.radius !== 11) return;
            root.check(raw === root.attempted, "same-payload retry really wrote the attempted bytes");
            root.step = 7;
            peer.setText(root.external);
        }
    }
    Process {
        id: permissions
        command: ["chmod", root.step === 4 ? "500" : "700", Services.Paths.configDir]
        onExited: code => {
            if (code !== 0) { root.finish("fixture chmod failed"); return; }
            if (root.step === 4) {
                root.s.barRadius = 11;
                root.s.internal.saveTimer.stop();
                root.s.internal.saveToFile();
                root.attempted = root.s.internal.toJson();
                failureCheck.start();
            } else {
                peer.setText(root.failedConflict);
            }
        }
    }
    Timer {
        id: failureCheck
        interval: 30
        repeat: true
        onTriggered: {
            if (root.s.internal.pendingText || root.s.internal.reading || root.s.internal.reloadRequested) return;
            stop();
            root.check(root.readDisk() === root.original, "failed atomic write leaves original bytes intact");
            root.check(root.s.barRadius === 11 && root.s.osdTimeoutMs === 4051,
                       "failed save does not reload stale bytes over the in-memory choice");
            root.check(!root.s.internal.inFile.barRadius && root.s.internal.inFile.osdTimeoutMs,
                       "failed save did not change last-persisted keys");
            root.step = 5;
            permissions.running = true;
        }
    }
    Timer {
        id: retryDeadline
        interval: 800
        onTriggered: {
            if (root.step !== 6) return;
            root.check(false, "identical retry never reached disk");
            root.step = 7;
            peer.setText(root.external);
        }
    }

    Connections {
        target: Services.Settings
        function onOsdTimeoutMsChanged() {
            if (root.step === 8 || root.step === 10)
                root.check(false, "readback rolled back the newer in-memory choice");
        }
    }

    Connections {
        target: root.s.internal.writer
        function onExited(code) {
            if (code !== 0) return;
            if (root.step === 8) {
                const disk = JSON.parse(root.readDisk());
                if (disk.osd.timeoutMs !== 6101) return;
                disk.osd.timeoutMs = 4322;
                disk.general.fontSize = 23;
                peer.setText(JSON.stringify(disk));
                return;
            }
            if (root.step !== 9) return;
            root.check(JSON.parse(root.readDisk()).osd.timeoutMs === 6201, "first debounced save reached disk");
            peer.setText('{"osd":{"timeoutMs":4321},"bar":{"radius":19}}');
            root.s.osdTimeoutMs = 6202;
            root.check(root.s.internal.saveTimer.running, "newer edit is waiting for the real debounce");
            root.step = 10;
        }
    }

    function advance() {
        switch (step) {
        case 0:
            if (!s.ready) return;
            // Start with a watched file, even if the config directory did not
            // yet exist when the singleton installed its first watcher.
            peer.setText(seed);
            s.internal.fileView.reload();
            run();
            // Let the normal 500 ms debounce fire after the window closes.
            win.openPage("screenshots");
            step++;
            break;
        case 1: {
            const toggle = askNameToggle(win.loadedPage);
            if (!toggle) return;
            check(win.isOpen && win.visible, "Settings window opened");
            toggle.keyActivate();
            check(s.screenshotAskName && toggle.checked, "the Settings toggle applies the edit in memory");
            win.close();
            check(!win.isOpen && readDisk() === seed, "closing Settings does not synchronously flush a pending edit");
            step++;
            break;
        }
        case 2: {
            const raw = readDisk();
            // Let even the old post-save guard expire, so this isolates bookkeeping.
            if (!raw || raw === seed || ++firstSaveTicks < 6) return;
            const disk = JSON.parse(raw);
            check(!win.visible && disk.screenshots.askName === true, "debounced edit reaches disk after Settings closes");
            check(!("radius" in disk.bar), "default legacy radius is omitted from the emitted JSON");
            s.barRadius = 9;
            s.internal.saveTimer.stop();
            step++;
            peer.setText('{"osd":{"timeoutMs":4051}}');
            break;
        }
        case 3:
            if (s.osdTimeoutMs !== 4051) return;
            check(!s.screenshotAskName && !askNameToggle(win.loadedPage).checked,
                  "external deletion resets a genuinely saved key and its Settings toggle");
            check(s.barRadius === 9, "external deletion does not reset an omitted legacy key edited only in memory");
            s.barRadius = 0;
            s.internal.saveTimer.stop();
            original = readDisk();
            step++;
            permissions.running = true;
            break;
        case 5:
            if (s.internal.diskText !== failedConflict) return;
            check(s.barRadius === 11, "external conflict does not roll back a failed local edit");
            check(s.internal.toJson() === attempted, "retry submits identical bytes after failure");
            step++;
            s.internal.saveToFile();
            retryDeadline.start();
            break;
        case 7:
            if (s.osdTimeoutMs !== 4321 && ++externalTicks < 20) return;
            if (s.internal.reading || s.internal.reloadRequested) return;
            check(readDisk() === external, "immediate external atomic replacement reached disk");
            check(s.osdTimeoutMs === 4321 && s.barRadius === 0,
                  "immediate external replacement is adopted and resets the saved legacy radius");
            // Both requests happen before the first write can report completion.
            s.osdTimeoutMs = 6101;
            s.internal.saveTimer.stop();
            s.internal.saveToFile();
            s.osdTimeoutMs = 6102;
            s.internal.saveTimer.stop();
            s.internal.saveToFile();
            step++;
            break;
        case 8: {
            const disk = JSON.parse(readDisk());
            if (s.internal.pendingText || disk.osd?.timeoutMs !== 6102) return;
            check(s.osdTimeoutMs === 6102, "overlapping saves persist the newer choice without rolling back memory");
            check(s.fontSize === 23 && disk.general.fontSize === 23, "queued save keeps the unrelated change made during the first write's completion");
            step++;
            s.osdTimeoutMs = 6201;
            break;
        }
        case 10: {
            if (s.barRadius !== 19) return;
            check(s.internal.saveTimer.running, "unrelated external radius loads before the debounce fires");
            check(s.osdTimeoutMs === 6202, "external readback preserves the debouncing choice (memory: " + s.osdTimeoutMs + ")");
            step++;
            break;
        }
        case 11: {
            if (s.internal.saveTimer.running || s.internal.pendingText) return;
            const disk = JSON.parse(readDisk());
            check(disk.osd.timeoutMs === 6202 && disk.bar.radius === 19,
                  "debounce persists the newer choice and external radius (disk: " + disk.osd.timeoutMs + ", " + disk.bar.radius + ")");
            check(s.osdTimeoutMs === 6202 && s.barRadius === 19, "memory agrees with the merged save");
            step++;
            s.barRadius = 0;
            break;
        }
        case 12: {
            if (s.internal.saveTimer.running || s.internal.pendingText || s.internal.reading || s.internal.reloadRequested) return;
            const disk = JSON.parse(readDisk());
            check(disk.bar?.radius === undefined && !s.internal.inFile.barRadius,
                  "saving the legacy default omits it without marking it present");
            step++;
            peer.setText(lastExternal);
            break;
        }
        case 13: {
            if (s.internal.diskText !== lastExternal) return;
            check(s.barRadius === 27, "external legacy radius applies after the local clear was committed");
            check(s.osdTimeoutMs === JSON.parse(s.internal.defaults.osdTimeoutMs),
                  "external deletion resets the timeout after its matching local commit");
            check(!s.internal.saveTimer.running && !s.internal.pendingText && readDisk() === lastExternal,
                  "readback does not schedule a write or change the external bytes");
            const outside = JSON.parse(lastExternal);
            outside.general = { fontSize: 29 };
            peer.setText(JSON.stringify(outside));
            s.osdTimeoutMs = 6400;
            s.internal.saveTimer.stop();
            s.internal.saveToFile();
            step++;
            break;
        }
        case 14: {
            if (s.internal.pendingText || s.internal.reading || s.internal.reloadRequested) return;
            const disk = JSON.parse(readDisk());
            if (disk.osd?.timeoutMs !== 6400) return;
            check(disk.general?.fontSize === 29 && s.fontSize === 29,
                  "an external edit arriving before publication survives the queued Settings save");
            finish();
            break;
        }
        }
    }
    property string attempted: ""
    readonly property string failedConflict: '{"osd":{"timeoutMs":4051},"bar":{"radius":6}}'
    readonly property string lastExternal: '{"bar":{"radius":27}}'
    property int firstSaveTicks: 0
    property int externalTicks: 0
    Timer {
        id: poll
        interval: 50
        repeat: true
        running: true
        property int ticks: 0
        onTriggered: {
            if (++ticks > 135) { root.finish("timed out at step " + root.step); return; }
            try { root.advance(); }
            catch (error) { root.finish(error); }
        }
    }
}
