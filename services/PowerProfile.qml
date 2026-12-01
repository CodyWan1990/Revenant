pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import "../lib" as Lib

/// power-profiles-daemon has one profile, even when several bars show it.
QtObject {
    id: root

    readonly property var profiles: [
        { id: "performance", name: "Performance", hint: "Highest clocks, most power" },
        { id: "balanced", name: "Balanced", hint: "Balances speed and power use" },
        { id: "power-saver", name: "Power saver", hint: "Lower clocks, quieter fans" }
    ]
    readonly property var availableProfiles: profiles.filter(p => supported.includes(p.id))
    property var supported: []
    property string profile: ""
    property string requested: ""
    property string error: ""
    property int watchers: 0
    readonly property string pendingText: requested ? "Applying " + nameOf(requested) + "…" : ""

    function nameOf(id) { return profiles.find(p => p.id === id)?.name ?? "Unknown"; }
    function watch(active) { watchers += active ? 1 : -1; }

    function set(id) {
        if (!supported.includes(id)) return;
        // The confirmed profile can be the target of a reversal while a write is pending.
        error = "";
        requested = id;
        backend.run(backend.cli.concat(["set", id]));
    }

    property Timer poll: Timer {
        interval: 15000
        running: root.watchers > 0
        repeat: true
        triggeredOnStart: true
        onTriggered: if (!backend.busy) backend.run(backend.cli.concat(["list"]))
    }

    property Lib.QueuedProcess backend: Lib.QueuedProcess {
        id: backend
        keepAll: true
        readonly property string executable: Quickshell.env("I3SHELL_TEST")
            ? Quickshell.env("PATH").split(":")[0] + "/powerprofilesctl" : "powerprofilesctl"
        readonly property var cli: ["env", "LC_ALL=C", "timeout", "10", executable]
        stdout: StdioCollector { id: result }

        onFinished: (code, argv) => {
            const operation = argv[backend.cli.length];
            if (operation === "list") {
                root.supported = code === 0 ? result.text.split("\n").map(line =>
                    line.match(/^\*?\s*(performance|balanced|power-saver):\s*$/)?.[1]).filter(id => id) : [];
                if (!root.supported.length) root.profile = "unavailable";
                // A choice made while the list was refreshing may have disappeared.
                backend.queue = backend.queue.filter(job => root.supported.includes(job[job.length - 1]));
                if (root.requested && !root.supported.includes(root.requested))
                    root.error = root.nameOf(root.requested) + " is no longer available.";
            } else if (operation === "set") {
                const target = argv[argv.length - 1];
                if (code !== 0 && !backend.queue.length && target === root.requested)
                    root.error = "Could not apply " + root.nameOf(target) + ".";
            }
            // Finish all queued writes before reading back the final profile.
            if (backend.queue.length > 0) return;
            if (operation !== "get") {
                if (root.supported.length || root.requested) backend.run(backend.cli.concat(["get"]));
                return;
            }
            const actual = result.text.trim();
            root.profile = code === 0 && root.supported.includes(actual) ? actual : "unavailable";
            if (root.requested && root.profile !== root.requested && !root.error)
                root.error = "Could not confirm " + root.nameOf(root.requested) + ".";
            root.requested = "";
        }
    }
}
