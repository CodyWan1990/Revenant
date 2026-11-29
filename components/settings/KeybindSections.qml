import QtQuick
import "../../services" as Services

/// Settings → Keybinds: which sections of the list are open. Kept apart
/// from the page so it can be tested without an i3 config.
///
/// Two states: the browsing one (every section closed by default, kept for
/// the session under `pageId`), and one used while a search is active, where
/// every section with matches starts open. Changes made during a search touch
/// only the search state, so clearing the search brings the browsing state
/// back as it was; a new search text opens every match again.
QtObject {
    id: root
    /// SettingsTabs page id the browsing state is remembered under.
    property string pageId: "keybinds"
    /// The sections listed now (with rows under the search), in order.
    property var sections: []
    /// The page's search text.
    property string query: ""
    readonly property bool searching: query.trim() !== ""

    /// Open sections while browsing.
    property var expanded: Services.SettingsTabs.recall(pageId, "expanded", [])
    /// Sections closed by hand during the current search.
    property var searchCollapsed: []

    readonly property var openSections: sections.filter(name => isExpanded(name))
    readonly property bool allOpen: sections.length > 0 && openSections.length === sections.length

    /// Any section opened or closed (the owner refreshes its keyboard stops).
    signal toggled()

    onQueryChanged: searchCollapsed = []

    function isExpanded(name) {
        return searching ? !searchCollapsed.includes(name) : expanded.includes(name);
    }

    /// Make exactly `names` (of the listed sections) open.
    function setOpenSections(names) {
        if (searching) {
            searchCollapsed = sections.filter(name => !names.includes(name));
        } else {
            // Sections not listed now (none while browsing, normally) keep their state.
            expanded = expanded.filter(name => !sections.includes(name)).concat(names);
            Services.SettingsTabs.remember(pageId, "expanded", expanded);
        }
        toggled();
    }

    function setOpen(name, open) {
        if (isExpanded(name) === open) return;
        setOpenSections(open ? openSections.concat([name]) : openSections.filter(other => other !== name));
    }
    function toggle(name) { setOpen(name, !isExpanded(name)); }
    /// A jump chip: this section open, every other closed.
    function only(name) { setOpenSections([name]); }
    function setAll(open) { setOpenSections(open ? sections.slice() : []); }
}
