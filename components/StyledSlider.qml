import QtQuick
import QtQuick.Layouts
import "../services" as Services

/// Reusable labeled slider: label | track | value. The track stops at
/// maxTrackWidth and the value column has a fixed width, so sliders on a
/// page line up and a wide window leaves the spare room empty on the right.
Item {
    id: root
    width: parent ? parent.width : 300
    height: Math.max(48, labelText.implicitHeight + Services.Ui.spaceMd)

    property string label: ""
    property string suffix: ""
    property real from: 0
    property real to: 100
    property real value: 0
    property real stepSize: 1
    property int decimals: 0
    /// Width of the label column; widen it for long setting names.
    property int labelWidth: Services.Ui.labelWidth
    readonly property int fittedLabelWidth: Services.Ui.fitLabel(width, labelWidth)
    /// Set by a host whose keyboard cursor is on this row.
    property bool cursor: false
    /// The setting's default, marked with a tick on the track; NaN = no tick.
    property real defaultValue: NaN
    /// Widest the track gets (Ui.sliderMaxWidth); the row's spare width
    /// stays empty on the right.
    property int maxTrackWidth: Services.Ui.sliderMaxWidth
    /// Fixed width of the value column, so tracks line up row to row.
    property int valueWidth: Services.Ui.sliderValueWidth

    signal moved(real value)

    opacity: Services.Ui.enabledOpacity(root)

    /// Keyboard surface (see SettingsPage). A slider has nothing to open, so
    /// Enter does nothing and the arrows do the work.
    function keyActivate() {}

    function keyAdjust(delta) {
        if (!enabled)
            return;
        const step = stepSize > 0 ? stepSize : (to - from) / 100;
        moved(Math.max(from, Math.min(to, value + delta * step)));
    }

    function fraction(v) { return Math.max(0, Math.min(1, (v - from) / (to - from))); }

    property real normalizedValue: fraction(value)
    property string displayValue: decimals > 0
        ? value.toFixed(decimals) + suffix
        : Math.round(value) + suffix

    RowLayout {
        id: layout
        anchors.fill: parent
        anchors.leftMargin: 4
        anchors.rightMargin: 4
        spacing: 12

        StyledText {
            id: labelText
            text: root.label
            color: root.cursor ? Services.Colors.accent : Services.Colors.foreground
            font.family: Services.Ui.uiFont
            font.pixelSize: Services.Ui.textBodyLarge
            font.bold: root.cursor
            elide: Text.ElideRight
            Layout.preferredWidth: root.fittedLabelWidth
            visible: root.label !== ""
        }

        // Width is worked out rather than left to fillWidth, which would
        // split the spare room with the filler below.
        Item {
            id: trackBox
            Layout.preferredWidth: Math.max(0, Math.min(root.maxTrackWidth,
                layout.width - root.valueWidth - layout.spacing
                - (labelText.visible ? root.fittedLabelWidth + layout.spacing : 0)))
            Layout.fillHeight: true

            Rectangle {
                id: track
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                height: Services.Ui.sliderTrackHeight
                radius: Services.Ui.radiusSm
                color: Services.Ui.fieldColor

                // The default value, under the fill: shows above and below it.
                Rectangle {
                    visible: !isNaN(root.defaultValue)
                    x: track.width * root.fraction(root.defaultValue) - width / 2
                    y: -2
                    width: 2
                    height: track.height + 4
                    color: Services.Colors.outline
                }

                Rectangle {
                    width: parent.width * root.normalizedValue
                    height: parent.height
                    radius: Services.Ui.radiusSm
                    color: Services.Colors.accent
                }

                // Always shown, so the value reads at rest; the keyboard
                // cursor adds a ring, so the row Left/Right will change shows.
                Rectangle {
                    x: parent.width * root.normalizedValue - width / 2
                    y: (parent.height - height) / 2
                    width: Services.Ui.sliderThumbSize
                    height: width
                    radius: Services.Ui.pillRadius(height)
                    color: sliderArea.containsMouse || sliderArea.pressed
                        ? Services.Colors.foreground
                        : Services.Colors.accent
                    border.color: Services.Colors.foreground
                    border.width: root.cursor ? 2 : 0
                    Behavior on color { ColorAnimation { duration: Services.Ui.durFast } }
                }
            }

            MouseArea {
                id: sliderArea
                anchors.fill: parent
                anchors.topMargin: -8
                anchors.bottomMargin: -8
                hoverEnabled: true
                cursorShape: root.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                // The settings tabs are Flickables; without this the flick
                // gesture steals the grab ~10px into a drag and the slider dies.
                preventStealing: true

                function setFromMouse(mouseX) {
                    if (track.width <= 0) return;
                    let norm = Math.max(0, Math.min(1, mouseX / track.width));
                    let raw = root.from + norm * (root.to - root.from);
                    if (root.stepSize > 0) {
                        raw = Math.round(raw / root.stepSize) * root.stepSize;
                    }
                    raw = Math.max(root.from, Math.min(root.to, raw));
                    // Don't assign root.value here — that would break the caller's
                    // `value:` binding; moved() flows back through it instead.
                    root.moved(raw);
                }

                onClicked: event => setFromMouse(event.x)
                onPositionChanged: event => { if (pressed) setFromMouse(event.x) }
            }
        }

        // Left-aligned, so the value sits just after the track end rather
        // than at the far side of its column.
        StyledText {
            text: root.displayValue
            color: Services.Colors.foreground
            font.pixelSize: Services.Ui.textBodyLarge
            elide: Text.ElideRight
            Layout.preferredWidth: root.valueWidth
            horizontalAlignment: Text.AlignLeft
        }

        Item { Layout.fillWidth: true }
    }
}
