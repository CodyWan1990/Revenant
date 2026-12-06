pragma Singleton

import QtQuick
import "." as Services

/// Shared UI tokens so panels and popups match — text sizes, fonts, spacing,
/// widths, radii, states, animation durations.
/// Radii scale from the user's Radius setting (12 → the classic 12/8/4 look);
/// 0 means square everywhere, so no control may use a literal or
/// `height / 2` radius: use radiusSm/Md/Lg or pillRadius(h).
///
/// Font roles for Settings and widget popups.
/// The full table is docs/settings-ui.md.
///   uiFont   (sans)  words people read: page header (category, title), sidebar
///                    labels, Card title + description, OptionRow title +
///                    description + hint, SettingsToggle label + description,
///                    SectionHeader, LabeledSettingRow / StyledSlider /
///                    StyledDropdown labels, SegmentedControl and button
///                    captions inside Settings, StatusLine, LinkButton,
///                    ConfirmButton question.
///   monoFont (mono)  data: values (slider number, dropdown field and list),
///                    paths, keys and key help, IDs, numbers, commands,
///                    format codes, logs, text fields.
/// StyledText defaults to monoFont; a sans spot sets
/// `font.family: Services.Ui.uiFont`.
QtObject {
    // ─── Fonts ───
    /// Sans, for prose and labels (Settings → Fonts → Interface font).
    readonly property string uiFont: Services.Settings.uiFontFamily
    /// Mono Nerd Font, for data and glyphs (Settings → Fonts → Font).
    readonly property string monoFont: Services.Settings.fontFamily

    // ─── Text sizes for panels, popups and Settings (not the bar's text, which
    // follows Settings.fontSize). Each is scaled by Settings → Fonts → Panel
    // text size; at 100 % they are the shell's original pixel sizes.
    readonly property real textScale: Math.max(0.5, Services.Settings.panelTextScale / 100)
    /// A one-off size (big numbers, display text), scaled like the names below.
    function px(size) { return Math.round(size * textScale); }
    readonly property int textMicro: px(10)          // badges, tiny counts
    readonly property int textCaption: px(11)        // hints, key help, secondary lines
    readonly property int textSmall: px(12)          // descriptions, metadata
    readonly property int textBody: px(13)           // most text
    readonly property int textBodyLarge: px(14)      // list rows, emphasised body
    readonly property int textSubtitle: px(15)       // section headers, card titles
    readonly property int textSubtitleLarge: px(16)
    readonly property int textTitle: px(17)          // panel and popup titles
    readonly property int textHeading: px(20)        // page headings

    readonly property int radiusLg: Math.max(0, Math.min(24, Services.Settings.shellRadius))
    readonly property int radiusMd: Math.round(radiusLg * 2 / 3)
    readonly property int radiusSm: Math.round(radiusLg / 3)
    /// Radius for a pill-shaped part `h` tall (switch track and thumb, slider
    /// handle, status dot): round at the default Radius, square at 0.
    function pillRadius(h) { return Math.min(h / 2, radiusLg); }

    // ─── Spacing (layout px, not scaled with text) ───
    readonly property int spaceXs: 4
    readonly property int spaceSm: 8
    readonly property int spaceMd: 12
    readonly property int spaceLg: 16
    readonly property int spaceXl: 24
    /// Between rows inside a Card.
    readonly property int rowSpacing: spaceMd
    /// Between Cards on a page: more than rows, so cards read as groups.
    readonly property int cardSpacing: spaceXl

    // ─── Widths (scaled with text, since they hold text) ───
    /// Cap for description / hint text, about 75 characters of textSmall
    /// sans. Use `width: Math.min(parent.width, Ui.proseWidth)`.
    readonly property int proseWidth: px(520)
    /// The one label column for label | control rows (LabeledSettingRow,
    /// StyledSlider / StyledDropdown `labelWidth`, compact sliders).
    readonly property int labelWidth: px(140)
    readonly property int settingsPageMaxWidth: px(1160)
    readonly property int fieldHeight: Math.max(32, textBodyLarge + spaceSm)
    function fitLabel(availableWidth, preferredWidth) {
        return Math.max(0, Math.min(preferredWidth, Math.floor(availableWidth * 0.38)));
    }
    /// Widest a slider track gets; past it the row leaves space on the right.
    readonly property int sliderMaxWidth: px(360)
    /// Fixed value column after a slider, so tracks line up row to row.
    readonly property int sliderTrackHeight: 10
    readonly property int sliderThumbSize: 16
    readonly property int sliderValueWidth: px(64)

    // ─── States ───
    /// Opacity of a control with `enabled: false` (TextButton's value).
    readonly property real disabledOpacity: 0.5
    /// Opacity for a control that honours `enabled`:
    /// `opacity: Services.Ui.enabledOpacity(root)`. Item.enabled propagates,
    /// so only the topmost disabled item dims; one inside an ancestor that
    /// already dims stays at 1 instead of compounding to 0.25.
    function enabledOpacity(item) {
        if (!item || item.enabled)
            return 1;
        for (let p = item.parent; p; p = p.parent) {
            if (p.enabled)
                break;
            if (p.opacity < 1)
                return 1;
        }
        return disabledOpacity;
    }

    readonly property string surfaceStyle: Services.Settings.shellSurfaceStyle
    readonly property color panelColor: surfaceStyle === "tonal"
        ? Services.Colors.surfaceContainerLow : Services.Colors.background
    readonly property bool accentFrame: surfaceStyle !== "tonal" && surfaceStyle !== "flat"
    readonly property int frameWidth: surfaceStyle === "flat" ? 0 : accentFrame ? 2 : 1
    readonly property color frameColor: accentFrame ? Services.Colors.accent : Services.Colors.outlineVariant
    readonly property color cardColor: surfaceStyle === "flat" ? panelColor : Services.Colors.surfaceContainer

    readonly property color fieldColor: Services.Colors.surfaceContainerHigh
    readonly property color menuHoverColor: Services.Colors.surfaceContainerHighest
    readonly property color menuSelectionColor: Services.Colors.primaryContainer
    readonly property color menuSelectionText: Services.Colors.primaryContainerText
    readonly property color subtleBorder: Services.Colors.blend(panelColor, Services.Colors.foreground, 0.13)

    readonly property int durOpen: Services.Settings.shellAnimations ? 180 : 0
    readonly property int durClose: Services.Settings.shellAnimations ? 120 : 0
    // Hover / selection colour fades and indicator slides inside a window.
    readonly property int durFast: Services.Settings.shellAnimations ? 90 : 0

    /// The OverlayPanel currently holding exclusive keyboard focus, or null.
    /// Kept here rather than in the panels because it is one seat-wide fact:
    /// only one window has X keyboard focus, so a second panel opening has to
    /// take the first one down. OverlayPanel maintains it.
    property var exclusivePanel: null
    /// The WidgetPopup currently open, or null. Opening one (by click or by
    /// key, e.g. weather) closes the last.
    property var openPopup: null

    /// Clamp arrow-key navigation over a grid of `count` items in `cols`
    /// columns. dir: "left"|"right"|"up"|"down". Clamps rather than wraps, so
    /// holding a direction settles at an edge instead of jumping across.
    /// Shared by the launcher's three grids and the welcome screen.
    function gridStep(idx, count, cols, dir) {
        if (dir === "left")  return Math.max(0, idx - 1);
        if (dir === "right") return Math.min(count - 1, idx + 1);
        if (dir === "up")    return idx >= cols ? idx - cols : idx;
        return idx + cols < count ? idx + cols : idx;   // "down"
    }
}
