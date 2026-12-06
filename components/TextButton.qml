import QtQuick
import "../services" as Services

/// Compact bordered text button used in panels, settings, and popups.
Rectangle {
    id: root

    property string text: ""
    /// The caption drawn; `text` unless a subtype swaps it (TryButton's
    /// "Sent").
    property string shownText: text
    property int fontSize: Services.Ui.textBody
    property bool fontBold: false
    property int horizontalPadding: 14
    property int buttonHeight: 32
    property color idleColor: Services.Ui.fieldColor
    property color hoverColor: Services.Colors.accent
    property color idleTextColor: Services.Colors.foreground
    property color hoverTextColor: Services.Colors.background
    property color idleBorderColor: Services.Ui.subtleBorder
    property color hoverBorderColor: hoverColor
    property int borderWidth: 1
    /// Set monoFont for buttons that display shortcuts or Nerd Font glyphs.
    property string fontFamily: Services.Ui.uiFont
    /// Set by a host whose keyboard cursor is on this button.
    property bool cursor: false
    readonly property bool hovered: mouse.containsMouse

    signal clicked()

    /// Keyboard surface (see SettingsPage).
    function keyActivate() { if (enabled) clicked(); }

    implicitWidth: label.implicitWidth + horizontalPadding * 2
    implicitHeight: Math.max(buttonHeight, label.implicitHeight + Services.Ui.spaceSm)
    radius: Services.Ui.radiusMd
    color: hovered ? hoverColor : idleColor
    Behavior on color { ColorAnimation { duration: Services.Ui.durFast } }
    border.color: hovered ? hoverBorderColor
        : (cursor ? Services.Colors.accent : idleBorderColor)
    border.width: cursor ? 2 : borderWidth
    opacity: Services.Ui.enabledOpacity(root)

    StyledText {
        id: label
        anchors.centerIn: parent
        text: root.shownText
        color: root.hovered ? root.hoverTextColor : root.idleTextColor
        font.pixelSize: root.fontSize
        font.family: root.fontFamily
        font.bold: root.fontBold
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        enabled: root.enabled
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }
}
