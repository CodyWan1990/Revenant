//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Io
import "panels" as Panels
import "services" as Services

ShellRoot {
    id: root
    property int failures: 0
    property int step: 0
    property int commits: 0
    readonly property bool restarted: Quickshell.env("REVENANT_TEST_PERSONAL_RESTART") === "1"

    Panels.SettingsWindow { id: win; closeOnFocusLoss: false }
    Connections {
        target: Services.Theme
        function onThemeCommitStarted() { root.commits++; }
    }
    FileView {
        id: disk
        path: Services.Paths.settingsPath
        blockAllReads: true
        printErrors: false
    }

    FileView {
        id: dispatch
        path: Quickshell.env("HOME") + "/hooks.log"
        blockAllReads: true
        printErrors: false
    }

    function readDisk() {
        disk.reload();
        return JSON.parse(disk.text() || "{}");
    }

    function find(item, name) {
        if (item.objectName === name) return item;
        for (const child of (item.children ?? [])) {
            const hit = find(child, name);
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
        console.warn(failures === 0 ? "RESULT: all personal hook tests passed" : "RESULT: personal hook tests FAILED");
    }

    Component.onCompleted: win.openPage("theme_hooks")

    Timer {
        id: poll
        interval: 100
        running: true
        repeat: true
        property int ticks: 0
        onTriggered: {
            if (++ticks > 100) {
                root.check(false, "personal hook test timed out at step " + root.step);
                root.finish();
                return;
            }
            const page = win.loadedPage;
            if (!Services.Settings.ready || !page?.hooks?.length) return;
            const card = root.find(page.contentItem, "personalPlugins");
            const herdr = card && root.find(card, "personalHook-herdr");
            const hermes = card && root.find(card, "personalHook-hermes");
            if (root.restarted) {
                root.check(herdr && !herdr.checked && hermes?.checked
                           && Services.Settings.themeHooksDisabled.join() === "unrelated,herdr",
                           "a fresh Settings instance loads the persisted Personal switches");
                root.finish();
                return;
            }
            if (root.step === 0) {
                const tabs = Services.SettingsTabs;
                const titleY = card ? card.y - page.contentY : -1;
                root.check(win.pageId === "plugins" && card && page.entryItem === card && page.contentY > 0
                           && titleY >= 0 && titleY < page.height,
                           "legacy theme_hooks opens and scrolls to Personal in the Plugins Loader");
                root.check(!tabs.pageById("theme_hooks"), "the old Appearance page is no longer listed");
                root.check(page.hooks.map(hook => hook.id).join() === "herdr,hermes" && herdr && hermes,
                           "the two discovered scripts appear inside Personal in runner order");
                root.check(herdr?.checked && !hermes?.checked && herdr.hook.label === "Herdr"
                           && herdr.hook.summary === "Herdr colours." && herdr.hook.details === "Fixture only."
                           && herdr.hook.path === Services.Paths.configDir + "/hooks/theme.d/25-herdr.sh",
                           "hooks keep saved toggle state and script-specific metadata");
                root.check(!root.find(page.contentItem, "blockGtkHooks") && root.readDisk().theme.hooksDisabled.join() === "hermes,unrelated",
                           "opening Personal adds no GTK block or disable");
                if (root.failures) { root.finish(); return; }
                herdr.toggled(false);
                hermes.toggled(true);
                root.step++;
            } else if (root.step === 1) {
                if (root.readDisk().theme.hooksDisabled.join() !== "unrelated,herdr" || !Services.Theme.currentSlug) return;
                dispatch.reload();
                root.check(!herdr.checked && hermes.checked && !dispatch.text(), "toggles save only the requested IDs without running hooks");
                root.find(card, "reapplyPersonalHooks").keyActivate();
                root.step++;
            } else {
                dispatch.reload();
                const text = dispatch.text();
                if (!text) return;
                root.check(text.trim() === "hermes nord" && root.commits === 0,
                           "explicit re-apply runs only the enabled fixture hook without committing a theme");
                root.finish();
            }
        }
    }
}
