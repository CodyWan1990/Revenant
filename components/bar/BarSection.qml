import QtQuick
import QtQuick.Layouts
import "../../services" as Services
import "../../lib/BarStyle.js" as BarStyle
import "../../lib/BarState.js" as BarState

/// Repeated dynamic-widget loader used by each TopBar section. It also applies
/// the bar's widget style (Settings.barWidgetStyle) to every widget centrally:
///   polybar  — as before: `polybarSpacing` apart, each widget's own BarItem
///              decoration, separators drawn as their glyph
///   pills    — a rounded WidgetSurface behind each widget, `barWidgetGap` apart
///   segments — neighbouring pills join into one strip (BarStyle.resolveRoles)
///   flat     — no surface, pill padding
/// A widget's `surface` field overrides the bar style for that widget.
///
/// Hover feedback is drawn here too, so every widget (user widgets included)
/// gets it without code of its own: over a clickable spot (any MouseArea that
/// takes a button), the surface steps up one tone, and one more while pressed
/// or while the widget's popup (Ui.openPopup) is open. A widget that draws its
/// own feedback sets `ownHoverFeedback: true` on its root (Workspaces).
RowLayout {
    id: root

    property var model: []
    property var hostBar: null
    /// Gap between widgets in the polybar style (what `spacing` used to be).
    property int polybarSpacing: 4

    readonly property var profile: hostBar?.profile ?? Services.Settings.sharedBar
    readonly property string widgetStyle: profile.widgetStyle
    readonly property bool duxStyle: widgetStyle !== "polybar"

    spacing: 0      // each cell adds its own leading gap (see cell.leadingGap)

    // Per-entry surface + on-screen state, feeding the segment roles.
    readonly property var surfaced: (model ?? []).map(e =>
        !BarStyle.isBreaker(e.type)
        && BarStyle.effectiveSurface(widgetStyle, e.surface ?? "inherit") === "pill")
    property var shownList: []
    readonly property var roles: BarStyle.resolveRoles(surfaced, shownList, widgetStyle === "segments")

    function setShown(i, v) {
        if (shownList[i] === v) return;
        const copy = shownList.slice();
        copy[i] = v;
        shownList = copy;
    }

    Repeater {
        model: root.model

        delegate: Item {
            id: cell
            required property var modelData
            required property int index

            readonly property string kind: BarStyle.effectiveSurface(root.widgetStyle,
                modelData.surface ?? "inherit")
            readonly property bool breaker: BarStyle.isBreaker(modelData.type)
            readonly property bool hasSurface: kind === "pill" && !breaker
            readonly property int pad: !breaker && (kind === "pill" || kind === "plain")
                ? root.profile.pillPadding : 0
            readonly property string role: root.roles[index] ?? "solo"

            // "Present" = the widget takes space. The cell itself is never hidden:
            // an invisible parent makes its child report invisible too, and
            // widgets that size themselves from their own `visible` (Wi-Fi,
            // notifications) would then stay at width 0 for good. Widgets that
            // hide themselves (Battery on a desktop, Bluetooth without an
            // adapter) already set implicitWidth 0, so width is the signal.
            readonly property real contentWidth: (loader.item as Item)?.implicitWidth ?? 0
            readonly property bool present: contentWidth > 0
            onPresentChanged: root.setShown(index, present)
            Component.onCompleted: root.setShown(index, present)

            readonly property int leadingGap: {
                if (index === 0 || !present || (root.duxStyle && modelData.type === "separator"))
                    return 0;
                if (!root.duxStyle) return root.polybarSpacing;
                return (role === "middle" || role === "last") ? 2 : root.profile.widgetGap;
            }

            Layout.fillHeight: true
            Layout.leftMargin: leadingGap
            Layout.preferredWidth: present ? contentWidth + 2 * pad : 0

            // Duck-typed: any widget root.
            readonly property var widget: loader.item
            readonly property bool feedbackOn: present && !breaker
                && !(widget?.ownHoverFeedback === true)
            readonly property bool overClickable: {
                if (!hover.hovered || !widget) return false;
                const p = cell.mapToItem(widget, hover.point.position.x, hover.point.position.y);
                return BarState.clickableAt(widget, p.x, p.y);
            }
            // The open WidgetPopup is this widget's if it hangs off it.
            readonly property bool popupOpen: {
                for (let p = Services.Ui.openPopup?.parentWidget ?? null; p; p = p.parent)
                    if (p === widget) return true;
                return false;
            }
            readonly property int level: feedbackOn
                ? BarState.feedbackLevel(overClickable, hover.hovered, press.active, popupOpen) : 0

            // On the cell, not on top: a HoverHandler above the widget would
            // hide the hover from the widget's own MouseAreas.
            HoverHandler {
                id: hover
                enabled: cell.feedbackOn
            }

            WidgetSurface {
                anchors.fill: parent
                visible: cell.hasSurface && cell.present
                role: cell.role
                cornerRadius: root.profile.pillRadius
                fill: root.hostBar?.widgetSurfaceColor ?? Services.Colors.widgetSurface
                level: cell.level
            }

            // No surface (polybar, flat): a wash over the widget's height
            // (polybar: BarItem's 1px inset; flat: a pill's inset).
            HoverFill {
                anchors.fill: parent
                anchors.topMargin: cell.kind === "polybar" ? 1 : 4
                anchors.bottomMargin: anchors.topMargin
                visible: !cell.hasSurface && cell.feedbackOn
                level: cell.level
            }

            Loader {
                id: loader
                anchors.fill: parent
                anchors.leftMargin: cell.pad
                anchors.rightMargin: cell.pad
                // Every type is a file in widgets/ (services/WidgetCatalog.qml).
                source: Services.WidgetCatalog.url(cell.modelData.type)
                onLoaded: {
                    if (item && "bar" in item) item.bar = root.hostBar;
                    if (item && "instance" in item) item.instance = cell.modelData;
                }
            }

            // Above the widget: a PointHandler only takes a passive grab, so
            // it sees the press and the widget's MouseArea still gets it (one
            // on the cell would come after the MouseArea had taken it).
            Item {
                anchors.fill: parent
                z: 1
                PointHandler {
                    id: press
                    enabled: cell.feedbackOn
                    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                }
            }
        }
    }
}
