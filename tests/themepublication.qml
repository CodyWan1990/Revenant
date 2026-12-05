//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Io
import "panels" as Panels
import "services" as Services

ShellRoot {
    id: root
    property int step: 0
    property int failures: 0
    property string firstKittyPalette: ""

    Panels.SettingsWindow { id: win; closeOnFocusLoss: false }
    FileView { id: file; blockAllReads: true; printErrors: false }
    Component.onCompleted: win.openPage("plugins")

    function read(path) {
        file.path = path;
        file.reload();
        return file.text();
    }

    function find(item, name) {
        if (item.objectName === name) return item;
        for (const child of item.children ?? []) {
            const target = find(child, name);
            if (target) return target;
        }
        return null;
    }

    function check(ok, message) {
        console.warn((ok ? "  ok: " : "FAIL: ") + message);
        if (!ok) failures++;
    }

    function finish() {
        poll.stop();
        console.warn(failures ? "RESULT: theme templates FAILED" : "RESULT: all theme templates passed");
    }

    Timer {
        id: poll
        interval: 100
        repeat: true
        running: true
        property int ticks: 0
        onTriggered: {
            if (++ticks > 100) {
                root.check(false, "theme templates timed out at step " + root.step);
                root.finish();
                return;
            }
            const settings = Services.Settings;
            const theme = Services.Theme;
            const config = Services.Paths.configDir;
            const base = config + "/integrations/";
            const disk = JSON.parse(root.read(Quickshell.env("HOME") + "/dotfiles/settings.json") || "{}");
            const page = win.loadedPage;
            if (!page || !settings.ready || !theme.slugs.includes("nord") || !theme.currentSlug) return;
            const kitty = root.find(page, "kittyThemeToggle");
            if (!kitty) return;
            switch (root.step) {
            case 0:
                root.check(settings.themeTemplates.join() === "qt,kde" && !kitty.checked,
                           "legacy opt-ins migrate and other templates default off");
                root.check(!root.read(base + "qt/palette.conf"), "startup does not publish templates");
                Services.Colors.previewSlug = "dracula";
                root.find(page, "kdeThemeToggle").toggled(false);
                kitty.toggled(true);
                root.find(page, "i3ThemeToggle").toggled(true);
                settings.i3SettingsEnabled = false;
                settings.barHeight = 34;
                root.step++;
                break;
            case 1:
                if (disk.bar?.height !== 34) return;
                root.check(disk.theme?.templates?.join() === "qt,kitty,i3" && disk.plugins?.i3Settings?.enabled === false,
                           "the linked Settings file saves template opt-outs, i3 editor preference and bar height");
                root.check(!root.read(base + "kitty/revenant.conf"), "toggles and preview do not publish");
                theme.reapplyExternals();
                root.step++;
                break;
            case 2:
                root.check(!theme.templatesRunning && !root.read(base + "qt/palette.conf"),
                           "rerunning personal hooks does not publish templates");
                theme.apply("nord");
                root.step++;
                break;
            case 3:
                if (!theme.templateResults.kitty || theme.templatesRunning) return;
                root.firstKittyPalette = root.read(base + "kitty/revenant.conf");
                root.check(root.firstKittyPalette.includes("background #2e3440") && root.read(base + "qt/palette.conf").includes("#2e3440"),
                           "committing Nord publishes the opted-in Kitty and Qt palettes");
                root.check(root.read(base + "i3/colors.config").includes("client.background #2e3440"),
                           "i3 publishes from a fresh setup with its editors disabled");
                kitty.toggled(false);
                root.step++;
                break;
            case 4:
                if (disk.theme?.templates?.join() !== "qt,i3") return;
                theme.apply("gruvbox");
                root.step++;
                break;
            case 5:
                if (!root.read(base + "qt/palette.conf").includes("#282828") || theme.templatesRunning) return;
                root.check(root.read(base + "kitty/revenant.conf") === root.firstKittyPalette,
                           "turning a template off keeps its last generated file");
                root.check(root.read(base + "i3/colors.config").includes("client.background #282828"),
                           "subsequent Apply updates the still-enabled i3 palette");
                root.finish();
                break;
            }
        }
    }
}
