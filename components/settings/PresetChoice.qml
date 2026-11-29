import QtQuick
import "../../services" as Services
import ".." as Components

/// An OptionRow for a number with a few usual values (durations above all):
/// one segment per preset plus "Custom…", which reveals a slider for any
/// other value. A value that isn't a preset opens in Custom.
///
///   choices   [{ value: real, label: string, hint?: string }], in order;
///             e.g. timeouts in minutes: Never 0, 1, 5, 10, 15, 30, 60
///   value     the current number (bind it to the setting)
///   from/to/stepSize/suffix   the custom slider's range and unit
///   decimals                  digits the slider's value shows (0.5 steps: 1)
///   customLabel               the extra segment's caption
///   selected(real value)      a preset was picked or the slider moved
///
/// Keyboard: no stop of its own. The SegmentedControl and (while shown) the
/// StyledSlider inside are KeyNavCursor leaves, so the cursor walks into
/// both; KeyNavCursor.refresh() picks the slider up when it appears.
OptionRow {
    id: row

    property var choices: []
    property real value: 0
    property real from: 0
    property real to: 100
    property real stepSize: 1
    property string suffix: ""
    property int decimals: 0
    property string customLabel: "Custom…"
    signal selected(real value)

    /// The custom slider is showing: the value isn't a preset, or Custom was
    /// picked and nothing else since.
    readonly property bool custom: priv.customPicked || !row.isPreset(row.value)

    function isPreset(v) {
        return (row.choices ?? []).some(choice => choice.value === v);
    }

    hint: row.custom ? "" : ((row.choices ?? []).find(choice => choice.value === row.value)?.hint ?? "")

    QtObject {
        id: priv
        /// Set when "Custom…" is picked, cleared when a preset is; keeps the
        /// slider open while it passes over a preset value.
        property bool customPicked: false
    }

    Column {
        width: parent.width
        spacing: Services.Ui.spaceSm

        Components.SegmentedControl {
            id: segments
            width: parent.width
            // Segment values are strings; "custom" is the sentinel.
            model: (row.choices ?? []).map(choice => ({ value: String(choice.value), label: choice.label }))
                .concat([{ value: "custom", label: row.customLabel }])
            valueRole: "value"; textRole: "label"
            currentValue: row.custom ? "custom" : String(row.value)
            // Custom only opens the slider; the value changes when it moves.
            onSelected: v => {
                priv.customPicked = v === "custom";
                if (!priv.customPicked)
                    row.selected(Number(v));
            }
        }

        Components.StyledSlider {
            visible: row.custom
            labelWidth: 0
            from: row.from; to: row.to; stepSize: row.stepSize
            suffix: row.suffix
            decimals: row.decimals
            value: row.value
            onMoved: v => row.selected(v)
        }
    }
}
