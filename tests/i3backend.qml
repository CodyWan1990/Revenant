//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Io
import "services/wm" as Backends

/// Regression test for the i3 IPC reducer in services/wm/I3Backend.qml: get_workspaces
/// mapping, get_tree window walk (tiling + floating), MRU order, and the
/// immediate focus/title updates from subscribe events.
///
/// Run with scripts/dev/run-qs-tests.sh, which stages this as the shell.qml of a
/// throwaway config. It feeds canned i3 JSON to its own inactive I3Backend's
/// `internal.*` (inactive: once the backend honours `active`, it runs no i3-msg).
///
/// Then a second, live backend runs against tests/bin/i3-msg's fake i3
/// ($HOME/i3-fake/): the event stream exits, the backend resubscribes with a
/// growing delay, querying nothing until a resubscribe works (then once), and a
/// fast off/on/off/on switch still ends ready.
ShellRoot {
    id: shell
    property int failures: 0
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }

    Backends.I3Backend { id: backend; active: false }
    Backends.I3Backend { id: live; active: false }

    readonly property string fakeDir: Quickshell.env("HOME") + "/i3-fake"
    /// Subscribes and queries the fake i3-msg has seen (read by `counter`).
    property int subscribes: 0
    property int queries: 0
    property int queriesWhileFailing: -1
    property int step: 0
    property int ticks: 0
    property int mark: 0
    property int markTick: 0

    Process {
        id: fakeSetup
        // Two subscribes fail at once (dead socket), the third stays.
        command: ["sh", "-c", "mkdir -p \"$1\" && echo 2 > \"$1/exits\"", "sh", shell.fakeDir]
        onExited: code => { shell.check(code === 0, "fake i3 set up"); live.active = true; poll.start(); }  // qmllint disable signal-handler-parameters
    }
    Process {
        id: counter
        command: ["sh", "-c", "for f in subscribes queries; do cat \"$1/$f\" 2>/dev/null | wc -l; done", "sh", shell.fakeDir]
        stdout: StdioCollector {
            onStreamFinished: {
                const n = text.split("\n");
                shell.subscribes = parseInt(n[0]) || 0;
                shell.queries = parseInt(n[1]) || 0;
            }
        }
    }
    Timer {
        id: poll
        interval: 100
        repeat: true
        onTriggered: {
            if (!counter.running) counter.running = true;
            if (++shell.ticks > 300) { shell.check(false, "timed out at live step " + shell.step); shell.finish(); return; }
            shell.advance();
        }
    }

    function finish() {
        poll.stop();
        live.active = false;
        console.warn(failures === 0 ? "RESULT: all i3-reducer tests passed"
                                    : "RESULT: " + failures + " i3-reducer test(s) FAILED");
    }

    function advance() {
        const L = live.internal;
        switch (step) {
        case 0:
            // The first subscribe failed; the next is 1 s away. Give the
            // activation's queries 0.5 s to be counted.
            if (!L.streamFailing) return;
            markTick = ticks;
            break;
        case 1:
            if (ticks - markTick < 5) return;
            check(L.streamFailing && !L.stream.running, "a failed subscribe marks the stream failing");
            queriesWhileFailing = queries;
            break;
        case 2:
            // 2 failed subscribes (1 s, then 2 s apart), the 3rd holds.
            if (subscribes < 3 || !live.ready || !L.stream.running || L.streamFailing) return;
            check(true, "after the stream exits twice the backend resubscribes and is ready");
            markTick = ticks;
            break;
        case 3:
            if (ticks - markTick < 5) return;
            check(queries - queriesWhileFailing === 3,
                  "no queries while failing, one refresh (3) once it works: " + (queries - queriesWhileFailing));
            break;
        case 4:
            // The ack of the held subscribe resets the backoff.
            if (L.restartDelay !== L.minRestartDelay) return;
            check(true, "a working stream resets the restart delay to " + L.minRestartDelay + " ms");
            mark = subscribes;
            markTick = ticks;
            live.active = false; live.active = true; live.active = false; live.active = true;
            break;
        case 5:
            if (subscribes <= mark || !live.ready || !L.stream.running) return;
            check(subscribes === mark + 1 || subscribes === mark + 2,
                  "a fast off/on/off/on switch resubscribes (" + (subscribes - mark) + " new subscribe(s))");
            check(live.ready, "…and ends ready");
            check(ticks - markTick < 9, "…at once, not after a restart delay (" + (ticks - markTick) * 100 + " ms)");
            markTick = ticks;
            break;
        case 6:
            if (ticks - markTick < 4 || L.treeProc.busy || L.refreshTimer.running) return;
            mark = queries;
            markTick = ticks;
            L.applyTree(tree(101));
            L.handleEvent({ change: "title", container: { id: 101, name: "Terminal – build" } });
            break;
        case 7:
            if (ticks - markTick < 4) return;
            check(queries === mark && live.windows[0]?.title === "Terminal – build",
                  "a title event updates the live backend without launching refresh subprocesses");
            finish();
            return;
        }
        step++;
    }

    function ws(name) { return backend.workspaces.find(w => w.name === name) ?? null; }
    function winIds() { return backend.windows.map(w => w.id).join(","); }

    function leaf(id, title, cls, focused) {
        return { id: id, type: "con", name: title, window: 1000 + id, focused: focused === true,
                 window_properties: { class: cls }, nodes: [], floating_nodes: [] };
    }
    function tree(focusedId) {
        return { id: 1, type: "root", window: null, nodes: [
            { id: 2, type: "output", name: "DP-1", window: null, nodes: [
                { id: 10, type: "workspace", name: "1", window: null,
                  nodes: [ leaf(101, "kitty", "kitty", focusedId === 101),
                           leaf(102, "Brave", "Brave-browser", focusedId === 102) ],
                  floating_nodes: [
                      { id: 50, type: "floating_con", window: null, nodes: [
                          leaf(103, "pavucontrol", "pavucontrol", focusedId === 103) ] } ] }
            ] }
        ] };
    }

    Component.onCompleted: {
        let I = backend;
        let H = I.internal;

        console.warn("— workspace mapping");
        H.applyWorkspaces([
            { id: 10, num: 1, name: "1", output: "DP-1", visible: true,  focused: true,  urgent: false },
            { id: 11, num: 2, name: "2", output: "DP-1", visible: false, focused: false, urgent: true },
            { id: 12, num: 3, name: "3", output: "HDMI-A-1", visible: true, focused: false, urgent: false },
            { id: 13, num: -1, name: "music", output: "DP-1", visible: false, focused: false, urgent: false }
        ]);
        check(I.workspaces.length === 4, "all workspaces published");
        check(ws("1").isFocused && ws("1").isActive, "focused + visible map to isFocused / isActive");
        check(ws("3").isActive && !ws("3").isFocused, "visible on another output is active, not focused");
        check(ws("2").isUrgent === true, "urgent maps to isUrgent");
        check(ws("2").isOccupied === true, "existing workspaces are always occupied");
        check(ws("2").idx === 2, "num becomes idx");
        check(ws("music").idx >= 1000, "a named-only workspace (num -1) sorts after the numbered ones");
        check(ws("3").output === "HDMI-A-1", "output is the RandR name the bar filters on");

        let before = I.workspaces;
        H.applyWorkspaces([
            { id: 10, num: 1, name: "1", output: "DP-1", visible: true,  focused: true,  urgent: false },
            { id: 11, num: 2, name: "2", output: "DP-1", visible: false, focused: false, urgent: true },
            { id: 12, num: 3, name: "3", output: "HDMI-A-1", visible: true, focused: false, urgent: false },
            { id: 13, num: -1, name: "music", output: "DP-1", visible: false, focused: false, urgent: false }
        ]);
        check(I.workspaces === before, "an identical reply does not reassign (no Repeater rebuild)");

        console.warn("— tree walk");
        H.applyTree(tree(101));
        check(I.windows.length === 3, "tiling and floating windows are both found");
        check(I.windows[0].id === 101, "the focused window is first");
        check(I.focusedWindowTitle === "kitty", "focused title resolved from the tree");
        check(I.windows.find(w => w.id === 103).appId === "pavucontrol", "WM_CLASS becomes appId");
        check(I.windows.find(w => w.id === 101).workspaceId === 10
              && I.windows.find(w => w.id === 103).workspaceId === 10,
              "tiling and floating windows carry their workspace id (running-apps scope)");
        H.handleEvent({ change: "title", container: { id: 103, name: "Mixer", window_properties: { class: "pavucontrol" } } });
        check(I.windows.find(w => w.id === 103)?.title === "Mixer" && I.focusedWindowTitle === "kitty" && !H.refreshTimer.running,
              "a known background title updates the list without querying i3");
        H.handleEvent({ change: "title", container: { id: 999, name: "Unknown" } });
        check(H.refreshTimer.running, "an unknown window title still requests a full refresh");

        console.warn("— MRU");
        H.handleEvent({ change: "focus", container: { id: 102, name: "Brave" } });
        check(I.focusedWindowTitle === "Brave", "a focus event updates the title immediately");
        H.applyTree(tree(102));
        check(winIds().startsWith("102,101"), "MRU: newest focus first, previous second");
        H.handleEvent({ change: "title", container: { id: 102, name: "Brave — docs" } });
        check(I.focusedWindowTitle === "Brave — docs", "a title event on the focused window updates the title");
        H.handleEvent({ change: "title", container: { id: 101, name: "vim" } });
        check(I.focusedWindowTitle === "Brave — docs", "a title event on another window leaves it alone");

        console.warn("— close");
        let closed = tree(102);
        closed.nodes[0].nodes[0].nodes = [ leaf(102, "Brave", "Brave-browser", true) ];
        H.applyTree(closed);
        check(winIds() === "102,103", "a closed window leaves the MRU stack");

        console.warn("— outputs");
        H.applyOutputs([{ name: "xroot-0", active: false, primary: false },
                        { name: "DP-1", active: true, primary: true },
                        { name: "DP-2", active: true, primary: false }]);
        check(I.primaryOutput === "DP-1", "the active primary output is found");
        H.applyOutputs([{ name: "DP-2", active: true, primary: false }]);
        check(I.primaryOutput === "", "no primary → empty (every bar then uses the main layout)");

        H.handleEvent({ success: true });
        check(true, "the subscribe ack is ignored without throwing");

        console.warn("— resizeFloating");
        check(H.resizeCommand("revenant", 600.4, 400) === "[title=\"^revenant$\"] resize set 600 px 400 px, move position center",
              "a plain title goes in as is, sizes rounded");
        check(H.resizeCommand("a.b (c)*", 1, 1).startsWith("[title=\"^a\\\\.b \\\\(c\\\\)\\\\*$\"]"),
              "regex metacharacters are escaped, the escapes doubled for i3's quoting");
        check(H.resizeCommand("say \"hi\"", 1, 1).startsWith("[title=\"^say \\\"hi\\\"$\"]"),
              "a double quote is escaped for i3's quoting");
        check(new RegExp("^" + H.regexLiteral("x[1]+$y") + "$").test("x[1]+$y"),
              "an escaped title matches itself as a regex");

        console.warn("— inactive");
        check(!H.stream.running && !backend.ready, "an inactive backend runs no event stream and is not ready");

        console.warn("— restart backoff");
        check(H.minRestartDelay === 1000 && H.maxRestartDelay === 30000, "the restart delay runs from 1 s to 30 s");
        check(H.backoff(1000) === 2000 && H.backoff(16000) === 30000 && H.backoff(30000) === 30000,
              "each failed restart doubles the delay, capped at 30 s");

        console.warn("— live stream (fake i3)");
        fakeSetup.running = true;
    }
}
