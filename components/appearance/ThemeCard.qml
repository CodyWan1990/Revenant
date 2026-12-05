import QtQuick
import "../../services" as Services
import ".." as Components

/// One colour theme as a card: a mini shell painted only from that theme's
/// palette, over a label strip with its name. Used by Settings → Themes &
/// wallpapers → Colours (and, later, the quick theme picker panel).
///
///   theme        an entry of Services.Theme.themes ({ name, slug, swatches,
///                dark, userFile }); swatches = [bg, red, green, yellow, blue,
///                mauve, cyan, fg]
///   selected     the keyboard cursor / hover is here (fill + 2 px accent border)
///   current      the theme in use (✓ + 2 px accent border, no fill)
///   showLightTag show a "light" tag on light themes (the filter is All)
/// clicked() / entered() as InteractiveListRow.
///
/// A theme with fewer than 8 swatches couldn't be read: name + "Couldn't read
/// this theme", not clickable (`readable`).
Components.InteractiveListRow {
    id: root

    property var theme: ({})
    property bool current: false
    property bool showLightTag: false
    readonly property var sw: theme?.swatches ?? []
    readonly property bool readable: sw.length >= 8
    readonly property color bg: sw[0] ?? Services.Colors.color0
    readonly property color fg: sw[7] ?? Services.Colors.foreground
    readonly property int stripHeight: Services.Ui.px(36)
    readonly property int edge: border.width

    tile: true
    enabled: readable
    radius: Services.Ui.radiusMd
    idleColor: Services.Colors.color0
    border.color: current ? Services.Colors.accent : Services.Colors.outlineVariant
    border.width: current ? 2 : 1

    // ─── the mini shell, in the theme's own colours ───
    Rectangle {
        id: preview
        visible: root.readable
        x: root.edge
        y: root.edge
        width: parent.width - root.edge * 2
        height: parent.height - root.stripHeight - root.edge
        radius: Math.max(0, root.radius - root.edge)
        color: root.bg

        // Squares off the bottom corners where the preview meets the strip.
        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: parent.radius
            color: root.bg
        }
        MiniBar {
            id: bar
            x: 0
            y: 0
            width: parent.width
            height: Services.Ui.px(14)
            showClock: true
            bg: Services.Colors.blend(root.bg, root.fg, 0.08)
            fg: root.fg
            accent: root.sw[4] ?? "white"
        }
        // A terminal-like window: a text sample, a prompt and the six accents.
        Rectangle {
            anchors.top: bar.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: Services.Ui.spaceSm
            radius: Services.Ui.radiusSm
            color: Services.Colors.blend(root.bg, root.fg, 0.07)
            border.color: Services.Colors.blend(root.bg, root.fg, 0.18)
            border.width: 1

            Row {
                x: Services.Ui.spaceSm
                y: Services.Ui.spaceXs
                spacing: Services.Ui.spaceSm
                Components.StyledText {
                    anchors.baseline: prompt.baseline
                    text: "Aa"
                    color: root.fg
                    font.family: Services.Ui.uiFont
                    font.pixelSize: Services.Ui.textSubtitle
                    font.bold: true
                }
                Components.StyledText {
                    id: prompt
                    text: "~/dotfiles $"
                    color: Services.Colors.blend(root.bg, root.fg, 0.55)
                    font.pixelSize: Services.Ui.textCaption
                }
            }
            Row {
                x: Services.Ui.spaceSm
                anchors.bottom: parent.bottom
                anchors.bottomMargin: Services.Ui.spaceSm
                spacing: Services.Ui.spaceXs
                Repeater {
                    model: root.sw.slice(1, 7)
                    Rectangle {
                        required property string modelData
                        width: Services.Ui.px(12)
                        height: Services.Ui.px(9)
                        color: modelData
                    }
                }
            }
        }
    }

    // ─── label strip ───
    Item {
        id: strip
        x: Services.Ui.spaceSm
        width: parent.width - Services.Ui.spaceSm * 2
        y: root.readable ? parent.height - root.stripHeight : 0
        height: root.readable ? root.stripHeight : parent.height

        Components.StyledText {
            anchors.left: parent.left
            anchors.right: tags.left
            anchors.rightMargin: Services.Ui.spaceSm
            anchors.verticalCenter: root.readable ? parent.verticalCenter : undefined
            y: root.readable ? 0 : Services.Ui.spaceSm
            text: root.theme?.name ?? ""
            color: root.selected ? Services.Ui.menuSelectionText : Services.Colors.foreground
            font.family: Services.Ui.uiFont
            font.pixelSize: Services.Ui.textBody
            font.bold: root.current
            elide: Text.ElideRight
        }
        Row {
            id: tags
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Services.Ui.spaceSm
            visible: root.readable

            Components.StyledText {
                anchors.verticalCenter: parent.verticalCenter
                visible: root.selected && !root.current
                text: "↵ apply"
                color: root.selected ? Services.Ui.menuSelectionText : Services.Colors.surfaceVariantText
                font.pixelSize: Services.Ui.textCaption
            }
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                visible: !root.current && root.showLightTag && root.theme?.dark === false
                width: lightText.implicitWidth + Services.Ui.spaceSm * 2
                height: lightText.implicitHeight + 2
                radius: Services.Ui.radiusSm
                color: "transparent"
                border.color: Services.Colors.outlineVariant
                border.width: 1
                Components.StyledText {
                    id: lightText
                    anchors.centerIn: parent
                    text: "light"
                    color: root.selected ? Services.Ui.menuSelectionText : Services.Colors.surfaceVariantText
                    font.family: Services.Ui.uiFont
                    font.pixelSize: Services.Ui.textCaption
                }
            }
            Components.StyledText {
                anchors.verticalCenter: parent.verticalCenter
                visible: root.current
                text: "In use"
                color: Services.Colors.accent
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textSmall
                font.bold: true
            }
        }
        Components.Prose {
            visible: !root.readable
            y: Services.Ui.spaceSm + Services.Ui.textBody + Services.Ui.spaceSm
            width: parent.width
            text: "Couldn't read this theme"
        }
    }
}
