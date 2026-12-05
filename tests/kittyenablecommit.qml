//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Io
import "services" as Services
import "panels" as Panels

ShellRoot {
    id: root
    property int step: 0
    property int committed: 0
    readonly property var kitty: Services.PluginCatalog.bundled.find(p => p.pluginId === "kitty-theme")

    Panels.ThemePicker { id: picker; closeOnFocusLoss: false }
    FileView { id: disk; blockAllReads: true; printErrors: false }
    FileView { id: hold; path: Services.Paths.home + "/hold-theme-state"; blockWrites: true }
    FileView { id: holdSave; path: Services.Paths.home + "/hold-kitty-save"; blockWrites: true }
    Connections {
        target: Services.Theme
        function onThemeCommitted(serial, slug, themePath, palette) { root.committed = serial; }
    }

    function read(path) {
        disk.path = "";
        disk.path = "file://" + path;
        return disk.text();
    }
    function finish(ok, note) {
        poll.stop();
        console.warn((ok ? "  ok: " : "FAIL: ") + note);
        console.warn(ok ? "RESULT: all Kitty enable/commit assertions passed" : "RESULT: Kitty enable/commit FAILED");
    }
    Timer {
        id: poll
        interval: 60; repeat: true; running: true
        property int ticks: 0
        onTriggered: {
            const include = Services.Paths.configDir + "/integrations/kitty/revenant.conf";
            const attempts = root.read(Services.Paths.home + "/kitty-attempts");
            if (++ticks > 120) {
                root.finish(false, "step=" + root.step + " committed=" + root.committed
                    + " eligibleSerial=" + root.kitty.eligibleSerial + " attempts=" + attempts);
                return;
            }
            if (!Services.Settings.ready || !Services.Theme.slugs.includes("dracula")) return;
            switch (root.step) {
            case 0:
                holdSave.setText("hold");
                root.kitty.setEnabled(true);
                root.step++;
                break;
            case 1:
                if (!root.read(Services.Paths.home + "/kitty-save-waiting")) return;
                hold.setText("hold");
                Services.Theme.internal.writeProc.run(["sh", "-c", "while [ -s \"$1\" ]; do sleep 0.02; done",
                    "sh", Services.Paths.home + "/hold-theme-state"]);
                picker.open(); picker.audition("dracula"); picker.applyPreview();
                holdSave.setText("");
                root.step++;
                break;
            case 2:
                if (!root.kitty.saved) return;
                if (root.committed || Services.Theme.lastCommittedPalette || root.read(include) || attempts
                        || root.read(Services.Paths.statePath).trim() !== "nord") {
                    root.finish(false, "published or committed while the state writer was held");
                    return;
                }
                console.warn("  ok: enable is durable while first Apply is still pending; no startup or preview export");
                hold.setText("");
                root.step++;
                break;
            case 3:
                if (root.kitty.outcome?.status !== "created") return;
                root.finish(root.committed === 1 && root.read(Services.Paths.statePath).trim() === "dracula"
                    && root.read(include).includes("background #282a36\n")
                    && attempts.trim().split("\n").length === 1 && JSON.parse(attempts).bg === "#282a36",
                    "the first Apply exports Dracula exactly once after both writes are durable");
                break;
            }
        }
    }
}
