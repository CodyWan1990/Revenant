import QtQuick
import Quickshell
import "lib/BarState.js" as BarState

/// Regression test for lib/BarState.js: the bar's hover-feedback level, the
/// clickable-spot hit test, and the Workspaces label colour precedence.
/// Run with scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: shell
    property int failures: 0
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }

    // A widget: a click area on the left half, a wheel-only area over all of
    // it, a disabled click area and a hidden one on the right half.
    property Item widget: Item {
        width: 100; height: 30
        MouseArea { x: 0; width: 50; height: 30 }
        MouseArea { anchors.fill: parent; acceptedButtons: Qt.NoButton }
        Item {
            x: 50; width: 50; height: 30
            MouseArea { anchors.fill: parent; enabled: false }
            MouseArea { anchors.fill: parent; visible: false }
        }
    }

    readonly property var colours: ({ active: "active", urgent: "urgent", hover: "hover",
                                      visible: "visible", occupied: "occupied", vacant: "vacant" })
    function ws(flags, c) {
        const s = Object.assign({ focused: false, urgent: false, hovered: false,
                                  visible: false, occupied: false }, flags);
        return BarState.workspaceColor(s, c ?? colours);
    }

    Component.onCompleted: {
        console.warn("— feedbackLevel");
        check(BarState.feedbackLevel(true, false, false, false) === 0, "idle");
        check(BarState.feedbackLevel(true, true, false, false) === 1, "hovered");
        check(BarState.feedbackLevel(true, true, true, false) === 2, "pressed");
        check(BarState.feedbackLevel(true, false, false, true) === 2, "popup open");
        check(BarState.feedbackLevel(false, true, true, false) === 0, "not clickable: no feedback");
        check(BarState.feedbackLevel(false, false, false, true) === 2, "open popup shows even off the click spot");

        console.warn("— clickableAt");
        check(BarState.clickableAt(widget, 10, 10), "over the click area");
        check(!BarState.clickableAt(widget, 70, 10), "wheel-only, disabled and hidden areas don't count");
        check(!BarState.clickableAt(widget, 10, 40), "below the widget");
        check(!BarState.clickableAt(null, 0, 0), "no widget");

        console.warn("— workspaceColor");
        check(ws({ focused: true, urgent: true, hovered: true }) === "active", "focused wins");
        check(ws({ urgent: true, hovered: true }) === "urgent", "urgent beats hover");
        check(ws({ hovered: true, visible: true, occupied: true }) === "hover", "hover beats visible");
        check(ws({ hovered: true, occupied: true }, Object.assign({}, colours, { hover: null })) === "occupied",
              "hover colour unset: keeps the state colour");
        check(ws({ visible: true, occupied: true }) === "visible", "visible beats occupied");
        check(ws({ occupied: true }) === "occupied", "occupied");
        check(ws({}) === "vacant", "vacant");

        console.warn(failures === 0 ? "RESULT: all bar-state tests passed"
                                    : "RESULT: " + failures + " bar-state test(s) FAILED");
    }
}
