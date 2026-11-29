import QtQuick
import "../services" as Services

/// Vim mode's NORMAL / INSERT badge (docs/vim-mode.md). OverlayPanel places
/// one in its bottom-right corner, over the content, so no panel's layout or
/// window size changes; hidden while vim mode is off or `host` doesn't hold
/// the mode. Square (no compositor, and it reads as a status cell), mono
/// (it names a mode, like key help), INSERT filled with the accent.
Rectangle {
    id: root

    /// The OverlayPanel whose mode this shows.
    property var host: null
    /// "" | "normal" | "insert"
    readonly property string mode: Services.KeyMode.modeFor(host)
    readonly property bool inserting: mode === "insert"

    visible: mode !== ""
    width: label.implicitWidth + Services.Ui.spaceSm * 2
    height: label.implicitHeight + Services.Ui.spaceXs
    radius: 0
    color: inserting ? Services.Colors.accent : Services.Colors.surfaceContainerHigh
    border.color: inserting ? Services.Colors.accent : Services.Ui.subtleBorder
    border.width: 1

    StyledText {
        id: label
        anchors.centerIn: parent
        text: root.inserting ? "INSERT" : "NORMAL"
        color: root.inserting ? Services.Colors.background : Services.Colors.foreground
        font.family: Services.Ui.monoFont
        font.pixelSize: Services.Ui.textCaption
        font.bold: true
    }
}
