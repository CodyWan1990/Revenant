pragma Singleton

import QtQuick
import "." as Services

/// Settings window sidebar, as data (the shape of Dux Shell's
/// Common/SettingsTabs.qml, MIT): categories with child pages, plus
/// separators. A category without children is itself a page.
///
/// Page entries: { id, text, nerd, material, source } where `source` is
/// relative to panels/ and `nerd` / `material` are the two icon flavours
/// (panels/SettingsWindow.qml picks one from Settings.iconSet).
/// Optional `requires: "<feature>"` (a key of Services.Wm.features, listed in
/// services/wm/WmBackend.qml) on a page or category hides it while the
/// running window manager's backend lacks that feature.
/// Optional `keywords: [...]` on a page (and on an alias, for one part of a
/// page) are extra words the sidebar search finds it by; see searchHit().
QtObject {
    readonly property bool i3Editors: Services.Settings.i3SettingsEnabled && Services.Wm.has("i3Config")
    readonly property bool bspwmEditor: Services.Settings.bspwmSettingsEnabled && Services.Wm.backend === "bspwm"

    readonly property var structure: [
        { id: "appearance", text: "Appearance", nerd: "", material: "palette", children: [
            { id: "theme", text: "Themes & wallpapers", nerd: "", material: "format_paint",
              source: "settings/pages/ThemePage.qml" },
            { id: "shell_style", text: "Shell style", nerd: "", material: "style",
              keywords: ["vim", "keys", "keyboard navigation"],
              source: "settings/pages/ShellStylePage.qml" },
            { id: "fonts", text: "Fonts & icons", nerd: "", material: "text_fields",
              keywords: ["text size", "font size", "typeface"], source: "settings/pages/FontsPage.qml" }
        ] },
        { separator: true },
        { id: "bar", text: "Bar", nerd: "", material: "storage", children: [
            { id: "bar_appearance", text: "Appearance", nerd: "", material: "colorize",
              source: "settings/pages/BarAppearancePage.qml" },
            { id: "bar_widgets", text: "Widgets", nerd: "", material: "view_agenda",
              source: "settings/pages/BarWidgetsPage.qml" }
        ] },
        { separator: true },
        { id: "shell", text: "Shell", nerd: "", material: "developer_board", children: [
            { id: "launcher", text: "Launcher", nerd: "", material: "apps",
              source: "settings/pages/LauncherPage.qml" },
            { id: "notifications", text: "Notifications", nerd: "", material: "notifications",
              source: "settings/pages/NotificationsPage.qml" },
            { id: "osd", text: "Volume popup", nerd: "", material: "volume_up",
              source: "settings/pages/OsdPage.qml" },
            { id: "screenshots", text: "Screenshots", nerd: "", material: "videocam",
              source: "settings/pages/ScreenshotsPage.qml" },
            { id: "weather", text: "Weather", nerd: "", material: "wb_cloudy",
              source: "settings/pages/WeatherPage.qml" },
            { id: "plugins", text: "Plugins", nerd: "󰐱", material: "apps",
              keywords: ["KDE Theme", "Plasma", "Dolphin", "Kate", "Okular", "GTK Theme", "Qt Theme", "Kitty Theme", "BSPWM Theme", "BSPWM Settings", "sxhkd Settings"],
              source: "settings/pages/PluginsPage.qml" }
        ] },
        { separator: true },
        { id: "network", text: "Network", nerd: "", material: "signal_wifi_4_bar",
          keywords: ["internet", "ethernet"], source: "settings/pages/NetworkPage.qml" },
        { separator: true },
        { id: "devices", text: "Devices", nerd: "", material: "memory", children: [
            { id: "bluetooth", text: "Bluetooth", nerd: "", material: "bluetooth",
              source: "settings/pages/BluetoothPage.qml" },
            { id: "monitors", text: "Monitors", nerd: "", material: "brightness_high",
              source: "settings/pages/MonitorsPage.qml" },
            { id: "keyboard", text: "Keyboard", nerd: "", material: "keyboard",
              source: "settings/pages/KeyboardPage.qml" },
            { id: "touchpad", text: "Touchpad", nerd: "󰟸", material: "tune",
              keywords: ["trackpad", "tap to click", "natural scrolling", "disable while typing"],
              source: "settings/pages/TouchpadPage.qml" }
        ] },
        { separator: true },
        { id: "wm", text: "Window manager", nerd: "", material: "web_asset",
          children: (i3Editors ? [
              { id: "keybinds", text: "Keybinds", nerd: "", material: "keyboard_capslock",
                source: Qt.resolvedUrl("../plugins/i3settings/KeybindEditorPage.qml") },
              { id: "i3_options", text: "Windows & gaps", nerd: "", material: "tune",
                source: Qt.resolvedUrl("../plugins/i3settings/I3OptionsPage.qml") }
          ] : bspwmEditor ? [
              { id: "bspwm_workspaces", text: "Workspaces", nerd: "", material: "view_agenda",
                keywords: ["bspwm", "desktop", "monitor", "assign", "placement", "split workspaces"],
                source: Qt.resolvedUrl("../plugins/bspwmsettings/BspwmWorkspacesPage.qml") },
              { id: "bspwm_options", text: "Windows & gaps", nerd: "", material: "tune",
                keywords: ["bspwm", "borders", "tiling", "split", "monocle", "focus"],
                source: Qt.resolvedUrl("../plugins/bspwmsettings/BspwmOptionsPage.qml") }
          ] : []).concat(Services.Wm.backend === "bspwm" && Services.Settings.sxhkdSettingsEnabled ? [
              { id: "sxhkd_keybinds", text: "sxhkd Keybinds", nerd: "", material: "keyboard_capslock",
                keywords: ["keybinds", "hotkeys", "shortcuts", "sxhkdrc"],
                source: Qt.resolvedUrl("../plugins/sxhkdsettings/SxhkdKeybindsPage.qml") }
          ] : []) },
        { separator: true },
        { id: "system", text: "System", nerd: "", material: "settings", children: [
            { id: "screen_power", text: "Screen & power", nerd: "", material: "bedtime",
              source: "settings/pages/ScreenPowerPage.qml" },
            { id: "services", text: "Services", nerd: "", material: "power_settings_new",
              source: "settings/pages/ServicesPage.qml" },
            { id: "autostart", text: "Autostart", nerd: "", material: "schedule",
              source: "settings/pages/AutostartPage.qml" },
            { id: "apps", text: "Default apps", nerd: "", material: "terminal",
              source: "settings/pages/DefaultAppsPage.qml" },
            { id: "updates", text: "Updates", nerd: "", material: "system_update",
              source: "settings/pages/UpdatesPage.qml" },
            { id: "polkit", text: "Password prompts", nerd: "", material: "lock",
              source: "settings/pages/PolkitPage.qml" }
        ] },
        { separator: true },
        { id: "about", text: "About", nerd: "", material: "info", source: "settings/pages/AboutPage.qml" }
    ]

    function available(entry) {
        return entry != null && Services.Wm.has(entry.requires);
    }

    /// Flattened for the sidebar list: { kind: "separator" | "category" | "page", … }.
    /// A page carries `category` (its parent's text) for the page header.
    /// Hidden pages drop out, then categories left without pages, then any
    /// separator that would come first, last or next to another one.
    readonly property var rows: {
        let out = [];
        const lastIsSeparator = () => out.length > 0 && out[out.length - 1].kind === "separator";
        for (const e of structure) {
            if (e.separator) {
                if (out.length > 0 && !lastIsSeparator()) out.push({ kind: "separator" });
                continue;
            }
            if (!available(e)) continue;
            if (e.children) {
                const shown = e.children.filter(c => available(c));
                if (shown.length === 0) continue;
                out.push({ kind: "category", id: e.id, text: e.text, nerd: e.nerd, material: e.material });
                for (const c of shown)
                    out.push(Object.assign({ kind: "page", category: e.text, child: true }, c));
            } else {
                out.push(Object.assign({ kind: "page", category: "", child: false }, e));
            }
        }
        if (lastIsSeparator()) out.pop();
        return out;
    }

    /// Just the pages, in sidebar order (keyboard Up/Down walks these).
    readonly property var pages: rows.filter(r => r.kind === "page")

    /// null for an unknown or hidden page (SettingsWindow then shows the first one).
    function pageById(id) { return pages.find(p => p.id === id) ?? null; }

    /// Ids that point to part of a page: { page, section,
    /// keywords }. SettingsWindow.openPage() follows them and sets the page's
    /// `section`; a search that finds the page only through an alias's
    /// keywords opens it at that part. On the theme page a section is a tab
    /// (presets → Looks); on Fonts & icons it is the part the page scrolls to
    /// (Icons & cursor was its own page), and so on Network, which was four
    /// pages (Overview, Wi-Fi, Connection details, Saved networks). Keep each
    /// old page title among its keywords.
    readonly property var aliases: Object.assign({
        i3_integration: { page: "plugins", section: "", keywords: ["i3 integration", "include hub", "i3 colours"] },
        theme_hooks: { page: "plugins", section: "personal", keywords: ["theme hooks", "personal", "scripts"] },
        wallpapers: { page: "theme", section: "wallpapers", keywords: ["wallpapers", "background"] },
        presets: { page: "theme", section: "presets", keywords: ["presets", "looks"] },
        colours: { page: "theme", section: "colours", keywords: ["colours", "colors", "palette"] },
        desktop_appearance: { page: "fonts", section: "desktop",
                              keywords: ["icons & cursor", "cursor", "icon theme", "desktop icons"] },
        network_overview: { page: "network", section: "status", keywords: ["overview", "connectivity", "online"] },
        wifi: { page: "network", section: "wifi", keywords: ["wi-fi", "wifi", "wireless", "networks nearby"] },
        network_details: { page: "network", section: "details",
                           keywords: ["connection details", "details", "troubleshooting", "ip address", "dns"] },
        connections: { page: "network", section: "saved", keywords: ["saved networks", "vpn", "connections"] }
    }, i3Editors ? {
        keybinds_default_apps: { page: "keybinds", section: "Default Apps",
                                 keywords: ["default app shortcuts"], clearSearchOnAction: true }
    } : {})

    /// How the sidebar search finds `page` for `query` (trimmed, lower case):
    /// null for no match; { alias: "" } when its title, category or own
    /// keywords match; { alias: <id> } when only a part's keywords do, so the
    /// result opens on that part.
    function searchHit(page, query) {
        const has = list => (list ?? []).some(word => word.toLowerCase().includes(query));
        if (query === "") return { alias: "" };
        if (has([page.text, page.category ?? ""]) || has(page.keywords)) return { alias: "" };
        const alias = Object.keys(aliases).find(id => aliases[id].page === page.id && has(aliases[id].keywords));
        return alias === undefined ? null : { alias: alias };
    }

    /// Session memory for pages, which are rebuilt every time they open
    /// (the theme page's last tab). Not saved: it is gone after a restart.
    property var pageMemory: ({})
    function recall(pageId, key, fallback) { return pageMemory[pageId + "/" + key] ?? fallback; }
    function remember(pageId, key, value) { pageMemory[pageId + "/" + key] = value; }
}
