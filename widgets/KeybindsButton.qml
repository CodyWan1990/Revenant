import QtQuick
import "../services" as Services
import "../components/bar" as BarUi

/// Keybinds button: opens the cheat sheet (panels/KeybindsPanel.qml).
/// Hidden (zero width) when the WM backend has no keybind list.
BarUi.BarWidget {
    id: root
    visible: Services.Wm.has("keybindList")
    icon: "help"
    defaultAccent: Services.Colors.color8
    BarUi.WidgetActions {
        anchors.fill: parent
        bar: root.bar
        instance: root.instance
        rows: Services.WidgetCatalog.actionsFor("keybindsButton")
        builtins: ({ open: () => Services.Actions.keybinds() })
    }
}
