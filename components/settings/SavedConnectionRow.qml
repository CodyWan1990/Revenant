import QtQuick
import "../../services" as Services
import ".." as Components

/// One saved NetworkManager profile on Settings → Network (Saved networks &
/// VPNs): name, kind, Connect automatically, Connect / Disconnect and
/// Delete. The page runs the operations (scripts/system/network.py); this
/// only asks for them through `requested`. Delete asks first, and so does
/// disconnecting the last link to the internet (`lastLink`, from the page).
Column {
    id: entry

    required property var conn
    property bool busy: false
    property bool lastLink: false
    readonly property bool netplan: conn.name.startsWith("netplan-")
    /// operation ("up" | "down" | "autoconnect" | "delete"), nmcli args.
    signal requested(string operation, var args)

    width: parent ? parent.width : 0
    spacing: Services.Ui.spaceXs

    Components.StyledText {
        width: parent.width
        text: entry.conn.name + (entry.conn.active ? "  ·  connected now" : "")
        color: Services.Colors.foreground
        font.family: Services.Ui.uiFont
        font.pixelSize: Services.Ui.textBodyLarge
        font.bold: true
        elide: Text.ElideRight
    }
    Components.Prose {
        text: entry.conn.type + (entry.conn.device ? " on " + entry.conn.device : "")
    }
    Components.SettingsToggle {
        label: "Connect automatically"
        checked: entry.conn.autoconnect
        enabled: !entry.busy
        onToggled: value => entry.requested("autoconnect", [entry.conn.uuid, value ? "yes" : "no"])
    }
    Flow {
        width: parent.width
        spacing: Services.Ui.spaceSm

        Components.TextButton {
            visible: !entry.lastLink
            text: entry.conn.active ? "Disconnect" : "Connect"
            fontFamily: Services.Ui.uiFont
            enabled: !entry.busy
            onClicked: entry.requested(entry.conn.active ? "down" : "up", [entry.conn.uuid])
        }
        Components.ConfirmButton {
            objectName: "disconnect"
            visible: entry.lastLink
            text: "Disconnect"
            question: "Disconnect " + entry.conn.name + "? It's this computer's only connection, so you'll be offline."
            keepText: "Stay connected"
            enabled: !entry.busy
            onConfirmed: entry.requested("down", [entry.conn.uuid])
        }
        Components.ConfirmButton {
            objectName: "delete"
            text: "Delete"
            question: entry.netplan
                ? "Delete " + entry.conn.name + "? Netplan made it; this network may not work until you set it up again."
                : "Forget " + entry.conn.name + "? You'd need its password to join again."
            enabled: !entry.busy
            onConfirmed: entry.requested("delete", [entry.conn.uuid])
        }
    }

    Components.Prose {
        visible: entry.netplan && entry.conn.active
        text: "Made by netplan (Ubuntu's network setup). Deleting it removes this network's configuration; it may not come back until you set it up again."
    }
}
