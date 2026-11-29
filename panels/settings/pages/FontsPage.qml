import QtQuick
import "../../../services" as Services
import "../../../components" as Components
import "../../../components/settings" as SettingsUi
import "../../../lib" as Lib

/// Appearance ▸ Fonts & icons: the shell's fonts and text sizes (with a
/// preview), the bar's icon set, and the desktop icon and cursor themes.
/// `section` ("text" | "bar_icons" | "desktop") scrolls to one part; the old
/// page id `desktop_appearance` opens "desktop" (SettingsTabs.aliases).
SettingsUi.SettingsPage {
    id: root
    anchors.fill: parent
    horizontalPadding: 24

    property string section: ""
    onSectionChanged: Qt.callLater(showSection)

    function showSection() {
        const card = ({ text: textCard, bar_icons: iconsCard, desktop: desktopCard })[section];
        if (!card)
            return;
        contentY = Math.max(0, Math.min(card.y - verticalPadding, contentHeight - height));
        entryItem = card;
    }

    // ─── Desktop icons & cursor: desktop-appearance.py ───
    property var desktopThemes: ({})
    property var desktopCurrent: ({})
    property string desktopMessage: ""
    property string desktopMessageKind: "warn"

    onPageShownChanged: if (pageShown) appearance.run("list")
    Component.onCompleted: if (pageShown) appearance.run("list")

    Lib.JsonScript {
        id: appearance
        script: "theming/desktop-appearance.py"
        fallbackError: "Could not read or apply desktop appearance."
        onFailed: message => {
            root.desktopMessageKind = "error";
            root.desktopMessage = message;
        }
        onSucceeded: result => {
            root.desktopThemes = result.themes;
            root.desktopCurrent = result.current;
            root.desktopMessageKind = "warn";
            root.desktopMessage = result.warnings.join(" ");
        }
    }

    Components.Card {
        id: textCard
        x: root.horizontalPadding; width: root.rowWidth
        title: "Text"
        description: "The fonts and text sizes of the bar and the shell's panels. Apps keep their own fonts."

        // Preview: a strip of bar in the mono font at the bar's size, and a
        // panel line in the interface font at the panel size.
        Rectangle {
            width: parent.width
            height: previewColumn.implicitHeight + Services.Ui.spaceMd * 2
            radius: Services.Ui.radiusMd
            color: Services.Ui.fieldColor

            Column {
                id: previewColumn
                x: Services.Ui.spaceMd
                y: Services.Ui.spaceMd
                width: parent.width - Services.Ui.spaceMd * 2
                spacing: Services.Ui.spaceSm

                Rectangle {
                    width: parent.width
                    height: Math.max(Services.Settings.barHeight, barSample.implicitHeight + Services.Ui.spaceXs)
                    color: Services.Colors.background
                    clip: true

                    Components.StyledText {
                        id: barSample
                        x: Services.Ui.spaceSm
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - Services.Ui.spaceSm * 2
                        textFormat: Text.RichText
                        elide: Text.ElideRight
                        font.family: Services.Settings.fontFamily
                        font.pixelSize: Services.Settings.fontSize
                        color: Services.Colors.foreground
                        text: {
                            const icon = key => Services.Icons.prefix(key, "auto", Services.Colors.accent);
                            return icon("clock") + "12:45  " + icon("vol-high") + "45%  "
                                + icon("wifi-4") + "Home  " + icon("cpu") + "8%";
                        }
                    }
                }
                Components.StyledText {
                    width: parent.width
                    text: "Settings, the launcher and menus read like this."
                    color: Services.Colors.foreground
                    font.family: Services.Ui.uiFont
                    font.pixelSize: Services.Ui.textBody
                    elide: Text.ElideRight
                }
                Components.StyledText {
                    width: parent.width
                    text: "Values and paths: 24 px · ~/.config/revenant"
                    color: Services.Colors.surfaceVariantText
                    font.pixelSize: Services.Ui.textBody
                    elide: Text.ElideRight
                }
            }
        }

        SettingsUi.OptionRow {
            title: "Mono font"
            description: "For the bar and its icons, and for values, keys and paths. Type to search. "
                + "\"Nerd Font\" fonts come first: they include the little icons the bar uses."
            Components.StyledDropdown {
                width: parent.width
                labelWidth: 0
                model: Services.Settings.fontFamilies
                filterable: true
                currentValue: Services.Settings.fontChoice
                onSelected: value => Services.Settings.fontChoice = value
            }
        }
        Components.StatusLine {
            kind: "warn"
            text: Services.Settings.fontChoice !== Services.Settings.fontFamily
                ? "\"" + Services.Settings.fontChoice + "\" isn't installed, so \"" + Services.Settings.fontFamily
                    + "\" is used instead." + (Services.Settings.hasNerdFont ? "" : " Install a Nerd Font so the bar's icons show up.")
                : ""
        }

        SettingsUi.OptionRow {
            title: "Interface font"
            description: "For titles, labels and descriptions in Settings. The mono font stays for values, the bar and icons."
            Components.StyledDropdown {
                width: parent.width
                labelWidth: 0
                model: ["sans-serif"].concat(Qt.fontFamilies())
                labels: ({ "sans-serif": "System default sans" })
                filterable: true
                currentValue: Services.Settings.uiFontChoice
                onSelected: value => Services.Settings.uiFontChoice = value
            }
        }
        Components.StatusLine {
            kind: "warn"
            text: Services.Settings.uiFontChoice !== Services.Settings.uiFontFamily
                ? "\"" + Services.Settings.uiFontChoice + "\" isn't installed, so the system's default sans is used instead."
                : ""
        }

        SettingsUi.SliderRow {
            compact: true
            title: "Bar text size"
            from: 10; to: 28; suffix: " px"
            value: Services.Settings.fontSize
            onMoved: v => Services.Settings.fontSize = Math.round(v)
        }
        SettingsUi.SliderRow {
            compact: true
            title: "Panel text size"
            description: "Text in this window, the launcher and menus. 100% is the normal size."
            from: 80; to: 150; stepSize: 5; suffix: "%"
            defaultValue: 100
            value: Services.Settings.panelTextScale
            onMoved: v => Services.Settings.panelTextScale = Math.round(v)
        }
    }

    Components.Card {
        id: iconsCard
        x: root.horizontalPadding; width: root.rowWidth
        title: "Bar icons"

        SettingsUi.ThumbChoiceRow {
            title: "Icon style"
            description: "Each bar widget can still choose its own under Bar → Widgets."
            choices: [
                { value: "nerd", label: "Nerd Font", hint: "Simple line icons from your font. Needs a Nerd Font installed." },
                { value: "material", label: "Material", hint: "Rounded icons that come with the shell — they always work." },
                { value: "emoji", label: "Emoji", hint: "Colourful emoji, like on a phone." }
            ]
            value: Services.Settings.iconSet
            onSelected: value => Services.Settings.iconSet = value
            thumbnail: Components.StyledText {
                // The tile's Loader (ThumbChoiceRow), duck-typed.
                readonly property var host: parent
                anchors.fill: parent
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                textFormat: Text.RichText
                font.pixelSize: Services.Ui.textSubtitleLarge
                text: ["vol-high", "wifi-4", "clock", "bluetooth"]
                    .map(key => Services.Icons.markup(key, host?.choice.value ?? "auto", Services.Colors.foreground))
                    .join(" ")
            }
        }
        Components.StatusLine {
            kind: "warn"
            text: Services.Settings.iconSet === "nerd" && !Services.Settings.hasNerdFont
                ? "No Nerd Font is installed, so the bar shows Material icons instead."
                : ""
        }
    }

    Components.Card {
        id: desktopCard
        x: root.horizontalPadding; width: root.rowWidth
        title: "Desktop icons & cursor"
        description: "For apps and the mouse pointer, from the themes you have installed. Some apps pick up a change when reopened."

        Repeater {
            model: [
                { kind: "icons", label: "Icon theme" },
                { kind: "cursors", label: "Cursor theme" }
            ]

            delegate: Components.StyledDropdown {
                required property var modelData
                label: modelData.label
                model: root.desktopThemes[modelData.kind] ?? []
                currentValue: root.desktopCurrent[modelData.kind] ?? ""
                placeholder: appearance.running ? "Checking…" : (model.length ? "System default" : "No themes found")
                filterable: true
                enabled: !appearance.running && model.length > 0
                onSelected: value => {
                    if (value !== currentValue)
                        appearance.run("set", [modelData.kind, value]);
                }
            }
        }

        Components.StatusLine {
            kind: root.desktopMessageKind
            text: root.desktopMessage
        }
    }
}
