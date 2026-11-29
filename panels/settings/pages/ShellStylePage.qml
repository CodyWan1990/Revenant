import QtQuick
import "../../../services" as Services
import "../../../components" as Components
import "../../../components/settings" as SettingsUi

/// Appearance ▸ Shell style: how the shell's own panels look, with a live
/// sample drawn from the real controls.
SettingsUi.SettingsPage {
    id: root
    anchors.fill: parent
    horizontalPadding: 24

    /// What the corner rounding is when settings.json doesn't set it.
    readonly property int defaultRadius: Services.Settings.defaultBindings.shellRadius()

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        title: "Panel style"
        description: "How this Settings window, the app launcher and the bar's menus look. "
            + "The bar itself has its own style under Bar → Appearance."

        SettingsUi.ThumbChoiceRow {
            title: "Panel edges"
            choices: [
                { value: "outlined", label: "Outlined", hint: "Panels have a frame in your theme's accent colour." },
                { value: "tonal", label: "Shaded", hint: "Panels are a slightly lighter shade, with a faint frame." },
                { value: "flat", label: "Flat", hint: "No frames or shading — the plainest look." }
            ]
            value: Services.Settings.shellSurfaceStyle
            onSelected: value => Services.Settings.shellSurfaceStyle = value
            // A tiny panel with one card in it, drawn in that style.
            thumbnail: Rectangle {
                // The tile's Loader (ThumbChoiceRow), duck-typed.
                readonly property var host: parent
                readonly property string style: host?.choice.value ?? ""
                anchors.fill: parent
                radius: Services.Ui.radiusSm
                color: style === "tonal" ? Services.Colors.surfaceContainerLow : Services.Colors.background
                border.color: style === "outlined" ? Services.Colors.accent
                    : Services.Colors.blend(color, Services.Colors.foreground, 0.13)
                border.width: style === "flat" ? 0 : style === "outlined" ? 2 : 1

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: Services.Ui.spaceSm
                    radius: Services.Ui.radiusSm
                    color: parent.style === "flat" ? parent.color : Services.Colors.surfaceContainer
                    border.color: Services.Colors.blend(parent.color, Services.Colors.foreground, 0.13)
                    border.width: parent.style === "flat" ? 0 : 1

                    // A line of text, so every style reads as a panel.
                    Rectangle {
                        x: Services.Ui.spaceSm
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width / 2
                        height: 3
                        color: Services.Colors.foreground
                    }
                }
            }
        }

        Components.SettingsToggle {
            label: "Animations"
            description: "Panels and menus fade in and out. Turn off if you'd rather they appear instantly."
            checked: Services.Settings.shellAnimations
            onToggled: value => Services.Settings.shellAnimations = value
        }

        Components.SettingsToggle {
            label: "Vim keys"
            description: "Move with h j k l, jump with gg and G, scroll with Ctrl+d and Ctrl+u, close with q. "
                + "Press / or Enter on a text field to type, Esc to stop. Panels show NORMAL or INSERT while it's on."
            checked: Services.Settings.shellVimMode
            onToggled: value => Services.Settings.shellVimMode = value
        }
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        title: "Preview"
        description: "A sample panel drawn with these settings. Its controls work, but change nothing."

        Rectangle {
            // Mouse only: the cursor shouldn't stop on sample controls.
            readonly property bool keyNavSkip: true
            width: parent.width
            height: sample.implicitHeight + Services.Ui.spaceLg * 2
            radius: Services.Ui.radiusLg
            color: Services.Ui.panelColor
            border.color: Services.Ui.accentFrame ? Services.Colors.accent : Services.Ui.subtleBorder
            border.width: Services.Ui.frameWidth

            Components.Card {
                id: sample
                x: Services.Ui.spaceLg
                y: Services.Ui.spaceLg
                width: Math.min(parent.width - Services.Ui.spaceLg * 2, Services.Ui.px(560))
                title: "Sample card"
                description: "Cards group the settings on a page."

                Components.SettingsToggle {
                    id: sampleSwitch
                    label: "A switch"
                    checked: true
                    onToggled: value => sampleSwitch.checked = value
                }
                Components.SegmentedControl {
                    id: sampleSegments
                    label: "Segments"
                    model: ["one", "two", "three"]
                    currentValue: "two"
                    onSelected: value => sampleSegments.currentValue = value
                }
                Components.StyledSlider {
                    id: sampleSlider
                    label: "A slider"
                    from: 0; to: 100
                    value: 40
                    defaultValue: 50
                    suffix: "%"
                    onMoved: value => sampleSlider.value = value
                }
                Row {
                    spacing: Services.Ui.spaceSm
                    Components.TextButton {
                        text: "Primary"
                        fontFamily: Services.Ui.uiFont
                        fontBold: true
                        idleColor: Services.Colors.accent
                        idleTextColor: Services.Colors.background
                        idleBorderColor: Services.Colors.accent
                    }
                    Components.TextButton {
                        text: "Button"
                        fontFamily: Services.Ui.uiFont
                    }
                }
            }
        }
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        title: "Advanced"
        collapsible: true
        expanded: Services.SettingsTabs.recall("shell_style", "advanced", false)
        onToggled: open => Services.SettingsTabs.remember("shell_style", "advanced", open)

        SettingsUi.SliderRow {
            compact: true
            title: "Corner rounding"
            description: "How round panels, cards and buttons are (default: "
                + (root.defaultRadius === 0 ? "square" : root.defaultRadius + " px")
                + "). App windows always stay square."
            from: 0; to: 24; suffix: " px"
            defaultValue: root.defaultRadius
            valueText: value === 0 ? "Square" : ""
            value: Services.Ui.radiusLg
            onMoved: value => Services.Settings.shellRadius = Math.round(value)
        }
    }
}
