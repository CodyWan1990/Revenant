import QtQuick
import "../../services" as Services

/// Hover / press feedback for a bar widget that has no surface of its own
/// (polybar and flat styles, or one button inside a widget): a square wash of
/// the foreground, invisible at rest so the idle look is untouched.
Rectangle {
    /// 0 idle, 1 hovered, 2 pressed or popup open (lib/BarState.js).
    property int level: 0

    color: Services.Colors.withAlpha(Services.Colors.foreground,
        level === 2 ? 0.12 : level === 1 ? 0.06 : 0)
    Behavior on color { ColorAnimation { duration: Services.Ui.durFast } }
}
