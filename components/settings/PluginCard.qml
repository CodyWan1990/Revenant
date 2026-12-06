import QtQuick
import "../../services" as Services
import ".." as Components

/// Card for a named plugin with room for its setup and status underneath.
Components.Card {
    id: root

    property string icon: ""
    property alias name: toggle.label
    property alias summary: toggle.description
    property alias checked: toggle.checked
    property alias toggleEnabled: toggle.enabled
    property alias toggleName: toggle.objectName
    property alias toggleOpacity: toggle.opacity

    Item {
        readonly property bool compact: width < Services.Ui.px(250)
        width: parent.width
        implicitHeight: Math.max(toggle.implicitHeight, tile.visible ? tile.height : 0)

        Rectangle {
            id: tile
            anchors.verticalCenter: parent.verticalCenter
            width: Services.Ui.px(38)
            height: width
            visible: !parent.compact && glyph.text !== ""
            color: Services.Ui.fieldColor
            radius: Services.Ui.radiusMd

            Components.StyledText {
                id: glyph
                anchors.centerIn: parent
                text: Services.Icons.markup(root.icon, Services.Settings.iconSet,
                    root.checked ? Services.Colors.accent : Services.Colors.surfaceVariantText)
                textFormat: Text.RichText
                font.family: Services.Ui.monoFont
                font.pixelSize: Services.Ui.textSubtitle
            }
        }

        Components.SettingsToggle {
            id: toggle
            anchors.verticalCenter: parent.verticalCenter
            x: tile.visible ? tile.width + Services.Ui.spaceMd : 0
            width: Math.max(0, parent.width - x)
            labelSize: parent.compact ? Services.Ui.textBody : Services.Ui.textSubtitle
            labelBold: true
            Accessible.role: Accessible.CheckBox
            Accessible.name: label
            Accessible.description: description
            Accessible.checkable: true
            Accessible.checked: checked
            Accessible.onPressAction: keyActivate()
            // Non-collapsible cards use the inherited signal for the plugin switch.
            onToggled: on => root.toggled(on)
        }
    }
}
