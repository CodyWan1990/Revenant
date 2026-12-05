//@ pragma UseQApplication
import QtQuick
import Quickshell
import "services" as Services
import "panels" as Panels

/// Regression test for the Settings sidebar search (panels/SettingsWindow.qml,
/// SettingsTabs.searchHit): the old titles of pages that were merged into
/// others (Icons & cursor, Wi-Fi, Connection details, Saved networks,
/// Overview) still find them, and the result opens on that part of the page.
/// Run with scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: root
    property int failures: 0
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }

    Panels.SettingsWindow { id: win }

    function field() {
        const find = item => {
            if (!item) return null;
            if (item.objectName === "settingsSearch") return item;
            for (const child of (item.children ?? [])) { const hit = find(child); if (hit) return hit; }
            return null;
        };
        return find(win.contentItem);
    }
    function shown() { return win.visiblePages.map(p => p.id).join(","); }
    function aliasOf(id) { return win.visiblePages.find(p => p.id === id)?.searchAlias ?? ""; }

    // [query, the page it finds, the alias (part) it opens, "" = the page itself]
    readonly property var cases: [
        ["cursor", "fonts", "desktop_appearance"],
        ["Icons & cursor", "fonts", "desktop_appearance"],
        ["wifi", "network", "wifi"],
        ["Wi-Fi", "network", "wifi"],
        ["saved networks", "network", "connections"],
        ["connection details", "network", "network_details"],
        ["troubleshooting", "network", "network_details"],
        ["overview", "network", "network_overview"],
        ["Theme hooks", "plugins", "theme_hooks"]
    ]

    property int step: 0
    property int caseIndex: 0
    function advance() {
        const T = Services.SettingsTabs;
        switch (step) {
        case 0: {
            console.warn("— searchHit");
            const fonts = T.pageById("fonts");
            check(T.searchHit(fonts, "fonts")?.alias === "", "a title match is the page itself");
            check(T.searchHit(fonts, "appearance")?.alias === "", "so is a category match");
            check(T.searchHit(fonts, "text size")?.alias === "", "and a page keyword");
            check(T.searchHit(fonts, "cursor")?.alias === "desktop_appearance", "a part's keyword names that part");
            check(T.searchHit(fonts, "zzz") === null, "no match is null");
            const pageIds = T.structure.reduce((ids, entry) => ids.concat(
                (entry.children ?? (entry.source ? [entry] : [])).map(page => page.id)), []);
            check(Object.keys(T.aliases).every(id => pageIds.includes(T.aliases[id].page)
                  && (T.aliases[id].keywords ?? []).length > 0), "every alias points at a registered page and has keywords");
            win.open();
            break;
        }
        case 1:
            check(field() !== null, "the search field is there");
            if (caseIndex > 0) {
                const [prevQuery, prevPage, prevAlias] = cases[caseIndex - 1];
                const section = T.aliases[prevAlias].section;
                const item = win.loadedPage;
                check(win.pageId === prevPage, "\"" + prevQuery + "\" shows " + prevPage + " (" + win.pageId + ")");
                check(item !== null && (item.section === section || item.shownSection === section),
                      "…opened on its " + section + " part (" + (item?.section ?? "?") + "/" + (item?.shownSection ?? "-") + ")");
            }
            if (caseIndex === cases.length) { field().text = ""; break; }
            const [query, page, alias] = cases[caseIndex];
            win.pageId = "about";   // so each search has to move to its result
            field().text = query;
            check(shown() === page, "\"" + query + "\" finds just " + page + " (" + shown() + ")");
            check(aliasOf(page) === alias, "…through the " + alias + " part (" + aliasOf(page) + ")");
            caseIndex++;
            return;
        case 2:
            check(win.visiblePages.length === T.pages.length && win.visiblePages.every(p => !p.searchAlias),
                  "an empty search shows every page, none marked with a part");
            field().text = "fonts";
            check(shown() === "fonts" && aliasOf("fonts") === "", "a title match opens the page itself");
            field().text = "";
            win.close();
            console.warn(failures === 0 ? "RESULT: all settings-search tests passed"
                                        : "RESULT: " + failures + " settings-search test(s) FAILED");
            poll.stop();
            return;
        }
        step++;
    }

    Timer {
        id: poll
        interval: 200
        repeat: true
        running: true
        property int ticks: 0
        onTriggered: {
            if (++ticks > 150) { console.warn("RESULT: settings-search tests FAILED — timed out at step " + root.step); stop(); return; }
            try { root.advance(); }
            catch (error) { console.warn("RESULT: settings-search tests FAILED with " + error); stop(); }
        }
    }
}
