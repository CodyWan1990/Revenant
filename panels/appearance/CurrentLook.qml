import QtQuick
import QtQuick.Layouts
import "../../services" as Services
import "../../components" as Components
import "../../components/appearance" as AppearanceUi
import "../../components/settings" as SettingsUi

/// The "Now" strip at the top of Settings → Themes & wallpapers: a picture of
/// the monitors with their wallpapers in the current colours, what is in use
/// (theme, wallpapers, the matching look), and the two actions that belong to
/// it: Save as look and Back to <previous theme>.
///
///   monitorClicked(output)  a monitor box was clicked ("*" with one monitor);
///                           the page opens the Wallpapers tab targeted at it
///   cancelEdit() → bool     Esc: closes the Save-as-look name field; true if
///                           it was open (the page's closeDetail chain)
///   stopsChanged()          its keyboard stops changed (the page refreshes)
///
/// The monitor boxes are mouse-only; Change wallpaper opens the same library
/// from the keyboard.
Rectangle {
    id: root

    signal monitorClicked(string output)
    signal lookSaved()
    signal stopsChanged()

    property bool showWallpaperAction: true
    readonly property var current: Services.Theme.themes.find(t => t.slug === Services.Theme.currentSlug) ?? null
    readonly property var previous: Services.Theme.themes.find(t => t.slug === Services.Theme.previousSlug) ?? null
    /// The Save-as-look name field is showing instead of the button.
    property bool naming: false
    readonly property var wallpaperSet: Services.Wallpaper.current
    readonly property bool perMonitor: map.screens.length > 1 && Object.keys(wallpaperSet).some(k => k !== "*")
    readonly property string wallpaperName: (map.screens.length === 1
        ? Services.Wallpaper.imageOn(map.screens[0].name) : wallpaperSet["*"] ?? "").split("/").pop()

    onNamingChanged: stopsChanged()
    onPreviousChanged: stopsChanged()
    Connections {
        target: Services.Theme
        function onLastErrorChanged() { root.stopsChanged(); }
    }

    function cancelEdit() {
        if (!naming)
            return false;
        nameField.text = "";
        naming = false;
        return true;
    }
    function startNaming() {
        naming = true;
        nameField.keyActivate();
    }
    function save() {
        if (Services.Theme.saveCurrentPreset(nameField.text)) {
            cancelEdit();
            lookSaved();
        }
    }
    /// A monitor box was clicked; with one monitor the target is all of them.
    function pickMonitor(output) {
        monitorClicked(map.screens.length > 1 ? output : "*");
    }

    width: parent ? parent.width : 0
    implicitHeight: layout.implicitHeight + Services.Ui.spaceLg * 2
    radius: Services.Ui.radiusLg
    color: Services.Colors.surfaceContainerLow
    border.color: Services.Colors.outlineVariant
    border.width: 1

    GridLayout {
        id: layout
        readonly property bool sideActions: width >= Services.Ui.px(760) && !root.naming
        x: Services.Ui.spaceLg
        y: Services.Ui.spaceLg
        width: parent.width - Services.Ui.spaceLg * 2
        columns: sideActions ? 3 : 2
        columnSpacing: Services.Ui.spaceLg
        rowSpacing: Services.Ui.spaceSm

        AppearanceUi.MonitorMiniMap {
            id: map
            Layout.row: 0
            Layout.column: 0
            Layout.rowSpan: layout.sideActions ? 1 : 2
            Layout.alignment: Qt.AlignVCenter
            maxPictureWidth: Math.max(1, Math.round(layout.width * 0.48))
            clickable: true
            pictureHeight: Services.Ui.px(140)
            onMonitorClicked: output => root.pickMonitor(output)
        }

        ColumnLayout {
            Layout.row: 0
            Layout.column: 1
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            spacing: Services.Ui.spaceSm

            Components.StyledText {
                Layout.fillWidth: true
                text: "Current desktop"
                color: Services.Colors.surfaceVariantText
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textSmall
                font.bold: true
                elide: Text.ElideRight
            }
            Components.StyledText {
                Layout.fillWidth: true
                text: root.current?.name ?? (Services.Theme.loading ? "Loading theme…" : "No theme")
                color: Services.Colors.foreground
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textHeading
                font.bold: true
                elide: Text.ElideRight
            }
            // Skeleton squares until the theme list is read.
            Components.SwatchRow {
                size: Services.Ui.px(14)
                dotRadius: Services.Ui.radiusSm
                colors: root.current?.swatches
                    ?? Array.from({ length: 8 }, () => Services.Colors.outlineVariant.toString())
            }
            Components.StyledText {
                Layout.fillWidth: true
                text: root.perMonitor ? "Individual monitor wallpapers" : root.wallpaperName || "No wallpaper"
                color: Services.Colors.surfaceVariantText
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textSmall
                elide: Text.ElideMiddle
            }
            Components.StyledText {
                Layout.fillWidth: true
                visible: Services.Theme.activePreset !== null
                text: "Look · " + (Services.Theme.activePreset?.name ?? "")
                color: Services.Colors.primaryContainerText
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textSmall
                elide: Text.ElideRight
            }
        }

        ColumnLayout {
            Layout.row: layout.sideActions ? 0 : 1
            Layout.column: layout.sideActions ? 2 : 1
            Layout.alignment: Qt.AlignVCenter
            Layout.fillWidth: !layout.sideActions
            Layout.preferredWidth: layout.sideActions ? Services.Ui.px(168) : -1
            spacing: Services.Ui.spaceXs

            Flow {
                Layout.fillWidth: true
                Layout.preferredWidth: layout.sideActions ? Services.Ui.px(168) : -1
                visible: !root.naming
                spacing: Services.Ui.spaceXs

                SettingsUi.PrimaryButton {
                    width: layout.sideActions ? parent.width : implicitWidth
                    text: "Save as look"
                    onClicked: root.startNaming()
                }
                Components.TextButton {
                    width: layout.sideActions ? parent.width : implicitWidth
                    visible: root.showWallpaperAction
                    text: "Change wallpaper"
                    fontFamily: Services.Ui.uiFont
                    onClicked: root.monitorClicked("*")
                }
                Components.TextButton {
                    width: layout.sideActions ? parent.width : implicitWidth
                    visible: root.previous !== null
                    text: "Undo colour change"
                    fontFamily: Services.Ui.uiFont
                    onClicked: Services.Theme.applyPrevious()
                }
            }

            RowLayout {
                Layout.fillWidth: true
                visible: root.naming
                spacing: Services.Ui.spaceSm

                Components.SettingField {
                    id: nameField
                    placeholder: "Look name"
                    onSubmitted: root.save()
                    onCancelled: root.cancelEdit()
                }
                SettingsUi.PrimaryButton {
                    text: "Save"
                    enabled: nameField.text.trim() !== ""
                    onClicked: root.save()
                }
                Components.TextButton {
                    text: "Cancel"
                    fontFamily: Services.Ui.uiFont
                    onClicked: root.cancelEdit()
                }
            }

            Components.StatusLine {
                Layout.fillWidth: true
                kind: "warn"
                text: Services.Theme.lastError
            }
            Components.LinkButton {
                visible: Services.Theme.lastError !== ""
                pageId: "theme_hooks"
                text: "Open personal plugins"
            }
        }
    }
}
