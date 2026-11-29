pragma Singleton

import QtQuick
import Quickshell
import "." as Services
import "wm" as Backends
import "../lib" as Lib

/// The window-manager seam. Shell QML reads workspaces, windows and outputs
/// and sends focus / quit / resize requests here, never to a WM directly.
/// Every backend in services/wm/ is instantiated once and listed in
/// `backends`; the one named by `backend` is `active` and everything below
/// forwards to it (`impl`). Adding a backend: its instance + `backends` entry
/// and its rule in internal.detect(). Contract: services/wm/README.md,
/// WmBackend.qml.
QtObject {
    id: root

    /// Selected backend id (a key of `backends`); "" until Settings has loaded, so
    /// wm.backend is known before any backend starts (none is active then).
    readonly property string backend: Services.Settings.ready
        ? internal.resolve(Services.Settings.wmBackend, internal.signals) : ""
    /// The selected backend's first full state has arrived (false while
    /// `backend` is "").
    readonly property bool ready: impl.ready
    /// { workspaces, windows, focusWindow, resizeFloating, i3Config, keybindList }
    /// (bools; meanings in services/wm/WmBackend.qml).
    readonly property var features: impl.features
    /// True when the backend supports `feature`; an empty or missing feature
    /// name means "no requirement" and is true.
    function has(feature) { return !feature || features[feature] === true; }

    /// [{ id, idx, name, output, isActive, isFocused, isUrgent, isOccupied, activeWindowId }]
    readonly property var workspaces: impl.workspaces
    /// Open windows, most-recently-used first: [{ id, title, appId, workspaceId }].
    readonly property var windows: impl.windows
    /// Title of the focused window ("" when none).
    readonly property string focusedWindowTitle: impl.focusedWindowTitle
    /// RandR primary output name ("" until known). The tray and the full
    /// layout go there; other screens get Settings' secondary layout.
    readonly property string primaryOutput: impl.primaryOutput
    /// ShellScreen the user is working on (null when unknown).
    readonly property var focusedScreen: impl.focusedScreen
    /// Focus moved to another window or workspace (dropdowns close on it).
    signal focusMoved()

    function focusWorkspace(idx) { impl.focusWorkspace(idx); }
    function focusWindow(id) { impl.focusWindow(id); }
    function quit() { impl.quit(); }
    /// Resize the floating window titled exactly `title` to w × h px and centre it.
    function resizeFloating(title, w, h) { impl.resizeFloating(title, w, h); }
    /// Script under scripts/ printing the WM's binds for panels/KeybindsPanel.qml
    /// ("" when the backend has none).
    readonly property string keybindScript: impl.keybindScript

    // ─── Backends: one instance each, one active ───
    readonly property Backends.I3Backend i3: Backends.I3Backend { active: root.backend === "i3" }
    readonly property Backends.NoneBackend none: Backends.NoneBackend { active: root.backend === "none" }
    /// Backend id -> instance: the ids wm.backend accepts besides "auto".
    readonly property var backends: ({ i3: i3, none: none })
    /// The selected backend; while `backend` is "", the inactive none one
    /// (empty state, every feature off).
    readonly property Backends.WmBackend impl: internal.known(backend) ? backends[backend] : none

    readonly property Connections implSignals: Connections {
        target: root.impl
        function onFocusMoved() { root.focusMoved(); }
    }

    readonly property QtObject internal: QtObject {
        id: internal

        // ─── Detection signals ("auto") ───
        /// i3 exports I3SOCK to everything it starts, the shell included.
        /// (Writable for tests/wm.qml.)
        property string i3Sock: Quickshell.env("I3SOCK") ?? ""
        /// `i3 --get-socketpath` answered 0.
        property bool i3Answered: false
        readonly property var signals: ({ i3: i3Sock !== "" || i3Answered })

        // ─── The i3 probe ───
        // Asked only while it can change the choice: wm.backend is auto and
        // I3SOCK is unset. The shell can start before i3 is reachable, so a
        // failed probe is retried after each of probeDelays (ms), then left.
        readonly property bool probeWanted: Services.Settings.ready && i3Sock === "" && !i3Answered
            && isAuto(Services.Settings.wmBackend)
        // Through sh, so a system without i3 logs no "failed to start".
        property var probeCommand: ["sh", "-c", "command -v i3 >/dev/null && exec i3 --get-socketpath >/dev/null"]
        property var probeDelays: [1000, 3000, 10000]
        property int probeRetries: 0
        function probe() { if (probeWanted) i3Probe.run(probeCommand); }
        onProbeWantedChanged: {
            probeTimer.stop();
            probeRetries = 0;
            probe();
        }
        Component.onCompleted: probe()

        property Lib.QueuedProcess i3Probe: Lib.QueuedProcess {
            onFinished: code => {  // qmllint disable signal-handler-parameters
                if (!internal.probeWanted) return;
                if (code === 0) { internal.i3Answered = true; return; }
                if (internal.probeRetries >= internal.probeDelays.length) return;
                internal.probeTimer.interval = internal.probeDelays[internal.probeRetries++];
                internal.probeTimer.start();
            }
        }
        property Timer probeTimer: Timer { onTriggered: internal.probe() }

        /// Running WM from `signals`, first match wins. One line per backend
        /// (bspwm: BSPWM_SOCKET / `bspc wm -g`; awesome: `awesome-client`).
        /// Until the probe answers, "none": nothing i3-only flashes up.
        function detect(signals) {
            if (signals.i3) return "i3";
            return "none";
        }

        /// Setting value ("auto" or a key of `backends`; anything else counts
        /// as "auto") -> backend id. An explicit id wins, even if that WM isn't running.
        function resolve(setting, signals) {
            return isAuto(setting) ? detect(signals) : setting;
        }
        function known(id) { return Object.prototype.hasOwnProperty.call(root.backends, id); }
        function isAuto(setting) { return !known(setting); }
    }
}
