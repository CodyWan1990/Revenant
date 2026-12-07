pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import "." as Services
import "../lib" as Lib

/// Image clipboard history, beside the CopyQ text history. scripts/clipboard/clip-image-watch.py waits for the CLIPBOARD owner to
/// change and saves offered images in `dir`; this re-lists `dir` when it says
/// "changed". Files are "<epoch ms>-<hash>.<ext>", so name order is age order.
///
/// `dir` is in Paths.runtimeDir, like CopyQ's private store: per user, 0700, in RAM
/// and gone at logout. Not started under scripts/dev/run-qs-tests.sh (I3SHELL_TEST),
/// where it would record the real session's clipboard.
QtObject {
    id: root

    readonly property bool testing: !!Quickshell.env("I3SHELL_TEST")
    readonly property string dir: Services.Paths.runtimeDir
        + "/" + Services.Paths.shellName + "-clip-images"
    readonly property int limit: 40

    /// [{ path, time (ms since epoch), mime, optional width and height }], newest first.
    property var entries: []

    function refresh() { internal.lister.defer("", [root.dir]); }

    /// Put an entry back on the clipboard. The watcher sees its own hash at
    /// the front and leaves the history alone, or moves an older one forward.
    function copy(entry) {
        // xclip forks to serve the selection; detached, so nothing waits on it.
        Quickshell.execDetached(["xclip", "-selection", "clipboard", "-t", entry.mime, "-i", entry.path]);
    }

    function remove(entry) {
        entries = entries.filter(e => e.path !== entry.path);
        Quickshell.execDetached(["rm", "-f", "--", entry.path]);
    }

    function clear() {
        entries = [];
        Quickshell.execDetached(["sh", "-c", 'rm -f -- "$1"/*', "sh", dir]);
    }

    readonly property QtObject internal: QtObject {
        id: internal
        property Process watcher: Process {
            running: !root.testing
            command: ["python3", Services.Paths.script("clipboard/clip-image-watch.py"), root.dir, String(root.limit)]
            stdout: SplitParser {
                onRead: line => { if (line === "ready" || line === "changed") root.refresh(); }
            }
            stderr: SplitParser { onRead: line => console.warn("clip-image-watch:", line) }
            // A crash or a lost X connection: try again, not in a tight loop.
            // Exit 3 means python-xlib is missing: retrying can't help.
            onExited: code => {  // qmllint disable signal-handler-parameters
                if (code === 3) console.warn("ClipImages: image history is off until python-xlib is installed");
                else if (!root.testing) internal.restart.start();
            }
        }

        property Timer restart: Timer {
            interval: 5000
            onTriggered: internal.watcher.running = true
        }

        property Lib.JsonScript lister: Lib.JsonScript {
            script: "clipboard/clip-image-list.py"
            onSucceeded: result => root.entries = result.entries
            onFailed: message => console.warn("ClipImages:", message)
        }
    }
}
