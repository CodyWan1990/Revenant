import QtQuick
import "../services" as Services

/// A description or hint: sans, small, muted, wrapped, and capped at
/// Ui.proseWidth so a wide window doesn't stretch it into lines too long to
/// read. Used by Card and OptionRow; any Settings prose can use it.
StyledText {
    width: Math.min(parent ? parent.width : implicitWidth, Services.Ui.proseWidth)
    color: Services.Colors.surfaceVariantText
    font.family: Services.Ui.uiFont
    font.pixelSize: Services.Ui.textSmall
    wrapMode: Text.WordWrap
}
