import QtQuick
import "../../services" as Services
import ".." as Components

/// A ChoiceRow whose choices are small pictures with a caption under each
/// (the bar's widget styles, panel edges, icon sets). `choices` is a list of
/// { value, label, hint }; the line under the tiles says what the current
/// choice does. `thumbnail` is drawn inside each tile: a Component whose root
/// reads `parent.choice` (the entry) and `parent.chosen`, and fills its parent.
///
/// Keyboard: the tiles are one KeyNavCursor leaf, like SegmentedControl:
/// Left/Right pick the previous / next choice, Enter the next one.
OptionRow {
    id: row

    property var choices: []
    property string value: ""
    property Component thumbnail: null
    property int tileWidth: Services.Ui.px(112)
    property int thumbHeight: Services.Ui.px(36)
    signal selected(string value)

    hint: choices.find(choice => choice.value === value)?.hint ?? ""

    Item {
        id: tiles
        /// KeyNavCursor leaf flag.
        property bool cursor: false
        readonly property int activeIndex: row.choices.findIndex(choice => choice.value === row.value)

        function keyAdjust(delta) {
            const n = row.choices.length;
            if (!row.enabled || n === 0)
                return;
            row.selected(row.choices[(Math.max(0, activeIndex) + delta + n) % n].value);
        }
        function keyActivate() { keyAdjust(1); }

        width: parent.width
        height: flow.height

        // The cursor mark: around the whole set, as SegmentedControl's track.
        Rectangle {
            anchors.fill: flow
            anchors.margins: -Services.Ui.spaceXs
            radius: Services.Ui.radiusMd
            color: "transparent"
            border.color: Services.Colors.accent
            border.width: 2
            visible: tiles.cursor
        }

        Flow {
            id: flow
            width: parent.width
            spacing: Services.Ui.spaceSm

            Repeater {
                model: row.choices

                delegate: Components.InteractiveListRow {
                    id: tile
                    required property var modelData
                    required property int index
                    readonly property bool isActive: index === tiles.activeIndex

                    tile: true
                    selected: isActive
                    width: row.tileWidth
                    height: tileColumn.implicitHeight + Services.Ui.spaceSm * 2
                    radius: Services.Ui.radiusMd
                    // Unselected tiles still read as tiles.
                    idleColor: Services.Ui.fieldColor
                    onClicked: if (row.enabled) row.selected(modelData.value)

                    Column {
                        id: tileColumn
                        x: Services.Ui.spaceSm
                        y: Services.Ui.spaceSm
                        width: tile.width - Services.Ui.spaceSm * 2
                        spacing: Services.Ui.spaceXs

                        Loader {
                            readonly property var choice: tile.modelData
                            readonly property bool chosen: tile.isActive
                            width: parent.width
                            height: row.thumbHeight
                            sourceComponent: row.thumbnail
                        }
                        Components.StyledText {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            text: tile.modelData.label
                            color: tile.isActive ? Services.Ui.menuSelectionText : Services.Colors.foreground
                            font.family: Services.Ui.uiFont
                            font.pixelSize: Services.Ui.textSmall
                            font.bold: tile.isActive
                            elide: Text.ElideRight
                        }
                    }
                }
            }
        }
    }
}
