import QtQuick
import "../../../services" as Services
import "../../../components" as Components
import "../../../components/settings" as SettingsUi

/// Shell ▸ Launcher: how the app launcher looks and what Enter does.
SettingsUi.SettingsPage {
    id: root
    anchors.fill: parent
    horizontalPadding: 24

    readonly property var modes: [
        { value: "full", label: "Full panel", hint: "A big panel that shows your apps before you type anything." },
        { value: "compact", label: "Search bar only", hint: "A small search box; results appear as you type." }
    ]
    readonly property int recentCount: Services.Settings.launcherRecentApps.length
    /// Line height applies to the search bar and to the full panel's list.
    readonly property bool listShown: Services.Settings.launcherMode === "compact"
        || Services.Settings.launcherResultsLayout === "list"

    function setMode(value) {
        if (value !== Services.Settings.launcherMode)
            Services.Settings.launcherMode = value;
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        title: "App launcher"
        description: "Where you find and open apps: click the launcher button on the bar, or press its key, "
            + "then start typing an app's name."

        Components.LinkButton {
            visible: Services.SettingsTabs.pageById("keybinds") !== null
            text: "See or change the launcher's key"
            pageId: "keybinds"
        }

        SettingsUi.OptionRow {
            title: "Look"
            hint: root.modes.find(m => m.value === Services.Settings.launcherMode)?.hint ?? ""

            // Two pictures as one cursor stop: Left/Right pick, Enter swaps.
            Item {
                id: modePicker
                objectName: "modePicker"
                property bool cursor: false
                function keyActivate() {
                    root.setMode(Services.Settings.launcherMode === "full" ? "compact" : "full");
                }
                function keyAdjust(delta) { root.setMode(delta < 0 ? "full" : "compact"); }

                width: tiles.width
                height: tiles.height

                // The keyboard cursor's mark, around both pictures.
                Rectangle {
                    anchors.fill: parent
                    anchors.margins: -Services.Ui.spaceXs
                    radius: Services.Ui.radiusMd
                    color: Services.Ui.menuHoverColor
                    visible: modePicker.cursor
                }

                Row {
                    id: tiles
                    spacing: Services.Ui.spaceMd

                    Repeater {
                        model: root.modes
                        delegate: Components.InteractiveListRow {
                            id: tile
                            required property var modelData
                            readonly property bool current: Services.Settings.launcherMode === modelData.value
                            tile: true
                            selected: current
                            idleColor: Services.Ui.cardColor
                            width: Services.Ui.px(168)
                            height: Services.Ui.px(118)
                            radius: Services.Ui.radiusMd
                            border.color: Services.Ui.subtleBorder
                            border.width: 1
                            onClicked: root.setMode(modelData.value)

                            SettingsUi.LauncherModeDiagram {
                                x: Services.Ui.spaceSm; y: Services.Ui.spaceSm
                                width: parent.width - Services.Ui.spaceSm * 2
                                height: parent.height - caption.height - Services.Ui.spaceSm * 3
                                mode: tile.modelData.value
                                grid: Services.Settings.launcherResultsLayout === "grid"
                            }
                            Components.StyledText {
                                id: caption
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: Services.Ui.spaceSm
                                text: tile.modelData.label
                                color: tile.current ? Services.Ui.menuSelectionText : Services.Colors.foreground
                                font.family: Services.Ui.uiFont
                                font.pixelSize: Services.Ui.textBody
                                font.bold: tile.current
                            }
                        }
                    }
                }
            }
        }

        SettingsUi.ChoiceRow {
            visible: Services.Settings.launcherMode === "full"
            title: "Show apps as"
            choices: [
                { value: "grid", label: "Grid of icons", hint: "Big icons side by side, like a phone." },
                { value: "list", label: "List", hint: "One app per line, with its name beside the icon." }
            ]
            value: Services.Settings.launcherResultsLayout
            onSelected: value => Services.Settings.launcherResultsLayout = value
        }
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        title: "Opening an app that's already open"

        SettingsUi.ChoiceRow {
            showHeading: false
            choices: [
                { value: "launch", label: "Open a new window", hint: "Always starts a fresh window, even if the app is already open." },
                { value: "focus", label: "Go to its window", hint: "If the app is already open, switch to it instead. Ctrl+Enter still opens a new one." }
            ]
            value: Services.Settings.launcherAction
            onSelected: value => Services.Settings.launcherAction = value
        }
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        title: "Recent apps"

        Components.SettingsToggle {
            label: "Remember apps you open"
            description: "Show them first when the launcher opens, before you type anything."
            checked: Services.Settings.launcherHistoryEnabled
            onToggled: value => Services.Settings.launcherHistoryEnabled = value
        }

        Components.ConfirmButton {
            objectName: "forgetRecent"
            visible: root.recentCount > 0
            text: root.recentCount === 1 ? "Forget 1 recent app" : "Forget " + root.recentCount + " recent apps"
            question: "Forget the apps the launcher remembers?"
            confirmText: "Forget"
            onConfirmed: Services.Settings.launcherRecentApps = []
        }
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        title: "Advanced"
        collapsible: true
        expanded: Services.SettingsTabs.recall("launcher", "advancedOpen", false)
        onToggled: open => Services.SettingsTabs.remember("launcher", "advancedOpen", open)

        SettingsUi.SliderRow {
            objectName: "rowHeight"
            enabled: root.listShown
            compact: true
            title: "Line height"
            description: root.listShown ? "Taller lines are easier to click; shorter ones fit more apps."
                : "Only used by the search bar and the List layout."
            from: 28; to: 64; stepSize: 2; suffix: " px"
            defaultValue: 40
            value: Services.Settings.launcherListRowHeight
            onMoved: v => Services.Settings.launcherListRowHeight = Math.round(v)
        }
    }
}
