import QtQuick
import "../../services" as Services

/// A stand-in for the bar (panels/TopBar.qml) that a widget gets as its
/// `bar` when the widget options editor previews it. It carries exactly what
/// widgets read from `bar` (fonts, height, profile, surface colour, …) for
/// the bar being edited, plus `preview: true`. A widget with
/// `preview: "sample"` (WidgetCatalog) checks `bar.preview` and then starts
/// no Process/Timer and shows sample data. There is no screen and no
/// Control Center, so popups anchored to them can't open.
QtObject {
    /// Always true: what widgets test to stay inert.
    readonly property bool preview: true

    /// The edited bar's monitor ("" = the shared bar) and its profile.
    property string outputName: ""
    property var profile: Services.Settings.barFor(outputName)
    /// The monitor whose workspaces / windows a previewed widget shows (there
    /// is no `screen`): the edited bar's, else the focused one, else the primary.
    readonly property string screenName: outputName
        || (Services.Wm.focusedScreen?.name ?? "") || Services.Wm.primaryOutput

    // ─── What TopBar exposes, same names and sources ───
    readonly property bool isPrimary: true
    readonly property var screen: null
    readonly property var controlCenter: null
    readonly property color widgetSurfaceColor: Services.Colors.blend(
        Services.Colors.background, Services.Colors.foreground, (profile?.pillTint ?? 0) / 100)
    readonly property string fontFamily: Services.Settings.fontFamily
    readonly property var fontFamilies: [Services.Settings.fontFamily, "Noto Color Emoji"]
    readonly property int fontSize: Services.Settings.fontSize
    readonly property int smallFontSize: Math.max(1, fontSize - 3)
    /// The bar's height (TopBar's implicitHeight comes from the profile).
    readonly property int implicitHeight: profile?.height ?? 30
    readonly property int height: implicitHeight
    /// The preview strip's width (set by WidgetPreview).
    property int width: 0
}
