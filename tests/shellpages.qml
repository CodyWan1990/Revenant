//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Io
import "services" as Services
import "panels/settings/pages" as Pages

/// Tests for the Shell pages of Settings (panels/settings/pages/):
/// Screenshots (name preview, Custom pattern… and its codes table),
/// Notifications (Until I close them | Hide by themselves without a magic 0,
/// the test notification, Clear history only with a history), Weather (the
/// line under City), About (facts parsing, system info, short paths),
/// Launcher (the mode pictures as one cursor stop, Forget N recent apps) and
/// Volume popup (options off with the popup, Show preview).
/// The test notification goes to tests/bin/notify-send, which only logs to
/// $HOME; no page here touches the network (Weather's lookup is pure).
/// Run with scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: root
    property int failures: 0
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }

    FloatingWindow {
        implicitWidth: 900
        implicitHeight: 1400
        visible: true
        Loader { id: loader; anchors.fill: parent }
    }

    Component { id: screenshotsPage; Pages.ScreenshotsPage {} }
    Component { id: notificationsPage; Pages.NotificationsPage {} }
    Component { id: weatherPage; Pages.WeatherPage {} }
    Component { id: aboutPage; Pages.AboutPage {} }
    Component { id: launcherPage; Pages.LauncherPage {} }
    Component { id: osdPage; Pages.OsdPage {} }

    // A var: the test reads the pages' members duck-typed.
    readonly property var page: loader.item
    function load(component) { loader.sourceComponent = null; loader.sourceComponent = component; }
    function find(node, pred) {
        for (const kid of node.children ?? []) {
            if (pred(kid)) return kid;
            const hit = find(kid, pred);
            if (hit) return hit;
        }
        return null;
    }
    function named(name) { return find(page.contentItem, i => i.objectName === name); }
    function stopItems() { page.refreshStops(); return page.nav.stops.map(s => s.item); }

    Process {
        id: logReader
        command: ["cat", Quickshell.env("HOME") + "/notify-send.log"]
        stdout: StdioCollector { onStreamFinished: root.notifyLog = this.text }
    }
    property string notifyLog: ""

    property int step: 0
    property var steps: [
        // ─── Screenshots ───
        () => {
            Services.Settings.screenshotNameFormat = "Screenshot_%Y-%m-%d_%H-%M-%S";
            load(screenshotsPage);
        },
        () => {
            const d = new Date(2026, 0, 31, 9, 5, 7);
            check(page.nextName("%Y-%m-%d", d) === "2026-01-31.png", "nextName formats the pattern");
            check(page.nextName("..", d) === "Screenshot_2026-01-31_09-05-07.png",
                  "a pattern with no usable name falls back like the selector (" + page.nextName("..", d) + ")");
            check(named("namePreview").text === page.nextName(Services.Settings.screenshotNameFormat, page.now),
                  "the preview shows the next file name");
            check(!page.custom && !named("patternRow").visible && !named("codesCard").visible,
                  "a preset hides the pattern field and the codes");
            page.pickStyle(page.customLabel);
        },
        () => {
            check(page.custom && named("patternRow").visible && named("codesCard").visible,
                  "Custom pattern… shows the field and the codes table");
            check(Services.Settings.screenshotNameFormat === "Screenshot_%Y-%m-%d_%H-%M-%S",
                  "picking Custom doesn't change the pattern by itself");
            check(named("styleDropdown").currentValue === page.customLabel, "the dropdown says Custom pattern…");
            page.pickStyle(page.presetLabels[1]);
        },
        () => {
            check(!page.custom && Services.Settings.screenshotNameFormat === page.presets[1],
                  "picking an example name sets its pattern");
            Services.Settings.screenshotNameFormat = "Shot %F";
        },
        () => {
            check(page.custom && named("patternRow").visible, "a pattern that isn't a preset opens in Custom");
            check(named("namePreview").text.startsWith("Shot ") && named("namePreview").text.endsWith(".png"),
                  "the preview follows the custom pattern (" + named("namePreview").text + ")");
            Services.Settings.screenshotNameFormat = "Screenshot_%Y-%m-%d_%H-%M-%S";
        },

        // ─── Notifications ───
        () => {
            Services.Settings.autoDismissSeconds = 7;
            Services.NotifManager.dndEnabled = false;
            load(notificationsPage);
        },
        () => {
            check(page.autoHide && named("lifetimeChoice").value === "auto" && named("lifetimeSlider").visible,
                  "7 s reads as Hide by themselves, with the slider");
            page.setAutoHide(false);
        },
        () => {
            check(Services.Settings.autoDismissSeconds === 0 && !named("lifetimeSlider").visible,
                  "Until I close them stores 0 and hides the slider");
            page.setAutoHide(true);
        },
        () => {
            check(Services.Settings.autoDismissSeconds === 7, "Hide by themselves brings back the last time ("
                  + Services.Settings.autoDismissSeconds + ")");
            check(!named("clearHistory").visible, "no Clear history while the bell is empty");
            check(named("dndStatus").text.startsWith("Off"), "the status line says DnD is off");
            Services.NotifManager.dndEnabled = true;
        },
        () => {
            check(named("dndStatus").text.startsWith("On"), "the status line follows DnD");
            Services.NotifManager.dndEnabled = false;
            named("testButton").clicked();
        },
        () => {},
        () => logReader.running = true,
        () => {
            check(root.notifyLog.includes("Test notification") && root.notifyLog.includes("-a"),
                  "Send test notification runs notify-send with the shell's app name");
            check(page.testError === "", "and reports no error");
        },

        // ─── Weather ───
        () => load(weatherPage),
        () => {
            const s = page.lookupStatus;
            check(s("", false, "Set a city in Weather settings.", "", "").kind === "info", "no city: a hint, not an error");
            check(s("Paris", false, "", "", "").kind === "loading", "a city being looked up: loading");
            check(s("Paris", true, "No location matched.", "", "").kind === "error", "a failed lookup: error");
            const found = s("London", true, "", "London", "Ontario, Canada");
            check(found.kind === "ok" && found.text === "Found: London, Ontario, Canada",
                  "a match names the place and region (" + found.text + ")");
        },

        // ─── About ───
        () => load(aboutPage),
        () => {
            const f = page.parseFacts("revision=v1-2-gabc\nquickshell=0.3.0\nos=Debian GNU/Linux 13\njunk\n");
            check(f.checked && f.revision === "v1-2-gabc" && f.quickshell === "0.3.0" && f.os === "Debian GNU/Linux 13",
                  "the facts lines are parsed");
            check(page.parseFacts("revision=\n").revision === "", "an empty revision stays unknown");
            page.facts = f;
            const info = page.systemInfo();
            check(info.includes("v1-2-gabc") && info.includes("Quickshell: 0.3.0") && info.includes("Installed in: "),
                  "system info has the version, Quickshell and paths");
            check(page.tildePath(Quickshell.env("HOME") + "/x") === "~/x" && page.tildePath("/etc") === "/etc",
                  "paths in home are shown with ~");
        },

        // ─── Launcher ───
        () => {
            Services.Settings.launcherRecentApps = [];
            Services.Settings.launcherMode = "full";
            Services.Settings.launcherResultsLayout = "grid";
            load(launcherPage);
        },
        () => {
            check(!named("forgetRecent").visible, "no Forget button without recent apps");
            check(!named("rowHeight").enabled, "line height is off for the full panel's grid");
            const picker = named("modePicker");
            check(stopItems().includes(picker), "the mode pictures are one cursor stop");
            picker.keyAdjust(1);
            check(Services.Settings.launcherMode === "compact", "Right picks Search bar only");
            picker.keyActivate();
            check(Services.Settings.launcherMode === "full", "Enter swaps back to Full panel");
            Services.Settings.launcherRecentApps = ["a.desktop", "b.desktop"];
            Services.Settings.launcherMode = "compact";
        },
        () => {
            const forget = named("forgetRecent");
            check(forget.visible && forget.text === "Forget 2 recent apps", "Forget names the count (" + forget.text + ")");
            check(named("rowHeight").enabled, "line height applies to the search bar");
            forget.arm();
            forget.confirm();
        },
        () => {
            check(Services.Settings.launcherRecentApps.length === 0 && !named("forgetRecent").visible,
                  "confirming forgets them and hides the button");
            Services.Settings.launcherMode = "full";
        },

        // ─── Volume popup ───
        () => {
            Services.Settings.osdEnabled = false;
            // Instantiates the Osd singleton now, so its start-up quiet
            // time is over by the preview (the live shell has it from start).
            Services.Osd.active = false;
            load(osdPage);
        },
        () => {
            check(!named("osdOptions").enabled, "the options are off while the popup is off");
            Services.Settings.osdEnabled = true;
        },
        // Osd stays quiet for 2 s after start-up (startupQuiet).
        () => {}, () => {}, () => {}, () => {}, () => {}, () => {}, () => {},
        () => {
            check(named("osdOptions").enabled, "and on with it");
            named("previewButton").clicked();
            check(Services.Osd.active && Services.Osd.kind === "volume", "Show preview pops the volume popup");
        }
    ]

    Timer {
        interval: 250
        repeat: true
        running: true
        onTriggered: {
            if (root.step >= root.steps.length) {
                stop();
                console.warn(root.failures === 0
                    ? "\nRESULT: all shell page tests passed"
                    : "\nRESULT: " + root.failures + " test(s) FAILED");
                return;
            }
            root.steps[root.step++]();
        }
    }
}
