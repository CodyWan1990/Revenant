import QtQuick
import QtQuick.Layouts
import "../../services" as Services
import "../../components" as Components

/// The Edit drawer for one look, shown full width under the Looks grid:
/// name, theme, wallpapers, bar layout, its place in the list,
/// delete. Every row is a KeyNavCursor stop.
///
///   preset        the Settings.themePresets entry being edited (by value;
///                 the drawer looks it up again by id when it changes)
///   index, count  its place in the list (Move earlier / later)
///   closeRequested()  Close button, or the look was deleted
///
/// The bar-layout row is ThemePage's old per-preset `barRow`, moved as is.
Item {
    id: root

    property var preset: ({})
    property int index: 0
    property int count: 0
    signal closeRequested()
    signal chooseWallpaper()
    signal themeExpanded(Item item)

    /// The drawer's first keyboard stop (the page puts the cursor here when E
    /// opens it).
    readonly property Item firstStop: nameField
    readonly property Item wallpaperStop: wallpaperButton
    readonly property int labelWidth: Math.min(Services.Ui.labelWidth, Math.floor(width / 4))
    readonly property string presetId: preset?.id ?? ""
    readonly property string theme: preset?.theme ?? ""
    readonly property var wallpapers: typeof preset?.wallpapers === "string"
        ? (preset.wallpapers ? { "*": preset.wallpapers } : {}) : (preset?.wallpapers ?? {})

    // The one drawer is reused for every look, so the Name field is reset by
    // hand: assigning its text from JS would break a declarative binding.
    function resetName() { nameField.text = preset?.name ?? ""; }
    onPresetChanged: resetName()
    onPresetIdChanged: themePicker.collapse()

    width: parent ? parent.width : 0
    implicitHeight: body.implicitHeight + Services.Ui.spaceLg * 2

    Rectangle {
        anchors.fill: parent
        color: Services.Colors.surfaceContainerLow
    }
    Rectangle {
        width: parent.width
        height: 1
        color: Services.Colors.outlineVariant
    }

    ColumnLayout {
        id: body
        x: Services.Ui.spaceLg
        y: Services.Ui.spaceLg
        width: parent.width - Services.Ui.spaceLg * 2
        spacing: Services.Ui.rowSpacing

        RowLayout {
            Layout.fillWidth: true
            Components.StyledText {
                Layout.fillWidth: true
                text: "Edit " + (root.preset?.name ?? "")
                color: Services.Colors.foreground
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textSubtitle
                font.bold: true
                elide: Text.ElideRight
            }
            Components.TextButton {
                text: "Close"
                fontFamily: Services.Ui.uiFont
                onClicked: root.closeRequested()
            }
        }

        // Name: renamed on Enter only; an empty name (or Esc) puts the old one back.
        RowLayout {
            Layout.fillWidth: true
            spacing: Services.Ui.spaceSm
            Components.StyledText {
                Layout.preferredWidth: root.labelWidth
                text: "Name"
                color: Services.Colors.surfaceVariantText
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textBody
            }
            Components.SettingField {
                id: nameField
                Layout.fillWidth: true
                Layout.maximumWidth: Services.Ui.px(320)
                placeholder: "Name"
                onSubmitted: value => {
                    const name = value.trim();
                    if (name && name !== root.preset.name)
                        Services.Settings.saveThemePreset(Object.assign({}, root.preset, { name: name }));
                    else root.resetName();
                }
                onCancelled: root.resetName()
            }
            Item { Layout.fillWidth: true }
        }

        Components.StyledDropdown {
            id: themePicker
            Layout.fillWidth: true
            label: "Theme"
            labelWidth: root.labelWidth - 4
            placeholder: "Keep current colours"
            filterable: true
            maxListHeight: Services.Ui.px(144)
            readonly property var available: Services.Theme.themes.filter(theme => (theme.swatches ?? []).length >= 8)
                .map(theme => theme.slug)
            model: [""].concat(available)
            currentValue: root.theme
            labels: Object.assign({ "": placeholder }, Services.Theme.names,
                root.theme && !available.includes(root.theme) ? { [root.theme]: root.theme + " (unavailable)" } : {})
            swatches: Services.Theme.swatchesBySlug
            onExpandedChanged: if (expanded) revealTheme.restart()
            onSelected: slug => {
                if (root.presetId && slug !== root.theme)
                    Services.Settings.saveThemePreset(Object.assign({}, root.preset, { theme: slug }));
            }
        }

        Timer {
            id: revealTheme
            interval: Services.Ui.durOpen
            onTriggered: if (themePicker.expanded) root.themeExpanded(themePicker)
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: Services.Ui.spaceSm

            Components.StyledText {
                Layout.preferredWidth: root.labelWidth
                text: "Wallpaper"
                color: Services.Colors.surfaceVariantText
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textBody
                elide: Text.ElideRight
            }
            Components.StyledText {
                Layout.fillWidth: true
                text: Object.keys(root.wallpapers).some(output => output !== "*") ? "Individual monitor wallpapers"
                    : (root.wallpapers["*"] ?? "").split("/").pop() || "Keep current wallpaper"
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textBody
                elide: Text.ElideMiddle
            }
            Components.TextButton {
                id: wallpaperButton
                text: "Choose wallpaper…"
                fontFamily: Services.Ui.uiFont
                onClicked: {
                    themePicker.collapse();
                    root.chooseWallpaper();
                }
            }
        }

        Components.Prose {
            Layout.fillWidth: true
            text: "Theme and wallpaper changes are saved to this look. Select the look to apply it."
        }

        Flow {
            Layout.fillWidth: true
            Layout.leftMargin: root.labelWidth + Services.Ui.spaceSm
            spacing: Services.Ui.spaceSm
            Components.TextButton {
                text: "Update from screen"
                fontFamily: Services.Ui.uiFont
                // Keeps its bar layout: that's chosen below, not read from the screen.
                onClicked: Services.Theme.updatePresetFromScreen(root.preset.id)
            }
            Components.TextButton {
                text: "Move earlier"
                fontFamily: Services.Ui.uiFont
                enabled: root.index > 0
                onClicked: Services.Settings.moveThemePreset(root.preset.id, -1)
            }
            Components.TextButton {
                text: "Move later"
                fontFamily: Services.Ui.uiFont
                enabled: root.index < root.count - 1
                onClicked: Services.Settings.moveThemePreset(root.preset.id, 1)
            }
        }

        // The bar layout this look brings along: one of the saved bar presets
        // (Settings → Bar → Widgets), on every bar or one monitor's.
        RowLayout {
            id: barRow
            readonly property string barPreset: root.preset?.bar?.preset ?? ""
            readonly property string barOutput: root.preset?.bar?.output ?? "*"
            readonly property bool perMonitor: Services.Settings.barLayoutMode === "separate"
            readonly property bool missing: barPreset !== ""
                && !Services.Settings.allBarPresets.some(b => b.name === barPreset)
            Layout.fillWidth: true
            spacing: Services.Ui.spaceSm

            Components.StyledText {
                text: "Bar layout"
                color: Services.Colors.surfaceVariantText
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textBody
                Layout.preferredWidth: root.labelWidth
                Layout.alignment: Qt.AlignTop
                Layout.topMargin: 14
            }
            Components.StyledDropdown {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignTop
                labelWidth: 0
                placeholder: "Keep the bar as it is"
                model: [""].concat(Services.Settings.allBarPresets.map(b => b.name))
                    .concat(barRow.missing ? [barRow.barPreset] : [])
                labels: barRow.missing ? { "": "Keep the bar as it is", [barRow.barPreset]: barRow.barPreset + " (deleted)" }
                                       : { "": "Keep the bar as it is" }
                currentValue: barRow.barPreset
                onSelected: value => Services.Settings.setThemePresetBar(root.preset.id, value,
                    barRow.perMonitor ? (root.preset?.bar?.output ?? Services.Settings.primaryBarOutput) : "*")
            }
            Components.StyledText {
                visible: barRow.perMonitor && barRow.barPreset !== ""
                text: "on"
                color: Services.Colors.surfaceVariantText
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textBody
                Layout.alignment: Qt.AlignTop
                Layout.topMargin: 14
            }
            Components.StyledDropdown {
                visible: barRow.perMonitor && barRow.barPreset !== ""
                Layout.preferredWidth: Math.min(Services.Ui.px(220), barRow.width / 3)
                Layout.alignment: Qt.AlignTop
                labelWidth: 0
                model: ["*"].concat(Services.Settings.barOutputs)
                labels: { "*": "Every monitor" }
                currentValue: barRow.barOutput
                onSelected: value => Services.Settings.setThemePresetBar(root.preset.id, barRow.barPreset, value)
            }
        }

        RowLayout {
            spacing: Services.Ui.spaceSm
            Item { Layout.preferredWidth: root.labelWidth }
            Components.ConfirmButton {
                text: "Delete"
                question: "Delete " + (root.preset?.name ?? "this look") + "?"
                onConfirmed: {
                    Services.Settings.removeThemePreset(root.preset.id);
                    root.closeRequested();
                }
            }
        }
    }
}
