import QtQuick
import QtQuick.Layouts
import "../../services" as Services
import "../../components" as Components
import "../../components/settings" as SettingsUi

/// Settings → Themes & wallpapers → Looks: the saved looks (theme presets:
/// colours + each monitor's wallpaper + optionally a bar layout) as picture
/// tiles. Click / Enter applies one (Theme.applyPreset). Everything else
/// about a look is in its Edit drawer (LookEditor), docked under the grid.
///
///   editingId              the look whose drawer is open, "" for none
///   closeEditor() → bool   Esc: drops the new look's name field, an armed
///                          Delete or the drawer, in that order; true if
///                          there was one
///   stopsChanged()         the drawer opened / closed (the page refreshes stops)
///   editorOpened(item)     E opened the drawer: the page puts the cursor on
///                          `item`, the drawer's first stop
///
/// Keys on the grid (KeyNavGrid extraKeys): E opens / closes Edit, Delete
/// arms delete on the tile, a second Delete or Enter confirms; moving the
/// cursor, leaving the grid, Esc or a click disarms (a click on an armed
/// tile applies it, never deletes). The last tile is "+ Save current
/// look" (inline name field).
///
/// Decision (tech): the drawer docks under the whole grid instead of under the
/// tile's row (a GridView can't open a gap between rows); the grid scrolls the
/// edited tile into view above it.
Item {
    id: root

    property string editingId: ""
    /// The look whose Delete was pressed once on the grid, "" for none.
    property string armedId: ""
    /// The "+ Save current look" tile shows its name field.
    property bool naming: false
    signal stopsChanged()
    signal editorOpened(Item item)
    onEditingIdChanged: stopsChanged()

    readonly property var presets: Services.Settings.themePresets ?? []
    readonly property var editing: presets.find(p => p.id === editingId) ?? null
    onEditingChanged: if (editingId && !editing) editingId = ""
    /// Columns the grid would have at full width (the empty state's tile width).
    readonly property int fullColumns: Math.max(1, Math.floor(width / grid.minCellWidth))

    function closeEditor() {
        if (naming) {
            naming = false;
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

    /// E and Delete on the grid (see the header). The add tile takes neither.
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
        if (!preset) {
            naming = true;
            return;
        }
        if (armedId === preset.id) {
            armedId = "";
            Services.Settings.removeThemePreset(preset.id);
            return;
        }
        Services.Theme.applyPreset(preset.id);
    }

    function saveNew(name) {
        if (Services.Theme.saveCurrentPreset(name))
            naming = false;
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: Services.Ui.spaceMd

        RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            spacing: 0

            // No looks yet: say what one is, beside the Save tile.
            Rectangle {
                visible: root.presets.length === 0
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignTop
                Layout.preferredHeight: grid.cellHeight - Services.Ui.spaceXs * 2
                Layout.margins: Services.Ui.spaceXs
                radius: Services.Ui.radiusMd
                color: Services.Colors.surfaceContainerLow
                border.color: Services.Colors.outlineVariant
                border.width: 1
                Components.Prose {
                    anchors.centerIn: parent
                    width: Math.min(parent.width - Services.Ui.spaceXl * 2, Services.Ui.proseWidth)
                    text: "A look keeps your colours and the wallpaper on each monitor together. "
                        + "Set them up in Colours and Wallpapers, then press Save as look."
                }
            }

            SettingsUi.KeyNavGrid {
                id: grid
                Layout.fillHeight: true
                Layout.fillWidth: root.presets.length > 0
                Layout.preferredWidth: root.presets.length > 0 ? -1 : Math.floor(root.width / root.fullColumns)
                cellHeight: Math.round(cellWidth * 9 / 16) + Services.Ui.px(48)
                model: root.presets.concat([{ add: true }])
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
                    readonly property bool selected: grid.selectionVisible && grid.selectedIndex === index
                    width: grid.cellWidth
                    height: grid.cellHeight

                    LookTile {
                        anchors.fill: parent
                        anchors.margins: Services.Ui.spaceXs
                        visible: !cell.modelData.add
                        preset: cell.modelData
                        active: Services.Theme.activePreset?.id === cell.modelData.id
                        editing: root.editingId === cell.modelData.id
                        armed: root.armedId === cell.modelData.id
                        selected: cell.selected
                        onEntered: { grid.selectedIndex = cell.index; grid.pointerInCell = true; }
                        // Only the keyboard confirms an armed Delete.
                        onClicked: { root.armedId = ""; grid.activated(cell.index); }
                        onEditRequested: {
                            root.armedId = "";
                            root.editingId = root.editingId === cell.modelData.id ? "" : cell.modelData.id;
                        }
                    }
                    // "+ Save current look": the tile states of a look; Enter
                    // or a click shows a name field inside it.
                    Components.InteractiveListRow {
                        id: addTile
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
                        onClicked: if (!root.naming) grid.activated(cell.index)

                        Column {
                            anchors.centerIn: parent
                            visible: !root.naming
                            spacing: Services.Ui.spaceXs
                            Components.StyledText {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "+"
                                color: cell.selected ? Services.Ui.menuSelectionText : Services.Colors.surfaceVariantText
                                font.pixelSize: Services.Ui.textHeading
                            }
                            Components.StyledText {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "Save current look"
                                color: cell.selected ? Services.Ui.menuSelectionText : Services.Colors.surfaceVariantText
                                font.family: Services.Ui.uiFont
                                font.pixelSize: Services.Ui.textBody
                            }
                        }
                        Column {
                            anchors.centerIn: parent
                            width: parent.width - Services.Ui.spaceLg * 2
                            visible: root.naming
                            spacing: Services.Ui.spaceSm
                            Components.StyledText {
                                text: "Name this look"
                                color: Services.Colors.foreground
                                font.family: Services.Ui.uiFont
                                font.pixelSize: Services.Ui.textBody
                            }
                            Components.SettingField {
                                id: newName
                                width: parent.width
                                placeholder: "e.g. Night drive"
                                onSubmitted: value => root.saveNew(value)
                                onCancelled: root.naming = false
                            }
                            Components.StyledText {
                                width: parent.width
                                text: "Enter saves · Esc cancels"
                                color: Services.Colors.surfaceVariantText
                                font.pixelSize: Services.Ui.textCaption
                                elide: Text.ElideRight
                            }
                        }
                        Connections {
                            target: root
                            function onNamingChanged() {
                                if (!cell.modelData.add) return;
                                newName.text = "";
                                if (root.naming) newName.keyActivate();
                            }
                        }
                    }
                }
            }
        }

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
        }
    }
}
