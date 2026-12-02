//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Io
import "panels" as Panels
import "services" as Services

// Drive the production Loader without importing the pages into the test.
ShellRoot {
    id: root
    Panels.SettingsWindow { id: win; closeOnFocusLoss: false; pageId: "about" }
    FileView { id: log; path: Quickshell.env("HOME") + "/nmcli.log"; blockLoading: true; blockAllReads: true }

    readonly property var page: win.loadedPage
    property var mounted: null
    property int failures: 0
    property int step: 0
    property int reopenDeadlineTick: 0
    function check(condition, what) {
        if (condition) console.warn("  ok: " + what);
        else { console.warn("FAIL: " + what); failures++; }
    }
    function counts() {
        log.reload();
        log.waitForJob();
        const lines = log.text().split("\n");
        return [lines.filter(line => line.endsWith("device show")).length,
                lines.filter(line => line.endsWith("connection show")).length];
    }
    function checkCounts(expected, what) {
        const actual = counts().join();
        check(actual === expected, what + " (details,saved: " + actual + ")");
    }
    function checkHolds(expected, what) {
        const actual = Services.Wifi.holds.join();
        check(actual === expected, what + " (" + actual + ")");
    }

    function advance() {
        switch (step) {
        case 0:
            Services.SettingsTabs.remember("network", "saved", true);
            win.pageId = "network";
            break;
        case 1:
            check(page && !page.pageShown && !win.visible, "hidden switch mounts Network without showing it");
            checkCounts("0,0", "hidden construction starts no details or saved scan");
            checkHolds("", "hidden construction never holds Wi-Fi scanning, even transiently");
            mounted = page;
            win.openPage("network_details");
            break;
        case 2:
            if (page.devices.length === 0 || page.busy) return;
            check(page === mounted && page.pageShown && page.shownSection === "details", "opening the mounted page follows its deep link");
            checkCounts("1,1", "showing starts one details and one expanded saved scan");
            checkHolds("true", "showing acquires exactly one hold");
            page.showAll = true;
            win.close();
            break;
        case 3:
            if (win.visible) return;
            check(page === mounted && !page.pageShown && !page.showAll, "closing leaves Network mounted and hides addresses");
            checkHolds("true,false", "closing releases its hold exactly once");
            checkCounts("1,1", "closing starts no scans");
            page.shownSection = "";
            win.openPage("network_details");
            reopenDeadlineTick = poll.ticks + 20;  // before the five-second periodic scan
            break;
        case 4:
            if ((page.busy || counts()[0] < 2) && poll.ticks < reopenDeadlineTick) return;
            check(page === mounted && page.pageShown && page.shownSection === "details", "reopening follows the same deep link again");
            checkCounts("2,2", "reopening resumes both scans once");
            checkHolds("true,false,true", "reopening reacquires one hold");
            mounted = null;
            win.pageId = "about";
            break;
        case 5:
            checkHolds("true,false,true,false", "unloading a shown Network page releases once");
            win.openPage("network_details");
            break;
        case 6:
            if (page.devices.length === 0 || page.busy) return;
            check(page.pageShown && page.shownSection === "details", "switching while open loads a shown page and follows its deep link");
            checkCounts("3,3", "a visible load starts each scan only once");
            checkHolds("true,false,true,false,true", "a visible load takes exactly one hold");
            win.close();
            win.pageId = "about";
            break;
        case 7:
            checkHolds("true,false,true,false,true,false", "unloading after close does not release twice");
            checkCounts("3,3", "no extra scans after close and unload");
            finish();
            return;
        }
        step++;
    }
    function finish() {
        poll.stop();
        console.warn(failures === 0 ? "RESULT: all Settings lifecycle tests passed"
                                    : "RESULT: Settings lifecycle tests FAILED");
    }
    Timer {
        id: poll
        interval: 150
        running: true
        repeat: true
        property int ticks: 0
        onTriggered: {
            try {
                if (++ticks > 50) {
                    root.check(false, "timed out at step " + root.step);
                    root.finish();
                } else root.advance();
            } catch (error) {
                root.check(false, String(error));
                root.finish();
            }
        }
    }
}