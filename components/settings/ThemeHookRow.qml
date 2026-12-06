import QtQuick
import "../../services" as Services
import ".." as Components

/// One theme hook in Settings → Shell → Plugins → Personal: its switch with a
/// plain one-line summary, any override notice, and a Details
/// disclosure holding the technical lines and the script's path. A hook that
/// can't run (not executable) is dimmed and says why.
///
/// `hook` is one entry of `theme-hooks.py list` (id, label, summary, details,
/// builtin, overrides, executable, path).
PluginCard {
    id: root

    required property var hook
    property bool showDetails: false

    readonly property bool runnable: hook.executable !== false

    icon: "note"
    name: hook.label
    summary: hook.summary || hook.description || ""
    checked: true
    // Turning off a broken hook is still allowed.
    toggleOpacity: runnable ? 1 : Services.Ui.disabledOpacity

    Components.StatusLine {
        kind: "warn"
        text: root.runnable ? "" : "Can't run: the script isn't executable. Run chmod +x on it (path under Details)."
    }

    Components.StatusLine {
        kind: "info"
        text: root.hook.overrides ? "Uses the same ID as a bundled integration." : ""
    }

    Components.LinkButton {
        text: root.showDetails ? "Hide details" : "Details"
        onClicked: root.showDetails = !root.showDetails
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
