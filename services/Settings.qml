pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import "." as Services

/// Settings singleton — persists user preferences to JSON.
/// All properties are writable and trigger a debounced save.
QtObject {
    id: root

    property string barPosition: "top"
    property int barHeight: 32
    // The stock bar: menu, workspaces, running apps and the window title on
    // the left; the clock; clipboard, tray, media, volume, Control Center
    // (notifications, network, Bluetooth, updates), themes, settings and power
    // on the right. Widgets that need setting up first (weather, headset, …)
    // are one click away in Settings → Bar → Widgets.
    property var barLeft: [
        {"type":"menu","style":"none"},
        {"type":"separator","style":"none","glyph":"|","width":10,"hideGlyph":true},
        {"type":"workspaces","style":"none","format":"{indicator} {index}","indicator":"","bold":true,"tagScale":1,"itemSpacing":10,"tagPadding":2,"underlineHeight":0,"focusedGlyph":"","visibleGlyph":"","otherGlyph":"","urgentGlyph":"","vacantMode":"inherit","scrollEnabled":false},
        {"type":"separator","style":"none","color":"orange","glyph":"|","width":10,"hideGlyph":true},
        {"type":"runningApps","style":"underline"},
        {"type":"windowTitle","style":"none","color":"yellow","maxWidth":600,"prefix":""}
    ]
    property var barCenter: [
        {"type":"clock","style":"none","color":"green","weekdayFormat":"dddd","dateFormat":"MMMM dd yyyy,","timeIcon":false,"timeFormat":"h:mm AP"}
    ]
    property var barRight: [
        {"type":"clipboard","style":"none","color":"cyan"},
        {"type":"separator","style":"none","color":"orange","glyph":"|","width":10,"hideGlyph":true},
        {"type":"systemTray","style":"none"},
        {"type":"separator","style":"none","color":"orange","glyph":"|","width":10,"hideGlyph":true},
        {"type":"media","style":"none","visualizer":"both"},
        {"type":"audio","style":"none","color":"orange"},
        {"type":"separator","style":"none","color":"orange","glyph":"|","width":10,"hideGlyph":true},
        {"type":"controlCenter","style":"none","showNetwork":false,"showNetworkName":false,"showBluetooth":false,"openOn":"notifications"},
        {"type":"separator","style":"none","color":"orange","glyph":"|","width":10,"hideGlyph":true},
        {"type":"themeSwitcher","style":"none"},
        {"type":"settings","style":"none"},
        {"type":"power","style":"none","color":"red"}
    ]
    // Legacy secondary layout, used when importing existing monitor layouts.
    property var barSecondaryLeft: []
    property var barSecondaryCenter: []
    property var barSecondaryRight: []
    readonly property bool hasSecondaryLayout: barSecondaryLeft.length + barSecondaryCenter.length
        + barSecondaryRight.length > 0
    property string barLayoutMode: defaultBindings.barLayoutMode()
    property var barMonitorProfiles: ({})
    property var barPresets: []
    /// The stock bar (this file's defaults) as a preset that can't be deleted
    /// or overwritten, so a bar saved before the defaults changed can go back
    /// to the current ones. Not stored in settings.json: it follows the shell.
    readonly property string defaultBarPresetName: "Revenant default"
    property var defaultBarProfile: ({})
    readonly property var allBarPresets: [{ name: defaultBarPresetName, profile: defaultBarProfile, builtin: true }]
        .concat(barPresets.filter(preset => preset.name !== defaultBarPresetName))
    property string preferredBarOutput: ""
    readonly property var barOutputs: Quickshell.screens.map(screen => screen.name).filter(name => name)
    readonly property string primaryBarOutput: Services.Wm.primaryOutput || barOutputs[0] || ""
    readonly property string selectedBarOutput: barOutputs.includes(preferredBarOutput)
        ? preferredBarOutput : barOutputs.includes(primaryBarOutput) ? primaryBarOutput : barOutputs[0] ?? ""
    readonly property string barEditOutput: barLayoutMode === "separate" ? selectedBarOutput : ""

    readonly property var barOptionProps: ({
        left: "barLeft", center: "barCenter", right: "barRight",
        position: "barPosition", height: "barHeight", padding: "barPadding",
        hideVacant: "barHideVacantTags", widgetStyle: "barWidgetStyle",
        pillPadding: "barPillPadding", widgetGap: "barWidgetGap",
        pillRadius: "barPillRadius", pillTint: "barPillTint"
    })
    readonly property var sharedBar: {
        const profile = {};
        for (const key in barOptionProps)
            profile[key] = root[barOptionProps[key]];
        return profile;
    }

    function barFor(output) {
        if (!output || barLayoutMode !== "separate") return sharedBar;
        const defaults = hasSecondaryLayout && primaryBarOutput && output !== primaryBarOutput
            ? { left: barSecondaryLeft, center: barSecondaryCenter, right: barSecondaryRight } : {};
        return Object.assign({}, sharedBar, defaults, barMonitorProfiles?.[output]);
    }

    function setBarValues(output, values) {
        if (output) {
            const profile = Object.assign({}, barFor(output), values);
            barMonitorProfiles = Object.assign({}, barMonitorProfiles, { [output]: profile });
        } else {
            for (const key in values)
                root[barOptionProps[key]] = values[key];
        }
    }

    function setBarLayoutMode(mode) {
        if (mode === barLayoutMode) return;
        // Import the legacy secondary layout as a profile for each known
        // non-primary monitor before retiring it, whichever way the mode
        // switches: it is cleared below, so skipping the import would lose
        // it. A monitor that already has a profile keeps it; new monitors
        // start from the shared bar.
        if (hasSecondaryLayout) {
            const legacy = { left: barSecondaryLeft, center: barSecondaryCenter, right: barSecondaryRight };
            const profiles = Object.assign({}, barMonitorProfiles);
            for (const output of barOutputs) {
                if (output !== primaryBarOutput && !profiles[output])
                    profiles[output] = Object.assign({}, sharedBar, legacy);
            }
            barMonitorProfiles = profiles;
        }
        barLayoutMode = mode;
        if (hasSecondaryLayout) {
            barSecondaryLeft = [];
            barSecondaryCenter = [];
            barSecondaryRight = [];
        }
    }

    function saveBarPreset(name, output) {
        name = name.trim();
        if (!name || allBarPresets.some(preset => preset.name === name)) return false;
        barPresets = barPresets.concat({ name: name, profile: barFor(output) });
        return true;
    }

    /// Apply a bar preset to `output`, first saving the bar as it is now as
    /// "Before <name>" (marked `backup: true`), so the switch can be undone.
    /// Only a backup this made is replaced; a layout the user saved under
    /// that name is kept and the backup is skipped. Applying a backup backs
    /// up as "Before <its layout>", never "Before Before …". No backup when a
    /// preset already holds this bar. Returns the backup's name, or "" when
    /// none was made.
    function applyBarPresetKeepingCurrent(name, output) {
        const preset = allBarPresets.find(entry => entry.name === name);
        if (!preset) return "";
        const current = JSON.parse(JSON.stringify(barFor(output)));
        const holdsCurrent = entry => {
            const keys = Object.keys(entry.profile ?? {});
            return keys.length > 0 && keys.every(key => JSON.stringify(entry.profile[key]) === JSON.stringify(current[key]));
        };
        let backup = "";
        if (!allBarPresets.some(holdsCurrent)) {
            const target = preset.backup ? name.replace(/^(Before )+/, "") : name;
            const slot = "Before " + target;
            const taken = allBarPresets.find(entry => entry.name === slot);
            if (!taken || taken.backup === true) {
                backup = slot;
                barPresets = barPresets.filter(entry => entry.name !== slot)
                    .concat({ name: slot, profile: current, backup: true });
            }
        }
        setBarValues(output, preset.profile);
        return backup;
    }

    /// Apply a bar preset to `output`, or with "*" to every bar: the shared
    /// one, and in "each monitor its own" mode each monitor's. False if there
    /// is no preset of that name.
    function applyBarPresetTo(name, output) {
        const preset = allBarPresets.find(entry => entry.name === name);
        if (!preset) return false;
        if (output && output !== "*") {
            setBarValues(barLayoutMode === "separate" ? output : "", preset.profile);
        } else {
            setBarValues("", preset.profile);
            if (barLayoutMode === "separate")
                for (const out of barOutputs) setBarValues(out, preset.profile);
        }
        return true;
    }

    function deleteBarPreset(name) {
        barPresets = barPresets.filter(preset => preset.name !== name);
    }

    // Legacy radius kept for settings files written before shell appearance.
    property int barRadius: 0
    property int shellRadius: defaultBindings.shellRadius()
    property string shellSurfaceStyle: "outlined"
    property bool shellAnimations: true
    /// Vim keys in the keyboard panels and Settings (docs/vim-mode.md; Services.KeyMode).
    property bool shellVimMode: false
    property string launcherMode: "full"
    property string launcherResultsLayout: "grid"
    /// Height of one result row in list layout (and compact search), px.
    property int launcherListRowHeight: 40
    property string launcherAction: "launch"
    property bool launcherHistoryEnabled: false
    property var launcherRecentApps: []
    /// Space between the screen edges and the left/right sections (polybar's padding-left/right).
    property int barPadding: 12
    property bool barHideVacantTags: false

    // ─── Widget style (Dux Shell's bar look, with polybar kept) ───
    /// "polybar": plain text + | separators + each widget's own underline/box
    /// (the original look). "pills" | "segments" | "flat": Dux styles, drawn
    /// by components/WidgetSurface.qml around every widget.
    property string barWidgetStyle: "segments"
    property int barPillRadius: 2
    /// Horizontal padding inside a pill / segment.
    property int barPillPadding: 10
    /// Gap between pills (and between segment runs) in the Dux styles.
    property int barWidgetGap: 10
    /// How strongly the pill surface is tinted toward the foreground (0–40 %).
    property int barPillTint: 3

    /// Default icon set for widgets whose own iconSet is "auto":
    /// "nerd" (Nerd Font glyphs) | "material" (Material Symbols / Icons) | "emoji".
    property string iconSet: "nerd"

    // ─── On-screen display (services/Osd.qml) ───
    property bool osdEnabled: true
    /// Also show the OSD when the microphone is muted / unmuted.
    property bool osdMic: true
    property int osdTimeoutMs: 1500

    // System sleep, independent of the X11 monitor settings in session.env.
    // Keep raw JSON values so the policy can reject invalid types without coercion.
    property var idleAcMinutes: -1
    property var idleBatteryMinutes: -1
    property var lidAction: "default"

    // ─── Updates (services/Updates.qml) ───
    property int updatesIntervalHours: 12
    property bool updatesFlatpak: true
    property bool updatesSnap: true

    /// Who draws polkit's admin password prompts: "shell" (panels/PolkitPanel.qml,
    /// via services/Polkit.qml) or "gnome" (the system's own agent: polkit-gnome,
    /// lxpolkit, … — scripts/system/polkit-agent.sh; the value predates the others).
    property string polkitAgent: "shell"

    /// The font picked in Settings → Fonts (stored as general.fontFamily).
    /// Should be a Nerd Font — see fontFamilies below. Cascadia because it is
    /// the one Fedora actually packages.
    property string fontChoice: "Cascadia Code NF"
    /// The font everything uses: the choice if it's installed, else the first
    /// installed Nerd Font (bar icons are Nerd Font glyphs), else the system
    /// font — so a missing font never turns the bar into tofu.
    readonly property bool hasNerdFont: fontFamilies.some(f => /nerd font|\bNF[MP]?\b/i.test(f))
    readonly property string fontFamily: {
        const all = Qt.fontFamilies();
        if (all.includes(fontChoice)) return fontChoice;
        return fontFamilies.find(f => /nerd font|\bNF[MP]?\b/i.test(f)) ?? "sans-serif";   // fontconfig maps it to the system default
    }
    /// The sans font for words people read in Settings (titles, labels,
    /// descriptions; the role list is in services/Ui.qml). Stored as
    /// general.uiFontFamily. "sans-serif" means fontconfig's default sans.
    property string uiFontChoice: "sans-serif"
    /// The choice if it's installed, else fontconfig's default sans.
    readonly property string uiFontFamily: Qt.fontFamilies().includes(uiFontChoice) ? uiFontChoice : "sans-serif"
    property int fontSize: 17
    /// Panel, popup and Settings text, in % of the original sizes (Ui.text*).
    property int panelTextScale: 100

    /// Legacy free-text terminal command. Still read as the fallback when no
    /// desktop entry has been chosen, so an existing settings.json keeps
    /// working; DefaultApps keeps it in step when you pick one.
    property string appTerminal: "kitty"
    /// Desktop-entry id of the chosen terminal (e.g. "kitty.desktop").
    /// An id rather than a command: it carries the entry's own argv, which is
    /// already parsed and field-code-free.
    property string appTerminalId: ""

    property int maxVisible: 5
    property int autoDismissSeconds: 10
    /// How many notifications the Control Center keeps. They are no longer
    /// closed when their toast times out, so something has to bound the list.
    property int historyLimit: 50

    property string weatherCity: ""
    property string weatherCountry: ""
    property string weatherUnits: "metric"

    /// Where the Wallpapers tab lists images from.
    property string wallpaperDir: Quickshell.env("HOME") + "/Pictures/Wallpapers"
    /// output -> its own picture folder (Settings → Themes & wallpapers, with a
    /// monitor picked); a monitor without one uses wallpaperDir.
    property var wallpaperDirs: ({})
    /// Old: slug -> wallpaper, brought back with that theme ("Remember the
    /// wallpaper for this theme"). Presets replaced it; read once so
    /// migrateThemeWallpapers() can turn each into a preset, then dropped.
    property var themeWallpapers: ({})
    /// Saved looks: [{ id, name, theme: <slug>, wallpapers: <path or set>,
    /// bar?: { preset: <bar preset name>, output: "*" | <output> } }], where a
    /// set is { "*": path, <output>: path } (services/Wallpaper.qml) and `bar`
    /// is applied with applyBarPresetTo().
    /// Settings → Themes & wallpapers → Presets; Theme.applyPreset().
    property var themePresets: []
    /// Theme hook ids that don't run on a theme switch (scripts/theming/theme-hooks.py
    /// reads this key straight from settings.json). Settings -> Plugins -> Personal.
    property var themeHooksDisabled: []

    /// Screenshots (panels/ScreenshotSelector.qml): where Save puts them, the
    /// strftime-style name (components/Strftime.js; no .png), and whether
    /// Save asks for a name, prefilled with that one.
    property string screenshotDir: Quickshell.env("HOME") + "/Pictures/Screenshots"
    property string screenshotNameFormat: "Screenshot_%Y-%m-%d_%H-%M-%S"
    property bool screenshotAskName: false

    /// Window-manager backend (services/Wm.qml): "auto" (detect the running
    /// WM) or a backend id (a key of Wm.backends: "i3", "none"); anything
    /// else counts as "auto".
    property string wmBackend: "auto"

    /// Preference for the bundled i3 editors, independent of WM selection.
    property bool i3SettingsEnabled: true
    property var i3Integration: ({ publish: false })
    // Only a confirmed loaded-hub review supplies this compare-and-save token.
    property string i3ApprovalSettingsDigest: ""
    readonly property bool savedI3Enabled: internal.savedI3Enabled
    function cancelI3Approval(previous) {
        i3ApprovalSettingsDigest = "";
        const wasLoading = internal.loading;
        internal.loading = true;
        i3Integration = previous;
        internal.loading = wasLoading;
        // Restoring the readback is not a new approval edit.
        delete internal.dirty.i3Integration;
    }
    readonly property bool i3PolicyReadable: internal.validDocument
    readonly property string savedI3Integration: internal.savedI3Integration
    readonly property string i3IntegrationSaveError: internal.i3IntegrationSaveError
    property var kittyTheme: ({ enabled: false })
    property var kittyEnableRequest: null
    signal kittyThemeSaved()
    readonly property string savedKittyTheme: internal.savedKittyTheme
    readonly property string kittyThemeSaveError: internal.kittyThemeSaveError
    property var gtkTheme: ({ enabled: false })
    property var gtkApprovalReview: null
    readonly property string savedGtkTheme: internal.savedGtkTheme
    readonly property string gtkThemeSaveError: internal.gtkThemeSaveError
    property bool qtTheme: false
    signal qtThemeSaved()
    readonly property bool savedQtTheme: internal.savedQtTheme
    readonly property string qtThemeSaveError: internal.qtThemeSaveError
    property bool kdeTheme: false
    readonly property bool savedKdeTheme: internal.savedKdeTheme && !internal.kdeThemeSaving
    readonly property string kdeThemeSaveError: internal.kdeThemeSaveError


    /// True once settings.json has been read, or ruled absent. Anything that
    /// branches on a stored value must wait for this — before it, every
    /// property above is still the compiled default.
    readonly property bool ready: internal.loaded

    // Property name -> dotted path in settings.json. One table drives loading,
    // saving, and the change-handler wiring below, so a new setting is a
    // declaration above plus one row here — not four edits in four places.
    readonly property var schema: ({
        barLayoutMode: "bar.layoutMode",
        barMonitorProfiles: "bar.monitorProfiles",
        barPresets: "bar.presets",
        barPosition: "bar.position",
        barHeight: "bar.height",
        barLeft: "bar.left",
        barCenter: "bar.center",
        barRight: "bar.right",
        barSecondaryLeft: "bar.secondary.left",
        barSecondaryCenter: "bar.secondary.center",
        barSecondaryRight: "bar.secondary.right",
        barRadius: "bar.radius",
        shellRadius: "appearance.radius",
        shellSurfaceStyle: "appearance.surfaceStyle",
        shellAnimations: "appearance.animations",
        shellVimMode: "appearance.vimMode",
        launcherMode: "launcher.mode",
        launcherResultsLayout: "launcher.resultsLayout",
        launcherListRowHeight: "launcher.listRowHeight",
        launcherAction: "launcher.action",
        launcherHistoryEnabled: "launcher.historyEnabled",
        launcherRecentApps: "launcher.recentApps",
        barPadding: "bar.padding",
        barHideVacantTags: "bar.hideVacantTags",
        barWidgetStyle: "bar.widgetStyle",
        barPillRadius: "bar.pillRadius",
        barPillPadding: "bar.pillPadding",
        barWidgetGap: "bar.widgetGap",
        barPillTint: "bar.pillTint",
        iconSet: "general.iconSet",
        osdEnabled: "osd.enabled",
        osdMic: "osd.mic",
        osdTimeoutMs: "osd.timeoutMs",
        idleAcMinutes: "power.idleAcMinutes",
        idleBatteryMinutes: "power.idleBatteryMinutes",
        lidAction: "power.lidAction",
        updatesIntervalHours: "updates.intervalHours",
        updatesFlatpak: "updates.flatpak",
        updatesSnap: "updates.snap",
        polkitAgent: "polkit.agent",
        fontChoice: "general.fontFamily",
        uiFontChoice: "general.uiFontFamily",
        fontSize: "general.fontSize",
        panelTextScale: "general.panelTextScale",
        appTerminal: "defaultApps.terminal",
        appTerminalId: "defaultApps.terminalId",
        maxVisible: "notifications.maxVisible",
        autoDismissSeconds: "notifications.autoDismissSeconds",
        historyLimit: "notifications.historyLimit",
        weatherCity: "weather.city",
        weatherCountry: "weather.country",
        weatherUnits: "weather.units",
        wallpaperDir: "general.wallpaperDir",
        wallpaperDirs: "general.wallpaperDirs",
        themeWallpapers: "theme.wallpapers",
        themePresets: "theme.presets",
        themeHooksDisabled: "theme.hooksDisabled",
        screenshotDir: "screenshots.directory",
        screenshotNameFormat: "screenshots.nameFormat",
        screenshotAskName: "screenshots.askName",
        wmBackend: "wm.backend",
        i3SettingsEnabled: "plugins.i3Settings.enabled",
        i3Integration: "plugins.i3Settings.integration",
        kittyTheme: "plugins.kittyTheme",
        gtkTheme: "plugins.gtkTheme",
        qtTheme: "plugins.qtTheme",
        kdeTheme: "plugins.kdeTheme"
    })

    // These hold widget-instance arrays, not scalars, so they go through
    // normalizeSection() on the way in.
    /// Read for migration only (bar.secondary became per-monitor profiles,
    /// bar.radius became appearance.radius).
    readonly property var legacyProps: ["barSecondaryLeft", "barSecondaryCenter", "barSecondaryRight", "barRadius", "themeWallpapers"]

    readonly property var sectionProps: ["barLeft", "barCenter", "barRight",
        "barSecondaryLeft", "barSecondaryCenter", "barSecondaryRight"]

    // Plain object maps. Like sectionProps they are `var`, so `!==` compares by
    // reference and would reassign on every load; they need a value compare.
    readonly property var objectProps: ["themeWallpapers", "themePresets", "wallpaperDirs", "themeHooksDisabled", "launcherRecentApps", "barMonitorProfiles", "barPresets", "i3Integration", "kittyTheme", "gtkTheme"]

    /// Settings whose default follows other settings. The declarations above
    /// bind to these, and a key deleted from settings.json gets the binding
    /// back rather than a frozen value (see restoreDefault()).
    readonly property var defaultBindings: ({
        barLayoutMode: () => root.hasSecondaryLayout ? "separate" : "shared",
        shellRadius: () => root.barRadius > 0 ? root.barRadius : 12
    })

    /// Put a setting back to its compiled default: what a key removed from
    /// settings.json means. Snapshots are JSON copies taken before the first
    /// load, so later edits to an array or map can't leak into them.
    function restoreDefault(prop) {
        if (defaultBindings[prop]) {
            root[prop] = Qt.binding(defaultBindings[prop]);
            return;
        }
        const raw = internal.defaults[prop];
        if (raw === undefined || raw === JSON.stringify(root[prop])) return;
        root[prop] = JSON.parse(raw);
    }

    /// Turn the old per-theme wallpapers (theme.wallpapers) into presets named
    /// after their theme, skipping any that a preset already holds, then drop
    /// them. `names` is slug -> theme name (Theme.names). Theme.qml runs this
    /// once the themes and settings.json are both read.
    function migrateThemeWallpapers(names) {
        const old = themeWallpapers ?? {};
        const slugs = Object.keys(old);
        if (slugs.length === 0) return 0;
        const abs = p => String(p).charAt(0) === "/" ? String(p) : wallpaperDir.replace(/\/+$/, "") + "/" + p;
        const norm = map => {
            const out = {};
            for (const k of Object.keys(map).sort()) out[k] = abs(map[k]).replace(/\/+/g, "/");
            return JSON.stringify(out);
        };
        let added = 0;
        for (const slug of slugs) {
            const value = old[slug];
            if (!value) continue;
            const map = typeof value === "string" ? { "*": value } : value;
            const resolved = {};
            for (const k in map) if (map[k]) resolved[k] = abs(map[k]);
            const key = norm(resolved);
            const held = (themePresets ?? []).some(p => p.theme === slug && p.wallpapers
                && norm(typeof p.wallpapers === "string" ? { "*": p.wallpapers } : p.wallpapers) === key);
            if (held) continue;
            const keys = Object.keys(resolved);
            saveThemePreset({ name: names[slug] ?? slug, theme: slug,
                wallpapers: keys.length === 1 && resolved["*"] ? resolved["*"] : resolved });
            added++;
        }
        themeWallpapers = {};
        console.log("Settings: turned", added, "theme wallpaper(s) into presets");
        return added;
    }

    /// Give a monitor its own picture folder; "" (or the shared folder) drops it.
    function setWallpaperDir(output, dir) {
        if (!output || output === "*") { wallpaperDir = dir; return; }
        const next = Object.assign({}, wallpaperDirs);
        if (dir && dir !== wallpaperDir) next[output] = dir; else delete next[output];
        wallpaperDirs = next;
    }

    /// Save a preset (a new one, or replace the one with that id). Returns its id.
    function saveThemePreset(preset) {
        const list = (themePresets ?? []).slice();
        let id = preset.id;
        if (!id) {
            const base = (preset.name || "preset").toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "") || "preset";
            id = base;
            for (let n = 2; list.some(p => p.id === id); n++) id = base + "-" + n;
        }
        const entry = { id: id, name: preset.name || id, theme: preset.theme || "", wallpapers: preset.wallpapers ?? "" };
        if (preset.bar?.preset) entry.bar = { preset: preset.bar.preset, output: preset.bar.output || "*" };
        const at = list.findIndex(p => p.id === id);
        if (at >= 0) list[at] = entry; else list.push(entry);
        themePresets = list;
        return id;
    }
    /// Set (or with no bar preset name, clear) the bar layout a theme preset applies.
    function setThemePresetBar(id, barPreset, output) {
        const list = (themePresets ?? []).slice();
        const i = list.findIndex(p => p.id === id);
        if (i < 0) return;
        const entry = Object.assign({}, list[i]);
        if (barPreset) entry.bar = { preset: barPreset, output: output || "*" };
        else delete entry.bar;
        list[i] = entry;
        themePresets = list;
    }
    function removeThemePreset(id) { themePresets = (themePresets ?? []).filter(p => p.id !== id); }
    /// Move a preset `delta` places up (-1) or down (+1).
    function moveThemePreset(id, delta) {
        const list = (themePresets ?? []).slice();
        const i = list.findIndex(p => p.id === id), j = i + delta;
        if (i < 0 || j < 0 || j >= list.length) return;
        [list[i], list[j]] = [list[j], list[i]];
        themePresets = list;
    }

    // Bar sections are arrays of widget instance objects: { id, type, style, color, ... };
    // normalizeSection() upgrades legacy string entries transparently on load.
    function genWidgetId() { return "w" + Math.random().toString(36).slice(2, 8); }

    function defaultStyleFor(type) {
        return (type === "separator" || type === "spacer"
                || type === "windowTitle" || type === "workspaces") ? "none" : "underline";
    }

    function separatorWidth(instance) {
        return instance.width ?? (instance.type === "spacer" ? 50 : 12);
    }

    // Per-widget-type options live in services/WidgetCatalog.qml, with the
    // rest of each type's registration.

    // Font pickers list Nerd Fonts first: every bar icon is a Nerd Font
    // codepoint, so anything else renders the widgets as tofu.
    readonly property var fontFamilies: {
        const all = Qt.fontFamilies();
        const nerd = /nerd font|\bNF[MP]?\b/i;
        return all.filter(f => nerd.test(f)).concat(all.filter(f => !nerd.test(f)));
    }

    function normalizeWidget(el) {
        if (el && typeof el === "object") {
            let out = {
                id: el.id || genWidgetId(),
                type: el.type,
                style: el.style || defaultStyleFor(el.type),
                color: el.color || "auto",
                iconSet: el.iconSet || "auto",
                // Per-widget override of the bar's widget style:
                // "inherit" | "pill" | "plain" | "polybar".
                surface: el.surface || "inherit"
            };
            Services.WidgetCatalog.optionKeys.forEach(function (k) {
                if (el[k] !== undefined) out[k] = el[k];
            });
            // A user widget's options are keys only its widget.json knows,
            // and settings.json may load before that folder has been read:
            // keep all of them rather than drop them.
            if (Services.WidgetCatalog.isUser(el.type))
                for (const k in el)
                    if (out[k] === undefined && el[k] !== undefined) out[k] = el[k];
            return out;
        }
        // String form (used by the built-in section defaults above)
        let s = String(el);
        return { id: genWidgetId(), type: s, style: defaultStyleFor(s), color: "auto", iconSet: "auto", surface: "inherit" };
    }

    /// Widget types that were folded into another one: an old layout's entry
    /// becomes the new type rather than an empty slot.
    /// `merge`: several of them in one section become a single widget.
    readonly property var retiredTypes: ({
        wifi: { into: "controlCenter", merge: true },
        bluetooth: { into: "controlCenter", merge: true },
        updates: { into: "controlCenter", merge: true },
        cpu: { into: "sysMonitor", options: { showCpu: true, showMemory: false, showGpu: false } },
        memory: { into: "sysMonitor", options: { showCpu: false, showMemory: true, showGpu: false } }
    })

    function normalizeSection(arr) {
        if (!Array.isArray(arr)) return [];
        const out = [];
        for (const el of arr) {
            const type = el && typeof el === "object" ? el.type : String(el);
            const retired = retiredTypes[type];
            if (retired) {
                // Wi-Fi and Updates side by side become one Control Center.
                if (retired.merge && out.some(w => w.type === retired.into)) continue;
                const old = typeof el === "object" ? el : {};
                const migrated = normalizeWidget(Object.assign({}, old, retired.options ?? {}, { type: retired.into }));
                migrated.style = old.style ?? migrated.style;
                out.push(migrated);
                continue;
            }
            out.push(normalizeWidget(el));
        }
        return out;
    }

    /// A stored bar profile (a monitor's, or a preset's) with its sections
    /// normalized like barLeft & co., so hand-edited or old string entries
    /// work there too. Other keys pass through.
    function normalizeProfile(profile) {
        if (!profile || typeof profile !== "object") return {};
        const out = Object.assign({}, profile);
        for (const section of ["left", "center", "right"])
            if (out[section] !== undefined) out[section] = normalizeSection(out[section]);
        return out;
    }

    // Normalize string-form section arrays at startup so the model always sees instance objects.
    Component.onCompleted: {
        for (const p of sectionProps)
            root[p] = normalizeSection(root[p]);
        const defaults = {};
        for (const p in schema)
            defaults[p] = JSON.stringify(root[p]);
        internal.defaults = defaults;
        const stock = {};
        for (const key in barOptionProps)
            stock[key] = JSON.parse(defaults[barOptionProps[key]]);
        defaultBarProfile = stock;
        // Every setting saves the same way, so wire the change signals in a
        // loop rather than writing eighteen identical handlers.
        for (const p in schema)
            root[p + "Changed"].connect(() => internal.scheduleSave(p));
    }

    readonly property QtObject internal: QtObject {
        id: internal
        property string settingsPath: Services.Paths.settingsPath
        property bool loaded: false
        property bool validDocument: false
        property string diskText: ""
        property string pendingText: ""
        property string pendingIntegrationEdits: ""
        property string pendingI3ApprovalDigest: ""
        property string writerError: ""
        property string savedI3Integration: ""
        property string pendingI3Integration: ""
        property string readbackI3Integration: ""
        property string i3IntegrationSaveError: ""
        property bool savedI3Enabled: false
        property string savedKittyTheme: ""
        property string kittyThemeSaveError: ""
        property var pendingKittyEnable: null
        property string pendingKittyPolicy: ""
        property string readbackKittyPolicy: ""
        property string savedGtkTheme: ""
        property string gtkThemeSaveError: ""
        property var pendingGtkReview: null
        property string pendingGtkPolicy: ""
        property string readbackGtkPolicy: ""
        property bool savedQtTheme: false
        property string qtThemeSaveError: ""
        property string pendingQtPolicy: ""
        property string readbackQtPolicy: ""
        property bool savedKdeTheme: false
        property bool kdeThemeSaving: false
        property string kdeThemeSaveError: ""
        property var pendingKdeEdit: null
        property var readbackKdeEdit: null
        property bool saveQueued: false
        property bool reading: true  // FileView preloads the initial settings
        property bool reloadRequested: false
        /// prop -> JSON of its compiled default (Component.onCompleted).
        property var defaults: ({})
        /// Props whose key settings.json held at the last load or save. Only
        /// these go back to their default when the key disappears: the first
        /// load must not touch settings the file never had, nor break their
        /// bindings.
        property var inFile: ({})
        // Local edits not yet covered by a successful write, even while debouncing.
        property var dirty: ({})

        property FileView fileView: FileView {
            path: internal.settingsPath
            watchChanges: true
            preload: true
            // No settings.json on a first run is normal (defaults apply);
            // any other read error is still reported.
            printErrors: false
            onLoadFailed: error => {
                if (error !== FileViewError.FileNotFound)
                    console.warn("Settings: could not read", internal.settingsPath + ":", FileViewError.toString(error));
                internal.finishRead("");
            }
            onLoaded: internal.finishRead(this.text())
            onFileChanged: internal.requestReload()
        }

        function requestReload() {
            reloadRequested = true;
            Qt.callLater(reloadFile);
        }

        function reloadFile() {
            if (!reloadRequested || reading || pendingText) return;
            reloadRequested = false;
            reading = true;
            fileView.reload();
        }

        function finishRead(text) {
            reading = false;
            if (reloadRequested || pendingText) {
                requestReload();
                return;
            }
            const confirmingPolicy = readbackI3Integration && readbackI3Integration === JSON.stringify(root.i3Integration);
            const confirmingKitty = readbackKittyPolicy && readbackKittyPolicy === JSON.stringify(root.kittyTheme);
            // A missing or unreadable file is not a new persisted snapshot.
            if (!text) validDocument = false;
            else if (!validDocument || text !== diskText) {
                loadFromText(text);
                diskText = text;
            }
            // The writer can refuse to persist a grant even on a zero exit.
            // Compare with the actual readback, not its requested payload.
            const document = validDocument ? JSON.parse(text) : null;
            const persisted = dig(document, root.schema.i3Integration);
            const enabled = dig(document, root.schema.i3SettingsEnabled);
            savedI3Enabled = validDocument && (enabled === undefined || enabled === true);
            savedI3Integration = JSON.stringify(persisted) ?? "";
            if (confirmingPolicy)
                i3IntegrationSaveError = readbackI3Integration === savedI3Integration ? ""
                    : "Could not confirm the automatic i3 publication setting on disk.";
            readbackI3Integration = "";
            savedKittyTheme = JSON.stringify(dig(document, root.schema.kittyTheme)) ?? "";
            const kittyConfirmed = confirmingKitty && savedKittyTheme === readbackKittyPolicy
                && savedKittyTheme === JSON.stringify(root.kittyTheme);
            if (confirmingKitty && !kittyConfirmed)
                kittyThemeSaveError = "Could not confirm the Kitty setting on disk.";
            readbackKittyPolicy = "";
            if (kittyConfirmed) root.kittyThemeSaved();
            savedGtkTheme = JSON.stringify(dig(document, root.schema.gtkTheme)) ?? "";
            if (readbackGtkPolicy && readbackGtkPolicy === JSON.stringify(root.gtkTheme) && savedGtkTheme !== readbackGtkPolicy)
                gtkThemeSaveError = "Could not confirm the GTK setting on disk.";
            readbackGtkPolicy = "";
            const qt = dig(document, root.schema.qtTheme);
            savedQtTheme = qtEnabled(qt);
            const confirmingQt = readbackQtPolicy && readbackQtPolicy === JSON.stringify(root.qtTheme);
            const qtConfirmed = confirmingQt && readbackQtPolicy === JSON.stringify(qt);
            if (confirmingQt && !qtConfirmed) qtThemeSaveError = "Could not confirm the Qt setting on disk.";
            readbackQtPolicy = "";
            savedKdeTheme = dig(document, root.schema.kdeTheme) === true;
            if (readbackKdeEdit !== null && readbackKdeEdit === root.kdeTheme && savedKdeTheme !== readbackKdeEdit)
                kdeThemeSaveError = "Could not confirm the KDE setting on disk.";
            readbackKdeEdit = null;
            kdeThemeSaving = !!dirty.kdeTheme;
            loaded = true;
            if (qtConfirmed && qt === true) root.qtThemeSaved();
            if (saveQueued && !saveTimer.running) saveToFile();
        }

        property Timer saveTimer: Timer {
            interval: 500
            onTriggered: internal.saveToFile()
        }

        function scheduleSave(prop) {
            if (!loaded || loading) return;
            if (prop) dirty[prop] = true;
            if (prop === "i3Integration") i3IntegrationSaveError = "";
            if (prop === "kittyTheme") kittyThemeSaveError = "";
            if (prop === "gtkTheme") gtkThemeSaveError = "";
            if (prop === "qtTheme") qtThemeSaveError = "";
            if (prop === "kdeTheme") {
                kdeThemeSaving = true;
                kdeThemeSaveError = "";
            }
            saveTimer.restart();
        }

        property bool loading: false

        // Walk a dotted path into obj; undefined if any segment is missing.
        function dig(obj, path) {
            return path.split(".").reduce((o, k) =>
                (o === undefined || o === null) ? undefined : o[k], obj);
        }

        function qtEnabled(value) {
            return value === true || (value?.enabled === true && typeof value.token === "string"
                && Object.keys(value).length === 2 && value.token.length === 64 && /^[a-f0-9]+$/.test(value.token));
        }

        function loadFromText(raw) {
            if (!raw || raw.length === 0) {
                console.log("Settings: no file found, using defaults");
                return;
            }

            try {
                loading = true;
                let j = JSON.parse(raw);
                const present = {};
                for (const prop in root.schema) {
                    let v = dig(j, root.schema[prop]);
                    if (v !== undefined) present[prop] = true;
                    if (dirty[prop]) continue;
                    if (v === undefined) {
                        // A key deleted by hand means "back to the default".
                        // Keeping the old value would also write it straight
                        // back on the next save.
                        if (inFile[prop]) root.restoreDefault(prop);
                        continue;
                    }
                    if (prop === "qtTheme") {
                        root.qtTheme = qtEnabled(v);
                    } else if (prop === "kdeTheme") {
                        root.kdeTheme = v === true;
                    } else if (root.sectionProps.indexOf(prop) >= 0) {
                        // normalizeSection mints new objects every call, and `var`
                        // properties compare by reference — so assigning an equal
                        // array still emits barLeftChanged. That resets TopBar's
                        // Repeaters, which destroys and rebuilds every widget on
                        // every monitor. Only assign when the content really differs.
                        let next = normalizeSection(v);
                        if (JSON.stringify(next) !== JSON.stringify(root[prop]))
                            root[prop] = next;
                    } else if (root.objectProps.indexOf(prop) >= 0) {
                        // Same reference-vs-value problem as sectionProps. Bar
                        // profiles hold sections too, so normalize those.
                        if (prop === "barMonitorProfiles" && v && typeof v === "object") {
                            const profiles = {};
                            for (const output in v) profiles[output] = normalizeProfile(v[output]);
                            v = profiles;
                        } else if (prop === "barPresets" && Array.isArray(v)) {
                            v = v.map(preset => Object.assign({}, preset,
                                { profile: normalizeProfile(preset?.profile) }));
                        }
                        if (JSON.stringify(v) !== JSON.stringify(root[prop]))
                            root[prop] = v;
                    } else if (root[prop] !== v) {
                        root[prop] = v;
                    }
                }
                inFile = present;
                validDocument = true;
                loading = false;
                console.log("Settings: loaded from", settingsPath);
            } catch (e) {
                validDocument = false;
                loading = false;
                console.warn("Settings: failed to parse JSON:", e);
            }
        }

        function toJson() {
            let out = {};
            for (const prop in root.schema) {
                // Migration-only keys are written only while they hold
                // something, so new files don't carry them forever.
                if (root.legacyProps.includes(prop) && JSON.stringify(root[prop]) === defaults[prop]) continue;
                let parts = root.schema[prop].split(".");
                let leaf = parts.pop();
                let node = parts.reduce((o, k) => (o[k] = o[k] || {}), out);
                node[leaf] = root[prop];
            }
            return JSON.stringify(out, null, 2);
        }

        // FileView 0.3 caches attempted text on failure and can even signal
        // saved() when QSaveFile::commit() fails. Use the atomic rename's exit
        // status for writes; FileView only ever reads bytes from disk.
        property Process writer: Process {
            command: ["python3", "-c", `
import hashlib, json, os, runpy, select, stat, sys, tempfile
from contextlib import ExitStack
from pathlib import Path

logical_path = Path(sys.argv[1])
path = logical_path.resolve()
path.parent.mkdir(parents=True, exist_ok=True)
mode = None
if path.exists():
    info = path.stat()
    if not stat.S_ISREG(info.st_mode) or not os.access(path, os.W_OK):
        raise OSError(f"not a writable regular file: {path}")
    mode = info.st_mode & 0o777

edited_policy, expected_digest, kitty_enable, gtk_review, qt_edited, kde_edited = json.loads(sys.argv[2])
payload = sys.stdin.buffer.readline() if expected_digest or kitty_enable or gtk_review else sys.stdin.buffer.read()
data = json.loads(payload)  # Never publish a partial payload if its pipe closes early.
plugin = data["plugins"]["i3Settings"]
policy = plugin.get("integration")
check_consent = isinstance(policy, dict) and policy.get("publish") is True
if expected_digest and not check_consent:
    raise ValueError("expected a confirmed i3 publication approval")
def stamp():
    try:
        info = path.stat()
        return (info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns)
    except FileNotFoundError:
        return None

def unique(pairs):
    obj = {}
    for key, value in pairs:
        if key in obj:
            raise ValueError("duplicate settings key")
        obj[key] = value
    return obj

if check_consent:
    previous = None
    old_bytes = b""
    observed = stamp()
    try:
        old_bytes = path.read_bytes()
        old = json.loads(old_bytes.decode("utf-8"), object_pairs_hook=unique)
        old_plugin = old.get("plugins", {}).get("i3Settings", {})
        if type(old_plugin.get("enabled", True)) is bool and old.get("wm", {}).get("backend", "auto") in ("auto", "i3", "none"):
            previous = old_plugin.get("integration")
    except (OSError, ValueError, AttributeError):
        pass
    if edited_policy and (not expected_digest or plugin.get("enabled", True) is not True
                          or observed is None or f"{observed[0]}:{observed[1]}:{hashlib.sha256(old_bytes).hexdigest()}" != expected_digest):
        raise ValueError("Settings changed after i3 approval review; review again")
    # An unrelated Settings save must not turn ambiguous or removed consent
    # into a valid grant by rewriting the last-wins QML view of settings.json.
    if not edited_policy and previous != policy:
        plugin["integration"] = {"publish": False}
        payload = json.dumps(data, indent=2).encode("utf-8")
kitty = data["plugins"].get("kittyTheme")
kitty_enabled = isinstance(kitty, dict) and kitty.get("enabled") is True
if kitty_enable and not kitty_enabled:
    raise ValueError("expected Kitty enable request")
if kitty_enabled and not kitty_enable:
    # Never turn the general loader's last-wins view of duplicate, malformed
    # or replaced consent into an enabled policy on an unrelated save.
    kitty_observed = stamp()
    try:
        old_kitty = json.loads(path.read_bytes().decode("utf-8"), object_pairs_hook=unique)["plugins"]["kittyTheme"]
    except (OSError, ValueError, KeyError, TypeError):
        old_kitty = None
    if json.dumps(old_kitty, sort_keys=True) != json.dumps(kitty, sort_keys=True):
        data["plugins"]["kittyTheme"] = {"enabled": False}
gtk = data["plugins"].get("gtkTheme")
gtk_enabled = isinstance(gtk, dict) and gtk.get("enabled") is True
if gtk_review and (not gtk_enabled or gtk_review["hooks"] != data.get("theme", {}).get("hooksDisabled", [])):
    raise ValueError("expected reviewed GTK approval and matching hook settings")
if gtk_enabled:
    gtk_observed = stamp()
if gtk_enabled and not gtk_review:
    # An unrelated write must not turn malformed or removed consent into a grant.
    try:
        decode = runpy.run_path(sys.argv[4])["decode"]
        old_gtk = decode(path.read_bytes().decode("utf-8"))["plugins"]["gtkTheme"]
    except (OSError, ValueError, KeyError, TypeError):
        old_gtk = None
    if json.dumps(old_gtk, sort_keys=True) != json.dumps(gtk, sort_keys=True):
        data["plugins"]["gtkTheme"] = {"enabled": False}
preserve_qt = data["plugins"].get("qtTheme") is True and not qt_edited
if preserve_qt:
    # A routine save must not turn a stale or ambiguous load into consent.
    qt_worker = runpy.run_path(sys.argv[5])
    qt_observed = stamp()
    try:
        old_qt = qt_worker["decode"](path.read_bytes().decode("utf-8"))["plugins"]["qtTheme"]
    except (OSError, ValueError, KeyError, TypeError):
        old_qt = None
    data["plugins"]["qtTheme"] = qt_worker["enabled"](old_qt)
preserve_kde = data["plugins"].get("kdeTheme") is True and not kde_edited
if kde_edited or preserve_kde:
    kde_observed = stamp()
    if logical_path.is_symlink() or (path.exists() and path.stat().st_nlink != 1):
        raise ValueError("use a regular, unlinked Settings file for KDE Theme")
if preserve_kde:
    # Other settings edits must not restore withdrawn or ambiguous permission.
    try:
        decode = runpy.run_path(sys.argv[6])["decode"]
        old_kde = decode(path.read_bytes().decode("utf-8"))["plugins"]["kdeTheme"]
    except (OSError, ValueError, KeyError, TypeError):
        old_kde = None
    data["plugins"]["kdeTheme"] = old_kde is True
if expected_digest or kitty_enable or kitty_enabled or gtk_enabled or preserve_qt or preserve_kde:
    payload = json.dumps(data, indent=2, ensure_ascii=False).encode("utf-8")
fd, temp = tempfile.mkstemp(dir=path.parent)
try:
    with os.fdopen(fd, "wb") as stream:
        if mode is not None:
            os.fchmod(stream.fileno(), mode)
        stream.write(payload)
        stream.flush()
        os.fsync(stream.fileno())
    if check_consent and stamp() != observed:
        raise ValueError("settings changed while saving i3 publication consent")
    if expected_digest:
        print("REVENANT_I3_APPROVAL_READY", file=sys.stderr, flush=True)
        if not select.select([sys.stdin], [], [], 3)[0] or sys.stdin.buffer.readline() != b"save\\n":
            raise ValueError("i3 approval was withdrawn before saving")
        if logical_path.resolve() != path or stamp() != observed:
            raise ValueError("settings changed at i3 approval commit")
    if kitty_enabled and not kitty_enable and stamp() != kitty_observed:
        raise ValueError("Settings changed while preserving Kitty consent")
    if gtk_enabled and not gtk_review and stamp() != gtk_observed:
        raise ValueError("Settings changed while preserving GTK consent")
    with ExitStack() as checks:
        if kitty_enable:
            enable = runpy.run_path(sys.argv[3])["enable_write"]
            check_kitty, kitty_root_fd = checks.enter_context(enable(logical_path.parent, kitty_enable["hooks"], kitty_enable["token"], kitty))
            print("REVENANT_KITTY_ENABLE_READY", file=sys.stderr, flush=True)
            if not select.select([sys.stdin], [], [], 3)[0] or sys.stdin.buffer.readline() != b"save\\n":
                raise ValueError("Kitty enable was withdrawn before saving")
        if gtk_review:
            approve = runpy.run_path(sys.argv[4])["approval_write"]
            check = checks.enter_context(approve(logical_path.parent, gtk_review["hooks"], gtk_review["token"], gtk,
                                                already_locked=bool(kitty_enable)))
            print("REVENANT_GTK_APPROVAL_READY", file=sys.stderr, flush=True)
            if not select.select([sys.stdin], [], [], 3)[0] or sys.stdin.buffer.readline() != b"save\\n":
                raise ValueError("GTK approval was withdrawn before saving")
        if kitty_enable:
            kitty_missing = check_kitty()
            if logical_path.resolve() != path or kitty_enable["hooks"] != data.get("theme", {}).get("hooksDisabled", []):
                raise ValueError("Settings path or Kitty hook policy changed before saving")
        if gtk_review:
            check()
            if logical_path.resolve() != path or stamp() != gtk_observed:
                raise ValueError("Settings changed at GTK approval commit")
        if preserve_qt and (logical_path.resolve() != path or stamp() != qt_observed):
            raise ValueError("Settings changed while saving Qt consent")
        if (kde_edited or preserve_kde) and (logical_path.resolve() != path or logical_path.is_symlink() or stamp() != kde_observed):
            raise ValueError("Settings changed while saving KDE Theme")
        if kitty_enable and kitty_missing:
            # An ordinary first save can win after the final Kitty check.
            try:
                os.link(Path(temp).name, path.name, src_dir_fd=kitty_root_fd,
                        dst_dir_fd=kitty_root_fd, follow_symlinks=False)
            except FileExistsError:
                raise ValueError("Settings appeared before saving; enable Kitty again") from None
        elif gtk_review and gtk_observed is None:
            os.link(temp, path, follow_symlinks=False)
        else:
            os.replace(temp, path)
        if kitty_enable:
            os.fsync(kitty_root_fd)
finally:
    Path(temp).unlink(missing_ok=True)
`, internal.settingsPath, internal.pendingIntegrationEdits, Services.Paths.script("theming/kitty-integration.py"), Services.Paths.script("theming/gtk-integration.py"), Services.Paths.script("theming/qt-integration.py"), Services.Paths.script("theming/kde-integration.py")]
            stderr: SplitParser {
                onRead: line => {
                    if (line === "REVENANT_I3_APPROVAL_READY" && internal.pendingI3ApprovalDigest) {
                        const granted = root.i3SettingsEnabled
                            && root.i3ApprovalSettingsDigest === internal.pendingI3ApprovalDigest
                            && JSON.stringify(root.i3Integration) === internal.pendingI3Integration;
                        internal.writer.write(granted ? "save\n" : "cancel\n");
                        if ((!internal.pendingKittyEnable && !internal.pendingGtkReview) || !granted) internal.writer.stdinEnabled = false;
                    } else if (line === "REVENANT_KITTY_ENABLE_READY" && internal.pendingKittyEnable) {
                        const granted = root.kittyEnableRequest === internal.pendingKittyEnable
                            && JSON.stringify(root.themeHooksDisabled) === JSON.stringify(internal.pendingKittyEnable.hooks)
                            && JSON.stringify(root.kittyTheme) === internal.pendingKittyPolicy;
                        internal.writer.write(granted ? "save\n" : "cancel\n");
                        if (!internal.pendingGtkReview || !granted) internal.writer.stdinEnabled = false;
                    } else if (line === "REVENANT_GTK_APPROVAL_READY" && internal.pendingGtkReview) {
                        const granted = root.gtkApprovalReview === internal.pendingGtkReview
                            && JSON.stringify(root.themeHooksDisabled) === JSON.stringify(internal.pendingGtkReview.hooks)
                            && JSON.stringify(root.gtkTheme) === internal.pendingGtkPolicy;
                        internal.writer.write(granted ? "save\n" : "cancel\n");
                        internal.writer.stdinEnabled = false;
                    } else internal.writerError += line + "\n";
                }
            }
            onStarted: {
                if (internal.pendingI3ApprovalDigest || internal.pendingKittyEnable || internal.pendingGtkReview)
                    this.write(JSON.stringify(JSON.parse(internal.pendingText)) + "\n");
                else {
                    this.write(internal.pendingText);
                    this.stdinEnabled = false;
                }
            }
            onExited: (code, status) => internal.finishSave(code === 0 && status === 0, internal.writerError.trim()) // qmllint disable signal-handler-parameters
            // 0.3 reports failed starts via runningChanged, without exited.
            onRunningChanged: if (!this.running && internal.pendingText)
                internal.finishSave(false, "could not start settings writer")
        }

        function saveToFile() {
            // Let any pending readback adopt unrelated external edits before
            // serializing the next whole-file write.
            if (pendingText || reading || reloadRequested) {
                saveQueued = true;
                return;
            }
            saveQueued = false;
            pendingText = toJson();
            pendingI3ApprovalDigest = dirty.i3Integration ? root.i3ApprovalSettingsDigest : "";
            pendingKittyPolicy = dirty.kittyTheme ? JSON.stringify(root.kittyTheme) : "";
            pendingKittyEnable = dirty.kittyTheme ? root.kittyEnableRequest : null;
            pendingGtkPolicy = dirty.gtkTheme ? JSON.stringify(root.gtkTheme) : "";
            pendingGtkReview = dirty.gtkTheme ? root.gtkApprovalReview : null;
            pendingQtPolicy = dirty.qtTheme ? JSON.stringify(root.qtTheme) : "";
            pendingKdeEdit = dirty.kdeTheme ? root.kdeTheme : null;
            pendingIntegrationEdits = JSON.stringify([!!dirty.i3Integration, pendingI3ApprovalDigest, pendingKittyEnable, pendingGtkReview, !!dirty.qtTheme, pendingKdeEdit !== null]);
            pendingI3Integration = dirty.i3Integration ? JSON.stringify(root.i3Integration) : "";
            writerError = "";
            writer.stdinEnabled = true;
            writer.running = true;
        }

        function finishSave(success, error) {
            if (pendingKdeEdit !== null) {
                if (success) readbackKdeEdit = pendingKdeEdit;
                else if (pendingKdeEdit === root.kdeTheme)
                    kdeThemeSaveError = "Could not save the KDE setting: " + (error || "Settings writer failed.");
                pendingKdeEdit = null;
            }
            if (pendingQtPolicy) {
                if (success) readbackQtPolicy = pendingQtPolicy;
                else if (pendingQtPolicy === JSON.stringify(root.qtTheme)) {
                    if (root.qtTheme) {
                        loading = true;
                        root.qtTheme = false;
                        loading = false;
                        delete dirty.qtTheme;
                    }
                    qtThemeSaveError = "Could not save the Qt setting: " + (error || "Settings writer failed.");
                }
                pendingQtPolicy = "";
            }
            if (pendingGtkPolicy) {
                if (success) readbackGtkPolicy = pendingGtkPolicy;
                if (pendingGtkPolicy === JSON.stringify(root.gtkTheme)) {
                    if (!success) {
                        if (pendingGtkReview) {
                            loading = true;
                            root.gtkTheme = { enabled: false };
                            loading = false;
                            delete dirty.gtkTheme;
                        }
                        gtkThemeSaveError = "Could not save the GTK setting: " + (error || "Settings writer failed.");
                    }
                    root.gtkApprovalReview = null;
                }
                pendingGtkPolicy = "";
                pendingGtkReview = null;
            }
            if (pendingKittyPolicy) {
                if (success) readbackKittyPolicy = pendingKittyPolicy;
                if (pendingKittyPolicy === JSON.stringify(root.kittyTheme)) {
                    if (!success) {
                        if (pendingKittyEnable) {
                            loading = true;
                            root.kittyTheme = { enabled: false };
                            loading = false;
                        }
                        kittyThemeSaveError = "Could not save the Kitty setting: " + (error || "Settings writer failed.");
                    }
                    root.kittyEnableRequest = null;
                }
                pendingKittyPolicy = "";
                pendingKittyEnable = null;
            }
            if (pendingI3Integration) {
                if (success) readbackI3Integration = pendingI3Integration;
                if (pendingI3Integration === JSON.stringify(root.i3Integration)) {
                    if (success) root.i3ApprovalSettingsDigest = "";
                    else {
                        root.cancelI3Approval(savedI3Integration ? JSON.parse(savedI3Integration) : { publish: false });
                        i3IntegrationSaveError = "Could not save the automatic i3 publication setting: " + (error || "Settings writer failed.");
                    }
                }
                pendingI3Integration = "";
            }
            if (success) {
                const saved = JSON.parse(pendingText);
                const present = {};
                for (const prop in root.schema) {
                    const value = dig(saved, root.schema[prop]);
                    if (value !== undefined) present[prop] = true;
                    if (!dirty[prop]) continue;
                    // A legacy default is encoded by omission, not presence.
                    const written = value === undefined && root.legacyProps.includes(prop)
                        ? defaults[prop] : JSON.stringify(value);
                    if (written !== undefined && written === JSON.stringify(root[prop]))
                        delete dirty[prop];
                }
                inFile = present;
                diskText = pendingText;
            } else {
                console.warn("Settings: save failed:", error || "settings writer exited unsuccessfully");
            }
            pendingText = "";
            // Re-read even if no watcher event arrived. An external atomic
            // replacement can land between our rename and the completion. Any
            // queued save runs after that readback.
            requestReload();
        }
    }

    // Bootstrap timer — only saves defaults if file didn't load after 1 second
    property Timer bootstrapTimer: Timer {
        interval: 1000
        running: true
        onTriggered: {
            if (!internal.loaded) {
                internal.loaded = true;
                internal.scheduleSave();
                console.log("Settings: bootstrapping defaults (no file found)");
            }
        }
    }
}
