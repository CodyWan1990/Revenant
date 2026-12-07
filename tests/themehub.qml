//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Io
import "components" as Components
import "services" as Services
import "widgets" as Widgets

/// Quick theme's galleries use the ordinary appearance services. The wallpaper
/// process uses the tests/bin stand-ins and the theme files live in the fixture.
ShellRoot {
    id: root

    property int failures: 0
    property int step: 0
    property double wallpaperDeadline: 0
    property bool seeded: false
    property string settingsPage: ""
    readonly property string pictures: Services.Paths.home + "/pictures"
    property var popup: null
    readonly property var frame: popup?.contentData[0]
    Component.onCompleted: popup = widget.resources.find(item => item instanceof Components.WidgetPopup)

    function check(ok, message) {
        console.warn((ok ? "  ok: " : "FAIL: ") + message);
        if (!ok) failures++;
    }

    function find(node, matches) {
        for (const child of node.children ?? []) {
            if (matches(child)) return child;
            const hit = find(child, matches);
            if (hit) return hit;
        }
        return null;
    }

    FloatingWindow {
        id: bar
        implicitWidth: 800
        implicitHeight: 30
        visible: true
        readonly property bool preview: false
        readonly property int fontSize: 14
        readonly property int smallFontSize: 12
        readonly property string fontFamily: Services.Settings.fontFamily
        readonly property var profile: Services.Settings.sharedBar

        Widgets.ThemeSwitcher {
            id: widget
            bar: bar
            x: 200
            width: implicitWidth
            height: bar.implicitHeight
        }
    }

    Connections {
        target: Services.Actions
        function onSettingsPage(id) { root.settingsPage = id; }
    }

    Process {
        running: true
        command: ["python3", "-c", `
import json, sys
from pathlib import Path
pictures, themes = map(Path, sys.argv[1:])
pictures.mkdir(parents=True, exist_ok=True)
themes.mkdir(parents=True, exist_ok=True)
for slug, name, dark in [("test-dark", 123, True), ("test-light", "Test Light", False)]:
    palette = dict(zip(["bg", "red", "green", "yellow", "blue", "mauve", "cyan", "fg"],
                       ["161820" if dark else "eeeeee", "b95060", "6f9957", "b89942", "5577aa", "99668f", "66999f", "996e62"]))
    (themes / (slug + ".json")).write_text(json.dumps({"meta": {"name": name, "dark": dark}, "palette": palette}))
for name in ["first", "second"]:
    (pictures / (name + ".png")).write_bytes(b"P6\\n1 1\\n255\\n\\x40\\x80\\xc0")
`, root.pictures, Services.Paths.userThemesDir]
        onExited: code => {
            if (code === 0) root.seeded = true;
            else console.warn("RESULT: theme hub fixture FAILED");
        }
    }

    Process {
        id: addWallpaper
        command: ["cp", root.pictures + "/first.png", root.pictures + "/Third.PNG"]
    }

    Timer {
        interval: 300
        repeat: true
        running: true
        onTriggered: {
            if (!root.seeded || !Services.Settings.ready) return;
            if (root.step === 0) {
                Services.Settings.wallpaperDir = root.pictures;
                widget.clicked();
                root.step++;
                return;
            }
            if (Services.Theme.themes.length !== 2) return;
            if (root.step === 3 && Services.Wallpaper.files.length !== 2) return;
            if (root.step === 7 && Services.Wallpaper.files.length !== 3) return;
            const pendingWallpaper = root.step === 4 ? "/first.png" : root.step === 6 ? "/second.png" : "";
            if (pendingWallpaper && Date.now() < root.wallpaperDeadline
                    && Services.Wallpaper.current["*"] !== root.pictures + pendingWallpaper) return;

            const grid = root.find(root.frame, i => i.itemAtIndex !== undefined);
            const tabs = root.find(root.frame, i => i.sections !== undefined);
            switch (root.step++) {
            case 1: {
                root.check(root.popup.isOpen && widget.activeSection === "colours", "opens to Colours when there are no looks");
                root.check(Services.Wallpaper.files.length === 0, "the wallpaper directory is still unlisted while browsing Colours");
                root.check(Services.Theme.names["test-dark"] === "test-dark", "a non-string theme name falls back to its slug");
                root.check(grid.count === 2 && !grid.inlineHeader, "shows the themes below the pinned controls");
                const filter = root.find(root.frame, i => i.currentValue === "all" && i.valueAt !== undefined);
                filter.selected("light");
                break;
            }
            case 2: {
                root.check(grid.count === 1 && grid.model[0].slug === "test-light", "Light filters the theme cards");
                const card = root.find(grid.itemAtIndex(0), i => i.theme?.slug === "test-light");
                card.clicked();
                root.check(Services.Theme.currentSlug === "test-light" && root.popup.isOpen,
                           "picking a theme applies it and keeps the hub open by default");
                widget.instance = { wallpaperColumns: 3, closeOnPick: true };
                tabs.selected("wallpapers");
                break;
            }
            case 3: {
                root.check(grid.count === 2 && grid.columns === 3, "Wallpapers uses the configured gallery columns");
                const photo = root.find(grid.itemAtIndex(0), i => i.path?.endsWith("/first.png"));
                photo.clicked();
                root.wallpaperDeadline = Date.now() + 5000;
                root.check(!root.popup.isOpen, "close after picking works for wallpapers");
                addWallpaper.running = true;
                break;
            }
            case 4:
                root.check(Services.Wallpaper.current["*"] === root.pictures + "/first.png",
                           "a gallery choice applies the wallpaper to all monitors");
                Services.Settings.saveThemePreset({ name: "Night", theme: "test-dark", wallpapers: root.pictures + "/second.png" });
                widget.clicked();
                root.find(root.frame, i => i.sections !== undefined).selected("looks");
                break;
            case 5: {
                const tile = root.find(grid.itemAtIndex(0), i => i.preset?.id === "night");
                root.check(grid.count === 1 && tile.showEdit === false, "the saved look appears as an apply-only card");
                tile.clicked();
                root.wallpaperDeadline = Date.now() + 5000;
                root.check(Services.Theme.currentSlug === "test-dark" && !root.popup.isOpen, "picking a look applies it and closes the hub");
                break;
            }
            case 6:
                root.check(Services.Wallpaper.current["*"] === root.pictures + "/second.png", "the look applies its saved wallpaper");
                widget.instance = { showPresets: false, showColours: false, maxPopupHeight: 120 };
                widget.clicked();
                break;
            case 7: {
                root.check(widget.sections.length === 1 && widget.activeSection === "wallpapers",
                           "hidden tabs fall back to the enabled section");
                root.check(grid.model.join(",") === "first.png,second.png,Third.PNG",
                           "new files appear in the watched gallery in locale-aware order");
                root.check(root.popup.contentHeight === 120 && grid.inlineHeader && grid.headerItem.height > 0,
                           "a short popup scrolls its controls with the gallery");
                const manage = root.find(root.frame, i => i.text === "Wallpaper settings" && i.keyActivate !== undefined);
                manage.clicked();
                root.check(root.settingsPage === "wallpapers" && !root.popup.isOpen, "the shortcut opens the matching Settings page");
                widget.instance = { showPresets: false, showColours: false, showWallpapers: false };
                widget.clicked();
                break;
            }
            default:
                root.check(grid.count === 0 && !!root.find(root.frame, i => i.text === "Appearance settings"),
                           "the settings shortcut is available with all tabs disabled");
                stop();
                console.warn(root.failures ? "RESULT: theme hub tests FAILED" : "RESULT: all theme hub tests passed");
            }
        }
    }
}
