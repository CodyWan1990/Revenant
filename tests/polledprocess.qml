import QtQuick
import Quickshell
import "lib" as Lib

/// Regression test for lib/PolledProcess: turning `running` on polls at once,
/// not an interval later (Settings → Password prompts showed stale status for
/// 3 s after reopening). Run with scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: root
    property int outputs: 0

    Lib.PolledProcess {
        id: poll
        running: false
        interval: 60000
        command: ["echo", "hi"]
        onOutput: text => root.outputs++
    }

    Component.onCompleted: poll.running = true
    Timer {
        interval: 2000
        running: true
        onTriggered: {
            const ok = root.outputs === 1;
            console.warn(ok ? "  ok: starting a stopped poll runs it at once"
                            : "FAIL: starting a stopped poll ran it " + root.outputs + " time(s) in 2 s");
            console.warn(ok ? "RESULT: all polled-process tests passed" : "RESULT: 1 polled-process test(s) FAILED");
        }
    }
}
