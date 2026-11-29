import QtQuick
import "../../services" as Services
import ".." as Components

/// "Editing: <monitor>": the one line at the top of Bar → Appearance and
/// Bar → Widgets that says which bar the page changes. "Every monitor" is
/// the shared bar (Settings.barLayoutMode "shared"); picking a monitor gives
/// each monitor its own bar ("separate") and edits that one. Switching back
/// keeps the per-monitor bars for later (Settings.setBarLayoutMode).
/// Shown only with more than one monitor, or while the bars are separate.
Column {
    id: root

    readonly property var settings: Services.Settings
    readonly property bool separate: settings.barLayoutMode === "separate"
    readonly property string everyMonitor: "*"

    visible: settings.barOutputs.length > 1 || separate
    spacing: Services.Ui.spaceXs

    function pick(value) {
        if (value === everyMonitor) {
            settings.setBarLayoutMode("shared");
        } else {
            settings.preferredBarOutput = value;
            settings.setBarLayoutMode("separate");
        }
    }

    Components.StyledDropdown {
        width: Math.min(parent.width, Services.Ui.labelWidth + Services.Ui.px(320))
        label: "Editing"
        model: [root.everyMonitor].concat(root.settings.barOutputs)
        labels: ({ [root.everyMonitor]: "Every monitor (one bar)" })
        currentValue: root.separate ? root.settings.barEditOutput : root.everyMonitor
        onSelected: value => root.pick(value)
    }

    Components.Prose {
        text: root.separate
            ? "Each monitor has its own bar; changes here apply to " + root.settings.barEditOutput
                + " only. \"Every monitor\" goes back to one bar for all (each monitor's own is kept)."
            : "All monitors show this bar. Pick one monitor to give it a bar of its own."
    }
}
