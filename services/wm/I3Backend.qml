import QtQuick
import Quickshell
import Quickshell.Io
import "../../lib" as Lib

/// i3 backend for services/Wm.qml (the contract is WmBackend.qml). Moved
/// from the old services/I3.qml singleton.
///
/// In: a long-lived `i3-msg -t subscribe -m` stream. i3 events are deltas with
/// no window counts or MRU, so structural changes trigger a debounced state
/// refresh. Title changes for known windows can update the cached state
/// directly. Focus events also update the title immediately. When the stream
/// exits (i3 restart, dead socket) it resubscribes after 1 s, doubling to 30 s
/// while it keeps failing; any line from a working stream resets the delay.
/// A failure streak warns once and re-queries nothing (i3 is gone, so would
/// every query be); the first line of a working stream ends it with one refresh.
/// Out: i3-msg commands.
///
/// workspaces: isActive = visible on its output (i3 "visible"); isOccupied is
/// always true, because i3 only reports workspaces that exist (an empty one is
/// destroyed on leave). windows: id is the i3 con_id; workspaceId matches a
/// workspaces[].id.
WmBackend {
    id: root

    features: ({
        workspaces: true, windows: true, focusWindow: true, resizeFloating: true,
        i3Config: true, keybindList: true
    })
    keybindScript: "i3/keybinds.py"

    /// The first get_workspaces + get_tree + get_outputs replies since
    /// activation are applied. An i3 restart keeps it: the old state stays
    /// until the new one arrives.
    ready: active && internal.replied.length === 3
    focusedWindowId: active ? internal.focusedWindowId : null

    /// ShellScreen of the focused workspace's output (RandR output name == i3 output name).
    focusedScreen: {
        let ws = workspaces.find(w => w.isFocused);
        if (!ws) return null;
        return Quickshell.screens.find(s => s.name === ws.output) ?? null;
    }

    function focusWorkspace(idx) {
        let ws = workspaces.find(w => w.idx === idx);
        let name = ws ? ws.name : String(idx);
        run("workspace \"" + internal.quote(name) + "\"");
    }
    function focusWindow(id) {
        run("[con_id=" + Number(id) + "] focus");
    }
    function quit() {
        run("exit");
    }
    function resizeFloating(title, w, h) {
        run(internal.resizeCommand(title, w, h));
    }
    /// Run one i3 command (e.g. `workspace "2"`). i3-msg joins argv with spaces,
    /// so a single argument keeps the quoting intact.
    function run(cmd) {
        Quickshell.execDetached(["i3-msg", cmd]);
    }

    // refresh() here too: a fast off/on can leave the stream running
    // throughout, so its onRunningChanged never fires.
    onActiveChanged: {
        // Stopping a running stream ends it with SIGTERM; that exit is ours.
        if (!active && internal.stream.running) internal.stopRequested = true;
        internal.replied = [];
        internal.restartTimer.stop();
        internal.streamPaused = false;
        internal.streamFailing = false;
        internal.restartDelay = internal.minRestartDelay;
        if (active) internal.refresh();
    }

    readonly property QtObject internal: QtObject {
        id: internal
        // con_id -> { title, appId, workspaceId }
        property var windowsById: ({})
        property var focusedWindowId: null
        // con_ids, most recently focused first.
        property var focusOrder: []

        function quote(s) { return String(s).replace(/\\/g, "\\\\").replace(/"/g, "\\\""); }
        /// `s` as a PCRE pattern that matches only itself.
        function regexLiteral(s) { return String(s).replace(/[.*+?^${}()|[\]\\]/g, "\\$&"); }

        /// i3 command: resize the floating window titled exactly `title`, centred.
        function resizeCommand(title, w, h) {
            return "[title=\"^" + quote(regexLiteral(title)) + "$\"] resize set " + Math.round(w)
                + " px " + Math.round(h) + " px, move position center";
        }

        /// Which of "workspaces" / "tree" / "outputs" have answered since activation.
        property var replied: []
        function noteReply(kind) {
            if (!replied.includes(kind)) replied = replied.concat([kind]);
        }
        /// The event stream exited and restartTimer is waiting to resubscribe.
        property bool streamPaused: false
        readonly property int minRestartDelay: 1000
        readonly property int maxRestartDelay: 30000
        /// Deactivation stopped the stream; its exit is not a failure.
        property bool stopRequested: false
        /// Wait before the next resubscribe, in ms.
        property int restartDelay: minRestartDelay
        /// The stream exited on its own and no resubscribe has worked since.
        property bool streamFailing: false
        function backoff(delay) { return Math.min(delay * 2, maxRestartDelay); }

        function noteFocus(id) {
            if (id === null || id === undefined) return;
            let order = focusOrder.filter(x => x !== id);
            order.unshift(id);
            focusOrder = order;
        }

        function publishWindows() {
            let seen = {};
            let out = [];
            for (let id of focusOrder) {
                let w = windowsById[id];
                if (w) { out.push({ id: id, title: w.title, appId: w.appId, workspaceId: w.workspaceId }); seen[id] = true; }
            }
            for (let id in windowsById) {
                if (seen[id]) continue;
                let w = windowsById[id];
                out.push({ id: Number(id), title: w.title, appId: w.appId, workspaceId: w.workspaceId });
            }
            root.windows = out;
        }

        function resolveFocusedTitle() {
            let w = focusedWindowId === null ? null : windowsById[focusedWindowId];
            root.focusedWindowTitle = (w && w.title) ? w.title : "";
        }

        /// get_workspaces reply → root.workspaces.
        function applyWorkspaces(list) {
            let out = [];
            for (let i = 0; i < list.length; i++) {
                let w = list[i];
                out.push({
                    id: w.id,
                    // Named-only workspaces report num -1; park them after the numbered ones.
                    idx: (w.num ?? -1) >= 0 ? w.num : 1000 + i,
                    name: w.name ?? "",
                    output: w.output ?? "",
                    isActive: w.visible === true,
                    isFocused: w.focused === true,
                    isUrgent: w.urgent === true,
                    isOccupied: true,
                    activeWindowId: null
                });
            }
            // Skip the reassign when nothing changed: title-only window events
            // re-query too, and rebuilding the Repeater each time flickers.
            if (JSON.stringify(out) !== JSON.stringify(root.workspaces))
                root.workspaces = out;
        }

        /// get_tree reply → windowsById / focus. A window is any con with an
        /// X window id; tiling and floating children are both walked.
        function applyTree(tree) {
            let map = {};
            let focused = null;
            function walk(node, wsId) {
                if (node.type === "workspace") wsId = node.id;
                if (node.window !== null && node.window !== undefined) {
                    map[node.id] = {
                        title: node.name ?? "",
                        appId: node.window_properties?.class ?? "",
                        workspaceId: wsId
                    };
                    if (node.focused === true) focused = node.id;
                }
                for (let c of (node.nodes ?? [])) walk(c, wsId);
                for (let c of (node.floating_nodes ?? [])) walk(c, wsId);
            }
            walk(tree, null);
            windowsById = map;
            focusedWindowId = focused;
            focusOrder = focusOrder.filter(id => map[id] !== undefined);
            noteFocus(focused);
            resolveFocusedTitle();
            publishWindows();
        }

        /// One subscribe event. Window focus/title events carry the container,
        /// so the title updates now; everything else waits for the re-query.
        function handleEvent(ev) {
            if (ev.success !== undefined) return;   // the subscribe ack
            if (ev.change === "focus") root.focusMoved();
            let c = ev.container;
            if (c && (ev.change === "focus" || ev.change === "title")) {
                if (ev.change === "focus") { focusedWindowId = c.id; noteFocus(c.id); }
                if (c.id === focusedWindowId) root.focusedWindowTitle = c.name ?? "";
            }
            // A pending tree reply could overwrite this event. Let the queued
            // refresh reconcile it in that case, or when the window isn't known.
            if (ev.change === "title" && c && !refreshTimer.running && !treeProc.busy) {
                const window = windowsById[c.id];
                if (window && (c.window_properties?.class ?? window.appId) === window.appId) {
                    const title = c.name ?? "";
                    if (window.title !== title) {
                        window.title = title;
                        root.windows = root.windows.map(w => w.id === c.id ? Object.assign({}, w, { title }) : w);
                    }
                    return;
                }
            }
            refreshTimer.restart();
        }

        // Queued (latest wins): an event during a query re-runs it once it
        // finishes, instead of being dropped and leaving stale state.
        function refresh() {
            if (!root.active) return;
            wsProc.run(["i3-msg", "-t", "get_workspaces"]);
            treeProc.run(["i3-msg", "-t", "get_tree"]);
            outputsProc.run(["i3-msg", "-t", "get_outputs"]);
        }

        /// get_outputs reply → primaryOutput.
        function applyOutputs(list) {
            let p = list.find(o => o.active && o.primary);
            root.primaryOutput = p ? p.name : "";
        }

        property Lib.QueuedProcess outputsProc: Lib.QueuedProcess {
            stdout: StdioCollector {
                onStreamFinished: {
                    try { internal.applyOutputs(JSON.parse(text)); internal.noteReply("outputs"); }
                    catch (e) { console.warn("I3: bad get_outputs reply:", e); }
                }
            }
        }

        property Timer refreshTimer: Timer {
            interval: 40
            onTriggered: internal.refresh()
        }

        property Lib.QueuedProcess wsProc: Lib.QueuedProcess {
            stdout: StdioCollector {
                onStreamFinished: {
                    try { internal.applyWorkspaces(JSON.parse(text)); internal.noteReply("workspaces"); }
                    catch (e) { console.warn("I3: bad get_workspaces reply:", e); }
                }
            }
        }

        property Lib.QueuedProcess treeProc: Lib.QueuedProcess {
            stdout: StdioCollector {
                onStreamFinished: {
                    try { internal.applyTree(JSON.parse(text)); internal.noteReply("tree"); }
                    catch (e) { console.warn("I3: bad get_tree reply:", e); }
                }
            }
        }

        property Process stream: Process {
            command: ["i3-msg", "-t", "subscribe", "-m", "[\"workspace\",\"window\",\"output\"]"]
            running: root.active && !internal.streamPaused
            // Initial state; after a failure, the first line refreshes instead.
            onRunningChanged: if (running && !internal.streamFailing) internal.refresh()
            stdout: SplitParser {
                onRead: line => {
                    let text = line.trim();
                    if (text.length === 0) return;
                    internal.restartDelay = internal.minRestartDelay;
                    if (internal.streamFailing) {
                        internal.streamFailing = false;
                        console.warn("I3: event stream back");
                        internal.refresh();
                    }
                    try {
                        internal.handleEvent(JSON.parse(text));
                    } catch (e) {
                        console.warn("I3: failed to parse event:", e, "—", text);
                    }
                }
            }
            // i3 restart (Mod+Shift+r) drops the socket; resubscribe.
            onExited: (code, status) => {  // qmllint disable signal-handler-parameters
                const ours = internal.stopRequested;
                internal.stopRequested = false;
                if (!root.active) return;
                internal.streamPaused = true;
                // Reactivated before our stop landed: resubscribe at once.
                if (ours) { Qt.callLater(() => internal.streamPaused = false); return; }
                const delay = internal.restartDelay;
                if (!internal.streamFailing)
                    console.warn("I3: event stream exited (code " + code + "); resubscribing from " + delay / 1000
                        + " s, backing off to " + internal.maxRestartDelay / 1000 + " s, until it works");
                internal.streamFailing = true;
                internal.restartDelay = internal.backoff(delay);
                internal.restartTimer.interval = delay;
                internal.restartTimer.start();
            }
        }

        property Timer restartTimer: Timer {
            onTriggered: internal.streamPaused = false
        }
    }
}
