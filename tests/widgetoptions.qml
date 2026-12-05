//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Io
import "services" as Services
import "components/widgeteditor" as WidgetEditorUi
import "components/bar" as BarUi
import "lib/OptionSpec.js" as OptionSpec
import "lib/LegacyOptions.js" as LegacyOptions
import "lib/ClickAction.js" as ClickAction
import "lib/Thresholds.js" as Thresholds
import "components/settings/BarLayout.js" as BarLayout

/// Tests for the widget options framework: lib/OptionSpec.js (normalize,
/// groups, showIf forms, values, reset, defaults, examples, units),
/// lib/ClickAction.js, lib/Thresholds.js, the WidgetCatalog helpers built on
/// them (optionKeys with nested keys, valueOf, previewMode, look, click
/// hints), WidgetActions' dispatch, Fmt.temp, and
/// components/widgeteditor/WidgetEditor.qml on every catalog type: the rows
/// the old editor showed, each saving the keys it saved, every control a
/// cursor stop (↺ too while changed), Delete / ↺ / Reset all / Undo, the
/// separator's symbol and width defaults, Reset all / Undo with "every
/// divider at once" on (this divider only), a migrated CPU / Memory
/// widget's `format` (shown as its Custom text, moved there on the first
/// edit), WidgetActions' second quick click (QtTest, skipped without it),
/// and the inert preview (the real widget on a preview bar, sample data,
/// nothing run).
/// The persistence cases apply editor patches to scratch Settings.
/// Real key events through the Settings window: tests/widgeteditorkeys.qml.
/// Run with scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: root
    property int failures: 0
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }
    function eq(a, b) { return JSON.stringify(a) === JSON.stringify(b); }
    property var wheelDirections: []
    BarUi.WidgetActions {
        id: scrolling
        rows: [{ key: "onScroll", type: "action", gesture: "scroll", fallback: "step" }]
        builtins: ({ step: dir => root.wheelDirections.push(dir) })
    }
    function wheelCases() {
        const feed = scrolling.wheelDelta;
        check(typeof feed === "function", "WidgetActions accepts fake touchpad deltas");
        if (!feed) return;
        feed(90, 0);
        feed(-60, 10);
        feed(-60, 20);
        check(eq(wheelDirections, ["down"]), "reversing drops the partial notch from the other direction");
        feed(-90, 30);
        feed(-30, 331);
        check(eq(wheelDirections, ["down"]), "300 ms of idle drops the partial notch");
        feed(-330, 340);
        check(eq(wheelDirections, ["down", "down", "down", "down"]), "a fast event emits each complete notch");
    }

    FloatingWindow {
        implicitWidth: 900
        implicitHeight: 1400
        visible: true
        Loader { id: loader; anchors.fill: parent }
        // Over the editor while doubleClickCases() runs, then hidden.
        Item {
            id: clicks
            width: 300; height: 50
            BarUi.WidgetActions {
                id: noDouble
                width: 100; height: 50
                instance: ({ type: "x" })
                rows: [{ key: "onLeft", type: "action", gesture: "left", fallback: "l" },
                       { key: "onRight", type: "action", gesture: "right", fallback: "r" }]
                builtins: ({ l: () => root.lefts++, r: () => root.rights++ })
            }
            BarUi.WidgetActions {
                id: withDouble
                x: 200; width: 100; height: 50
                instance: ({ type: "x" })
                rows: [{ key: "onLeft", type: "action", gesture: "left", fallback: "l" },
                       { key: "onDouble", type: "action", gesture: "doubleLeft", fallback: "d" }]
                builtins: ({ l: () => root.lefts++, d: () => root.doubles++ })
            }
        }
    }

    // A widget's click/scroll runner on a preview bar: never runs anything.
    BarUi.WidgetActions {
        id: actions
        bar: BarUi.PreviewBar {}
        instance: ({ type: "custom" })
        rows: [{ key: "onLeftClick", type: "action", gesture: "left", fallback: "cmd:touch /tmp/never" }]
    }
    // …and on a real bar: dispatches by kind.
    property int popped: 0
    property var ranLog: []
    property string pageAsked: ""
    BarUi.WidgetActions {
        id: liveActions
        instance: ({ type: "custom", onMiddle: "panel:nope" })
        rows: [{ key: "onLeft", type: "action", gesture: "left", fallback: "pop" },
               { key: "onMiddle", type: "action", gesture: "middle", fallback: "none" },
               { key: "onRight", type: "action", gesture: "right", fallback: "page:bar_widgets" },
               { key: "onScroll", type: "action", gesture: "scroll", fallback: "cmd:true {dir}" }]
        builtins: ({ pop: dir => root.popped++ })
        onRan: (gesture, value) => root.ranLog = root.ranLog.concat([gesture + "=" + value])
    }
    Connections {
        target: Services.Actions
        function onSettingsPage(id) { root.pageAsked = id; }
    }

    property var patches: []
    /// [key, value, applyToAll] per spacerOptionEdited.
    property var spacerCalls: []
    Component {
        id: editorComponent
        WidgetEditorUi.WidgetEditor {
            onBackRequested: {
                loader.active = false;
                root.page = null;
                root.diskId = "";
            }
            onWidgetPatched: patch => {
                root.patches.push(patch);
                if (root.diskId !== "") {
                    const settings = Services.Settings;
                    settings.setBarValues("", BarLayout.update(settings.sharedBar, ["left"], root.diskId, patch));
                    root.openDisk(root.diskId);
                }
            }
            onSpacerOptionEdited: (key, value, applyToAll) => {
                root.patches.push({ [key]: value });
                root.spacerCalls.push([key, value, applyToAll]);
            }
        }
    }

    function specCases() {
        console.warn("— OptionSpec");
        const legacy = [
            { section: "Text" },
            { key: "a", label: "A", type: "bool", fallback: true },
            { key: "fmt", label: "F", type: "preset", fallback: "{x}", hint: "{x} {y}", choices: [] },
            { key: "n", label: "N", type: "int", suffix: "px", fallback: 3 }
        ];
        const rows = OptionSpec.normalize(legacy);
        check(rows.every(r => r.group === "main") && rows.length === 4, "a list without groups is all Main, same length");
        check(rows[2].type === "format" && rows[2].engine === "template" && rows[2].legacyType === "preset"
            && eq(rows[2].tokens.map(t => t.token), ["x", "y"]), "a template preset reads as a format row with its hint's tokens");
        check(legacy[2].type === "preset", "normalize leaves its input alone");
        check(rows[3].unit === "px" && rows[3].suffix === "px", "suffix fills unit");
        check(eq(OptionSpec.groups(rows).map(g => g.id), ["main"]), "groups(): one Main card");

        const grouped = OptionSpec.normalize([
            { key: "a", type: "bool", fallback: false },
            { section: "Look", group: "appearance" },
            { key: "b", type: "int", unit: "%", default: 4 },
            { key: "c", type: "text", advanced: true },
            { key: "click", type: "action", gesture: "left", fallback: "none" },
            { section: "Plain" },
            { key: "d", type: "bool", group: "main" }
        ]);
        check(eq(grouped.map(r => r.group), ["main", "appearance", "appearance", "advanced", "appearance", "appearance", "main"]),
            "group resolution: own > advanced > section > action > main");
        check(grouped[2].fallback === 4 && grouped[2].suffix === "%", "default → fallback, unit → suffix");
        check(eq(OptionSpec.groups(grouped).map(g => g.id), ["main", "appearance", "advanced"]), "groups in card order, empty ones left out");
        const actionOnly = OptionSpec.normalize([{ key: "a", type: "bool", group: "main" }, { key: "k", type: "action", gesture: "left" }]);
        check(actionOnly[1].group === "actions", "an action row without a group goes to Click & scroll");

        const vals = { on: true, off: false, mode: "b" };
        const v = key => vals[key];
        check(OptionSpec.visible({ showIf: "on" }, v) && !OptionSpec.visible({ showIf: "off" }, v), "showIf \"key\"");
        check(OptionSpec.visible({ showIf: "!off" }, v) && !OptionSpec.visible({ showIf: "!on" }, v), "showIf \"!key\"");
        check(OptionSpec.visible({ showIf: { key: "mode", is: "b" } }, v)
            && !OptionSpec.visible({ showIf: { key: "mode", is: "a" } }, v), "showIf { is }");
        check(OptionSpec.visible({ showIf: { key: "mode", in: ["a", "b"] } }, v)
            && !OptionSpec.visible({ showIf: { key: "mode", in: ["c"] } }, v), "showIf { in }");
        check(!OptionSpec.visible({ showIf: { key: "mode", not: "b" } }, v), "showIf { not }");
        const lists = k => ({ show: ["day", "time"], none: [], text: "day" })[k];
        check(OptionSpec.visible({ showIf: { key: "show", has: "day" } }, lists)
            && !OptionSpec.visible({ showIf: { key: "show", has: "date" } }, lists)
            && !OptionSpec.visible({ showIf: { key: "none", has: "day" } }, lists)
            && !OptionSpec.visible({ showIf: { key: "text", has: "d" } }, lists)
            && !OptionSpec.visible({ showIf: { key: "missing", has: "day" } }, lists), "showIf { has } (lists only)");
        check(!OptionSpec.visible({ key: "h", hidden: true }, v), "hidden rows never show");

        const parts = { key: "cpuParts", type: "parts", parts: [{ key: "u", fallback: true, label: "Usage" }, { key: "t", fallback: false, label: "Temp" }] };
        const levels = { key: "lv", type: "threshold", keys: { warn: "w", high: "h", crit: "c" }, fallback: { warn: 60, high: 80, crit: 90 }, unit: "%" };
        check(eq(OptionSpec.keysOf(parts), ["u", "t"]) && eq(OptionSpec.keysOf(levels), ["w", "h", "c"]), "keysOf: nested keys, not the row's name");
        check(eq(OptionSpec.valueOf({ t: true }, parts), { u: true, t: true }), "parts value: saved ?? part fallback");
        check(eq(OptionSpec.patchFor(levels, { warn: 1, high: 2, crit: 3 }), { w: 1, h: 2, c: 3 }), "threshold patch maps levels to keys");
        check(eq(Object.keys(OptionSpec.resetPatch(levels)), ["w", "h", "c"]), "resetPatch clears every key of the row");
        check(eq(OptionSpec.resetPatch({ key: "m", type: "multi", resettable: false }), {}), "resettable: false is never reset");
        check(OptionSpec.isDefault(levels, {}) && !OptionSpec.isDefault(levels, { h: 85 }), "isDefault");
        check(OptionSpec.describeDefault(levels) === "60 / 80 / 90%", "describeDefault: threshold");
        check(OptionSpec.describeDefault(parts) === "Usage", "describeDefault: parts that are on");
        check(OptionSpec.describeDefault({ key: "f", type: "preset", fallback: "x", choices: [{ value: "x", label: "Ex" }] }) === "Ex",
            "describeDefault: a choice's label");
        check(OptionSpec.describeDefault({ key: "n", type: "int", fallback: 5000, scale: 1000, unit: "s" }) === "5 s", "describeDefault: scaled number");
        const act = { key: "onLeft", type: "action", legacyKey: "onClick", fallback: "none" };
        check(OptionSpec.valueOf({ onClick: "notify-send hi" }, act) === "cmd:notify-send hi", "an action's legacy plain command reads as cmd:");
        check(OptionSpec.valueOf({ format: "old" }, { key: "custom", legacyKey: "format", fallback: "" }) === "old", "legacyKey still read");
        check(OptionSpec.exampleFor({ engine: "template", tokens: [{ token: "pct", sample: "12%" }] }, "{pct} {zz}") === "12% ",
            "template example: samples, unknown tokens blank");
        check(OptionSpec.exampleFor({ engine: "qtdate" }, "yyyy", new Date(2026, 0, 5)) === "2026", "qtdate example");
        check(eq(OptionSpec.unknownTokens({ tokens: [{ token: "a" }] }, "{a}{b}"), ["b"]), "unknownTokens");
        const temp = { key: "warn", type: "int", unit: "°C" };
        check(OptionSpec.toShown(temp, 100, { fahrenheit: true }) === 212 && OptionSpec.unitOf(temp, { fahrenheit: true }) === "°F"
            && OptionSpec.toStored(temp, 212, { fahrenheit: true }) === 100, "°C rows in °F, stored °C");
        check(OptionSpec.formatNumber(12, "chars") === "12 chars" && OptionSpec.formatNumber(12, "px") === "12px", "units: space only before words");
    }

    function actionCases() {
        console.warn("— ClickAction / Thresholds");
        check(eq(ClickAction.parse("cmd:ls -l"), { kind: "cmd", arg: "ls -l" }), "parse cmd");
        check(ClickAction.parse("calendar").kind === "builtin" && ClickAction.parse("builtin:calendar").arg === "calendar", "parse builtin, both spellings");
        check(ClickAction.parse("settings:bar").kind === "page" && ClickAction.normalize("settings:bar") === "page:bar", "settings: reads as page:");
        check(ClickAction.parse("").kind === "none" && ClickAction.parse("cmd:  ").kind === "none", "empty is none");
        check(ClickAction.parse("rm -rf /").kind === "invalid", "a bare command is not a value");
        check(ClickAction.describe("calendar", [{ value: "calendar", label: "Show the calendar" }]) === "Show the calendar"
            && ClickAction.describe("panel:clipboard") === "Open Clipboard", "describe");
        check(ClickAction.fromLegacy("x") === "cmd:x" && ClickAction.fromLegacy("") === "none", "fromLegacy");
        check(ClickAction.commandFor("cmd:vol {dir}", "up") === "vol up", "{dir} in scroll commands");
        check(ClickAction.isValid("panel:launcher") && !ClickAction.isValid("panel:nope"), "isValid panels");

        const t = { warn: 60, high: 80, crit: 90 };
        check(Thresholds.level(59, t) === 0 && Thresholds.level(60, t) === 1 && Thresholds.level(85, t) === 2
            && Thresholds.level(95, t) === 3, "level up (>=, like Colors.threshold)");
        const b = { warn: 50, high: 30, crit: 15 };
        check(Thresholds.level(60, b, "down") === 0 && Thresholds.level(40, b, "down") === 1
            && Thresholds.level(10, b, "down") === 3, "level down (battery)");
        check(Thresholds.level(70, { warn: 60, crit: 90 }) === 1, "two levels");
        check(eq(Thresholds.clampOrdered(t, "warn", 95, 0, 100, "up"), { warn: 95, high: 95, crit: 95 }), "moving one pushes the next");
        check(eq(Thresholds.clampOrdered(t, "crit", 50, 0, 100, "up"), { warn: 50, high: 50, crit: 50 }), "and the ones before");
        check(eq(Thresholds.clampOrdered(b, "crit", 40, 0, 100, "down"), { warn: 50, high: 40, crit: 40 }), "down keeps crit ≤ high ≤ warn");
        check(Thresholds.clampOrdered(t, "warn", 150, 0, 100).warn === 100, "clamped to the range");
        check(Thresholds.isOrdered(t) && !Thresholds.isOrdered({ warn: 90, crit: 10 }), "isOrdered");
        check(String(Services.Colors.levelColor(3)) === String(Services.Colors.red)
            && String(Services.Colors.levelColor(0)) === String(Services.Colors.green), "Colors.levelColor");
    }

    function catalogCases() {
        console.warn("— WidgetCatalog");
        const cat = Services.WidgetCatalog;
        const keys = cat.optionKeys;
        for (const k of ["timeFormat", "warnPct", "critPct", "showGpuTemp", "intervalMs", "path", "format"])
            check(keys.includes(k), "optionKeys keeps " + k);
        check(cat.entries.every(e => cat.options(e.type).length === cat.rows(e.type).length),
            "grouping preserves every catalog row");
        for (const [type, key, fallback] of [["uptime", "intervalSec", 60], ["clipboard", "intervalSec", 2],
                 ["brightness", "intervalSec", 5], ["custom", "intervalMs", 5000]]) {
            const row = cat.spec(type, key);
            check(row.unit === "s" && row.fallback === fallback && row.presets.some(p => p.value === fallback),
                type + " offers seconds presets including the unchanged default");
        }
        const cards = type => OptionSpec.groups(cat.rows(type)).map(g => g.id + ":" + g.rows.filter(r => r.key || r.type === "parts").map(r => r.key).join(","));
        check(eq(cards("clock"), ["main:show,weekdayFormat,dateFormat,timeFormat", "appearance:colorText,dayIcon,timeIcon",
                                  "actions:onLeftClick,onMiddleClick,onRightClick"]), "Clock's cards (" + cards("clock") + ")");
        check(eq(cards("workspaces"), [
            "main:format,indicator,vacantMode,bold",
            "appearance:tagScale,underlineHeight,itemSpacing,tagPadding,activeColor,visibleColor,urgentColor,occupiedColor,vacantColor,hoverColor",
            "actions:scrollEnabled,reverseScroll,onMiddleClick,onRightClick",
            "advanced:focusedGlyph,visibleGlyph,urgentGlyph,otherGlyph"
        ]),
            "Workspaces' cards (" + cards("workspaces").join(" | ") + ")");
        check(eq(cards("media"), ["main:format,hideWhenPaused", "appearance:maxWidth,showControls,visualizer,vizBars",
                                   "actions:onLeftClick,onMiddleClick,onRightClick,onScroll", "advanced:maxChars,preferredPlayer"]), "Media's cards (" + cards("media").join(" | ") + ")");
        check(eq(cards("network"), ["main:format", "appearance:units"]) && eq(cards("uptime"), ["main:format", "advanced:intervalSec"])
            && eq(cards("weather"), ["main:shown"]), "Network, Uptime and Weather's cards");
        check(["show", "showCondition", "showFeelsLike", "hideWhenPaused", "preferredPlayer", "units", "visibleColor", "colorText", "dayIcon"]
            .every(k => keys.includes(k)), "optionKeys keeps the batch's new keys");
        check(cat.rows("clock").filter(r => r.type === "format").every(r => r.engine === "qtdate" && r.tokens.length > 0 && !r.allowEmpty),
            "Clock's formats are Qt date rows with their own codes");
        check(eq(cat.values("clock", {}), { show: ["day", "date", "time"], weekdayFormat: "dddd", dateFormat: "MMMM d, yyyy",
                                            timeFormat: "hh:mm AP", colorText: false, dayIcon: true, timeIcon: true,
                                            onLeftClick: "calendar", onMiddleClick: "none", onRightClick: "none" }),
            "values(type, instance): every key with its fallback");
        check(cat.values("weather", { showUnit: false }).showUnit === false && cat.values("weather", {}).showCity === false,
            "values() reads a parts row's own keys");
        check(cat.values("workspaces", { format: "{index}" }).format === "{index}", "…and keeps saved values");
        check(cat.previewMode("clock") === "live" && cat.previewMode("custom") === "sample"
            && cat.previewMode("user:nothing") === "drawn", "previewMode defaults");
        check(cat.look("separator").surface === false && cat.look("spacer").color === true && cat.look("clock").icon === true, "look flags");
        check(cat.valueOf({ type: "clock" }, "timeFormat") === "hh:mm AP" && cat.valueOf({ type: "clock", timeFormat: "HH:mm" }, "timeFormat") === "HH:mm",
            "valueOf uses the catalog's fallback");
        check(cat.spec("diskUsage", "critPct")?.label === "Warning colours", "spec(type, key)");
        check(cat.icon("weather") !== "theme", "Weather has its own icon");
        check(actions.bar.preview === true && actions.bar.implicitHeight > 0, "PreviewBar carries preview + the bar's height");
        check(actions.clickable && actions.run("left", "") === false, "WidgetActions runs nothing on a preview bar");
        check(liveActions.run("left", "") === true && popped === 1, "a builtin runs its function");
        check(liveActions.run("middle", "") === false, "an unknown panel runs nothing");
        check(liveActions.run("right", "") === true && pageAsked === "bar_widgets", "page: asks for that Settings page");
        check(liveActions.run("scroll", "up") === true, "cmd: runs (sh -c true)");
        check(eq(ranLog, ["left=pop", "right=page:bar_widgets", "scroll=cmd:true {dir}"]), "ran() after each that ran");
        check(!liveActions.hasDouble && liveActions.clickable, "no double-click action: single clicks aren't delayed");
        check(cat.clickHint("clock") === "Click: Show the calendar"
            && cat.clickHintFor("audio", "right") === "Show the volume and devices"
            && cat.clickHintFor("windowTitle", "left") === "Nothing" && cat.clickHint("windowTitle") === ""
            && cat.clickHintFor("spacer", "left") === "Nothing", "click hints, per gesture");
        Services.Settings.weatherUnits = "imperial";
        check(Services.Fmt.temp(100) === "212\u00b0F" && Services.Fmt.tempUnit === "\u00b0F", "Fmt.temp follows Weather's °F");
        Services.Settings.weatherUnits = "metric";
        check(Services.Fmt.temp(51.6) === "52\u00b0C", "…and °C");
    }

    property int typeIndex: 0
    property var page: null
    function editorCases() {
        console.warn("— WidgetEditor on every type");
        const types = Services.WidgetCatalog.types;
        let rowsMatch = true, opened = 0;
        // One editor, re-pointed at each type (as the page does when you
        // open another widget's options).
        loader.sourceComponent = editorComponent;
        page = loader.item;
        for (const type of types) {
            const inst = Services.Settings.normalizeWidget({ type: type });
            page.loc = { sec: "left", index: 0, widget: inst };
            page.title = type;
            // The rows it draws = the rows the old editor draws (visible, not hidden).
            const legacy = Services.WidgetCatalog.options(type === "spacer" ? "separator" : type)
                .filter(s => OptionSpec.visible(s, k => page.keyValue(k)))
                .filter(s => !(page.isSeparator && page.glyphHidden) || s.key === "width" || s.key === "hideGlyph");
            const shown = page.rows.filter(r => page.rowVisible(r));
            if (shown.length !== legacy.length) { rowsMatch = false; console.warn("  rows differ for " + type); }
            if (page.cards.length > 0) opened++;
        }
        check(rowsMatch, "each type shows the same rows as the old editor");
        check(opened === types.length, "each type has at least one card");

        // Delete on a changed row resets it (and only then).
        page.loc = { sec: "left", index: 0, widget: Services.Settings.normalizeWidget({ type: "audio", scrollStep: 9 }) };
        Qt.callLater(root.deleteCases);
    }

    function deleteCases() {
        page.refreshStops();
        const stops = page.nav.stops;
        check(stops.length > 3, "the editor has cursor stops (" + stops.length + ")");
        const i = stops.findIndex(s => s.item.spec?.key === "scrollStep");
        const j = stops.findIndex(s => s.item.spec?.key === "showPercent");
        check(i >= 0 && j >= 0, "option rows are stops");
        patches = [];
        page.setCursor(j);
        check(page.keyPress(Qt.Key_Delete, "", 0) === false && patches.length === 0, "Delete passes on an unchanged row");
        page.setCursor(i);
        check(page.keyPress(Qt.Key_Delete, "", 0) === true, "Delete is taken on a changed row");
        check(patches.length === 1 && "scrollStep" in patches[0] && patches[0].scrollStep === undefined, "and resets its key");
        Qt.callLater(root.stopCases);
    }

    // ─── helpers over the open editor ───
    function walk(item, test, out) {
        if (!item) return out;
        if (test(item)) out.push(item);
        for (const child of item.children ?? []) walk(child, test, out);
        return out;
    }
    function shells() { return walk(page.contentItem, i => i.controlStops !== undefined && i.spec !== undefined, []); }
    function preview() { return walk(page.contentItem, i => i.hiddenNote !== undefined && i.previewBar !== undefined, [])[0]; }
    function open(widget) {
        page.loc = { sec: "left", index: 0, widget: Services.Settings.normalizeWidget(widget) };
        page.refreshStops();
    }

    function workspaceTabCases() {
        open({ type: "workspaces", format: "{index}", focusedGlyph: "F", scrollEnabled: true });
        const tabs = walk(page.contentItem, i => i.current === "main" && i.keyAdjust !== undefined && i.sections !== undefined, [])[0];
        const markers = walk(page.contentItem, i => i.collapsible && i.title === "State markers", [])[0];
        const keys = () => shells().filter(row => row.visible && row.keyed).map(row => row.spec.key);
        const seen = keys();
        check(tabs && eq(tabs.sections.map(tab => tab.title), ["Labels", "Buttons", "Colours", "Mouse"])
              && eq(seen, ["format", "indicator", "vacantMode", "bold"]),
              "Workspaces opens on the compact Labels tab");
        check(markers && !markers.expanded, "state markers start folded");
        markers.toggle();
        seen.push(...keys());
        check(shells().some(row => row.spec.key === "focusedGlyph" && row.visible && row.value === "F"),
              "expanding State markers shows the saved override");
        page.refreshStops();
        page.setCursor(page.nav.stops.findIndex(stop => stop.item === tabs));
        page.adjust(1);
        page.refreshStops();
        seen.push(...keys());
        check(tabs.current === "appearance" && keys().includes("surface") && keys().includes("tagPadding"),
              "Right switches to Buttons with both layout and widget style");
        tabs.selected("colours");
        page.refreshStops();
        seen.push(...keys());
        const visibleColour = shells().find(row => row.spec.key === "visibleColor");
        check(keys().length === 6 && page.nav.stops.some(stop => stop.item === visibleColour)
              && !page.nav.stops.some(stop => stop.item.spec?.key === "tagPadding"),
              "Colours shows six state selectors and the cursor stays on its visible controls");
        patches = [];
        visibleColour.valueEdited("cyan");
        check(eq(patches, [{ visibleColor: "cyan" }]), "Colours saves the existing workspace option key");
        tabs.selected("actions");
        seen.push(...keys());
        check(keys().includes("onMiddleClick") && keys().includes("reverseScroll"),
              "Mouse shows click actions and the enabled scroll controls");
        check(OptionSpec.allKeys(page.rows).every(key => seen.includes(key)), "every workspace option is reachable across its tabs");
        tabs.selected("main");
        walk(page.contentItem, i => i.collapsible && i.title === "State markers", [])[0].toggle();
    }

    function stopCases() {
        console.warn("— every control a stop; saves the same keys as before");
        const types = Services.WidgetCatalog.types;
        let reach = true, keysSame = true, resets = true, firstStops = true;
        for (const type of types) {
            open({ type: type });
            const stops = page.nav.stops;
            if (stops[0]?.item.text !== "\u2039 Back") firstStops = false;
            for (const shell of shells()) {
                if (!shell.visible || !shell.keyed) continue;
                const mine = stops.filter(s => s.item === shell).length;
                // (A checklist with nothing to choose from has no stop.)
                if (mine !== shell.selectableCount || (mine < 1 && shell.spec.type !== "multi")) { reach = false; console.warn("  stops differ: " + type + "." + shell.spec.key); }
                // What it saves: the keys the old editor saved for that row.
                const row = shell.spec;
                const before = OptionSpec.isMultiKey(row) ? OptionSpec.keysOf(row) : [row.key];
                patches = [];
                page.editRow(row, page.rowValue(row));
                if (!eq(Object.keys(patches[0] ?? {}).sort(), before.slice().sort())) { keysSame = false; console.warn("  keys differ: " + type + "." + row.key); }
                patches = [];
                page.resetRow(row, false);
                const cleared = Object.assign({}, ...patches);
                if (!OptionSpec.keysOf(row).every(k => k in cleared && cleared[k] === undefined)) { resets = false; console.warn("  reset misses: " + type + "." + row.key); }
            }
        }
        check(firstStops, "Back is the first stop on every type");
        check(reach, "every visible row's controls are stops, on every type");
        check(keysSame, "every row saves the keys the old editor saved");
        check(resets, "every row's reset clears all its keys");
        workspaceTabCases();

        for (const type of ["workspaces", "visualizer", "runningApps"]) {
            open({ type, iconSet: "none", surface: "polybar" });
            if (type === "workspaces")
                page.openWorkspaceTab("appearance");
            const visibleRows = shells().filter(s => s.visible).map(s => s.spec.key);
            check(!visibleRows.includes("iconSet") && ["surface", "style", "color"].every(k => visibleRows.includes(k)),
                type + " hides only the shared Icon row");
            patches = [];
            walk(page.contentItem, i => i.visible && i.text === "Match the bar again", [])[0]?.clicked();
            check(patches.length === 1 && patches[0].surface === "inherit" && !("iconSet" in patches[0]),
                type + " Match the bar again leaves the saved icon choice alone");
            open({ type, iconSet: "none" });
            check(!page.anyChanged, type + " does not offer Reset all for an unused icon choice alone");
            check(!walk(page.contentItem, i => i.visible && i.text === "Match the bar again", []).length,
                type + " does not offer Match the bar again for an unused icon choice alone");
            patches = [];
            page.resetAll();
            check(patches.length === 1 && !("iconSet" in patches[0]), type + " Reset all leaves the saved icon choice alone");
        }

        // ↺ is a stop while the row is changed, and Enter on it resets.
        open({ type: "audio", scrollStep: 9 });
        const shell = shells().find(s => s.spec.key === "scrollStep");
        const at = page.nav.stops.findIndex(s => s.item === shell && s.sub === shell.controlStops);
        check(shell.canReset && at >= 0, "↺ is a stop on a changed row");
        check(page.nav.stops[1]?.item.armed !== undefined, "Reset all… is the second stop while something changed");
        patches = [];
        page.setCursor(at);
        page.activate();
        check(patches.length === 1 && eq(Object.keys(patches[0]), ["scrollStep"]), "Enter on ↺ resets the row");

        console.warn("— Reset all and Undo");
        open({ type: "clock", timeFormat: "HH:mm", color: "red", timeIcon: false });
        check(page.anyChanged, "a changed clock offers Reset all");
        patches = [];
        page.resetAll();
        const all = patches[0] ?? {};
        check("timeFormat" in all && all.timeFormat === undefined && all.timeIcon === undefined && all.color === "auto"
            && all.surface === "inherit", "Reset all: every option back, the look to the bar's");
        patches = [];
        page.undoReset();
        check(patches[0]?.timeFormat === "HH:mm" && patches[0]?.color === "red" && patches[0]?.timeIcon === false
            && page.undoSnapshot === undefined, "Undo puts the old values back");

        console.warn("— separator defaults");
        open({ type: "separator" });
        const hide = page.rows.find(r => r.key === "hideGlyph");
        check(page.rowIsDefault(hide) && !page.anyChanged, "a separator with no symbol is at its defaults (no dot, no Reset all)");
        open({ type: "separator", glyph: "|", hideGlyph: true });
        check(page.rowIsDefault(hide) && !page.anyChanged, "…also with a symbol switched off");
        open({ type: "separator", glyph: "|", hideGlyph: false });
        check(!page.rowIsDefault(hide) && page.rowDefaultText(hide) === "On", "a shown symbol is a change; its default says On");
        patches = [];
        page.resetRow(hide, false);
        check(patches.some(p => "hideGlyph" in p) && patches.some(p => "glyph" in p && p.glyph === undefined),
            "resetting it clears the switch and the symbol");
        open({ type: "spacer" });
        const width = page.rows.find(r => r.key === "width");
        check(page.rowIsDefault(width) && page.rowDefaultText(width) === "50px", "a spacer's 50px width is its default");
        scopeCases();
        legacyFormatCases();
        legacyClockCases();
        sensorChoiceCases();
        Qt.callLater(root.previewCases);
    }

    /// Reset all and Undo on a divider with "every divider at once" on, applied
    /// to a bar the way BarWidgetsPage does: only this divider changes.
    function scopeCases() {
        console.warn("— Reset all / Undo with every divider at once on");
        const order = ["left", "center", "right"];
        const other = { id: "sepB", type: "separator", style: "none", color: "orange", iconSet: "auto", surface: "inherit",
                        glyph: "|", width: 10, hideGlyph: true };
        const mine = { id: "sepA", type: "separator", style: "none", color: "red", iconSet: "auto", surface: "inherit", width: 30 };
        let secs = { left: [mine, { id: "m", type: "menu" }], center: [], right: [other] };
        // (A spacer call is also in `patches`; apply it once, as the page does.)
        const applyAll = () => {
            const calls = spacerCalls.splice(0), edits = patches.splice(0);
            if (calls.length)
                for (const c of calls)
                    secs = Object.assign({}, secs, BarLayout.updateSpacer(secs, order, "sepA", c[0], c[1], c[2]));
            else
                for (const p of edits)
                    secs = Object.assign({}, secs, BarLayout.update(secs, order, "sepA", p));
            page.loc = BarLayout.locate(secs, order, "sepA");
        };
        patches = []; spacerCalls = [];
        page.loc = BarLayout.locate(secs, order, "sepA");
        page.applyToAllSpacers = true;
        page.resetAll();
        applyAll();
        check(eq(secs.right[0], other), "Reset all leaves the other dividers alone (" + JSON.stringify(secs.right[0]) + ")");
        check(secs.left[0].color === "auto" && secs.left[0].width === undefined, "…and resets this one");
        page.undoReset();
        applyAll();
        check(eq(secs.right[0], other), "Undo leaves the other dividers alone (" + JSON.stringify(secs.right[0]) + ")");
        check(eq(secs.left[0], mine), "…and puts this one back (" + JSON.stringify(secs.left[0]) + ")");
        page.applyToAllSpacers = false;
    }

    /// A migrated CPU widget (the user's i3w56 as stored) and a System
    /// monitor with a stray `format` (wu5u2sk).
    function legacyFormatCases() {
        console.warn("— a migrated CPU / Memory widget's format");
        const cpu = { type: "sysMonitor", style: "none", color: "cyan", format: "{ghz}GHz",
                      showCpu: true, showTemp: false, showMemory: false, showGpu: false };
        open(cpu);
        const cpuCustom = page.rows.find(r => r.key === "cpuCustom");
        check(page.rowValue(cpuCustom) === "{ghz}GHz" && !page.rowIsDefault(cpuCustom) && page.anyChanged,
            "its format shows as the CPU's Your own text (" + page.rowValue(cpuCustom) + ")");
        patches = [];
        page.applyPatch({ color: "red" });
        check(eq(patches[0], { color: "red", cpuCustom: "{ghz}GHz", format: undefined }) && "format" in patches[0],
            "the first edit moves format into cpuCustom (" + JSON.stringify(patches[0]) + ")");
        patches = [];
        page.editRow(page.rows.find(r => r.key === "cpuParts"), { cpuUsage: true, showTemp: false, cpuClock: true });
        check(patches[0]?.cpuClock === true && patches[0]?.cpuCustom === "{ghz}GHz" && "format" in patches[0],
            "…also from a row");
        patches = [];
        page.resetRow(cpuCustom, false);
        check("cpuCustom" in patches[0] && patches[0].cpuCustom === undefined && "format" in patches[0]
            && patches[0].format === undefined, "resetting Your own text clears format too");
        patches = [];
        page.resetAll();
        check("format" in patches[0] && patches[0].format === undefined && patches[0].cpuCustom === undefined,
            "Reset all clears format");
        patches = [];
        page.undoReset();
        check(patches[0]?.format === "{ghz}GHz" && "cpuCustom" in patches[0] && patches[0].cpuCustom === undefined
            && patches[0]?.showMemory === false, "Undo puts format back as stored");

        open({ type: "sysMonitor", color: "mauve", format: "{used}GB ({pct})", showCpu: false, showMemory: true, showGpu: false });
        check(page.rowValue(page.rows.find(r => r.key === "memCustom")) === "{used}GB ({pct})", "a migrated Memory widget: memCustom");

        const stray = { type: "sysMonitor", format: "{ghz}GHz ({pct}){temp}", labelStyle: "icon", cpuClock: true,
                        memUsed: true, gpuVram: true, gpuCustom: "" };
        open(stray);
        check(page.rowValue(cpuCustom) === "" && page.rowValue(page.rows.find(r => r.key === "memCustom")) === "",
            "a System monitor's stray format is not shown as Custom text");
        patches = [];
        page.applyPatch({ showMemory: false });
        check(eq(Object.keys(patches[0]), ["showMemory"]), "…and an edit leaves it alone");
    }

    /// Temperature's Other sensor lists its own None plus every sensor.
    function sensorChoiceCases() {
        console.warn("— Temperature: Other sensor choices");
        Services.Temps.poll.running = false;
        Services.Temps.sensors = [{ id: "nvme@nvme1:Composite", chip: "nvme", dev: "nvme1", label: "Composite", c: 40 }];
        open({ type: "temperature", sensorId: "nvme@nvme1:Composite" });
        const row = page.rows.find(r => r.key === "sensorId");
        check(eq(page.rowChoices(row).map(c => c.value), ["", "nvme@nvme1:Composite"]), "None, then each sensor");
        check(!page.rowVisible(page.rows.find(r => r.key === "source")), "the Sensor choice hides while another sensor is set");
    }

    /// A clock that hides a part the old way (its format ""): shown as that
    /// part switched off, stored that way with the first edit.
    function legacyClockCases() {
        console.warn("— a clock part hidden by an empty format");
        open({ type: "clock", weekdayFormat: "", dateFormat: "MMMM dd yyyy,", timeIcon: false });
        const show = page.rows.find(r => r.key === "show");
        const weekday = page.rows.find(r => r.key === "weekdayFormat");
        check(eq(page.rowValue(show), ["date", "time"]) && !page.rowVisible(weekday) && page.rowVisible(page.rows.find(r => r.key === "dateFormat")),
            "shown as Weekday switched off, its format row hidden (" + JSON.stringify(page.rowValue(show)) + ")");
        patches = [];
        page.applyPatch({ color: "red" });
        check(eq(patches[0], { color: "red", show: ["date", "time"] }) && "weekdayFormat" in patches[0]
            && patches[0].weekdayFormat === undefined, "the first edit stores it as show (" + JSON.stringify(patches[0]) + ")");
        patches = [];
        page.resetRow(show, false);
        check("show" in patches[0] && patches[0].show === undefined && "weekdayFormat" in patches[0],
            "resetting Show brings the weekday back at its default format");
        open({ type: "clock", show: ["time", "date"] });
        patches = [];
        page.editRow(page.rows.find(r => r.key === "timeFormat"), "");
        check(eq(Object.keys(patches[0] ?? {}), ["timeFormat"]) && patches[0].timeFormat === undefined,
            "clearing a format resets it; its part stays on (" + JSON.stringify(patches[0]) + ")");
        open({ type: "clock", show: ["time"] });
        patches = [];
        page.editRow(page.rows.find(r => r.key === "timeFormat"), "");
        check(patches[0] && !("show" in patches[0]) && "timeFormat" in patches[0] && patches[0].timeFormat === undefined,
            "clearing the last shown part's format keeps the clock (" + JSON.stringify(patches[0]) + ")");
        check(patches[0] && !("show" in LegacyOptions.upgrade("clock", { type: "clock", show: ["time"] }, { timeFormat: "" })),
            "…also when a patch sets it to \"\" directly");
        open({ type: "clock", dateFormat: "", timeFormat: "" });
        patches = [];
        page.editRow(page.rows.find(r => r.key === "weekdayFormat"), "");
        check(eq(patches[0]?.show, ["day"]) && patches[0].weekdayFormat === undefined,
            "an old clock with only the weekday left keeps it when its format is cleared (" + JSON.stringify(patches[0]) + ")");
        check(eq(OptionSpec.patchFor({ key: "custom", type: "format", allowEmpty: true }, ""), { custom: "" }),
            "a format row that allows empty still stores \"\"");
        open({ type: "clock", show: ["time", "date"] });
        patches = [];
        page.editRow(page.rows.find(r => r.key === "dateFormat"), "d MMM");
        check(eq(patches[0], { dateFormat: "d MMM" }), "a plain edit stays plain");
    }

    property int lefts: 0
    property int rights: 0
    property int doubles: 0
    /// Two quick clicks on a WidgetActions with no double-click action run
    /// the click twice; with one, the double click runs once. Real mouse
    /// events, so it needs QtTest (skipped without it).
    function doubleClickCases() {
        console.warn("— WidgetActions: two quick clicks");
        let tc = null;
        try {
            tc = Qt.createQmlObject('import QtTest; TestCase { when: false; name: "widgetoptions" }', clicks);
        } catch (error) {
            console.warn("  skip: real mouse events (QtTest QML module not installed: " + String(error).split("\n")[0] + ")");
            return;
        }
        tc.mouseDoubleClickSequence(noDouble, 10, 10, Qt.LeftButton);
        check(lefts === 2, "no double-click action: a double click is two left clicks (" + lefts + ")");
        tc.mouseDoubleClickSequence(noDouble, 10, 10, Qt.RightButton);
        check(rights === 2, "…and two right clicks (" + rights + ")");
        lefts = 0;
        tc.mouseDoubleClickSequence(withDouble, 10, 10, Qt.LeftButton);
        tc.wait(Qt.styleHints.mouseDoubleClickInterval + 100);
        check(doubles === 1 && lefts === 0, "with one: the double click runs once, no left (" + doubles + ", " + lefts + ")");
        tc.mouseClick(withDouble, 10, 10, Qt.LeftButton);
        tc.wait(Qt.styleHints.mouseDoubleClickInterval + 100);
        check(lefts === 1, "…and a single click runs left after the wait");
        clicks.visible = false;
    }

    function previewCases() {
        console.warn("— the preview: the real widget, inert");
        let loaded = true, inert = true;
        for (const type of Services.WidgetCatalog.types) {
            open({ type: type });
            const p = preview();
            if (p.mode === "drawn") continue;
            if (!p.item) { loaded = false; console.warn("  not loaded: " + type); continue; }
            if (p.item.bar?.preview !== true) { inert = false; console.warn("  no preview bar: " + type); }
        }
        check(loaded, "every built-in type's preview loads the real widget");
        check(inert, "…with the preview bar (bar.preview true)");
        open({ type: "custom", command: "touch never-run", label: "x" });
        let p = preview();
        check(p.item.preview === true && p.item.displayText() === Services.WidgetCatalog.previewSample("custom"),
            "Custom shows a stand-in for its output");
        const polls = walk(p.item, i => i.command !== undefined && i.interval !== undefined && i.running !== undefined, []);
        check(polls.length === 1 && polls[0].running === false, "…and its command isn't polled");
        open({ type: "custom", intervalMs: 7501 });
        const intervalRow = shells().find(i => i.spec.key === "intervalMs");
        const segments = walk(intervalRow, i => i.currentValue === "custom", [])[0];
        const interval = walk(intervalRow, i => i.visible && i.stepSize !== undefined, [])[0];
        check(segments && interval?.displayValue === "7.501 s", "a non-preset interval opens Custom and shows exact seconds");
        patches = [];
        interval?.moved(8.125);
        check(eq(patches, [{ intervalMs: 8125 }]), "moving the seconds slider saves integer milliseconds (" + JSON.stringify(patches) + ")");
        patches = [];
        segments?.selected("30000");
        check(eq(patches, [{ intervalMs: 30000 }]), "picking a seconds preset saves milliseconds too (" + JSON.stringify(patches) + ")");
        segments?.selected("custom");
        patches = [];
        interval?.moved(30);
        open(Object.assign({ type: "custom" }, patches[0]));
        check(segments?.currentValue === "custom" && interval?.visible,
            "the slider stays open when its own edit hits a preset");
        patches = [];
        intervalRow.resetRequested(false);
        open(Object.assign({ type: "custom" }, patches[0]));
        check(intervalRow.value === 5000 && segments?.currentValue === "5000" && !interval?.visible,
            "reset selects the 5 s preset and hides the Custom slider (selected " + segments?.currentValue + ")");
        for (const type of ["brightness", "workspaces", "headset", "privacy", "keyboard", "powerProfile", "clipboard", "visualizer", "media",
                            "clock", "network", "uptime", "weather"]) {
            open({ type: type });
            p = preview();
            check(p.shown, type + " shows sample data in the preview (" + p.hiddenNote + ")");
        }
        open({ type: "keyboard" });
        const kb = walk(preview().item, i => i.command !== undefined && i.interval !== undefined && i.running !== undefined, []);
        check(kb.length === 2 && kb.every(k => k.running === false), "Keyboard polls nothing in the preview");
        open({ type: "keyboard", layouts: "us,ca" });
        const layoutField = walk(page.contentItem, i => typeof i.typeKey === "function" && i.text === "us,ca", [])[0];
        check(!!layoutField, "Keyboard's plain-text field displays the stored layouts");
        page.loc = { sec: "left", index: 0, widget: { type: "keyboard", layouts: "us,de" } };
        check(layoutField?.text === "us,de", "the same layout field follows an external value change");
        page.loc = { sec: "left", index: 0, widget: { type: "keyboard" } };
        check(layoutField?.text === "", "the same layout field clears on reset");
        open({ type: "media", hideWhenPaused: true, format: "{player}: {title}" });
        p = preview();
        check(p.shown && p.item.opts.hideWhenPaused === true, "Media's preview follows its options (sample player playing)");
        open({ type: "privacy", showMic: false });
        check(preview().item.micUsers.length === 0 && preview().item.camUsers.length > 0, "Privacy can preview only the camera");
        open({ type: "privacy", showCamera: false });
        check(preview().item.micUsers.length > 0 && preview().item.camUsers.length === 0, "Privacy can preview only the microphone");
        open({ type: "headset" });
        const badgeWidth = preview().item.implicitWidth;
        open({ type: "headset", showPercent: false });
        check(preview().item.implicitWidth < badgeWidth, "Headset can display its icon without the battery reading");
        for (const [copyAs, want] of [[undefined, "#1e90ff"], ["HEX", "#1E90FF"], ["rgb", "rgb(30, 144, 255)"],
                                     ["hsl", "hsl(210, 100%, 56%)"]]) {
            open({ type: "colorPicker", copyAs: copyAs });
            check(preview().item.copyText("#1e90ff") === want, "Colour picker formats " + want + " without grabbing the screen");
        }
        open({ type: "clock", show: ["time", "day"], timeIcon: false });
        p = preview();
        check(eq(p.item.parts, ["time", "day"]), "Clock's preview shows its parts in order");
        open({ type: "clock" });
        p = preview();
        check(p.describe("left") === "Left click \u2192 Show the calendar" && p.describe("scroll") === "Scroll \u2192 Nothing",
            "gestures are described from the click hint");
        open({ type: "custom", onClick: "notify-send x" });
        const fields = walk(page.contentItem, i => i.placeholder === "a command" && i.visible, []);
        check(fields.length === 1 && fields[0].text === "notify-send x" && preview().describe("left") === "Left click \u2192 Run notify-send x",
            "Custom's older click command shows as Left click's command (" + fields.map(f => f.text) + ")");
        formatWarningCases();
        diskSteps.start();
    }

    function formatWarningCases() {
        const format = "{rx}[{unknownReading}]";
        open({ type: "network", format });
        const row = shells().find(i => i.spec.key === "format");
        const example = walk(row, i => typeof i.text === "string" && i.text.startsWith("\u2192 "), [])[0];
        const warning = walk(row, i => i.kind === "warn" && i.text.includes("{unknownReading}"), [])[0];
        check(example?.text === "\u2192 " + OptionSpec.exampleFor(row.spec, format) && example.text.endsWith("[]"),
            "the built-in format row example omits the unknown token");
        check(preview().item?.text === Services.SystemStats.netRx + "[]", "the real Network widget omits the unknown token too");
        check(warning?.visible && warning.text.includes("omitted"), "the built-in format warning says the unknown token is omitted");

        const catalog = Services.WidgetCatalog;
        const previous = catalog.userEntries;
        // One discovered manifest, with no permission to load its QML in the preview.
        catalog.userEntries = previous.concat([{
            type: "user:format-test", name: "Format test", path: Services.Paths.configDir + "/widgets/format-test/Widget.qml",
            options: [{ key: "format", label: "Format", type: "format", tokens: [{ token: "rx", sample: "sample" }] }]
        }]);
        open({ type: "user:format-test", format });
        const userRow = shells().find(i => i.spec.key === "format");
        const userWarning = walk(userRow, i => i.kind === "warn" && i.text.includes("{unknownReading}"), [])[0];
        check(userWarning?.visible && !userWarning.text.includes("omitted") && !userWarning.text.includes("shown as written"),
            "a custom format row warns without promising how a user widget renders unknown tokens");
        open({ type: "network" });
        catalog.userEntries = previous;
    }

    property string diskId: ""
    readonly property string diskSeed: `{"bar":{"left":[
        {"id":"legacy","type":"diskUsage","path":"/home","format":"{used}"},
        {"id":"modern","type":"diskUsage","mounts":["/home"],"format":"{used}"},
        {"id":"both","type":"diskUsage","mounts":["/var"],"path":"/home"},
        {"id":"toggled","type":"diskUsage","mounts":["/var"],"path":"/home"},
        {"id":"undone","type":"diskUsage","mounts":["/var"],"path":"/home"},
        {"id":"empty","type":"diskUsage","mounts":[],"path":"/home"},
        {"id":"fallback","type":"diskUsage","path":""},
        {"id":"default","type":"diskUsage"},
        {"id":"other","type":"clock","timeFormat":"HH:mm"},
        {"id":"fixed-glyphs","type":"workspaces","iconSet":"none"}
    ]}}`
    FileView {
        id: diskFile
        path: Services.Paths.settingsPath
        blockWrites: true
        printErrors: false
    }
    function readDiskSettings() {
        diskFile.reload();
        diskFile.waitForJob();
        return diskFile.text();
    }
    function openDisk(id) {
        if (!page) {
            loader.active = true;
            page = loader.item;
        }
        diskId = id;
        page.loc = BarLayout.locate(Services.Settings.sharedBar, ["left"], id);
    }
    function diskRow(key) { return shells().find(s => s.spec.key === key); }
    function checkedDrives() {
        return walk(diskRow("mounts"), i => i.modelData?.value !== undefined && i.checked === true, [])
            .map(i => i.modelData.value);
    }
    Timer {
        id: diskSteps
        interval: 100
        repeat: true
        property int step: 0
        property int ticks: 0
        property var originalBoth

        onTriggered: {
            if (++ticks > 50) {
                stop();
                root.check(false, "Disks fixture did not reach step " + step);
                root.finish();
                return;
            }
            if (step === 0) {
                // Let the initial df finish before replacing its readings with fixture data.
                if (!Services.Settings.ready || !Services.Disks.ready) return;
                console.warn("— legacy Disks in the editor and on disk");
                Services.Disks.mounts = ["/", "/home", "/var"].map(target => ({
                    target, name: target, size: 100, used: 20, avail: 80, percent: 20, fstype: "fixture", source: "fixture"
                }));
                diskFile.setText(root.diskSeed);
                Services.Settings.internal.fileView.reload();
            } else if (step === 1) {
                if (!Services.Settings.barLeft.some(w => w.id === "legacy")) return;
                root.patches = [];
                for (const [id, want] of [["legacy", ["/home"]], ["modern", ["/home"]], ["both", ["/var"]],
                                          ["empty", []], ["fallback", ["/"]], ["default", ["/"]]]) {
                    root.openDisk(id);
                    root.check(root.eq(root.checkedDrives(), want), id + " Disks checks " + JSON.stringify(want));
                }
                root.openDisk("legacy");
            } else if (step === 2) {
                root.diskHeader().back();
                ticks = 0;
            } else if (step === 3) {
                if (ticks < 8) return;  // Wait past Settings' save debounce after closing.
                root.check(root.readDiskSettings() === root.diskSeed && root.patches.length === 0,
                           "opening and closing Disks leaves the settled settings bytes unchanged");
                for (const id of ["legacy", "modern", "empty"]) {
                    root.openDisk(id);
                    const parts = root.walk(root.diskRow("shown"), i => i.focusedPart !== undefined, [])[0];
                    parts.focusIndex = parts.ordered.findIndex(p => p.key === "showFree");
                    parts.keyActivate();
                }
                root.openDisk("fixed-glyphs");
                root.page.openWorkspaceTab("appearance");
                root.diskHeader().resetAll();
                root.diskRow("color").valueEdited("cyan");
                root.openDisk("toggled");
                root.diskRow("mounts").activateAt(0);
                root.check(root.eq(root.checkedDrives(), ["/", "/var"]) && root.page.widget.path === undefined,
                           "editing Drives keeps the modern choice and removes the stale path");
                // Exercise Reset all and raw Undo on both keys via the header.
                root.openDisk("undone");
                originalBoth = root.page.widget;
                const header = root.diskHeader();
                header.resetAll();
                root.check(root.eq(root.checkedDrives(), ["/"]) && root.page.widget.path === undefined
                           && root.page.widget.mounts === undefined, "Reset all clears both mount keys");
                header.undo();
                root.check(root.eq(root.page.widget, originalBoth) && root.eq(root.checkedDrives(), ["/var"]),
                           "Undo restores both raw mount keys and the modern selection");
                root.openDisk("both");
                const drives = root.diskRow("mounts");
                drives.activateAt(drives.controlStops);
                root.check(root.page.widget.path === undefined && root.page.widget.mounts === undefined
                           && root.eq(root.checkedDrives(), ["/"]), "Drives reset clears both keys and selects only root");
            } else if (step === 4) {
                const text = root.readDiskSettings();
                if (!text || text === root.diskSeed) return;
                const config = JSON.parse(text);
                const saved = config.bar.left;
                const legacy = saved.find(w => w.id === "legacy");
                const modern = saved.find(w => w.id === "modern");
                const empty = saved.find(w => w.id === "empty");
                const both = saved.find(w => w.id === "both");
                const toggled = saved.find(w => w.id === "toggled");
                root.check(legacy.showFree === true && modern.showFree === true && root.eq(legacy.mounts, ["/home"])
                           && root.eq(legacy.mounts, modern.mounts) && !("path" in legacy) && legacy.format === "{used}",
                           "unrelated edit saves the same modern selection for legacy and modern records");
                root.check(empty.showFree === true && root.eq(empty.mounts, []), "an unrelated edit preserves explicit empty mounts");
                root.check(root.eq(toggled.mounts, ["/", "/var"]) && !("path" in toggled), "Drives edit drops the stale key on disk");
                root.check(!("path" in both) && !("mounts" in both), "Drives reset leaves neither raw key on disk");
                root.check(root.eq(saved.find(w => w.id === "undone"), originalBoth), "Undo saves the exact original widget keys and values");
                root.check(saved.find(w => w.id === "other").timeFormat === "HH:mm", "another widget's options are untouched");
                const fixedGlyphs = saved.find(w => w.id === "fixed-glyphs");
                root.check(fixedGlyphs.iconSet === "none" && fixedGlyphs.color === "cyan",
                    "resetting and editing Workspaces saves the new colour without rewriting its unused icon choice");
                // Change the section so Settings reloads it from disk rather than reusing its in-memory array.
                saved.push({ id: "reloaded", type: "clock" });
                diskFile.setText(JSON.stringify(config));
            } else {
                if (!Services.Settings.barLeft.some(w => w.id === "reloaded")) return;
                root.openDisk("legacy");
                root.check(root.eq(root.checkedDrives(), ["/home"]) && !("path" in root.page.widget)
                           && root.diskRow("shown").value.showFree === true, "reloading saved settings retains the migrated selection and edit");
                root.openDisk("fixed-glyphs");
                root.page.openWorkspaceTab("appearance");
                root.check(root.page.widget.iconSet === "none" && root.diskRow("color").value === "cyan"
                           && !root.diskRow("iconSet").visible, "reloading Workspaces retains the colour and still hides the saved icon choice");
                stop();
                root.finish();
            }
            step++;
        }
    }

    function diskHeader() { return walk(page.contentItem, i => i.resetAll !== undefined && i.undo !== undefined, [])[0]; }

    function finish() {
        console.warn(failures === 0 ? "RESULT: all widget-options tests passed"
                                    : "RESULT: " + failures + " widget-options test(s) FAILED");
    }

    Component.onCompleted: {
        // Let the first reading finish, then seed the drive fixture without a later poll racing it.
        Services.Disks.poll.running = false;
        specCases();
        actionCases();
        wheelCases();
        catalogCases();
        Qt.callLater(() => {
            doubleClickCases();
            editorCases();
        });
    }
}
