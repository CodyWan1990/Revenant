//@ pragma UseQApplication
import QtQuick
import Quickshell
import "panels" as Panels
import "services" as Services

ShellRoot {
    id: root
    property int failures: 0
    property int step: 0
    property string requestedPage: ""
    readonly property string aliasId: "keybinds_default_apps"
    function check(condition, label) {
        if (condition) console.warn("  ok: " + label);
        else { console.warn("FAIL: " + label); failures++; }
    }
    function find(item, predicate) {
        if (!item) return null;
        if (predicate(item)) return item;
        for (const child of item.children ?? []) {
            const found = find(child, predicate);
            if (found) return found;
        }
        return null;
    }
    function link() {
        return find(win.loadedPage, item => item.text === "Keyboard shortcuts for these apps");
    }

    Panels.SettingsWindow { id: win }
    Connections {
        target: Services.Actions
        function onSettingsPage(id) {
            root.requestedPage = id;
            win.openPage(id, true);
        }
    }
    Timer {
        id: poll
        interval: 100
        running: true
        repeat: true
        property int ticks: 0
        onTriggered: {
            if (++ticks > 100) {
                console.warn("RESULT: Default apps handoff FAILED at step " + root.step);
                stop();
                return;
            }
            try { root.advance(); }
            catch (err) { console.warn("RESULT: Default apps handoff FAILED: " + err); stop(); }
        }
    }
    function advance() {
        const field = find(win.contentItem, item => item.objectName === "settingsSearch");
        switch (step) {
        case 0:
            if (!Services.Wm.has("i3Config")) return;
            win.openPage("apps");
            break;
        case 1:
        case 4:
            if (!field || !link()?.visible) return;
            field.text = "default apps";
            break;
        case 2:
            check(win.visiblePages.map(row => row.id).join() === "apps", "the filter excludes Keybinds before activating the link");
            link().keyActivate();
            check(requestedPage === aliasId, "keyboard follows the shared Settings action and alias");
            break;
        case 3:
        case 6:
            if (win.loadedPage?.busy || (win.pageId === "keybinds" && win.loadedPage?.section)) return;
            check(win.pageId === "keybinds" && field.text === "", "the explicit link opens Keybinds and clears the old filter");
            const opened = win.loadedPage?.sectionState?.openSections.join() ?? "";
            check(opened === "Default Apps", "the real Default Apps shortcuts section opens alone (" + opened + ")");
            if (step === 3) {
                win.openPage("apps");
            } else {
                // Keep the same page loaded; the alias should ask it to jump again.
                win.loadedPage?.sectionState?.setAll(false);
                field.text = "default app shortcuts";
            }
            break;
        case 5: {
            requestedPage = "";
            const area = find(link(), item => typeof item.containsMouse === "boolean");
            area.clicked(null);
            check(requestedPage === aliasId, "mouse follows the same Settings action and alias");
            break;
        }
        case 7: {
            const row = win.visiblePages.find(page => page.id === "keybinds");
            check(row?.searchAlias === aliasId, "search resolves the same section alias");
            if (row) {
                win.loadedPage.sectionState.setAll(false);
                win.showRow(row);
            }
            break;
        }
        case 8:
            check(field.text === "default app shortcuts", "selecting a sidebar result keeps the filter");
            check(win.loadedPage?.sectionState?.openSections.join() === "Default Apps", "same-page selection reopens the section");
            win.close();
            console.warn(failures ? "RESULT: Default apps handoff FAILED" : "RESULT: all Default apps handoff tests passed");
            poll.stop();
            break;
        }
        step++;
    }
}
