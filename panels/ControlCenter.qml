import QtQuick
import QtQuick.Layouts
import Quickshell.Services.Pipewire
import "../services" as Services
import "../components" as Components
import "../components/controlcenter" as ControlCenterUi

/// Control Center: one per bar, pinned to the bar's right edge (WidgetPopup
/// with no anchor widget). The opening widget can supply its appearance.
///
///   quick toggles   Wi-Fi, Bluetooth, Do Not Disturb, Mute; the Wi-Fi and
///                   Bluetooth tiles' › open their section
///   volume, media
///   sections        Network · Bluetooth · Notifications · Updates, under
///                   headers; the Network / Bluetooth / Updates bodies are
///                   the same components the standalone widgets drop down
///
/// Mouse-only: X11 popups get no keyboard (see WidgetPopup).
Components.WidgetPopup {
    id: root

    parentWidget: null
    contentWidth: 420
    accentColor: Services.Colors.accent
    title: "Control Center"
    titleIcon: "settings"
    showCloseButton: true

    // ─── Sections ───
    readonly property var sections: [
        { id: "network", title: "Network" },
        { id: "bluetooth", title: "Bluetooth" },
        { id: "notifications", title: "Notifications" },
        { id: "updates", title: "Updates" }
    ]
    /// The section shown; kept between opens ("last" in the widget option).
    property string page: "notifications"

    /// Open on `name` ("last" or "" keeps the current section).
    function openSection(name, widget) {
        appearanceWidget = widget ?? null;
        if (name && name !== "last") page = name;
        if (!isOpen) open();
    }
    /// What a bar click does: close if it's open on that section, else show it.
    function toggleSection(name, widget) {
        if (isOpen && (!name || name === "last" || name === page)) close();
        else openSection(name, widget);
    }

    // Scan / discover only while that section is on screen. The services count
    // holders, so each flag change is exactly one hold or release.
    readonly property bool scanningWifi: isOpen && page === "network"
    readonly property bool discoveringBt: isOpen && page === "bluetooth"
    onScanningWifiChanged: Services.Wifi.holdScan(scanningWifi)
    onDiscoveringBtChanged: Services.Radio.holdDiscovery(discoveringBt)
    // A bar can go away while this is open (monitor unplugged): release.
    Component.onDestruction: {
        if (scanningWifi) Services.Wifi.holdScan(false);
        if (discoveringBt) Services.Radio.holdDiscovery(false);
    }
    readonly property bool showingUpdates: isOpen && page === "updates"
    onShowingUpdatesChanged: if (showingUpdates && !Services.Updates.checking) Services.Updates.refresh()

    // ─── State ───
    readonly property bool dndEnabled: Services.NotifManager.dndEnabled
    readonly property int notificationCount: Services.NotifManager.history.length

    property var activePlayer: Services.Media.availablePlayer

    PwObjectTracker { objects: [Pipewire.defaultAudioSink] }
    property var sink: Pipewire.defaultAudioSink
    property real volume: sink?.audio?.volume ?? 0.5
    property bool muted: sink?.audio?.muted ?? false
    property int volumePercent: Math.round(volume * 100)

    readonly property var wifiCurrent: Services.Wifi.current
    readonly property var btConnected: Services.Radio.connectedDevices

    readonly property var sectionCounts: ({
        bluetooth: btConnected.length, notifications: notificationCount, updates: Services.Updates.totalCount
    })

    Column {
        width: parent.width
        spacing: Services.Ui.spaceMd

        Flow {
            width: parent.width
            spacing: Services.Ui.spaceSm
            Components.TextButton {
                fontFamily: Services.Ui.uiFont
                text: "Settings"
                onClicked: {
                    root.close();
                    Services.Actions.settings();
                }
            }

            Components.TextButton {
                fontFamily: Services.Ui.uiFont
                text: "Power"
                onClicked: {
                    root.close();
                    Services.Actions.powermenu();
                }
            }
        }

        // ─── Quick toggles ───
        GridLayout {
            width: parent.width
            columns: width >= Services.Ui.px(300) ? 2 : 1
            columnSpacing: Services.Ui.spaceSm
            rowSpacing: Services.Ui.spaceSm

            ControlCenterUi.QuickToggle {
                Layout.fillWidth: true
                enabled: !!Services.Wifi.wifi
                icon: !Services.Wifi.on ? "wifi-off"
                    : root.wifiCurrent ? Services.Wifi.signalKey(root.wifiCurrent.signalStrength) : "wifi-0"
                iconSet: root.widgetIconSet
                title: "Wi-Fi"
                subtitle: !Services.Wifi.wifi ? (Services.Wifi.wired?.connected ? "No card · on Ethernet" : "No Wi-Fi card")
                    : !Services.Wifi.on ? "Off"
                    : root.wifiCurrent ? root.wifiCurrent.name : "Not connected"
                active: Services.Wifi.on && !!Services.Wifi.wifi
                accent: root.widgetAccent
                showMore: true
                onToggled: Services.Wifi.setOn(!Services.Wifi.on)
                onMoreClicked: root.page = "network"
            }

            ControlCenterUi.QuickToggle {
                Layout.fillWidth: true
                enabled: !!Services.Radio.adapter
                icon: !Services.Radio.bluetoothOn ? "bluetooth-off"
                    : root.btConnected.length ? "bluetooth-on" : "bluetooth"
                iconSet: root.widgetIconSet
                title: "Bluetooth"
                subtitle: !Services.Radio.adapter ? "No adapter"
                    : !Services.Radio.bluetoothOn ? "Off"
                    : root.btConnected.length === 1 ? (root.btConnected[0].name || root.btConnected[0].deviceName)
                    : root.btConnected.length > 1 ? root.btConnected.length + " devices" : "On"
                active: Services.Radio.bluetoothOn
                accent: root.widgetAccent
                showMore: true
                onToggled: Services.Radio.setBluetooth(!Services.Radio.bluetoothOn)
                onMoreClicked: root.page = "bluetooth"
            }

            ControlCenterUi.QuickToggle {
                Layout.fillWidth: true
                icon: "notif"
                iconSet: root.widgetIconSet
                title: "Do Not Disturb"
                subtitle: root.dndEnabled ? "Toasts silenced" : "Off"
                accent: root.widgetAccent
                active: root.dndEnabled
                onToggled: Services.NotifManager.dndEnabled = !root.dndEnabled
            }

            ControlCenterUi.QuickToggle {
                Layout.fillWidth: true
                enabled: !!root.sink?.audio
                icon: root.muted ? "vol-muted" : "vol-high"
                iconSet: root.widgetIconSet
                title: root.muted ? "Muted" : "Sound"
                subtitle: !root.sink?.audio ? "No audio output"
                    : root.muted ? "Click to unmute" : root.volumePercent + "%"
                active: root.muted
                accent: root.widgetAccent
                onToggled: root.sink.audio.muted = !root.muted
            }
        }

        RowLayout {
            width: parent.width

            Components.StyledText {
                text: "Volume"
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textBody
            }

            Components.PopupSlider {
                Layout.fillWidth: true
                enabled: !!root.sink?.audio
                value: root.volume
                muted: root.muted
                accentColor: root.widgetAccent
                onMoved: value => { if (root.sink?.audio) root.sink.audio.volume = value; }
            }

            Components.StyledText {
                text: root.volumePercent + "%"
                font.pixelSize: Services.Ui.textBody
            }
        }

        // ─── Media Player (MPRIS) ───
        Column {
            width: parent.width
            spacing: 6
            visible: root.activePlayer !== null

            Components.MediaTrackInfo {
                width: parent.width
                player: root.activePlayer
                fontFamily: Services.Ui.uiFont
            }

            Components.MediaSeekBar {
                width: parent.width
                player: root.activePlayer
                trackHeight: 4
                trackColor: Services.Colors.color8
                seekEnabled: false
            }

            Components.MediaTransportControls {
                anchors.horizontalCenter: parent.horizontalCenter
                player: root.activePlayer
                spacing: 24
                sideSize: 18
                playSize: 22
                accentColor: root.widgetAccent
                pointerCursor: false
            }
        }

        Components.SegmentedControl {
            model: root.sections.map(section => ({
                id: section.id,
                title: section.title + (root.sectionCounts[section.id] ? " " + root.sectionCounts[section.id] : "")
            }))
            valueRole: "id"
            textRole: "title"
            currentValue: root.page
            accentColor: root.widgetAccent
            onSelected: id => root.page = id
        }

        // ─── Section header line: title + its action ───
        RowLayout {
            width: parent.width

            Components.StyledText {
                Layout.fillWidth: true
                font.family: Services.Ui.uiFont
                elide: Text.ElideRight
                text: root.page === "network" ? (Services.Wifi.wired?.connected ? "Ethernet & Wi-Fi" : "Wi-Fi networks")
                    : root.page === "bluetooth" ? "Devices"
                    : root.page === "updates" ? (Services.Updates.checking || Services.Updates.totalCount === 0
                        ? "Updates" : Services.Updates.totalCount + (Services.Updates.totalCount === 1 ? " update available" : " updates available"))
                    : "Notifications"
                font.pixelSize: Services.Ui.textSubtitle
                font.bold: true
            }

            Components.TextButton {
                visible: root.page === "bluetooth" && Services.Radio.bluetoothOn
                text: Services.Radio.discovering ? "Stop" : "Scan"
                fontFamily: Services.Ui.uiFont
                onClicked: Services.Radio.setDiscovery(!Services.Radio.discovering)
            }

            Components.TextButton {
                visible: root.page === "notifications" && root.notificationCount > 0
                text: "Clear all"
                fontFamily: Services.Ui.uiFont
                onClicked: Services.NotifManager.dismissAll()
            }
        }

        ControlCenterUi.NetworkSection {
            visible: root.page === "network"
            accent: root.widgetAccent
        }

        ControlCenterUi.BluetoothSection {
            visible: root.page === "bluetooth"
            accent: root.widgetAccent
        }

        ControlCenterUi.UpdatesSection {
            visible: root.page === "updates"
            onActionStarted: root.close()
        }

        ControlCenterUi.NotificationsSection {
            visible: root.page === "notifications"
            active: root.visible && visible
        }
    }
}
