import QtQuick
import QtQuick.Layouts
import "../services" as Services
import "../components" as Components
import "../components/bar" as BarUi
import "../components/controlcenter" as ControlCenterUi

/// Notification count. Clicks follow its Click & scroll options: by default
/// left click opens a notifications-only dropdown (history, Clear all, Do Not
/// Disturb; the Control Center widget is the all-in-one), right click
/// toggles Do Not Disturb.
Item {
    id: root

    property var bar: null
    property var instance: ({})
    readonly property color accent: Services.Colors.byKey(instance.color, Services.Colors.notifUnderline)
    /// The options editor's preview: a sample count while there are none.
    readonly property int count: bar?.preview === true && Services.NotifManager.history.length === 0
        ? 3 : Services.NotifManager.history.length
    readonly property bool dnd: Services.NotifManager.dndEnabled

    Layout.fillHeight: true
    visible: !(instance.hideWhenZero ?? false) || count > 0
    implicitWidth: visible ? body.implicitWidth : 0

    BarUi.BarText {
        id: body
        bar: root.bar
        style: root.instance.style ?? "underline"
        accent: root.accent
        // Do Not Disturb: the bell greys out.
        text: String(Services.Icons.prefix("notif", root.instance.iconSet ?? "emoji",
                root.dnd ? Services.Colors.color8 : root.accent)
            + (root.count > 0 ? root.count : "")).replace(/\s+$/, "")
    }

    BarUi.WidgetActions {
        anchors.fill: parent
        bar: root.bar
        instance: root.instance
        rows: Services.WidgetCatalog.actionsFor("notifications")
        builtins: ({
            popup: () => popup.isOpen ? popup.close() : popup.open(),
            dnd: () => Services.NotifManager.dndEnabled = !root.dnd,
            clear: () => Services.NotifManager.dismissAll()
        })
    }

    Components.WidgetPopup {
        id: popup
        bar: root.bar
        parentWidget: root
        contentWidth: 420
        accentColor: root.accent
        title: "Notifications"
        titleIcon: "notif"

        Column {
            width: parent.width
            spacing: Services.Ui.spaceMd

            Components.SettingsToggle {
                label: "Do Not Disturb"
                checked: root.dnd
                accentColor: popup.widgetAccent
                onToggled: value => Services.NotifManager.dndEnabled = value
            }

            Components.TextButton {
                visible: root.count > 0
                text: "Clear all"
                fontFamily: Services.Ui.uiFont
                onClicked: Services.NotifManager.dismissAll()
            }

            ControlCenterUi.NotificationsSection {
                active: popup.isOpen
            }
        }
    }
}
