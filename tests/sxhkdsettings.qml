//@ pragma UseQApplication
import QtQuick
import Quickshell
import "panels" as Panels
import "services" as Services

ShellRoot {
    id: root
    property int stage: 0
    property int failures: 0
    Panels.SettingsWindow { id: win; closeOnFocusLoss: false }

    function find(item, name) {
        if (item.objectName === name) return item;
        for (const child of item.children ?? []) {
            const match = find(child, name);
            if (match) return match;
        }
        return null;
    }

    function check(ok, message) {
        console.warn((ok ? "  ok: " : "FAIL: ") + message);
        if (!ok) failures++;
    }

    function visibleButton(item, text) {
        for (const child of item.children ?? []) {
            if (!child.visible) continue;
            if (child.text === text && typeof child.keyActivate === "function") return child;
            const match = visibleButton(child, text);
            if (match) return match;
        }
        return null;
    }

    function finish() {
        poll.stop();
        console.warn(failures ? "RESULT: sxhkd settings tests FAILED" : "RESULT: all sxhkd settings tests passed");
    }

    Timer {
        id: poll
        interval: 100
        running: true
        repeat: true
        property int ticks: 0
        onTriggered: {
            if (++ticks > 100) {
                root.check(false, "Timed out at stage " + root.stage);
                root.finish();
                return;
            }
            const route = "sxhkd_keybinds";
            const settings = Services.Settings;
            const tabs = Services.SettingsTabs;
            if (!settings.ready) return;
            switch (root.stage) {
            case 0:
                root.check(!tabs.pageById(route), "sxhkd editor starts hidden");
                settings.wmBackend = "i3";
                win.openPage("plugins");
                root.stage++;
                break;
            case 1: {
                const toggle = win.loadedPage && root.find(win.loadedPage, "sxhkdSettingsToggle");
                if (!toggle) return;
                toggle.keyActivate();
                root.check(settings.sxhkdSettingsEnabled && !tabs.pageById(route) && !!tabs.pageById("keybinds"),
                           "i3 keeps its own shortcuts and hides sxhkd even when the plugin is enabled");
                settings.wmBackend = "none";
                root.check(!tabs.rows.some(row => row.id === "wm"), "no supported WM hides the whole category");
                settings.wmBackend = "bspwm";
                win.openPage(route);
                root.stage++;
                break;
            }
            case 2: {
                const page = win.loadedPage;
                if (!page?.config || page.busy) return;
                root.check(win.pageId === route && page.config.bindings[0].section === "Applications",
                           "the enabled plugin opens in BSPWM and reads sectioned shortcuts");
                root.check(!root.find(page, "reloadSxhkd").enabled, "reload requires an active sxhkd daemon");
                if (!Services.Apps.pickable.some(app => app.title === "Fixture Calculator")) return;
                root.check(page.bindings[0].action === "Open Fixture Calculator" && page.bindings[1].action === "Close window",
                           "installed apps and BSPWM shell commands have readable names");
                root.check(page.actionChoices.includes("Open clipboard history")
                           && page.describe("qs -c revenant ipc call shell clipboard") === "Open clipboard history"
                           && page.describe("qs ipc --path '/tmp/test folder/shell.qml' call shell clipboard") === "Open clipboard history",
                           "Revenant panel actions are named for both starter command forms");
                root.check(page.describe("bspc node -f {west,south,north,east}") === "Focus windows by direction",
                           "a grouped BSPWM shortcut keeps an action label for the group");
                root.check(page.bindings.filter(binding => binding.section === "Audio").map(binding => binding.action).join(",")
                           === "Lower volume,Raise volume", "non-directional groups show individual rows by default");
                root.check(page.describe("if command -v calculator >/dev/null; then calculator; else flatpak run revenant-test-calculator; fi")
                           === "Open Fixture Calculator", "an app launch with a Flatpak fallback still shows the app name");
                const list = root.find(page, "sxhkdShortcutList");
                root.check(list.width === page.rowWidth && !root.find(page, "sxhkdHotkey").visible,
                           "the browse view gives the shortcut list the full width before editing");
                root.check(page.sectionState.openSections.join(",") === "Applications",
                           "the first section starts open so shortcuts are visible immediately");
                page.query = "close window";
                root.check(page.rows.length === 2 && page.rows[1].binding.action === "Close window",
                           "search matches action names");
                page.query = "";
                page.selectBinding(page.bindings[0]);
                root.check(root.find(page, "sxhkdHotkey").visible, "selecting a shortcut reveals the edit form");
                root.find(page, "recordSxhkdKeys").keyActivate();
                root.check(page.busy, "Record keys starts capture from the editor");
                root.stage++;
                break;
            }
            case 3: {
                const page = win.loadedPage;
                if (page.busy) return;
                root.check(root.find(page, "sxhkdHotkey").text === "super + ~@Return"
                           && page.config.bindings[0].keys === "super + ~@b",
                           "capture fills the draft and keeps release and replay flags");
                root.find(page, "newSxhkdShortcut").keyActivate();
                root.find(page, "sxhkdActionPicker").selected("Custom command");
                root.find(page, "sxhkdSection").text = "Tools";
                root.find(page, "sxhkdHotkey").text = "super + e";
                root.find(page, "sxhkdCommand").text = "xterm";
                root.find(page, "sxhkdActionName").text = "Open my terminal";
                root.find(page, "saveSxhkdShortcut").keyActivate();
                root.stage++;
                break;
            }
            case 4: {
                const page = win.loadedPage;
                if (page.busy) return;
                root.check(page.config.bindings.some(binding => binding.keys === "super + e"
                           && binding.section === "Tools" && binding.label === "Open my terminal")
                           && page.sectionState.isExpanded("Tools"), "save writes a new section and its named action");
                root.find(page, "newSxhkdShortcut").keyActivate();
                root.find(page, "sxhkdActionPicker").selected("Focus window left");
                root.find(page, "sxhkdHotkey").text = "super + h";
                root.find(page, "saveSxhkdShortcut").keyActivate();
                root.stage++;
                break;
            }
            case 5: {
                const page = win.loadedPage;
                if (page.busy) return;
                root.check(page.config.bindings.some(binding => binding.keys === "super + h"
                           && binding.section === "Windows" && binding.command === "bspc node -f west"),
                           "a preset writes the BSPWM command in the matching section");
                root.find(page, "newSxhkdShortcut").keyActivate();
                root.find(page, "sxhkdActionPicker").selected("Open an app");
                const picker = root.find(page, "sxhkdAppPicker");
                root.check(picker.visible && picker.filterable && picker.model.includes("Fixture Calculator"),
                           "the app action opens the installed app dropdown");
                picker.selected("Fixture Calculator");
                const applicationCommand = root.find(page, "sxhkdCommand").text;
                root.check(applicationCommand.startsWith("gtk-launch revenant-test-calculator"),
                           "choosing a desktop app produces its launch command");
                root.find(page, "sxhkdHotkey").text = "super + c";
                root.find(page, "saveSxhkdShortcut").keyActivate();
                root.stage++;
                break;
            }
            case 6: {
                const page = win.loadedPage;
                if (page.busy) return;
                root.check(page.bindings.some(binding => binding.keys === "super + c"
                           && binding.section === "Applications" && binding.action === "Open Fixture Calculator"),
                           "the saved app shortcut uses the installed app's name");
                page.selectBinding(page.bindings.find(binding => binding.action === "Raise volume"));
                root.find(page, "sxhkdHotkey").text = "super + F10";
                root.find(page, "saveSxhkdShortcut").keyActivate();
                root.stage++;
                break;
            }
            case 7: {
                const page = win.loadedPage;
                if (page.busy) return;
                const audio = page.config.bindings.filter(binding => binding.section === "Audio");
                root.check(audio.length === 2 && audio[0].keys === "super + F11" && audio[1].keys === "super + F10",
                           "editing one automatic row writes separate bindings and keeps the neighboring chord");
                page.query = "swap windows by direction";
                page.selectBinding(page.bindings.find(binding => binding.splitCount === 4));
                const layout = root.find(page, "sxhkdDirectionLayout");
                root.check(layout.visible && layout.currentValue === "Vim keys", "a grouped swap detects its Vim layout");
                layout.selected("Arrow keys");
                root.stage++;
                break;
            }
            case 8: {
                const page = win.loadedPage;
                if (page.busy) return;
                root.check(root.find(page, "sxhkdHotkey").text === "super + shift + {Left,Down,Up,Right}",
                           "the Arrow keys layout keeps the group and modifiers");
                root.find(page, "saveSxhkdShortcut").keyActivate();
                root.stage++;
                break;
            }
            case 9: {
                const page = win.loadedPage;
                if (page.busy) return;
                page.selectBinding(page.bindings.find(binding => binding.directional));
                const split = root.find(page, "splitSxhkdShortcut");
                root.check(split.visible && split.enabled && split.text === "Split into 4 shortcuts",
                           "a grouped shortcut offers a split action");
                split.keyActivate();
                root.stage++;
                break;
            }
            case 10: {
                const page = win.loadedPage;
                if (page.busy) return;
                const swaps = page.bindings.filter(binding => binding.command.startsWith("bspc node -s "));
                root.check(swaps.length === 4 && swaps.every(binding => binding.section === "Windows")
                           && swaps[0].keys === "super + shift + Left" && swaps[0].action === "Swap window left"
                           && swaps[3].keys === "super + shift + Right" && swaps[3].action === "Swap window right"
                           && page.query === "" && page.sectionState.isExpanded("Windows"),
                           "split swaps become named individual rows in the original section");
                page.selectBinding(swaps[1]);
                root.check(root.find(page, "sxhkdHotkey").text === "super + shift + Down"
                           && root.find(page, "sxhkdActionPicker").currentValue === "Swap window down"
                           && !root.find(page, "splitSxhkdShortcut").visible,
                           "a split binding can be edited independently");
                root.find(page, "newSxhkdShortcut").keyActivate();
                root.find(page, "sxhkdActionPicker").selected("Focus windows by direction");
                root.check(root.find(page, "sxhkdDirectionLayout").currentValue === "Arrow keys"
                           && root.find(page, "sxhkdHotkey").text === "super + {Left,Down,Up,Right}",
                           "new directional actions start with the Arrow keys layout");
                page.selectBinding(page.bindings.find(binding => binding.action === "Open my terminal"));
                root.stage++;
                break;
            }
            case 11: {
                const page = win.loadedPage;
                const remove = root.find(page, "removeSxhkdShortcut");
                remove.arm();
                page.selectBinding(page.bindings.find(binding => binding.action === "Close window"));
                root.check(!remove.armed, "selecting another shortcut cancels an armed removal");
                remove.disarm();
                remove.arm();
                root.check(page.closeDetail() && !remove.armed, "Escape can dismiss the question without closing the editor");
                page.selectBinding(page.bindings.find(binding => binding.action === "Open my terminal"));
                root.stage++;
                break;
            }
            case 12: {
                const page = win.loadedPage;
                const remove = root.find(page, "removeSxhkdShortcut");
                let mouse;
                try {
                    mouse = Qt.createQmlObject('import QtTest; TestCase { when: false }', win.contentItem);
                } catch (error) {
                    console.warn("  skip: real mouse events (QtTest QML module not installed)");
                    settings.wmBackend = "i3";
                    root.stage = 14;
                    break;
                }
                page.refreshStops();
                page.setCursor(page.nav.stops.findIndex(stop => stop.item === remove));
                const idle = root.visibleButton(remove, "Remove");
                mouse.mouseClick(idle, idle.width / 2, idle.height / 2, Qt.LeftButton);
                root.check(remove.armed && !page.busy, "the first mouse click only asks for confirmation");
                if (remove.armed) {
                    const accept = root.visibleButton(remove, "Remove");
                    mouse.mouseMove(accept, accept.width / 2, accept.height / 2);
                    mouse.mouseMove(win.contentItem, 10, 10);
                    root.check(remove.armed, "moving the pointer away briefly keeps the second click available");
                    page.clearCursor();
                    root.check(remove.armed, "losing the keyboard highlight keeps a mouse confirmation available");
                    if (remove.armed) mouse.mouseClick(accept, accept.width / 2, accept.height / 2, Qt.LeftButton);
                }
                mouse.destroy();
                root.stage++;
                break;
            }
            case 13:
                if (win.loadedPage.busy) return;
                root.check(!win.loadedPage.bindings.some(binding => binding.action === "Open my terminal")
                           && win.loadedPage.bindings.some(binding => binding.action === "Close window"),
                           "the second click removes only the intended shortcut");
                settings.wmBackend = "i3";
                root.stage++;
                break;
            case 14:
                root.check(win.pageId !== route && !tabs.pageById(route) && settings.sxhkdSettingsEnabled,
                           "switching to i3 unloads the editor and keeps its preference");
                settings.wmBackend = "bspwm";
                root.check(!!tabs.pageById(route), "returning to BSPWM restores the enabled editor");
                settings.sxhkdSettingsEnabled = false;
                root.check(!tabs.pageById(route), "turning the plugin off hides the editor in BSPWM");
                root.finish();
                break;
            }
        }
    }
}
