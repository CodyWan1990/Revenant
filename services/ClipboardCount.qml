pragma Singleton

import QtQuick
import Quickshell.Io
import "." as Services
import "../lib" as Lib

/// One CopyQ count for all live clipboard widgets, at the shortest interval.
QtObject {
    id: root

    property int count: 0
    property bool available: true
    property var intervals: new Map()
    readonly property int interval: intervals.size ? Math.min(...intervals.values()) : 0

    function watch(widget, intervalMs) {
        const next = new Map(intervals);
        if (intervalMs > 0) next.set(widget, intervalMs);
        else next.delete(widget);
        intervals = next;
    }

    function refresh() {
        if (interval > 0) counter.run(Services.Paths.clipboardHistoryCommand.concat("count"));
    }

    readonly property Lib.QueuedProcess counter: Lib.QueuedProcess {
        id: counter
        stdout: StdioCollector { id: output }
        onFinished: code => {
            root.available = code === 0;
            root.count = root.available ? Number(output.text.trim()) || 0 : 0;
        }
    }

    readonly property Timer poll: Timer {
        interval: root.interval
        running: interval > 0
        repeat: true
        triggeredOnStart: true
        onTriggered: if (!counter.busy) root.refresh()
    }
}
