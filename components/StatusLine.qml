import QtQuick
import "../services" as Services

/// One line of status under a control or in a Card: what happened, or what
/// is wrong, with its kind given explicitly (never guessed from the text).
///
///   kind     "info" | "ok" | "warn" | "error" | "loading"
///   text     the sentence; the line hides itself while it is empty
///
/// Not a keyboard stop (it has nothing to do), so KeyNavCursor walks past it.
/// Use it for AutostartPage's result line, PolkitPage's agent status,
/// DefaultAppsPage's "No word processor installed" warning, and the like.
Row {
    id: root

    property string kind: "info"
    property string text: ""

    /// The colour `kind` maps to; exposed so a caller can tint a matching
    /// border or icon next to the line.
    readonly property color kindColor: kind === "ok" ? Services.Colors.green
        : kind === "warn" ? Services.Colors.yellow
        : kind === "error" ? Services.Colors.red
        : Services.Colors.surfaceVariantText

    // Nerd Font (Font Awesome range): circle-info, check, triangle-exclamation,
    // xmark, circle-notch (the spinner).
    readonly property var glyphs: ({
        info: "\uf05a", ok: "\uf00c", warn: "\uf071", error: "\uf00d", loading: "\uf1ce"
    })

    visible: text !== ""
    width: parent ? parent.width : implicitWidth
    spacing: Services.Ui.spaceSm

    StyledText {
        id: glyph
        // Same box for every kind, so switching kind doesn't move the text.
        width: Services.Ui.px(16)
        horizontalAlignment: Text.AlignHCenter
        text: root.glyphs[root.kind] ?? root.glyphs.info
        color: root.kindColor
        font.pixelSize: Services.Ui.textSmall

        // Still when shell animations are off (durFast 0); back upright when
        // it stops, e.g. loading → ok.
        RotationAnimation {
            target: glyph
            running: root.visible && root.kind === "loading" && Services.Ui.durFast > 0
            from: 0
            to: 360
            duration: 1000
            loops: Animation.Infinite
            onRunningChanged: if (!running) glyph.rotation = 0
        }
    }

    StyledText {
        width: Math.max(0, Math.min(root.width - glyph.width - root.spacing, Services.Ui.proseWidth))
        text: root.text
        color: root.kind === "info" || root.kind === "loading" ? Services.Colors.surfaceVariantText : root.kindColor
        font.family: Services.Ui.uiFont
        font.pixelSize: Services.Ui.textSmall
        wrapMode: Text.WordWrap
    }
}
