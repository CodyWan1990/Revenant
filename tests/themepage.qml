//@ pragma UseQApplication
import QtQuick
import Quickshell
import "services" as Services
import "panels/settings/pages" as Pages

/// Tests for Settings → Themes & wallpapers (panels/settings/pages/
/// ThemePage.qml): the page loads, the IPC / alias sections open their tab,
/// the tab is remembered for the session, the keyboard stops follow the tab,
/// and the Colours grid is one 2-D stop: arrows move inside it, Enter
/// applies, moving never does, Undo goes one theme back, the filter counts
/// and type-to-search work. The sandbox has no theme files (so applying a
/// theme runs no hook: apply-theme-externals.sh finds no palette) and no
/// presets; the themes below are fakes put into Services.Theme.themes.
/// Run with scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: root
    property int failures: 0
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }

    FloatingWindow {
        implicitWidth: 1100
        implicitHeight: 900
        visible: true

        Pages.ThemePage { id: themePage }
    }

    // A var: the test reads the page's members duck-typed (nav, sections).
    readonly property var page: themePage
    readonly property var theme: Services.Theme

    function stopItems() { return page.nav.stops.map(s => s.item); }
    /// The first item under `node` (depth first) for which pred is true.
    function find(node, pred) {
        for (const kid of node.children ?? []) {
            if (pred(kid)) return kid;
            const hit = find(kid, pred);
            if (hit) return hit;
        }
        return null;
    }
    function part(pred) { return find(page.contentItem, pred); }
    /// Put the page's cursor on `item` (a stop).
    function cursorOn(item) {
        page.refreshStops();
        page.setCursor(stopItems().indexOf(item));
        return page.nav.stops[page.cursorIndex]?.item === item;
    }

    readonly property var swatches: ["#1e1e2e", "#f38ba8", "#a6e3a1", "#f9e2af", "#89b4fa", "#cba6f7", "#94e2d5", "#cdd6f4"]
    function fake(name, dark, mine) {
        return { name: name, slug: name.toLowerCase(), swatches: swatches, dark: dark, shipped: !mine, userFile: mine };
    }

    // Steps run one after another, 250 ms apart: bindings, Qt.callLater and
    // the 180 ms tab fade settle in between.
    property int step: 0
    property var steps: []
    Timer {
        id: ticker
        interval: 250
        repeat: true
        running: true
        onTriggered: {
            if (root.step >= root.steps.length) {
                stop();
                console.warn(root.failures === 0
                    ? "\nRESULT: all theme page tests passed"
                    : "\nRESULT: " + root.failures + " test(s) FAILED");
                return;
            }
            root.steps[root.step++]();
        }
    }

    property var colours: null
    property var grid: null

    Component.onCompleted: steps = [
        function () {
            console.warn("— loads");
            check(page !== null, "ThemePage loads");
            check(page.tab === "colours", "no looks yet: opens on Colours (" + page.tab + ")");

            console.warn("— sections open tabs");
            page.section = "presets";
            check(page.tab === "looks", "presets → Looks");
            page.section = "wallpapers";
            check(page.tab === "wallpapers", "wallpapers → Wallpapers");
            page.section = "colours";
            check(page.tab === "colours", "colours → Colours");
            page.section = "nonsense";
            check(page.tab === "colours", "an unknown section changes nothing");
            check(Services.SettingsTabs.recall("theme", "tab", "") === "colours", "the tab is remembered");

            console.warn("— keyboard stops");
            page.refreshStops();
            const items = stopItems();
            check(items.some(i => i.keyAdjust !== undefined && i.sections !== undefined), "the tab strip is a stop");
            check(items.some(i => i.keyNavigate !== undefined), "the Colours grid is a stop");
            check(page.keyPress(Qt.Key_Home, "", 0) === false, "keys pass through while unhandled");
            check(page.closeDetail() === false, "Esc with nothing open closes the window");

            console.warn("— dark / light");
            const dark = theme.internal.darkOf;
            check(dark({ meta: { dark: false }, palette: { bg: "000000" } }) === false, "meta.dark wins over bg");
            check(dark({ palette: { bg: "ffffff" } }) === false && dark({ palette: { bg: "#1e1e2e" } }) === true,
                  "without meta.dark, bg's luminance decides");
            check(dark({}) === true, "no palette: dark");

            theme.themes = [fake("Alpha", true, false), fake("Beta", true, false), fake("Gamma", true, false),
                            fake("Delta", false, false), fake("Epsilon", true, true), fake("Zeta", false, false)];
            theme.currentSlug = "alpha";
        },
        function () {
            colours = part(i => i.typeKey !== undefined && i.filter !== undefined);
            grid = find(colours, i => i.keyNavigate !== undefined);
            check(colours !== null && grid !== null, "the Colours view and its grid are found");

            console.warn("— filter counts");
            check(theme.darkCount === 4 && theme.lightCount === 2, "4 dark, 2 light");
            check(colours.cards.length === 6, "All: 6 cards");
            colours.filter = "dark";
            check(colours.cards.length === 4, "Dark: 4 cards (" + colours.cards.length + ")");
            colours.filter = "light";
            check(colours.cards.length === 2, "Light: 2 cards");
            check(colours.mineCount === 1, "Mine counts the user's theme");
            colours.filter = "mine";
            check(colours.cards.length === 1 && colours.cards[0].slug === "epsilon", "Mine: the user's theme");
            colours.filter = "all";

            const create = find(colours, i => i.text === "+ New theme" && i.keyActivate !== undefined);
            let requested = false;
            const request = () => requested = true;
            Services.Actions.createTheme.connect(request);
            check(cursorOn(create), "New theme is reachable before the grid");
            page.activate();
            Services.Actions.createTheme.disconnect(request);
            check(requested, "New theme opens the builder");
        },
        function () {
            console.warn("— the grid is one 2-D stop");
            check(cursorOn(grid), "the cursor goes onto the grid");
            check(grid.columns === 4, "4 columns at this width (" + grid.columns + ")");
            check(grid.selectedIndex === 0, "the cell cursor starts on the theme in use");
            page.adjust(1);
            check(grid.selectedIndex === 1, "Right moves one cell");
            page.stepCursor(1);
            check(grid.selectedIndex === 5 && stopItems()[page.cursorIndex] === grid, "Down moves one row, inside the stop");
            page.stepCursor(1);
            check(grid.selectedIndex === 5, "Down on the last row stays");
            page.stepCursor(-1);
            check(grid.selectedIndex === 1, "Up moves one row");
            check(page.keyPress(Qt.Key_End, "", 0) === true && grid.selectedIndex === 5, "End: the last theme");
            check(page.keyPress(Qt.Key_Home, "", 0) === true && grid.selectedIndex === 0, "Home: the first cell");
            check(page.keyPress(Qt.Key_N, "n", 0) === false, "a letter isn't taken by the grid");
            page.adjust(1);
            check(theme.currentSlug === "alpha", "moving the cursor applies nothing");
            const before = page.cursorIndex;
            page.stepCursor(-1);
            check(page.cursorIndex === before - 1, "Up on the top row leaves the grid");
            page.stepCursor(1);
            check(stopItems()[page.cursorIndex] === grid && grid.selectedIndex === 1, "and Down comes back to the same cell");

            console.warn("— Enter applies, Back goes back");
            page.activate();
            check(theme.currentSlug === "beta", "Enter applies the cell's theme (" + theme.currentSlug + ")");
            check(theme.previousSlug === "alpha", "the theme left is kept for Back");
            check(theme.lastError === "", "no error after an apply");
        },
        function () {
            const now = part(i => i.pickMonitor !== undefined);
            check(now.previous?.slug === "alpha", "the Now strip offers Undo to return to Alpha");
            check(stopItems()[page.cursorIndex] === grid, "the cursor stays on the grid when Undo appears above it");
            theme.applyPrevious();
            check(theme.currentSlug === "alpha" && theme.previousSlug === "", "Back applies it and is used up");
            check(now.previous === null, "so the Back button hides");

            console.warn("— type-to-search");
            check(page.pageKey(Qt.Key_E, "e", 0) === true && colours.query === "e", "typing goes to the search");
            check(page.pageKey(Qt.Key_T, "t", 0) === true && colours.query === "et", "and appends");
            check(colours.cards.some(c => c.slug === "beta") && !colours.cards.some(c => c.slug === "alpha"),
                  "a search filters the grid");
            check(page.pageKey(Qt.Key_Backspace, "\b", 0) === true && colours.query === "e", "Backspace deletes");
            check(page.pageKey(Qt.Key_Delete, "\u007f", 0) === false, "Delete isn't typed");
            check(page.closeDetail() === true && colours.query === "", "Esc clears the search first");
            check(page.pageKey(Qt.Key_Backspace, "\b", 0) === false, "Backspace on an empty search is left alone");
            check(page.pageKey(Qt.Key_X, "x", Qt.AltModifier) === false, "Alt combinations are left alone");

            console.warn("— tab keys");
            const tabs = part(i => i.sections !== undefined && i.keyAdjust !== undefined);
            tabs.keyAdjust(1);
            check(page.tab === "wallpapers", "Right on the tabs: next tab");
            tabs.keyAdjust(1);
            check(page.tab === "wallpapers", "no wrap past the last");
            check(page.pageKey(Qt.Key_1, "1", Qt.ControlModifier) === true && page.tab === "looks", "Ctrl+1: Looks");
            check(page.pageKey(Qt.Key_A, "a", 0) === false, "Looks has no search to type into");
            check(page.pageKey(Qt.Key_4, "4", Qt.ControlModifier) === false, "Ctrl+4: nothing");
            check(page.pageKey(Qt.Key_2, "2", Qt.ControlModifier) === true && page.tab === "colours", "Ctrl+2: Colours");
            page.refreshStops();
            check(stopItems().indexOf(grid) >= 0
                  && !stopItems().some(i => i.extraKeys !== undefined && i.extraKeys.length > 0),
                  "only the open tab's grid is a stop");

            console.warn("— monitor target");
            check(Quickshell.screens.length === 1, "the sandbox has one screen");
            const change = find(now, i => i.text === "Change wallpaper" && i.keyActivate !== undefined);
            check(cursorOn(change), "Change wallpaper is a keyboard stop");
            page.activate();
            check(page.tab === "wallpapers", "Change wallpaper opens the library");
            now.pickMonitor(Quickshell.screens[0].name);
            check(page.tab === "wallpapers" && page.wallpaperTarget === "*",
                  "clicking the only monitor targets all of them (" + page.wallpaperTarget + ")");

            const wallpapers = part(i => i.isInUse !== undefined);
            const output = Quickshell.screens[0].name || "DP-fixture";
            const dir = wallpapers.wallpaperDir;
            const old = Services.Wallpaper.current;
            Services.Wallpaper.current = { "*": dir + "/default.png" };
            check(wallpapers.isInUse("default.png"), "In use marks the shared wallpaper");
            Services.Wallpaper.current = { "*": dir + "/default.png", [output]: dir + "/override.png" };
            page.wallpaperTarget = output;
            check(!wallpapers.isInUse("default.png") && wallpapers.isInUse("override.png"),
                  "In use follows the wallpaper on the selected monitor");
            page.wallpaperTarget = "*";
            Services.Wallpaper.current = old;

            console.warn("— looks");
            now.startNaming();
            check(now.naming && page.closeDetail() && !now.naming, "Esc closes the look name field");
            now.startNaming();
            const name = find(now, i => i.placeholder === "Look name");
            name.text = "Night";
            name.submitted(name.text);
            check(page.tab === "looks" && Services.Settings.themePresets[0]?.id === "night",
                  "saving opens Looks and adds the named look");
            Services.Settings.saveThemePreset({ name: "Day", theme: "delta" });
        },
        function () {
            const looks = part(i => i.editingId !== undefined);
            const lgrid = find(looks, i => i.keyNavigate !== undefined);
            check(lgrid.count === 2, "the grid shows the two saved looks");
            check(cursorOn(lgrid), "the cursor goes onto the Looks grid");
            lgrid.showIndex(0);
            check(page.keyPress(Qt.Key_E, "e", 0) === true && looks.editingId === "night", "E opens Edit");
            check(page.closeDetail() === true && looks.editingId === "", "Esc closes it");
            cursorOn(lgrid);
            lgrid.showIndex(1);
            page.keyPress(Qt.Key_Delete, "", 0);
            check(looks.armedId === "day", "Delete arms");
            page.adjust(-1);
            check(looks.armedId === "", "moving disarms");
            page.adjust(1);
            page.keyPress(Qt.Key_Delete, "", 0);
            page.keyPress(Qt.Key_Delete, "", 0);
            check(Services.Settings.themePresets.length === 1, "a second Delete removes it");
            Services.Settings.saveThemePreset({ name: "Dawn", theme: "beta" });
        },
        function () {
            console.warn("— the Edit drawer follows the look");
            const looks = part(i => i.editingId !== undefined);
            const field = find(looks, i => i.resetName !== undefined).firstStop;
            const nameOf = id => Services.Settings.themePresets.find(p => p.id === id)?.name;
            looks.editingId = "night";
            check(field.text === "Night", "Edit Night: the field shows Night");
            field.text = "Junk";
            field.cancelled();
            check(field.text === "Night", "Esc puts the name back");
            looks.editingId = "dawn";
            check(field.text === "Dawn", "Edit Dawn after Esc: the field shows Dawn (" + field.text + ")");
            field.submitted(field.text);
            check(nameOf("dawn") === "Dawn" && nameOf("night") === "Night", "Enter on an unchanged name renames nothing");
            field.text = "";
            field.submitted("");
            check(nameOf("dawn") === "Dawn" && field.text === "Dawn", "Enter on an empty name puts it back");
            field.text = "Dusk";
            field.submitted("Dusk");
            check(nameOf("dawn") === "Dusk" && nameOf("night") === "Night", "Enter on a new name renames the edited look");
            looks.editingId = "night";
            check(field.text === "Night", "and the next look shows its own name");
            looks.editingId = "";
        },
        function () {
            console.warn("— edit a look's appearance");
            const looks = part(i => i.editingId !== undefined);
            const editor = find(looks, i => i.resetName !== undefined);
            const activeTheme = theme.currentSlug;
            const activeWallpapers = JSON.stringify(Services.Wallpaper.current);
            const night = () => Services.Settings.themePresets.find(preset => preset.id === "night");
            Services.Settings.saveThemePreset(Object.assign({}, night(), {
                theme: "missing-archive", wallpapers: "old.png", bar: { preset: "Travel", output: "*" }
            }));
            const tile = find(looks, i => i.editRequested !== undefined && i.preset.id === "night");
            tile.editRequested();
            const themeDropdown = find(editor, i => i.label === "Theme" && i.keyActivate !== undefined);
            check(looks.editingId === "night" && themeDropdown.currentValue === "missing-archive",
                  "Edit opens the selected look and shows its saved theme");
            check(cursorOn(themeDropdown), "the theme selector is a keyboard stop");
            page.activate();
            themeDropdown.highlight = themeDropdown.shownModel.indexOf("delta");
            themeDropdown.chooseHighlighted();
            check(night().theme === "delta" && night().wallpapers === "old.png",
                  "choosing a theme saves it alongside the old wallpaper");

            check(cursorOn(editor.wallpaperStop), "Choose wallpaper is a keyboard stop");
            page.activate();
            check(looks.choosingWallpaper && !!looks.searchField, "Choose wallpaper opens the wallpaper library");
            const firstPicker = find(looks, i => i.choosingForLook === true);
            check(firstPicker.isInUse("old.png"), "the picker marks a legacy relative wallpaper as saved");
            check(page.pageKey(Qt.Key_O, "o", 0) && looks.searchField.text === "o",
                  "type-to-search reaches the look wallpaper library");
            check(page.closeDetail() && looks.choosingWallpaper && !looks.searchField.text,
                  "Esc clears the wallpaper search");
            check(page.closeDetail() && !looks.choosingWallpaper && looks.editingId === "night",
                  "Esc returns to Edit without changing the wallpaper");
            check(night().wallpapers === "old.png", "backing out keeps the saved wallpaper");

            editor.wallpaperStop.keyActivate();
            const monitorPicker = find(looks, i => i.choosingForLook === true);
            monitorPicker.targetPicked("DP-fixture");
            const monitorWallpaper = monitorPicker.wallpaperDir + "/Forest Dawn.png";
            monitorPicker.applyWallpaper("Forest Dawn.png");
            check(night().wallpapers["*"] === "old.png"
                  && night().wallpapers["DP-fixture"] === monitorWallpaper,
                  "a monitor-specific change keeps the shared wallpaper");
            check(!looks.choosingWallpaper && looks.editingId === "night", "picking returns to the same editor");

            editor.wallpaperStop.keyActivate();
            const allPicker = find(looks, i => i.choosingForLook === true);
            const expected = allPicker.wallpaperDir + "/New.png";
            allPicker.applyWallpaper("New.png");
            check(night().wallpapers === expected, "choosing All monitors replaces the saved overrides");
            check(night().name === "Night" && night().theme === "delta" && night().bar.preset === "Travel",
                  "wallpaper edits keep the look's name, theme and bar layout");
            check(theme.currentSlug === activeTheme && JSON.stringify(Services.Wallpaper.current) === activeWallpapers,
                  "editing a look leaves the live desktop appearance alone");
            looks.editingId = "";
        },
        function () {
            console.warn("— disarming Delete");
            const looks = part(i => i.editingId !== undefined);
            const lgrid = find(looks, i => i.keyNavigate !== undefined);
            check(cursorOn(lgrid), "the cursor goes onto the Looks grid");
            lgrid.showIndex(0);
            looks.editingId = "dawn";
            page.keyPress(Qt.Key_Delete, "", 0);
            check(looks.armedId === "night", "Delete arms Night");
            check(page.closeDetail() === true && looks.armedId === "" && looks.editingId === "dawn",
                  "Esc disarms first, leaving the drawer open");
            check(page.closeDetail() === true && looks.editingId === "", "a second Esc closes the drawer");
            check(Services.Settings.themePresets.length === 2, "Esc deleted nothing");

            lgrid.showIndex(1);
            page.keyPress(Qt.Key_Delete, "", 0);
            check(looks.armedId === "dawn", "Delete arms Dusk");
            const tile = find(lgrid, i => i.armed !== undefined && i.preset?.id === "dawn");
            // The fake themes aren't in Theme's file map, so applyPreset changes
            // nothing visible here: check the click took the normal path.
            let activated = -1;
            const spy = index => activated = index;
            lgrid.activated.connect(spy);
            tile.clicked();
            lgrid.activated.disconnect(spy);
            check(Services.Settings.themePresets.length === 2 && looks.armedId === "",
                  "a click on the armed tile disarms it, deleting nothing");
            check(activated === 1, "and activates it like any click (" + activated + ")");
            page.keyPress(Qt.Key_Delete, "", 0);
            page.activate();
            check(Services.Settings.themePresets.length === 1, "Enter still confirms an armed Delete");
        }
    ]
}
