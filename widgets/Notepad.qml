import QtQuick
import "../services" as Services
import "../components/bar" as BarUi

/// Notepad button (Dux Shell's Notepad, MIT): opens panels/NotepadPanel.qml.
BarUi.BarWidget {
    id: root
    icon: "note"
    defaultAccent: Services.Colors.yellow
    BarUi.WidgetActions {
        anchors.fill: parent
        bar: root.bar
        instance: root.instance
        rows: Services.WidgetCatalog.actionsFor("notepad")
        builtins: ({ open: () => Services.Actions.notepad() })
    }
}
