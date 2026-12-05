import QtQuick
import QtQuick.Layouts
import Qt.labs.folderlistmodel
import Quickshell
import "../../services" as Services
import "../../components" as Components
import "../../components/settings" as SettingsUi
import "../../lib" as Lib

/// Settings → Themes & wallpapers → Wallpapers: which monitor (target
/// picker), which folder (folder row), then the searchable picture grid.
/// A click / Enter puts the picture on the target or sends it to a look editor.
///
///   target                "*" (all monitors) or an output; the page owns it
///                         (a monitor click in the Now strip sets it)
///   targetPicked(output)  the picker (or a vanished monitor) changed it
///   clearSearch() → bool  Esc: empties the search; true if it had text
///   cancelEdit() → bool   Esc: closes the folder field; true if it was open
///   typeKey(key, text) → bool  type-to-search from the page zone
///   searchField           the search SettingField (vim mode's `/`)
///   stopsChanged()        its keyboard stops changed (the page refreshes)
///
/// Stops: target picker, folder row, search, the grid (KeyNavGrid).
Item {
    id: root

    property string target: "*"
    property bool choosingForLook: false
    property var wallpapers: Services.Wallpaper.current
    signal targetPicked(string output)
    signal picturePicked(string path)
    signal stopsChanged()
    onTargetChanged: {
        cancelEdit();
        stopsChanged();
    }

    /// The picked monitor's own folder, or the shared one.
    readonly property string wallpaperDir: Services.Wallpaper.dirFor(target)
    property var allWallpapers: []
    FolderListModel {
        id: folderModel
        folder: Services.Settings.ready ? "file://" + root.wallpaperDir : ""
        nameFilters: ["*.jpg", "*.jpeg", "*.png", "*.webp"]
        showDirs: false
        caseSensitive: false
        onFolderChanged: { root.allWallpapers = []; root.checkFolder(); }
        onStatusChanged: root.readFiles()
        onCountChanged: root.readFiles()
    }
    function readFiles() {
        if (folderModel.status !== FolderListModel.Ready) return;
        const out = [];
        for (let i = 0; i < folderModel.count; i++) out.push(folderModel.get(i, "fileName"));
        allWallpapers = out.sort((a, b) => a.toLowerCase().localeCompare(b.toLowerCase()));
    }
    /// FolderListModel lists a folder that doesn't exist as empty; ask.
    property bool folderMissing: false
    Lib.QueuedProcess {
        id: folderCheck
        onFinished: code => root.folderMissing = code !== 0
    }
    function checkFolder() {
        if (wallpaperDir) folderCheck.run(["test", "-d", wallpaperDir]);
    }

    /// The picture being applied, while it is.
    property string applying: ""
    readonly property string applyError: Services.Wallpaper.error
    readonly property var outputs: Quickshell.screens.slice().sort((a, b) => a.x - b.x || a.y - b.y)
        .map(screen => screen.name).filter(name => name)
    onOutputsChanged: if (target !== "*" && !outputs.includes(target)) targetPicked("*")
    /// A shared default can be overridden, so check each monitor for "All".
    readonly property var targetImages: (target === "*" && outputs.length > 0 ? outputs : [target])
        .map(output => wallpapers[output] ?? wallpapers["*"] ?? "")

    function applyWallpaper(filename) {
        if (!filename)
            return;
        const path = wallpaperDir + "/" + filename;
        if (choosingForLook) {
            picturePicked(path);
            return;
        }
        if (Services.Wallpaper.busy)
            return;
        applying = filename;
        Services.Wallpaper.set(path, target);
    }
    Connections {
        target: Services.Wallpaper
        function onUpdated() { root.applying = ""; }
    }
    Component.onCompleted: { Services.Wallpaper.refresh(); checkFolder(); }

    readonly property var filtered: Services.Fuzzy.filter(root.allWallpapers, search.text, name => name)
    // The cursor starts on the picture in use; a search starts it on the best match.
    function resetCursor() {
        grid.showIndex(search.text === "" ? Math.max(0, filtered.findIndex(isInUse)) : 0);
    }
    function isInUse(filename) {
        return targetImages.every(image => image
            && Services.Wallpaper.same(Services.Wallpaper.pathOf(image), wallpaperDir + "/" + filename));
    }
    onFilteredChanged: cursorReset.restart()
    onTargetImagesChanged: cursorReset.restart()

    Timer {
        id: cursorReset
        interval: 0
        onTriggered: root.resetCursor()
    }

    function typeKey(key, text) { return search.typeKey(key, text); }
    /// The search field (ThemePage.vimSearch puts the cursor on it).
    readonly property Components.SettingField searchField: search
    function clearSearch() {
        if (search.text === "")
            return false;
        search.text = "";
        return true;
    }
    function cancelEdit() { return folderRow.cancelEdit(); }

    ColumnLayout {
        anchors.fill: parent
        spacing: Services.Ui.spaceSm

        Components.SegmentedControl {
            Layout.fillWidth: true
            visible: root.outputs.length > 1
            onVisibleChanged: root.stopsChanged()
            label: "Apply to"
            labelWidth: Services.Ui.px(68)
            valueRole: "output"
            textRole: "name"
            model: [{ output: "*", name: "All monitors" }]
                .concat(root.outputs.map(output => ({ output: output, name: output })))
            currentValue: root.target
            onSelected: output => root.targetPicked(output)
        }

        Components.Prose {
            visible: root.outputs.length > 1 && root.target === "*"
            text: root.choosingForLook ? "Picking a wallpaper here replaces this look’s wallpapers on every monitor."
                : "Picking a wallpaper here replaces the wallpaper on every monitor."
        }

        WallpaperFolderRow {
            id: folderRow
            Layout.fillWidth: true
            target: root.target
            pictureCount: root.allWallpapers.length
            missing: root.folderMissing
            editable: !root.choosingForLook
            onEditingChanged: root.stopsChanged()
            onOwnFolderChanged: root.stopsChanged()
        }

        Components.SettingField {
            id: search
            Layout.fillWidth: true
            placeholder: "Search wallpapers"
            onCancelled: root.clearSearch()
        }

        Components.StatusLine {
            Layout.fillWidth: true
            kind: root.applyError ? "error" : "loading"
            text: root.choosingForLook ? "" : root.applyError || (root.applying ? "Applying " + root.applying + "…" : "")
        }

        // An empty folder vs a search with no matches (a missing folder is
        // the folder row's warning).
        Components.Prose {
            Layout.fillWidth: true
            visible: root.filtered.length === 0 && !root.folderMissing
            text: root.allWallpapers.length === 0
                ? (root.choosingForLook ? "This folder has no wallpapers. Set the folder in the Wallpapers tab."
                   : "This folder has no wallpapers. Add JPEG, PNG or WebP images, or choose another folder.")
                : "No picture matches \u201c" + search.text + "\u201d. Esc clears the search."
        }

        SettingsUi.KeyNavGrid {
            id: grid
            Layout.fillWidth: true
            Layout.fillHeight: true
            minCellWidth: Services.Ui.px(220)
            cellHeight: Math.round(cellWidth * 9 / 16) + Services.Ui.px(34)
            model: root.filtered
            onActivated: index => root.applyWallpaper(root.filtered[index])

            delegate: Item {
                id: cell
                required property string modelData
                required property int index
                width: grid.cellWidth
                height: grid.cellHeight

                // In use (or being applied) = an accent border; the keyboard
                // cursor (which hovering moves) = the shared selection treatment.
                Components.InteractiveListRow {
                    id: thumbnail
                    anchors.fill: parent
                    anchors.margins: Services.Ui.spaceXs
                    /// On the targeted monitor (or on all of them) now.
                    readonly property bool inUse: root.isInUse(cell.modelData)
                    readonly property bool marked: inUse || cell.modelData === root.applying
                    tile: true
                    radius: Services.Ui.radiusMd
                    selected: grid.selectionVisible && grid.selectedIndex === cell.index
                    idleColor: Services.Colors.color0
                    border.color: marked ? Services.Colors.accent : Services.Colors.outlineVariant
                    border.width: marked ? 2 : 1
                    onEntered: { grid.selectedIndex = cell.index; grid.pointerInCell = true; }
                    onClicked: grid.activated(cell.index)

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: Services.Ui.spaceXs
                        spacing: Services.Ui.spaceXs

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            color: Services.Colors.surfaceContainer
                            clip: true
                            Image {
                                id: thumb
                                anchors.fill: parent
                                source: "file://" + root.wallpaperDir + "/" + cell.modelData
                                sourceSize.width: cell.width * 2
                                sourceSize.height: Math.round(cell.width * 9 / 8)
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                            }
                            Components.StyledText {
                                anchors.centerIn: parent
                                visible: thumb.status === Image.Error
                                text: "Preview unavailable"
                                color: Services.Colors.surfaceVariantText
                                font.family: Services.Ui.uiFont
                                font.pixelSize: Services.Ui.textSmall
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.leftMargin: Services.Ui.spaceXs
                            Layout.rightMargin: Services.Ui.spaceXs
                            Layout.bottomMargin: Services.Ui.spaceXs
                            spacing: Services.Ui.spaceSm

                            Components.StyledText {
                                Layout.fillWidth: true
                                text: cell.modelData
                                color: thumbnail.selected ? Services.Ui.menuSelectionText : Services.Colors.foreground
                                font.family: Services.Ui.uiFont
                                font.pixelSize: Services.Ui.textBody
                                elide: Text.ElideMiddle
                            }
                            Components.StyledText {
                                visible: thumbnail.inUse
                                text: root.choosingForLook ? "In look" : "In use"
                                color: Services.Colors.accent
                                font.family: Services.Ui.uiFont
                                font.pixelSize: Services.Ui.textSmall
                                font.bold: true
                            }
                        }
                    }
                }
            }
        }
    }
}
