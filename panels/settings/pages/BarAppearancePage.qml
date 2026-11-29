import QtQuick
import "../../../services" as Services
import "../../../components" as Components
import "../../../components/settings" as SettingsUi

/// Bar ▸ Appearance: where the bar sits and how tall it is, then the widget
/// style as pictures, with the finer spacing and bubble shape under Advanced.
/// The preview at the top and the real bar follow every change.
SettingsUi.SettingsPage {
    id: root
    anchors.fill: parent
    horizontalPadding: 24

    readonly property var profile: Services.Settings.barFor(Services.Settings.barEditOutput)
    readonly property string widgetStyle: profile.widgetStyle
    readonly property var widgets: profile.left.concat(profile.center, profile.right)

    function setOption(key, value) {
        Services.Settings.setBarValues(Services.Settings.barEditOutput, { [key]: value });
    }

    readonly property bool hasPillSurfaces: widgetStyle === "pills" || widgetStyle === "segments"
        || widgets.some(widget => widget.surface === "pill")
    readonly property bool hasWidgetPadding: widgetStyle !== "polybar" || hasPillSurfaces
        || widgets.some(widget => widget.surface === "plain")
    readonly property color bubbleColor: Services.Colors.blend(
        Services.Colors.background, Services.Colors.foreground, Math.max(12, profile.pillTint) / 100)

    Column {
        x: root.horizontalPadding; width: root.rowWidth
        spacing: Services.Ui.spaceMd

        SettingsUi.BarMonitorPicker { width: parent.width }
        SettingsUi.BarPreview { width: parent.width; profile: root.profile }
    }

    Components.Card {
        x: root.horizontalPadding; width: root.rowWidth
        title: "The bar"

        Components.SegmentedControl {
            width: Math.min(parent.width, Services.Ui.labelWidth + Services.Ui.px(320))
            label: "Position"
            model: [{ value: "top", label: "Top" }, { value: "bottom", label: "Bottom" }]
            valueRole: "value"; textRole: "label"
            currentValue: root.profile.position
            onSelected: value => root.setOption("position", value)
        }
        SettingsUi.SliderRow {
            compact: true
            title: "Height"
            from: 22; to: 48; suffix: " px"
            value: root.profile.height
            onMoved: v => root.setOption("height", Math.round(v))
        }
        Components.SettingsToggle {
            label: "Hide empty workspaces"
            description: Services.Wm.backend === "i3"
                ? "i3 already only lists workspaces that have windows (plus the one you're on), so this rarely changes anything."
                : "Hide workspaces with no windows."
            checked: root.profile.hideVacant
            onToggled: v => root.setOption("hideVacant", v)
        }
    }

    Components.Card {
        x: root.horizontalPadding; width: root.rowWidth
        title: "Widget look"
        description: "How the widgets on the bar are drawn. Each widget can also have its own look under Bar → Widgets."

        SettingsUi.ThumbChoiceRow {
            title: "Style"
            showHeading: false
            choices: [
                { value: "polybar", label: "Classic", hint: "Plain text with dividers; each widget can have an underline or box." },
                { value: "pills", label: "Pills", hint: "Each widget sits on its own bubble." },
                { value: "segments", label: "Segments", hint: "Neighbouring widgets join into one strip. A divider starts a new strip." },
                { value: "flat", label: "Flat", hint: "Just text and icons, with extra room between them." }
            ]
            value: root.profile.widgetStyle
            onSelected: value => root.setOption("widgetStyle", value)
            thumbnail: barStyleThumb
        }
    }

    // A tiny bar with three widgets in one style (ThumbChoiceRow thumbnail).
    Component {
        id: barStyleThumb

        Rectangle {
            id: thumb
            // The tile's Loader (ThumbChoiceRow), duck-typed.
            readonly property var host: parent
            readonly property string style: host?.choice.value ?? ""
            readonly property bool joined: style === "segments"
            readonly property int cornerRadius: Math.min(root.profile.pillRadius, 3)
            anchors.fill: parent
            color: Services.Colors.background

            Row {
                anchors.centerIn: parent
                spacing: thumb.style === "polybar" ? 3 : thumb.joined ? 1 : thumb.style === "flat" ? 7 : 4

                Repeater {
                    model: [18, 12, 15]

                    Item {
                        id: chip
                        required property int modelData
                        required property int index
                        width: modelData + (thumb.style === "polybar" ? 0 : 8)
                        height: Services.Ui.px(18)

                        Rectangle {
                            anchors.fill: parent
                            visible: thumb.style === "pills" || thumb.style === "segments"
                            radius: thumb.joined && chip.index === 1 ? 0 : thumb.cornerRadius
                            color: root.bubbleColor
                        }
                        // The widget's text, as a short line.
                        Rectangle {
                            anchors.centerIn: parent
                            width: chip.modelData
                            height: 3
                            color: Services.Colors.foreground
                        }
                        Rectangle {
                            visible: thumb.style === "polybar"
                            anchors.bottom: parent.bottom
                            width: parent.width
                            height: 2
                            color: Services.Colors.accent
                        }
                    }
                }
            }
        }
    }

    Components.Card {
        x: root.horizontalPadding; width: root.rowWidth
        title: "Advanced"
        collapsible: true
        expanded: Services.SettingsTabs.recall("bar_appearance", "advanced", false)
        onToggled: open => Services.SettingsTabs.remember("bar_appearance", "advanced", open)

        SettingsUi.SliderRow {
            compact: true
            title: "Space at the ends"
            description: "Between the screen's edges and the first and last widget."
            from: 0; to: 48; suffix: " px"
            value: root.profile.padding
            onMoved: v => root.setOption("padding", Math.round(v))
        }
        SettingsUi.SliderRow {
            compact: true
            enabled: root.hasWidgetPadding
            title: "Room inside"
            description: "Around each widget's text. Not used by the Classic style."
            from: 2; to: 20; suffix: " px"
            value: root.profile.pillPadding
            onMoved: v => root.setOption("pillPadding", Math.round(v))
        }
        SettingsUi.SliderRow {
            compact: true
            enabled: root.widgetStyle !== "polybar"
            title: "Space between"
            description: "Between widgets. Not used by the Classic style."
            from: 0; to: 20; suffix: " px"
            value: root.profile.widgetGap
            onMoved: v => root.setOption("widgetGap", Math.round(v))
        }
        SettingsUi.SliderRow {
            compact: true
            enabled: root.hasPillSurfaces
            title: "Bubble corners"
            description: "Pills and Segments only."
            from: 0; to: 16; suffix: " px"
            valueText: value === 0 ? "Square" : ""
            value: root.profile.pillRadius
            onMoved: v => root.setOption("pillRadius", Math.round(v))
        }
        SettingsUi.SliderRow {
            compact: true
            enabled: root.hasPillSurfaces
            title: "Bubble shade"
            description: "How much lighter the bubbles are than the bar. Pills and Segments only."
            from: 3; to: 40; suffix: "%"
            value: root.profile.pillTint
            onMoved: v => root.setOption("pillTint", Math.round(v))
        }
    }
}
