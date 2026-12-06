import QtQuick
import QtQuick.Layouts
import "../services" as Services

/// Popup title row with optional close button and bottom separator.
Column {
    id: root
    width: parent ? parent.width : 0
    // Match the host Column's spacing; 12 anywhere else.
    spacing: (parent as Column)?.spacing ?? Services.Ui.spaceMd

    property int titleSize: Services.Ui.textTitle
    property string text: ""
    property string icon: ""
    property string iconSet: "auto"
    property color accentColor: Services.Colors.accent
    property bool showClose: false
    property bool showSeparator: true
    property real separatorOpacity: 1.0

    signal closeClicked()

    RowLayout {
        width: parent.width

        StyledText {
            text: Services.Icons.markup(root.icon, root.iconSet, root.accentColor)
            textFormat: Text.RichText
            font.pixelSize: root.titleSize
            visible: text !== ""
        }

        StyledText {
            text: root.text
            font.family: Services.Ui.uiFont
            color: Services.Colors.foreground
            font.pixelSize: root.titleSize
            font.bold: true
            Layout.fillWidth: true
            elide: Text.ElideRight
        }

        TextButton {
            text: "\u2715"
            Accessible.name: "Close"
            buttonHeight: Math.max(26, Services.Ui.textBody + Services.Ui.spaceSm)
            horizontalPadding: 8
            idleColor: "transparent"
            idleTextColor: Services.Colors.surfaceVariantText
            borderWidth: 0
            visible: root.showClose
            onClicked: root.closeClicked()
        }
    }

    Divider {
        visible: root.showSeparator
        opacity: root.separatorOpacity
    }
}
