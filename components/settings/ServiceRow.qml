import QtQuick
import QtQuick.Layouts
import "../../services" as Services
import ".." as Components

/// One systemd service in Settings → System → Services, written for people
/// who don't know systemd. Collapsed: a status dot, the service's name and a
/// plain status line ("Not running now (will start at next login)"). Click
/// to expand: what it
/// is, a "Start automatically" switch, Start / Stop / Restart, its log, and
/// Remove for services made on the page.
///
/// The page owns which row is open and the log text, so they survive the
/// list refreshing every few seconds. Stopping, or turning off autostart
/// for, a service the session needs asks first, inline (ConfirmButton); the
/// page only hears the confirmed operation.
/// `service` is one entry of scripts/system/services.py's list.
Rectangle {
    id: row

    property var service: ({})
    /// "user" or "system": what "automatically" means (login or boot).
    property string scope: "user"
    property bool expanded: false
    /// This service's log while it's shown, else "".
    property string logText: ""
    property bool busy: false

    signal toggleExpanded()
    /// start | stop | restart | enable | disable | remove | log | hidelog
    signal action(string operation)

    readonly property bool failed: service.state === "failed"
    readonly property bool canAutostart: service.enabled === "enabled" || service.enabled === "disabled"
    readonly property bool autostarts: service.enabled === "enabled"
    readonly property string when: scope === "user" ? "when you log in" : "when the computer starts"
    readonly property string nextStart: scope === "user" ? "at next login" : "when the computer next starts"
    readonly property bool essential: service.essential === true

    /// The collapsed row's one line: now, then what happens next time.
    function summaryText() {
        if (service.transient) return service.running ? "Running (started by an app)" : "Stopped (it was started by an app)";
        if (failed) return autostarts ? "Stopped with an error (will try again " + nextStart + ")" : "Stopped with an error";
        if (service.state === "activating" || service.state === "reloading") return "Starting…";
        if (service.running && service.sub === "exited")
            return autostarts ? "Done: it ran its job (runs again " + nextStart + ")" : "Done: it ran its job";
        if (service.running) {
            if (autostarts) return "Running, and starts automatically";
            return service.enabled === "disabled" ? "Running now (won't start " + nextStart + ")" : "Running";
        }
        if (autostarts) return "Not running now (will start " + nextStart + ")";
        if (service.enabled === "disabled") return "Not running (doesn't start by itself)";
        // static, indirect, generated, alias: started by something else.
        return "Not running (starts when something needs it)";
    }

    width: parent ? parent.width : 400
    implicitHeight: body.implicitHeight + 12
    radius: Services.Ui.radiusSm
    color: expanded ? Services.Ui.fieldColor : hover.hovered ? Services.Ui.menuHoverColor : "transparent"
    HoverHandler { id: hover }

    ColumnLayout {
        id: body
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 6
        anchors.leftMargin: 10
        anchors.rightMargin: 10
        spacing: 10

        // ─── Summary line (click to open) ───
        RowLayout {
            id: header
            Layout.fillWidth: true
            spacing: 10

            Rectangle {
                Layout.preferredWidth: 9
                Layout.preferredHeight: 9
                radius: Services.Ui.pillRadius(height)
                color: row.failed ? Services.Colors.red
                    : row.service.sub === "running" ? Services.Colors.green
                    : row.service.running ? Services.Colors.accent : Services.Colors.color8
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Components.StyledText {
                        Layout.fillWidth: true
                        text: row.service.name ?? ""
                        font.family: Services.Ui.uiFont
                        font.pixelSize: Services.Ui.textBody
                        font.bold: true
                        elide: Text.ElideRight
                    }
                    Components.StyledText {
                        visible: row.service.essential === true
                        text: "Needed by your session"
                        color: Services.Colors.yellow
                        font.family: Services.Ui.uiFont
                        font.pixelSize: Services.Ui.textCaption
                    }
                    Components.StyledText {
                        visible: row.service.created === true
                        text: "Made here"
                        color: Services.Colors.accent
                        font.family: Services.Ui.uiFont
                        font.pixelSize: Services.Ui.textCaption
                    }
                }
                Components.StyledText {
                    Layout.fillWidth: true
                    objectName: "summary"
                    text: row.summaryText()
                    color: row.failed ? Services.Colors.red : Services.Colors.surfaceVariantText
                    font.family: Services.Ui.uiFont
                    font.pixelSize: Services.Ui.textCaption
                    elide: Text.ElideRight
                }
            }
            Components.StyledText {
                text: row.expanded ? "" : ""
                color: Services.Colors.surfaceVariantText
                font.family: Services.Settings.fontFamily
                font.pixelSize: Services.Ui.textSmall
            }
        }

        // ─── Details ───
        ColumnLayout {
            Layout.fillWidth: true
            visible: row.expanded
            spacing: 10

            Components.StyledText {
                Layout.fillWidth: true
                text: row.service.about || "No description for this one. Its name is " + row.service.unit + "."
                wrapMode: Text.WordWrap
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textSmall
            }
            Components.StyledText {
                Layout.fillWidth: true
                visible: row.service.essential === true
                text: "Your session relies on this. Stopping it can cut sound, network, login or other basics until you restart."
                color: Services.Colors.yellow
                font.family: Services.Ui.uiFont
                wrapMode: Text.WordWrap
                font.pixelSize: Services.Ui.textCaption
            }
            Components.StyledText {
                Layout.fillWidth: true
                visible: row.failed
                text: "It stopped with an error. \"Show log\" shows its last messages, which usually say why."
                color: Services.Colors.red
                font.family: Services.Ui.uiFont
                wrapMode: Text.WordWrap
                font.pixelSize: Services.Ui.textCaption
            }

            Components.SettingsToggle {
                Layout.fillWidth: true
                visible: row.canAutostart && !row.service.transient
                label: "Start automatically"
                description: "Starts " + row.when + "." + (row.scope === "system" ? " Changing this asks for your password." : "")
                checked: row.autostarts
                onToggled: on => {
                    if (!on && row.essential)
                        disableConfirm.arm();
                    else
                        row.action(on ? "enable" : "disable");
                }
            }
            // Asked by the switch above, so it only shows while asking.
            Components.ConfirmButton {
                id: disableConfirm
                visible: armed
                text: "Turn it off"
                question: "Stop " + row.service.name + " from starting " + row.when + "? Things that depend on it won't work next time."
                keepText: "Keep it"
                enabled: !row.busy
                onConfirmed: row.action("disable")
            }

            Flow {
                Layout.fillWidth: true
                spacing: 8
                Components.TextButton {
                    visible: !row.service.running
                    text: "Start"
                    fontFamily: Services.Ui.uiFont
                    buttonHeight: 28
                    fontBold: true
                    enabled: !row.busy
                    onClicked: row.action("start")
                }
                Components.TextButton {
                    visible: row.service.running === true
                    text: "Restart"
                    fontFamily: Services.Ui.uiFont
                    buttonHeight: 28
                    enabled: !row.busy
                    onClicked: row.action("restart")
                }
                Components.TextButton {
                    visible: row.service.running === true && !row.essential
                    text: "Stop"
                    fontFamily: Services.Ui.uiFont
                    buttonHeight: 28
                    enabled: !row.busy
                    onClicked: row.action("stop")
                }
                Components.ConfirmButton {
                    visible: row.service.running === true && row.essential
                    text: "Stop"
                    question: "Stop " + row.service.name + "? Things that depend on it stop working until it's started again or you restart."
                    confirmText: "Stop it"
                    keepText: "Keep it"
                    enabled: !row.busy
                    onConfirmed: row.action("stop")
                }
                Components.TextButton {
                    text: row.logText ? "Hide log" : "Show log"
                    fontFamily: Services.Ui.uiFont
                    buttonHeight: 28
                    enabled: !row.busy
                    onClicked: row.action(row.logText ? "hidelog" : "log")
                }
                Components.ConfirmButton {
                    visible: row.service.created === true
                    text: "Remove"
                    question: "Remove " + row.service.name + "?"
                    keepText: "Keep it"
                    enabled: !row.busy
                    onConfirmed: row.action("remove")
                }
            }

            Rectangle {
                Layout.fillWidth: true
                visible: row.logText !== ""
                implicitHeight: logView.implicitHeight + 16
                radius: Services.Ui.radiusSm
                color: Services.Colors.background
                Text {
                    id: logView
                    x: 8
                    y: 8
                    width: parent.width - 16
                    text: row.logText
                    color: Services.Colors.foreground
                    font.family: "monospace"
                    font.pixelSize: Services.Ui.textCaption
                    wrapMode: Text.WrapAnywhere
                    textFormat: Text.PlainText
                }
            }

            Components.StyledText {
                Layout.fillWidth: true
                text: "Technical name: " + row.service.unit + "  ·  state " + row.service.state + "/" + row.service.sub
                    + "  ·  " + row.service.enabled
                color: Services.Colors.surfaceVariantText
                font.pixelSize: Services.Ui.textCaption
                elide: Text.ElideRight
            }
        }
    }
    MouseArea {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: body.y + header.y + header.height
        cursorShape: Qt.PointingHandCursor
        onClicked: row.toggleExpanded()
    }
}
