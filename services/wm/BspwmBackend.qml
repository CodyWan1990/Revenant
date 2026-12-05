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

    readonly property bool optionsBusy: internal.optionsTool.running
    readonly property var monitorNames: internal.monitorNames
    signal optionsLoaded(var values)
    signal optionsApplied(var values, string warning)
    signal optionsFailed(string message)
    signal placementFinished(var applied, string message, bool failed)
    signal workspaceAdded(string name, string error)
    signal workspaceEdited(var result, string error)

    function loadOptions() {
        return ready && !internal.restorePending
            && internal.optionsTool.run("list", [Services.Paths.configDir]);
    }

    function applyOptions(changes) {
        return ready && !internal.restorePending
            && internal.optionsTool.run("apply", [Services.Paths.configDir, JSON.stringify(changes)]);
    }

    function placeWorkspaces(changes) {
        return ready && !internal.restorePending
            && internal.optionsTool.run("place", [Services.Paths.configDir, JSON.stringify(changes)]);
    }

    function addWorkspace(name, output) {
        return ready && !internal.restorePending && internal.optionsTool.run("add", [Services.Paths.configDir,
            JSON.stringify({ workspace: name, output })]);
    }

    function editWorkspace(workspace, name) {
        return ready && !internal.restorePending && internal.optionsTool.run("edit", [Services.Paths.configDir,
            JSON.stringify({ id: workspace.id, workspace: workspace.name, name })]);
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
        internal.reportReceived = false;
        internal.restorePending = false;
        internal.focusedDesktop = null;
        internal.focusedNode = null;
        internal.clients = [];
        internal.titles = {};
        internal.monitorNames = [];
        workspaces = [];
        primaryOutput = "";
    }

    readonly property QtObject internal: QtObject {
        id: internal
        property bool haveState: false
        property bool reportReceived: false
        property bool restorePending: false
        property var focusedDesktop: null
        property var focusedNode: null
        property var clients: []
        property var titles: ({})
        property var monitorNames: []
        property int delay: 1000

        function restoreOptions() {
            if (!root.ready || !restorePending || optionsTool.running) return;
            restorePending = false;
            const options = Services.Settings.bspwmOptions;
            const themed = Services.Settings.themeTemplates.includes("bspwm");
            const placement = Services.Settings.bspwmWorkspacePlacement;
            const removed = Services.Settings.bspwmRemovedWorkspaces;
            if (!themed && !Object.keys(options ?? {}).length && !placement?.length && !removed?.length) return;
            optionsTool.run("restore", [Services.Paths.configDir, JSON.stringify(options ?? {}),
                themed ? "theme" : "", JSON.stringify(placement ?? []), JSON.stringify(removed ?? [])]);
        }

        function saveWorkspaceEdit(result) {
            const settings = Services.Settings;
            const saved = settings.bspwmWorkspacePlacement;
            const prior = result.lastWithName ? saved.find(row => row.workspace === result.workspace) : undefined;
            const changed = saved.filter(row => row !== prior);
            if (result.lastWithName && !prior?.created)
                settings.bspwmRemovedWorkspaces = [...new Set(settings.bspwmRemovedWorkspaces.concat(result.workspace))];
            if (result.name !== null) {
                const origin = prior?.renamedFrom ?? (result.lastWithName && !prior?.created ? result.workspace : "");
                changed.push(Object.assign({ workspace: result.name, output: result.output, created: true },
                    origin && origin !== result.name ? { renamedFrom: origin } : {}));
            }
            settings.bspwmWorkspacePlacement = changed;
        }

        property Lib.JsonScript optionsTool: Lib.JsonScript {
            script: "bspwm/bspwm_config.py"
            fallbackError: "Could not read or apply BSPWM settings."
            onRunningChanged: if (!running) Qt.callLater(internal.restoreOptions)
            onSucceeded: (result, operation) => {
                if (operation === "list") root.optionsLoaded(result.values);
                else if (operation === "apply") {
                    Services.Settings.bspwmOptions = Object.assign({}, Services.Settings.bspwmOptions, result.applied);
                    root.optionsApplied(result.values, result.warning);
                } else if (operation === "place" || operation === "add") {
                    const saved = Services.Settings.bspwmWorkspacePlacement ?? [];
                    const applied = result.applied.map(row => Object.assign({}, saved.find(prior => prior.workspace === row.workspace), row));
                    if (applied.length) Services.Settings.bspwmWorkspacePlacement = saved.filter(
                        row => !applied.some(edit => edit.workspace === row.workspace)).concat(applied);
                    internal.debounce.start();
                    if (operation === "add") root.workspaceAdded(applied[0].workspace, "");
                    else root.placementFinished(applied, result.warning, !!result.warning);
                } else if (operation === "edit") {
                    internal.saveWorkspaceEdit(result);
                    internal.debounce.start();
                    root.workspaceEdited(result, "");
                } else if (result.warning) console.warn("BSPWM settings:", result.warning);
            }
            onFailed: (message, operation) => {
                if (operation === "restore") console.warn("BSPWM settings:", message);
                else if (operation === "place") root.placementFinished([], message, true);
                else if (operation === "add") root.workspaceAdded("", message);
                else if (operation === "edit") root.workspaceEdited(null, message);
                else root.optionsFailed(message);
            }
        }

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
                    const number = Number(ws.name.match(/^(\d+)(?:$|:)/)?.[1]);
                    const idx = Number.isSafeInteger(number) ? number : null;
                    workspaces.push({
                        id: ws.id, idx: idx, name: ws.name, output: monitor.name,
                        indexLabel: idx ?? ws.name,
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
            const outputs = state.monitors.map(monitor => monitor.name);
            if (JSON.stringify(outputs) !== JSON.stringify(monitorNames)) monitorNames = outputs;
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
            if (!haveState) restorePending = true;
            haveState = true;
            restoreOptions();
            if (moved) root.focusMoved();
        }

        // BSPWM publishes class and focus, while titles can change without a WM report.
        property Process titleWatch: Process {
            command: ["python3", "-B", Services.Paths.script("system/window-titles.py")]
            running: root.active
            stdout: SplitParser {
                onRead: line => {
                    if (!root.active) return;
                    try {
                        const update = JSON.parse(line);
                        if (update.wmRestarted) {
                            // BSPWM keeps its report stream open across an in-place restart.
                            internal.restorePending = true;
                            internal.debounce.restart();
                        } else internal.titles = update;
                    } catch (error) { console.warn("BSPWM: invalid X11 window update:", error); }
                }
            }
        }

        property Lib.QueuedProcess snapshot: Lib.QueuedProcess {
            stdout: StdioCollector { id: data }
            onFinished: code => {
                if (!root.active || !internal.reportReceived || code !== 0) return;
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
                    internal.reportReceived = true;
                    internal.delay = 1000;
                    internal.debounce.start();
                }
            }
            onExited: {  // qmllint disable signal-handler-parameters
                if (!root.active) return;
                internal.reportReceived = false;
                internal.haveState = false;
                internal.retry.interval = internal.delay;
                internal.delay = Math.min(internal.delay * 2, 30000);
                internal.retry.start();
            }
        }
    }
}
