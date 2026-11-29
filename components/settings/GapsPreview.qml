import QtQuick
import "../../services" as Services
import ".." as Components

/// Settings → Windows & gaps: a small picture of a screen with two tiled
/// windows, drawn from the draft values, so a gap or border change shows
/// before Apply. Gaps are drawn at half size (a 64 px gap would not fit);
/// borders at full size. The left window is the focused one (accent border).
///
///   inner, outer   the gaps in px (the screen edge gets inner + outer, as
///                  the page's descriptions say)
///   borderStyle    "pixel" | "normal" (title bar) | "none"
///   borderWidth    px
Rectangle {
    id: root

    property int inner: 0
    property int outer: 0
    property string borderStyle: "pixel"
    property int borderWidth: 2

    readonly property real gapScale: 0.5
    readonly property real edge: Math.max(0, inner + outer) * gapScale
    readonly property real between: Math.max(0, inner) * gapScale
    readonly property real frame: borderStyle === "none" ? 0 : borderWidth

    implicitWidth: Services.Ui.px(240)
    implicitHeight: Services.Ui.px(140)
    radius: Services.Ui.radiusSm
    color: Services.Colors.background
    border.color: Services.Ui.subtleBorder
    border.width: 1
    clip: true

    Repeater {
        model: 2
        Rectangle {
            id: win
            required property int index
            readonly property bool focused: index === 0
            readonly property real cellWidth: Math.max(0, (root.width - root.edge * 2 - root.between) / 2)
            x: root.edge + index * (cellWidth + root.between)
            y: root.edge
            width: cellWidth
            height: Math.max(0, root.height - root.edge * 2)
            color: win.focused ? Services.Colors.accent : Services.Colors.color8
            Behavior on x { NumberAnimation { duration: Services.Ui.durFast } }
            Behavior on width { NumberAnimation { duration: Services.Ui.durFast } }

            // The window's inside, inset by the border.
            Rectangle {
                x: root.frame
                y: root.frame + titleBar.height
                width: Math.max(0, parent.width - root.frame * 2)
                height: Math.max(0, parent.height - root.frame * 2 - titleBar.height)
                color: Services.Ui.cardColor
            }
            Rectangle {
                id: titleBar
                visible: root.borderStyle === "normal"
                x: root.frame
                y: root.frame
                width: Math.max(0, parent.width - root.frame * 2)
                height: visible ? Services.Ui.px(12) : 0
                color: win.focused ? Services.Colors.accent : Services.Colors.color8
                Components.StyledText {
                    x: Services.Ui.spaceXs
                    anchors.verticalCenter: parent.verticalCenter
                    text: win.focused ? "Focused" : "Other"
                    color: win.focused ? Services.Colors.background : Services.Colors.foreground
                    font.family: Services.Ui.uiFont
                    font.pixelSize: Services.Ui.textCaption
                }
            }
        }
    }
}
