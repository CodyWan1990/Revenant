import QtQuick
import QtQuick.Layouts
import Qt.labs.folderlistmodel
import "../../services" as Services
import "../../components" as Components
import "../../components/settings" as SettingsUi
import "../../lib" as Lib

/// Settings → Themes & wallpapers → Wallpapers: which monitor (target
/// picker), which folder (folder row), then the searchable picture grid.
/// A click / Enter puts the picture on the target.
///
///   target                "*" (all monitors) or an output; the page owns it
///                         (a monitor click in the Now strip sets it)
///   targetPicked(output)  the picker (or a vanished monitor) changed it
///   clearSearch() → bool  Esc: empties the search; true if it had text
///   cancelEdit() → bool   Esc: closes the folder field; true if it was open
///   typeKey(key, text) → bool  type-to-search from the page zone (N2)
///   searchField           the search SettingField (vim mode's `/`)
///   stopsChanged()        its keyboard stops changed (the page refreshes)
///
/// Stops: target picker, folder row, search, the grid (KeyNavGrid).
Item {
    id: root

    property string target: "*"
    signal targetPicked(string output)
    signal stopsChanged()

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
    readonly property var outputs: Services.Settings.barOutputs
    onOutputsChanged: if (target !== "*" && !outputs.includes(target)) targetPicked("*")
    readonly property var current: Services.Wallpaper.current
    /// The image the picked target shows: its own, or the all-monitors one.
    readonly property string targetImage: target === "*" ? (current["*"] ?? "") : Services.Wallpaper.imageOn(target)

    function applyWallpaper(filename) {
        if (Services.Wallpaper.busy || !filename)
            return;
        applying = filename;
        Services.Wallpaper.set(wallpaperDir + "/" + filename, target);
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
        return targetImage.replace(/\/+/g, "/") === (wallpaperDir + "/" + filename).replace(/\/+/g, "/");
    }
    onFilteredChanged: Qt.callLater(resetCursor)
    onTargetImageChanged: Qt.callLater(resetCursor)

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

        MonitorTargetPicker {
            Layout.fillWidth: true
            visible: root.outputs.length > 1
            onVisibleChanged: root.stopsChanged()
            target: root.target
            onPicked: output => root.targetPicked(output)
        }

        WallpaperFolderRow {
            id: folderRow
            Layout.fillWidth: true
            target: root.target
            pictureCount: root.allWallpapers.length
            missing: root.folderMissing
            onEditingChanged: root.stopsChanged()
        }

        Components.SettingField {
            id: search
            Layout.fillWidth: true
            placeholder: "Search " + root.allWallpapers.length + " pictures, or just start typing"
        }

        Components.StatusLine {
            Layout.fillWidth: true
            kind: root.applyError ? "error" : "loading"
            text: root.applyError || (root.applying ? "Applying " + root.applying + "…" : "")
        }

        // An empty folder vs a search with no matches (a missing folder is
        // the folder row's warning).
        Components.Prose {
            visible: root.filtered.length === 0 && !root.folderMissing
            text: root.allWallpapers.length === 0
                ? "No pictures in " + folderRow.shownDir + " yet. Put .jpg or .png files there, or press Change… to pick another folder."
                : "No picture matches \u201c" + search.text + "\u201d. Esc clears the search."
        }

        SettingsUi.KeyNavGrid {
            id: grid
            Layout.fillWidth: true
            Layout.fillHeight: true
            minCellWidth: Services.Ui.px(220)
            cellHeight: Math.round(cellWidth * 9 / 16) + Services.Ui.px(32)
            model: root.filtered
            onActivated: index => root.applyWallpaper(root.filtered[index])

            delegate: Item {
                id: cell
                required property string modelData
                required property int index
                width: grid.cellWidth
                height: grid.cellHeight

                // In use (or being applied) = ✓ and an accent border; the keyboard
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

                    Column {
                        anchors.fill: parent
                        anchors.margins: Services.Ui.spaceXs
                        spacing: Services.Ui.spaceXs

                        // Loading: a plain block with an outline (no alpha overlay).
                        Rectangle {
                            width: parent.width
                            height: parent.height - name.height - parent.spacing
                            color: Services.Colors.color0
                            border.color: Services.Colors.outlineVariant
                            border.width: thumb.status === Image.Ready ? 0 : 1
                            Image {
                                id: thumb
                                anchors.fill: parent
                                source: "file://" + root.wallpaperDir + "/" + cell.modelData
                                sourceSize.width: 300
                                sourceSize.height: 180
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                            }
                        }

                        Text {
                            id: name
                            textFormat: Text.PlainText
                            width: parent.width
                            text: (thumbnail.inUse ? "\uf00c " : "") + cell.modelData
                            color: thumbnail.selected ? Services.Ui.menuSelectionText : Services.Colors.foreground
                            font.family: Services.Ui.monoFont
                            font.pixelSize: Services.Ui.textCaption
                            elide: Text.ElideMiddle
                            horizontalAlignment: Text.AlignHCenter
                        }
                    }
                }
            }
        }
    }
}
