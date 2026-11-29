import QtQuick
import "../../../services" as Services
import "../../appearance" as Appearance
import "../../../components/settings" as SettingsUi

/// Appearance ▸ Themes & wallpapers. A coordinator, top to bottom:
///   Now strip   Appearance.CurrentLook: the monitors as they look now, Save
///               as look, Back to <previous theme>
///   Tabs        Looks · Colours · Wallpapers (SettingsUi.PageTabs)
///   Tab body    LooksView (Settings.themePresets) · ColoursView (themes) ·
///               WallpapersView (pictures, per monitor); only the current one
///               is visible, sized to fill the page so the strip and the tabs
///               stay put and each grid scrolls inside itself
/// `section` (set by SettingsWindow for the IPC / alias ids presets, colours,
/// wallpapers) opens that tab. The tab is remembered for the session
/// (SettingsTabs.remember); the first visit opens Looks when there are any,
/// else Colours.
SettingsUi.SettingsPage {
    id: root
    anchors.fill: parent
    horizontalPadding: Services.Ui.spaceXl
    trailingScrollPadding: 0
    Component.onCompleted: { Services.Theme.refresh(); Services.Wallpaper.refresh(); }
    onPageShownChanged: if (pageShown) Services.Wallpaper.refresh()

    /// Set by SettingsWindow ("wallpapers", …): open that tab.
    property string section: ""
    onSectionChanged: if (section) { openTab(sectionTabs[section] ?? section); section = ""; }
    readonly property var sectionTabs: ({ presets: "looks", colours: "colours", wallpapers: "wallpapers" })

    readonly property var tabs: [
        { id: "looks", title: "Looks", icon: "\uf02e" },
        { id: "colours", title: "Colours", icon: "\uf1fc" },
        { id: "wallpapers", title: "Wallpapers", icon: "\uf03e" }
    ]
    property string tab: Services.SettingsTabs.recall("theme", "tab",
        (Services.Settings.themePresets ?? []).length > 0 ? "looks" : "colours")
    function openTab(id) {
        if (!tabs.some(t => t.id === id)) return;
        tab = id;
        Services.SettingsTabs.remember("theme", "tab", id);
    }
    // The bodies keep one height, so the column's height doesn't change and
    // SettingsPage wouldn't notice the swap by itself.
    onTabChanged: Qt.callLater(refreshStops)

    /// Which monitor a wallpaper click sets: "*" = all of them.
    property string wallpaperTarget: "*"

    /// Height left for the tab body under the strip and the tabs.
    readonly property int bodyHeight: Math.max(Services.Ui.px(320),
        height - tabStrip.y - tabStrip.height - contentSpacing - verticalPadding * 2)

    /// Esc (SettingsWindow): the innermost open thing first; false = nothing
    /// was open, so the window closes.
    function closeDetail() {
        if (nowStrip.cancelEdit()) return true;
        if (tab === "looks") return looksView.closeEditor();
        if (tab === "colours") return coloursView.clearSearch();
        if (tab === "wallpapers") return wallpapersView.cancelEdit() || wallpapersView.clearSearch();
        return false;
    }

    /// Keys the cursor's stop didn't take (SettingsPage.keyPress): Ctrl+1/2/3
    /// open a tab; plain typing goes to the current tab's search (Looks has
    /// none). Any other Ctrl/Alt combination is left alone.
    function pageKey(key, text, modifiers) {
        if (modifiers & Qt.AltModifier)
            return false;
        if (modifiers & Qt.ControlModifier) {
            const n = key - Qt.Key_1;
            if (n < 0 || n >= tabs.length)
                return false;
            openTab(tabs[n].id);
            return true;
        }
        if (tab === "colours") return coloursView.typeKey(key, text);
        if (tab === "wallpapers") return wallpapersView.typeKey(key, text);
        looksView.armedId = "";     // any other key cancels an armed Delete
        return false;
    }

    /// Vim mode's `/` (SettingsWindow.vimSearch): the cursor onto the current
    /// tab's search field, typing. false on Looks, which has none.
    function vimSearch() {
        const field = tab === "colours" ? coloursView.searchField
            : tab === "wallpapers" ? wallpapersView.searchField : null;
        if (!field)
            return false;
        moveCursorTo(field);
        field.keyActivate();
        return true;
    }

    /// Put the KeyNavCursor on `item` once the stops are rebuilt (an Edit
    /// drawer opened by key).
    function moveCursorTo(item) {
        refreshStops();
        const index = nav.stops.findIndex(s => s.item === item);
        if (index >= 0)
            setCursor(index);
    }

    Appearance.CurrentLook {
        id: nowStrip
        x: root.horizontalPadding; width: root.rowWidth
        onStopsChanged: Qt.callLater(root.refreshStops)
        onMonitorClicked: output => {
            root.wallpaperTarget = output;
            root.openTab("wallpapers");
        }
    }

    SettingsUi.PageTabs {
        id: tabStrip
        x: root.horizontalPadding; width: root.rowWidth
        sections: root.tabs
        current: root.tab
        counts: ({ looks: (Services.Settings.themePresets ?? []).length, colours: Services.Theme.themes.length,
                   wallpapers: Services.Wallpaper.files.length })
        onSelected: id => root.openTab(id)
    }

    // One box for the three bodies, so the column keeps its height. The tab
    // being left fades out over the new one (opacity only, inside the page);
    // keyNavSkip drops its stops at once, `enabled` its clicks.
    Item {
        x: root.horizontalPadding; width: root.rowWidth
        height: root.bodyHeight

        Appearance.LooksView {
            id: looksView
            anchors.fill: parent
            readonly property bool keyNavSkip: root.tab !== "looks"
            enabled: !keyNavSkip
            opacity: keyNavSkip ? 0 : 1
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: Services.Ui.durOpen } }
            onStopsChanged: Qt.callLater(root.refreshStops)
            onEditorOpened: item => Qt.callLater(root.moveCursorTo, item)
        }

        Appearance.ColoursView {
            id: coloursView
            anchors.fill: parent
            readonly property bool keyNavSkip: root.tab !== "colours"
            enabled: !keyNavSkip
            opacity: keyNavSkip ? 0 : 1
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: Services.Ui.durOpen } }
            onStopsChanged: Qt.callLater(root.refreshStops)
        }

        Appearance.WallpapersView {
            id: wallpapersView
            anchors.fill: parent
            readonly property bool keyNavSkip: root.tab !== "wallpapers"
            enabled: !keyNavSkip
            opacity: keyNavSkip ? 0 : 1
            visible: opacity > 0
            Behavior on opacity { NumberAnimation { duration: Services.Ui.durOpen } }
            target: root.wallpaperTarget
            onTargetPicked: output => root.wallpaperTarget = output
            onStopsChanged: Qt.callLater(root.refreshStops)
        }
    }
}
