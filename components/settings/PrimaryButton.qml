import QtQuick
import "../../services" as Services
import ".." as Components

/// A card's one main action ("Install all", "+ Add app"): a TextButton filled
/// with the accent colour, sans and bold. Other buttons in the card stay
/// plain TextButtons.
///
/// Keyboard: a KeyNavCursor leaf through TextButton (Enter = click).
Components.TextButton {
    fontFamily: Services.Ui.uiFont
    fontBold: true
    idleColor: Services.Colors.accent
    idleTextColor: Services.Colors.background
    idleBorderColor: Services.Colors.accent
}
