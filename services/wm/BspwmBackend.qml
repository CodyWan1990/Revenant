import QtQuick
import Quickshell
import Quickshell.Io
import ".." as Services
import "../../lib" as Lib

/// BSPWM report events trigger a refresh from a single WM snapshot.
WmBackend {
    id: root

    features: ({
        workspaces: true, windows: true, focusWindow: true, resizeFloating: false,
        i3Config: false, keybindList: false
    })
    ready: active && internal.haveState
    focusedWindowId: internal.focusedNode
    focusedWindowTitle: internal.titles[focusedWindowId] ?? ""
    windows: internal.clients.map(window => ({
        id: window.id, appId: window.appId, workspaceId: window.workspaceId,
        title: internal.titles[window.id] ?? ""
    }))
    focusedScreen: {
        const output = workspaces.find(w => w.isFocused)?.output;
        return Quickshell.screens.find(s => s.name === output)
            ?? Quickshell.screens.find(s => s.name === primaryOutput)
            ?? Quickshell.screens[0] ?? null;
    }

    function focusWorkspace(idx) {
        const workspace = workspaces.find(w => w.idx === idx);
        if (active && workspace)
            Quickshell.execDetached(["bspc", "desktop", "0x" + workspace.id.toString(16), "-f"]);
    }

    function focusWindow(id) {
        if (active && internal.clients.some(window => window.id === id))
            Quickshell.execDetached(["bspc", "node", "0x" + id.toString(16), "-f"]);
    }

    function quit() {
        if (active) Quickshell.execDetached(["bspc", "quit"]);
    }

    onActiveChanged: if (!active) {
        internal.debounce.stop();
        internal.retry.stop();
        internal.delay = 1000;
        internal.snapshot.queue = [];
        internal.snapshot.running = false;
        internal.haveState = false;
        internal.focusedDesktop = null;
        internal.focusedNode = null;
        internal.clients = [];
        internal.titles = {};
        workspaces = [];
        primaryOutput = "";
    }

    readonly property QtObject internal: QtObject {
        id: internal
        property bool haveState: false
        property var focusedDesktop: null
        property var focusedNode: null
        property var clients: []
        property var titles: ({})
        property int delay: 1000

        function collect(node, workspaceId, flags, byId) {
            if (!node) return;
            if (node.client) {
                flags.occupied = true;
                flags.urgent = flags.urgent || node.client.urgent === true;
                if (node.hidden !== true)
                    byId.set(node.id, { id: node.id, workspaceId,
                        appId: node.client.className || node.client.instanceName || "" });
            }
            collect(node.firstChild, workspaceId, flags, byId);
            collect(node.secondChild, workspaceId, flags, byId);
        }

        function applyState(state) {
            const workspaces = [];
            const byId = new Map();
            let desktop = null;
            let node = null;
            for (const monitor of state.monitors) {
                for (const ws of monitor.desktops) {
                    const visible = ws.id === monitor.focusedDesktopId;
                    const focused = visible && monitor.id === state.focusedMonitorId;
                    if (focused) {
                        desktop = ws.id;
                        node = ws.focusedNodeId || null;
                    }
                    const flags = { occupied: false, urgent: false };
                    collect(ws.root, ws.id, flags, byId);
                    const number = ws.name.match(/^(\d+)(?:$|:)/);
                    const idx = number ? Number(number[1]) : null;
                    workspaces.push({
                        id: ws.id, idx: Number.isSafeInteger(idx) ? idx : null, name: ws.name, output: monitor.name,
                        isActive: visible, isFocused: focused, isOccupied: flags.occupied,
                        isUrgent: flags.urgent, activeWindowId: null
                    });
                }
            }

            // Keep numeric labels and give named or duplicate desktops unique click targets.
            const reserved = new Set(workspaces.map(w => w.idx));
            const used = new Set();
            let next = 1000;
            for (const workspace of workspaces) {
                if (workspace.idx === null || used.has(workspace.idx)) {
                    while (reserved.has(next)) next++;
                    workspace.idx = next++;
                }
                used.add(workspace.idx);
            }
            if (JSON.stringify(workspaces) !== JSON.stringify(root.workspaces))
                root.workspaces = workspaces;
            root.primaryOutput = state.monitors.find(m => m.id === state.primaryMonitorId)?.name ?? "";
            if (!byId.has(node)) node = null;
            const ordered = [];
            function addWindow(id) {
                if (byId.has(id)) {
                    ordered.push(byId.get(id));
                    byId.delete(id);
                }
            }
            addWindow(node);
            const history = state.focusHistory ?? [];
            for (let i = history.length - 1; i >= 0; i--) addWindow(history[i].nodeId);
            for (const window of byId.values()) ordered.push(window);
            if (JSON.stringify(ordered) !== JSON.stringify(clients))
                clients = ordered;
            const moved = haveState && (focusedDesktop !== desktop || focusedNode !== node);
            focusedDesktop = desktop;
            focusedNode = node;
            haveState = true;
            if (moved) root.focusMoved();
        }

        // BSPWM publishes class and focus, while titles can change without a WM report.
        property Process titleWatch: Process {
            command: ["python3", "-B", Services.Paths.script("system/window-titles.py")]
            running: root.active
            stdout: SplitParser {
                onRead: line => {
                    if (!root.active) return;
                    try { internal.titles = JSON.parse(line); }
                    catch (error) { console.warn("BSPWM: invalid window titles:", error); }
                }
            }
        }

        property Lib.QueuedProcess snapshot: Lib.QueuedProcess {
            stdout: StdioCollector { id: data }
            onFinished: code => {
                if (!root.active || code !== 0) return;
                try { internal.applyState(JSON.parse(data.text)); }
                catch (error) { console.warn("BSPWM: invalid WM snapshot:", error); }
            }
        }

        property Timer debounce: Timer {
            interval: 40
            onTriggered: if (root.active) internal.snapshot.run(["bspc", "wm", "-d"])
        }

        property Timer retry: Timer {}
        property Process reports: Process {
            command: ["sh", "-c", "exec bspc subscribe report"]
            running: root.active && !internal.retry.running
            stdout: SplitParser {
                onRead: line => {
                    if (!root.active || !line.trim()) return;
                    internal.delay = 1000;
                    internal.debounce.start();
                }
            }
            onExited: {  // qmllint disable signal-handler-parameters
                if (!root.active) return;
                internal.retry.interval = internal.delay;
                internal.delay = Math.min(internal.delay * 2, 30000);
                internal.retry.start();
            }
        }
    }
}
