import QtQuick
import "../../../services" as Services
import "../../../lib/OptionSpec.js" as OptionSpec
import "../.." as Components

/// Control for a `format` option row: a text template with tokens and a live
/// example (WidgetCatalog header; OptionSpec.exampleFor / tokensOf /
/// unknownTokens). Draws the control only; the label comes from the host
/// (OptionRowShell, or SettingsOptionEditor's heading).
///
/// [ presets ▾ ][ value field ], "→ example", the token chips (click one to
/// put it in at the text cursor) and "? All codes" for a table of them.
/// Composite, three stops: the presets (when the row has choices), the
/// field (Enter edits), the chips (h/l between chips, Enter inserts the
/// token and starts editing the field there; ? opens the table).
Column {
    id: root
    width: parent ? parent.width : 0
    spacing: Services.Ui.spaceXs

    /// The normalized row (OptionSpec.normalize).
    property var spec: ({})
    /// The stored string.
    property var value: ""
    /// The widget's own values for the example (its optional `formatValues[key]`).
    property var values: undefined
    /// Built-in templates drop unknown tokens; user widgets control their own rendering.
    property bool omitsUnknownTokens: false
    signal valueEdited(var value)

    readonly property string text: value ?? ""
    readonly property string engine: spec.engine ?? "template"
    readonly property var tokens: OptionSpec.tokensOf(spec)
    readonly property var unknown: OptionSpec.unknownTokens(spec, text)
    readonly property string customLabel: "Custom\u2026"
    /// Dropdown entries: the choices, "" as emptyLabel when allowed, Custom….
    readonly property var presets: {
        const out = (spec.choices ?? []).map(c => typeof c === "object" ? c : ({ value: c, label: c }));
        if (spec.allowEmpty && !out.some(c => c.value === ""))
            out.push({ value: "", label: spec.emptyLabel ?? "Hidden" });
        return out;
    }
    readonly property bool hasPresets: presets.length > 0
    property bool customOpen: false
    readonly property var match: presets.find(c => c.value === text) ?? null
    readonly property string currentLabel: customOpen || !match ? customLabel : match.label
    function tokenText(t) { return engine === "template" ? "{" + t.token + "}" : t.token; }

    function insertToken(t) {
        if (!t)
            return;
        field.insertAtCursor(tokenText(t));
    }

    // Keep the field showing the saved value unless it is being typed in.
    onTextChanged: if (!field.editing) field.text = text
    Component.onCompleted: field.text = text

    // ─── Composite cursor contract: presets · field · chips ───
    property int cursorIndex: -1
    readonly property int firstStop: hasPresets ? 0 : 1
    readonly property int selectableCount: (hasPresets ? 1 : 0) + 1 + (tokens.length > 0 ? 1 : 0)
    /// The part a sub-stop index means: 0 presets, 1 field, 2 chips.
    function partAt(i) { return i < 0 ? -1 : i + firstStop; }
    readonly property int cursorPart: partAt(cursorIndex)
    property int chipIndex: 0
    function activateAt(i) {
        const part = partAt(i);
        if (part === 0) dropdown.keyActivate();
        else if (part === 1) field.keyActivate();
        else if (part === 2) insertToken(tokens[chipIndex]);
    }
    function adjustAt(i, delta) {
        const part = partAt(i);
        if (part === 0) dropdown.keyAdjust(delta);
        else if (part === 2) chipIndex = Math.max(0, Math.min(tokens.length - 1, chipIndex + delta));
    }
    function keyPress(key, text, modifiers) {
        if (cursorPart === 2 && text === "?") {
            tableOpen = !tableOpen;
            return true;
        }
        return false;
    }

    Row {
        width: parent.width
        spacing: Services.Ui.spaceSm

        Components.StyledDropdown {
            id: dropdown
            visible: root.hasPresets
            width: Math.min(Services.Ui.px(200), parent.width * 0.4)
            labelWidth: 0
            cursor: root.cursorPart === 0
            model: root.presets.map(c => c.label).concat([root.customLabel])
            currentValue: root.currentLabel
            onSelected: label => {
                if (label === root.customLabel) {
                    root.customOpen = true;
                    field.keyActivate();
                    return;
                }
                root.customOpen = false;
                const picked = root.presets.find(c => c.label === label);
                if (picked)
                    root.valueEdited(picked.value);
            }
        }

        Components.SettingField {
            id: field
            anchors.verticalCenter: dropdown.visible ? dropdown.verticalCenter : undefined
            width: parent.width - (dropdown.visible ? dropdown.width + parent.spacing : 0)
            cursor: root.cursorPart === 1
            placeholder: root.spec.allowEmpty ? root.spec.emptyLabel ?? "" : ""
            onEdited: typed => { if (typed !== root.text) root.valueEdited(typed); }
        }
    }

    // The live example: → 14:05 (accent, mono). The widget's rich text
    // (its own colours) shows as such.
    Components.StyledText {
        width: parent.width
        visible: text !== ""
        text: {
            const example = OptionSpec.exampleFor(root.spec, root.text, new Date(), root.values);
            return example !== "" ? "\u2192 " + example
                : root.text === "" && root.spec.emptyLabel ? "\u2192 " + root.spec.emptyLabel : "";
        }
        color: Services.Colors.accent
        font.family: Services.Ui.monoFont
        font.pixelSize: Services.Ui.textSmall
        textFormat: root.values !== undefined ? Text.StyledText : Text.PlainText
        elide: Text.ElideRight
    }

    Components.StatusLine {
        width: parent.width
        kind: "warn"
        text: root.unknown.length
            ? root.unknown.map(t => "{" + t + "}").join(" ") + (root.unknown.length > 1 ? " aren't" : " isn't")
              + " listed for this format" + (root.omitsUnknownTokens ? "; omitted from the bar." : ".")
            : ""
    }

    // Token chips: click (or Enter on the chips stop) puts one in.
    Flow {
        width: parent.width
        spacing: Services.Ui.spaceXs
        visible: root.tokens.length > 0

        Repeater {
            model: root.tokens
            Rectangle {
                id: chip
                required property var modelData
                required property int index
                readonly property bool focused: root.cursorPart === 2 && index === root.chipIndex
                width: chipRow.implicitWidth + Services.Ui.spaceSm * 2
                height: chipRow.implicitHeight + Services.Ui.spaceXs * 2
                color: chipArea.containsMouse || focused ? Services.Ui.menuHoverColor : Services.Ui.fieldColor
                border.width: focused ? 2 : 1
                border.color: focused ? Services.Colors.accent : Services.Ui.subtleBorder

                Row {
                    id: chipRow
                    x: Services.Ui.spaceSm
                    y: Services.Ui.spaceXs
                    spacing: Services.Ui.spaceXs
                    Components.StyledText {
                        text: root.tokenText(chip.modelData)
                        color: Services.Colors.foreground
                        font.family: Services.Ui.monoFont
                        font.pixelSize: Services.Ui.textSmall
                        font.bold: true
                    }
                    Components.StyledText {
                        visible: text !== ""
                        text: chip.modelData.sample ?? ""
                        color: Services.Colors.surfaceVariantText
                        font.family: Services.Ui.monoFont
                        font.pixelSize: Services.Ui.textSmall
                    }
                }
                MouseArea {
                    id: chipArea
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        root.chipIndex = chip.index;
                        root.insertToken(chip.modelData);
                    }
                }
            }
        }

        Components.LinkButton {
            text: root.tableOpen ? "Hide codes" : "? All codes"
            onClicked: root.tableOpen = !root.tableOpen
        }
    }

    // token | what it is | example
    property bool tableOpen: false
    Grid {
        visible: root.tableOpen && root.tokens.length > 0
        columns: 3
        columnSpacing: Services.Ui.spaceLg
        rowSpacing: 2

        Repeater {
            model: root.tableOpen ? root.tokens.reduce((cells, t) =>
                cells.concat([{ text: root.tokenText(t), mono: true },
                              { text: t.label || "", mono: false },
                              { text: t.sample ?? "", mono: true }]), []) : []
            Components.StyledText {
                required property var modelData
                text: modelData.text
                color: modelData.mono ? Services.Colors.foreground : Services.Colors.surfaceVariantText
                font.family: modelData.mono ? Services.Ui.monoFont : Services.Ui.uiFont
                font.pixelSize: Services.Ui.textSmall
            }
        }
    }
}
