//@ pragma UseQApplication
import QtQuick
import Quickshell
import "services" as Services
import "panels" as Panels

/// The widget options editor through the real Settings window path
/// (SettingsWindow → Bar → Widgets, the page loaded by URL, so
/// components/widgeteditor resolves through its own qmldir): every built-in
/// type is added to the bar, its editor opens with its cards, and its
/// preview loads the real widget. A type the editor can't load leaves no
/// editor (and "X is not a type" in the log).
/// Run with scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: root
    property int failures: 0
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }

    Panels.SettingsWindow { id: settings; closeOnFocusLoss: false }

    function walk(item, test, out) {
        if (!item) return out;
        if (test(item)) out.push(item);
        for (const child of item.children ?? []) walk(child, test, out);
        return out;
    }

    property var page: null
    readonly property var editor: page?.activeNav ?? null
    readonly property var types: Services.WidgetCatalog.entries.map(e => e.type)
    readonly property var expectedB4: ({
        uptime: "main appearance advanced", clipboard: "main appearance actions advanced",
        brightness: "main appearance actions advanced", custom: "main appearance actions",
        separator: "main", spacer: "main", systemTray: "main appearance actions",
        themeSwitcher: "main appearance actions advanced", windowTitle: "main appearance",
        visualizer: "main appearance", powerProfile: "main appearance actions",
        idleInhibitor: "main appearance actions", headset: "main appearance actions advanced",
        colorPicker: "main appearance actions", privacy: "main appearance actions",
        runningApps: "main appearance actions", controlCenter: "main appearance actions",
        keybindsButton: "appearance actions", notepad: "appearance actions", menu: "appearance actions",
        settings: "appearance actions", wallpaper: "appearance actions", power: "appearance actions"
    })
    property int index: -1
    property var problems: []

    /// Check the editor open on types[index], then add the next type.
    function next() {
        if (index >= 0) {
            const type = types[index];
            const preview = walk(editor?.contentItem, i => i.hiddenNote !== undefined && i.previewBar !== undefined, [])[0];
            if (!editor || editor.loc?.widget?.type !== type)
                problems.push(type + ": no editor");
            else if (editor.cards.length === 0)
                problems.push(type + ": no cards");
            else if (expectedB4[type] && editor.cards.map(c => c.id).join(" ") !== expectedB4[type])
                problems.push(type + ": " + editor.cards.map(c => c.id).join(" "));
            if (!preview?.item || preview.item.bar?.preview !== true || (!preview.shown && !preview.hiddenNote))
                problems.push(type + ": no preview");
            page.closeDetail();
        }
        index++;
        if (index < types.length) {
            page.add("left", types[index]);
            // Let the editor settle (its deferred cursor scan) before the check closes it.
            stepper.restart();
            return;
        }
        check(problems.length === 0, "every built-in type's editor opens from Settings → Bar → Widgets ("
            + types.length + " types" + (problems.length ? "; " + problems.join(", ") : "") + ")");
        console.warn(failures === 0 ? "RESULT: all widget-editor-page tests passed"
                                    : "RESULT: " + failures + " widget-editor-page test(s) FAILED");
    }

    Timer { id: stepper; interval: 100; onTriggered: root.next() }

    Timer {
        interval: 200; running: true
        onTriggered: {
            settings.openPage("bar_widgets");
            Qt.callLater(() => {
                page = settings.loadedPage;
                check(page !== null && typeof page.add === "function", "the Bar → Widgets page loads");
                if (!page) {
                    console.warn("RESULT: 1 widget-editor-page test(s) FAILED");
                    return;
                }
                next();
            });
        }
    }
}
