//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Io
import "services" as Services
import "panels" as Panels

ShellRoot {
    id: root
    readonly property var kde: Services.PluginCatalog.kdeTheme
    readonly property bool restarted: Quickshell.env("REVENANT_TEST_KDE_RESTART") === "1"
    property var toggle: null
    property int step: 0
    property int ticks: 0
    property int failures: 0
    Panels.SettingsWindow { id: win; closeOnFocusLoss: false }
    FileView { id: reader; blockAllReads: true; printErrors: false }
    FileView { id: writer; blockWrites: true; printErrors: false }

    function file(path) {
        reader.path = "";
        reader.path = path;
        return reader.text().trim();
    }
    function marker(name, value = name) {
        writer.path = Services.Paths.home + "/" + name;
        writer.setText(value + "\n");
    }
    function check(ok, text) {
        if (!ok) failures++;
        console.warn((ok ? "  ok: " : "FAIL: ") + text);
    }
    function finish() {
        poll.stop();
        console.warn(failures ? "RESULT: KDE tests FAILED" : "RESULT: all KDE tests passed");
    }

    Component.onCompleted: win.openPage("plugins")
    Timer {
        id: poll
        interval: 60
        repeat: true
        running: true
        onTriggered: {
            if (++root.ticks > 160) {
                root.check(false, "timed out at step " + root.step + ": " + root.kde.status);
                root.finish();
                return;
            }
            if (!win.loadedPage || !Services.Settings.ready || !Services.Theme.pathFor("nord")) return;
            const home = Services.Paths.home + "/";
            const savedText = root.file(Services.Paths.settingsPath);
            const calls = root.file(home + "kde-calls");
            if (root.step === 13) {
                if (root.kde.permitted) return;
                root.check(root.toggle.checked, "malformed Settings revoked saved permission but left the previous On in memory");
                Services.Settings.fontSize = 19;
                root.step++;
                return;
            }
            let settings;
            try { settings = JSON.parse(savedText || "{}"); }
            catch (_) { return; }
            if (root.restarted) {
                if (root.ticks < 14) return;
                root.check(root.kde.permitted && calls === "RevenantA\nRevenantB",
                           "a fresh shell loads saved On without invoking KDE at startup");
                root.finish();
                return;
            }
            switch (root.step) {
            case 0:
                const find = item => item.objectName === "kdeThemeToggle" ? item : (item.children ?? []).map(find).find(Boolean);
                root.toggle = find(win.loadedPage) ?? null;
                if (!root.toggle) return;
                root.check(root.toggle.checked === false && calls === "", "startup on saved Nord leaves KDE alone; switch defaults off");
                root.toggle.keyActivate();
                root.step++;
                break;
            case 1:
                if (!root.kde.permitted || settings.plugins?.kdeTheme !== true) return;
                root.check(calls === "", "real toggle persisted On without invoking KDE");
                Services.Settings.fontSize = 17;
                Services.Colors.previewSlug = "dracula";
                root.step++;
                break;
            case 2:
                if (settings.general?.fontSize !== 17) return;
                root.check(settings.plugins?.kdeTheme === true, "unrelated save preserved a valid KDE opt-in");
                root.check(calls === "", "live preview did not invoke KDE");
                Services.Colors.previewSlug = "";
                Services.Theme.apply("dracula");
                root.step++;
                break;
            case 3:
                if (!root.kde.status.startsWith("Selected RevenantA")) return;
                root.check(calls === "RevenantA", "first committed Apply selected the first slot");
                Services.Theme.apply("nord");
                root.step++;
                break;
            case 4:
                if (!root.kde.status.startsWith("Selected RevenantB")) return;
                root.check(calls === "RevenantA\nRevenantB", "second committed Apply selected the other slot");
                Services.Theme.apply("nord");
                root.step++;
                break;
            case 5:
                if (!root.kde.status.includes("is unchanged")) return;
                root.check(calls === "RevenantA\nRevenantB", "unchanged active scheme does not dispatch again");
                root.marker("hold-kde", "overlap");
                Services.Theme.apply("dracula");
                root.step++;
                break;
            case 6:
                if (!root.file(home + "kde-waiting-overlap")) return;
                Services.Theme.apply("nord");
                root.marker("release-kde-overlap");
                root.step++;
                break;
            case 7:
                if (!root.file(home + "kde-reply-overlap") || !root.kde.status.includes("is unchanged")) return;
                root.check(root.file(home + "kde-reply-overlap") === "cancel" && calls === "RevenantA\nRevenantB",
                           "newer Apply from the same shell supersedes a held dispatch");
                root.marker("hold-kde", "revoke");
                Services.Theme.apply("dracula");
                root.step++;
                break;
            case 8:
                if (!root.file(home + "kde-waiting-revoke")) return;
                root.toggle.keyActivate();
                root.step++;
                break;
            case 9:
                if (!root.file(home + "kde-save-waiting")) return;
                root.check(!root.toggle.checked && settings.plugins?.kdeTheme === true, "late live Off while disk still says On");
                root.marker("release-kde-revoke");
                root.step++;
                break;
            case 10:
                if (root.file(home + "kde-reply-revoke") === "") return;
                root.check(root.file(home + "kde-reply-revoke") === "cancel" && calls === "RevenantA\nRevenantB",
                           "production handshake refused late dispatch without a third tool invocation");
                root.marker("release-kde-save");
                root.step++;
                break;
            case 11:
                if (settings.plugins?.kdeTheme !== false || Services.Settings.savedKdeTheme) return;
                root.check(root.file(home + ".config/kdeglobals").endsWith("ColorScheme=RevenantB"),
                           "persisted Off left the active KDE scheme unchanged");
                root.toggle.keyActivate();
                root.step++;
                break;
            case 12:
                if (!root.kde.permitted || settings.plugins?.kdeTheme !== true) return;
                writer.path = Services.Paths.settingsPath;
                writer.setText(savedText.replace(/^\{/, '{"invalid":NaN,'));
                root.step++;
                break;
            case 14:
                if (settings.general?.fontSize !== 19 || root.toggle.checked !== settings.plugins?.kdeTheme) return;
                root.check(settings.plugins.kdeTheme === false && !root.kde.permitted,
                           "unrelated save persisted the font edit without restoring KDE opt-in from malformed Settings");
                root.check(calls === "RevenantA\nRevenantB", "unrelated saves did not invoke KDE");
                root.finish();
                break;
            }
        }
    }
}
