import QtQuick
import Quickshell
import "services" as Services
import "components" as Components

/// Regression test for the shared selection pieces: SegmentedControl's
/// active index and keyboard surface, InteractiveListRow's defaults, and
/// Colors.textOn (text on a solid fill).
/// Run with scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: root
    property int failures: 0
    property var picked: []
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }

    FloatingWindow {
        implicitWidth: 400; implicitHeight: 200
        Column {
            width: 400
            Components.SegmentedControl {
                id: seg
                model: ["left", "center", "right"]
                currentValue: "center"
                onSelected: value => { root.picked = root.picked.concat([value]); currentValue = value; }
            }
            Components.SegmentedControl {
                id: objSeg
                valueRole: "value"
                textRole: "text"
                model: [{ value: "a", text: "Alpha" }, { value: "b", text: "Beta" }]
                currentValue: "missing"
            }
            Components.InteractiveListRow { id: row; width: 100; height: 30 }
        }
    }

    function sameColor(a, b) {
        return Math.abs(a.r - b.r) < 0.002 && Math.abs(a.g - b.g) < 0.002 && Math.abs(a.b - b.b) < 0.002;
    }

    function run() {
        check(seg.activeIndex === 1 && seg.textAt(1) === "Center", "a string model finds its value and capitalises it");
        seg.keyAdjust(1);
        check(root.picked.join() === "right" && seg.activeIndex === 2, "Right selects the next segment");
        seg.keyActivate();
        check(root.picked.join() === "right,left", "Enter wraps to the first one");
        check(objSeg.activeIndex === -1 && objSeg.currentIndex() === 0,
              "an unknown value marks no segment, and keys start from the first");
        check(objSeg.textAt(1) === "Beta" && objSeg.valueAt(1) === "b", "an object model uses its roles");

        check(sameColor(row.accentColor, Services.Colors.accent), "rows mark the selection in the theme accent");
        check(sameColor(row.selectedColor, Services.Ui.menuSelectionColor)
              && sameColor(row.hoverColor, Services.Ui.menuHoverColor), "rows use the menu selection and hover colours");
        check(row.idleColor.a === 0, "an idle row is see-through");

        const white = Qt.rgba(1, 1, 1, 1), black = Qt.rgba(0, 0, 0, 1);
        check(Math.abs(Services.Colors.contrast(white, black) - 21) < 0.01, "white on black is 21:1");
        const fill = Services.Colors.red;
        const text = Services.Colors.textOn(fill);
        check(Services.Colors.contrast(text, fill) >= Services.Colors.contrast(
                  sameColor(text, Services.Colors.foreground) ? Services.Colors.background : Services.Colors.foreground, fill),
              "textOn picks the theme colour that reads better on red");

        console.warn(failures === 0 ? "RESULT: all selection tests passed"
                                    : "RESULT: " + failures + " selection test(s) FAILED");
    }

    Timer { interval: 300; running: true; onTriggered: root.run() }
}
