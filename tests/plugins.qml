//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Io
import "services" as Services
import "panels" as Panels

// openPage is also the entry point used by the settingsPage IPC handler.
ShellRoot {
    id: root
    property int failures: 0
    property int step: 0
    readonly property bool restarted: Quickshell.env("REVENANT_TEST_PLUGINS_RESTART") === "1"

    Panels.SettingsWindow { id: win; closeOnFocusLoss: false }
    FileView {
        id: disk
        path: Services.Paths.settingsPath
        blockWrites: true
        printErrors: false
        onSaveFailed: error => {
            root.check(false, "could not delete the fixture preference: " + FileViewError.toString(error));
            root.finish();
        }
    }

    function readDisk() {
        disk.reload();
        disk.waitForJob();
        return JSON.parse(disk.text() || "{}");
    }

    function find(item, predicate) {
        if (!item) return null;
        if (predicate(item)) return item;
        for (const child of (item.children ?? [])) {
            const hit = find(child, predicate);
            if (hit) return hit;
        }
        return null;
    }

    function check(ok, message) {
        console.warn((ok ? "  ok: " : "FAIL: ") + message);
        if (!ok) failures++;
    }

    function finish() {
        poll.stop();
        console.warn(failures === 0 ? "RESULT: all plugin tests passed" : "RESULT: plugin tests FAILED");
    }

    function afterRestart(fallback) {
        const settings = Services.Settings;
        const tabs = Services.SettingsTabs;
        if (step === 0) {
            check(!settings.i3SettingsEnabled && Services.Wm.backend === "i3",
                  "fresh fixture loads the saved opt-out without changing the i3 backend");
            win.openPage("keybinds");
            check(win.pageId === fallback && win.page.id === fallback && !win.pendingJump,
                  "direct Keybinds entry after restart loads the fallback");
            const saved = readDisk();
            if (saved.plugins?.i3Settings?.enabled !== false) {
                check(false, "restarted fixture is missing the explicit false on disk");
                finish();
                return;
            }
            delete saved.plugins.i3Settings.enabled;
            step++;
            disk.setText(JSON.stringify(saved));
            return;
        }
        if (!settings.i3SettingsEnabled) return;
        check(readDisk().plugins?.i3Settings?.enabled === undefined && Services.Wm.backend === "i3",
              "deleting only the preference restores the default on the file watcher");
        check(win.pageId === fallback && tabs.pageById("keybinds") && tabs.aliases.keybinds_default_apps,
              "restoring the default brings back the same key and alias without reopening an editor");
        finish();
    }

    Component.onCompleted: win.openPage(restarted ? "about" : "plugins")

    Timer {
        id: poll
        interval: 100
        repeat: true
        running: true
        property int ticks: 0
        onTriggered: {
            if (++ticks > 100) {
                root.check(false, "Settings Loader timed out at step " + root.step);
                root.finish();
                return;
            }
            const search = root.find(win.contentItem, item => item.objectName === "settingsSearch");
            if (!win.loadedPage || !search || !Services.Settings.ready) return;
            const tabs = Services.SettingsTabs;
            const settings = Services.Settings;
            const fallback = tabs.pages[0].id;
            if (root.restarted) {
                root.afterRestart(fallback);
                return;
            }
            switch (root.step++) {
            case 0: {
                root.check(settings.i3SettingsEnabled && settings.themeTemplates.length === 0,
                           "i3 editors default on and app templates opt in independently");
                root.check(root.find(win.loadedPage, item => item.objectName === "gtkThemeToggle")?.checked === false,
                           "the GTK theme switch is off in the real Plugins Loader");
                root.check(win.isOpen && win.page.id === "plugins"
                           && win.visiblePages.some(p => p.id === "plugins" && p.child && p.category === "Shell"),
                           "the same Plugins route is now under Shell");
                root.check(root.find(win.loadedPage, item => item.label === "i3 Settings")?.checked,
                           "manager shows the enabled preference");
                const named = (item, name) => item && root.find(item, child => child.objectName === name);
                const bundled = named(win.loadedPage, "bundledPlugins");
                const windowManagers = named(bundled, "windowManagerPlugins");
                const bspwmCard = named(windowManagers, "bspwmSettingsCard");
                const bspwmToggle = named(bspwmCard, "bspwmSettingsToggle");
                root.check(bspwmToggle?.checked && !named(named(win.loadedPage, "personalPlugins"), "bspwmSettingsToggle"),
                           "BSPWM Settings has a card under bundled Window managers");
                root.check(named(windowManagers, "i3SettingsCard") && named(windowManagers, "sxhkdSettingsCard")
                           && named(bundled, "gtkThemeCard") && named(bundled, "bspwmThemeCard"),
                           "the bundled editors and theme integrations have their own cards");
                root.check([bspwmToggle, named(bundled, "gtkThemeToggle")].every(toggle => toggle
                           && toggle.x + toggle.width <= toggle.parent.width), "the switches fit inside their card headers");
                bspwmToggle?.keyActivate();
                root.check(!settings.bspwmSettingsEnabled && Services.Wm.backend === "i3",
                           "the BSPWM card's switch changes only its settings preference");
                bspwmToggle?.keyActivate();
                win.openPage("i3_integration");
                root.check(win.pageId === "plugins" && !tabs.pageById("i3_integration"),
                           "retired integration id routes to Plugins");
                win.openPage("about");
                search.text = "kde theme";
                break;
            }
            case 1:
                root.check(win.visiblePages.map(p => p.id).join(",") === "plugins" && win.pageId === "plugins",
                           "KDE Theme search takes the user back to Plugins");
                root.check(tabs.searchHit(tabs.pageById("plugins"), "include hub")?.alias === "i3_integration",
                           "legacy i3 integration search still resolves to the alias");
                search.text = "compositor";
                break;
            case 2:
                root.check(win.visiblePages.length === 0 && !tabs.pageById("picom") && !tabs.aliases.picom,
                           "no Compositor search result, page, or alias");
                search.text = "";
                break;
            case 3:
                win.openPage("picom");
                break;
            case 4:
                root.check(win.pageId === fallback && win.page.id === fallback,
                           "the retired id falls back to the first Settings page");
                settings.wmBackend = "i3";
                win.openPage("i3_options");
                break;
            case 5:
                if (!win.loadedPage.ready && win.page.id === "i3_options") { root.step--; break; }
                root.check(win.page.id === "i3_options" && "draft" in win.loadedPage,
                           "normal i3 entry loads the bundled Windows & gaps page");
                win.loadedPage.setOption("inner", 37);
                root.check(win.loadedPage.dirty && win.loadedPage.saved.inner === 10 && win.loadedPage.draft.inner === 37,
                           "fixture editor holds a distinctive unsaved gap change");
                settings.i3SettingsEnabled = false;
                break;
            case 6:
                root.check(win.pageId === fallback && win.zone === "sidebar" && !("draft" in win.loadedPage),
                           "opting out unloads the active editor and commits a safe fallback");
                root.check(!tabs.pageById("keybinds") && !tabs.aliases.keybinds_default_apps
                           && !tabs.rows.some(row => row.id === "wm") && tabs.pageById("autostart"),
                           "opt-out removes pages, alias and empty group, not shared Autostart");
                root.check(Services.Wm.backend === "i3" && Services.Wm.has("keybindList"),
                           "i3 and the keybind cheat-sheet capability stay active");
                win.openPage("i3_options");
                root.check(win.pageId === fallback && !win.pendingJump,
                           "direct Windows & gaps request while opted out stays on fallback");
                win.openPage("autostart");
                root.check(win.pageId === "autostart" && win.loadedPage, "shared Autostart still loads while opted out");
                win.openPage("keybinds_default_apps");
                search.text = "default app shortcuts";
                break;
            case 7:
                root.check(win.pageId === fallback && !win.pendingJump && win.visiblePages.length === 0,
                           "blocked alias can't leak a section into fallback or appear in search");
                search.text = "";
                settings.i3SettingsEnabled = true;
                break;
            case 8:
                root.check(win.pageId === fallback && tabs.pageById("keybinds") !== null,
                           "re-enabling does not reopen the old editor");
                win.openPage("i3_options");
                settings.wmBackend = "none";
                break;
            case 9:
                root.check(win.pageId === fallback && !tabs.pageById("i3_options") && settings.i3SettingsEnabled,
                           "loss of capability also falls back without overwriting the preference");
                win.openPage("i3_options");
                root.check(win.pageId === fallback && !win.pendingJump,
                           "a direct request without capability stays on fallback");
                settings.wmBackend = "i3";
                win.openPage("plugins");
                break;
            case 10: {
                const toggle = root.find(win.loadedPage, item => item.label === "i3 Settings");
                if (!toggle) { root.step--; break; }
                toggle.keyActivate();
                root.check(!settings.i3SettingsEnabled && Services.Wm.backend === "i3",
                           "real Plugins switch opts out without switching WM");
                break;
            }
            case 11: {
                const saved = root.readDisk();
                if (saved.plugins?.i3Settings?.enabled !== false || saved.wm?.backend !== "i3") {
                    root.step--;
                    break;
                }
                root.check(true, "debounced save wrote explicit false and retained i3 on disk");
                root.finish();
                break;
            }
            }
        }
    }
}
