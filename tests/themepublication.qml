//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Io
import "services" as Services
import "panels" as Panels

ShellRoot {
    id: root
    readonly property var i3: Services.PluginCatalog.i3Settings
    readonly property var kitty: Services.PluginCatalog.bundled.find(p => p.pluginId === "kitty-theme")
    readonly property string folder: Services.Paths.configDir + "/integrations/"
    property int step: 0
    property int failures: 0
    property int settled: 0
    property string i3Before: ""
    property string kittyBefore: ""

    Panels.ThemePicker { id: picker; closeOnFocusLoss: false }
    FileView { id: disk; blockAllReads: true; printErrors: false }
    FileView { id: mode; path: Services.Paths.home + "/publication-mode"; blockWrites: true }
    FileView { id: source; path: Services.Paths.themesDir + "/gruvbox.json"; blockAllReads: true; blockWrites: true }

    function read(path) {
        disk.path = "";
        disk.path = "file://" + path;
        return disk.text();
    }
    function mark(name) { return read(Services.Paths.home + "/" + name) === "ready"; }
    function check(ok, message) {
        console.warn((ok ? "  ok: " : "FAIL: ") + message);
        if (!ok) failures++;
    }
    function finish() {
        poll.stop();
        console.warn(failures ? "RESULT: Theme publication FAILED" : "RESULT: all Theme publication tests passed");
    }

    Timer {
        id: poll
        interval: 80
        repeat: true
        running: true
        property int ticks: 0
        onTriggered: {
            if (++ticks > 175) {
                root.check(false, "publication stalled at step " + root.step + ": " + root.i3.status + " / " + root.kitty.status);
                root.finish(); return;
            }
            if (!Services.Settings.ready || !Services.Wm.has("i3Config") || Services.Theme.loading) return;
            const i3File = root.read(root.folder + "i3/colors.config");
            const kittyFile = root.read(root.folder + "kitty/revenant.conf");
            const payloads = root.read(Services.Paths.home + "/i3-payloads").trim().split("\n").filter(Boolean);
            const outcome = root.i3.integrationWriteOutcome;
            switch (root.step) {
            case 0:
                if (!root.i3.policySaved || !root.kitty.saved) return;
                mode.setText("projection");
                picker.open(); picker.audition("dracula"); picker.applyPreview(); picker.audition("nord");
                root.step++; break;
            case 1:
                if (root.i3.integrationWorker.running || !outcome || root.kitty.outcome?.status !== "created") return;
                root.check(payloads.length === 1 && Object.keys(JSON.parse(payloads[0])).sort().join(" ") === "bg blue fg red selection"
                    && outcome.kind === "ok" && i3File.includes("client.focused #bd93f9 #282a36 #f8f8f2 #bd93f9 #bd93f9\n")
                    && i3File.includes("client.urgent #ff5555 #282a36 #f8f8f2 #ff5555 #ff5555\n")
                    && i3File.includes("client.unfocused #44475a #282a36 #f8f8f2 #44475a #44475a\n"),
                    "actual QML worker argv has five committed roles and writes i3 colours: " + outcome.message);
                root.check(kittyFile.includes("background #282a36\n") && picker.previewSlug === "nord",
                    "the same Apply writes Kitty colours, not the later preview");
                picker.close();
                root.i3Before = i3File; root.kittyBefore = kittyFile;
                mode.setText("contended");
                picker.open(); picker.audition("gruvbox"); picker.applyPreview();
                root.step++; break;
            case 2:
                if (!root.mark("contended-i3-at-lock") || ++root.settled < 3) return;
                root.check(root.i3.integrationWorker.running && i3File === root.i3Before && kittyFile === root.kittyBefore,
                    "the i3 worker waits while the real Kitty worker owns the root lock");
                const changed = JSON.parse(source.text());
                changed.palette.bg = "c14880";
                source.setText(JSON.stringify(changed));
                mode.setText("release");
                root.step++; break;
            case 3:
                if (root.i3.integrationWorker.running || root.kitty.outcome?.status !== "updated") return;
                root.check(payloads.length === 2 && JSON.parse(payloads[1]).bg === "#282828" && outcome.kind === "ok"
                    && i3File.includes("client.background #282828\n") && kittyFile.includes("background #282828\n"),
                    "one contended Apply publishes the immutable palette to both private outputs: " + outcome.message);
                root.i3Before = i3File;
                mode.setText("revoke");
                Services.Theme.apply("nord");
                root.step++; break;
            case 4:
                if (!root.mark("revoke-i3-at-lock")) return;
                Services.Settings.i3SettingsEnabled = false;
                root.step++; break;
            case 5:
                if (Services.Settings.savedI3Enabled) return;
                mode.setText("release");
                root.step++; break;
            case 6:
                if (root.i3.integrationWorker.running || !kittyFile.includes("background #2e3440\n")) return;
                root.check(payloads.length === 3 && i3File === root.i3Before && outcome.kind === "error"
                    && outcome.message.includes("not authorized on disk") && !root.mark("unexpected-reload"),
                    "saved revocation while waiting blocks i3 without blocking Kitty or queuing a reload: " + outcome.message);
                root.finish(); break;
            }
        }
    }
}
