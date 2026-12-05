import QtQuick
import Quickshell
import "../../../services" as Services
import "../../../components" as Components
import "../../../lib/Strftime.js" as Strftime
import "../../../components/settings" as SettingsUi

/// Screenshots: where Save puts them and what they are called
/// (panels/ScreenshotSelector.qml, scripts/screenshot/screenshot-deliver.sh).
SettingsUi.SettingsPage {
    id: root
    anchors.fill: parent
    horizontalPadding: 24

    // Ticks so the example name shows the time as it would be now.
    property date now: new Date()
    Timer { interval: 1000; running: root.visible; repeat: true; onTriggered: root.now = new Date() }

    readonly property string defaultDir: Quickshell.env("HOME") + "/Pictures/Screenshots"
    readonly property var presets: [
        "Screenshot_%Y-%m-%d_%H-%M-%S",
        "%Y-%m-%d_%H-%M-%S",
        "Screenshot from %Y-%m-%d %H-%M-%S",
        "%B-%d-%Y-%I-%M-%S-%p",
        "%Y%m%d_%H%M%S",
        "%a %d %b %Y, %I-%M-%S %p"
    ]
    readonly property string customLabel: "Custom pattern…"
    // The dropdown lists examples rather than codes. They use the time the
    // page opened, so they don't change while the list is open.
    readonly property date sample: new Date()
    readonly property var presetLabels: presets.map(p => Strftime.format(p, sample))
    readonly property int presetIndex: presets.indexOf(Services.Settings.screenshotNameFormat)
    /// "Custom" was picked while the pattern is still a preset's: the
    /// dropdown keeps showing Custom until a preset is picked again (the
    /// pattern itself only changes once you edit it).
    property bool customPicked: false
    readonly property bool custom: presetIndex < 0 || customPicked
    readonly property string example: nextName(Services.Settings.screenshotNameFormat, now)

    /// The file name a screenshot taken at `date` gets, with the selector's
    /// fallback for a pattern that gives no name (ScreenshotSelector.defaultName()).
    function nextName(pattern, date) {
        return Strftime.fileName(Strftime.format(pattern, date))
            || Strftime.fileName(Strftime.format(presets[0], date));
    }
    /// "~/…" for paths in the home folder: shorter to read.
    function tildePath(path) {
        const home = Quickshell.env("HOME");
        return path === home || path.startsWith(home + "/") ? "~" + path.slice(home.length) : path;
    }
    function pickStyle(label) {
        const i = presetLabels.indexOf(label);
        customPicked = i < 0;
        if (i >= 0)
            Services.Settings.screenshotNameFormat = presets[i];
    }

    Components.Card {
        x: root.horizontalPadding; width: root.rowWidth
        title: "Taking a screenshot"
        description: "Press the screenshot key and drag over what you want; other keys take one window or "
            + "the whole screen. You can then copy it, save it, or draw on it first."

        Components.LinkButton {
            visible: Services.SettingsTabs.pageById("keybinds") !== null
            text: "See or change the screenshot keys"
            pageId: "keybinds"
        }
    }

    Components.Card {
        x: root.horizontalPadding; width: root.rowWidth
        title: "Saving"

        SettingsUi.OptionRow {
            title: "Folder"
            description: "Where saved screenshots go. ~ means your home folder; the folder is made if it isn't there yet."
            Components.SettingField {
                width: parent.width
                text: Services.Settings.screenshotDir
                placeholder: root.defaultDir
                onEdited: value => Services.Settings.screenshotDir = value.trim() || root.defaultDir
            }
        }
        Row {
            spacing: Services.Ui.spaceSm
            Components.TextButton {
                text: "Open the folder"
                fontFamily: Services.Ui.uiFont
                onClicked: Quickshell.execDetached(["bash", "-c",
                    'd=${1/#\\~/$HOME}; mkdir -p -- "$d" && xdg-open "$d"', "bash",
                    Services.Settings.screenshotDir])
            }
            Components.TextButton {
                objectName: "resetFolder"
                text: "Reset to " + root.tildePath(root.defaultDir)
                fontFamily: Services.Ui.uiFont
                visible: Services.Settings.screenshotDir !== root.defaultDir
                onClicked: Services.Settings.screenshotDir = root.defaultDir
            }
        }

        Components.SettingsToggle {
            label: "Ask for a name each time"
            description: "A name box appears next to your selection, filled in with the name shown under File names. "
                + "Enter saves, Esc goes back. Copying without saving never asks."
            checked: Services.Settings.screenshotAskName
            onToggled: v => Services.Settings.screenshotAskName = v
        }
    }

    Components.Card {
        x: root.horizontalPadding; width: root.rowWidth
        title: "File names"
        description: "Screenshots are named after the date and time they were taken."

        // The live preview: what the next file will be called.
        Rectangle {
            width: parent.width
            implicitHeight: previewColumn.implicitHeight + Services.Ui.spaceMd * 2
            radius: Services.Ui.radiusMd
            color: Services.Ui.fieldColor
            border.color: Services.Ui.subtleBorder
            border.width: 1

            Column {
                id: previewColumn
                x: Services.Ui.spaceMd; y: Services.Ui.spaceMd
                width: parent.width - Services.Ui.spaceMd * 2
                spacing: Services.Ui.spaceXs

                Components.StyledText {
                    text: Services.Settings.screenshotAskName ? "The next screenshot's suggested name"
                        : "The next screenshot is saved as"
                    color: Services.Colors.surfaceVariantText
                    font.family: Services.Ui.uiFont
                    font.pixelSize: Services.Ui.textSmall
                }
                Components.StyledText {
                    objectName: "namePreview"
                    width: parent.width
                    text: root.example
                    color: Services.Colors.foreground
                    font.pixelSize: Services.Ui.textSubtitle
                    font.bold: true
                    elide: Text.ElideMiddle
                }
                Components.StyledText {
                    width: parent.width
                    text: "in " + root.tildePath(Services.Settings.screenshotDir.trim() || root.defaultDir)
                    color: Services.Colors.surfaceVariantText
                    font.pixelSize: Services.Ui.textSmall
                    elide: Text.ElideMiddle
                }
            }
        }

        SettingsUi.OptionRow {
            title: "Name style"
            Components.StyledDropdown {
                objectName: "styleDropdown"
                width: parent.width
                labelWidth: 0
                model: root.presetLabels.concat([root.customLabel])
                currentValue: root.custom ? root.customLabel : root.presetLabels[root.presetIndex]
                onSelected: value => root.pickStyle(value)
            }
        }

        SettingsUi.OptionRow {
            objectName: "patternRow"
            visible: root.custom
            title: "Pattern"
            description: "Codes after % are replaced with parts of the date (see the table below); "
                + "anything else stays as typed. Press Enter to use it."
            Components.SettingField {
                width: parent.width
                text: Services.Settings.screenshotNameFormat
                placeholder: root.presets[0]
                onEdited: value => Services.Settings.screenshotNameFormat = value.trim() || root.presets[0]
            }
        }
    }

    Components.Card {
        objectName: "codesCard"
        visible: root.custom
        x: root.horizontalPadding; width: root.rowWidth
        title: "Pattern codes"
        description: "What each code gives, shown for the time this page opened."
        collapsible: true
        expanded: Services.SettingsTabs.recall("screenshots", "codesOpen", true)
        onToggled: open => Services.SettingsTabs.remember("screenshots", "codesOpen", open)

        // Two code | meaning | example groups per line.
        Grid {
            width: parent.width
            columns: 6
            columnSpacing: Services.Ui.spaceMd
            rowSpacing: Services.Ui.spaceXs

            Repeater {
                model: Strftime.CODE_LIST.reduce((cells, pair) => cells.concat([
                    { text: pair[0], kind: "code" },
                    { text: pair[1], kind: "meaning" },
                    { text: Strftime.format(pair[0], root.sample), kind: "example" }
                ]), [])
                delegate: Components.StyledText {
                    required property var modelData
                    width: modelData.kind === "code" ? Services.Ui.px(28)
                        : modelData.kind === "meaning" ? Services.Ui.px(130) : Services.Ui.px(110)
                    text: modelData.text
                    elide: Text.ElideRight
                    color: modelData.kind === "example" ? Services.Colors.surfaceVariantText : Services.Colors.foreground
                    font.family: modelData.kind === "meaning" ? Services.Ui.uiFont : Services.Ui.monoFont
                    font.pixelSize: Services.Ui.textSmall
                    font.bold: modelData.kind === "code"
                }
            }
        }
    }
}
