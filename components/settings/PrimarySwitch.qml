import QtQuick
import "../../services" as Services
import ".." as Components

/// The page's own on/off switch (Wi-Fi, Bluetooth): the first row of a page,
/// above its Cards, so the Cards below don't repeat the page title to say
/// "Wi-Fi: on". It sits in the page, not in SettingsWindow's header,
/// because the header is outside the page's keyboard cursor scope; as a page
/// row it is the cursor's first stop for free.
///
/// Same API as SettingsToggle (label, description, checked, toggled(bool),
/// cursor, keyActivate, keyAdjust); place it like a Card:
///   SettingsUi.PrimarySwitch { x: root.horizontalPadding; width: root.rowWidth; … }
/// Drawn as a Card-like surface with the same padding, so its switch lines
/// up with the switches in the Cards below.
Components.SettingsToggle {
    id: root

    padding: Services.Ui.spaceLg
    labelSize: Services.Ui.textSubtitle
    labelBold: true
    showHighlight: false

    Rectangle {
        anchors.fill: parent
        z: -1
        radius: Services.Ui.radiusLg
        color: root.cursor || root.hovered ? Services.Ui.menuHoverColor : Services.Ui.cardColor
        border.color: Services.Ui.subtleBorder
        border.width: Services.Ui.surfaceStyle === "flat" ? 0 : 1
        Behavior on color { ColorAnimation { duration: Services.Ui.durFast } }
    }
}
