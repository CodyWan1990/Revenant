import QtQuick
import QtQuick.Layouts
import "../../services" as Services
import ".." as Components

/// One Wi-Fi network: signal, name (with a lock when secured), status, and
/// Connect/Disconnect + Forget. Shared by the bar's network dropdown and
/// Settings → Network → Wi-Fi; the actions go through Services.Wifi.
/// Disconnect asks first when Wi-Fi is the only way online (`lastLink`).
Rectangle {
    id: row

    required property var net
    property color accent: Services.Colors.accent
    /// Settings shows "Forget" in words; the dropdown, a compact ✕.
    property bool wide: false
    /// Disconnecting would leave the computer offline: Disconnect asks first.
    property bool lastLink: net.connected && Services.Wifi.onlyUplink

    // KeyNavCursor composite (Settings): the row first (Enter = what a click
    // does), then its buttons, so the keyboard reaches Disconnect and Forget.
    // The redundant Connect button is no stop: the row connects. The
    // Control Center's narrow list has no keyboard cursor.
    readonly property var stops: ["row"]
        .concat(net.connected ? ["toggle"] : [])
        .concat(net.known && !net.connected ? ["forget"] : [])
    readonly property int selectableCount: stops.length
    property int cursorIndex: -1
    readonly property string cursorStop: stops[cursorIndex] ?? ""
    function activateAt(i) {
        const stop = stops[i];
        if (stop === "row") activate();
        else if (stop === "toggle" && lastLink) disconnectButton.keyActivate();
        else if (stop === "toggle") toggleButton.keyActivate();
        else if (stop === "forget") forgetButton.keyActivate();
    }
    function adjustAt(i, delta) {
        if (stops[i] === "forget") forgetButton.keyAdjust(delta);
        else if (stops[i] === "toggle" && lastLink) disconnectButton.keyAdjust(delta);
    }

    /// The row's own action (a click anywhere on it, or Enter): connect, or
    /// ask for the password of a new secured network. Never disconnects;
    /// that takes the explicit button.
    function activate() {
        if (net.stateChanging || net.connected) return;
        Services.Wifi.connectTo(net);
    }

    function toggle() {
        if (net.stateChanging) return;
        if (net.connected) net.disconnect();
        else Services.Wifi.connectTo(net);
    }

    width: parent ? parent.width : 300
    height: 44
    radius: wide ? Services.Ui.radiusSm : 0
    color: cursorIndex >= 0 || rowArea.containsMouse ? Services.Ui.menuHoverColor
        : net.connected ? Services.Colors.color0 : Services.Colors.withAlpha(Services.Ui.menuHoverColor, 0)
    Behavior on color { ColorAnimation { duration: Services.Ui.durFast } }
    border.color: net.connected ? accent : Services.Colors.color8
    border.width: 1

    // The whole row does what Enter does; declared first, so the buttons
    // above it take their own clicks.
    MouseArea {
        id: rowArea
        objectName: "rowArea"
        anchors.fill: parent
        hoverEnabled: true
        enabled: !row.net.stateChanging
        cursorShape: row.net.connected ? Qt.ArrowCursor : Qt.PointingHandCursor
        onClicked: row.activate()
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 10
        anchors.rightMargin: 6
        spacing: 8

        Components.StyledText {
            text: Services.Wifi.signalGlyph(row.net.signalStrength)
            color: row.net.connected ? row.accent : Services.Colors.foreground
            font.pixelSize: Services.Ui.textSubtitleLarge
        }

        Column {
            Layout.fillWidth: true
            spacing: 1
            Components.StyledText {
                width: parent.width
                text: row.net.name + (Services.Wifi.isOpen(row.net) ? "" : "  " + Services.Icons.glyph("lock", "nerd"))
                color: Services.Colors.foreground
                font.pixelSize: Services.Ui.textBody
                elide: Text.ElideRight
            }
            Components.StyledText {
                text: Services.Wifi.status(row.net)
                color: row.net.connected ? row.accent : Services.Colors.color8
                font.pixelSize: Services.Ui.textCaption
            }
        }

        Components.TextButton {
            id: toggleButton
            objectName: "toggleButton"
            visible: !row.lastLink
            enabled: !row.net.stateChanging
            buttonHeight: 28
            text: row.net.connected ? "Disconnect" : "Connect"
            cursor: row.cursorStop === "toggle"
            onClicked: row.toggle()
        }
        Components.ConfirmButton {
            id: disconnectButton
            objectName: "disconnectButton"
            visible: row.lastLink
            enabled: !row.net.stateChanging
            cursor: row.cursorStop === "toggle"
            maxWidth: row.width * (row.wide ? 0.6 : 0.75)
            text: "Disconnect"
            confirmText: row.wide ? "Disconnect" : "Go offline"
            question: row.wide ? "Disconnect " + row.net.name + "? It's this computer's only connection, so you'll be offline." : ""
            keepText: "Stay connected"
            onConfirmed: row.net.disconnect()
        }
        // Narrow (the Control Center list): just ✕, and the confirm button
        // says what it does.
        Components.ConfirmButton {
            id: forgetButton
            objectName: "forgetButton"
            visible: row.net.known && !row.net.connected
            cursor: row.cursorStop === "forget"
            text: row.wide ? "Forget" : "✕"
            confirmText: "Forget"
            question: row.wide ? "Forget " + row.net.name + "?" : ""
            onConfirmed: row.net.forget()
        }
    }
}
