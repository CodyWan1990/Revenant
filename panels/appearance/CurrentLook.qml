import QtQuick
import QtQuick.Layouts
import "../../services" as Services
import "../../components" as Components
import "../../components/appearance" as AppearanceUi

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
/// Keyboard stops, in order: Save as look (or, while naming: the field, Save,
/// Cancel), Back to …, the hooks link when shown. The monitor boxes are
/// mouse-only (the keyboard way is the Wallpapers tab's target picker).
Rectangle {
    id: root

    signal monitorClicked(string output)
    signal stopsChanged()

    readonly property var current: Services.Theme.themes.find(t => t.slug === Services.Theme.currentSlug) ?? null
    readonly property var previous: Services.Theme.themes.find(t => t.slug === Services.Theme.previousSlug) ?? null
    /// The Save-as-look name field is showing instead of the button.
    property bool naming: false
    readonly property var wallpaperSet: Services.Wallpaper.current
    readonly property bool perMonitor: Object.keys(wallpaperSet).some(k => k !== "*")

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
        if (Services.Theme.saveCurrentPreset(nameField.text))
            cancelEdit();
    }
    /// A monitor box was clicked; with one monitor the target is all of them.
    function pickMonitor(output) {
        monitorClicked(map.screens.length > 1 ? output : "*");
    }

    width: parent ? parent.width : 0
    implicitHeight: layout.implicitHeight + Services.Ui.spaceLg * 2
    radius: Services.Ui.radiusMd
    color: Services.Colors.surfaceContainerLow
    border.color: Services.Colors.outlineVariant
    border.width: 1

    RowLayout {
        id: layout
        x: Services.Ui.spaceLg
        y: Services.Ui.spaceLg
        width: parent.width - Services.Ui.spaceLg * 2
        spacing: Services.Ui.spaceXl

        AppearanceUi.MonitorMiniMap {
            id: map
            Layout.alignment: Qt.AlignTop
            maxPictureWidth: Math.round(layout.width * 0.55)
            clickable: true
            pictureHeight: Services.Ui.px(110)
            onMonitorClicked: output => root.pickMonitor(output)
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignTop
            spacing: Services.Ui.spaceSm

            Components.StyledText {
                Layout.fillWidth: true
                text: root.current?.name ?? "No theme"
                color: Services.Colors.foreground
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textTitle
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
                text: root.perMonitor ? "Own picture on each monitor"
                    : (root.wallpaperSet["*"] ?? "").split("/").pop() || "No wallpaper"
                color: Services.Colors.surfaceVariantText
                font.family: root.perMonitor || !root.wallpaperSet["*"] ? Services.Ui.uiFont : Services.Ui.monoFont
                font.pixelSize: Services.Ui.textSmall
                elide: Text.ElideMiddle
            }
            Row {
                visible: Services.Theme.activePreset !== null
                spacing: Services.Ui.spaceXs
                Components.StyledText {
                    text: "Look:"
                    color: Services.Colors.surfaceVariantText
                    font.family: Services.Ui.uiFont
                    font.pixelSize: Services.Ui.textSmall
                }
                Components.StyledText {
                    text: (Services.Theme.activePreset?.name ?? "") + " \uf00c"
                    color: Services.Colors.foreground
                    font.family: Services.Ui.uiFont
                    font.pixelSize: Services.Ui.textSmall
                }
            }

            RowLayout {
                Layout.topMargin: Services.Ui.spaceXs
                spacing: Services.Ui.spaceSm

                Components.TextButton {
                    visible: !root.naming
                    text: "Save as look"
                    fontFamily: Services.Ui.uiFont
                    fontBold: true
                    idleColor: Services.Colors.accent
                    idleTextColor: Services.Colors.background
                    idleBorderColor: Services.Colors.accent
                    onClicked: root.startNaming()
                }
                Components.SettingField {
                    id: nameField
                    visible: root.naming
                    Layout.preferredWidth: Services.Ui.px(240)
                    Layout.fillWidth: false
                    placeholder: "Name, e.g. Night drive"
                    onSubmitted: root.save()
                    onCancelled: root.cancelEdit()
                }
                Components.TextButton {
                    visible: root.naming
                    text: "Save"
                    fontFamily: Services.Ui.uiFont
                    enabled: nameField.text.trim() !== ""
                    onClicked: root.save()
                }
                Components.TextButton {
                    visible: root.naming
                    text: "Cancel"
                    fontFamily: Services.Ui.uiFont
                    onClicked: root.cancelEdit()
                }
                Components.TextButton {
                    visible: root.previous !== null
                    text: "Back to " + (root.previous?.name ?? "")
                    fontFamily: Services.Ui.uiFont
                    onClicked: Services.Theme.applyPrevious()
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
