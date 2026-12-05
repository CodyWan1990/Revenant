//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Io
import "services" as Services
import "panels" as Panels

ShellRoot {
    id: root
    readonly property var plugin: Services.PluginCatalog.qtTheme
    readonly property string output: Services.Paths.configDir + "/integrations/qt/palette.conf"
    property int step: 0
    property int quiet: 0
    property string firstPalette: ""
    property string recoveryPath: ""
    Panels.SettingsWindow { id: window }
    Panels.ThemePicker { id: picker; closeOnFocusLoss: false }
    FileView { id: disk; blockAllReads: true; printErrors: false }
    FileView { id: hold; path: Services.Paths.home + "/qt-hold"; blockWrites: true }
    FileView { id: release; path: Services.Paths.home + "/qt-release"; blockWrites: true }
    FileView { id: qt6; path: Services.Paths.configDir + "/../qt6ct/qt6ct.conf"; blockWrites: true }
    Component.onCompleted: window.openPage("plugins")

    function find(item, name) {
        if (item?.objectName === name) return item;
        for (const child of item?.children ?? []) {
            const found = find(child, name);
            if (found) return found;
        }
        return null;
    }
    function read(path) {
        disk.path = "";
        disk.path = "file://" + path;
        return disk.text();
    }
    function pass(note) { console.warn("  ok: " + note); }
    function fail(note) {
        poll.stop();
        console.warn("FAIL: " + note);
        console.warn("RESULT: Qt plugin FAILED");
    }

    Timer {
        id: poll
        interval: 50; repeat: true; running: true
        property int ticks: 0
        onTriggered: {
            if (++ticks > 220) { root.fail("step=" + root.step + " " + root.plugin.status); return; }
            const toggle = root.find(window.contentItem, "qtThemeToggle");
            if (!toggle || !Services.Settings.ready || !Services.Theme.slugs.includes("dracula") || Services.Theme.currentSlug === "") return;
            const saved = JSON.parse(root.read(Services.Paths.settingsPath) || "{}");
            const setting = saved.plugins?.qtTheme;
            const palette = root.read(root.output);
            const attempts = root.read(Services.Paths.home + "/qt-attempts").trim().split("\n").filter(Boolean);
            const waiting = root.read(Services.Paths.home + "/qt-waiting");
            const answer = root.read(Services.Paths.home + "/qt-result");
            switch (root.step) {
            case 0:
                if (!toggle.checked || palette || attempts.length) { root.fail("legacy not On or replayed at startup"); return; }
                if (++root.quiet < 14) return;
                root.pass("legacy opt-in loaded On; persisted current theme did not replay");
                Services.Settings.fontSize = 23;
                root.step++;
                break;
            case 1:
                if (saved.general?.fontSize !== 23) return;
                if (setting !== true || !toggle.checked || palette || attempts.length) {
                    root.fail("unrelated save failed to preserve On as a boolean without publishing"); return;
                }
                root.pass("ordinary save preserved On and queued no publication");
                Services.Theme.apply("dracula");
                root.step++;
                break;
            case 2:
                if (!root.plugin.status.startsWith("Qt refresh requested")) return;
                if (!palette.includes("#282a36") || attempts.length !== 1 || root.plugin.status.includes("qt6ct")) {
                    root.fail("explicit commit did not notify only the compatible provider"); return;
                }
                root.pass("next explicit commit published and notified only qt5ct");
                root.firstPalette = palette;
                toggle.toggled(false);
                root.step++;
                break;
            case 3:
                if (setting !== false || toggle.checked) return;
                Services.Theme.apply("nord");
                root.step++;
                break;
            case 4:
                if (!Services.Theme.lastCommittedPalette.includes("#2e3440")) return;
                if (palette !== root.firstPalette || attempts.length !== 1) { root.fail("commit while Off wrote the palette"); return; }
                picker.open(); picker.audition("dracula");
                hold.setText("yes");
                toggle.toggled(true);
                root.step++;
                break;
            case 5:
                if (!waiting) return;
                if (setting !== true || attempts.length !== 2 || !palette.includes("#2e3440")) {
                    root.fail("explicit On didn't wait for saved On or used the preview rather than the last commit"); return;
                }
                root.pass("explicit On saved and seeded the last committed palette, not the preview");
                toggle.toggled(false);
                release.setText("yes");
                root.step++;
                break;
            case 6:
                if (!answer || !root.plugin.status.includes("permission was withdrawn")) return;
                if (answer !== "unchanged" || !palette.includes("#2e3440") || toggle.checked || setting !== true) {
                    root.fail("held live revocation changed the provider or palette, or the disk was not held On"); return;
                }
                release.setText("save");
                root.step++;
                break;
            case 7:
                if (setting !== false) return;
                root.pass("Off during held refresh beat saved On, preserved the palette and persisted Off");
                hold.setText("latest");
                toggle.toggled(true);
                root.step++;
                break;
            case 8:
                if (setting !== true || !root.plugin.status.includes("palette unchanged")) return;
                Services.Theme.apply("dracula");
                root.step++;
                break;
            case 9:
                if (waiting !== "latest") return;
                Services.Theme.apply("catppuccin-mocha");
                Services.Theme.apply("gruvbox");
                root.step++;
                break;
            case 10:
                if (!Services.Theme.lastCommittedPalette.includes("#282828")) return;
                if (!palette.includes("#2e3440")) { root.fail("held, superseded commit published early"); return; }
                release.setText("latest");
                root.step++;
                break;
            case 11:
                if (!root.plugin.status.startsWith("Qt refresh requested")) return;
                if (!palette.includes("#282828") || attempts.length !== 5 || !JSON.parse(attempts[4]).bg.includes("282828")) {
                    root.fail("latest commit did not win, or a superseded request ran"); return;
                }
                root.pass("a held stale write was vetoed, the intermediate attempt dropped, and the latest palette won");
                root.firstPalette = palette;
                qt6.setText("[Appearance]\nstyle=Fusion\ncustom_palette=true\ncolor_scheme_path=" + root.output + "\n");
                hold.setText("partial");
                Services.Theme.apply("dracula");
                root.step++;
                break;
            case 12: {
                if (!root.plugin.status.includes("fixture Qt refresh failure")) return;
                const details = root.find(window.loadedPage, "qtThemeDetails");
                if (!details?.visible || attempts.length !== 6 || !root.plugin.status.includes("qt5ct")) {
                    root.fail("partial apply did not show first refresh and retained palette Details"); return;
                }
                details.clicked();
                const recovery = root.find(window.loadedPage, "qtThemeRecovery");
                root.recoveryPath = recovery?.text.split("\n").pop() ?? "";
                if (!recovery?.visible || root.read(root.recoveryPath) !== root.firstPalette) {
                    root.fail("Details did not show the displaced palette"); return;
                }
                picker.open(); picker.audition("nord");
                Services.Settings.fontSize = 24;
                root.step++;
                break;
            }
            case 13:
                if (saved.general?.fontSize !== 24) return;
                if (attempts.length !== 6 || !palette.includes("#282a36")) {
                    root.fail("preview or Settings save retried the partial apply"); return;
                }
                Services.Theme.apply("dracula");
                root.step++;
                break;
            case 14: {
                if (root.plugin.busy || attempts.length < 7) return;
                const operations = root.read(Services.Paths.home + "/qt-operations").trim().split("\n");
                if (operations[6] !== "retry" || !root.plugin.status.startsWith("Qt refresh requested")
                        || !root.plugin.status.includes("qt6ct") || root.plugin.status.includes("qt5ct")
                        || root.read(root.recoveryPath) !== root.firstPalette) {
                    root.fail("same explicit Apply did not retry only the missed provider"); return;
                }
                root.pass("partial apply exposed the retained palette; only a matching explicit Apply retried qt6ct");
                poll.stop();
                console.warn("RESULT: all Qt plugin assertions passed");
                break;
            }
            }
        }
    }
}
