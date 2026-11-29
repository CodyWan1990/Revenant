import QtQuick
import "../../services" as Services
import ".." as Components

/// One of a few big choices on a page, as a card you pick (Password prompts:
/// Revenant's prompt / the system's prompt): a radio mark, a title, a line
/// on what it is, and — under the chosen one only — the children (its status,
/// a Test button).
///
///   title, description   the words
///   chosen               this is the current choice (selection treatment)
///   picked()             clicked or Enter; the owner sets the value
///
/// Keyboard: the card's head is a KeyNavCursor leaf (Enter = pick); the
/// cursor then walks into the children while they show.
Item {
    id: root

    property string title: ""
    property string description: ""
    property bool chosen: false
    signal picked()
    default property alias body: extra.data

    width: parent?.width ?? 0
    implicitHeight: column.implicitHeight + Services.Ui.spaceMd * 2
    opacity: Services.Ui.enabledOpacity(root)

    // Under the content, so the children's own buttons get their clicks;
    // a click anywhere else on the card picks it.
    Components.InteractiveListRow {
        anchors.fill: parent
        tile: true
        selected: root.chosen
        radius: Services.Ui.radiusMd
        idleColor: Services.Ui.fieldColor
        onClicked: if (root.enabled) root.picked()
    }

    Column {
        id: column
        x: Services.Ui.spaceMd
        y: Services.Ui.spaceMd
        width: root.width - Services.Ui.spaceMd * 2
        spacing: Services.Ui.spaceSm

        Item {
            id: head
            /// KeyNavCursor leaf flag.
            property bool cursor: false
            function keyActivate() { if (root.enabled) root.picked(); }

            width: parent.width
            height: headRow.implicitHeight

            Rectangle {
                anchors.fill: parent
                anchors.margins: -Services.Ui.spaceXs
                radius: Services.Ui.radiusSm
                color: "transparent"
                border.color: Services.Colors.accent
                border.width: 2
                visible: head.cursor
            }

            Row {
                id: headRow
                width: parent.width
                spacing: Services.Ui.spaceMd

                // Radio mark: a ring, filled when chosen.
                Rectangle {
                    id: mark
                    y: Services.Ui.px(2)
                    width: Services.Ui.px(16); height: width
                    radius: Services.Ui.pillRadius(height)
                    color: "transparent"
                    border.color: root.chosen ? Services.Colors.accent : Services.Colors.surfaceVariantText
                    border.width: 2
                    Rectangle {
                        anchors.centerIn: parent
                        width: parent.width / 2; height: width
                        radius: Services.Ui.pillRadius(height)
                        color: Services.Colors.accent
                        visible: root.chosen
                    }
                }
                Column {
                    width: parent.width - mark.width - headRow.spacing
                    spacing: 2
                    Components.StyledText {
                        width: parent.width
                        text: root.title
                        color: root.chosen ? Services.Ui.menuSelectionText : Services.Colors.foreground
                        font.family: Services.Ui.uiFont
                        font.pixelSize: Services.Ui.textBodyLarge
                        font.bold: true
                        wrapMode: Text.WordWrap
                    }
                    Components.Prose {
                        visible: text !== ""
                        text: root.description
                    }
                }
            }
        }

        Column {
            id: extra
            visible: root.chosen && children.length > 0
            x: mark.width + headRow.spacing
            width: parent.width - x
            spacing: Services.Ui.spaceSm
        }
    }
}
