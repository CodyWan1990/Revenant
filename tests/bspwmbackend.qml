import QtQuick
import Quickshell
import Quickshell.Io
import "services" as Services
import "widgets" as Widgets

ShellRoot {
    id: root
    readonly property string fixture: Quickshell.env("HOME") + "/bspwm-fake/"
    property int step: 0
    property int failures: 0
    property int moves: 0
    property var initialList: null
    property var initialIcons: null

    function check(ok, message) {
        console.warn((ok ? "  ok: " : "FAIL: ") + message);
        if (!ok) failures++;
    }

    function finish() {
        poll.stop();
        console.warn(failures ? "RESULT: BSPWM tests FAILED" : "RESULT: all BSPWM tests passed");
    }

    Connections {
        target: Services.Wm
        function onFocusMoved() { root.moves++; }
    }

    Item {
        readonly property string screenName: "DP-0"
        readonly property int fontSize: 12
        Widgets.Workspaces {
            id: right
            bar: parent
            instance: ({ vacantMode: "hide" })
        }
        Widgets.RunningApps { id: runningApps; bar: parent }
        Widgets.WindowTitle { id: title; bar: parent }
    }
    Item {
        readonly property string screenName: "DP-1"
        readonly property int fontSize: 12
        Widgets.Workspaces { id: left; bar: parent }
    }

    FileView {
        id: state
        path: root.fixture + "state.json"
        blockAllReads: true
    }
    FileView {
        id: commands
        path: root.fixture + "commands"
        blockAllReads: true
        printErrors: false
    }
    Process {
        id: publish
        function report(snapshot) {
            command = ["sh", "-c", "printf '%s\\n' \"$1\" > \"$HOME/bspwm-fake/state.json\" && printf 'WMupdate\\n' >> \"$HOME/bspwm-fake/events\"",
                "sh", JSON.stringify(snapshot)];
            running = true;
        }
        function updateTitles(titles) {
            command = ["sh", "-c", "printf '%s\\n' \"$1\" >> \"$HOME/bspwm-fake/titles\"",
                "sh", JSON.stringify(titles)];
            running = true;
        }
    }

    Timer {
        id: poll
        interval: 100
        repeat: true
        running: true
        property int ticks: 0
        onTriggered: {
            if (++ticks > 100) {
                root.check(false, "timed out at step " + root.step + "; commands: " + JSON.stringify(commands.text()));
                root.finish();
                return;
            }
            const wm = Services.Wm;
            switch (root.step) {
            case 0: {
                if (wm.backend !== "bspwm" || !wm.ready || wm.focusedWindowTitle !== "Terminal") return;
                root.check(wm.has("workspaces") && wm.has("windows") && wm.has("focusWindow") && !wm.has("i3Config"),
                           "auto selects BSPWM and exposes desktop and window support");
                root.check(wm.primaryOutput === "DP-0" && wm.workspaces.length === 5,
                           "the snapshot provides workspaces and the primary output");
                root.check(right.wsList.map(w => w.name).join(",") === "1,3"
                           && right.wsList[0].isFocused && right.wsList[1].isUrgent && right.wsList[1].isOccupied,
                           "the right bar shows the focused and occupied urgent workspaces");
                root.check(left.wsList.length === 1 && left.wsList[0].isActive && !left.wsList[0].isFocused,
                           "the other output keeps its own visible workspace");
                root.check(new Set(wm.workspaces.map(w => w.idx)).size === wm.workspaces.length,
                           "numeric, named and duplicate labels have unique click targets");
                root.check(wm.windows.map(w => w.appId).join(",") === "kitty,firefox,thunar",
                           "window classes and instances are in focus history order, excluding hidden clients");
                root.check(runningApps.apps.length === 1 && runningApps.apps[0].id === 1024 && runningApps.focusedId === 1024
                           && title.visible, "app scope, focus decoration, and window title use the BSPWM snapshot");
                right.cycleWorkspace(1);
                wm.focusWindow(1026);
                wm.focusWindow(1027);
                break;
            }
            case 1: {
                commands.reload();
                const sent = commands.text().trim().split("\n").sort();
                if (sent.length < 2) return;
                root.check(sent.join(",") === "desktop 0x103 -f,node 0x402 -f",
                           "scrolling and app focus send the BSPWM desktop and window IDs");
                const next = JSON.parse(state.text());
                next.focusedMonitorId = 512;
                next.monitors[1].focusedDesktopId = 259;
                publish.report(next);
                break;
            }
            case 2:
                if (!left.wsList[0]?.isFocused || publish.running) return;
                root.check(right.wsList.some(w => w.name === "3" && w.isActive && !w.isFocused),
                           "a report updates both bars after desktop and monitor focus change");
                root.check(wm.focusedWindowId === null && !title.visible && runningApps.focusedId === -1
                           && runningApps.apps.length === 2, "an empty focused desktop clears the title and app highlight");
                root.check(root.moves === 1, "one focus change notifies the shell");
                root.initialList = wm.workspaces;
                state.reload();
                publish.report(JSON.parse(state.text()));
                break;
            case 3:
                if (publish.running || wm.bspwm.internal.debounce.running || wm.bspwm.internal.snapshot.busy) return;
                root.check(wm.workspaces === root.initialList, "a repeated report leaves the delegate model in place");
                const next = JSON.parse(state.text());
                next.focusedMonitorId = 256;
                publish.report(next);
                break;
            case 4:
                if (wm.focusedWindowTitle !== "Browser" || publish.running) return;
                root.initialList = wm.workspaces;
                root.initialIcons = runningApps.iconRows;
                publish.updateTitles({ 1024: "Terminal", 1025: "Browser – new tab", 1026: "Files" });
                break;
            case 5:
                if (wm.focusedWindowTitle !== "Browser – new tab") return;
                root.check(wm.workspaces === root.initialList && title.visible && runningApps.apps[0].title === "Browser – new tab",
                           "an X11 title change refreshes both widgets without a BSPWM report");
                root.check(runningApps.iconRows === root.initialIcons,
                           "a title change keeps the existing running-app icon delegates");
                Services.Settings.wmBackend = "none";
                break;
            case 6:
                root.check(!wm.bspwm.internal.reports.running && !wm.bspwm.internal.titleWatch.running
                           && !right.visible && !runningApps.visible && !title.visible,
                           "leaving BSPWM stops both subscriptions and hides its widgets");
                root.finish();
                return;
            }
            root.step++;
        }
    }
}
