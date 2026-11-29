import QtQuick
import "../../services" as Services

/// A grid of tiles that is one KeyNavCursor stop (the "grid stop" in
/// KeyNavCursor's header): the arrows move a cell cursor inside it, Up on the
/// top row hands the cursor back to the stop above, Enter activates the cell.
/// Used by Settings → Themes & wallpapers (Looks, Colours, Wallpapers).
///
/// The owner sets `model`, `delegate`, `height`, `cellHeight` (and, if it
/// wants, `minCellWidth`). Delegates read `GridView.view.selectedIndex` /
/// `selectionVisible` for the cursor look (InteractiveListRow `selected`),
/// set `selectedIndex` on hover (hover moves the cursor, as everywhere) and
/// call `activated(index)` on click, so mouse and keyboard end in one place.
///
///   selectedIndex       the cell cursor; kept while the stop isn't current
///   selectionVisible    draw the cursor: the stop holds the KeyNavCursor, or
///                       the pointer is over a cell
///   columns             cells per row, from width / minCellWidth
///   extraKeys           Qt keys the owner handles itself while this stop
///                       holds the cursor (Looks: Qt.Key_E, Qt.Key_Delete);
///                       each fires extraKeyPressed(key, selectedIndex)
///   activated(index)    Enter, or a delegate's click
///   showIndex(index)    put the cursor on a cell and scroll to it (owners
///                       resetting the cursor after a model change)
///
/// Keyboard: arrows via Ui.gridStep; Home/End first/last;
/// PageUp/PageDown ± the rows that fit in `height`; the cursor cell is kept in
/// view (positionViewAtIndex Contain). Letters other than extraKeys are not
/// taken, so the page's type-to-search (SettingsPage pageKey) still gets them.
GridView {
    id: grid

    /// KeyNavCursor leaf flag.
    property bool cursor: false
    property int selectedIndex: 0
    /// The pointer is over one of the cells (delegates set it on enter; it
    /// clears when the pointer leaves the grid).
    property bool pointerInCell: false
    readonly property bool selectionVisible: cursor || (pointerInCell && hover.hovered)
    property int minCellWidth: Services.Ui.px(240)
    readonly property int columns: Math.max(1, Math.floor(width / minCellWidth))
    property var extraKeys: []
    /// Rows that fit in the view: PageUp/PageDown move by this many.
    readonly property int visibleRows: Math.max(1, Math.floor(height / Math.max(1, cellHeight)))

    signal activated(int index)
    signal extraKeyPressed(int key, int index)

    cellWidth: Math.floor(width / columns)
    clip: true
    boundsBehavior: Flickable.StopAtBounds
    currentIndex: selectedIndex

    HoverHandler {
        id: hover
        onHoveredChanged: if (!hovered) grid.pointerInCell = false
    }

    /// Put the cell cursor on `index` (clamped) and scroll it into view.
    function showIndex(index) {
        if (count === 0)
            return;
        selectedIndex = Math.max(0, Math.min(count - 1, index));
        positionViewAtIndex(selectedIndex, GridView.Contain);
        // Whole rows: Contain can stop mid-row and leave the top row cut in
        // half; scroll on to the next row boundary while the cell stays in view.
        const offset = contentY - originY;
        const cut = offset % cellHeight;
        if (cut > 0.5) {
            const snapped = Math.min(offset - cut + cellHeight, Math.max(0, contentHeight - height));
            const rowTop = Math.floor(selectedIndex / columns) * cellHeight;
            if (rowTop >= snapped && rowTop + cellHeight <= snapped + height)
                contentY = originY + snapped;
        }
    }

    /// Is cell `index` wholly inside the view?
    function cellInView(index) {
        const top = Math.floor(index / columns) * cellHeight - (contentY - originY);
        return top >= 0 && top + cellHeight <= height;
    }

    /// Enter (KeyNavCursor leaf).
    function keyActivate() {
        if (selectedIndex >= 0 && selectedIndex < count)
            activated(selectedIndex);
    }

    /// Arrow keys (KeyNavCursor grid stop): true = moved (or stayed) inside;
    /// false only on an empty grid and for Up on the top row, so the cursor
    /// leaves for the stop above.
    function keyNavigate(dx, dy) {
        if (count === 0)
            return false;
        const index = Math.max(0, Math.min(count - 1, selectedIndex));
        if (dy < 0 && index < columns)
            return false;
        const dir = dx < 0 ? "left" : dx > 0 ? "right" : dy < 0 ? "up" : "down";
        showIndex(Services.Ui.gridStep(index, count, columns, dir));
        return true;
    }

    /// The cursor arrived from the stop above (+1) or below (-1). The cell is
    /// kept (the model may have shrunk meanwhile); coming up from below to a
    /// cell scrolled away, the first cell of the last row.
    function keyEnter(delta) {
        if (count === 0)
            return;
        const index = Math.max(0, Math.min(count - 1, selectedIndex));
        showIndex(delta < 0 && !cellInView(index) ? Math.floor((count - 1) / columns) * columns : index);
    }

    /// Other keys while this stop holds the cursor: Home/End, PageUp/PageDown
    /// and the owner's extraKeys (without Ctrl/Alt). Letters otherwise pass
    /// through to the page's type-to-search.
    function keyPress(key, text, modifiers) {
        if (count === 0 || (modifiers & (Qt.ControlModifier | Qt.AltModifier)))
            return false;
        const page = visibleRows * columns;
        if (key === Qt.Key_Home) showIndex(0);
        else if (key === Qt.Key_End) showIndex(count - 1);
        else if (key === Qt.Key_PageUp) showIndex(selectedIndex - page);
        else if (key === Qt.Key_PageDown) showIndex(selectedIndex + page);
        else if (extraKeys.includes(key)) extraKeyPressed(key, selectedIndex);
        else return false;
        return true;
    }
}
