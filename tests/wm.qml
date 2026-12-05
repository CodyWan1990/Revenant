//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Io
import "services" as Services
import "services/wm" as Backends
import "widgets" as Widgets

/// services/Wm.qml: the backend contract every backend fills in, the
/// forwarding, backend selection (detection rules and a live switch of
/// Settings.wmBackend, unknown ids) and the Settings sidebar's and the bar
/// widget catalog's feature filtering; no
/// backend before Settings has loaded; the none backend's logout (through
/// tests/bin/loginctl and notify-send, which only log); the `i3
/// --get-socketpath` probe's retries.
///
/// Run with scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: root
    property int failures: 0
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }

    readonly property var featureKeys: ["workspaces", "windows", "focusWindow", "resizeFloating",
        "i3Config", "keybindList"]
    function allFeatures(f, value) { return featureKeys.every(k => f[k] === value); }
    function sameKeys(f) { return Object.keys(f).sort().join(",") === featureKeys.slice().sort().join(","); }

    Backends.NoneBackend { id: none; active: false }

    // The WM widgets hide (no width, so the bar drops their gap) without the feature.
    Item {
        Widgets.Workspaces { id: workspacesWidget }
        Widgets.RunningApps { id: runningAppsWidget }
        Widgets.KeybindsButton { id: keybindsWidget }
    }
    readonly property var wmWidgetTypes: ["workspaces", "runningApps", "keybindsButton"]
    function offered(type) { return Services.WidgetCatalog.types.includes(type); }
    function hidden(w) { return !w.visible && w.implicitWidth === 0; }

    readonly property string home: Quickshell.env("HOME")
    /// A backend went active while Settings was still loading.
    property bool activeBeforeSettings: false
    Connections {
        target: Services.Wm.i3
        function onActiveChanged() { if (!Services.Settings.ready) root.activeBeforeSettings = true; }
    }
    Connections {
        target: Services.Wm.none
        function onActiveChanged() { if (!Services.Settings.ready) root.activeBeforeSettings = true; }
    }
    Connections {
        target: Services.Wm.bspwm
        function onActiveChanged() { if (!Services.Settings.ready) root.activeBeforeSettings = true; }
    }

    /// sh -c `script` (in $HOME); its stdout lands in `shOut`.
    property string shOut: ""
    function sh(script) { shOut = ""; shProc.run(["sh", "-c", "cd \"$HOME\" && " + script]); }
    Process {
        id: shProc
        function run(argv) { command = argv; running = true; }
        stdout: StdioCollector { onStreamFinished: root.shOut = text }
    }
    function lines(text) { return text.split("\n").filter(l => l !== ""); }
    property int mark: 0

    // The live switch needs Settings loaded (a value set before would be
    // overwritten by the read), so that part waits for Settings.ready.
    property int step: 0
    property int ticks: 0
    Timer {
        id: poll
        interval: 50
        repeat: true
        onTriggered: { root.ticks++; root.advance(); }
    }

    function noSeparatorRuns(rows) {
        if (rows.length === 0) return true;
        if (rows[0].kind === "separator" || rows[rows.length - 1].kind === "separator") return false;
        return rows.every((r, i) => i === 0 || !(r.kind === "separator" && rows[i - 1].kind === "separator"));
    }
    function hasPage(id) { return Services.SettingsTabs.rows.some(r => r.kind === "page" && r.id === id); }

    function finish() {
        poll.stop();
        Services.Settings.wmBackend = "none";   // stop the i3 stream
        console.warn(failures === 0 ? "RESULT: all wm tests passed"
                                    : "RESULT: " + failures + " wm test(s) FAILED");
    }

    function advance() {
        const W = Services.Wm, T = Services.SettingsTabs;
        try {
            switch (step) {
            case 0:
                if (!Services.Settings.ready) return;
                check(!activeBeforeSettings, "no backend went active before Settings was ready");
                console.warn("— live switch to none");
                Services.Settings.wmBackend = "none";
                check(W.backend === "none" && W.impl === W.none, "Settings.wmBackend \"none\" selects the none backend");
                check(!W.i3.active && W.none.active, "the i3 backend is inactive, the none one active");
                check(allFeatures(W.features, false) && !W.has("i3Config"), "Wm.features are the none backend's");
                check(W.ready, "the none backend is ready at once");
                break;
            case 1:
                check(!W.i3.internal.stream.running, "the inactive i3 backend's event stream is stopped");
                check(hidden(workspacesWidget) && hidden(runningAppsWidget) && hidden(keybindsWidget),
                      "none backend: Workspaces, RunningApps and Keybinds are hidden, zero width");
                check(wmWidgetTypes.every(t => !offered(t)), "none backend: the bar editor doesn't offer them");
                check(offered("clock") && Services.WidgetCatalog.has("workspaces"),
                      "…but offers the rest, and still knows the type (a placed one loads)");
                console.warn("— none backend: logout");
                W.quit();
                break;
            case 2:
                if (shProc.running) return;
                if (lines(shOut).length < 1) { sh("cat loginctl.log 2>/dev/null"); return; }
                check(shOut.trim() === "terminate-session " + (Quickshell.env("XDG_SESSION_ID") || "auto"),
                      "quit() ends this session only: loginctl " + shOut.trim());
                sh("echo 1 > loginctl.exit");
                break;
            case 3:
                if (shProc.running) return;
                W.quit();
                break;
            case 4:
                if (shProc.running) return;
                if (lines(shOut).length < 1) { sh("cat notify-send.log 2>/dev/null"); return; }
                check(/could not end the session/i.test(shOut), "a failed logout is notified: " + shOut.trim());
                sh("cat loginctl.log");
                break;
            case 5:
                if (shProc.running) return;
                check(lines(shOut).length === 2 && lines(shOut).every(l => l.startsWith("terminate-session ")),
                      "…with no fallback (no terminate-user): " + JSON.stringify(lines(shOut)));
                console.warn("— sidebar without i3Config");
                check(!hasPage("keybinds") && !hasPage("i3_options"), "Keybinds and Windows & gaps are hidden");
                check(!T.rows.some(r => r.kind === "category" && r.id === "wm"), "the empty Window manager category is gone");
                check(noSeparatorRuns(T.rows), "no separator first, last or next to another");
                check(T.pageById("keybinds") === null, "pageById of a hidden page is null (SettingsWindow shows the first page)");
                check(T.pages.length > 0 && hasPage("about"), "the other pages stay");
                check(W.focusedScreen === (Quickshell.screens.find(s => s.name === W.primaryOutput)
                      ?? Quickshell.screens[0] ?? null), "none backend: focusedScreen is the primary, else the first screen");
                Services.Settings.wmBackend = "i3";
                break;
            case 6:
                console.warn("— live switch to i3");
                check(W.backend === "i3" && W.i3.active && !W.none.active, "Settings.wmBackend \"i3\" selects i3, even if i3 isn't running");
                check(hasPage("keybinds") && hasPage("i3_options")
                      && T.rows.some(r => r.kind === "category" && r.id === "wm"), "the i3 pages and their category come back");
                check(noSeparatorRuns(T.rows), "separators still sane");
                check(workspacesWidget.visible && runningAppsWidget.visible && keybindsWidget.visible,
                      "i3 backend: the WM widgets show again");
                check(wmWidgetTypes.every(t => offered(t)), "i3 backend: the bar editor offers them again");
                check(T.rows.filter(r => r.kind === "separator").length
                      === T.structure.filter(e => e.separator).length, "with every feature, every separator is kept");
                Services.Settings.wmBackend = "auto";
                break;
            case 7:
                // A real probe still running (headless, auto's i3 probe fails
                // and retries) would spend retries of the fake one below.
                if (W.internal.wmProbe.busy) return;
                check(W.backend === W.internal.detect(W.internal.signals), "\"auto\" follows detection");
                Services.Settings.wmBackend = "bogus";
                check(W.backend === W.internal.detect(W.internal.signals) && W.impl === W.backends[W.backend],
                      "an unknown wm.backend is treated as auto: " + W.backend);
                console.warn("— i3 probe retries (I3SOCK unset)");
                check(JSON.stringify(W.internal.probeDelays) === "[1000,3000,10000]", "the probe retries after 1 s, 3 s and 10 s");
                // Off, then back to auto, so the fake probe starts a fresh
                // round whether or not the real one found i3 (it does only
                // with an X display): its retry count and timer are reset.
                Services.Settings.wmBackend = "none";
                W.internal.probeDelays = [100, 200, 300];
                W.internal.probeCommand = ["sh", "-c", "echo fail >> \"$HOME/probe.log\"; exit 1"];
                W.internal.i3Answered = false;
                W.internal.i3Sock = "";
                Services.Settings.wmBackend = "auto";
                shOut = "";
                mark = ticks;
                break;
            case 8:
                // 4 tries within ~0.6 s; wait 1.5 s to see that none follows.
                if (ticks - mark < 30) return;
                if (shProc.running) return;
                if (shOut === "") { sh("cat probe.log 2>/dev/null; echo end"); return; }
                check(lines(shOut).length === 5, "a failing probe runs 4 times, then stops: " + (lines(shOut).length - 1));
                check(W.backend === "none", "…and auto stays on none");
                W.internal.probeCommand = ["sh", "-c", "echo ok >> \"$HOME/probe.log\"; exit 0"];
                Services.Settings.wmBackend = "none";
                Services.Settings.wmBackend = "auto";
                mark = ticks;
                break;
            case 9:
                if (W.backend !== "i3" && ticks - mark < 40) return;
                check(W.internal.i3Answered && W.backend === "i3", "switching back to auto probes again and finds i3");
                finish();
                return;
            }
            step++;
        } catch (e) {
            check(false, "threw: " + e);
            finish();
        }
    }

    Component.onCompleted: {
        try {
            const W = Services.Wm;

            console.warn("— before Settings is ready");
            if (Services.Settings.ready) console.warn("  (Settings was ready at start: not exercised)");
            else check(W.backend === "" && !W.ready && !W.i3.active && !W.none.active,
                       "no backend is chosen or active until Settings has loaded");

            console.warn("— contract");
            check(["i3", "bspwm", "none", ""].includes(W.backend), "backend is a known id (or \"\" before Settings)");
            check(sameKeys(W.i3.features) && allFeatures(W.i3.features, true), "i3 backend: every feature, all on");
            check(sameKeys(none.features) && allFeatures(none.features, false), "none backend: every feature, all off");
            check(sameKeys(W.features), "Wm.features carries exactly the contract keys");
            check(W.has("") && W.has(undefined), "no requirement counts as available");
            check(none.workspaces.length === 0 && none.windows.length === 0, "none backend lists nothing");
            check(none.focusedScreen === (Quickshell.screens[0] ?? null), "none backend: focusedScreen falls back to a screen");

            console.warn("— forwarding");
            check(Object.keys(W.backends).sort().join(",") === "bspwm,i3,none"
                  && W.backends.i3 === W.i3 && W.backends.bspwm === W.bspwm && W.backends.none === W.none,
                  "backends maps each id to its instance");
            check(W.impl === (W.backends[W.backend] ?? W.none), "impl is the selected backend");
            check(W.i3.keybindScript === "i3/keybinds.py" && none.keybindScript === ""
                  && W.keybindScript === W.impl.keybindScript, "keybindScript: i3's lister, none has none, Wm forwards it");
            check(W.i3.active === (W.backend === "i3") && W.none.active === (W.backend === "none")
                  && W.bspwm.active === (W.backend === "bspwm"),
                  "only the selected backend is active");
            check(Services.I3.workspaces === W.workspaces, "deprecated Services.I3 forwards to Wm");

            console.warn("— settings sidebar");
            const tabs = Services.SettingsTabs.structure.find(e => e.id === "wm").children;
            check(tabs.length === (W.has("i3Config") || W.backend === "bspwm" ? 2 : 0),
                  "the sidebar exposes editors for the selected backend");

            console.warn("— selection");
            const R = W.internal.resolve;
            check(R("auto", { i3: true }) === "i3", "auto with an i3 signal -> i3");
            check(R("auto", { bspwm: true }) === "bspwm", "auto with a BSPWM signal -> bspwm");
            check(R("auto", { i3: false }) === "none", "auto without one -> none");
            check(R("i3", { i3: false }) === "i3" && R("none", { i3: true }) === "none", "an explicit backend wins over detection");
            check(R("bogus", { i3: true }) === "i3" && R("", { i3: false }) === "none"
                  && R("constructor", { i3: false }) === "none", "an unknown value counts as auto");
            check(W.internal.signals.i3 === (W.internal.i3Sock !== "" || W.internal.i3Answered),
                  "the i3 signal is I3SOCK, else the i3 --get-socketpath probe");

            console.warn("— none backend's primary output");
            const P = none.internal.parsePrimary;
            check(P("Monitors: 2\n 0: +*DP-0 3440/797x1440/333+2560+0  DP-0\n 1: +DP-1 2560/597x1440/336+0+0  DP-1\n") === "DP-0",
                  "xrandr --listmonitors: the * output");
            check(P("Monitors: 1\n 0: +HDMI-1 1920/510x1080/290+0+0  HDMI-1\n") === "", "no primary -> empty");
            check(P("") === "", "no output -> empty");
        } catch (e) {
            check(false, "threw: " + e);
        }
        poll.start();
    }
}
