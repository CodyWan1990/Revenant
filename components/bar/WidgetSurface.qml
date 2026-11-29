import QtQuick
import "../../services" as Services

/// Rounded surface behind one bar widget in the Dux styles (pills /
/// segments). A segment's joined side is squared off by an extra rect, so a
/// run reads as one strip rounded only at its ends. Drawn inside the bar
/// window by Qt: no compositor needed.
Item {
    id: surface

    /// "solo" | "first" | "middle" | "last" (components/BarStyle.js)
    property string role: "solo"
    property int vInset: 4
    property int cornerRadius: Services.Settings.barPillRadius
    property color fill: Services.Colors.widgetSurface
    /// Hover feedback, 0 idle / 1 hovered / 2 pressed or open
    /// (lib/BarState.js): one tonal step toward the foreground per level.
    property int level: 0
    property color tone: level === 0 ? fill
        : Services.Colors.blend(fill, Services.Colors.foreground, level === 2 ? 0.12 : 0.08)
    Behavior on tone { ColorAnimation { duration: Services.Ui.durFast } }

    Rectangle {
        id: body
        anchors.fill: parent
        anchors.topMargin: surface.vInset
        anchors.bottomMargin: surface.vInset
        radius: Math.min(surface.cornerRadius, height / 2)
        color: surface.tone
    }

    // Square off the right side (joined to the next widget).
    Rectangle {
        visible: surface.role === "first" || surface.role === "middle"
        anchors.right: body.right
        anchors.top: body.top
        anchors.bottom: body.bottom
        width: body.radius
        color: surface.tone
    }
    // Square off the left side (joined to the previous widget).
    Rectangle {
        visible: surface.role === "middle" || surface.role === "last"
        anchors.left: body.left
        anchors.top: body.top
        anchors.bottom: body.bottom
        width: body.radius
        color: surface.tone
    }
}
