//@ pragma UseQApplication
import QtQuick
import Quickshell
import "components" as Components
import "panels" as Panels
import "services" as Services

ShellRoot {
    id: root
    property var pages: []
    property int index: -1
    property int failures: 0

    function check(ok, description) {
        if (!ok) failures++;
        console.warn((ok ? "  ok: " : "FAIL: ") + description);
    }

    Panels.SettingsWindow { id: settings; closeOnFocusLoss: false }

    Components.LabeledSettingRow {
        id: narrowRow
        width: 220
        label: "A long label"
        Components.SettingField { id: field }
    }

    Timer {
        running: true
        repeat: true
        interval: 80
        onTriggered: {
            if (!Services.Settings.ready) return;
            if (root.index < 0) {
                const startingHeight = field.height;
                Services.Settings.panelTextScale = 200;
                root.check(field.height > startingHeight, "fields grow with the panel text size");
                root.check(narrowRow.fittedLabelWidth < narrowRow.labelWidth, "narrow rows give space back to their controls");
                root.pages = Services.SettingsTabs.pages;
            } else {
                const entry = root.pages[root.index];
                root.check(settings.pageId === entry.id && !!settings.loadedPage
                    && typeof settings.loadedPage.stepCursor === "function",
                    entry.text + " loads with its Settings controls and keyboard cursor");
            }
            root.index++;
            if (root.index < root.pages.length) {
                settings.pageId = root.pages[root.index].id;
                return;
            }
            stop();
            console.warn(root.failures ? "RESULT: Settings page tests FAILED" : "RESULT: all Settings page tests passed");
        }
    }
}
