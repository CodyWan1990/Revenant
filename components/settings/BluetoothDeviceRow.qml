import QtQuick
import QtQuick.Layouts
import "../../services" as Services
import ".." as Components

/// One Bluetooth device: name, status (with battery), and Connect /
/// Disconnect / Pair + Forget. Shared by the bar's Bluetooth dropdown and
/// Settings → Bluetooth; the actions go through Services.Radio.
Rectangle {
    id: row

    required property var dev
    property color accent: Services.Colors.accent
    /// Settings shows "Forget" in words; the dropdown, a compact ✕.
    property bool wide: false
    readonly property bool busy: Services.Radio.deviceBusy(dev)

    // KeyNavCursor composite (Settings): the row first (Enter = what a click
    // does), then its buttons, so the keyboard reaches Disconnect and Forget.
    // The redundant Connect / Pair button is no stop: the row does that. The
    // Control Center's narrow list has no keyboard cursor.
    readonly property var stops: ["row"]
        .concat(dev.connected ? ["toggle"] : [])
        .concat(dev.paired && !dev.connected ? ["forget"] : [])
    readonly property int selectableCount: stops.length
    property int cursorIndex: -1
    readonly property string cursorStop: stops[cursorIndex] ?? ""
    function activateAt(i) {
        const stop = stops[i];
        if (stop === "row") activate();
        else if (stop === "toggle") toggleButton.keyActivate();
        else if (stop === "forget") forgetButton.keyActivate();
    }
    function adjustAt(i, delta) { if (stops[i] === "forget") forgetButton.keyAdjust(delta); }

    /// The row's own action (a click anywhere on it, or Enter): connect, or
    /// pair a new device and connect it. Never disconnects; that takes the
    /// explicit button.
    function activate() {
        if (busy || dev.connected) return;
        Services.Radio.toggleDevice(dev);
    }

    width: parent ? parent.width : 300
    height: 44
    radius: wide ? Services.Ui.radiusSm : 0
    color: cursorIndex >= 0 || rowArea.containsMouse ? Services.Ui.menuHoverColor
        : dev.connected ? Services.Colors.color0 : Services.Colors.withAlpha(Services.Ui.menuHoverColor, 0)
    Behavior on color { ColorAnimation { duration: Services.Ui.durFast } }
    border.color: dev.connected ? accent : Services.Colors.color8
    border.width: 1

    // The whole row does what Enter does; declared first, so the buttons
    // above it take their own clicks.
    MouseArea {
        id: rowArea
        objectName: "rowArea"
        anchors.fill: parent
        hoverEnabled: true
        enabled: !row.busy
        cursorShape: row.dev.connected ? Qt.ArrowCursor : Qt.PointingHandCursor
        onClicked: row.activate()
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 10
        anchors.rightMargin: 6
        spacing: 8

        Column {
            Layout.fillWidth: true
            spacing: 1
            Components.StyledText {
                width: parent.width
                text: Services.Radio.deviceName(row.dev)
                color: Services.Colors.foreground
                font.pixelSize: Services.Ui.textBody
                elide: Text.ElideRight
            }
            Components.StyledText {
                text: Services.Radio.deviceStatus(row.dev)
                color: row.dev.connected ? row.accent : Services.Colors.color8
                font.pixelSize: Services.Ui.textCaption
            }
        }

        Components.TextButton {
            id: toggleButton
            objectName: "toggleButton"
            enabled: !row.busy
            buttonHeight: 28
            text: row.dev.connected ? "Disconnect" : row.dev.paired ? "Connect" : "Pair"
            cursor: row.cursorStop === "toggle"
            onClicked: Services.Radio.toggleDevice(row.dev)
        }
        // Narrow (the Control Center list): just ✕, and the confirm button
        // says what it does.
        Components.ConfirmButton {
            id: forgetButton
            objectName: "forgetButton"
            visible: row.dev.paired && !row.dev.connected
            cursor: row.cursorStop === "forget"
            text: row.wide ? "Forget" : "✕"
            confirmText: "Forget"
            question: row.wide ? "Forget " + Services.Radio.deviceName(row.dev) + "?" : ""
            onConfirmed: row.dev.forget()
        }
    }
}
