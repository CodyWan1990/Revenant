import QtQuick
import QtQuick.Layouts
import "../../services" as Services
import ".." as Components

/// One fact on a Settings page (About): label | value | actions. The label
/// sits in the shared label column; `mono` sets the value in the mono font,
/// for paths and versions; children (LinkButton, TextButton) go at the end.
RowLayout {
    id: infoRow
    property string label: ""
    property string value: ""
    property bool mono: false
    default property alias actions: actionRow.data

    width: parent ? parent.width : 0
    spacing: Services.Ui.spaceMd

    Components.StyledText {
        Layout.preferredWidth: Services.Ui.labelWidth
        Layout.alignment: Qt.AlignVCenter
        text: infoRow.label
        color: Services.Colors.surfaceVariantText
        font.family: Services.Ui.uiFont
        font.pixelSize: Services.Ui.textBody
    }
    Components.StyledText {
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignVCenter
        text: infoRow.value
        color: Services.Colors.foreground
        font.family: infoRow.mono ? Services.Ui.monoFont : Services.Ui.uiFont
        font.pixelSize: Services.Ui.textBody
        font.bold: !infoRow.mono
        elide: Text.ElideMiddle
    }
    Row {
        id: actionRow
        Layout.alignment: Qt.AlignVCenter
        spacing: Services.Ui.spaceSm
    }
}
