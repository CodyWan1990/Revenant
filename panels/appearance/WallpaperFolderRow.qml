import QtQuick
import QtQuick.Layouts
import "../../services" as Services
import "../../components" as Components

/// The folder the Wallpapers grid lists, in the Wallpapers tab: the shared
/// one, or the targeted monitor's own (Settings.wallpaperDirs). Shown as
/// its path and image count with Change folder…, which swaps the text
/// for a path field (Enter saves, Esc cancels).
///
///   target                 "*" or an output name (as WallpapersView)
///   pictureCount           how many pictures the grid found there
///   missing                the owner found no such folder
///   editing                the path field is showing
///   cancelEdit() → bool    Esc: hides the field without saving; true if shown
///   startEdit(forTarget)   show the field (Change folder… / Use own folder…)
///
/// Change folder… edits the monitor's own folder when it has one, or the
/// shared one. "Use own folder…" gives the targeted monitor its own.
/// Saving goes through Settings.setWallpaperDir(output, dir); "~" means home.
Item {
    id: root

    property string target: "*"
    property int pictureCount: 0
    property bool missing: false
    property bool editable: true
    property bool editing: false
    /// Whose folder the field saves to: "*" (shared) or an output.
    property string editTarget: "*"
    readonly property string dir: Services.Wallpaper.dirFor(target)
    readonly property bool ownFolder: target !== "*" && !!Services.Settings.wallpaperDirs[target]
    /// `dir` with the home folder written as ~.
    readonly property string shownDir: dir.indexOf(Services.Paths.home + "/") === 0
        ? "~" + dir.slice(Services.Paths.home.length) : dir

    function cancelEdit() {
        if (!editing)
            return false;
        folderField.text = shownDir;
        editing = false;
        return true;
    }
    function startEdit(forTarget) {
        editTarget = forTarget;
        folderField.text = shownDir;
        editing = true;
        folderField.keyActivate();
    }
    function save(value) {
        const path = value.trim().replace(/^~(?=\/|$)/, Services.Paths.home).replace(/\/+$/, "");
        if (path)
            Services.Settings.setWallpaperDir(editTarget, path);
        editing = false;
    }

    width: parent ? parent.width : 0
    implicitHeight: column.implicitHeight

    ColumnLayout {
        id: column
        width: parent.width
        spacing: Services.Ui.spaceXs

        RowLayout {
            Layout.fillWidth: true
            spacing: Services.Ui.spaceSm

            ColumnLayout {
                visible: !root.editing
                Layout.fillWidth: true
                spacing: Services.Ui.spaceXs

                Components.StyledText {
                    Layout.fillWidth: true
                    text: (root.ownFolder ? "Monitor folder" : "Wallpaper folder") + " · "
                        + root.pictureCount + (root.pictureCount === 1 ? " image" : " images")
                    color: Services.Colors.surfaceVariantText
                    font.family: Services.Ui.uiFont
                    font.pixelSize: Services.Ui.textSmall
                    font.bold: true
                    elide: Text.ElideRight
                }
                Components.StyledText {
                    Layout.fillWidth: true
                    text: root.shownDir
                    color: Services.Colors.foreground
                    font.pixelSize: Services.Ui.textBody
                    elide: Text.ElideMiddle
                }
            }
            Components.SettingField {
                id: folderField
                visible: root.editing
                Layout.fillWidth: true
                placeholder: "~/Pictures/Wallpapers"
                onSubmitted: value => root.save(value)
                onCancelled: root.cancelEdit()
            }
            Components.TextButton {
                visible: root.editable && !root.editing
                text: "Change folder…"
                fontFamily: Services.Ui.uiFont
                onClicked: root.startEdit(root.ownFolder ? root.target : "*")
            }
            Components.TextButton {
                visible: root.editable && !root.editing && root.target !== "*" && !root.ownFolder
                text: "Use own folder…"
                fontFamily: Services.Ui.uiFont
                onClicked: root.startEdit(root.target)
            }
            Components.TextButton {
                visible: root.editable && !root.editing && root.ownFolder
                text: "Use shared folder"
                fontFamily: Services.Ui.uiFont
                onClicked: Services.Settings.setWallpaperDir(root.target, "")
            }
            Components.TextButton {
                visible: root.editing
                text: "Cancel"
                fontFamily: Services.Ui.uiFont
                onClicked: root.cancelEdit()
            }
        }

        Components.StatusLine {
            Layout.fillWidth: true
            kind: "warn"
            text: root.missing && !root.editing ? "That folder doesn't exist" : ""
        }
    }
}
