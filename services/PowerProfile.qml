pragma Singleton

import QtQuick
import Quickshell.Io
import "../lib" as Lib

/// power-profiles-daemon has one profile, even when several bars show it.
QtObject {
    id: root

    readonly property var profiles: [
        { id: "performance", name: "Performance", hint: "Highest clocks, most power" },
        { id: "balanced", name: "Balanced", hint: "The default" },
        { id: "power-saver", name: "Power saver", hint: "Lower clocks, quieter fans" }
    ]
    // The last request is shown immediately, then reconciled with the daemon.
    property string profile: ""
    property int watchers: 0

    function watch(active) { watchers += active ? 1 : -1; }

    function set(id) {
        profile = id;
        backend.run(backend.cli.concat(["set", id]));
    }

    property Timer poll: Timer {
        interval: 15000
        running: root.watchers > 0
        repeat: true
        triggeredOnStart: true
        onTriggered: if (!backend.busy) backend.refresh()
    }

    property Lib.QueuedProcess backend: Lib.QueuedProcess {
        id: backend
        readonly property var cli: ["timeout", "10", "powerprofilesctl"]
        function refresh() { run(cli.concat(["get"])); }
        stdout: StdioCollector { id: result }

        onFinished: (code, argv) => {
            const isSet = argv[backend.cli.length] === "set";
            if (isSet && code !== 0)
                console.warn("PowerProfile: could not set", argv[argv.length - 1], "(exit", code + ")");
            // A queued write supersedes this reply, including a stale get.
            if (backend.queue.length > 0) return;
            if (isSet) backend.refresh();   // Confirm even after a rejected write.
            else {
                const actual = result.text.trim();
                root.profile = code === 0 && root.profiles.some(p => p.id === actual) ? actual : "unavailable";
            }
        }
    }
}
