import QtQuick
import "../services" as Services
import "../components/bar" as BarUi

/// Keybinds button: opens the cheat sheet (panels/KeybindsPanel.qml).
/// Hidden (zero width) when the WM backend has no keybind list.
BarUi.BarWidget {
    visible: Services.Wm.has("keybindList")
    icon: "help"
    defaultAccent: Services.Colors.color8
    clickable: true
    onClicked: Services.Actions.keybinds()
}
