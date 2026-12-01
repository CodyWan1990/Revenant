import QtQuick
import Quickshell
import Quickshell.Io
import "components/bar" as BarUi
import "lib" as Lib
import "widgets" as Widgets
import "services" as Services

/// The slow Performance write must not overtake a later Balanced request.
/// tests/bin/powerprofilesctl keeps independent fake daemon state in $HOME.
ShellRoot {
    id: root
    property int failures: 0
    property int step: 0
    property int ticks: 0

    readonly property string home: Quickshell.env("HOME")

    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }
    function read(file) { file.reload(); return file.text().trim(); }

    Widgets.PowerProfile {
        id: widget
        instance: ({ type: "powerProfile", onScroll: "cycle", showName: true })
    }
    FileView { id: state; path: root.home + "/power-profile"; blockLoading: true; printErrors: false }
    FileView { id: writes; path: root.home + "/power-profile-writes"; blockLoading: true; printErrors: false }
    FileView { id: reads; path: root.home + "/power-profile-reads"; blockLoading: true; printErrors: false }
    Lib.QueuedProcess { id: releaseRead }
    function release(name) { releaseRead.run(["touch", home + "/power-profile-release-" + name]); }

    function advance() {
        ticks++;
        if (step === 0) {
            if (widget.profile !== "balanced" && ticks < 40) return;
            check(widget.text === "Balanced", "initial daemon profile is Balanced");
            check(Services.PowerProfile.availableProfiles?.map(p => p.id).join() === "performance,balanced,power-saver",
                "only profile headings from list become choices");
            const actions = widget.children.find(item => item instanceof BarUi.WidgetActions);
            actions.wheelDelta(120, 0);
            actions.wheelDelta(-120, 10);
            check(widget.text === "Balanced", "rapid scroll reversal immediately shows Balanced");
        } else if (step === 1) {
            const order = read(writes).split("\n").join(",");
            const count = read(reads).split("\n").length;
            if ((order.split(",").length < 2 || count < 2) && ticks < 40) return;
            const applied = read(state);
            check(applied === "balanced", "final daemon profile is Balanced (" + applied + "; writes: " + order + ")");
            check(widget.text === "Balanced", "final UI matches the daemon (" + widget.text + ")");
            check(count === 2, "a fresh daemon read follows the write burst (reads: " + count + ")");
            widget.set("power-saver");   // Same path as the popup; the fake rejects it.
            release("burst");
        } else if (step === 2) {
            const count = read(reads).split("\n").length;
            if (count < 3 && ticks < 40) return;
            check(count === 3 && widget.profile === "balanced" && Services.PowerProfile.requested === "power-saver",
                "an unconfirmed request is separate from the actual profile (" + widget.text + ")");
            release("rollback");
        } else {
            if ((widget.text !== "Balanced" || Services.PowerProfile.requested) && ticks < 40) return;
            check((Services.PowerProfile.error ?? "").includes("Power saver"), "the rejected profile is reported");
            check(widget.text === "Balanced" && read(state) === "balanced",
                "a rejected set rolls the UI back to the daemon's Balanced (" + widget.text + ")");
            timer.stop();
            console.warn(failures === 0 ? "RESULT: all power profile tests passed"
                                        : "RESULT: " + failures + " power profile test(s) FAILED");
        }
        step++;
        ticks = 0;
    }

    Timer { id: timer; interval: 50; running: true; repeat: true; onTriggered: root.advance() }
}
