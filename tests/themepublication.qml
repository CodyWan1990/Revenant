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

    Panels.SettingsWindow { id: win; closeOnFocusLoss: false; implicitWidth: 1100 }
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
            const kittyConfig = Services.Paths.home + "/.config/kitty/kitty.conf";
            const customKitty = "font_size 12\ninclude local.conf\n";
            const disk = JSON.parse(root.read(Quickshell.env("HOME") + "/dotfiles/settings.json") || "{}");
            const page = win.loadedPage;
            if (!page || !settings.ready || theme.loading || !theme.slugs.includes("nord")) return;
            const kitty = root.find(page, "kittyThemeToggle");
            const apply = root.find(page, "applyThemeTemplates");
            const qtSetup = root.find(page, "qtThemeSetup");
            const gtkSetup = root.find(page, "gtkThemeSetup");
            const kittySetup = root.find(page, "kittyThemeSetup");
            if (!kitty || !apply || !qtSetup || !gtkSetup) return;
            switch (root.step) {
            case 0:
                root.check(settings.themeTemplates.join() === "qt,kde" && !kitty.checked,
                           "legacy opt-ins migrate and other templates default off");
                root.check(!root.read(base + "qt/palette.conf"), "startup does not publish templates");
                root.check(root.read(kittyConfig) === customKitty, "startup preserves kitty.conf");
                Services.Colors.previewSlug = "nord";
                root.find(page, "kdeThemeToggle").toggled(false);
                kitty.keyActivate();
                root.find(page, "gtkThemeToggle").toggled(true);
                root.find(page, "i3ThemeToggle").toggled(true);
                settings.i3SettingsEnabled = false;
                settings.barHeight = 34;
                root.step++;
                break;
            case 1:
                if (theme.templatesRunning || disk.bar?.height !== 34 || !disk.theme?.templates?.includes("kitty")) return;
                root.check(disk.theme?.templates?.join() === "qt,gtk,i3,kitty" && disk.plugins?.i3Settings?.enabled === false,
                           "the linked Settings file saves template opt-outs, i3 editor preference and bar height");
                root.check(!root.read(base + "qt/palette.conf")
                           && root.read(base + "gtk/gtk4.css").includes("#282a36")
                           && root.read(base + "i3/colors.config").includes("client.background #282a36"),
                           "enabling two templates queues both using Dracula without republishing Qt or using the preview");
                root.check(root.read(kittyConfig) === customKitty + "include " + base + "kitty/revenant.conf\n"
                           && root.read(base + "kitty/revenant.conf").includes("background #282a36"),
                           "enabling Kitty appends its include and publishes the default Dracula palette");
                theme.reapplyExternals();
                root.step++;
                break;
            case 2:
                root.check(!theme.templatesRunning && !root.read(base + "qt/palette.conf"),
                           "rerunning personal hooks does not publish templates");
                Services.Colors.previewSlug = "nord";
                root.check(apply.enabled && !theme.currentSlug, "Apply is available before the first theme selection");
                apply.clicked();
                root.step++;
                break;
            case 3:
                if (!theme.templateResults.gtk || theme.templatesRunning) return;
                root.check(root.read(base + "qt/palette.conf").includes("#282a36")
                           && root.read(base + "gtk/gtk4.css").includes("#282a36") && !theme.currentSlug,
                           "fresh Apply publishes Dracula for Qt and GTK while previewing another theme");
                theme.apply("nord");
                root.step++;
                break;
            case 4:
                if (theme.templatesRunning || !root.read(base + "qt/palette.conf").includes("#2e3440")) return;
                root.firstKittyPalette = root.read(base + "kitty/revenant.conf");
                root.check(root.firstKittyPalette.includes("background #2e3440") && root.read(base + "qt/palette.conf").includes("#2e3440"),
                           "committing Nord publishes the opted-in Kitty and Qt palettes");
                root.check(root.read(base + "i3/colors.config").includes("client.background #2e3440"),
                           "i3 publishes from a fresh setup with its editors disabled");
                kitty.keyActivate();
                root.step++;
                break;
            case 5:
                if (disk.theme?.templates?.join() !== "qt,gtk,i3") return;
                root.check(root.read(kittyConfig) === customKitty, "disabling Kitty removes only the Revenant include");
                theme.apply("gruvbox");
                root.step++;
                break;
            case 6:
                if (!root.read(base + "qt/palette.conf").includes("#282828") || theme.templatesRunning) return;
                root.check(root.read(base + "kitty/revenant.conf") === root.firstKittyPalette,
                           "turning a template off keeps its last generated file");
                root.check(root.read(base + "i3/colors.config").includes("client.background #282828"),
                           "subsequent Apply updates the still-enabled i3 palette");
                settings.themeTemplates = ["i3"];
                root.step++;
                break;
            case 7:
                if (!qtSetup.visible || !qtSetup.enabled) return;
                root.check(qtSetup.text === "Set up and enable", "Qt setup is available while its template is off");
                qtSetup.keyActivate();
                root.step++;
                break;
            case 8:
                if (theme.templatesRunning) return;
                root.check(settings.themeTemplates.includes("qt") && !qtSetup.visible
                           && !page.nav.stops.some(stop => stop.item === qtSetup)
                           && root.read(Services.Paths.home + "/.config/qt5ct/qt5ct.conf").includes("style=Fusion"),
                           "Qt setup connects the palette, enables updates and removes the setup control from navigation");
                gtkSetup.keyActivate();
                root.step++;
                break;
            case 9:
                if (theme.templatesRunning || disk.theme?.templates?.join() !== "i3,qt,gtk") return;
                root.check(root.read(Services.Paths.home + "/.config/gtk-4.0/gtk.css").includes('/integrations/gtk/gtk4.css'),
                           "GTK setup connects the libadwaita stylesheet and enables future updates");
                settings.themeTemplates = settings.themeTemplates.concat("kitty");
                settings.themeHooksDisabled = [];
                theme.reapplyTemplates(["kitty"]);
                page.refresh();
                root.step++;
                break;
            case 10:
                if (!theme.templateResults.kitty?.error || theme.templatesRunning) return;
                settings.themeHooksDisabled = ["kitty"];
                root.step++;
                break;
            case 11:
                if (!disk.theme?.hooksDisabled?.includes("kitty")) return;
                if (!kittySetup?.visible || !kittySetup.enabled) return;
                root.check(kitty.checked && kittySetup.text === "Connect palette",
                           "an enabled Kitty template with a missing include offers to reconnect");
                kittySetup.keyActivate();
                root.step++;
                break;
            case 12:
                if (theme.templatesRunning) return;
                root.check(!kittySetup.visible && root.read(kittyConfig).includes("include " + base + "kitty/revenant.conf"),
                           "connecting Kitty restores the include and hides the control");
                const details = root.find(page, "kittyThemeDetails");
                const path = root.find(page, "kittyThemePath");
                const button = root.find(page, "kittyThemeDetailsButton");
                const kittyCard = root.find(page, "kittyThemeCard");
                const qtCard = root.find(page, "qtThemeCard");
                root.check(!theme.templateResults.kitty?.error && kittyCard.summary === "Connected",
                           "successful setup clears a previous publication error");
                root.check(kittyCard.x + kittyCard.width <= qtCard.x && qtCard.x + qtCard.width <= qtCard.parent.width,
                           "both columns and their switches fit within the theme section");
                root.check(!details.visible && !path.visible, "technical details and paths start collapsed");
                button.keyActivate();
                root.check(details.visible && path.visible && path.text.includes("kitty/revenant.conf"),
                           "Details reveals the selectable Kitty include");
                button.keyActivate();
                root.check(!details.visible, "Details can be closed again");
                root.finish();
                break;
            }
        }
    }
}
