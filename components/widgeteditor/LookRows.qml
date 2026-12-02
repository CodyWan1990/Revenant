import QtQuick
import "../../services" as Services
import "../../lib/BarStyle.js" as BarStyle
import ".." as Components

/// The four look rows every bar widget shares (Background, Decoration,
/// Colour, Icon) plus "Match the bar again", drawn as option rows
/// (OptionRowShell: changed dot, ↺, Delete to reset). They edit the
/// widget's `surface`, `style`, `color` and `iconSet` keys. The widget
/// options editor's Appearance card ends with them.
Column {
    id: root
    width: parent ? parent.width : 0
    spacing: Services.Ui.rowSpacing

    /// The widget instance being edited (settings.json entry).
    property var widget: null
    /// The bar profile it is on (Settings.barFor), for the bar's style.
    property var profile: ({})
    /// Which rows apply (WidgetCatalog.look(type)); all by default.
    property var flags: ({ surface: true, decoration: true, color: true, icon: true })
    /// A change to save: { surface | style | color | iconSet: value }.
    signal patched(var patch)

    readonly property string defaultDecoration: Services.Settings.defaultStyleFor(widget?.type)
    readonly property bool hasOverrides: rows.some(row => (row.key !== "iconSet" || flags.icon !== false)
        && valueOf(row) !== row.fallback)

    /// Back to the bar's look (what "Match the bar again" and Reset all write).
    function resetPatch() {
        const patch = { surface: "inherit", style: defaultDecoration, color: "auto" };
        if (flags.icon !== false) patch.iconSet = "auto";
        return patch;
    }

    readonly property var surfaceChoices: [
        { value: "inherit", label: "Like the bar", hint: "Follows the style chosen in Bar → Appearance." },
        { value: "pill", label: "Bubble", hint: "On its own rounded bubble." },
        { value: "plain", label: "None", hint: "Just text and icon, with room around it." },
        { value: "polybar", label: "Classic", hint: "Plain text, with an optional underline or box below." }
    ]
    readonly property var decorationChoices: [
        { value: "none", label: "None", hint: "No line or outline." },
        { value: "underline", label: "Underline", hint: "A coloured line under the widget." },
        { value: "box", label: "Box", hint: "A coloured outline around the widget." },
        { value: "pill", label: "Bubble", hint: "A rounded coloured outline." }
    ]
    readonly property var iconChoices: [
        { value: "auto", label: "Default", hint: "Uses the icon style from Appearance → Fonts & icons." },
        { value: "nerd", label: "Nerd Font", hint: "Simple line icon from your font." },
        { value: "material", label: "Material", hint: "Rounded icon that comes with the shell." },
        { value: "emoji", label: "Emoji", hint: "A colourful emoji." },
        { value: "none", label: "None", hint: "No icon, just text." }
    ]

    /// The rows as option specs (the hint of the current choice is the
    /// description, as the Settings choice rows show it).
    readonly property var rows: [
        { key: "surface", label: "Background", type: "choice", fallback: "inherit", choices: surfaceChoices,
          show: flags.surface !== false },
        // Only drawn when the widget ends up polybar-style.
        { key: "style", label: "Decoration", type: "choice", fallback: defaultDecoration, choices: decorationChoices,
          show: flags.decoration !== false
              && BarStyle.effectiveSurface(profile?.widgetStyle, widget?.surface ?? "inherit") === "polybar" },
        { key: "color", label: "Colour", type: "palette", fallback: "auto", show: flags.color !== false,
          description: "A colour from your theme, so it changes with it. \"auto\" picks one that suits the widget." },
        { key: "iconSet", label: "Icon", type: "choice", fallback: "auto", choices: iconChoices,
          show: flags.icon !== false }
    ]
    function valueOf(row) { return widget?.[row.key] ?? row.fallback; }
    function describe(row) {
        const choice = (row.choices ?? []).find(c => c.value === valueOf(row));
        return choice?.hint ?? row.description ?? "";
    }

    Repeater {
        model: root.rows

        OptionRowShell {
            required property var modelData
            visible: modelData.show
            spec: Object.assign({}, modelData, { description: root.describe(modelData) })
            value: root.valueOf(modelData)
            choices: modelData.type === "palette" ? Services.Colors.paletteKeys : modelData.choices
            isDefault: root.valueOf(modelData) === modelData.fallback
            defaultText: (modelData.choices ?? []).find(c => c.value === modelData.fallback)?.label ?? modelData.fallback
            onValueEdited: value => root.patched({ [modelData.key]: value })
            onResetRequested: root.patched({ [modelData.key]: modelData.fallback })
        }
    }

    Components.TextButton {
        text: "Match the bar again"
        visible: root.hasOverrides
        onClicked: root.patched(root.resetPatch())
    }
}
