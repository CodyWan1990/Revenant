import QtQuick
import Quickshell
import Quickshell.Io
import "../services" as Services
import "../components" as Components
import "launcher" as LV

Window {
    id: launcher

    title: Services.Paths.shellName + "-launcher"
    flags: Qt.Window | Qt.FramelessWindowHint | Qt.X11BypassWindowManagerHint
    color: Services.Colors.background
    visible: false
    width: surface.width
    height: surface.height
    x: Math.round((output?.x ?? 0) + ((output?.width ?? 1280) - width) / 2)
    y: Math.round((output?.y ?? 0) + ((output?.height ?? 900) - height) / 2)

    readonly property bool x11: Qt.platform.pluginName === "xcb"
    property var output: null
    property bool isOpen: false
    property bool closeOnFocusLoss: true
    property bool releasingFocus: false
    property bool hadFocus: false
    readonly property string keyModel: "explicit"
    readonly property var vimForward: Services.KeyMode.enabled ? [vimKeys] : []
    property real contentOpacity: 0
    Behavior on contentOpacity {
        NumberAnimation {
            duration: launcher.isOpen ? Services.Ui.durOpen : Services.Ui.durClose
            easing.type: Easing.OutCubic
        }
    }

    function toggle() { if (isOpen) close(); else open(); }
    function open() {
        if (isOpen) return;
        const previousPanel = Services.Ui.exclusivePanel;
        previousPanel?.close();
        Services.Ui.openPopup?.close();
        Services.Ui.exclusivePanel = launcher;
        Services.KeyMode.claim(launcher, "normal");
        isOpen = true;
        hadFocus = false;
        appsView.reset();
        appSelectedIndex = 0;
        if (!x11) showOn("");
        else if (previousPanel) handoffDelay.restart();
        else startFocus();
    }
    function showOn(name) {
        output = Quickshell.screens.find(s => s.name === name) ?? Quickshell.screens[0] ?? null;
        visible = true;
        contentOpacity = 1;
        appsView.focusView();
    }
    function close() {
        if (!isOpen) return;
        isOpen = false;
        handoffDelay.stop();
        if (Services.Ui.exclusivePanel === launcher) Services.Ui.exclusivePanel = null;
        Services.KeyMode.release(launcher);
        if (x11) {
            releasingFocus = true;
            if (focusSession.running) focusSession.write("close\n");
        }
        contentOpacity = 0;
        hideDelay.restart();
    }
    onActiveChanged: {
        if (active && isOpen) hadFocus = true;
        else if (!active && isOpen && closeOnFocusLoss && hadFocus) close();
    }
    Timer {
        id: hideDelay
        interval: Services.Ui.durClose
        onTriggered: if (!launcher.isOpen) launcher.visible = false
    }
    Timer {
        id: handoffDelay
        interval: Services.Ui.durClose
        onTriggered: launcher.startFocus()
    }

    function startFocus() {
        if (!isOpen || focusSession.running || releasingFocus) return;
        focusSession.running = true;
    }

    Process {
        id: focusSession
        stdinEnabled: true
        command: ["python3", "-B", Services.Paths.script("system/launcher-focus.py"),
            String(Quickshell.processId), launcher.title]
        onStarted: if (launcher.releasingFocus) write("close\n")
        stdout: SplitParser {
            onRead: line => {
                if (!launcher.isOpen || launcher.releasingFocus) return;
                if (line === "focused") {
                    appsView.focusView();
                    return;
                }
                launcher.showOn(JSON.parse(line).output);
                focusSession.write("map\n");
            }
        }
        stderr: SplitParser { onRead: line => console.warn("Launcher focus:", line) }
        onExited: {  // qmllint disable signal-handler-parameters
            if (launcher.releasingFocus) {
                launcher.releasingFocus = false;
                Qt.callLater(launcher.startFocus);
            } else if (launcher.isOpen) {
                console.warn("Launcher: could not take or retain X11 keyboard focus");
                launcher.close();
                launcher.releasingFocus = false;
            }
        }
    }

    Components.VimKeys { id: vimKeys; host: launcher }
    Components.KeyModeBadge {
        host: launcher
        z: 1000
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: Services.Ui.spaceSm
    }

    readonly property string fontFamily: Services.Settings.fontFamily
    readonly property bool compact: Services.Settings.launcherMode === "compact"
    readonly property bool listResults: compact || Services.Settings.launcherResultsLayout === "list"

    // ─── Apps state ─── (filtered list lives in AppsView)
    // Reactive view over services/Apps.qml (Quickshell's desktop-entry index,
    // minus entries whose TryExec program is missing). Prepare search text
    // when the index changes and keep `entry` for launching.
    readonly property var allApps: Services.Apps.entries
        .map(e => ({ name: e.name, icon: e.icon, entry: e,
                     searchText: (e.name + " " + (e.comment || "") + " " + (e.keywords || []).join(" ")).toLowerCase() }))
        .sort((a, b) => a.name.toLowerCase().localeCompare(b.name.toLowerCase()))
    property int appSelectedIndex: 0
    readonly property int appGridColumns: listResults ? 1 : Math.max(1, Math.floor(appsView.resultsWidth / 120))
    readonly property int appCellWidth: Math.floor(appsView.resultsWidth / appGridColumns)
    readonly property int appCellHeight: listResults
        ? Math.max(28, Math.min(64, Services.Settings.launcherListRowHeight)) : 110

    // Vim mode (components/VimKeys.qml): the results live in AppsView.
    function vimStep(dx, dy) { appsView.vimStep(dx, dy); }
    function vimEdge(dir) { appsView.vimEdge(dir); }
    function vimHalfPage(dir) { appsView.vimHalfPage(dir); }

    function launchApp(app, forceLaunch = false) {
        if (!app?.entry)
            return;
        const id = app.entry.id;
        // Without window focus (no WM backend for it), always a new launch.
        const existing = !forceLaunch && Services.Settings.launcherAction === "focus" && id
            && Services.Wm.has("focusWindow")
            ? Services.Wm.windows.find(window => window.appId
                && DesktopEntries.heuristicLookup(window.appId)?.id === id) : null;
        if (Services.Settings.launcherHistoryEnabled && id) {
            const recent = Services.Settings.launcherRecentApps;
            Services.Settings.launcherRecentApps = [id, ...recent.filter(item => item !== id)].slice(0, 20);
        }
        close();
        if (existing) Services.Wm.focusWindow(existing.id);
        else app.entry.execute();
    }

    Components.OverlaySurface {
        id: surface
        anchors.centerIn: parent
        width: Math.max(1, Math.min(launcher.compact ? 560 : launcher.listResults ? 680 : 860,
            (launcher.output?.width ?? 1280) - 32))
        height: Math.max(1, Math.min(launcher.compact ? 420 : launcher.listResults ? 580 : 650,
            (launcher.output?.height ?? 900) - Services.Settings.barFor(launcher.output?.name ?? "").height - 32))
        opacity: launcher.contentOpacity

        LV.AppsView {
            id: appsView
            anchors.fill: parent
            anchors.bottomMargin: 8
            launcher: launcher
        }
    }
}
