import QtQuick
import "../../services" as Services
import ".." as Components
import "../widgeteditor/rows" as Rows
import "../../lib/OptionSpec.js" as OptionSpec

/// Spec-driven settings editor for per-widget options (WidgetCatalog options).
/// Laid out like the rest of Settings: the option's label (and its
/// `description`, when the spec has one) above a full-width control. A short
/// list of short choices is a row of buttons; longer lists are a dropdown.
///
/// The widget-editor row types (format, parts, threshold, action) load their
/// controls from components/widgeteditor/rows/. For parts in "keys" mode and
/// threshold, `value` is an object and `valueEdited` sends one back
/// (lib/OptionSpec.js valueOf / patchFor map it to the stored keys).
Item {
    id: root

    property var spec: ({})
    property var value: undefined
    property var choices: spec.choices ?? []
    /// Unused since the labels moved above the controls; kept so older hosts
    /// that set it still load.
    property int labelWidth: 110
    /// Draw the option's label (and description) above the control. The
    /// widget options editor turns it off: its rows draw the label beside.
    property bool showHeading: true
    /// Display context: units (OptionSpec) and built-in template behaviour.
    property var ctx: ({ fahrenheit: Services.Settings.weatherUnits === "imperial" })
    signal valueEdited(var value)

    // ─── keyboard: forward the host's row cursor to whichever editor the
    // Loader built. A section header or a note is not a stop, so it reports
    // none; a `preset` row showing its custom field, and the workspace layout
    // list, are several, and those come from the loaded item itself.
    property int cursorIndex: -1
    readonly property bool navigable: !spec.section && spec.type !== "note"
    /// The loaded editor, duck-typed: each one implements only the parts of
    /// the cursor contract it needs (selectableCount/cursorIndex/activateAt/
    /// adjustAt, or the single-stop cursor/keyActivate/keyAdjust).
    readonly property var loadedEditor: editor.item
    readonly property int selectableCount: {
        if (!navigable || !loadedEditor)
            return 0;
        return loadedEditor.selectableCount !== undefined
            ? loadedEditor.selectableCount : 1;
    }

    onCursorIndexChanged: paintCursor()
    function paintCursor() {
        const item = root.loadedEditor;
        if (!item)
            return;
        if (item.selectableCount !== undefined)
            item.cursorIndex = cursorIndex;
        else if (item.cursor !== undefined)
            item.cursor = cursorIndex === 0;
    }

    function activateAt(i) {
        const item = root.loadedEditor;
        if (!item)
            return;
        if (item.activateAt !== undefined)
            item.activateAt(i);
        else if (item.keyActivate !== undefined)
            item.keyActivate();
    }

    function adjustAt(i, delta) {
        const item = root.loadedEditor;
        if (!item)
            return;
        if (item.adjustAt !== undefined)
            item.adjustAt(i, delta);
        else if (item.keyAdjust !== undefined)
            item.keyAdjust(delta);
    }

    /// Other keys for the stop under the cursor (KeyNavCursor keyPress):
    /// the loaded editor's, when it takes any. true = handled.
    function keyPress(key, text, modifiers) {
        const item = root.loadedEditor;
        return !!item && item.keyPress !== undefined && item.keyPress(key, text, modifiers) === true;
    }

    readonly property Item editorItem: editor.item as Item
    implicitHeight: editorItem
        ? (editorItem.implicitHeight > 0 ? editorItem.implicitHeight : editorItem.height)
        : 0
    height: implicitHeight

    function choiceLabel(choice) {
        return typeof choice === "object" ? choice.label : choice;
    }
    function choiceValue(choice) {
        return typeof choice === "object" ? choice.value : choice;
    }
    function labelForValue(current) {
        for (const choice of choices)
            if (choiceValue(choice) === current)
                return choiceLabel(choice);
        return current ?? "";
    }
    /// Up to four choices whose labels fit side by side read better as
    /// buttons than as a dropdown you have to open.
    readonly property bool useSegments: {
        if (choices.length < 2 || choices.length > 4 || spec.type === "palette" || spec.filterable)
            return false;
        const labels = choices.map(choice => String(choiceLabel(choice)));
        return labels.every(label => label.length <= 18) && labels.join("").length <= 48;
    }

    function valueForLabel(label) {
        for (const choice of choices)
            if (choiceLabel(choice) === label)
                return choiceValue(choice);
        return label;
    }

    Loader {
        id: editor
        width: parent.width
        height: root.height
        // A rebuilt editor starts with no cursor; re-apply whatever the host
        // had set, or the highlight vanishes when a row changes shape.
        onLoaded: root.paintCursor()
        sourceComponent: {
            if (root.spec.section) return sectionEditor;
            switch (root.spec.type) {
            case "bool": return boolEditor;
            case "int":
            case "float": return (root.spec.presets ?? []).length > 0 ? numberPresetEditor : sliderEditor;
            case "enum":
            case "choice":
            case "palette": return root.useSegments ? segmentEditor : dropdownEditor;
            case "preset": return root.useSegments && root.spec.allowCustom === false ? segmentEditor : presetEditor;
            case "multi": return multiEditor;
            case "note": return noteEditor;
            case "format": return formatEditor;
            case "parts": return partsEditor;
            case "threshold": return thresholdEditor;
            case "action": return actionEditor;
            default: return textEditor;
            }
        }
    }

    /// The option's name, plus its description when the spec has one. Takes
    /// the accent while the keyboard cursor is on the row, like other labels.
    component Heading: Column {
        property bool cursor: false
        width: parent?.width ?? 0
        spacing: 2
        visible: root.showHeading

        Components.StyledText {
            width: parent.width
            text: root.spec.label ?? ""
            color: parent.cursor ? Services.Colors.accent : Services.Colors.foreground
            font.pixelSize: Services.Ui.textBodyLarge
            font.bold: true
            wrapMode: Text.WordWrap
        }
        Components.StyledText {
            width: parent.width
            visible: text !== ""
            text: root.spec.description ?? ""
            color: Services.Colors.surfaceVariantText
            font.pixelSize: Services.Ui.textSmall
            wrapMode: Text.WordWrap
        }
    }

    /// A heading over one control, forwarding the single-stop cursor
    /// contract (cursor / keyActivate / keyAdjust) to that control.
    component Stacked: Column {
        id: stacked
        property bool cursor: false
        // `var`: a control is duck-typed (cursor, keyActivate, keyAdjust).
        property var control: null
        width: parent?.width ?? 0
        spacing: 6
        topPadding: 4
        bottomPadding: 4
        onCursorChanged: if (control) control.cursor = cursor
        function keyActivate() { control?.keyActivate(); }
        function keyAdjust(delta) { if (control?.keyAdjust) control.keyAdjust(delta); }

        Heading { cursor: stacked.cursor }
    }

    /// A heading over one control from components/widgeteditor/rows/,
    /// forwarding the cursor contract whichever shape the control has: a
    /// composite (selectableCount/cursorIndex/activateAt/adjustAt) or a
    /// single-stop leaf (cursor/keyActivate/keyAdjust). Always a composite
    /// itself, so the row's stop count can follow the control's.
    component Hosted: Column {
        id: hosted
        // `var`: a control is duck-typed.
        property var control: null
        property int cursorIndex: -1
        readonly property int selectableCount: control?.selectableCount ?? 1
        width: parent?.width ?? 0
        spacing: 6
        topPadding: 4
        bottomPadding: 4
        onCursorIndexChanged: {
            if (!control)
                return;
            if (control.selectableCount !== undefined)
                control.cursorIndex = cursorIndex;
            else
                control.cursor = cursorIndex === 0;
        }
        function activateAt(i) {
            if (control?.activateAt !== undefined) control.activateAt(i);
            else control?.keyActivate?.();
        }
        function adjustAt(i, delta) {
            if (control?.adjustAt !== undefined) control.adjustAt(i, delta);
            else control?.keyAdjust?.(delta);
        }
        function keyPress(key, text, modifiers) {
            return control?.keyPress !== undefined && control.keyPress(key, text, modifiers) === true;
        }

        Heading { cursor: hosted.cursorIndex >= 0 }
    }

    /// The row's number as a slider, shown in its unit: stored / scale, °C
    /// as °F when ctx asks (from / to are written in shown units, so only
    /// the °F part applies). Edits go out as stored values.
    component RowSlider: Components.StyledSlider {
        signal storedEdited(real value)
        readonly property real unit: root.spec.scale ?? 1
        function shown(bound) { return OptionSpec.toShown(root.spec, bound * unit, root.ctx); }
        width: parent?.width ?? 0
        labelWidth: 0
        // "12px", but "35 chars" (OptionSpec.formatNumber's spacing).
        suffix: OptionSpec.formatNumber("", OptionSpec.unitOf(root.spec, root.ctx))
        from: shown(root.spec.from ?? 0)
        to: shown(root.spec.to ?? 100)
        stepSize: root.spec.step ?? 1
        decimals: root.spec.decimals ?? 0
        value: OptionSpec.toShown(root.spec, root.value, root.ctx)
        defaultValue: typeof root.spec.fallback === "number"
            ? OptionSpec.toShown(root.spec, root.spec.fallback, root.ctx) : NaN
        onMoved: movedValue => storedEdited(OptionSpec.toStored(root.spec, root.spec.type === "int"
            ? movedValue : Math.round(movedValue / stepSize) * stepSize, root.ctx))
    }

    Component {
        id: formatEditor
        Hosted {
            control: formatRow
            Rows.FormatRow {
                id: formatRow
                spec: root.spec
                value: root.value
                omitsUnknownTokens: root.ctx.omitsUnknownTokens === true
                onValueEdited: value => root.valueEdited(value)
            }
        }
    }

    Component {
        id: partsEditor
        Hosted {
            control: partsRow
            Rows.PartsRow {
                id: partsRow
                spec: root.spec
                value: root.value
                onValueEdited: value => root.valueEdited(value)
            }
        }
    }

    Component {
        id: thresholdEditor
        Hosted {
            control: thresholdRow
            Rows.ThresholdRow {
                id: thresholdRow
                ctx: root.ctx
                spec: root.spec
                value: root.value
                onValueEdited: value => root.valueEdited(value)
            }
        }
    }

    Component {
        id: actionEditor
        Hosted {
            control: actionRow
            Rows.ActionRow {
                id: actionRow
                spec: root.spec
                value: root.value
                onValueEdited: value => root.valueEdited(value)
            }
        }
    }

    Component {
        id: sectionEditor
        Item {
            width: parent.width
            implicitHeight: 40

            SectionHeader {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                text: root.spec.section
            }
        }
    }

    // A checklist: `choices` are { value, label, description? }; the value is
    // the array of checked values, kept in the choices' order. One keyboard
    // stop per choice.
    Component {
        id: multiEditor
        Column {
            id: multi
            width: parent.width
            spacing: 2
            topPadding: 4
            bottomPadding: 4
            property int cursorIndex: -1
            readonly property int selectableCount: root.choices.length
            // Array.from: a saved list can arrive list-like rather than a JS array.
            readonly property var checkedValues: root.value?.length !== undefined ? Array.from(root.value) : []

            function setChecked(value, on) {
                const wanted = new Set(checkedValues);
                if (on) wanted.add(value); else wanted.delete(value);
                root.valueEdited(root.choices.map(choice => choice.value).filter(v => wanted.has(v)));
            }
            function activateAt(i) {
                const choice = root.choices[i];
                if (choice) setChecked(choice.value, !checkedValues.includes(choice.value));
            }
            function adjustAt(i, delta) {
                const choice = root.choices[i];
                if (choice) setChecked(choice.value, delta > 0);
            }

            Heading { cursor: multi.cursorIndex >= 0 }
            Components.StyledText {
                width: parent.width
                visible: root.choices.length === 0
                text: root.spec.emptyText ?? "Nothing to choose from."
                color: Services.Colors.surfaceVariantText
                font.pixelSize: Services.Ui.textSmall
            }
            Repeater {
                model: root.choices
                Components.SettingsToggle {
                    required property var modelData
                    required property int index
                    width: multi.width
                    label: modelData.label
                    description: modelData.description ?? ""
                    checked: multi.checkedValues.includes(modelData.value)
                    cursor: index === multi.cursorIndex
                    onToggled: value => multi.setChecked(modelData.value, value)
                }
            }
        }
    }

    Component {
        id: boolEditor
        // The same switch as the rest of Settings (was an On | Off segment).
        // Without the heading: just the switch, at the start of the row
        // (the host draws the label). A leaf stop either way.
        Item {
            id: boolBox
            property bool cursor: false
            implicitHeight: toggle.implicitHeight
            function keyActivate() { toggle.keyActivate(); }
            function keyAdjust(delta) { toggle.keyAdjust(delta); }
            Components.SettingsToggle {
                id: toggle
                width: root.showHeading ? parent.width : 58
                label: root.showHeading ? root.spec.label : ""
                description: root.showHeading ? root.spec.description ?? "" : ""
                cursor: boolBox.cursor
                checked: !!root.value
                onToggled: value => root.valueEdited(value)
            }
        }
    }

    Component {
        id: sliderEditor
        Stacked {
            control: slider
            RowSlider {
                id: slider
                onStoredEdited: value => root.valueEdited(value)
            }
        }
    }

    // An int/float row with `presets` ([{ value, label }], values as stored,
    // like `fallback`): one segment per preset plus Custom…, which reveals
    // the row's slider (PresetChoice's shape, with the editor's cursor
    // contract). A value that isn't a preset opens in Custom. Two stops
    // while the slider shows.
    Component {
        id: numberPresetEditor
        Column {
            id: presets
            readonly property var list: root.spec.presets ?? []
            readonly property bool isPreset: list.some(p => p.value === root.value)
            // Keep Custom open through the slider's own edits, but not a
            // reset or other value change from the host.
            property var customValue: undefined
            readonly property bool custom: customValue !== undefined || !isPreset
            Connections {
                target: root
                function onValueChanged() {
                    if (root.value !== presets.customValue) presets.customValue = undefined;
                }
            }
            width: parent.width
            spacing: 6
            topPadding: 4
            bottomPadding: 4

            property int cursorIndex: -1
            readonly property int selectableCount: custom ? 2 : 1
            onCursorIndexChanged: {
                segments.cursor = cursorIndex === 0;
                slider.cursor = cursorIndex === 1;
            }
            function activateAt(i) {
                if (i === 0) segments.keyActivate();
            }
            function adjustAt(i, delta) {
                if (i === 0) segments.keyAdjust(delta);
                else slider.keyAdjust(delta);
            }

            Heading { cursor: presets.cursorIndex >= 0 }

            Components.SegmentedControl {
                id: segments
                width: parent.width
                labelWidth: 0
                // Segment values are strings; "custom" is the sentinel.
                model: presets.list.map(p => ({ value: String(p.value), label: p.label }))
                    .concat([{ value: "custom", label: "Custom\u2026" }])
                valueRole: "value"; textRole: "label"
                currentValue: presets.custom ? "custom" : String(root.value)
                // Custom only opens the slider; the value changes when it moves.
                onSelected: value => {
                    presets.customValue = value === "custom" ? root.value : undefined;
                    if (value !== "custom")
                        root.valueEdited(Number(value));
                }
            }

            RowSlider {
                id: slider
                visible: presets.custom
                onStoredEdited: value => {
                    presets.customValue = value;
                    root.valueEdited(value);
                }
            }
        }
    }

    Component {
        id: segmentEditor
        Stacked {
            control: segments
            Components.SegmentedControl {
                id: segments
                width: parent.width
                model: root.choices.map(choice => ({ value: root.choiceValue(choice), label: root.choiceLabel(choice) }))
                valueRole: "value"; textRole: "label"
                currentValue: root.value ?? ""
                onSelected: value => root.valueEdited(value)
            }
        }
    }

    Component {
        id: dropdownEditor
        Stacked {
            control: dropdown
            Components.StyledDropdown {
                id: dropdown
                width: parent.width
                labelWidth: 0
                filterable: root.spec.filterable === true
                paletteSwatches: root.spec.type === "palette"
                model: root.choices.map(choice => root.choiceLabel(choice))
                currentValue: root.labelForValue(root.value)
                onSelected: label => root.valueEdited(root.valueForLabel(label))
            }
        }
    }

    Component {
        id: presetEditor
        Column {
            id: preset
            readonly property bool allowCustom: root.spec.allowCustom !== false
            readonly property bool hasMatch: root.choices.some(
                choice => root.choiceValue(choice) === root.value)
            property bool customOpen: allowCustom && !hasMatch
            width: parent.width
            spacing: 6
            topPadding: 4
            bottomPadding: 4

            // Two stops once the custom field is showing: the preset dropdown,
            // then the free-text value it revealed.
            property int cursorIndex: -1
            readonly property int selectableCount: customOpen ? 2 : 1
            onCursorIndexChanged: {
                dropdown.cursor = cursorIndex === 0;
                customField.cursor = cursorIndex === 1;
            }
            function activateAt(i) {
                if (i === 0) dropdown.keyActivate();
                else customField.keyActivate();
            }
            function adjustAt(i, delta) {
                if (i === 0) dropdown.keyAdjust(delta);
            }

            Heading { cursor: preset.cursorIndex >= 0 }

            Components.StyledDropdown {
                id: dropdown
                width: parent.width
                labelWidth: 0
                model: root.choices.map(choice => root.choiceLabel(choice))
                    .concat(preset.allowCustom ? ["Custom…"] : [])
                currentValue: preset.customOpen ? "Custom…" : root.labelForValue(root.value)
                onSelected: label => {
                    if (label === "Custom…") {
                        preset.customOpen = true;
                        return;
                    }
                    preset.customOpen = false;
                    root.valueEdited(root.valueForLabel(label));
                }
            }

            Components.SettingField {
                id: customField
                readonly property string savedText: String(root.value ?? "")
                width: parent.width
                visible: preset.customOpen
                onSavedTextChanged: if (!editing) text = savedText
                Component.onCompleted: text = savedText
                onEdited: value => root.valueEdited(value)
            }

            Components.StyledText {
                width: parent.width
                visible: preset.customOpen && !!root.spec.hint
                text: "You can use: " + (root.spec.hint ?? "")
                color: Services.Colors.surfaceVariantText
                font.pixelSize: Services.Ui.textSmall
                wrapMode: Text.WordWrap
            }
        }
    }

    Component {
        id: textEditor
        Stacked {
            control: field
            Components.SettingField {
                id: field
                // The saved value as text; followed while the field isn't
                // being typed in (the value may arrive after the field is
                // built, and a reset changes it under the field).
                readonly property string savedText: root.spec.type === "csv"
                    ? Array.from(root.value || []).join(", ") : String(root.value ?? "")
                width: parent.width
                onSavedTextChanged: if (!editing) text = savedText
                Component.onCompleted: text = savedText
                onEdited: value => root.valueEdited(root.spec.type === "csv"
                    ? value.split(",").map(part => part.trim()).filter(part => part.length > 0)
                    : value)
            }
        }
    }

    Component {
        id: noteEditor
        Components.StyledText {
            width: parent.width
            topPadding: 2
            bottomPadding: 2
            text: root.spec.text ?? ""
            color: Services.Colors.surfaceVariantText
            font.pixelSize: Services.Ui.textSmall
            wrapMode: Text.WordWrap
        }
    }
}
