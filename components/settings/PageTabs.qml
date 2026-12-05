import QtQuick
import "../../services" as Services
import ".." as Components

/// A Settings page's tab strip: SectionTabs in the sans font as one
/// KeyNavCursor stop. Left/Right switch tab, Enter does nothing. The owner
/// keeps the current tab (`current`) and switches on `selected(id)`.
///
///   sections   [{ id, title, icon }] as SectionTabs
///   counts     { id: number } badges
Item {
    id: root

    property var sections: []
    property string current: ""
    property var counts: ({})
    /// KeyNavCursor leaf flag.
    property bool cursor: false
    signal selected(string id)

    width: parent ? parent.width : 0
    implicitHeight: tabs.implicitHeight

    function keyActivate() {}
    /// The tab `delta` places from `current`; no wrap, nothing past the ends.
    function keyAdjust(delta) {
        const index = sections.findIndex(s => s.id === current);
        const next = index < 0 ? null : sections[index + delta];
        if (next)
            selected(next.id);
    }

    Components.SectionTabs {
        id: tabs
        width: parent.width
        fill: true
        sections: root.sections
        current: root.current
        counts: root.counts
        fontFamily: Services.Ui.uiFont
        // The cursor mark: a 2 px accent frame on the current tab.
        focusedId: root.cursor ? root.current : ""
        onSelected: id => root.selected(id)
    }
}
