import QtQuick
import QtQuick.Layouts
import "../../services" as Services
import "../../components" as Components
import "../../lib/VimKeys.js" as Vim

/// Theme switcher view — extracted from ThemePicker. Selection state
/// (themeSelectedIndex) and openCreateTheme live on the `picker` coordinator;
/// the fuzzy-filtered grid model lives here with its search input.
FocusScope {
    id: root

    required property var picker

    function focusView() { themeSearch.forceActiveFocus(); }
    function reset() { themeSearch.text = ""; }

    // Fuzzy-filtered themes; the "+ New theme" tile only shows when not searching.
    readonly property var filteredThemes: Services.Fuzzy.filter(Services.Theme.themes,
        themeSearch.text, t => t.name)
    readonly property var gridModel: themeSearch.text === ""
        ? filteredThemes.concat([{ add: true }])
        : filteredThemes

    function activateSelected() {
        let m = gridModel;
        let idx = picker.themeSelectedIndex;
        if (idx < 0 || idx >= m.length) return;
        if (m[idx].add === true) picker.openCreateTheme();
        else picker.audition(m[idx].slug);
    }

    readonly property int columns: Math.max(1, Math.floor((themeGrid.width - 32) / 200))

    function navThemes(dir) {
        let cols = columns;
        picker.themeSelectedIndex = Services.Ui.gridStep(picker.themeSelectedIndex,
            gridModel.length, cols, dir);
        themeGrid.positionViewAtIndex(picker.themeSelectedIndex, GridView.Contain);
    }

    // ─── Vim mode (ThemePicker forwards VimKeys' calls here) ───
    function showTheme(index) {
        if (gridModel.length === 0) return;
        picker.themeSelectedIndex = Math.max(0, Math.min(gridModel.length - 1, index));
        themeGrid.positionViewAtIndex(picker.themeSelectedIndex, GridView.Contain);
    }
    function vimStep(dx, dy) {
        navThemes(dy > 0 ? "down" : dy < 0 ? "up" : dx > 0 ? "right" : "left");
    }
    function vimEdge(dir) { showTheme(dir < 0 ? 0 : gridModel.length - 1); }
    function vimHalfPage(dir) {
        showTheme(picker.themeSelectedIndex + dir * Vim.halfRows(themeGrid.height, themeGrid.cellHeight) * columns);
    }

    Column {
        anchors.fill: parent

        Components.SearchHeader {
            id: header
            icon: ""
            placeholder: "Search themes..."
            showPlaceholder: themeSearch.text.length === 0
            info: root.filteredThemes.length + " themes"

            TextInput {
                id: themeSearch
                anchors.fill: parent
                verticalAlignment: TextInput.AlignVCenter
                color: Services.Colors.foreground
                font.family: picker.fontFamily
                font.pixelSize: Services.Ui.textTitle
                clip: true

                onTextChanged: picker.themeSelectedIndex = 0
                // Vim mode: keys go to the shared translator first (no-op while off).
                Keys.forwardTo: picker.vimForward
                Keys.onEscapePressed: picker.creatingTheme
                    ? (picker.creatingTheme = false) : picker.close()
                Keys.onReturnPressed: event => {
                    if (event.modifiers & Qt.ControlModifier) picker.applyPreview();
                    else root.activateSelected();
                }
                Keys.onLeftPressed: root.navThemes("left")
                Keys.onRightPressed: root.navThemes("right")
                Keys.onUpPressed: root.navThemes("up")
                Keys.onDownPressed: root.navThemes("down")
            }
        }

        GridView {
            id: themeGrid
            width: parent.width
            height: parent.height - header.height - (applyButton.visible ? applyButton.height : 0)
            leftMargin: 16
            rightMargin: 16
            topMargin: 12
            cellWidth: Math.floor((width - 32) / Math.max(1, Math.floor((width - 32) / 200)))
            cellHeight: 92
            clip: true
            currentIndex: picker.themeSelectedIndex
            model: root.gridModel
            boundsBehavior: Flickable.StopAtBounds

            delegate: Item {
                id: themeCell
                required property var modelData
                required property int index
                readonly property bool isAdd: modelData.add === true
                width: themeGrid.cellWidth
                height: themeGrid.cellHeight

                // In use = ✓ and an accent border; the keyboard cursor (which
                // hovering moves) = the shared selection treatment.
                Components.InteractiveListRow {
                    id: themeCard
                    anchors.fill: parent
                    anchors.margins: 6
                    radius: Services.Ui.radiusMd
                    readonly property bool current: !themeCell.isAdd && Services.Theme.currentSlug === themeCell.modelData.slug
                    tile: true
                    selected: themeCell.index === picker.themeSelectedIndex
                    idleColor: Services.Colors.color0
                    border.color: current ? Services.Colors.accent : Services.Colors.color8
                    border.width: current ? 2 : 1
                    onEntered: picker.themeSelectedIndex = themeCell.index
                    onClicked: {
                        picker.themeSelectedIndex = themeCell.index;
                        if (themeCell.isAdd) picker.openCreateTheme();
                        else picker.audition(themeCell.modelData.slug);
                    }

                    Column {
                        anchors.centerIn: parent
                        spacing: 2
                        visible: themeCell.isAdd
                        Text {
                            text: "＋"
                            anchors.horizontalCenter: parent.horizontalCenter
                            color: themeCard.selected ? Services.Colors.accent : Services.Colors.surfaceVariantText
                            font.family: picker.fontFamily
                            font.pixelSize: Services.Ui.px(26)
                        }
                        Text {
                            text: "New theme"
                            anchors.horizontalCenter: parent.horizontalCenter
                            color: themeCard.selected ? Services.Ui.menuSelectionText : Services.Colors.surfaceVariantText
                            font.family: picker.fontFamily
                            font.pixelSize: Services.Ui.textBody
                        }
                    }

                    Column {
                        anchors.fill: parent
                        anchors.margins: 12
                        spacing: 10
                        visible: !themeCell.isAdd

                        RowLayout {
                            width: parent.width
                            spacing: 8

                            Text {
                                textFormat: Text.PlainText
                                text: themeCell.isAdd ? "" : themeCell.modelData.name
                                color: themeCard.selected
                                    ? Services.Ui.menuSelectionText
                                    : Services.Colors.foreground
                                font.family: picker.fontFamily
                                font.pixelSize: Services.Ui.textSubtitle
                                font.bold: themeCard.current
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }

                            Text {
                                text: "✓"
                                visible: themeCard.current
                                color: Services.Colors.accent
                                font.pixelSize: Services.Ui.textSubtitleLarge
                                font.bold: true
                            }
                        }

                        Row {
                            spacing: 4
                            Repeater {
                                model: themeCell.isAdd ? [] : (themeCell.modelData.swatches || [])
                                delegate: Rectangle {
                                    required property string modelData
                                    width: 16; height: 16; radius: Services.Ui.radiusSm
                                    color: modelData
                                    border.width: 1
                                    border.color: Qt.rgba(0, 0, 0, 0.25)
                                }
                            }
                        }
                    }
                }
            }
        }

        Components.TextButton {
            id: applyButton
            objectName: "applyThemePreview"
            anchors.horizontalCenter: parent.horizontalCenter

            enabled: !!picker.previewSlug
            text: "Apply preview (Ctrl+Enter)"
            onClicked: picker.applyPreview()
        }
    }
}
