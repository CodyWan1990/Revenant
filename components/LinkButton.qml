import QtQuick
import "../services" as Services

/// Accent text that does something when clicked: open a Settings page
/// (`pageId`, an id or alias in services/SettingsTabs.qml, through
/// Services.Actions.settingsPage) or just emit `clicked()` for an in-page
/// action ("Show 12 core services"). Replaces StyledText + MouseArea links,
/// which the keyboard couldn't reach.
///
/// Keyboard: a KeyNavCursor leaf; Enter follows the link.
StyledText {
    id: root

    /// Settings page to open; "" = only emit clicked().
    property string pageId: ""
    /// Set by a host whose keyboard cursor is on this link.
    property bool cursor: false
    readonly property bool hovered: area.containsMouse

    signal clicked()

    function follow() {
        if (!enabled)
            return;
        clicked();
        if (pageId !== "")
            Services.Actions.settingsPage(pageId);
    }

    /// Keyboard surface (see SettingsPage).
    function keyActivate() { follow(); }

    color: Services.Colors.accent
    font.family: Services.Ui.uiFont
    font.pixelSize: Services.Ui.textSmall
    wrapMode: Text.WordWrap
    opacity: Services.Ui.enabledOpacity(root)
    font.underline: hovered || cursor
    // Callers wanting prose width set width: Math.min(parent.width,
    // Services.Ui.proseWidth).

    // The keyboard cursor's mark: behind the text and outside its box, so
    // it reads as more than an underline without moving anything.
    Rectangle {
        z: -1
        // contentWidth, not width: a link given a prose-wide box marks only
        // its words.
        x: -2
        y: -2
        width: root.contentWidth + 4
        height: root.contentHeight + 4
        radius: Services.Ui.radiusSm
        color: Services.Ui.menuHoverColor
        visible: root.cursor
    }

    MouseArea {
        id: area
        anchors.fill: parent
        enabled: root.enabled
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: root.follow()
    }
}
