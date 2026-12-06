import QtQuick
import QtQuick.Layouts
import "../services" as Services

/// A full-width choice with a radio mark, used for popup device and profile lists.
InteractiveListRow {
    id: root
    width: parent ? parent.width : 0
    height: Math.max(32, row.implicitHeight + Services.Ui.spaceSm)
    radius: Services.Ui.radiusMd

    property string label: ""
    property string description: ""
    property string icon: ""
    property string iconSet: "auto"
    property int fontSize: Services.Ui.textBody
    accentColor: Services.Colors.color1

    RowLayout {
        id: row
        anchors.fill: parent
        anchors.leftMargin: Services.Ui.spaceMd
        anchors.rightMargin: Services.Ui.spaceSm
        spacing: Services.Ui.spaceSm

        StyledText {
            text: Services.Icons.markup(root.icon, root.iconSet, root.accentColor)
            textFormat: Text.RichText
            font.pixelSize: root.fontSize
            visible: text !== ""
        }

        Column {
            Layout.fillWidth: true
            spacing: Services.Ui.spaceXs

            StyledText {
                width: parent.width
                text: root.label
                color: root.selected ? Services.Ui.menuSelectionText : Services.Colors.foreground
                font.family: Services.Ui.uiFont
                font.pixelSize: root.fontSize
                elide: Text.ElideRight
            }

            StyledText {
                width: parent.width
                visible: text !== ""
                text: root.description
                color: root.selected ? Services.Ui.menuSelectionText : Services.Colors.surfaceVariantText
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textCaption
                wrapMode: Text.Wrap
            }
        }

        StyledText {
            text: root.selected ? "◉" : "○"
            color: root.selected ? root.accentColor : Services.Colors.surfaceVariantText
            font.pixelSize: Services.Ui.textBody
        }
    }
}
