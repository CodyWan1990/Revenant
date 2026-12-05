//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Io
import "services" as Services
import "panels" as Panels

ShellRoot {
    id: root
    property int step: 0
    property int failures: 0
    property int ticks: 0
    property int savedAt: 0
    property var outcomeBeforeReenable: null
    readonly property bool restarted: Quickshell.env("REVENANT_TEST_KITTY_RESTART") === "1"
    readonly property var kitty: Services.PluginCatalog.bundled.find(p => p.pluginId === "kitty-theme")
    Panels.SettingsWindow { id: win; closeOnFocusLoss: false }
    Panels.ThemePicker { id: picker; closeOnFocusLoss: false }
    FileView { id: disk; blockAllReads: true; printErrors: false }
    FileView { id: hold; path: Services.Paths.home + "/hold-kitty"; blockWrites: true; printErrors: false }
    FileView { id: holdSave; path: Services.Paths.home + "/hold-kitty-save"; blockWrites: true; printErrors: false }
    FileView { id: source; path: Services.Paths.themesDir + "/gruvbox.json"; blockAllReads: true; blockWrites: true }

    function read(path) {
        disk.path = "";
        disk.path = "file://" + path;
        return disk.text();
    }
    function find(item, name) {
        if (!item) return null;
        if (item.objectName === name) return item;
        for (const child of item.children ?? []) {
            const found = find(child, name);
            if (found) return found;
        }
        return null;
    }
    function check(ok, message) {
        console.warn((ok ? "  ok: " : "FAIL: ") + message);
        if (!ok) failures++;
    }
    function finish() {
        poll.stop();
        console.warn(failures ? "RESULT: Kitty theme tests FAILED" : "RESULT: all Kitty theme tests passed");
    }
    Component.onCompleted: win.openPage("plugins")
    Timer {
        id: poll
        interval: 80
        repeat: true
        running: true
        onTriggered: {
            if (++root.ticks > 150) {
                root.check(false, "timed out at Kitty test step " + root.step + ": " + root.kitty?.status);
                root.finish();
                return;
            }
            if (!Services.Settings.ready || !Services.Theme.slugs.includes("dracula")) return;
            const state = Services.Paths.statePath;
            const file = Services.Paths.configDir + "/integrations/kitty/revenant.conf";
            const hook = Services.Paths.home + "/legacy-attempts";
            const attempts = root.read(Services.Paths.home + "/kitty-attempts").trim().split("\n").filter(Boolean);
            const toggle = root.find(win.loadedPage, "kittyThemeToggle");
            if (root.restarted) {
                if (root.step === 0 && root.ticks >= 12) {
                    root.check(root.kitty.saved && root.read(file).includes("background #2e3440\n") && attempts.length === 7,
                               "real restart reads approval but never replays the saved theme");
                    Services.Theme.apply("dracula");
                    root.step++;
                } else if (root.step === 1 && root.kitty.outcome?.status === "updated") {
                    root.check(attempts.length === 8 && root.read(file).includes("background #282a36\n"),
                               "the first explicit Apply after restart publishes");
                    root.finish();
                }
                return;
            }
            switch (root.step) {
            case 0:
                root.check(root.kitty && toggle && !toggle.checked, "Kitty starts off in the Settings Loader");
                if (!root.kitty || !toggle) { root.finish(); return; }
                root.check(!root.read(Services.Paths.settingsPath), "first Kitty enable starts without settings.json");
                toggle.toggled(true);
                root.step = -2;
                return;
            case -2:
                if (root.kitty.status.startsWith("Blocked:") || Services.Settings.kittyThemeSaveError) {
                    root.check(false, "first enable failed: " + root.kitty.status);
                    root.finish();
                    return;
                }
                if (!root.kitty.saved) return;
                if (!root.savedAt) root.savedAt = root.ticks;
                if (root.ticks < root.savedAt + 4) return;
                root.check(toggle.checked && JSON.parse(root.read(Services.Paths.settingsPath)).plugins.kittyTheme.enabled
                           && !root.find(win.loadedPage, "kittyThemeConfirm"),
                           "the first switch creates and reads back enabled Settings without confirmation");
                root.check(root.read(state).trim() === "nord" && !root.read(file) && attempts.length === 0,
                           "On saves permission but does not treat the startup slug as a committed palette");
                toggle.toggled(false);
                root.step = -1;
                return;
            case -1:
                if (JSON.parse(root.read(Services.Paths.settingsPath)).plugins?.kittyTheme?.enabled !== false) return;
                Services.Theme.apply("nord");
                root.step = 1;
                return;
            case 1:
                if (!root.read(hook).startsWith("nord ")) return;
                picker.open(); picker.audition("dracula");
                holdSave.setText("hold");
                toggle.toggled(true);
                root.step++;
                return;
            case 2:
                if (!root.read(Services.Paths.home + "/kitty-save-waiting")) {
                    if (root.ticks > 60) {
                        root.check(false, "one toggle must reach the Settings writer without Review or Confirm");
                        root.finish();
                    }
                    return;
                }
                root.check(Services.Colors.previewSlug === "dracula" && root.read(state).trim() === "nord"
                           && !root.read(file) && attempts.length === 0
                           && JSON.parse(root.read(Services.Paths.settingsPath)).plugins?.kittyTheme?.enabled !== true,
                           "while the save is held, neither the committed palette nor the preview is published");
                holdSave.setText("");
                root.step++;
                return;
            case 3:
                if (root.kitty.outcome?.status !== "created") return;
                root.check(root.kitty.saved && JSON.parse(root.read(Services.Paths.settingsPath)).plugins.kittyTheme.enabled
                           && attempts.length === 1 && root.read(file).includes("background #2e3440\n")
                           && Services.Colors.previewSlug === "dracula", "durable On seeds the committed Nord palette, not the Dracula preview");
                root.check(!root.find(win.loadedPage, "kittyThemeConfirm"), "no separate Kitty confirmation in the Loader");
                const include = root.find(win.loadedPage, "kittyThemeInclude");
                root.check(include && !include.visible, "the include is hidden on the normal plugin row");
                root.find(win.loadedPage, "kittyThemeSetup").keyActivate();
                root.check(include.visible && include.text === "include " + file && include.readOnly && include.selectByMouse,
                           "Kitty setup reveals the exact copyable include");
                picker.applyPreview();
                picker.audition("nord");
                root.step++;
                return;
            case 4:
                if (root.kitty.outcome?.status !== "updated" || attempts.length !== 2) return;
                root.check(root.read(file).includes("background #282a36\n") && root.read(state).trim() === "dracula"
                           && Services.Colors.previewSlug === "nord", "saved Apply exports exact palette and preserves the later preview");
                picker.close();
                hold.setText("hold");
                Services.Theme.apply("nord");
                root.step++;
                return;
            case 5:
                if (attempts.length !== 3) return;
                // Keep the original grant on disk until the old worker actually refuses.
                root.savedAt = 0;
                holdSave.setText("hold");
                toggle.toggled(false);
                toggle.toggled(true);
                hold.setText("");
                root.step++;
                return;
            case 6:
                if (root.kitty.outcome?.status !== "blocked") return;
                if (!root.savedAt) root.savedAt = root.ticks;
                if (root.ticks < root.savedAt + 7) return;
                root.check(root.kitty.outcome.message.includes("Live kitty-stage permission was withdrawn")
                           && JSON.parse(root.read(Services.Paths.settingsPath)).plugins.kittyTheme.enabled
                           && root.read(file).includes("background #282a36\n"),
                           "Off/On invalidates the held worker even while its original grant is still saved");
                root.check(!root.kitty.enabled, "re-enable does not prepare against Settings before the held Off save lands");
                holdSave.setText("");
                if (root.failures) { root.finish(); return; }
                root.step++;
                return;
            case 7:
                if (root.kitty.outcome?.status !== "updated" || attempts.length !== 4) return;
                root.check(root.read(file).includes("background #2e3440\n"), "the newly saved enable seeds Nord");
                hold.setText("hold");
                Services.Theme.apply("dracula");
                root.step++;
                return;
            case 8:
                if (attempts.length !== 5) return;
                Services.Theme.apply("ayu-dark");
                Services.Theme.apply("gruvbox");
                root.step++;
                return;
            case 9:
                if (root.read(state).trim() !== "gruvbox" || !root.read(hook).includes("gruvbox ")) return;
                {
                    const overwritten = JSON.parse(source.text());
                    overwritten.palette.bg = "c14880";
                    source.setText(JSON.stringify(overwritten));
                }
                root.check(root.read(file).includes("background #2e3440\n"), "the superseded worker cannot publish before release");
                hold.setText("");
                root.step++;
                return;
            case 10:
                if (root.kitty.outcome?.status !== "updated" || attempts.length !== 6) return;
                const replies = root.read(Services.Paths.home + "/kitty-replies").trim().split("\n").map(line => JSON.parse(line));
                root.check(replies[4]?.status === "blocked" && replies[5]?.status === "updated", "the held worker itself refused publication");
                root.check(JSON.parse(attempts[4]).bg === "#282a36" && JSON.parse(attempts[5]).bg === "#282828"
                           && root.read(file).includes("background #282828\n"),
                           "a superseding commit invalidates the held job and exports the immutable latest snapshot");
                toggle.toggled(false);
                Services.Theme.apply("nord");
                root.step++;
                return;
            case 11:
                if (JSON.parse(root.read(Services.Paths.settingsPath)).plugins?.kittyTheme?.enabled !== false
                        || root.read(state).trim() !== "nord") return;
                root.check(root.read(file).includes("background #282828\n") && attempts.length === 6,
                           "opt-out persists and freezes the output");
                root.outcomeBeforeReenable = root.kitty.outcome;
                toggle.toggled(true);
                root.step++;
                return;
            case 12:
                if (!root.kitty.saved || attempts.length !== 7 || root.kitty.outcome === root.outcomeBeforeReenable
                        || root.kitty.outcome?.status !== "updated") return;
                root.check(root.read(file).includes("background #2e3440\n"), "re-enable seeds the palette committed while off");
                root.finish();
            }
        }
    }
}
