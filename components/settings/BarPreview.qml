import QtQuick
import "../../services" as Services
import "../../lib/BarStyle.js" as BarStyle
import ".." as Components
import "../bar" as BarUi

/// A picture of one bar profile (Settings.barFor) for the Bar pages: each
/// widget as its icon plus a sample value, laid out and styled the way
/// BarSection does it (style, surfaces, segment roles, gaps, padding, bubble
/// shade and roundness, polybar underlines and boxes, dividers). Nothing in
/// it runs: no widget is loaded, so no command, poll or popup starts.
///
/// Drawn at the bar's real size and scaled down when the page is narrower
/// than the bar's content. Not a keyboard stop.
Item {
    id: root

    required property var profile
    /// The page's current section, drawn with an accent frame ("" = none).
    property string highlightSection: ""

    readonly property var sectionOrder: ["left", "center", "right"]
    readonly property string widgetStyle: profile.widgetStyle
    readonly property bool duxStyle: widgetStyle !== "polybar"
    readonly property color surfaceColor: Services.Colors.blend(
        Services.Colors.background, Services.Colors.foreground, profile.pillTint / 100)
    /// What a widget shows next to its icon; types not listed show only the
    /// icon, or their name when they have no icon.
    readonly property var samples: ({
        clock: "12:45", workspaces: "1  2  3", windowTitle: "Window title", audio: "45%",
        sysMonitor: "8%", temperature: "52°", diskUsage: "120/500GB", network: "Home",
        battery: "80%", brightness: "60%", weather: "14°", keyboard: "us", uptime: "3h",
        media: "Song title", headset: "70%"
    })

    readonly property real naturalWidth: leftRow.width + centerRow.width + rightRow.width
        + profile.padding * 2 + Services.Ui.spaceXl * 2
    readonly property real fit: Math.min(1, width / Math.max(1, naturalWidth))

    implicitHeight: Math.ceil(profile.height * fit)

    Rectangle {
        id: strip
        width: Math.max(root.width / root.fit, root.naturalWidth)
        height: root.profile.height
        scale: root.fit
        transformOrigin: Item.TopLeft
        color: Services.Colors.background
        border.color: Services.Ui.subtleBorder
        border.width: 1

        BarPreviewSection {
            id: leftRow
            anchors.left: parent.left
            anchors.leftMargin: root.profile.padding
            section: "left"
        }
        BarPreviewSection {
            id: centerRow
            anchors.horizontalCenter: parent.horizontalCenter
            section: "center"
        }
        BarPreviewSection {
            id: rightRow
            anchors.right: parent.right
            anchors.rightMargin: root.profile.padding
            section: "right"
        }
    }

    component BarPreviewSection: Row {
        id: sectionRow
        required property string section
        readonly property var model: root.profile[section] ?? []
        readonly property var roles: BarStyle.resolveRoles(
            model.map(w => !BarStyle.isBreaker(w.type) && BarStyle.effectiveSurface(root.widgetStyle, w.surface ?? "inherit") === "pill"),
            model.map(() => true), root.widgetStyle === "segments")
        height: strip.height

        Rectangle {
            // The section the page is showing: a frame around its widgets.
            parent: strip
            visible: root.highlightSection === sectionRow.section && sectionRow.width > 0
            x: sectionRow.x - 2
            y: 1
            width: sectionRow.width + 4
            height: strip.height - 2
            color: "transparent"
            border.color: Services.Colors.accent
            border.width: 1
        }

        Repeater {
            model: sectionRow.model

            delegate: Item {
                id: cell
                required property var modelData
                required property int index

                readonly property string kind: BarStyle.effectiveSurface(root.widgetStyle, modelData.surface ?? "inherit")
                readonly property bool breaker: BarStyle.isBreaker(modelData.type)
                readonly property string role: sectionRow.roles[index] ?? "solo"
                readonly property int pad: !breaker && (kind === "pill" || kind === "plain") ? root.profile.pillPadding : 0
                readonly property int leadingGap: index === 0 || (root.duxStyle && modelData.type === "separator") ? 0
                    : !root.duxStyle ? 4 : (role === "middle" || role === "last") ? 2 : root.profile.widgetGap
                readonly property color accent: Services.Colors.byKey(modelData.color, Services.Colors.foreground)
                readonly property string decoration: kind === "polybar" && !breaker
                    ? (modelData.style ?? Services.Settings.defaultStyleFor(modelData.type)) : "none"

                width: leadingGap + body.width
                height: strip.height

                Item {
                    id: body
                    x: cell.leadingGap
                    width: cell.breaker ? Services.Settings.separatorWidth(cell.modelData) : label.implicitWidth + cell.pad * 2
                    height: parent.height

                    BarUi.WidgetSurface {
                        anchors.fill: parent
                        visible: cell.kind === "pill" && !cell.breaker
                        role: cell.role
                        cornerRadius: root.profile.pillRadius
                        fill: root.surfaceColor
                    }
                    // Polybar decorations, as BarItem draws them.
                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: 1
                        visible: cell.decoration === "box" || cell.decoration === "pill"
                        radius: cell.decoration === "pill" ? height / 2 : 4
                        color: "transparent"
                        border.color: cell.accent
                        border.width: 1
                    }
                    Rectangle {
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 1
                        width: parent.width
                        height: 2
                        visible: cell.decoration === "underline"
                        color: cell.accent
                    }

                    Components.StyledText {
                        id: label
                        anchors.centerIn: parent
                        textFormat: Text.RichText
                        font.family: Services.Settings.fontFamily
                        font.pixelSize: Services.Settings.fontSize
                        color: cell.accent
                        text: {
                            const w = cell.modelData;
                            if (cell.breaker)
                                return w.hideGlyph ? "" : Services.Icons.esc((w.glyph ?? "").trim());
                            const icon = Services.Icons.markup(Services.WidgetCatalog.icon(w.type), w.iconSet ?? "auto", cell.accent);
                            const sample = root.samples[w.type] ?? (icon ? "" : Services.WidgetCatalog.name(w.type));
                            return icon + (icon && sample ? " " : "") + Services.Icons.esc(sample);
                        }
                    }
                }
            }
        }
    }
}
