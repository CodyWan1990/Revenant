import QtQuick
import "../../services" as Services
import ".." as Components

/// One theme hook in Settings → Shell → Plugins → Personal: its switch with a
/// plain one-line summary, a Built-in / Yours / Replaces tag, and a Details
/// disclosure holding the technical lines and the script's path. A hook that
/// can't run (not executable) is dimmed and says why.
///
/// `hook` is one entry of `theme-hooks.py list` (id, label, summary, details,
/// builtin, overrides, executable, path).
Column {
    id: root

    required property var hook
    property bool checked: true
    property bool showDetails: false
    signal toggled(bool on)

    readonly property bool runnable: hook.executable !== false
    readonly property string tag: hook.builtin ? "Built-in" : hook.overrides ? "Yours · replaces the built-in" : "Yours"

    width: parent ? parent.width : 0
    spacing: Services.Ui.spaceXs

    Components.SettingsToggle {
        width: parent.width
        // Dimmed, but still a switch: turning a broken hook off is allowed.
        opacity: root.runnable ? 1 : Services.Ui.disabledOpacity
        label: root.hook.label
        description: root.hook.summary || root.hook.description || ""
        checked: root.checked
        onToggled: on => root.toggled(on)
    }

    Components.StatusLine {
        kind: "warn"
        text: root.runnable ? "" : "Can't run: the script isn't executable. Run chmod +x on it (path under Details)."
    }

    Row {
        spacing: Services.Ui.spaceSm

        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: tagText.implicitWidth + Services.Ui.spaceSm * 2
            height: tagText.implicitHeight + Services.Ui.spaceXs
            radius: Services.Ui.radiusSm
            color: Services.Ui.fieldColor
            border.color: Services.Ui.subtleBorder
            border.width: 1

            Components.StyledText {
                id: tagText
                anchors.centerIn: parent
                text: root.tag
                color: Services.Colors.surfaceVariantText
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textCaption
            }
        }

        Components.LinkButton {
            anchors.verticalCenter: parent.verticalCenter
            text: root.showDetails ? "Hide details" : "Details"
            onClicked: root.showDetails = !root.showDetails
        }
    }

    Column {
        width: parent.width
        visible: root.showDetails
        spacing: Services.Ui.spaceXs

        Components.Prose {
            visible: text !== ""
            text: root.hook.details ?? ""
        }
        Components.StyledText {
            width: Math.min(parent.width, Services.Ui.proseWidth)
            text: root.hook.path ?? ""
            color: Services.Colors.surfaceVariantText
            font.pixelSize: Services.Ui.textSmall
            wrapMode: Text.WrapAnywhere
        }
    }
}
