import QtQuick
import "../services" as Services
import "../components/bar" as BarUi

/// Opens Settings → Wallpapers.
BarUi.BarWidget {
    id: root
    icon: "wallpaper"
    defaultAccent: Services.Colors.accent
    BarUi.WidgetActions {
        anchors.fill: parent
        bar: root.bar
        instance: root.instance
        rows: Services.WidgetCatalog.actionsFor("wallpaper")
        builtins: ({ open: () => Services.Actions.wallpaper() })
    }
}
