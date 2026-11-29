import QtQuick
import "../../services" as Services

/// A tiny drawing of the app launcher in one mode (`mode`: "full" |
/// "compact"; `grid`: the full panel shows a grid, else a list), in the
/// theme's colours. Settings → Launcher's mode pictures.
Item {
    id: diagram
    property string mode: "full"
    property bool grid: true
    readonly property color ink: Services.Colors.surfaceVariantText

    Rectangle {
        id: panel
        anchors.horizontalCenter: parent.horizontalCenter
        y: diagram.mode === "full" ? 0 : parent.height * 0.12
        width: parent.width * (diagram.mode === "full" ? 0.9 : 0.7)
        height: diagram.mode === "full" ? parent.height : parent.height * 0.76
        radius: Services.Ui.radiusSm
        color: Services.Ui.panelColor
        border.color: Services.Ui.subtleBorder
        border.width: 1

        // The search box.
        Rectangle {
            x: 6; y: 6
            width: parent.width - 12; height: Services.Ui.px(9)
            radius: Services.Ui.radiusSm
            color: Services.Ui.fieldColor
            border.color: diagram.ink
            border.width: 1
        }
        // Apps: a grid of icons, or one line each.
        Grid {
            visible: diagram.mode === "full" && diagram.grid
            x: 10; y: Services.Ui.px(9) + 14
            columns: 4
            spacing: 6
            Repeater {
                model: 8
                Rectangle {
                    width: (panel.width - 20 - 18) / 4
                    height: width * 0.7
                    radius: Services.Ui.radiusSm
                    color: diagram.ink
                    opacity: 0.55
                }
            }
        }
        Column {
            visible: diagram.mode === "compact" || !diagram.grid
            x: 8; y: Services.Ui.px(9) + 12
            spacing: 5
            Repeater {
                model: diagram.mode === "full" ? 5 : 3
                Rectangle {
                    width: (panel.width - 16) * (index % 2 ? 0.6 : 0.8)
                    height: 4
                    radius: Services.Ui.pillRadius(height)
                    color: diagram.ink
                    opacity: 0.55
                    required property int index
                }
            }
        }
    }
}
