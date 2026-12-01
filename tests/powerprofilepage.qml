import QtQuick
import Quickshell
import Quickshell.Io
import "components" as Components
import "lib" as Lib
import "panels/settings/pages" as Pages
import "services" as Services

/// Use the real page cursor while the fake daemon delays the first write.
ShellRoot {
    id: root
    readonly property string home: Quickshell.env("HOME")
    property int failures: 0
    property int ticks: 0
    property var choice: null
    property int phase: 0

    FloatingWindow {
        implicitWidth: 900
        implicitHeight: 800
        visible: true
        Pages.ScreenPowerPage { id: page }
    }
    FileView { id: state; path: root.home + "/power-profile"; blockLoading: true; printErrors: false }
    FileView { id: writes; path: root.home + "/power-profile-writes"; blockLoading: true; printErrors: false }
    Lib.QueuedProcess { id: releaseRead }

    function check(ok, message) {
        if (ok) console.warn("  ok: " + message);
        else { console.warn("FAIL: " + message); failures++; }
    }
    function advance() {
        if (++ticks > 100) {
            timer.stop();
            console.warn("RESULT: power profile page FAILED — timed out waiting for the profile choice or confirmation");
            return;
        }
        const profile = Services.PowerProfile;
        if (!choice) {
            if (profile.profile !== "balanced") return;
            const at = page.nav.stops.findIndex(stop => stop.item.objectName === "powerProfileChoice");
            if (at < 0) return;
            choice = page.nav.stops[at].item;
            page.setCursor(at);
            page.adjust(-1);
            check(profile.requested === "performance", "Left requests Performance from Balanced");
            check(choice.valueAt(choice.activeIndex) === "balanced", "the selected segment stays daemon-confirmed during the first write");
            page.adjust(1);
            check(profile.requested === "balanced", "Right reverses the pending Performance request: " + profile.requested);
            check(choice.valueAt(choice.activeIndex) === "balanced", "the segment stays confirmed during the reversal");
            releaseRead.run(["touch", home + "/power-profile-release-burst", home + "/power-profile-release-rollback"]);
            return;
        }
        if (profile.requested) return;
        writes.reload();
        state.reload();
        const order = writes.text().trim().split("\n").join(",");
        const actual = state.text().trim();
        if (phase === 0) {
            check(order === "performance,balanced", "the fake received ordered writes: " + order);
            check(actual === "balanced" && choice.valueAt(choice.activeIndex) === "balanced" && !profile.error,
                "readback and the selected segment agree on Balanced without error: daemon=" + actual + ", error=" + profile.error);
            releaseRead.run(["touch", home + "/power-profile-mismatch"]);
            phase++;
            return;
        }
        if (phase === 1) {
            if (releaseRead.busy) return;
            choice.selected("performance");  // The delayed write fails.
            choice.selected("power-saver");  // The write succeeds but the daemon stays Balanced.
            phase++;
            return;
        }
        if (order.split(",").length < 4) return;
        const errorLine = choice.parent.children.find(item => item instanceof Components.StatusLine && item.kind === "error");
        check(order === "performance,balanced,performance,power-saver", "the fake received both conflicting writes: " + order);
        check(actual === "balanced" && choice.valueAt(choice.activeIndex) === "balanced",
            "successful-but-unapplied Power saver leaves Balanced selected");
        check(errorLine?.visible && errorLine.text === "Could not confirm Power saver.",
            "the visible error names the final unconfirmed request: " + errorLine?.text);
        timer.stop();
        console.warn(failures ? "RESULT: power profile page FAILED" : "RESULT: all power profile page tests passed");
    }
    Timer { id: timer; interval: 50; running: true; repeat: true; onTriggered: root.advance() }
}
