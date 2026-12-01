//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Io
import "services" as Services
import "panels" as Panels

/// Real key events in the widget options editor (Settings → Bar → Widgets →
/// Options), for the new row types: a user widget with a format, parts,
/// threshold and action row is written to the sandbox's widgets folder,
/// added to the bar, and driven through the Settings window like a user
/// would: arrows to every stop (↺ included), h/l and Shift for ±10 on the
/// levels, chips toggled and reordered, a token chip put into the field,
/// the action's panel / page / command, Delete and vim x to reset. Checks
/// what got saved.
///
/// Needs the QtTest QML module (TestCase.keyClick; Debian:
/// qml6-module-qttest); without it the test says so and passes.
/// Run with scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: root
    property int failures: 0
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }

    Panels.SettingsWindow { id: settings; closeOnFocusLoss: false }

    readonly property var spec: ({
        name: "Key test", icon: "help", about: "Rows for the key test.",
        options: [
            { key: "fmt", label: "Text", type: "format", engine: "template", fallback: "{pct}",
              choices: [{ value: "{pct}", label: "Usage" }, { value: "{pct} {temp}", label: "Both" }],
              tokens: [{ token: "pct", label: "Usage", sample: "12%" }, { token: "temp", label: "Heat", sample: "40" }] },
            { key: "shown", label: "Show", type: "parts", store: "array", reorderable: true, min: 1,
              parts: [{ value: "a", label: "A" }, { value: "b", label: "B" }, { value: "c", label: "C" }],
              fallback: ["a", "b"] },
            { key: "levels", label: "Levels", type: "threshold", keys: { warn: "tw", high: "th", crit: "tc" },
              fallback: { warn: 60, high: 80, crit: 90 }, from: 0, to: 100, unit: "%" },
            { key: "onLeft", label: "Left click", type: "action", gesture: "left", fallback: "none",
              builtins: [{ value: "pop", label: "Show it" }] }
        ]
    })
    readonly property string widgetQml: "import QtQuick\nItem { property var bar: null; property var instance: ({}); implicitWidth: 20 }\n"

    Process {
        id: writer
        command: ["sh", "-c", 'd="$1/widgets/keytest" && mkdir -p "$d" && printf %s "$2" > "$d/widget.json" && printf %s "$3" > "$d/Widget.qml"',
                  "sh", Services.Paths.configDir, JSON.stringify(root.spec), root.widgetQml]
    }

    // ─── QtTest, made at run time so a missing module skips the test ───
    property var tc: null
    function makeTestCase() {
        try {
            tc = Qt.createQmlObject('import QtTest; TestCase { when: false; name: "widgeteditorkeys" }', settings.contentItem);
        } catch (error) {
            console.warn("  skip: real key events (QtTest QML module not installed: " + String(error).split("\n")[0] + ")");
        }
    }
    function key(k, modifiers) { tc.keyClick(k, modifiers ?? Qt.NoModifier); }
    function type(s) { for (const c of s) tc.keyClick(c); }

    property var page: null
    readonly property var editor: page?.activeNav ?? null
    property string widgetId: ""
    function saved() { return page.locate(widgetId)?.widget ?? {}; }
    function stop() { return editor?.nav.stops[editor.cursorIndex] ?? null; }
    function stopKey() { return stop()?.item.spec?.key ?? ""; }
    /// Arrow down (or up) until the cursor is on `key`'s sub-stop `sub`;
    /// false when it never gets there.
    function goTo(key, sub, dir) {
        for (let i = 0; i < 80; i++) {
            const s = stop();
            if (s && s.item.spec?.key === key && s.sub === sub)
                return true;
            root.key(dir === -1 ? Qt.Key_Up : Qt.Key_Down);
        }
        return false;
    }

    property int step: 0
    property var steps: [
        function () {
            makeTestCase();
            if (!tc) { step = steps.length - 1; return; }
            writer.running = true;
        },
        function () {
            if (writer.running) { step--; return; }
            Services.WidgetCatalog.rescanUser();
        },
        function () {
            if (!Services.WidgetCatalog.has("user:keytest")) { step--; return; }
            check(Services.WidgetCatalog.rows("user:keytest").length === 4, "the test widget's rows are listed");
            settings.openPage("bar_widgets");
        },
        function () {
            page = settings.loadedPage;
            page.add("left", "user:keytest");
            widgetId = page.editingId;
        },
        function () {
            check(editor !== null && editor.loc !== null, "its options editor opened");
            settings.contentItem.Window.window.requestActivate();
            tc.parent = settings.contentItem;
            key(Qt.Key_Right);
            check(settings.zone === "page" && stop()?.item.text === "\u2039 Back", "Right: into the editor, on Back");
        },
        function () {
            console.warn("— threshold");
            check(goTo("levels", 0), "Down reaches the yellow level");
            key(Qt.Key_Right);
            check(saved().tw === 61, "Right: +1 (" + saved().tw + ")");
            key(Qt.Key_Right, Qt.ShiftModifier);
            check(saved().tw === 71, "Shift+Right: +10 (" + saved().tw + ")");
            type("L");
            check(saved().tw === 81 && saved().th === 81 && (saved().tc ?? 90) === 90,
                "L: +10, and orange is pushed along, never crossed (" + [saved().tw, saved().th, saved().tc] + ")");
            key(Qt.Key_Left);
            check(saved().tw === 80 && saved().th === 81, "Left: -1");
            key(Qt.Key_Down);
            check(stopKey() === "levels" && stop().sub === 1, "Down: the orange level");
            key(Qt.Key_Down);
            key(Qt.Key_Down);
            const s = stop();
            check(s.item.spec?.key === "levels" && s.sub === s.item.controlStops, "…then red, then ↺ (a stop while changed)");
            key(Qt.Key_Return);
        },
        function () {
            check(saved().tw === undefined && saved().th === undefined && saved().tc === undefined, "Enter on ↺ resets every level");
            const s = stop();
            check(s?.item.spec?.key === "levels" && s.sub === 2, "the cursor stays on the row (red level), ↺ gone");
            key(Qt.Key_Right);
            check(saved().tc === 91, "Right on red: +1");
            key(Qt.Key_Delete);
            check(saved().tc === undefined, "Delete resets the row");
            check(editor.keyPress(Qt.Key_Delete, "", 0) === false, "Delete on an unchanged row passes on");
        },
        function () {
            console.warn("— vim x");
            Services.Settings.shellVimMode = true;
        },
        function () {
            type("l");
            check(saved().tc === 91, "vim l: +1");
            type("x");
            check(saved().tc === undefined, "vim x resets the row");
            Services.Settings.shellVimMode = false;
        },
        function () {
            console.warn("— parts");
            check(goTo("shown", 0, -1), "Up reaches the chips (one stop)");
            key(Qt.Key_Right);
            key(Qt.Key_Return);
            check(JSON.stringify(saved().shown) === "[\"a\"]", "Right, Enter: B off (" + JSON.stringify(saved().shown) + ")");
            key(Qt.Key_Space);
            check(JSON.stringify(saved().shown) === "[\"a\",\"b\"]", "Space: B on again");
            key(Qt.Key_Left, Qt.ShiftModifier);
            check(JSON.stringify(saved().shown) === "[\"b\",\"a\"]", "Shift+Left: B moves first");
            key(Qt.Key_Return);
            key(Qt.Key_Return);
            check(JSON.stringify(saved().shown) === "[\"a\"]", "Enter: B off; Enter on the last one on: kept (min 1)");
        },
        function () {
            console.warn("— format");
            check(goTo("fmt", 2, -1), "Up reaches the token chips (third stop)");
            key(Qt.Key_Right);
            key(Qt.Key_Return);
        },
        function () {
            key(Qt.Key_Escape);
        },
        function () {
            check(saved().fmt === "{pct}{temp}", "Right, Enter: {temp} goes in at the text cursor; Esc saves (" + saved().fmt + ")");
            key(Qt.Key_Up);
            key(Qt.Key_Up);
            check(stopKey() === "fmt" && stop().sub === 0, "Up: the field, then the presets");
            key(Qt.Key_Right);
            check(saved().fmt === "{pct}", "Right on the presets: the next one (" + saved().fmt + ")");
        },
        function () {
            console.warn("— action");
            check(goTo("onLeft", 0), "Down reaches the click's dropdown");
            key(Qt.Key_Right);
            check(saved().onLeft === "pop", "Right: the widget's own action (" + saved().onLeft + ")");
            key(Qt.Key_Right);
            check(saved().onLeft === "pop" && stop().item.selectableCount >= 2, "Right: Open a panel… (asks which)");
            key(Qt.Key_Down);
            key(Qt.Key_Right);
            check(saved().onLeft === "panel:clipboard", "Down, Right: a panel (" + saved().onLeft + ")");
            key(Qt.Key_Up);
            key(Qt.Key_Right);
            key(Qt.Key_Down);
            key(Qt.Key_Right);
            check(String(saved().onLeft).startsWith("page:"), "a Settings page (" + saved().onLeft + ")");
            key(Qt.Key_Up);
            key(Qt.Key_Right);
            key(Qt.Key_Down);
            key(Qt.Key_Return);
            type("true");
            key(Qt.Key_Return);
        },
        function () {
            check(saved().onLeft === "cmd:true", "a command, typed and Enter (" + saved().onLeft + ")");
            key(Qt.Key_Down);
            check(stopKey() === "onLeft" && stop().sub === 2 && stop().item.selectableCount === 4,
                "Down: Run it now, then ↺ (" + stop()?.sub + "/" + stop()?.item.selectableCount + ")");
            key(Qt.Key_Down);
            key(Qt.Key_Return);
        },
        function () {
            check(saved().onLeft === undefined, "↺: back to the default");
            settings.close();
        },
        function () {
            console.warn(failures === 0 ? "RESULT: all widgeteditorkeys tests passed"
                                        : "RESULT: " + failures + " widgeteditorkeys test(s) FAILED");
            poll.stop();
        }
    ]

    Timer {
        id: poll
        interval: 250
        repeat: true
        running: true
        property int ticks: 0
        onTriggered: {
            if (++ticks > 160) { console.warn("RESULT: widgeteditorkeys tests FAILED — timed out at step " + root.step); stop(); return; }
            try { root.steps[root.step++](); }
            catch (error) { console.warn("RESULT: widgeteditorkeys tests FAILED with " + error + " at step " + (root.step - 1)); stop(); }
        }
    }
}
