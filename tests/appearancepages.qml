//@ pragma UseQApplication
import QtQuick
import Quickshell
import "services" as Services
import "components/bar" as BarUi
import "components/settings" as SettingsUi
import "panels/settings/pages" as Pages

/// Tests for the Appearance and Bar pages: the old Icons & cursor id opens
/// Fonts & icons at its Desktop part; Bar → Widgets' Move strip (each move,
/// the cursor kept on the pressed button, a move to another part showing
/// that part, Esc closing the strip first, a disabled Up/Down being no stop,
/// another monitor closing the strip); the "Editing" monitor picker;
/// ThumbChoiceRow's keys; the bar preview fitting its width; a theme hook
/// that can't run saying why. Nothing here applies a theme or a desktop
/// theme. Run with scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: root
    property int failures: 0
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }

    FloatingWindow {
        implicitWidth: 900
        implicitHeight: 500
        visible: true

        Pages.BarWidgetsPage { id: widgetsPage; visible: root.step < 4 }
        Pages.FontsPage { id: fontsPage; visible: root.step >= 4 }
    }

    // vars: the test reads the pages' members duck-typed.
    readonly property var widgets: widgetsPage
    readonly property var fonts: fontsPage
    readonly property var settings: Services.Settings

    SettingsUi.ThumbChoiceRow {
        id: thumbs
        width: 400
        choices: [{ value: "a", label: "A", hint: "" }, { value: "b", label: "B", hint: "" }, { value: "c", label: "C", hint: "" }]
        value: "a"
        onSelected: v => thumbs.value = v
    }
    SettingsUi.BarMonitorPicker { id: picker; width: 600 }
    SettingsUi.BarPreview { id: preview; width: 200; profile: Services.Settings.sharedBar }
    SettingsUi.BarPreview {
        id: fixedIconPreview
        width: 1000
        profile: Object.assign({}, Services.Settings.sharedBar, {
            left: ["workspaces", "visualizer", "runningApps"].map(type => ({ type, iconSet: "none" })),
            center: [], right: [{ type: "clock", iconSet: "none" }]
        })
    }
    readonly property var classicWidgets: [
        { type: "clock", style: "pill", color: "cyan" },
        { type: "clock", style: "box", color: "cyan" },
        { type: "clock", style: "underline", color: "cyan" },
        { type: "clock", surface: "pill", color: "cyan" }
    ]
    SettingsUi.BarPreview {
        id: classicPreview
        width: 1600
        profile: Object.assign({}, Services.Settings.sharedBar, {
            widgetStyle: "polybar", height: 36, padding: 13, pillRadius: 0, pillTint: 24,
            left: root.classicWidgets, center: root.classicWidgets, right: root.classicWidgets
        })
    }
    // TopBar uses these BarSections with 4/4/0 spacing. Only run clocks here.
    BarUi.BarSection {
        id: classicLive
        width: implicitWidth
        height: classicPreview.profile.height
        hostBar: ({ profile: classicPreview.profile, preview: true })
        model: root.classicWidgets
    }
    SettingsUi.ThemeHookRow {
        id: brokenHook
        width: 220
        hook: ({ id: "foo", label: "Foo", summary: "Foo's colours.", details: "Writes foo.conf.", builtin: false,
                 overrides: true, executable: false, path: "/tmp/hooks/foo" })
    }

    function find(node, pred) {
        for (const kid of node.children ?? []) {
            if (pred(kid)) return kid;
            const hit = find(kid, pred);
            if (hit) return hit;
        }
        return null;
    }
    function classicCases() {
        const live = classicLive.children.filter(i => i.modelData !== undefined);
        const liveDecorations = live.slice(0, 3).map((cell, index) =>
            find(cell, i => i.effectiveStyle === root.classicWidgets[index].style)?.children.find(i => i.visible && i.color !== undefined));
        check(liveDecorations.length === 3 && liveDecorations.every(i => !!i), "classic bar fixture has live Bubble, Box and Underline");
        for (const section of ["left", "center", "right"]) {
            const row = find(classicPreview, i => i.section === section);
            const cells = row.children.filter(i => i.modelData !== undefined);
            const bodies = cells.map(i => i.children[0]);
            const gaps = bodies.map((body, index) => index === 0 ? body.x :
                cells[index].x + body.x - cells[index - 1].x - bodies[index - 1].x - bodies[index - 1].width);
            const gap = section === "right" ? 0 : 4;
            check(gaps.length === 4 && gaps[0] === 0 && gaps.slice(1).every(n => n === gap),
                section + " classic preview gaps are 0 then " + gap + " px (" + gaps + ")");
            for (const [index, name] of ["Bubble", "Box", "Underline"].entries()) {
                const rect = bodies[index]?.children.find(i => i.visible && i.border !== undefined);
                const reference = liveDecorations[index];
                check(rect && reference && rect.x === 0 && rect.width === bodies[index].width
                    && rect.y === reference.parent.y + reference.y && rect.height === reference.height
                    && rect.radius === reference.radius && rect.color === reference.color
                    && rect.border.width === reference.border.width
                    && (rect.border.width === 0 || rect.border.color === reference.border.color),
                    section + " preview " + name + " matches live geometry, fill and border");
            }
            const surface = find(bodies[3], i => i.cornerRadius !== undefined);
            const tint = Services.Colors.blend(Services.Colors.background, Services.Colors.foreground, 0.24);
            check(surface?.visible && surface.children[0].radius === 0 && surface.fill === tint,
                section + " surface Bubble still uses the configured square corner and tint");
        }
    }
    /// The Move-strip button of widget `id` for `action`, as a stop index.
    function stopOf(id, action) {
        widgets.nav.refresh();
        return widgets.nav.stops.findIndex(s => s.item.widgetId === id && s.item.moveAction === action);
    }
    function held() { return widgets.nav.stops[widgets.nav.cursorIndex]?.item ?? null; }
    function types(arr) { return arr.map(w => w.type).join(","); }

    property string movedId: ""

    property int step: 0
    property var steps: []
    Timer {
        interval: 250
        repeat: true
        running: true
        onTriggered: {
            if (root.step >= root.steps.length) {
                stop();
                console.warn(root.failures === 0
                    ? "\nRESULT: all appearance page tests passed"
                    : "\nRESULT: " + root.failures + " test(s) FAILED");
                return;
            }
            try { root.steps[root.step++](); }
            catch (error) { check(false, "step " + (root.step - 1) + " threw " + error); }
        }
    }

    Component.onCompleted: steps = [
        function () {
            console.warn("— page ids");
            const T = Services.SettingsTabs;
            check(T.pageById("desktop_appearance") === null, "Icons & cursor is no longer its own page");
            check(T.aliases.desktop_appearance?.page === "fonts" && T.aliases.desktop_appearance?.section === "desktop",
                "desktop_appearance opens fonts at its desktop part");
            const pageIds = T.structure.reduce((ids, entry) => ids.concat(
                (entry.children ?? (entry.source ? [entry] : [])).map(page => page.id)), []);
            check(Object.values(T.aliases).every(alias => pageIds.includes(alias.page)),
                "every alias points at a real page");

            console.warn("— Move strip");
            settings.setBarLayoutMode("shared");
            settings.barLeft = settings.normalizeSection(["clock", "menu", "workspaces"]);
            settings.barCenter = settings.normalizeSection(["audio"]);
            settings.barRight = settings.normalizeSection(["power"]);
            widgets.activeSection = "left";
            root.movedId = settings.barLeft[0].id;
            widgets.movingId = root.movedId;
        },
        function () {
            check(["left", "center", "right"].every(section =>
                  find(widgets, i => i.objectName === section + "WidgetColumn")?.visible),
                  "all three bar sections are visible at once");
            const i = stopOf(root.movedId, "down");
            check(i >= 0, "the open strip's buttons are keyboard stops");
            check(stopOf(root.movedId, "up") === -1, "the top row's disabled Up is no stop");
            widgets.nav.setCursor(i);
            held().clicked();
        },
        function () {
            check(types(settings.barLeft) === "menu,clock,workspaces", "Down moves it one place (" + types(settings.barLeft) + ")");
            check(held()?.moveAction === "down" && held()?.widgetId === root.movedId,
                "the cursor stays on Down of the moved row");
            check(stopOf(root.movedId, "up") >= 0, "and its Up is a stop again");
            widgets.moveFromStrip(root.movedId, "right");
        },
        function () {
            check(types(settings.barRight) === "power,clock", "→ Right appends it there (" + types(settings.barRight) + ")");
            check(widgets.activeSection === "right" && widgets.movingId === root.movedId,
                "the page shows the right part with the strip still open");
            check(held()?.moveAction === "up" && held()?.widgetId === root.movedId, "the cursor lands on its Up");
            check(widgets.closeDetail() === true && widgets.movingId === "", "Esc closes the strip first");
            widgets.activeSection = "left";
            widgets.movingId = settings.barLeft[0].id;
            widgets.activeSection = "center";
            check(widgets.movingId === "", "switching part closes a strip of another part");
            // Offscreen has no named monitors to pick, so the change is signalled directly.
            widgets.movingId = settings.barLeft[0].id;
            widgets.layoutTargetChanged();
            check(widgets.movingId === "", "editing another monitor's bar closes the Move strip");

            console.warn("— Fonts & icons sections");
            fonts.section = "desktop";
        },
        function () {
            check(fonts.contentY > 0, "section desktop scrolls down (contentY " + fonts.contentY + ")");
            fonts.section = "text";
        },
        function () {
            check(fonts.contentY === 0, "section text scrolls back to the top");

            console.warn("— ThumbChoiceRow keys");
            const leaf = find(thumbs, i => i.keyAdjust !== undefined);
            leaf.keyAdjust(1);
            check(thumbs.value === "b", "Right picks the next choice");
            leaf.keyAdjust(-1); leaf.keyAdjust(-1);
            check(thumbs.value === "c", "Left wraps to the last");
            leaf.keyActivate();
            check(thumbs.value === "a", "Enter steps on, wrapping");

            console.warn("— Editing picker");
            const out = settings.barOutputs[0];
            if (out === undefined) {
                console.warn("  skip: no named monitors (offscreen), so nothing to pick");
            } else {
                picker.pick(out);
                check(settings.barLayoutMode === "separate" && settings.barEditOutput === out,
                    "picking a monitor gives it its own bar and edits it");
                picker.pick(picker.everyMonitor);
                check(settings.barLayoutMode === "shared" && settings.barEditOutput === "", "Every monitor goes back to one bar");
            }

            console.warn("— bar preview");
            check(preview.naturalWidth > preview.width && preview.fit < 1, "a wide bar is scaled down to fit");
            check(preview.implicitHeight <= settings.sharedBar.height && preview.implicitHeight > 0,
                "and its height scales with it (" + preview.implicitHeight + ")");
            for (const type of ["workspaces", "visualizer", "runningApps"]) {
                const icon = Services.Icons.markup(Services.WidgetCatalog.icon(type), "auto", Services.Colors.foreground);
                const sample = Services.WidgetCatalog.sample(type);
                const expected = icon + (sample ? " " + sample : "");
                check(icon !== "" && find(fixedIconPreview, i => i.text === expected) !== null,
                    type + " sample uses the default marker rather than its saved None icon choice");
            }
            check(find(fixedIconPreview, i => i.text === Services.WidgetCatalog.sample("clock")) !== null,
                "the sample still respects the Clock's saved None icon choice");
            classicCases();

            const catalog = Services.WidgetCatalog;
            catalog.userEntries = [
                { type: "user:first", name: "Same", about: "First widget" },
                { type: "user:second", name: "Same", about: "Second widget" }
            ];
            widgets.activeSection = "left";
            const add = find(widgets, i => i.objectName === "leftWidgetPicker");
            check(add.model.includes("user:first") && add.model.includes("user:second")
                && add.labelOf("user:first") === "Same · yours" && add.descriptions["user:second"] === "Second widget",
                "the Add dropdown keeps both IDs, their shared name and distinct descriptions");
            add.selected("clock");
            check(settings.barLeft[settings.barLeft.length - 1]?.type === "clock", "selecting a catalog ID adds that widget");

            console.warn("— theme hook rows");
            check(brokenHook.runnable === false && find(brokenHook, i => i.kind === "warn" && i.text !== "") !== null,
                "a hook that isn't executable says it can't run");
            check(find(brokenHook, i => i.text === "Uses the same ID as a bundled integration.") !== null,
                "a hook with a bundled ID shows its override notice");
            const hookToggle = find(brokenHook, i => i.label === "Foo");
            check(hookToggle && hookToggle.x === 0 && hookToggle.width === hookToggle.parent.width,
                "a narrow plugin card gives the switch and label the full header width");
        }
    ]
}
