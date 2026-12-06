import QtQuick
import "../services" as Services

/// Draggable slider with track, fill, and thumb — used in popup volume/brightness controls.
Item {
    id: root
    width: parent ? parent.width : 0
    height: Math.max(32, Services.Ui.textBody + Services.Ui.spaceSm)

    property real value: 0
    property color accentColor: Services.Colors.color1
    property bool muted: false
    property int trackHeight: Services.Ui.sliderTrackHeight
    property color trackColor: Services.Ui.fieldColor
    property bool showThumbOnHoverOnly: false

    signal moved(real value)

    opacity: Services.Ui.enabledOpacity(root)

    property color _fillColor: muted ? Services.Colors.color8 : accentColor
    property color _thumbColor: _fillColor

    Rectangle {
        id: track
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width
        height: root.trackHeight
        radius: Services.Ui.radiusSm
        color: root.trackColor

        Rectangle {
            width: parent.width * root.value
            height: parent.height
            radius: parent.radius
            color: root._fillColor
        }
    }

    Rectangle {
        x: (parent.width - width) * root.value
        anchors.verticalCenter: parent.verticalCenter
        width: Services.Ui.sliderThumbSize
        height: width
        radius: Services.Ui.pillRadius(height)
        color: sliderArea.containsMouse || sliderArea.pressed ? Services.Colors.foreground : root._thumbColor
        visible: !root.showThumbOnHoverOnly
            || sliderArea.containsMouse
            || sliderArea.pressed
    }

    MouseArea {
        id: sliderArea
        anchors.fill: parent
        preventStealing: true
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor

        function update(mouseX) {
            if (track.width <= 0) return;
            root.moved(Math.max(0, Math.min(1.0, mouseX / track.width)));
        }

        onPressed: event => update(event.x)
        onPositionChanged: event => { if (pressed) update(event.x); }
    }
}
