//@ pragma UseQApplication
import QtQuick
import Quickshell
import "services" as Services
import "panels/settings/pages" as Pages
import "components/settings" as SettingsUi

/// Tests for the friendlier Window manager / System pages of Settings:
/// Screen & power (the one-line summary, Never on "Turn monitors off" turns
/// DPMS off), Updates (Last checked, the interval presets), Password prompts
/// (Use cards; Test never runs pkexec under the tests), Services (the filter
/// chips and the plain status line), Autostart rows (Edit button, Remove /
/// Reset) and the Keybinds list (collapsible sections: a chip opens only its
/// section, Enter / Left on a header, Expand / Collapse all, a search opens
/// every match and clearing it brings the state back, kept for the session;
/// heading positions for the jump; only headers and open rows are keyboard
/// stops). Nothing here changes the system: Session
/// goes to tests/bin's xset, no service is started or stopped, no i3 config
/// is written (the Keybinds list runs on a fake page) and pkexec is never run.
/// Run with scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: root
    property int failures: 0
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }

    FloatingWindow {
        implicitWidth: 900
        implicitHeight: 1400
        visible: true
        Loader { id: loader; anchors.fill: parent }
    }

    Component { id: screenPage; Pages.ScreenPowerPage {} }
    Component { id: updatesPage; Pages.UpdatesPage {} }
    Component { id: polkitPage; Pages.PolkitPage {} }

    // Services rows, fed by hand.
    FloatingWindow {
        implicitWidth: 700; implicitHeight: 300
        Column {
            width: 680
            SettingsUi.ServiceRow {
                id: waitingRow
                service: ({ unit: "w.service", name: "W", running: false, state: "inactive", sub: "dead",
                            enabled: "enabled", transient: false, about: "" })
            }
            SettingsUi.ServiceRow {
                id: offRow
                scope: "system"
                service: ({ unit: "o.service", name: "O", running: true, state: "active", sub: "running",
                            enabled: "disabled", transient: false, about: "" })
            }
            SettingsUi.StartupRow { id: mineRow; name: "Mine"; editable: true; removable: true; command: "true" }
            SettingsUi.StartupRow { id: changedRow; name: "Changed"; removable: true; removeText: "Reset" }
        }
    }

    // The Keybinds list on a fake page: no i3 config is read or written.
    QtObject {
        id: fakePage
        readonly property var allRows: [
            { heading: "Apps", count: 2 },
            { binding: { line: 1, action: "Open browser", keys: "Super + B", disabled: false }, section: "Apps" },
            { binding: { line: 2, action: "Open mail", keys: "", disabled: true }, section: "Apps" },
            { heading: "Windows", count: 1 },
            { binding: { line: 5, action: "Close", keys: "Super + Q", disabled: false }, section: "Windows" }
        ]
        // The page's search, reduced: "close" leaves the Windows section only.
        property var rows: query === "" ? allRows : allRows.slice(3)
        readonly property var shownSections: rows.filter(row => row.heading).map(row => row.heading)
        readonly property SettingsUi.KeybindSections sectionState: SettingsUi.KeybindSections {
            sections: fakePage.shownSections
            query: fakePage.query
            onToggled: fakePage.refreshes++
        }
        property int refreshes: 0
        property bool busy: false
        property bool adding: false
        property int templateLine: -2
        property int selectedLine: -1
        property bool defaultHandlersReady: false
        property string query: ""
        property var picked: null
        function defaultApp(binding) { return null; }
        function selectBinding(binding) { picked = binding; }
    }
    FloatingWindow {
        implicitWidth: 500; implicitHeight: 400
        SettingsUi.KeybindList { id: keyList; page: fakePage; width: 480 }
    }
    SettingsUi.KeyNavCursor { id: keyNav; scope: keyList }
    Component { id: sectionsComponent; SettingsUi.KeybindSections {} }

    readonly property var page: loader.item
    function load(component) { loader.sourceComponent = null; loader.sourceComponent = component; }
    function find(node, pred) {
        for (const kid of node.children ?? []) {
            if (pred(kid)) return kid;
            const hit = find(kid, pred);
            if (hit) return hit;
        }
        return null;
    }
    function named(name) { return find(page.contentItem, i => i.objectName === name); }

    property int step: 0
    property int ticks: 0
    function advance() {
        switch (step) {
        case 0: {
            load(screenPage);
            const s = page.summary;
            check(s({ SCREEN_BLANK_MIN: 0, DPMS: "off" }) === "The screen stays on.", "summary: nothing happens");
            check(s({ SCREEN_BLANK_MIN: 10, DPMS: "on", DPMS_STANDBY_MIN: 15, DPMS_OFF_MIN: 15 })
                  === "Black at 10 min, off at 15 min.", "summary: black, then off (" + s({ SCREEN_BLANK_MIN: 10, DPMS: "on", DPMS_STANDBY_MIN: 15, DPMS_OFF_MIN: 15 }) + ")");
            check(s({ SCREEN_BLANK_MIN: 0, DPMS: "on", DPMS_STANDBY_MIN: 5, DPMS_OFF_MIN: 20 })
                  === "Never goes black, starts sleeping at 5 min, fully off at 20 min.", "summary: split stages");
            check(s({ SCREEN_BLANK_MIN: 5, DPMS: "off" }) === "Black at 5 min, the monitors stay on.", "summary: DPMS off");
            return true;
        }
        case 1: {
            if (!Services.Session.ready) return false;
            page.setMonitorsOff(30);
            check(Services.Session.values.DPMS === "on" && Services.Session.values.DPMS_STANDBY_MIN === 30
                  && Services.Session.values.DPMS_OFF_MIN === 30, "a monitor-off time turns DPMS on with every stage at it");
            check(named("offChoice").value === 30, "the monitors row shows it");
            page.setMonitorsOff(0);
            check(Services.Session.values.DPMS === "off" && named("offChoice").value === 0, "Never turns DPMS off");
            check(named("summaryLine").text !== "", "the summary line shows");
            return true;
        }
        case 2: {
            load(updatesPage);
            check(named("intervalChoice").choices.map(c => c.value).join() === "1,3,6,12,24", "interval presets Hourly … Daily");
            Services.Updates.lastChecked = 0;
            check(page.lastCheckedText(1) === (Services.Updates.checking ? "Checking…" : "Not checked yet"), "no check yet");
            return true;
        }
        case 3: {
            if (Services.Updates.checking) return false;
            Services.Updates.lastChecked = Date.now() - 5 * 60000;
            check(page.lastCheckedText(2) === "Last checked 5 min ago", "last checked (" + page.lastCheckedText(2) + ")");
            load(polkitPage);
            const shell = named("choice-shell"), system = named("choice-gnome");
            check(shell && system && shell.chosen && !system.chosen, "two Use cards, the current one chosen");
            page.test();
            check(page.testResult?.text.startsWith("Not tried"), "Test runs nothing under the tests");
            system.picked();
            check(Services.Settings.polkitAgent === "gnome" && page.testResult === null, "picking a card switches, clears the test line");
            shell.picked();
            return true;
        }
        case 4: {
            check(waitingRow.summaryText() === "Not running now (will start at next login)", "plain status: waits for login");
            check(offRow.summaryText() === "Running now (won't start when the computer next starts)", "plain status: system, no autostart");
            const edit = find(mineRow, i => i.objectName === "editButton");
            const remove = find(mineRow, i => i.objectName === "removeButton");
            check(edit && edit.visible && remove.text === "Remove", "your item: Edit and Remove");
            edit.keyActivate();
            check(mineRow.editing, "Edit opens the editor");
            check(!find(changedRow, i => i.objectName === "editButton").visible
                  && find(changedRow, i => i.objectName === "removeButton").text === "Reset", "a changed system item: Reset, no Edit");

            // Keybinds list: every section starts closed, the headers are the only stops.
            const m = keyList.margin, r = keyList.rowHeight, h = keyList.headingHeight, sp = keyList.rowSpacing;
            const st = fakePage.sectionState;
            const stopNames = () => { keyNav.refresh(); return keyNav.stops.map(s => s.item.binding?.action ?? s.item.heading).join(); };
            check(st.openSections.length === 0 && !st.allOpen, "sections start closed");
            check(stopNames() === "Apps,Windows", "closed: only the headers are stops (" + stopNames() + ")");
            check(keyList.headingY("Apps") === m, "first heading at the top");
            check(keyList.headingY("Windows") === m + h + sp, "closed rows take no room in the jump arithmetic");
            check(keyList.headingY("Nope") === -1, "an unknown heading is -1");

            // Enter on a header opens it, Left (vim h) closes it.
            keyNav.setCursor(0);
            keyNav.activate();
            check(st.isExpanded("Apps") && !st.isExpanded("Windows"), "Enter on a header opens its section");
            check(stopNames() === "Apps,Open browser,Open mail,Windows", "its rows become stops (" + stopNames() + ")");
            check(keyList.headingY("Windows") === m + h + 2 * r + 3 * sp, "later heading after the open rows above it");
            check(fakePage.refreshes === 1, "a toggle asks for a stop refresh");
            keyNav.adjust(-1);
            check(!st.isExpanded("Apps") && stopNames() === "Apps,Windows", "Left on a header closes it");
            keyNav.adjust(1);
            check(st.isExpanded("Apps"), "Right on a header opens it");

            // A jump chip opens its section alone.
            st.only("Windows");
            check(st.openSections.join() === "Windows", "a chip opens only its section (" + st.openSections.join() + ")");
            check(stopNames() === "Apps,Windows,Close", "the other section's rows are no stops (" + stopNames() + ")");
            keyNav.refresh();
            keyNav.setCursor(2);
            keyNav.activate();
            check(fakePage.picked?.action === "Close", "Enter on a row edits it");

            st.setAll(true);
            check(st.allOpen && stopNames().split(",").length === 5, "Expand all opens every section");
            st.setAll(false);
            check(st.openSections.length === 0 && stopNames() === "Apps,Windows", "Collapse all closes them");

            // A search opens every match; clearing it brings the state back.
            st.only("Apps");
            fakePage.query = "close";
            check(st.searching && st.openSections.join() === "Windows", "a search opens the sections with matches");
            check(stopNames() === "Windows,Close", "and lists only those (" + stopNames() + ")");
            st.toggle("Windows");
            check(!st.isExpanded("Windows"), "a header still closes during a search");
            fakePage.query = "";
            check(st.openSections.join() === "Apps", "clearing the search restores the state before it ("
                  + st.openSections.join() + ")");
            const again = sectionsComponent.createObject(root, { sections: ["Apps", "Windows"] });
            check(again.openSections.join() === "Apps", "the state is kept for the session");
            again.destroy();
            return true;
        }
        default:
            console.warn(failures === 0 ? "RESULT: all system-pages tests passed"
                                        : "RESULT: " + failures + " system-pages test(s) FAILED");
            poll.stop();
            return false;
        }
    }

    Timer {
        id: poll
        interval: 100
        repeat: true
        running: true
        onTriggered: {
            if (++root.ticks > 400) { console.warn("RESULT: system-pages tests FAILED — stuck at step " + root.step); stop(); return; }
            try { if (root.advance()) root.step++; }
            catch (error) { console.warn("RESULT: system-pages tests FAILED with " + error); stop(); }
        }
    }
}
