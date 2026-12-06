import QtQuick
import QtQuick.Controls as Controls
import "../../services" as Services
import ".." as Components

/// Standard scrollable body used by settings tabs, with the keyboard row
/// cursor the launcher drives. The walking lives in KeyNavCursor, which BarWidgetsPage
/// also uses over its own column; this just supplies the scope and forwards
/// the calls AppLauncher makes.
Flickable {
    id: root

    default property alias content: contentColumn.data
    property int horizontalPadding: 16
    property int verticalPadding: 12
    /// Pages hold Cards, which sit further apart than the rows inside them.
    property int contentSpacing: Services.Ui.cardSpacing
    property int trailingScrollPadding: 32
    readonly property int rowWidth: width - horizontalPadding * 2
    /// The Settings window is open with this page in it. A page stays loaded
    /// while the window is hidden, so scans and polls should follow this, not
    /// the page's lifetime. SettingsWindow binds it at creation; a standalone
    /// page is shown by default.
    property bool pageShown: true

    contentHeight: contentColumn.implicitHeight + trailingScrollPadding
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    Controls.ScrollBar.vertical: Components.SurfaceScrollBar {
        visible: root.contentHeight > root.height
    }

    // ─── keyboard row cursor (see KeyNavCursor) ───
    // Bindings rather than aliases: an alias cannot target a member of an
    // object-typed property, and fails silently enough to look like the whole
    // tab is broken.
    readonly property int cursorIndex: nav.cursorIndex
    readonly property int stopCount: nav.stopCount
    /// The part a section jump just scrolled to (FontsPage, NetworkPage):
    /// the row cursor enters the page there, once, instead of at its top.
    property Item entryItem: null
    function stepCursor(delta) {
        const moved = nav.stepCursor(delta);
        entryItem = null;
        return moved;
    }
    function setCursor(index) { nav.setCursor(index); }
    function activate() { nav.activate(); }
    function adjust(delta) { nav.adjust(delta); }
    function clearCursor() { nav.clearCursor(); }
    function refreshStops() { nav.refresh(); }
    /// Position the column now instead of at the next frame, so a page that
    /// just showed or hid rows can scroll by the new contentHeight.
    function layoutNow() { contentColumn.forceLayout(); }
    /// A key the window has no binding for, while the page zone has the keyboard
    /// (SettingsWindow). The stop under the cursor sees it first (KeyNavCursor
    /// keyPress); true = handled. A page may add `pageKey(key, text, modifiers)`
    /// for keys the cursor's stop didn't take (type-to-search, Ctrl+1/2/3).
    function keyPress(key, text, modifiers) { return nav.keyPress(key, text, modifiers); }
    /// Vim mode (docs/vim-mode.md): gg / G and Ctrl+d / Ctrl+u in the page zone.
    function jumpCursor(edge) { nav.jumpCursor(edge); }
    function halfPage(dir) { nav.halfPage(dir); }

    property KeyNavCursor nav: KeyNavCursor {
        scope: contentColumn
        flick: root
        entryHint: root.entryItem
    }

    Component.onCompleted: nav.refresh()
    onHeightChanged: nav.ensureVisible()
    // Rows appearing or disappearing changes the stop list; the column's
    // height is the cheapest signal that something did. Deferred: these fire
    // while a Repeater is still tearing rows down, and walking a dying row
    // (reading its keyActivate) logs "evaluate a function in an invalid
    // context"; callLater also folds a burst of changes into one walk.
    Connections {
        target: contentColumn
        function onImplicitHeightChanged() { Qt.callLater(nav.refresh); }
        function onChildrenChanged() { Qt.callLater(nav.refresh); }
    }

    Column {
        id: contentColumn
        width: root.width
        topPadding: root.verticalPadding
        bottomPadding: root.verticalPadding
        spacing: root.contentSpacing
    }
}
