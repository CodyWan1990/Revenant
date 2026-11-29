import QtQuick
import "../../services" as Services
import ".." as Components

/// An OptionRow holding one StyledSlider. `valueText` replaces the number
/// shown at the end when set (e.g. "Never" for 0).
OptionRow {
    id: row

    property real from: 0
    property real to: 100
    property real stepSize: 1
    property real value: 0
    property string suffix: ""
    property string valueText: ""
    /// The setting's default, marked on the track (StyledSlider.defaultValue).
    property real defaultValue: NaN
    /// One line: title | slider | value, for short self-explaining sliders
    /// (sizes, gaps). Off = the stacked OptionRow anatomy (title, description,
    /// slider, hint).
    property bool compact: false
    signal moved(real value)

    showHeading: !compact

    Components.StyledSlider {
        id: slider
        label: row.compact ? row.title : ""
        labelWidth: row.compact ? Services.Ui.labelWidth : 0
        from: row.from; to: row.to; stepSize: row.stepSize
        suffix: row.suffix
        value: row.value
        defaultValue: row.defaultValue
        displayValue: row.valueText !== "" ? row.valueText : Math.round(row.value) + row.suffix
        onMoved: value => row.moved(value)
    }
}
