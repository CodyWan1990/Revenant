pragma Singleton

import QtQuick
import "." as Services
import "../plugins/i3settings" as I3Settings
import "../plugins/kittytheme" as KittyTheme
import "../plugins/gtktheme" as GtkTheme
import "../plugins/qttheme" as QtTheme
import "../plugins/kdetheme" as KdeTheme

/// Bundled plugin metadata and Settings contributions.
QtObject {
    readonly property I3Settings.I3SettingsPlugin i3Settings: I3Settings.I3SettingsPlugin {
        enabled: Services.Settings.i3SettingsEnabled
    }
    readonly property KittyTheme.KittyThemePlugin kittyTheme: KittyTheme.KittyThemePlugin {}
    readonly property GtkTheme.GtkThemePlugin gtkTheme: GtkTheme.GtkThemePlugin {}
    readonly property QtTheme.QtThemePlugin qtTheme: QtTheme.QtThemePlugin {}
    readonly property KdeTheme.KdeThemePlugin kdeTheme: KdeTheme.KdeThemePlugin {}
    readonly property var bundled: [i3Settings, kittyTheme, gtkTheme, qtTheme, kdeTheme]
    readonly property var appearancePages: []

    /// An omitted id is a core contribution; an unknown plugin id is hidden.
    function provides(id) {
        if (!id) return true;
        const plugin = bundled.find(p => p.pluginId === id);
        return plugin !== undefined && plugin.enabled && (!plugin.requires || Services.Wm.has(plugin.requires));
    }
}
