import QtQuick
import Quickshell
import Quickshell.Io
import "services" as Services
import "lib/UserWidgetSpec.js" as Spec

/// Regression test for the user's own widgets (<config>/widgets/<id>/):
/// services/WidgetCatalog.qml watches the widget folders. Settings.normalizeWidget() keeps a user widget's option keys even
/// before the folder has been read, a broken folder is reported, and saving a
/// widget's file gives it a new url() (live reload).
/// Run with scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: root
    property int failures: 0
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }
    readonly property var cat: Services.WidgetCatalog
    readonly property string dir: Services.Paths.configDir + "/widgets"
    property int step: 0
    property string firstUrl: ""

    function finish() {
        console.warn(failures === 0 ? "RESULT: all user-widget tests passed"
                                    : "RESULT: " + failures + " user-widget test(s) FAILED");
    }

    /// rescan: ask the catalog to look again once the script is done (a new
    /// folder); without it only the catalog's own file watchers can notice.
    property bool rescanAfter: true
    Process {
        id: sh
        onExited: if (root.rescanAfter) root.cat.rescanUser()
    }
    function write(script, rescan = true) {
        rescanAfter = rescan;
        sh.command = ["sh", "-c", script, "sh", root.dir];
        sh.running = true;
    }

    function start() {
        console.warn("— before the folder is read");
        const inst = Services.Settings.normalizeWidget({ type: "user:demo", greeting: "yo", id: "w1" });
        check(inst.greeting === "yo", "normalizeWidget keeps a user widget's own keys");
        check(inst.style !== undefined && inst.color === "auto", "and still fills the shared keys");
        check(cat.url("user:demo") === "", "unknown user type has no url yet");

        const cases = {
            engine: { type: "format", key: "format" },
            gesture: { type: "action", key: "action" },
            group: { section: "Heading" },
            type: { key: "setting" }
        };
        for (const field of Object.keys(cases).concat("preview")) {
            let rejected = 0;
            for (const value of [[], {}]) {
                const manifest = field === "preview" ? { preview: value }
                    : { options: [Object.assign({}, cases[field], { [field]: value })] };
                try { Spec.parse("test", JSON.stringify(manifest)); }
                catch (error) { if (error.message.includes(field)) rejected++; }
            }
            check(rejected === 2, "malformed " + field + " values are reported");
        }
        const entry = Spec.parse("test", '{"preview":"live","options":[{"type":"action","key":"action","gesture":"left","default":"none"}]}');
        check(entry.preview === "live" && entry.options[0].fallback === "none",
              "a valid manifest keeps its preview and normalizes option defaults");
        step = 1;
        write('mkdir -p "$1/demo" "$1/broken" && '
            + 'printf \'{"name":"Demo","icon":"help","about":"A test widget.","options":[{"key":"greeting","label":"G","type":"text","fallback":"hi"}]}\' > "$1/demo/widget.json" && '
            + 'printf "import QtQuick\\nItem {}\\n" > "$1/demo/Widget.qml" && '
            + 'touch -d "tomorrow" "$1/demo/widget.json" && '
            + 'printf "{" > "$1/broken/widget.json" && touch "$1/broken/Widget.qml"');
    }

    Connections {
        target: root.cat
        function onUserEntriesChanged() { Qt.callLater(root.advance); }
        function onUserErrorsChanged() { Qt.callLater(root.advance); }
    }

    function advance() {
        if (step === 1 && cat.has("user:demo") && cat.userErrors.some(e => e.id === "broken")) {
            console.warn("— after the scan");
            check(cat.types.includes("user:demo"), "listed among the types");
            check(cat.name("user:demo") === "Demo", "name from widget.json");
            check(cat.about("user:demo") === "A test widget.", "about from widget.json");
            check(cat.options("user:demo").length === 1 && cat.optionKeys.includes("greeting"), "options merged");
            check(cat.values("user:demo", {}).greeting === "hi", "the initial manifest supplies the default greeting");
            firstUrl = cat.url("user:demo");
            check(firstUrl.startsWith("file://" + dir + "/demo/Widget.qml?v="), "url points at the user file");
            check(!cat.has("user:broken"), "the reported broken folder is excluded from the catalog");
            check(cat.types.includes("clock"), "built-ins are still there");

            console.warn("— saving the widget");
            step = 2;
            // The manifest is still newer after editing Widget.qml.
            // No rescan request: the catalog's FileView watcher must catch it.
            write('sleep 0.05; printf "import QtQuick\\nItem { width: 1 }\\n" > "$1/demo/Widget.qml"', false);
            watchdog.restart();
        } else if (step === 2 && cat.url("user:demo") !== firstUrl) {
            check(true, "its watcher notices an edit: new url (the Loader reloads it)");

            console.warn("— a folder made after the last scan");
            step = 3;
            // No rescan request: asking for its url (as the bar does) must be enough.
            write('mkdir -p "$1/late" && printf \'{"name":"Late"}\' > "$1/late/widget.json" && '
                + 'printf "import QtQuick\\nItem {}\\n" > "$1/late/Widget.qml" && '
                + 'sed -i \'s/"hi"/"hello"/\' "$1/demo/widget.json"', false);
            lateProbe.start();
            watchdog.restart();
        } else if (step === 3 && cat.has("user:late") && cat.options("user:demo")[0]?.fallback === "hello") {
            check(cat.url("user:late").indexOf("/late/Widget.qml?v=") > 0, "the bar asking for it makes the catalog find it");
            check(cat.values("user:demo", {}).greeting === "hello", "editing the manifest replaces the cached default");
            step = 4;
            write('printf \'{"name":"Repaired"}\' > "$1/broken/widget.json"', false);
            watchdog.restart();
        } else if (step === 4 && cat.has("user:broken")) {
            check(!cat.userErrors.some(e => e.id === "broken"), "repairing a malformed manifest clears its error");
            step = 5;
            write('rm "$1/broken/Widget.qml"', false);
            watchdog.restart();
        } else if (step === 5 && cat.userErrors.some(e => e.id === "broken" && e.message === "no Widget.qml")) {
            check(!cat.has("user:broken"), "removing Widget.qml drops the entry and reports the missing file");
            step = 6;
            finish();
        }
    }

    // Ask for the late widget's URL the way the bar does.
    Timer {
        id: lateProbe
        interval: 300
        repeat: true
        onTriggered: {
            if (root.step !== 3) { stop(); return; }
            root.cat.url("user:late");
        }
    }

    Timer {
        id: watchdog
        interval: 8000
        onTriggered: {
            if (root.step === 6) return;
            root.check(false, "widget catalog timed out at step " + root.step);
            root.finish();
        }
    }

    Timer {
        interval: 50
        repeat: true
        running: true
        onTriggered: {
            if (!Services.Settings.ready) return;
            stop();
            try { root.start(); watchdog.start(); }
            catch (error) { console.warn("RESULT: user-widget tests FAILED with " + error); }
        }
    }
}
