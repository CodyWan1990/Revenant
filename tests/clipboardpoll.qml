import QtQuick
import Quickshell
import Quickshell.Io
import "services" as Services
import "widgets" as Widgets

ShellRoot {
    id: root
    property int step: 0
    property int ticks: 0

    Item {
        QtObject { id: previewBar; readonly property bool preview: true }
        Widgets.Clipboard { id: sample; bar: previewBar }
        Loader { id: fast; active: false; sourceComponent: Widgets.Clipboard { instance: ({ intervalSec: 5 }) } }
        Loader { id: slow; active: false; sourceComponent: Widgets.Clipboard { instance: ({ intervalSec: 15 }) } }
    }
    FileView {
        id: calls
        path: Services.Paths.home + "/clipboard-poll.log"
        blockAllReads: true
        printErrors: false
    }
    FileView { id: off; path: Services.Paths.home + "/clipboard-off"; blockWrites: true; printErrors: false }
    function check(condition, message) {
        if (!condition) throw new Error(message);
        console.warn("  ok:", message);
    }
    Timer {
        interval: 50
        repeat: true
        running: true
        onTriggered: {
            try {
                if (++root.ticks > 100) throw new Error("timed out at step " + root.step);
                const state = Services.ClipboardCount;
                calls.reload();
                if (root.step === 0) {
                    check(!calls.text().trim() && state.interval === 0 && sample.count === 12,
                          "the preview displays a sample without polling");
                    fast.active = true;
                    slow.active = true;
                    root.step++;
                    return;
                }
                if (root.step === 1) {
                    if (fast.item.count !== 7 || slow.item.count !== 7) return;
                    check(state.interval === 5000 && calls.text().trim() === "count",
                          "two widgets share one count at the shortest configured interval");
                    fast.active = false;
                    check(state.interval === 15000, "removing the faster widget restores the slower interval");
                    slow.item.clearHistory();
                    slow.item.clearHistory();
                    root.step++;
                    return;
                }
                if (root.step === 2) {
                    if (slow.item.count !== 0) return;
                    check(calls.text().trim().startsWith("count\nclear\ncount"),
                          "clearing history immediately refreshes the shared count");
                    off.setText("off\n");
                    state.refresh();
                    root.step++;
                    return;
                }
                if (root.step === 3) {
                    if (slow.item.running) return;
                    check(slow.item.visible && slow.item.text === "off", "the unavailable server shows an off label");
                    slow.item.instance = { intervalSec: 15, hideWhenOff: true };
                    check(!slow.item.visible, "hide when off still hides an unavailable clipboard");
                    off.setText("");
                    state.refresh();
                    root.step++;
                    return;
                }
                if (!slow.item.running) return;
                check(slow.item.visible, "the widget returns when the clipboard server recovers");
                slow.active = false;
                check(state.interval === 0 && !state.poll.running, "the last live widget stops the poll");
                stop();
                console.warn("RESULT: all clipboard poll tests passed");
            } catch (error) {
                stop();
                console.warn("RESULT: clipboard poll tests FAILED:", error);
            }
        }
    }
}
