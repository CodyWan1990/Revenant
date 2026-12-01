pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import ".." as Services

/// Session-lifetime bridge. DPMS stays in Session; machine profiles in PowerProfile.
QtObject {
    id: root

    readonly property var device: Quickshell.env("I3SHELL_TEST") ? null : UPower.displayDevice
    readonly property string source: device?.ready ? (UPower.onBattery ? "battery" : "ac") : "unknown"
    readonly property bool hasBattery: device?.ready === true && device.isLaptopBattery && device.isPresent
    readonly property var battery: hasBattery ? device : null
    // Only a numeric 0 opts in. Stale delays and other unsupported values use the default.
    readonly property bool neverOnAc: Services.Settings.idleAcMinutes === 0
    readonly property bool neverOnBattery: Services.Settings.idleBatteryMinutes === 0
    readonly property bool inhibitIdle: source === "ac" ? neverOnAc : source === "battery" && neverOnBattery
    readonly property string lidAction: Services.Settings.lidAction === "ignore" ? "ignore" : "default"
    readonly property bool optedIn: neverOnAc || neverOnBattery || lidAction !== "default"
    readonly property bool wanted: Services.Settings.ready && (pageShown || optedIn)
    readonly property var request: ({
        revision: revision,
        source: source,
        inhibitIdle: inhibitIdle,
        lid: lidAction
    })
    readonly property var status: snapshot?.revision === revision && wanted ? snapshot : null
    readonly property bool lidPresent: lastLidPresent
    property bool lastLidPresent: false
    property var snapshot: null
    property string error: ""
    property int revision: 0
    property bool pageShown: false
    property bool stopping: false
    property bool started: false
    property int sent: -1

    function setPageShown(shown: bool): void {
        pageShown = shown;
        if (shown && error && !worker.running && !stopping) invalidate();
    }

    function invalidate(): void {
        revision++;
        error = "";
        Qt.callLater(root.sync);
    }
    onNeverOnAcChanged: invalidate()
    onNeverOnBatteryChanged: invalidate()
    onLidActionChanged: invalidate()
    onSourceChanged: invalidate()
    onWantedChanged: invalidate()

    Component.onCompleted: Qt.callLater(root.sync)

    function sync(): void {
        if (!wanted) {
            watchdog.stop();
            snapshot = null;
            lastLidPresent = false;
            if (worker.running && !stopping) {
                stopping = true;
                worker.running = false;
            }
            return;
        }
        if (stopping || error) return;
        if (!worker.running) {
            worker.running = true;
            watchdog.restart();
        } else if (started && sent !== revision) {
            sent = revision;
            worker.write(JSON.stringify(request) + "\n");
            watchdog.restart();
        }
    }

    property Timer watchdog: Timer {
        interval: 8000
        onTriggered: {
            root.error = "The sleep policy worker did not respond.";
            root.snapshot = null;
            root.lastLidPresent = false;
            if (worker.running) worker.signal(9);
        }
    }

    property Process worker: Process {
        id: worker
        command: ["/usr/bin/python3", "-B", Services.Paths.script("system/sleep-policy.py")]
        stdinEnabled: true
        onStarted: {
            root.started = true;
            root.sync();
        }
        stdout: SplitParser {
            onRead: line => {
                try {
                    const report = JSON.parse(line);
                    if (report.revision !== root.revision || !root.wanted || root.error) return;
                    watchdog.restart();
                    root.snapshot = report;
                    root.lastLidPresent = report.lidPresent === true;
                } catch (err) {
                    console.warn("SleepPolicy: unreadable worker status", err);
                }
            }
        }
        stderr: SplitParser { onRead: data => console.warn("SleepPolicy:", data) }
        onExited: code => { // qmllint disable signal-handler-parameters
            const unexpected = !root.stopping;
            root.started = root.stopping = false;
            root.sent = -1;
            root.snapshot = null;
            root.lastLidPresent = false;
            watchdog.stop();
            if (root.wanted && unexpected && !root.error) root.error = "The sleep policy worker exited (" + code + ").";
            Qt.callLater(root.sync);
        }
    }
}
