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
    readonly property var focusedWindowId: impl.focusedWindowId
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
    readonly property Backends.BspwmBackend bspwm: Backends.BspwmBackend { active: root.backend === "bspwm" }
    readonly property Backends.NoneBackend none: Backends.NoneBackend { active: root.backend === "none" }
    /// Backend id -> instance: the ids wm.backend accepts besides "auto".
    readonly property var backends: ({ i3: i3, bspwm: bspwm, none: none })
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
        property string bspwmSock: Quickshell.env("BSPWM_SOCKET") ?? ""
        property bool i3Answered: false
        property bool bspwmAnswered: false
        readonly property var signals: ({
            i3: i3Sock !== "" || i3Answered,
            bspwm: bspwmSock !== "" || bspwmAnswered
        })

        // Probe only in auto mode without an inherited socket or a successful probe.
        readonly property bool probeWanted: Services.Settings.ready && !signals.i3 && !signals.bspwm
            && isAuto(Services.Settings.wmBackend)
        // BSPWM answers with exit 2, i3 with exit 0.
        property var probeCommand: ["sh", "-c", "if bspc query -M >/dev/null 2>&1; then exit 2; fi; command -v i3 >/dev/null && i3 --get-socketpath >/dev/null 2>&1 || exit 1"]
        property var probeDelays: [1000, 3000, 10000]
        property int probeRetries: 0
        function probe() { if (probeWanted) wmProbe.run(probeCommand); }
        onProbeWantedChanged: {
            probeTimer.stop();
            probeRetries = 0;
            probe();
        }
        Component.onCompleted: probe()

        property Lib.QueuedProcess wmProbe: Lib.QueuedProcess {
            onFinished: code => {  // qmllint disable signal-handler-parameters
                if (!internal.probeWanted) return;
                if (code === 0) { internal.i3Answered = true; return; }
                if (code === 2) { internal.bspwmAnswered = true; return; }
                if (internal.probeRetries >= internal.probeDelays.length) return;
                internal.probeTimer.interval = internal.probeDelays[internal.probeRetries++];
                internal.probeTimer.start();
            }
        }
        property Timer probeTimer: Timer { onTriggered: internal.probe() }

        /// Running WM from `signals`, first match wins.
        function detect(signals) {
            if (signals.i3) return "i3";
            if (signals.bspwm) return "bspwm";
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
