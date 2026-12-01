import QtQuick
import Quickshell
import Quickshell.Io
import "../services" as Services
import "../components/bar" as BarUi

/// Clipboard history count (clipmenu 7), like polybar's clipboard module.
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

    // clipdel's dry run prints one line per stored clip; it's a tiny C binary
    // reading the mmap'd store, so polling it is cheap.
    Process {
        id: countProc
        command: ["sh", "-c", "pgrep -x clipmenud >/dev/null || { echo off; exit; }; clipdel '.' | wc -l"]
        stdout: StdioCollector {
            onStreamFinished: {
                let t = this.text.trim();
                root.running = t !== "off";
                root.count = parseInt(t) || 0;
            }
        }
    }
    Timer {
        interval: (root.instance.intervalSec ?? 2) * 1000
        running: !root.preview
        repeat: true
        triggeredOnStart: true
        onTriggered: countProc.running = true
    }

    Timer { id: disarm; interval: 3000; onTriggered: root.armed = false }

    function clearHistory() {
        if (!armed) { armed = true; disarm.restart(); return; }
        armed = false;
        disarm.stop();
        Quickshell.execDetached(["clipdel", "-d", ".*"]);
        count = 0;
    }

    BarUi.WidgetActions {
        anchors.fill: parent
        bar: root.bar
        instance: root.instance
        rows: Services.WidgetCatalog.actionsFor("clipboard")
        builtins: ({ open: () => Services.Actions.clipboard(), clear: () => root.clearHistory() })
    }
}
