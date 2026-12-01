import QtQuick
import Quickshell
import Quickshell.Io
import "components" as Components
import "components/bar" as BarUi
import "lib" as Lib
import "widgets" as Widgets

/// Two bars share one fake daemon. Performance deliberately finishes slowly.
ShellRoot {
    id: root
    property int failures: 0
    property int step: 0
    property int ticks: 0
    readonly property string home: Quickshell.env("HOME")
    readonly property var options: ({ type: "powerProfile", onScroll: "cycle", showName: true })

    function check(ok, message) {
        if (ok) console.warn("  ok: " + message);
        else { console.warn("FAIL: " + message); failures++; }
    }
    function read(file) { file.reload(); return file.text().trim(); }
    function labels(a, b) { return a.text + " / " + b.text; }
    function wheel(widget, delta) {
        widget.children.find(item => item instanceof BarUi.WidgetActions).wheelDelta(delta, Date.now());
    }
    function pickBalanced(widget) {
        // Invoke the real popup row's handler without opening a window or starting click-watch.
        const popup = widget.resources.find(item => item instanceof Components.WidgetPopup);
        const column = popup.contentData.find(item => item instanceof Column);
        const row = column.children.find(item => item.modelData?.id === "balanced");
        row.children.find(item => item instanceof MouseArea).clicked(null);
    }

    BarUi.PreviewBar { id: sampleBar }
    Widgets.PowerProfile { id: sample; bar: sampleBar; instance: root.options }
    Component { id: widget; Widgets.PowerProfile { instance: root.options } }
    Loader { id: first; active: false; sourceComponent: widget }
    Loader { id: second; active: false; sourceComponent: widget }

    FileView { id: state; path: root.home + "/power-profile"; blockLoading: true; printErrors: false }
    FileView { id: writes; path: root.home + "/power-profile-writes"; blockLoading: true; printErrors: false }
    FileView { id: reads; path: root.home + "/power-profile-reads"; blockLoading: true; printErrors: false }
    Lib.QueuedProcess { id: releaseReads }

    function advance() {
        ticks++;
        const a = first.item;
        const b = second.item;
        if (step === 0) {
            if (ticks < 5) return;
            wheel(sample, 120);
            sample.set("performance");
        } else if (step === 1) {
            if (ticks < 5) return;
            check(sample.text === "Balanced" && !read(reads) && !read(writes), "preview alone shows Balanced and runs no power command");
            releaseReads.run(["touch", home + "/power-profile-release-burst", home + "/power-profile-release-rollback"]);
            first.active = second.active = true;
        } else if (step === 2) {
            if (labels(a, b) !== "Balanced / Balanced" && ticks < 40) return;
            check(labels(a, b) === "Balanced / Balanced", "both bars read the initial Balanced profile");
            check(read(reads) === "get", "the two bars share one initial poll");
            wheel(a, 120);
            check(a.profile === "balanced" && b.profile === "balanced", "both confirmed labels stay Balanced during the delayed write");
            check(sample.text === "Balanced", "preview keeps its sample label while live bars change");
        } else if (step === 3) {
            if (ticks < 2) return;
            pickBalanced(b);
            check(labels(a, b) === "Balanced / Balanced", "popup choice on B updates both labels (" + labels(a, b) + ")");
        } else if (step === 4) {
            const order = read(writes).replace(/\n/g, " → ");
            if (order.split(" → ").length < 2 && ticks < 40) return;
            const actual = read(state);
            check(actual === "balanced" && order === "performance → balanced" && labels(a, b) === "Balanced / Balanced",
                "latest explicit popup choice wins: daemon=" + actual + ", labels=" + labels(a, b) + ", writes=" + order);
            // Start a second burst only if the first ended at Balanced on both bars.
            if (actual !== "balanced" || labels(a, b) !== "Balanced / Balanced") { finish(); return; }
            wheel(a, 120);
            wheel(b, -120);
            check(labels(a, b) === "Balanced / Balanced", "wheel down on B steps from A's optimistic Performance back to Balanced (" + labels(a, b) + ")");
        } else if (step === 5) {
            const order = read(writes).split("\n");
            if ((order.length < 4 || read(reads).split("\n").length < 3) && ticks < 40) return;
            check(order.slice(2).join(",") === "performance,balanced" && read(state) === "balanced" && labels(a, b) === "Balanced / Balanced",
                "cross-bar wheel reversal also settles on Balanced");
            first.active = second.active = false;
        } else if (step === 6) {
            releaseReads.run(["touch", home + "/power-profile-limited"]);
        } else if (step === 7) {
            first.active = true;
        } else {
            const count = read(reads).split("\n").length;
            if (count < 4 && ticks < 40) return;
            check(count === 4, "after removing both bars, adding a live bar starts polling again with one fresh read");
            check(a.profiles.map(p => p.id).join() === "balanced", "a missing daemon profile is not selectable");
            a.set("performance");
            wheel(a, 120);
            check(a.profile === "balanced" && a.profiles.length === 1 && read(writes).split("\n").length === 4,
                "direct and wheel requests cannot select an unsupported profile");
            finish();
            return;
        }
        step++;
        ticks = 0;
    }
    function finish() {
        timer.stop();
        console.warn(failures === 0 ? "RESULT: all cross-bar power profile tests passed"
                                    : "RESULT: " + failures + " cross-bar power profile test(s) FAILED");
    }
    Timer { id: timer; interval: 50; running: true; repeat: true; onTriggered: root.advance() }
}
