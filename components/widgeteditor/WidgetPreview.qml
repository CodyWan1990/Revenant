import QtQuick
import "../../services" as Services
import "../../lib/BarStyle.js" as BarStyle
import "../../lib/ClickAction.js" as ClickAction
import "../bar" as BarUi
import ".." as Components

/// The widget options editor's preview strip: the widget on a piece of bar
/// (bar background, bar height, its own surface / decoration / colour),
/// inert. Clicks and scrolls on it are caught by a shield and described
/// above the strip ("Left click → Show the calendar"), never run. How the
/// widget is shown follows WidgetCatalog.previewMode(type):
///   live    the real widget, loaded with a PreviewBar as its `bar`
///   sample  the real widget too; it sees bar.preview and starts no process
///           or timer, showing sample data
///   drawn   not loaded: the catalog icon + previewSample text
/// A loaded widget that hides itself (no backlight, no player) is drawn
/// greyed instead, with why. Scaled down to fit when wider than the strip.
/// Not a keyboard stop.
Column {
    id: root
    width: parent ? parent.width : 0
    spacing: Services.Ui.spaceXs

    /// The instance being edited and the bar it is on.
    property var widget: null
    property string outputName: ""
    readonly property string type: widget?.type ?? ""
    readonly property string mode: Services.WidgetCatalog.previewMode(type)
    readonly property bool loadsWidget: mode !== "drawn" && type !== ""
    readonly property bool userType: Services.WidgetCatalog.isUser(type)

    /// The last gesture on the strip, described ("" before any).
    property string lastGesture: ""

    readonly property BarUi.PreviewBar previewBar: BarUi.PreviewBar {
        outputName: root.outputName
        width: strip.width
    }
    readonly property var profile: previewBar.profile

    // `var`: the loaded widget is duck-typed (any widget root).
    readonly property var item: live.item
    /// Loaded and taking room on the bar.
    readonly property bool shown: !!item && item.visible !== false && (item.implicitWidth ?? 0) > 0
    /// What the strip says when the widget hides itself.
    readonly property string hiddenNote: loadsWidget && live.status === Loader.Ready && !shown
        ? "Hidden on your bar right now: " + (item?.previewNote || "it has nothing to show.") : ""

    /// "Left click → Show the calendar" for a gesture, from the widget's
    /// action rows, else its clickHint (WidgetCatalog.clickHintFor), else
    /// "the widget's own behaviour".
    function describe(gesture) {
        const names = { left: "Left click", middle: "Middle click", right: "Right click",
                        scroll: "Scroll", doubleLeft: "Double click" };
        return names[gesture] + " \u2192 " + describeAction(gesture);
    }
    function describeAction(gesture) {
        const row = Services.WidgetCatalog.actionsFor(type).find(r => r.gesture === gesture);
        if (row)
            return ClickAction.describe(Services.WidgetCatalog.valueOf(widget, row.key), row.builtins,
                id => Services.SettingsTabs.pageById(id)?.text ?? "");
        return Services.WidgetCatalog.clickHintFor(type, gesture) || "the widget's own behaviour";
    }

    // (Re)load on a type change, with `bar` and `instance` set before the
    // widget completes, so a widget that checks bar.preview never starts a
    // process (PolledProcess polls on completion).
    property bool completed: false
    function reload() {
        if (!completed)
            return;
        if (!loadsWidget) {
            live.source = "";
            return;
        }
        const url = Services.WidgetCatalog.url(type);
        // User widgets may not declare `bar`; they get it after loading.
        if (userType)
            live.source = url;
        else
            live.setSource(url, { bar: previewBar, instance: widget });
    }
    onLoadsWidgetChanged: reload()
    onTypeChanged: {
        lastGesture = "";
        reload();
    }
    Component.onCompleted: {
        completed = true;
        reload();
    }
    onWidgetChanged: if (item && "instance" in item) item.instance = widget

    // ● Live · clicks are shown here, not run              Left click → …
    Item {
        width: parent.width
        height: Math.max(modeText.implicitHeight, gestureText.implicitHeight)

        Components.StyledText {
            id: modeText
            width: Math.min(implicitWidth, parent.width / 2)
            textFormat: Text.StyledText
            text: "<font color='" + Services.Icons.hex(root.shown ? Services.Colors.green : Services.Colors.surfaceVariantText)
                + "'>\u25cf " + (!root.loadsWidget ? "Picture" : root.mode === "sample" ? "Sample" : "Live")
                + "</font> \u00b7 clicks are shown here, not run"
            color: Services.Colors.surfaceVariantText
            font.family: Services.Ui.uiFont
            font.pixelSize: Services.Ui.textSmall
            elide: Text.ElideRight
        }
        Components.StyledText {
            id: gestureText
            anchors.right: parent.right
            width: Math.min(implicitWidth, parent.width - modeText.width - Services.Ui.spaceLg)
            horizontalAlignment: Text.AlignRight
            textFormat: Text.PlainText
            text: root.lastGesture || root.describe("left")
            color: root.lastGesture ? Services.Colors.accent : Services.Colors.foreground
            font.family: Services.Ui.monoFont
            font.pixelSize: Services.Ui.textSmall
            elide: Text.ElideLeft
        }
    }

    Rectangle {
        id: strip
        width: parent.width
        height: root.profile?.height ?? 30
        color: Services.Colors.background
        border.color: Services.Ui.subtleBorder
        border.width: 1
        clip: true

        // The widget in a cell styled as BarSection does it (surface,
        // padding), scaled down when wider than the strip.
        Item {
            id: cell
            readonly property string kind: BarStyle.effectiveSurface(root.profile?.widgetStyle ?? "",
                root.widget?.surface ?? "inherit")
            readonly property bool breaker: BarStyle.isBreaker(root.type)
            readonly property int pad: !breaker && (kind === "pill" || kind === "plain")
                ? (root.profile?.pillPadding ?? 0) : 0
            readonly property real fit: Math.min(1, (strip.width - 8) / Math.max(1, width))
            // Not `visible`: a hidden parent makes the widget report itself
            // hidden too, and `shown` would never come back.
            opacity: root.shown ? 1 : 0
            anchors.centerIn: parent
            width: (root.item?.implicitWidth ?? 0) + pad * 2
            height: strip.height
            scale: fit

            BarUi.WidgetSurface {
                anchors.fill: parent
                visible: cell.kind === "pill" && !cell.breaker
                cornerRadius: root.profile?.pillRadius ?? 0
                fill: root.previewBar.widgetSurfaceColor
            }

            Loader {
                id: live
                anchors.fill: parent
                anchors.leftMargin: cell.pad
                anchors.rightMargin: cell.pad
                onLoaded: {
                    if (root.userType && item && "bar" in item) item.bar = root.previewBar;
                    if (root.userType && item && "instance" in item) item.instance = root.widget;
                }
            }
        }

        // The drawn form: icon + sample, centred; greyed when the real
        // widget is hidden right now.
        Components.StyledText {
            anchors.centerIn: parent
            visible: !root.shown
            opacity: root.loadsWidget ? 0.5 : 1
            textFormat: Text.RichText   // Icons.markup output, escaped sample
            text: {
                const key = Services.WidgetCatalog.icon(root.type);
                const iconSet = Services.WidgetCatalog.look(root.type).icon ? root.widget?.iconSet ?? "auto" : "auto";
                const icon = key ? Services.Icons.markup(key, iconSet,
                    Services.Colors.byKey(root.widget?.color, Services.Colors.foreground)) : "";
                const sample = Services.WidgetCatalog.previewSample(root.type)
                    ?? (icon ? "" : Services.WidgetCatalog.name(root.type));
                return icon + (icon && sample ? " " : "") + Services.Icons.esc(sample);
            }
            font.family: root.previewBar.fontFamily
            font.pixelSize: root.previewBar.fontSize
        }

        // The shield: the widget never gets an event; gestures are described.
        MouseArea {
            anchors.fill: parent
            z: 10
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
            onClicked: mouse => root.lastGesture = root.describe(mouse.button === Qt.RightButton ? "right"
                : mouse.button === Qt.MiddleButton ? "middle" : "left")
            onDoubleClicked: mouse => { if (mouse.button === Qt.LeftButton) root.lastGesture = root.describe("doubleLeft"); }
            onWheel: wheel => root.lastGesture = root.describe("scroll")
        }
    }

    Components.StatusLine {
        width: parent.width
        kind: "info"
        text: root.hiddenNote
    }
}
