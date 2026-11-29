.pragma library
// Bar widget state rules, kept as pure functions so tests/barstate.qml can
// check them without a bar: the hover/press feedback level and the
// Workspaces label colour.

/// Feedback level of a clickable bar widget: 0 idle, 1 hovered,
/// 2 pressed or its popup open.
function feedbackLevel(clickable, hovered, pressed, open) {
    if (open) return 2;
    if (!clickable) return 0;
    if (pressed) return 2;
    return hovered ? 1 : 0;
}

/// Whether a click at (x, y), in `item`'s coordinates, lands on a MouseArea
/// that takes a button: an enabled, visible one with acceptedButtons set.
/// Duck-typed (`containsPress`) because widgets are arbitrary QML.
function clickableAt(item, x, y) {
    if (!item || !item.visible || !item.enabled) return false;
    if (item.containsPress !== undefined && item.acceptedButtons !== 0
            && x >= 0 && y >= 0 && x < item.width && y < item.height)
        return true;
    const kids = item.children;
    for (let i = 0; i < kids.length; i++) {
        const p = item.mapToItem(kids[i], x, y);
        if (clickableAt(kids[i], p.x, p.y)) return true;
    }
    return false;
}

/// Label colour for one workspace button, polybar-style. `s` holds the
/// state flags (focused, urgent, hovered, visible = on screen on another
/// output, occupied); `c` the colours (active, urgent, hover, visible,
/// occupied, vacant). `c.hover` null = hovering doesn't recolour.
/// Focused wins (i3 clears urgency once you look at it), then urgent, hover,
/// visible, occupied, the rest.
function workspaceColor(s, c) {
    if (s.focused) return c.active;
    if (s.urgent) return c.urgent;
    if (s.hovered && c.hover !== null) return c.hover;
    if (s.visible) return c.visible;
    if (s.occupied) return c.occupied;
    return c.vacant;
}
