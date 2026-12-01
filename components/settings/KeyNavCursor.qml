import QtQuick
import "../../lib/VimKeys.js" as Vim

/// A keyboard row cursor over an arbitrary subtree of settings controls.
///
/// The stops are collected rather than declared: point `scope` at the item
/// holding the rows and this walks it, so adding a setting stays one line of
/// QML with no navigation bookkeeping. Two shapes are recognised, and both
/// already existed before this drove them:
///
///   leaf       `cursor` (bool) + keyActivate() + optional keyAdjust(delta)
///   composite  `selectableCount` + cursorIndex + activateAt(i)
///              + optional adjustAt(i, delta)   — see MonitorSetup
///
/// A leaf may also be a **grid stop** (one stop that moves in 2-D inside
/// itself; components/settings/KeyNavGrid.qml is the shared one):
///
///   keyNavigate(dx, dy) → bool   arrow keys while it holds the cursor
///                                (dx, dy ∈ -1/0/1). true = it moved inside
///                                (or swallowed the key); false = let the
///                                cursor leave as usual (Up on its top row).
///   keyEnter(delta)              optional; the cursor just arrived, coming
///                                down (+1) or up (-1), so it can pick the
///                                cell to show (first row / last row / kept).
///   keyPress(key, text, mods) → bool
///                                optional, on any stop: other keys while it
///                                holds the cursor (Home/End/PageUp/PageDown,
///                                letters, Delete). true = handled.
///
/// Up/Down go to keyNavigate(0, ±1) first and Left/Right to
/// keyNavigate(±1, 0) instead of keyAdjust. A stop without keyNavigate
/// behaves exactly as before.
///
/// A subtree marked `keyNavSkip` is left alone entirely, which is how BarWidgetsPage
/// keeps its drag-and-drop widget list out of the cursor's way.
///
/// Used by SettingsPage (the body of five settings tabs) and directly by
/// BarWidgetsPage, whose scrolling column mixes navigable rows with that widget list.
QtObject {
    id: nav

    /// Subtree to walk. Everything below it is fair game unless marked.
    property Item scope: null
    /// Scrolled so the cursor stays visible, when the scope lives in one.
    property Flickable flick: null
    /// Height at the top of the flickable that something pinned covers (the
    /// widget options editor's header): a stop under it counts as hidden.
    property int topInset: 0

    /// The part of the page a section jump just showed (SettingsPage
    /// entryItem): entering the page from above starts there.
    property Item entryHint: null

    /// Which stop holds the cursor; -1 for none (the mouse-only default).
    property int cursorIndex: -1
    /// Flat stop list: { item, sub } — `sub` indexes within a composite.
    property var stops: []
    readonly property int stopCount: stops.length

    /// Recompute the stop list. Rows appear and vanish as values change — a
    /// `preset` row reveals a custom field, the workspace list fans out per
    /// workspace, a section collapses — so this runs
    /// whenever the scope's shape changes, not just once.
    /// The cursor stays on its stop when stops appear or vanish around it (a
    /// "Back to …" button showing up above a grid); only when its own stop
    /// is gone does it keep the index (clamped).
    function refresh() {
        if (!scope)
            return;
        const held = stops[cursorIndex];
        let found = [];
        collect(scope, found);
        stops = found;
        const same = held ? found.findIndex(s => s.item === held.item && s.sub === held.sub) : -1;
        if (same >= 0 && same !== cursorIndex)
            setCursor(same);
        else if (cursorIndex >= found.length)
            setCursor(found.length - 1);
        else
            paint();
    }

    function collect(node, out) {
        const kids = node.children ?? [];
        for (let i = 0; i < kids.length; i++) {
            const kid = kids[i];
            if (!kid || kid.visible === false || kid.keyNavSkip === true)
                continue;
            if (kid.selectableCount !== undefined) {
                for (let s = 0; s < kid.selectableCount; s++)
                    out.push({ item: kid, sub: s });
                continue;   // composites route their own stops
            }
            if (kid.keyActivate !== undefined) {
                out.push({ item: kid, sub: 0 });
                continue;
            }
            // A wrapper: LabeledSettingRow, Card, a bare Item holding a
            // button, a Loader. Descend, so call sites need no markup. A
            // Loader's item is usually its child too: walked once, below.
            if (kid.item !== undefined && kid.item !== null && kid.item.parent !== kid)
                collect(kid.item, out);
            collect(kid, out);
        }
    }

    /// Push the cursor flag down. Composites take an index, leaves a bool, and
    /// everything else is cleared — so no stale highlight survives a rebuild.
    function paint() {
        for (let i = 0; i < stops.length; i++) {
            const stop = stops[i];
            const on = i === cursorIndex;
            if (stop.item.selectableCount !== undefined) {
                if (on)
                    stop.item.cursorIndex = stop.sub;
                else if (stop.item.cursorIndex === stop.sub)
                    stop.item.cursorIndex = -1;
            } else {
                stop.item.cursor = on;
            }
        }
    }

    function setCursor(index) {
        cursorIndex = Math.max(-1, Math.min(stops.length - 1, index));
        paint();
        ensureVisible();
    }

    /// Move by `delta`, clamping. Returns false when it would run off the top,
    /// which is how a host knows to park on its tab row instead.
    function stepCursor(delta) {
        if (stops.length === 0)
            return false;
        if (cursorIndex < 0) {
            setCursor(delta > 0 ? entryIndex() : stops.length - 1);
            enterStop(delta);
            return true;
        }
        if (navigateStop(0, delta))
            return true;
        if (cursorIndex + delta < 0)
            return false;
        const before = cursorIndex;
        setCursor(cursorIndex + delta);
        if (cursorIndex !== before)
            enterStop(delta);
        return true;
    }

    /// Grid stops (see the header): give the arrow to the stop under the
    /// cursor. true = it used it, so the cursor stays on that stop; always
    /// false for a stop without keyNavigate.
    function navigateStop(dx, dy) {
        const item = stops[cursorIndex]?.item;
        return !!item && item.keyNavigate !== undefined && item.keyNavigate(dx, dy) === true;
    }

    /// Tell the stop the cursor just landed on which way it came (+1 down, -1 up).
    function enterStop(delta) {
        const item = stops[cursorIndex]?.item;
        if (item && item.keyEnter !== undefined)
            item.keyEnter(delta);
    }

    /// Any other key in the page zone (SettingsWindow → SettingsPage.keyPress):
    /// the stop under the cursor's keyPress, when it has one. true = handled.
    function keyPress(key, text, modifiers) {
        const item = stops[cursorIndex]?.item;
        return !!item && item.keyPress !== undefined && item.keyPress(key, text, modifiers) === true;
    }

    function activate() {
        const stop = stops[cursorIndex];
        if (!stop)
            return;
        if (stop.item.activateAt !== undefined)
            stop.item.activateAt(stop.sub);
        else if (stop.item.keyActivate !== undefined)
            stop.item.keyActivate();
    }

    function adjust(delta) {
        const stop = stops[cursorIndex];
        if (!stop)
            return;
        if (stop.item.keyNavigate !== undefined)
            navigateStop(delta, 0);
        else if (stop.item.adjustAt !== undefined)
            stop.item.adjustAt(stop.sub, delta);
        else if (stop.item.keyAdjust !== undefined)
            stop.item.keyAdjust(delta);
    }

    function clearCursor() {
        cursorIndex = -1;
        paint();
    }

    /// Vim mode gg (edge -1) / G (edge +1): the cursor to the first / last
    /// stop, telling it where it came from like stepCursor does.
    function jumpCursor(edge) {
        if (stops.length === 0)
            return;
        // A grid under the cursor goes to its first / last cell first.
        if (stops[cursorIndex]?.item.keyNavigate !== undefined
                && keyPress(edge < 0 ? Qt.Key_Home : Qt.Key_End, "", 0))
            return;
        const target = edge < 0 ? 0 : stops.length - 1;
        if (target === cursorIndex)
            return;
        setCursor(target);
        enterStop(edge < 0 ? 1 : -1);
    }

    /// Vim mode Ctrl+d (dir +1) / Ctrl+u (dir -1): about half a screen.
    /// Always the same number of stops (halfPageStops) both ways, so Ctrl+d
    /// then Ctrl+u comes back to the same row unless an end clamped the move.
    function halfPage(dir) {
        if (stops.length === 0)
            return;
        if (cursorIndex < 0) {
            stepCursor(dir);
            return;
        }
        const item = stops[cursorIndex].item;
        if (item.keyNavigate !== undefined && keyPress(dir > 0 ? Qt.Key_PageDown : Qt.Key_PageUp, "", 0))
            return;
        const target = Math.max(0, Math.min(stops.length - 1, cursorIndex + dir * halfPageStops()));
        if (target === cursorIndex)
            return;
        setCursor(target);
        enterStop(dir);
    }

    /// How many stops half a view holds, at the page's mean spacing between
    /// stops; at least one. Without a flickable to measure, five.
    function halfPageStops() {
        if (!flick || flick.height <= 0 || stops.length < 2)
            return 5;
        const spacing = Math.abs(stopTop(stops.length - 1) - stopTop(0)) / (stops.length - 1);
        return Vim.halfRows(flick.height, spacing);
    }

    /// Where stop `index` starts in the flickable's content.
    function stopTop(index) {
        return stops[index].item.mapToItem(flick.contentItem, 0, 0).y;
    }

    /// Where the cursor comes in from above: the first stop at or below
    /// `entryHint` (the section a page just scrolled to), else the first stop.
    function entryIndex() {
        if (!entryHint || !flick)
            return 0;
        const top = entryHint.mapToItem(flick.contentItem, 0, 0).y;
        const index = stops.findIndex((stop, i) => stopTop(i) >= top);
        return index < 0 ? 0 : index;
    }

    /// Scroll the cursor's row into view, with a row of margin so it never
    /// sits flush against an edge.
    function ensureVisible() {
        const stop = stops[cursorIndex];
        if (!flick || !stop || flick.height <= 0)
            return;
        const top = stop.item.mapToItem(flick.contentItem, 0, 0).y;
        const bottom = top + (stop.item.height || 40);
        const pad = 24;
        if (top - pad - topInset < flick.contentY)
            flick.contentY = Math.max(0, top - pad - topInset);
        else if (bottom + pad > flick.contentY + flick.height)
            flick.contentY = Math.min(Math.max(0, flick.contentHeight - flick.height),
                bottom + pad - flick.height);
    }
}
