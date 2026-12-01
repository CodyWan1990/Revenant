import QtQuick
import "../services" as Services
import "../components/bar" as BarUi

/// Opens the Settings window.
BarUi.BarText {
    id: root
    property var instance: ({})
    style: instance.style ?? "underline"
    accent: Services.Colors.byKey(instance.color, Services.Colors.accent)
    text: Services.Icons.markup("settings", instance.iconSet ?? "auto", accent) || "Settings"
    BarUi.WidgetActions {
        anchors.fill: parent
        bar: root.bar
        instance: root.instance
        rows: Services.WidgetCatalog.actionsFor("settings")
        builtins: ({ open: () => Services.Actions.settings() })
    }
}
