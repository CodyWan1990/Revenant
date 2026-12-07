import QtQuick
import Quickshell
import Quickshell.Io
import "../services" as Services

/// Keyboard overlay with shell-owned geometry and X11 focus.
Window {
    id: panel

    title: Services.Paths.shellName + "-panel"
    flags: Qt.Window | Qt.FramelessWindowHint | Qt.X11BypassWindowManagerHint
    color: Services.Colors.background
    visible: false
    readonly property Item surface: {
        for (const child of contentItem.children) {
            if (child.isOverlaySurface === true) return child;
            for (const item of child.children)
                if (item.isOverlaySurface === true) return item;
        }
        return null;
    }
    width: Math.min(surface?.width ?? 600, output?.width ?? 1280)
    height: Math.min(surface?.height ?? 400, output?.height ?? 900)
    x: Math.round((output?.x ?? 0) + ((output?.width ?? 1280) - width) / 2)
    y: Math.round((output?.y ?? 0) + ((output?.height ?? 900) - height) / 2)

    readonly property bool x11: Qt.platform.pluginName === "xcb"
    property var output: null
    property bool isOpen: false
    property bool closeOnFocusLoss: true
    property bool focusPending: false
    property bool releasingFocus: false
    property bool hadFocus: false
    property string keyModel: "explicit"
    property bool vimMultiline: false
    property bool vimEditor: false
    property int hideDelayMs: Services.Ui.durClose
    readonly property var vimForward: Services.KeyMode.enabled && keyModel === "explicit" ? [vimKeys] : []
    signal opened()
    signal focusRequested()
    property real contentOpacity: 0
    Behavior on contentOpacity {
        NumberAnimation {
            duration: panel.isOpen ? Services.Ui.durOpen : Services.Ui.durClose
            easing.type: Easing.OutCubic
        }
    }

    function toggle() { if (isOpen) close(); else open(); }
    function open() {
        if (isOpen) return;
        const previousPanel = Services.Ui.exclusivePanel;
        previousPanel?.close();
        Services.Ui.openPopup?.close();
        Services.Ui.exclusivePanel = panel;
        if (keyModel !== "none") Services.KeyMode.claim(panel, keyModel === "insert" ? "insert" : "normal");
        isOpen = true;
        hadFocus = false;
        opened();
        if (!x11) showOn("");
        else if (previousPanel) handoffDelay.restart();
        else startFocus();
    }
    function showOn(name) {
        output = Quickshell.screens.find(s => s.name === name) ?? Quickshell.screens[0] ?? null;
        visible = true;
        raise();
        contentOpacity = 1;
        focusRequested();
    }
    function close() {
        if (!isOpen) return;
        isOpen = false;
        handoffDelay.stop();
        if (Services.Ui.exclusivePanel === panel) Services.Ui.exclusivePanel = null;
        Services.KeyMode.release(panel);
        if (focusPending) {
            releasingFocus = true;
            if (focusSession.running) focusSession.write("close\n");
        }
        contentOpacity = 0;
        if (hideDelayMs > 0) hideDelay.restart();
        else hideWhenClosed();
    }
    function hideWhenClosed() {
        if (!isOpen && !focusPending && !hideDelay.running) visible = false;
    }
    onActiveChanged: {
        if (active && isOpen) hadFocus = true;
        else if (!active && isOpen && closeOnFocusLoss && hadFocus) close();
    }
    Timer {
        id: hideDelay
        interval: panel.hideDelayMs
        onTriggered: panel.hideWhenClosed()
    }
    Timer {
        id: handoffDelay
        interval: Services.Ui.durClose
        onTriggered: panel.startFocus()
    }
    Item {
        anchors.fill: parent
        z: 1100
        PointHandler {
            enabled: panel.isOpen && panel.focusPending && !panel.closeOnFocusLoss
            onActiveChanged: if (active && !panel.active) focusSession.write("focus\n")
        }
    }

    function startFocus() {
        if (!isOpen || focusPending) return;
        focusPending = true;
        focusSession.running = true;
    }

    Process {
        id: focusSession
        stdinEnabled: true
        command: ["python3", "-B", Services.Paths.script("system/overlay-focus.py"),
            String(Quickshell.processId), panel.title]
        onStarted: if (panel.releasingFocus) write("close\n")
        stdout: SplitParser {
            onRead: line => {
                if (!panel.isOpen || panel.releasingFocus) return;
                if (line === "focused") {
                    panel.focusRequested();
                    return;
                }
                panel.showOn(JSON.parse(line).output);
                focusSession.write("map\n");
            }
        }
        stderr: SplitParser { onRead: line => console.warn("Overlay focus:", line) }
        onExited: {  // qmllint disable signal-handler-parameters
            panel.focusPending = false;
            if (panel.releasingFocus) {
                panel.releasingFocus = false;
                Qt.callLater(panel.startFocus);
            } else if (panel.isOpen) {
                console.warn(panel.title + ": could not take X11 keyboard focus");
                panel.close();
            }
            panel.hideWhenClosed();
        }
    }

    VimKeys {
        id: vimKeys
        host: panel
        multiline: panel.vimMultiline
        editor: panel.vimEditor
    }
    KeyModeBadge {
        host: panel
        z: 1000
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: Services.Ui.spaceSm
    }
}
