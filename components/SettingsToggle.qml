import QtQuick
import "../services" as Services

/// On/off row in Dux Shell's style (MIT): label + optional description on the
/// left, a Material switch on the right. Keyboard: a KeyNavCursor leaf (Enter
/// toggles, Left/Right set off/on).
Item {
    id: root

    property string label: ""
    property string description: ""
    property color accentColor: Services.Colors.accent
    property bool checked: false
    /// KeyNavCursor highlight.
    property bool cursor: false
    /// Space between the edges and the label / switch (PrimarySwitch pads
    /// like a Card).
    property int padding: 0
    property int labelSize: Services.Ui.textBodyLarge
    property bool labelBold: false
    /// Draw the built-in cursor/hover highlight. Off when the host draws its
    /// own surface (PrimarySwitch) and colours it from `hovered`.
    property bool showHighlight: true
    readonly property bool hovered: area.containsMouse

    signal toggled(bool checked)

    width: parent ? parent.width : 0
    implicitHeight: Math.max(36, text.implicitHeight + 8) + padding * 2
    opacity: Services.Ui.enabledOpacity(root)

    function keyActivate() { if (enabled) toggled(!checked); }
    function keyAdjust(delta) { if (enabled && (delta > 0) !== checked) toggled(delta > 0); }

    Rectangle {
        anchors.fill: parent
        anchors.margins: -4
        radius: Services.Ui.radiusMd
        color: Services.Ui.menuHoverColor
        visible: root.showHighlight && (root.cursor || root.hovered)
    }

    Column {
        id: text
        anchors.left: parent.left
        anchors.leftMargin: root.padding
        anchors.right: track.left
        anchors.rightMargin: 12
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2

        StyledText {
            width: parent.width
            text: root.label
            color: Services.Colors.foreground
            font.family: Services.Ui.uiFont
            font.pixelSize: root.labelSize
            font.bold: root.labelBold
            wrapMode: Text.Wrap
        }
        StyledText {
            width: Math.min(parent.width, Services.Ui.proseWidth)
            visible: root.description !== ""
            text: root.description
            color: Services.Colors.surfaceVariantText
            font.family: Services.Ui.uiFont
            font.pixelSize: Services.Ui.textSmall
            wrapMode: Text.WordWrap
        }
    }

    // Material switch: a pill track and a round thumb that slides and grows.
    // Both follow the Radius setting, so Radius 0 gives a square switch.
    Rectangle {
        id: track
        anchors.right: parent.right
        anchors.rightMargin: root.padding
        anchors.verticalCenter: parent.verticalCenter
        width: 46
        height: 26
        radius: Services.Ui.pillRadius(height)
        color: root.checked ? root.accentColor : Services.Colors.surfaceContainerHighest
        border.width: root.checked ? 0 : 2
        border.color: Services.Colors.outline
        Behavior on color { ColorAnimation { duration: Services.Ui.durOpen } }

        Rectangle {
            property int size: root.checked ? 18 : 12
            width: size
            height: size
            radius: Services.Ui.pillRadius(size)
            anchors.verticalCenter: parent.verticalCenter
            x: root.checked ? parent.width - width - 4 : 7
            color: root.checked ? Services.Colors.textOn(track.color) : Services.Colors.outline
            Behavior on x { NumberAnimation { duration: Services.Ui.durOpen; easing.type: Easing.OutCubic } }
            Behavior on size { NumberAnimation { duration: Services.Ui.durOpen } }
        }
    }

    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: root.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: root.toggled(!root.checked)
    }
}
