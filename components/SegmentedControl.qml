import QtQuick
import QtQuick.Layouts
import "../services" as Services

/// Segmented toggle button row. String model auto-capitalizes; object model needs valueRole + textRole.
/// The segments share one track; a single indicator slides to the active one.
Item {
    id: control
    width: parent?.width ?? 0
    height: Math.max(40, Services.Ui.textBody + Services.Ui.spaceLg)
    // Item.enabled already stops the delegates' MouseAreas, so setting it is
    // the whole disabled state; this just makes it visible.
    opacity: Services.Ui.enabledOpacity(control)

    property color accentColor: Services.Colors.accent
    property string label: ""
    property var model: []
    property string currentValue: ""
    /// Optional keyboard origin for a pending choice; does not move the indicator.
    property string stepFromValue: ""
    property string valueRole: ""
    property string textRole: ""
    /// Width of the label column; widen it for long setting names.
    property int labelWidth: Services.Ui.labelWidth
    readonly property int fittedLabelWidth: Services.Ui.fitLabel(width, labelWidth)
    /// Set by a host whose keyboard cursor is on this row.
    property bool cursor: false

    readonly property int count: (model ?? []).length
    /// Index of currentValue in the model, -1 when it isn't one of them.
    readonly property int activeIndex: indexOfValue(currentValue)

    function indexOfValue(value) {
        for (let i = 0; i < count; i++)
            if (valueAt(i) === value)
                return i;
        return -1;
    }

    signal selected(string value)

    /// Keyboard surface (see SettingsPage). Values of a segmented control are a
    /// short ordered list, so Left/Right walks it and Enter takes the next one
    /// — which is what makes a two-value On/Off row a single keypress.
    function valueAt(i) {
        const item = model[i];
        if (control.valueRole !== "" && item !== null && typeof item === "object")
            return item[control.valueRole] ?? "";
        return String(item ?? "");
    }

    function textAt(i) {
        const item = model[i];
        if (control.textRole !== "" && item !== null && typeof item === "object")
            return item[control.textRole] ?? "";
        const s = String(item ?? "");
        return s.charAt(0).toUpperCase() + s.slice(1);
    }

    function currentIndex() {
        const origin = stepFromValue ? indexOfValue(stepFromValue) : -1;
        return origin >= 0 ? origin : Math.max(0, activeIndex);
    }

    function keyAdjust(delta) {
        if (!enabled || count === 0)
            return;
        selected(valueAt((currentIndex() + delta + count) % count));
    }

    function keyActivate() { keyAdjust(1); }

    RowLayout {
        anchors.fill: parent
        spacing: 12

        StyledText {
            text: control.label
            visible: text !== ""
            color: control.cursor ? Services.Colors.accent : Services.Colors.foreground
            font.family: Services.Ui.uiFont
            font.pixelSize: Services.Ui.textBodyLarge
            font.bold: control.cursor
            Layout.preferredWidth: control.fittedLabelWidth
            elide: Text.ElideRight
        }

        Rectangle {
            id: track
            readonly property int pad: 2
            readonly property real segmentWidth: control.count > 0 ? (width - 2 * pad) / control.count : 0
            readonly property real segmentHeight: height - 2 * pad

            Layout.fillWidth: true
            Layout.preferredHeight: control.height - Services.Ui.spaceSm
            radius: Services.Ui.radiusSm
            color: Services.Ui.fieldColor
            border.color: control.accentColor
            border.width: control.cursor ? 2 : 0

            Rectangle {
                visible: control.activeIndex >= 0
                x: track.pad + Math.max(0, control.activeIndex) * track.segmentWidth
                y: track.pad
                width: track.segmentWidth
                height: track.segmentHeight
                radius: Services.Ui.radiusSm
                color: Services.Colors.primaryContainer
                border.color: control.accentColor
                border.width: 1

                Behavior on x { NumberAnimation { duration: Services.Ui.durOpen; easing.type: Easing.OutCubic } }
                Behavior on width { NumberAnimation { duration: Services.Ui.durOpen; easing.type: Easing.OutCubic } }
            }

            Repeater {
                model: control.model
                delegate: Rectangle {
                    id: segment
                    required property int index
                    readonly property bool isActive: index === control.activeIndex

                    x: track.pad + index * track.segmentWidth
                    y: track.pad
                    width: track.segmentWidth
                    height: track.segmentHeight
                    radius: Services.Ui.radiusSm
                    // Idle is the hover colour at alpha 0, so the fade doesn't pass through black.
                    color: !isActive && segmentMouse.containsMouse
                        ? Services.Ui.menuHoverColor : Services.Colors.withAlpha(Services.Ui.menuHoverColor, 0)
                    Behavior on color { ColorAnimation { duration: Services.Ui.durFast } }

                    StyledText {
                        anchors.centerIn: parent
                        width: Math.min(implicitWidth, parent.width - 8)
                        text: control.textAt(segment.index)
                        color: segment.isActive ? Services.Colors.primaryContainerText : Services.Colors.surfaceVariantText
                        font.family: Services.Ui.uiFont
                        font.pixelSize: Services.Ui.textBodyLarge
                        elide: Text.ElideRight
                        Behavior on color { ColorAnimation { duration: Services.Ui.durFast } }
                    }

                    MouseArea {
                        id: segmentMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: control.selected(control.valueAt(segment.index))
                    }
                }
            }
        }
    }
}
