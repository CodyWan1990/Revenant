import QtQuick
import Quickshell
import Quickshell.Io
import "services" as Services
import "widgets" as Widgets

ShellRoot {
    id: root
    readonly property string home: Quickshell.env("HOME")
    property int steps: 0
    property int ticks: 0
    property int capsChanges: 0

    Connections {
        target: Services.KeyboardState
        function onCapsToggled() { root.capsChanges++; }
    }

    Item {
        QtObject { id: previewBar; readonly property bool preview: true }
        Widgets.Keyboard { id: sample; bar: previewBar }
        Loader {
            id: live
            active: false
            sourceComponent: Item {
                property alias first: first
                property alias second: second
                Widgets.Keyboard { id: first; instance: ({ layouts: "us,ca", capsOsd: false }) }
                Widgets.Keyboard { id: second; instance: ({ capsOsd: false }) }
            }
        }
    }

    FileView { id: lockLog; path: root.home + "/xset.log"; blockAllReads: true; printErrors: false }
    FileView { id: layoutLog; path: root.home + "/setxkbmap.log"; blockAllReads: true; printErrors: false }
    Process {
        id: seedLocks
        command: ["sh", "-c", "printf 'Caps Lock: on Num Lock: on\n' > \"$HOME/keyboard-locks\""]
        onExited: {
            live.active = true;
            root.steps = 2;
        }
    }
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
                if (++root.ticks > 120) throw new Error("timed out at step " + root.steps);
                const state = Services.KeyboardState;
                if (root.steps === 0) {
                    lockLog.reload();
                    check(state.viewers === 0 && sample.layout === "us" && !lockLog.text().trim(),
                          "preview shows sample data without a poll");
                    root.steps++;
                    seedLocks.running = true;
                } else if (root.steps === 1) {
                    return;
                } else if (root.steps === 2) {
                    if (!state.ready || state.layout !== "us") return;
                    lockLog.reload();
                    layoutLog.reload();
                    check(lockLog.text().trim() === "q" && layoutLog.text().trim() === "-query",
                          "two widgets share one lock and one layout query");
                    check(live.item.first.caps && live.item.second.num && root.capsChanges === 0,
                          "both widgets see the initial locks without a change notification");
                    live.item.first.cycle(1);
                    check(live.item.second.layout === "ca" && sample.layout === "us",
                          "changing layout updates the other live widget and leaves preview data alone");
                    Quickshell.execDetached(["sh", "-c", "printf '' > \"$HOME/keyboard-locks\""]);
                    root.steps++;
                } else {
                    if (state.caps) return;
                    check(root.capsChanges === 1 && !live.item.second.num, "one Caps Lock change reaches both widgets");
                    live.active = false;
                    check(state.viewers === 0 && !state.locks.running && !state.layouts.running,
                          "polls stop after both live widgets close");
                    stop();
                    console.warn("RESULT: all keyboard tests passed");
                }
            } catch (error) {
                stop();
                console.warn("RESULT: keyboard tests FAILED:", error);
            }
        }
    }
}
