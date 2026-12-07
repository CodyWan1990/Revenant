import QtQuick
import "../services" as Services
import "../lib" as Lib
import "../components/bar" as BarUi

/// Text clipboard history count from the shell's CopyQ session.
/// Left click: open the clipboard picker. Right click: ask, then clear the
/// history (a second right click within 3 s confirms — there is no dialog).
BarUi.BarWidget {
    id: root

    icon: "clipboard"
    defaultAccent: Services.Colors.color6
    visible: running || !(instance.hideWhenOff ?? false)
    text: root.armed ? "clear?" : (root.running ? String(root.count) : "off")

    readonly property int count: preview ? 12 : Services.ClipboardCount.count
    readonly property bool running: preview || Services.ClipboardCount.available
    property bool armed: false
    /// The options editor's preview: no polling, a sample count.
    readonly property bool preview: bar?.preview === true
    property bool initialized: false
    readonly property int pollInterval: initialized && !preview
        ? Math.max(1000, (Number(instance.intervalSec) || 2) * 1000) : 0
    onPollIntervalChanged: Services.ClipboardCount.watch(root, pollInterval)
    Component.onCompleted: initialized = true
    Component.onDestruction: if (pollInterval > 0) Services.ClipboardCount.watch(root, 0)

    Timer { id: disarm; interval: 3000; onTriggered: root.armed = false }

    function clearHistory() {
        if (!armed) { armed = true; disarm.restart(); return; }
        armed = false;
        disarm.stop();
        clearProc.run(Services.Paths.clipboardHistoryCommand.concat("clear"));
    }

    Lib.QueuedProcess {
        id: clearProc
        onFinished: Services.ClipboardCount.refresh()
    }

    BarUi.WidgetActions {
        anchors.fill: parent
        bar: root.bar
        instance: root.instance
        rows: Services.WidgetCatalog.actionsFor("clipboard")
        builtins: ({ open: () => Services.Actions.clipboard(), clear: () => root.clearHistory() })
    }
}
