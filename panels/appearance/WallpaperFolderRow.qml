import QtQuick
import QtQuick.Layouts
import "../../services" as Services
import "../../components" as Components

/// The folder the Wallpapers grid lists, in the Wallpapers tab: the shared
/// one, or the targeted monitor's own (Settings.wallpaperDirs). Shown as
/// "~/Pictures/Wallpapers · 72 pictures" with Change…, which swaps the text
/// for a path field (Enter saves, Esc cancels).
///
///   target                 "*" or an output name (as WallpapersView)
///   pictureCount           how many pictures the grid found there
///   missing                the owner found no such folder
///   editing                the path field is showing
///   cancelEdit() → bool    Esc: hides the field without saving; true if shown
///   startEdit(forTarget)   show the field (Change… / Use its own folder…)
///
/// Change… edits the folder being listed: the monitor's own when it has one,
/// else the shared one. "Use its own folder…" gives the targeted monitor one.
/// Saving goes through Settings.setWallpaperDir(output, dir); "~" means home.
/// No file dialog (decision D8): the typed path behind Change… is the picker.
Item {
    id: root

    property string target: "*"
    property int pictureCount: 0
    property bool missing: false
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

            Components.StyledText {
                visible: !root.editing
                Layout.maximumWidth: implicitWidth
                Layout.fillWidth: true
                text: root.shownDir
                color: Services.Colors.foreground
                font.pixelSize: Services.Ui.textBody
                elide: Text.ElideMiddle
            }
            Components.StyledText {
                visible: !root.editing
                text: "· " + root.pictureCount + (root.pictureCount === 1 ? " picture" : " pictures")
                    + (root.ownFolder ? " · this monitor's own folder" : "")
                color: Services.Colors.surfaceVariantText
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textSmall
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
                visible: !root.editing
                text: "Change…"
                fontFamily: Services.Ui.uiFont
                onClicked: root.startEdit(root.ownFolder ? root.target : "*")
            }
            Components.TextButton {
                visible: !root.editing && root.target !== "*" && !root.ownFolder
                text: "Use its own folder…"
                fontFamily: Services.Ui.uiFont
                onClicked: root.startEdit(root.target)
            }
            Components.TextButton {
                visible: !root.editing && root.ownFolder
                text: "Use the shared folder"
                fontFamily: Services.Ui.uiFont
                onClicked: Services.Settings.setWallpaperDir(root.target, "")
            }
            Components.TextButton {
                visible: root.editing
                text: "Cancel"
                fontFamily: Services.Ui.uiFont
                onClicked: root.cancelEdit()
            }
            Item { Layout.fillWidth: true; visible: !root.editing }
        }

        Components.StatusLine {
            Layout.fillWidth: true
            kind: "warn"
            text: root.missing && !root.editing ? "That folder doesn't exist" : ""
        }
    }
}
