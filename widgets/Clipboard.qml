import QtQuick
import Quickshell.Io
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

    property int count: 0
    property bool running: true
    property bool armed: false
    /// The options editor's preview: no polling, a sample count.
    readonly property bool preview: bar?.preview === true
    Component.onCompleted: if (preview) count = 12

    Lib.QueuedProcess {
        id: countProc
        stdout: StdioCollector { id: countOutput }
        onFinished: code => {
            root.running = code === 0;
            root.count = root.running ? Number(countOutput.text.trim()) || 0 : 0;
        }
    }
    Timer {
        interval: (root.instance.intervalSec ?? 2) * 1000
        running: !root.preview
        repeat: true
        triggeredOnStart: true
        onTriggered: countProc.run(Services.Paths.clipboardHistoryCommand.concat("count"))
    }

    Timer { id: disarm; interval: 3000; onTriggered: root.armed = false }

    function clearHistory() {
        if (!armed) { armed = true; disarm.restart(); return; }
        armed = false;
        disarm.stop();
        clearProc.run(Services.Paths.clipboardHistoryCommand.concat("clear"));
    }

    Lib.QueuedProcess {
        id: clearProc
        onFinished: countProc.run(Services.Paths.clipboardHistoryCommand.concat("count"))
    }

    BarUi.WidgetActions {
        anchors.fill: parent
        bar: root.bar
        instance: root.instance
        rows: Services.WidgetCatalog.actionsFor("clipboard")
        builtins: ({ open: () => Services.Actions.clipboard(), clear: () => root.clearHistory() })
    }
}
