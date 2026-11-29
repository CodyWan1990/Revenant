import QtQuick
import "../../services" as Services
import ".." as Components

/// A tiny picture of the bar in some theme's colours: the bar background,
/// three workspace squares (the first in `accent`, the others fg/bg blended)
/// and, when `showClock`, a clock on the right in `fg` (the text "12:00" when
/// the bar is tall enough to read it, else a short fg line).
/// No interaction. Used on theme cards (14 px), look tiles and the monitor
/// pictures (6 px). Colours come from a palette, not from Services.Colors,
/// because it shows themes other than the live one.
Rectangle {
    id: root

    property color bg: "black"
    property color fg: "white"
    property color accent: "white"
    property bool showClock: false

    /// Side of a workspace square: nearly the bar's height on a thin bar,
    /// about half of it on a tall one.
    readonly property int square: Math.max(2, Math.min(height - 2, Math.round(height / 2) + 1))
    readonly property int inset: Math.round((height - square) / 2)

    width: parent ? parent.width : 0
    height: 6
    color: root.bg

    Row {
        x: root.inset * 2
        y: root.inset
        spacing: Math.max(1, Math.round(root.square / 2))
        Repeater {
            model: 3
            Rectangle {
                required property int index
                width: root.square
                height: root.square
                // Solid blends: no alpha colours, there is no compositor.
                color: index === 0 ? root.accent : Services.Colors.blend(root.bg, root.fg, 0.4)
            }
        }
    }

    Components.StyledText {
        visible: root.showClock && root.height >= 12
        anchors.right: parent.right
        anchors.rightMargin: root.inset * 2
        anchors.verticalCenter: parent.verticalCenter
        text: "12:00"
        color: root.fg
        font.pixelSize: Services.Ui.textMicro
    }
    Rectangle {
        visible: root.showClock && root.height < 12
        anchors.right: parent.right
        anchors.rightMargin: root.inset * 2
        y: root.inset
        width: root.square * 4
        height: root.square
        color: root.fg
    }
}
