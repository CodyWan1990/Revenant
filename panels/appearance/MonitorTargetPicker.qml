import QtQuick
import QtQuick.Layouts
import "../../services" as Services
import "../../components" as Components
import "../../components/appearance" as AppearanceUi

/// Which monitor a wallpaper click sets, in the Wallpapers tab; shown only
/// with more than one monitor (the owner hides it otherwise): an "All
/// monitors" tile, then the monitors as a picture (MonitorMiniMap), each with
/// its current wallpaper. The target has the tile selection look.
///
///   target           "*" (all monitors: also drops their own pictures) or an
///                    output name (Quickshell.screens)
///   picked(output)   the person chose a target; the owner stores it
///
/// One KeyNavCursor stop: Left/Right walk All → each monitor (keyAdjust,
/// no wrap), Enter does nothing more.
Item {
    id: root

    property string target: "*"
    /// KeyNavCursor leaf flag.
    property bool cursor: false
    signal picked(string output)
    /// All, then the monitors left to right as the map shows them.
    readonly property var choices: ["*"].concat(map.screens.map(s => s.name))

    function keyActivate() {}
    function keyAdjust(delta) {
        const next = choices[choices.indexOf(target) + delta];
        if (next !== undefined)
            picked(next);
    }

    width: parent ? parent.width : 0
    implicitHeight: column.implicitHeight

    ColumnLayout {
        id: column
        width: parent.width
        spacing: Services.Ui.spaceXs

        RowLayout {
            spacing: Services.Ui.spaceMd

            Components.InteractiveListRow {
                id: allTile
                Layout.preferredWidth: Services.Ui.px(130)
                Layout.preferredHeight: map.pictureHeight
                Layout.alignment: Qt.AlignTop
                tile: true
                radius: Services.Ui.radiusMd
                idleColor: Services.Colors.color0
                border.color: Services.Colors.outlineVariant
                border.width: 1
                selected: root.target === "*"
                onClicked: root.picked("*")
                Components.StyledText {
                    anchors.centerIn: parent
                    text: "All monitors"
                    color: allTile.selected ? Services.Ui.menuSelectionText : Services.Colors.foreground
                    font.family: Services.Ui.uiFont
                    font.pixelSize: Services.Ui.textBody
                    font.bold: allTile.selected
                }
            }

            AppearanceUi.MonitorMiniMap {
                id: map
                Layout.alignment: Qt.AlignTop
                pictureHeight: Services.Ui.px(90)
                clickable: true
                selected: root.target === "*" ? "" : root.target
                onMonitorClicked: output => root.picked(output)
            }

            Components.StyledText {
                Layout.alignment: Qt.AlignTop
                Layout.topMargin: Services.Ui.spaceXs
                visible: root.cursor
                text: "←/→"
                color: Services.Colors.accent
                font.pixelSize: Services.Ui.textCaption
            }
        }

        Components.Prose {
            text: root.target === "*" ? "Sets every monitor and clears their own pictures"
                : "Sets " + root.target + " only"
        }
    }
}
