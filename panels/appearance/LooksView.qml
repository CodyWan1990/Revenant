import QtQuick
import QtQuick.Layouts
import "../../services" as Services
import "../../components" as Components
import "../../components/appearance" as AppearanceUi
import "../../components/settings" as SettingsUi

/// Settings → Themes & wallpapers → Looks: the saved looks (theme presets:
/// colours + each monitor's wallpaper + optionally a bar layout) as picture
/// tiles. Click / Enter applies one (Theme.applyPreset). Everything else
/// about a look is in its Edit drawer (LookEditor), docked under the grid.
///
///   editingId              the look whose drawer is open, "" for none
///   closeEditor() → bool   Esc: disarms Delete or closes the drawer
///   stopsChanged()         the drawer opened / closed (the page refreshes stops)
///   editorOpened(item)     E opened the drawer: the page puts the cursor on
///                          `item`, the drawer's first stop
///
/// Keys on the grid (KeyNavGrid extraKeys): E opens / closes Edit, Delete
/// arms delete on the tile, a second Delete or Enter confirms; moving the
/// cursor, leaving the grid, Esc or a click disarms (a click on an armed
/// tile applies it, never deletes).
///
/// Decision (tech): the drawer docks under the whole grid instead of under the
/// tile's row (a GridView can't open a gap between rows); the grid scrolls the
/// edited tile into view above it.
Item {
    id: root

    property string editingId: ""
    /// The look whose Delete was pressed once on the grid, "" for none.
    property string armedId: ""
    signal stopsChanged()
    signal editorOpened(Item item)
    onEditingIdChanged: {
        revealEditor.stop();
        choosingWallpaper = false;
        stopsChanged();
    }

    readonly property var presets: Services.Settings.themePresets ?? []
    readonly property var editing: presets.find(p => p.id === editingId) ?? null
    onEditingChanged: if (editingId && !editing) editingId = ""
    property bool choosingWallpaper: false
    readonly property var wallpaperChooser: wallpaperPicker.item
    readonly property var searchField: wallpaperChooser?.searchField ?? null
    readonly property real minimumHeight: editing && !choosingWallpaper
        ? editor.implicitHeight + grid.cellHeight + Services.Ui.spaceMd : 0

    Timer {
        id: revealEditor
        interval: Services.Ui.durOpen
        onTriggered: if (root.editing && !root.choosingWallpaper) root.editorOpened(editor.wallpaperStop)
    }

    function finishWallpaper() {
        choosingWallpaper = false;
        revealEditor.restart();
    }

    function saveWallpaper(path, output) {
        if (!editing)
            return;
        // A shared choice replaces individual ones, as in the Wallpapers tab.
        const pictures = output === "*" ? {} : Object.assign({}, editor.wallpapers);
        if (path) pictures[output] = path;
        else delete pictures[output];
        Services.Settings.saveThemePreset(Object.assign({}, editing, {
            wallpapers: Object.keys(pictures).length ? Services.Wallpaper.compact(pictures) : ""
        }));
        finishWallpaper();
    }

    function closeEditor() {
        if (choosingWallpaper) {
            if (searchField?.text)
                searchField.text = "";
            else
                finishWallpaper();
            return true;
        }
        if (armedId) {
            armedId = "";
            return true;
        }
        if (!editingId) return false;
        editingId = "";
        return true;
    }

    function extraKey(key, index) {
        const preset = presets[index];
        if (!preset)
            return;
        if (key === Qt.Key_E) {
            armedId = "";
            editingId = editingId === preset.id ? "" : preset.id;
            if (editingId)
                editorOpened(editor.firstStop);
        } else if (key === Qt.Key_Delete) {
            if (armedId === preset.id) {
                armedId = "";
                Services.Settings.removeThemePreset(preset.id);
            } else {
                armedId = preset.id;
            }
        }
    }

    function activate(index) {
        const preset = presets[index];
        if (!preset)
            return;
        if (armedId === preset.id) {
            armedId = "";
            Services.Settings.removeThemePreset(preset.id);
            return;
        }
        Services.Theme.applyPreset(preset.id);
    }

    ColumnLayout {
        anchors.fill: parent
        visible: !root.choosingWallpaper
        spacing: Services.Ui.spaceMd

        Rectangle {
            visible: root.presets.length === 0
            Layout.fillWidth: true
            implicitHeight: emptyState.implicitHeight + Services.Ui.spaceXl * 2
            radius: Services.Ui.radiusMd
            color: Services.Colors.surfaceContainerLow
            border.color: Services.Colors.outlineVariant
            border.width: 1

            Column {
                id: emptyState
                anchors.centerIn: parent
                width: Math.min(parent.width - Services.Ui.spaceXl * 2, Services.Ui.proseWidth)
                spacing: Services.Ui.spaceXs

                Components.StyledText {
                    text: "No saved looks yet"
                    font.family: Services.Ui.uiFont
                    font.pixelSize: Services.Ui.textSubtitle
                    font.bold: true
                }
                Components.Prose {
                    text: "Use Save as look above to save your current colours and wallpapers together."
                }
            }
        }

        SettingsUi.KeyNavGrid {
            id: grid
            Layout.fillHeight: true
            Layout.fillWidth: true
            minCellWidth: Services.Ui.px(220)
            visible: root.presets.length > 0
            onVisibleChanged: root.stopsChanged()
            cellHeight: Math.round(cellWidth * 9 / 16) + Services.Ui.px(48)
            model: root.presets
            extraKeys: [Qt.Key_E, Qt.Key_Delete]
            onExtraKeyPressed: (key, index) => root.extraKey(key, index)
            onActivated: index => root.activate(index)
            onSelectedIndexChanged: root.armedId = ""
            onCursorChanged: if (!cursor) root.armedId = ""
            // The drawer opening shrinks the grid: keep the edited tile in view.
            onHeightChanged: if (root.editingId) positionViewAtIndex(selectedIndex, GridView.Contain)

            delegate: Item {
                id: cell
                required property var modelData
                required property int index
                width: grid.cellWidth
                height: grid.cellHeight

                AppearanceUi.LookTile {
                    anchors.fill: parent
                    anchors.margins: Services.Ui.spaceXs
                    preset: cell.modelData
                    active: Services.Theme.activePreset?.id === cell.modelData.id
                    editing: root.editingId === cell.modelData.id
                    armed: root.armedId === cell.modelData.id
                    selected: grid.selectionVisible && grid.selectedIndex === cell.index
                    onEntered: { grid.selectedIndex = cell.index; grid.pointerInCell = true; }
                    // Only the keyboard confirms an armed Delete.
                    onClicked: { root.armedId = ""; grid.activated(cell.index); }
                    onEditRequested: {
                        root.armedId = "";
                        grid.showIndex(cell.index);
                        root.editingId = root.editingId === cell.modelData.id ? "" : cell.modelData.id;
                        if (root.editingId)
                            revealEditor.restart();
                    }
                }
            }
        }

        Item { Layout.fillHeight: true; visible: !grid.visible }

        LookEditor {
            id: editor
            Layout.fillWidth: true
            // Opens with a short reveal inside the page; the window keeps its size.
            Layout.preferredHeight: root.editing !== null ? implicitHeight : 0
            Behavior on Layout.preferredHeight { NumberAnimation { duration: Services.Ui.durFast } }
            clip: true
            visible: root.editing !== null || Layout.preferredHeight > 0
            readonly property bool keyNavSkip: root.editing === null
            preset: root.editing ?? ({})
            index: root.presets.findIndex(p => p.id === root.editingId)
            count: root.presets.length
            onCloseRequested: root.editingId = ""
            onChooseWallpaper: root.choosingWallpaper = true
            onThemeExpanded: item => root.editorOpened(item)
        }
    }

    Loader {
        id: wallpaperPicker
        anchors.fill: parent
        active: root.choosingWallpaper
        onLoaded: root.editorOpened(root.searchField)
        sourceComponent: ColumnLayout {
            id: picker
            property string output: "*"
            readonly property Item searchField: gallery.searchField
            spacing: Services.Ui.spaceSm

            RowLayout {
                Layout.fillWidth: true
                spacing: Services.Ui.spaceSm

                Components.TextButton {
                    text: "Back to look"
                    fontFamily: Services.Ui.uiFont
                    onClicked: root.finishWallpaper()
                }
                Components.StyledText {
                    Layout.fillWidth: true
                    text: "Wallpaper for " + (root.editing?.name ?? "")
                    font.family: Services.Ui.uiFont
                    font.pixelSize: Services.Ui.textSubtitle
                    font.bold: true
                    elide: Text.ElideRight
                }
                Components.TextButton {
                    visible: picker.output === "*" ? Object.keys(editor.wallpapers).length > 0
                        : !!editor.wallpapers[picker.output]
                    text: picker.output === "*" ? "Keep current wallpapers"
                        : editor.wallpapers["*"] ? "Use shared wallpaper" : "Keep current wallpaper"
                    fontFamily: Services.Ui.uiFont
                    onClicked: root.saveWallpaper("", picker.output)
                }
            }

            WallpapersView {
                id: gallery
                Layout.fillWidth: true
                Layout.fillHeight: true
                choosingForLook: true
                target: picker.output
                wallpapers: editor.wallpapers
                onTargetPicked: output => picker.output = output
                onPicturePicked: path => root.saveWallpaper(path, picker.output)
                onStopsChanged: root.stopsChanged()
            }
        }
    }
}
