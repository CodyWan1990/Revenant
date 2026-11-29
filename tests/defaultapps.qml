import QtQuick
import Quickshell
import "panels/settings/pages" as Pages

/// Regression test for Settings → Default apps' fit warning
/// (DefaultAppsPage.fitWarning): an app whose desktop Categories don't match
/// the row (Xarchiver for word-processor files) gets a warn line naming a
/// better installed app, or saying none is installed; a fitting app, or one
/// without Categories, gets none. Handlers are set by hand after the page's
/// own scan, so the machine's real associations don't matter.
/// Run with scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: root
    property int failures: 0
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }

    FloatingWindow {
        implicitWidth: 600; implicitHeight: 600
        Pages.DefaultAppsPage { id: page; width: 600; height: 600 }
    }

    readonly property var row: ({ label: "Word processor", types: ["a/odt", "a/docx"], categories: ["WordProcessor"] })
    readonly property var xarchiver: ({ id: "xarchiver.desktop", name: "Xarchiver", categories: ["Utility", "Archiving"] })
    readonly property var wordcraft: ({ id: "wordcraft.desktop", name: "WordCraft", categories: ["Office", "WordProcessor"] })

    function run() {
        page.loaded = true;
        page.handlers = { "a/odt": { default: xarchiver, apps: [wordcraft, xarchiver] }, "a/docx": { default: null, apps: [] } };
        check(page.fitWarning(row) === "Xarchiver opens these, but it isn't a word processor. Pick WordCraft instead.",
              "a misfit default names the app that fits (" + page.fitWarning(row) + ")");

        page.handlers = { "a/odt": { default: xarchiver, apps: [xarchiver] } };
        check(page.fitWarning(row) === "No word processor installed — Xarchiver opens these.",
              "with nothing that fits, says none is installed (" + page.fitWarning(row) + ")");

        page.handlers = { "a/odt": { default: wordcraft, apps: [wordcraft, xarchiver] } };
        check(page.fitWarning(row) === "", "a fitting default warns nothing");

        page.handlers = { "a/odt": { default: { id: "x.desktop", name: "X", categories: [] }, apps: [] } };
        check(page.fitWarning(row) === "", "an app without Categories isn't judged");

        page.handlers = { "a/odt": { default: xarchiver, apps: [xarchiver] } };
        check(page.fitWarning({ label: "Image viewer", types: ["a/odt"] }) === "", "a row without categories isn't judged");
        check(page.fitWarning({ label: "Image viewer", types: ["a/odt"], categories: ["Viewer"] })
              === "No image viewer installed — Xarchiver opens these.", "labels lower-case their first word");
        check(page.fitWarning({ label: "Audio player", types: ["a/odt"], categories: ["Audio"] }).length > 0
              && page.fitWarning({ label: "Audio player", types: ["a/odt"], categories: ["Audio"] }).startsWith("No audio"),
              "and keep their wording");
        page.handlers = { "a/odt": { default: xarchiver, apps: [xarchiver, { name: "Eog", categories: ["Viewer"] }] } };
        check(page.fitWarning({ label: "Image viewer", types: ["a/odt"], categories: ["Viewer"] }).includes("isn't an image viewer"),
              "\"an\" before a vowel");
        check(page.fitWarning({ label: "PDF viewer", types: ["a/odt"], categories: ["Viewer"] }).includes("isn't a PDF viewer"),
              "an acronym stays upper-case");

        page.loaded = false;
        check(page.fitWarning(row) === "", "nothing before the first scan");

        console.warn(failures === 0 ? "RESULT: all default-apps tests passed"
                                    : "RESULT: " + failures + " default-apps test(s) FAILED");
    }

    // Let the page's own scan (default-apps.py) finish first, so its result
    // can't land on top of the handlers set above.
    Timer {
        interval: 100
        repeat: true
        running: true
        property int ticks: 0
        onTriggered: {
            if (!page.loaded && page.updateMessage === "" && ++ticks < 50) return;
            stop();
            try { root.run(); }
            catch (error) { console.warn("RESULT: default-apps tests FAILED with " + error); }
        }
    }
}
