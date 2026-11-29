import QtQuick
import QtQuick.Layouts
import "../../services" as Services
import "../../components" as Components
import "../../components/settings" as SettingsUi
import "../../components/appearance" as AppearanceUi

/// Settings → Themes & wallpapers → Colours: every colour theme as a card,
/// with a search and an All / Dark / Light / Mine filter. Click or Enter
/// applies the theme (the cursor moving never does: every apply runs all
/// theme hooks); the page stays, the whole shell is the preview.
/// The quick theme picker panel still uses ThemesView (until it moves to
/// ThemeCard too).
///
///   filter                "all" | "dark" | "light" | "mine"
///   clearSearch() → bool  Esc: empties the search; true if it had text
///   typeKey(key, text) → bool
///                         type-to-search from the page zone (printable text
///                         appends, Backspace deletes); true when taken
///   searchField           the search SettingField (vim mode's `/`)
///   stopsChanged()        the set of keyboard stops changed (the page refreshes)
///
/// Stops: search field, filter, the grid (KeyNavGrid). The grid stays a stop
/// while it is empty (no match), so the cursor doesn't jump.
Item {
    id: root

    property string filter: "all"
    signal stopsChanged()

    readonly property int mineCount: Services.Theme.themes.filter(t => t.userFile).length
    onMineCountChanged: if (filter === "mine" && mineCount === 0) filter = "all"
    readonly property string query: search.text
    /// The themes `filter` keeps.
    readonly property var kept: Services.Theme.themes.filter(t =>
        filter === "dark" ? t.dark : filter === "light" ? !t.dark : filter === "mine" ? t.userFile : true)
    /// What the grid shows: 8 skeletons while the list loads; the kept themes
    /// matching the search (a theme's light/dark counts as a word, so "light"
    /// finds them); "+ New theme" last while not searching.
    readonly property var cards: Services.Theme.loading && Services.Theme.themes.length === 0
        ? Array.from({ length: 8 }, () => ({ skeleton: true }))
        : query !== "" ? Services.Fuzzy.filter(kept, query, t => t.name + (t.dark ? " dark" : " light"))
        : kept.concat([{ add: true }])

    function typeKey(key, text) { return search.typeKey(key, text); }
    /// The search field (ThemePage.vimSearch puts the cursor on it).
    readonly property Components.SettingField searchField: search
    function clearSearch() {
        if (search.text === "")
            return false;
        search.text = "";
        return true;
    }

    // The cursor starts on the theme in use; a search starts it on the best match.
    function resetCursor() {
        grid.showIndex(query !== "" ? 0 : Math.max(0, cards.findIndex(c => c.slug === Services.Theme.currentSlug)));
    }
    onCardsChanged: Qt.callLater(resetCursor)

    function apply(index) {
        const card = cards[index];
        // Phase 4 opens the builder inline; until then it lives in the quick
        // theme picker panel.
        if (card?.add) Services.Actions.themePicker();
        else if (card?.slug && (card.swatches ?? []).length >= 8) Services.Theme.apply(card.slug);
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: Services.Ui.spaceMd

        RowLayout {
            Layout.fillWidth: true
            spacing: Services.Ui.spaceMd

            Components.SettingField {
                id: search
                Layout.fillWidth: true
                placeholder: "Search " + Services.Theme.themes.length + " themes, or just start typing"
            }
            Components.SegmentedControl {
                Layout.preferredWidth: Services.Ui.px(root.mineCount > 0 ? 400 : 300)
                labelWidth: 0
                valueRole: "value"
                textRole: "text"
                model: [{ value: "all", text: "All " + Services.Theme.themes.length },
                        { value: "dark", text: "Dark " + Services.Theme.darkCount },
                        { value: "light", text: "Light " + Services.Theme.lightCount }]
                    .concat(root.mineCount > 0 ? [{ value: "mine", text: "Mine " + root.mineCount }] : [])
                currentValue: root.filter
                onSelected: value => root.filter = value
            }
            Row {
                spacing: Services.Ui.spaceXs
                Components.StyledText {
                    text: "Enter"
                    color: Services.Colors.surfaceVariantText
                    font.pixelSize: Services.Ui.textCaption
                }
                Components.StyledText {
                    text: "applies · Back undoes"
                    color: Services.Colors.surfaceVariantText
                    font.family: Services.Ui.uiFont
                    font.pixelSize: Services.Ui.textCaption
                }
            }
        }

        SettingsUi.KeyNavGrid {
            id: grid
            Layout.fillWidth: true
            Layout.fillHeight: true
            cellHeight: Services.Ui.px(160)
            model: root.cards
            onActivated: index => root.apply(index)

            delegate: Item {
                id: cell
                required property var modelData
                required property int index
                readonly property bool selected: grid.selectionVisible && grid.selectedIndex === index
                width: grid.cellWidth
                height: grid.cellHeight

                AppearanceUi.ThemeCard {
                    anchors.fill: parent
                    anchors.margins: Services.Ui.spaceXs
                    visible: !cell.modelData.add && !cell.modelData.skeleton
                    theme: cell.modelData
                    current: cell.modelData.slug === Services.Theme.currentSlug
                    showLightTag: root.filter === "all"
                    selected: cell.selected
                    onEntered: { grid.selectedIndex = cell.index; grid.pointerInCell = true; }
                    onClicked: grid.activated(cell.index)
                }
                // "+ New theme": the tile states of a card, without a preview.
                Components.InteractiveListRow {
                    anchors.fill: parent
                    anchors.margins: Services.Ui.spaceXs
                    visible: cell.modelData.add === true
                    tile: true
                    radius: Services.Ui.radiusMd
                    idleColor: Services.Colors.color0
                    border.color: Services.Colors.outlineVariant
                    border.width: 1
                    selected: cell.selected
                    onEntered: { grid.selectedIndex = cell.index; grid.pointerInCell = true; }
                    onClicked: grid.activated(cell.index)
                    Column {
                        anchors.centerIn: parent
                        spacing: Services.Ui.spaceXs
                        Components.StyledText {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "+"
                            color: cell.selected ? Services.Ui.menuSelectionText : Services.Colors.surfaceVariantText
                            font.pixelSize: Services.Ui.textHeading
                        }
                        Components.StyledText {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: "New theme"
                            color: cell.selected ? Services.Ui.menuSelectionText : Services.Colors.surfaceVariantText
                            font.family: Services.Ui.uiFont
                            font.pixelSize: Services.Ui.textBody
                        }
                    }
                }
                // Loading: a card's outline, no spinner.
                Rectangle {
                    anchors.fill: parent
                    anchors.margins: Services.Ui.spaceXs
                    visible: cell.modelData.skeleton === true
                    radius: Services.Ui.radiusMd
                    color: Services.Colors.color0
                    border.color: Services.Colors.outlineVariant
                    border.width: 1
                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: Services.Ui.spaceSm
                        anchors.bottomMargin: Services.Ui.px(34)
                        color: Services.Colors.outlineVariant
                    }
                }
            }

            Components.Prose {
                x: Services.Ui.spaceXs
                y: Services.Ui.spaceSm
                visible: grid.count === 0 && root.query !== ""
                text: "No theme matches \u201c" + root.query + "\u201d. Esc clears the search."
            }
        }
    }
}
