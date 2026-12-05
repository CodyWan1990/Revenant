import QtQuick
import "../../services" as Services
import ".." as Components

/// One group of a widget's options as a Card (Main, Appearance, Click &
/// scroll, Advanced): its rows as OptionRowShells, plus optional extra
/// content before (`leading`) and after (`trailing`) them — the separator's
/// "Change every divider at once" before Main, the shared look rows after
/// Appearance. Advanced is collapsible and starts closed; whether it is open
/// is remembered per widget type for the session (SettingsTabs.remember).
///
/// `host` is the WidgetEditor (duck-typed): ctx, rowVisible(row),
/// rowValue(row), rowChoices(row), rowIsDefault(row), rowDefaultText(row),
/// rowProblem(row), editRow(row, value), resetRow(row, fromKey).
Components.Card {
    id: root

    /// { id, title, rows } from OptionSpec.groups().
    property var group: ({ id: "main", title: "", rows: [] })
    property var host: null
    /// The widget type, for remembering Advanced's state.
    property string type: ""
    property Component leading: null
    property Component trailing: null
    property int rowColumns: 1

    title: group.title
    collapsible: group.id === "advanced"
    expanded: group.id !== "advanced"
        || Services.SettingsTabs.recall("bar_widgets", "adv:" + type, false)
    onToggled: open => {
        if (group.id === "advanced")
            Services.SettingsTabs.remember("bar_widgets", "adv:" + type, open);
    }

    Loader {
        width: parent.width
        active: root.leading !== null
        visible: active
        sourceComponent: root.leading
    }

    Repeater {
        model: root.rowColumns === 1 ? root.group.rows : []
        delegate: optionRow
    }

    Flow {
        id: rowFlow
        width: parent.width
        spacing: Services.Ui.spaceLg
        visible: root.rowColumns > 1

        Repeater {
            model: root.rowColumns > 1 ? root.group.rows : []
            delegate: optionRow
        }
    }

    Component {
        id: optionRow

        OptionRowShell {
            required property var modelData
            width: parent === rowFlow
                ? Math.floor((rowFlow.width - (root.rowColumns - 1) * rowFlow.spacing) / root.rowColumns)
                : (parent?.width ?? 0)
            visible: root.host?.rowVisible(modelData) ?? true
            spec: modelData
            value: root.host?.rowValue(modelData)
            choices: root.host?.rowChoices(modelData) ?? []
            isDefault: root.host?.rowIsDefault(modelData) ?? true
            defaultText: root.host?.rowDefaultText(modelData) ?? ""
            problem: root.host?.rowProblem(modelData) ?? ""
            ctx: root.host?.ctx ?? ({})
            onValueEdited: value => root.host?.editRow(modelData, value)
            onResetRequested: fromKey => root.host?.resetRow(modelData, fromKey)
        }
    }

    Loader {
        width: parent.width
        active: root.trailing !== null
        visible: active
        sourceComponent: root.trailing
    }
}
