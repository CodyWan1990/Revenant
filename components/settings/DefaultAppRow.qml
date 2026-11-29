import QtQuick
import Quickshell
import "../../services" as Services
import ".." as Components

/// One Settings → Default apps row: the icon of the app in use, then a
/// StyledDropdown (label | app). Every row has the icon slot, so the label
/// and field columns line up whether or not an icon was found.
///
///   label, model, currentValue, selected(value)   as StyledDropdown
///   icon       icon name of the current app ("" = a generic glyph)
///   fieldX     where the field starts, for lines under it (warnings)
///
/// Keyboard: the dropdown is the KeyNavCursor leaf.
Row {
    id: row

    property string label: ""
    property var model: []
    property string currentValue: ""
    property string icon: ""
    signal selected(string value)

    readonly property int iconSize: Services.Ui.px(20)
    // StyledDropdown's field starts after its label column plus a 4 px
    // margin and a 12 px gap.
    readonly property int fieldX: iconSize + spacing + Services.Ui.labelWidth + 16

    width: parent?.width ?? 0
    spacing: Services.Ui.spaceSm
    opacity: Services.Ui.enabledOpacity(row)

    Item {
        width: row.iconSize
        // Centred on the dropdown's closed 48 px head.
        height: 48
        Image {
            id: appIcon
            anchors.centerIn: parent
            width: row.iconSize; height: row.iconSize
            source: row.icon === "" ? "" : row.icon.startsWith("/") ? "file://" + row.icon : Quickshell.iconPath(row.icon, true)
            sourceSize.width: row.iconSize * 2
            sourceSize.height: row.iconSize * 2
            fillMode: Image.PreserveAspectFit
            visible: status === Image.Ready
            asynchronous: true
        }
        Components.StyledText {
            anchors.centerIn: parent
            visible: !appIcon.visible
            text: "\uf2d0"   // window glyph: no icon, or nothing chosen
            color: Services.Colors.surfaceVariantText
            font.pixelSize: Services.Ui.textBody
        }
    }

    Components.StyledDropdown {
        width: row.width - row.iconSize - row.spacing
        label: row.label
        model: row.model
        currentValue: row.currentValue
        onSelected: value => row.selected(value)
    }
}
