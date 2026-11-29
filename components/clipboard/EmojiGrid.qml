import QtQuick
import "../../services" as Services
import ".." as Components

/// The Emoji section: the emoji table as a grid; hovering selects.
GridView {
    id: emojiGrid
    /// The clipboard panel (panels/ClipboardPanel.qml): selection, actions.
    required property var panel
    anchors.fill: parent
    anchors.margins: 8
    visible: panel.section === "emoji"
    model: panel.filteredEmoji
    clip: true
    cellWidth: width / Math.max(1, Math.floor(width / panel.emojiCell))
    cellHeight: panel.emojiCell
    boundsBehavior: Flickable.StopAtBounds
    currentIndex: panel.section === "emoji" ? panel.selectedIndex : -1

    delegate: Item {
        id: emojiCell
        required property var modelData
        required property int index
        width: emojiGrid.cellWidth
        height: emojiGrid.cellHeight

        Components.InteractiveListRow {
            anchors.fill: parent
            anchors.margins: 3
            radius: Services.Ui.radiusSm
            tile: true
            selected: emojiCell.index === panel.selectedIndex
            onEntered: panel.selectedIndex = emojiCell.index
            onClicked: {
                panel.selectedIndex = emojiCell.index;
                panel.activate();
            }

            Text {
                anchors.centerIn: parent
                text: emojiCell.modelData.char
                textFormat: Text.PlainText
                // Named outright, not via Settings.fontFamily: that is
                // required to be a Nerd Font, which has no colour emoji.
                // QML's font value type has no `families` fallback list
                // (C++-only), and this cell holds nothing but the emoji.
                font.family: "Noto Color Emoji"
                font.pixelSize: Services.Ui.px(24)
            }
        }
    }
}
