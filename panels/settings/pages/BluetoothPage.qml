import QtQuick
import "../../../services" as Services
import "../../../components" as Components
import "../../../components/settings" as SettingsUi

/// Settings → Bluetooth: the adapter's on/off (PrimarySwitch), your paired
/// devices, then "Add a device", which says how to get a device ready before
/// it starts looking and lists what it finds while it looks. Same logic and
/// rows as the Control Center's Bluetooth list (services/Radio.qml,
/// components/settings/BluetoothDeviceRow.qml). Discovery runs only while
/// this page is shown and you asked for it.
SettingsUi.SettingsPage {
    id: root
    anchors.fill: parent
    horizontalPadding: 24

    // Discover only while the window shows this page. holdDiscovery counts
    // holders, so setHold() takes or releases exactly one.
    property bool holding: false
    function setHold(on) {
        if (on === holding) return;
        holding = on;
        Services.Radio.holdDiscovery(on);
    }
    onPageShownChanged: setHold(pageShown)
    Component.onCompleted: setHold(pageShown)
    Component.onDestruction: setHold(false)

    readonly property var myDevices: Services.Radio.listedDevices.filter(d => d.paired || d.connected)
    readonly property var nearbyDevices: Services.Radio.listedDevices.filter(d => !d.paired && !d.connected)
    // Rows change their stops when a device connects or pairs.
    onMyDevicesChanged: Qt.callLater(refreshStops)
    onNearbyDevicesChanged: Qt.callLater(refreshStops)

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        visible: !Services.Radio.adapter
        title: "No Bluetooth"
        description: "This computer has no Bluetooth adapter, or it is switched off in the firmware settings."
    }

    SettingsUi.PrimarySwitch {
        x: root.horizontalPadding
        width: root.rowWidth
        visible: !!Services.Radio.adapter
        label: "Bluetooth"
        description: Services.Radio.bluetoothBlocked ? "Switched off at the system level. Turning it on here switches it back on."
            : Services.Radio.bluetoothOn ? "For wireless headphones, speakers, mice, keyboards and game controllers."
            : "Off."
        checked: Services.Radio.bluetoothOn
        onToggled: value => Services.Radio.setBluetooth(value)
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        visible: Services.Radio.bluetoothOn
        title: "My devices"
        description: root.myDevices.length === 0 ? "None yet. Add one below."
            : "Click a device to connect it."

        Repeater {
            model: root.myDevices
            SettingsUi.BluetoothDeviceRow {
                required property var modelData
                dev: modelData
                wide: true
            }
        }
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        visible: Services.Radio.bluetoothOn
        title: "Add a device"
        description: "Put the device in pairing mode first, usually by holding its power or Bluetooth button "
            + "until a light flashes. (A device that asks you to type a PIN can't be paired here yet; "
            + "use bluetoothctl in a terminal for those.)"

        Components.TextButton {
            objectName: "discoverButton"
            text: Services.Radio.discovering ? "Stop looking" : "Add a device"
            fontFamily: Services.Ui.uiFont
            fontBold: !Services.Radio.discovering
            idleColor: Services.Radio.discovering ? Services.Ui.fieldColor : Services.Colors.accent
            idleTextColor: Services.Radio.discovering ? Services.Colors.foreground : Services.Colors.background
            idleBorderColor: Services.Radio.discovering ? Services.Ui.subtleBorder : Services.Colors.accent
            onClicked: Services.Radio.setDiscovery(!Services.Radio.discovering)
        }
        Components.StatusLine {
            visible: Services.Radio.discovering
            kind: "loading"
            text: root.nearbyDevices.length === 0 ? "Looking for devices…"
                : "Looking for devices… Click one to pair it."
        }
        Repeater {
            model: Services.Radio.discovering ? root.nearbyDevices : []
            SettingsUi.BluetoothDeviceRow {
                required property var modelData
                dev: modelData
                wide: true
            }
        }
    }
}
