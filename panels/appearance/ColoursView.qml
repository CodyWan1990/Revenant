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
/// Stops: search field, filter, New theme, the grid (KeyNavGrid). The grid
/// stays a stop while it is empty (no match), so the cursor doesn't jump.
Item {
    id: root

    property string filter: "all"
    readonly property int mineCount: Services.Theme.themes.filter(t => t.userFile).length
    onMineCountChanged: if (filter === "mine" && mineCount === 0) filter = "all"
    readonly property string query: search.text
    /// The themes `filter` keeps.
    readonly property var kept: Services.Theme.themes.filter(t =>
        filter === "dark" ? t.dark : filter === "light" ? !t.dark : filter === "mine" ? t.userFile : true)
    /// The kept themes matching the search, or skeletons while loading.
    readonly property var cards: Services.Theme.loading && Services.Theme.themes.length === 0
        ? Array.from({ length: 8 }, () => ({ skeleton: true }))
        : Services.Fuzzy.filter(kept, query, t => t.name + (t.dark ? " dark" : " light"))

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
        if (card?.slug && (card.swatches ?? []).length >= 8)
            Services.Theme.apply(card.slug);
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: Services.Ui.spaceMd

        GridLayout {
            id: toolbar
            Layout.fillWidth: true
            columns: root.width >= Services.Ui.px(620) ? 3 : 2
            columnSpacing: Services.Ui.spaceSm
            rowSpacing: Services.Ui.spaceSm

            Components.SettingField {
                id: search
                Layout.fillWidth: true
                Layout.columnSpan: toolbar.columns === 2 ? 2 : 1
                placeholder: "Search themes"
                onCancelled: root.clearSearch()
            }
            Components.SegmentedControl {
                Layout.fillWidth: toolbar.columns === 2
                Layout.preferredWidth: Services.Ui.px(root.mineCount > 0 ? 336 : 252)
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
            SettingsUi.PrimaryButton {
                text: "+ New theme"
                onClicked: Services.Actions.createTheme()
            }
        }

        SettingsUi.KeyNavGrid {
            id: grid
            Layout.fillWidth: true
            Layout.fillHeight: true
            minCellWidth: Services.Ui.px(220)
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
                    visible: !cell.modelData.skeleton
                    theme: cell.modelData
                    current: cell.modelData.slug === Services.Theme.currentSlug
                    showLightTag: root.filter === "all"
                    selected: cell.selected
                    onEntered: { grid.selectedIndex = cell.index; grid.pointerInCell = true; }
                    onClicked: grid.activated(cell.index)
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
