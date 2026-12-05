import QtQuick
import "../../services" as Services
import "../../lib/OptionSpec.js" as OptionSpec
import "../../lib/Thresholds.js" as Thresholds
import "../../lib/LegacyOptions.js" as LegacyOptions
import "../settings" as SettingsUi
import ".." as Components

/// The widget options editor (Settings → Bar → Widgets → a widget's
/// Options): header and preview pinned at the top, then one Card per option
/// group (Main, Appearance + the shared look rows, Click & scroll, Advanced
/// collapsed). Rows come from WidgetCatalog.rows(type) (lib/OptionSpec.js);
/// a catalog list that sets no groups is one Main card in its own order.
/// Workspaces shows its cards under tabs below the pinned preview.
///
/// It saves nothing itself: edits go out as `widgetPatched(patch)` (keys →
/// values; undefined = back to the fallback) or, for spacers/separators,
/// `spacerOptionEdited(key, value, applyToAll)`; BarWidgetsPage applies them.
/// Esc: closeDetail() disarms Reset all… first, then reports false so the
/// page goes back.
SettingsUi.SettingsPage {
    id: root
    horizontalPadding: 24
    // The pinned header carries the top padding, so it keeps it while pinned.
    verticalPadding: 0
    contentSpacing: 14

    /// BarLayout.locate() of the edited widget: { sec, index, widget }.
    property var loc: null
    /// The edited bar: its output ("" = shared bar) and how the page names
    /// the widget and the part.
    property string layoutTarget: ""
    property string title: ""
    property string sectionLabel: ""

    signal backRequested()
    signal widgetPatched(var patch)
    signal spacerOptionEdited(string key, var value, bool applyToAll)

    readonly property var widget: loc?.widget ?? null
    readonly property string optionType: widget?.type === "spacer" ? "separator" : widget?.type ?? ""
    readonly property bool workspacesOptions: optionType === "workspaces"
    property string workspaceTab: "main"
    onOptionTypeChanged: workspaceTab = "main"
    /// The widget as its current keys say it (an old key it still reads,
    /// like a migrated CPU widget's `format`, shown on the row that took
    /// it over); rows read their values from this.
    readonly property var options: LegacyOptions.view(optionType, widget)
    readonly property var profile: Services.Settings.barFor(layoutTarget)
    /// Display context for rows: units and built-in template behaviour.
    readonly property var ctx: ({ fahrenheit: Services.Settings.weatherUnits === "imperial",
        omitsUnknownTokens: !Services.WidgetCatalog.isUser(optionType) })

    // ─── separator / spacer specifics ───
    property bool applyToAllSpacers: false
    readonly property bool isSeparator: optionType === "separator"
    /// "No symbol" as the separator draws it: switched off, or no symbol set.
    readonly property bool glyphHidden: widget?.hideGlyph === true || !(widget?.glyph ?? "").trim()
    /// The same for a separator left at its defaults (the catalog's empty
    /// symbol means none), so an empty symbol doesn't read as a change.
    readonly property bool defaultGlyphHidden: {
        const glyph = rows.find(r => r.key === "glyph");
        const hide = rows.find(r => r.key === "hideGlyph");
        return hide?.fallback === true || !String(glyph?.fallback ?? "").trim();
    }
    /// A spacer's width defaults to 50, a separator's to 12 (Settings).
    readonly property int defaultSeparatorWidth: Services.Settings.separatorWidth({ type: widget?.type ?? "separator" })

    readonly property var rows: Services.WidgetCatalog.rows(optionType)
    readonly property var lookFlags: Services.WidgetCatalog.look(optionType)
    /// Cards to draw: the groups that have rows, plus Appearance always (the
    /// look rows) and Click & scroll when the type has a click hint.
    readonly property var cards: {
        const found = OptionSpec.groups(rows);
        const out = [];
        for (const g of OptionSpec.GROUPS) {
            // An empty spacer has nothing to colour or size.
            if (g.id === "appearance" && isSeparator && glyphHidden) continue;
            const hit = found.find(f => f.id === g.id);
            if (hit && workspacesOptions && g.id === "appearance") {
                out.push({ id: "appearance", title: "Button layout", rows: hit.rows.filter(row => row.type !== "palette") },
                         { id: "colours", title: "", rows: hit.rows.filter(row => row.type === "palette") },
                         { id: "widgetStyle", title: "Widget style", rows: [] });
            } else if (hit && workspacesOptions)
                out.push({ id: hit.id, title: hit.id === "advanced" ? "State markers" : "", rows: hit.rows });
            else if (hit)
                out.push(hit);
            else if (g.id === "appearance" && Object.values(lookFlags).some(on => on))
                out.push({ id: g.id, title: g.title, rows: [] });
            else if (g.id === "actions" && Services.WidgetCatalog.clickHint(optionType))
                out.push({ id: g.id, title: g.title, rows: [] });
        }
        return out;
    }
    readonly property var visibleCards: {
        if (!workspacesOptions)
            return cards;
        const companion = workspaceTab === "main" ? "advanced" : workspaceTab === "appearance" ? "widgetStyle" : "";
        return cards.filter(card => card.id === workspaceTab || card.id === companion);
    }

    function openWorkspaceTab(id) {
        if (workspaceTab === id)
            return;
        workspaceTab = id;
        cancelFlick();
        contentY = 0;
        Qt.callLater(() => {
            const inPage = cursorIndex >= 0;
            refreshStops();
            if (inPage && workspacesOptions)
                setCursor(nav.stops.findIndex(stop => stop.item === workspaceTabs));
        });
    }

    // ─── what OptionGroupCard asks of its host ───
    function keyValue(key) {
        if (isSeparator && key === "width")
            return Services.Settings.separatorWidth(widget);
        if (isSeparator && key === "hideGlyph")
            return glyphHidden;
        return OptionSpec.valueOfKey(rows, options, key);
    }
    function rowVisible(row) {
        // A separator without a symbol shows only its width and the switch.
        if (isSeparator && glyphHidden && row.key !== "width" && row.key !== "hideGlyph")
            return false;
        return OptionSpec.visible(row, key => keyValue(key));
    }
    function rowValue(row) {
        return OptionSpec.keysOf(row).length === 1 && !OptionSpec.isMultiKey(row)
            ? keyValue(row.key) : OptionSpec.valueOf(options, row);
    }
    function rowChoices(row) {
        return row.type === "palette" ? Services.Colors.paletteKeys
            : row.choicesFrom === "mounts" ? Services.Disks.choices
            // The row's own choices first (Temperature's "None"), then each sensor.
            : row.choicesFrom === "sensors" ? (row.choices ?? []).concat(Services.Temps.choices)
            : (row.choices ?? []);
    }
    function rowIsDefault(row) {
        if (isSeparator && row.key === "hideGlyph")
            return glyphHidden === defaultGlyphHidden;
        if (isSeparator && row.key === "width")
            return keyValue("width") === defaultSeparatorWidth;
        return OptionSpec.isDefaultValue(row, rowValue(row));
    }
    function rowDefaultText(row) {
        if (isSeparator && row.key === "hideGlyph")
            return defaultGlyphHidden ? "On" : "Off";
        if (isSeparator && row.key === "width")
            return OptionSpec.formatNumber(defaultSeparatorWidth, OptionSpec.unitOf(row, ctx));
        return OptionSpec.describeDefault(row, ctx);
    }
    function rowProblem(row) {
        if (row.type === "threshold" && !Thresholds.isOrdered(rowValue(row), row.direction))
            return "These levels are out of order; moving one puts them back in order.";
        return "";
    }
    function editRow(row, value) {
        if (isSeparator)
            spacerOptionEdited(row.key, value, applyToAllSpacers);
        else
            applyPatch(OptionSpec.patchFor(row, value));
    }
    /// The patch that puts a row back. A separator's "No symbol" goes back
    /// to no symbol: the switch and the symbol both fall back.
    function rowResetPatch(row) {
        const patch = OptionSpec.resetPatch(row);
        if (isSeparator && row.key === "hideGlyph" && row.resettable !== false)
            patch.glyph = undefined;
        return patch;
    }
    function resetRow(row, fromKey) {
        const stop = nav.stops[cursorIndex];
        applyPatch(rowResetPatch(row));
        // ↺ goes away with the change: keep the cursor on that row.
        if (fromKey && stop && stop.sub > 0 && stop.sub >= stop.item.controlStops)
            Qt.callLater(() => {
                refreshStops();
                const back = nav.stops.findIndex(s => s.item === stop.item && s.sub === stop.sub - 1);
                if (back >= 0)
                    setCursor(back);
            });
    }
    /// Save a patch of several keys (a separator's go one by one, so "every
    /// divider at once" reaches them all). An old key the widget still reads
    /// moves to its current one with the first edit (LegacyOptions.upgrade).
    function applyPatch(patch) {
        if (Object.keys(patch).length === 0)
            return;
        if (isSeparator && applyToAllSpacers) {
            for (const key in patch)
                spacerOptionEdited(key, patch[key], true);
        } else {
            widgetPatched(LegacyOptions.upgrade(optionType, widget, patch));
        }
    }

    // ─── Reset all… and its undo ───
    readonly property bool lookChanged: (widget?.surface ?? "inherit") !== "inherit"
        || (widget?.style ?? Services.Settings.defaultStyleFor(widget?.type)) !== Services.Settings.defaultStyleFor(widget?.type)
        || (widget?.color ?? "auto") !== "auto"
        || (lookFlags.icon && (widget?.iconSet ?? "auto") !== "auto")
    /// Something that shows differs from its default (a row hidden by its
    /// condition, like a separator's unused symbol, doesn't count).
    readonly property bool anyChanged: lookChanged
        || rows.some(row => row.resettable !== false && rowVisible(row) && !rowIsDefault(row))
    /// The widget's keys before the last Reset all (undefined = nothing to undo).
    property var undoSnapshot: undefined

    /// Reset all and Undo touch only this widget, even with "every divider
    /// at once" on: the snapshot is this widget's, and the confirm names it.
    function resetAll() {
        const patch = {};
        for (const row of rows)
            Object.assign(patch, rowResetPatch(row));
        Object.assign(patch, {
            surface: "inherit", style: Services.Settings.defaultStyleFor(widget?.type), color: "auto"
        });
        if (lookFlags.icon) patch.iconSet = "auto";
        const full = LegacyOptions.upgrade(optionType, widget, patch);
        const before = {};
        for (const key in full)
            before[key] = widget?.[key];
        undoSnapshot = before;
        widgetPatched(full);
    }
    /// Back to before the reset, as stored (old keys included).
    function undoReset() {
        if (undoSnapshot === undefined)
            return;
        widgetPatched(undoSnapshot);
        undoSnapshot = undefined;
    }
    onLocChanged: if (!loc) undoSnapshot = undefined
    // ↺ stops come and go with changes that may not change any height.
    onWidgetChanged: Qt.callLater(refreshStops)

    function closeDetail() { return header.disarm(); }

    // The rows a pinned header covers are scrolled out from under it.
    Binding {
        target: root.nav
        property: "topInset"
        value: pinned.height
    }

    // Header and preview, pinned: moved down with the scroll so they stay
    // at the top while the cards scroll under them. Still in the column, so
    // Back and Reset all are the first cursor stops.
    Item {
        id: pinSlot
        width: root.width
        height: pinned.height
        z: 2

        Rectangle {
            id: pinned
            width: parent.width
            height: pinColumn.y + pinColumn.implicitHeight + Services.Ui.spaceMd
            y: Math.max(0, root.contentY - pinSlot.y)
            color: Services.Colors.background

            Column {
                id: pinColumn
                x: root.horizontalPadding
                y: Services.Ui.spaceLg
                width: root.rowWidth
                spacing: Services.Ui.spaceMd

                EditorHeader {
                    id: header
                    width: parent.width
                    type: root.optionType
                    title: root.title
                    iconSet: root.widget?.iconSet ?? "auto"
                    accent: Services.Colors.byKey(root.widget?.color, Services.Colors.accent)
                    meta: root.loc ? (root.layoutTarget ? "Bar on " + root.layoutTarget : "The bar")
                        + "  \u00b7  " + root.sectionLabel + " part"
                        + "  \u00b7  position " + (root.loc.index + 1) : ""
                    canReset: root.anyChanged
                    canUndo: root.undoSnapshot !== undefined
                    onBack: root.backRequested()
                    onResetAll: root.resetAll()
                    onUndo: root.undoReset()
                }

                WidgetPreview {
                    width: parent.width
                    widget: root.widget
                    outputName: root.layoutTarget
                }

                SettingsUi.PageTabs {
                    id: workspaceTabs
                    width: parent.width
                    visible: root.workspacesOptions
                    sections: [
                        { id: "main", title: "Labels", icon: "\uf031" },
                        { id: "appearance", title: "Buttons", icon: "\uf085" },
                        { id: "colours", title: "Colours", icon: "\uf1fc" },
                        { id: "actions", title: "Mouse", icon: "\uf245" }
                    ]
                    current: root.workspaceTab
                    onSelected: id => root.openWorkspaceTab(id)
                }
            }
        }
    }

    Repeater {
        model: root.visibleCards

        delegate: OptionGroupCard {
            required property var modelData
            x: root.horizontalPadding
            width: root.rowWidth
            group: modelData
            host: root
            type: root.optionType
            rowColumns: root.workspacesOptions && (modelData.id === "appearance" || modelData.id === "colours")
                && width >= Services.Ui.px(840) ? 2 : 1
            // The click hint only stands in for action rows the type lacks.
            leading: modelData.id === "main" && root.isSeparator ? scopeToggle
                : modelData.id === "actions" && Services.WidgetCatalog.actionsFor(root.optionType).length === 0
                    ? clickHintLine : null
            trailing: modelData.id === (root.workspacesOptions ? "widgetStyle" : "appearance") ? lookRows : null
        }
    }

    Component {
        id: scopeToggle
        Components.SettingsToggle {
            label: "Change every divider at once"
            description: "Changes here apply to every spacer and divider on this bar."
            checked: root.applyToAllSpacers
            onToggled: value => {
                root.applyToAllSpacers = value;
                if (value && root.glyphHidden)
                    root.spacerOptionEdited("hideGlyph", true, true);
            }
        }
    }

    Component {
        id: clickHintLine
        Components.Prose {
            text: Services.WidgetCatalog.clickHint(root.optionType)
        }
    }

    Component {
        id: lookRows
        LookRows {
            widget: root.widget
            profile: root.profile
            flags: root.lookFlags
            onPatched: patch => root.applyPatch(patch)
        }
    }
}
