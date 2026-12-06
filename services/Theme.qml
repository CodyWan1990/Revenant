pragma Singleton

import QtQuick
import Quickshell.Io
import "." as Services
import "../lib" as Lib

/// Theme registry + switcher — shipped themes/ plus the user's Paths.userThemesDir (a user theme of the same slug wins); active slug persists to Paths.statePath (watched by Colors.qml).
QtObject {
    id: root

    readonly property string themesDir: Services.Paths.themesDir
    readonly property string userThemesDir: Services.Paths.userThemesDir
    readonly property string statePath: Services.Paths.statePath

    /// [{ name, slug, swatches, shipped, userFile, dark }] from both theme folders, sorted by name.
    /// `dark`: the file's meta.dark, else worked out from bg (see internal.darkOf).
    property var themes: []
    /// How many of `themes` are dark / light (the Colours tab's filter counts).
    readonly property int darkCount: themes.filter(t => t.dark).length
    readonly property int lightCount: themes.length - darkCount
    /// The slug shown before the last apply() in this session, for "Back to …"
    /// (one level; not saved). "" when there is nothing to go back to.
    property string previousSlug: ""
    /// Why the last apply's theme hooks failed, or "" (cleared by the next apply).
    property string lastError: ""
    /// slug -> name and slug -> swatches, for dropdowns (StyledDropdown labels/swatches).
    /// A loop, not Object.fromEntries: Qt's JS engine doesn't have it.
    readonly property var names: { const m = {}; for (const t of themes) m[t.slug] = t.name; return m; }
    readonly property var swatchesBySlug: { const m = {}; for (const t of themes) m[t.slug] = t.swatches; return m; }
    readonly property var slugs: themes.map(t => t.slug)
    /// Currently applied theme slug.
    property string currentSlug: ""
    readonly property string activeSlug: currentSlug || "dracula"
    signal themeCommitStarted()
    signal templateSetupFinished(string id, var result)
    readonly property bool templatesRunning: internal.templateWorker.running
    readonly property string templateSetupId: internal.setupId
    readonly property var templateResults: internal.templateResults
    readonly property string templateError: internal.templateError

    /// The JSON file for a slug: the user's copy if there is one, else shipped.
    function pathFor(slug) {
        return (internal.themeMap[slug]?.userFile ? root.userThemesDir : root.themesDir) + "/" + slug + ".json";
    }

    /// Re-scan the themes folder.
    function refresh() { internal.listProc.run(internal.listCommand); }
    /// A theme scan is running or queued (Colours shows skeleton cards).
    readonly property bool loading: internal.listProc.busy

    Component.onCompleted: root.refresh()

    /// Save a theme (name + palette) to the user's themes dir as <slug>.json,
    /// then apply it. A name that matches a shipped theme gets a suffix
    /// ("nord-2"): shipped themes are never overwritten, a user's own theme
    /// of the same name is (that's editing it).
    function saveTheme(name, palette) {
        name = (name || "").trim();
        let base = name.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "");
        if (!base) base = "custom";
        let slug = base;
        for (let n = 2; internal.themeMap[slug]?.shipped; n++) slug = base + "-" + n;

        let p = {};
        for (let k in palette) p[k] = String(palette[k]).replace(/^#/, "");
        if (p.lavender === undefined)  p.lavender = p.mauve || "";
        if (p.maroon === undefined)    p.maroon = p.red || "";
        if (p.orange === undefined)    p.orange = p.yellow || "";
        if (p.teal === undefined)      p.teal = p.cyan || "";
        if (p.selection === undefined) p.selection = p.comment || "";

        let obj = { meta: { name: name || slug, slug: slug, dark: internal.luminance(p.bg) < 0.5 }, palette: p };
        const serial = ++internal.serial;
        themeCommitStarted();
        internal.saveProc.run(["python3", "-c", internal.saveThemeCode, root.userThemesDir + "/" + slug + ".json",
            JSON.stringify(obj, null, 2), slug, String(serial)]);
    }

    /// Apply a saved preset (Settings.themePresets) by id or name: its colours,
    /// exactly its wallpapers, and its bar layout if it has one. False if
    /// there is no such preset.
    function applyPreset(idOrName) {
        const want = String(idOrName ?? "").toLowerCase();
        const preset = (Services.Settings.themePresets ?? []).find(p => p.id === idOrName)
            ?? (Services.Settings.themePresets ?? []).find(p => (p.name ?? "").toLowerCase() === want);
        if (!preset) return false;
        if (preset.theme && internal.themeMap[preset.theme]) apply(preset.theme, preset.wallpapers || null);
        else if (preset.wallpapers) Services.Wallpaper.setMap(typeof preset.wallpapers === "string"
            ? { "*": preset.wallpapers } : preset.wallpapers);
        if (preset.bar?.preset && !Services.Settings.applyBarPresetTo(preset.bar.preset, preset.bar.output))
            console.warn("Theme: preset", preset.name, "names a bar layout that no longer exists:", preset.bar.preset);
        return true;
    }

    /// Save what's on screen (current theme + wallpapers) as a preset named
    /// `name`. A preset of the same name (any case) is updated, keeping its
    /// id and bar layout, rather than getting a twin. Returns the preset's id,
    /// or "" for an empty name. (Moved from ThemePage's "Save as preset".)
    function saveCurrentPreset(name) {
        name = String(name ?? "").trim();
        if (!name) return "";
        const same = (Services.Settings.themePresets ?? []).find(p => (p.name ?? "").toLowerCase() === name.toLowerCase());
        return Services.Settings.saveThemePreset({ id: same?.id ?? "", name: name, theme: root.currentSlug,
            wallpapers: Services.Wallpaper.compact(Services.Wallpaper.current), bar: same?.bar });
    }

    /// Update preset `id` from the screen (theme + wallpapers), keeping its
    /// name and bar layout. (Moved from ThemePage's per-row "Update".)
    function updatePresetFromScreen(id) {
        const preset = (Services.Settings.themePresets ?? []).find(p => p.id === id);
        if (!preset) return;
        Services.Settings.saveThemePreset({ id: preset.id, name: preset.name, theme: root.currentSlug,
            wallpapers: Services.Wallpaper.compact(Services.Wallpaper.current), bar: preset.bar });
    }

    /// Go back to previousSlug ("Back to …"); wallpapers are left alone. One
    /// level, no redo: previousSlug is cleared, so the button hides after use.
    /// Nothing when there is no previous theme or it is no longer in `themes`.
    function applyPrevious() {
        const slug = root.previousSlug;
        if (!slug || !root.themes.some(t => t.slug === slug))
            return;
        apply(slug);
        root.previousSlug = "";
    }

    /// The preset matching what's on screen now (colours and wallpapers), or null.
    readonly property var activePreset: {
        return (Services.Settings.themePresets ?? []).find(p =>
            p.theme === root.currentSlug && (!p.wallpapers || Services.Wallpaper.matches(p.wallpapers))) ?? null;
    }

    /// Apply a theme by slug: persist it, run the theme hooks
    /// (scripts/theming/theme-hooks.py) and, given `wallpapers` (a path or a
    /// set; a preset passes its own), set those. Colours alone leave the
    /// wallpaper as it is: a preset is how the two go together.
    function apply(slug, wallpapers) {
        const serial = ++internal.serial;
        themeCommitStarted();
        const path = root.pathFor(slug);
        const palette = internal.capturePalette(path);
        internal.applyTheme(slug, wallpapers, serial, palette);
    }


    function reapplyTemplates(ids = Services.Settings.themeTemplates) {
        internal.queueTemplates(internal.capturePalette(root.pathFor(root.activeSlug)), ids);
    }

    function setupTemplate(id, enabled = true) {
        if (root.templatesRunning || !Services.Settings.ready || (enabled && root.loading)
                || !["kitty", "qt", "gtk", "i3"].includes(id) || (!enabled && id !== "kitty")
                || (id === "i3" && Services.Wm.backend !== "i3"))
            return;
        internal.setupId = id;
        if (!enabled) {
            internal.templateWorker.run("disconnect-kitty", [Services.Paths.configDir]);
            return;
        }
        internal.setupSlug = root.activeSlug;
        const args = [Services.Paths.configDir, JSON.stringify([id]),
            internal.capturePalette(root.pathFor(internal.setupSlug)), JSON.stringify(Services.Settings.themeHooksDisabled)];
        internal.templateWorker.run("setup", args);
    }

    /// Run the personal hooks again without committing a theme change.
    function reapplyExternals() {
        if (root.currentSlug) internal.applyExternals(root.currentSlug);
    }

    readonly property QtObject internal: QtObject {
        id: internal

        property int serial: 0
        property string pendingExternal: ""
        property var pendingTemplates: null
        property var templateResults: ({})
        property string templateError: ""
        property string setupId: ""
        property string setupSlug: ""
        // slug -> { slug, name, swatches, wallpaper }; populated by listProc below.
        property var themeMap: ({})

        function applyTheme(slug, wallpapers, commit, palette) {
            if (root.currentSlug && root.currentSlug !== slug)
                root.previousSlug = root.currentSlug;
            root.lastError = "";
            root.currentSlug = slug;
            // FileView cannot create the state directory on first use.
            writeProc.run(["sh", "-c",
                "mkdir -p \"$(dirname \"$1\")\" && printf '%s' \"$2\" > \"$1\"",
                "sh", root.statePath, slug, String(commit), palette]);
            if (wallpapers) Services.Wallpaper.setMap(typeof wallpapers === "string" ? { "*": wallpapers } : wallpapers);
        }

        // Snapshot the exact selected on-disk palette now, not when a queued
        // worker eventually runs or from Colors' adapted/preview palette.
        property FileView commitView: FileView { blockAllReads: true; printErrors: false }
        function capturePalette(path) {
            commitView.path = "";
            commitView.path = Qt.resolvedUrl("file://" + path);
            try { return palettePayload(JSON.parse(commitView.text())); }
            catch (error) { return "null"; }
        }

        function palettePayload(theme) {
            const raw = theme?.palette;
            if (!raw || typeof raw !== "object" || Array.isArray(raw)) return "null";
            const palette = {};
            for (const key of ["bg", "fg", "selection", "blue", "red", "comment", "green", "yellow", "mauve", "cyan"]) {
                const value = Object.prototype.hasOwnProperty.call(raw, key) ? raw[key] : raw.fg;
                palette[key] = typeof value === "string" ? "#" + value.replace(/^#/, "") : null;
            }
            return JSON.stringify(palette);
        }

        function rebuild() {
            let arr = Object.keys(themeMap).map(k => themeMap[k]);
            arr.sort((a, b) => a.name.toLowerCase().localeCompare(b.name.toLowerCase()));
            root.themes = arr;
        }

        // Read every theme JSON in one POSIX sh pass, shipped ($1) then the
        // user's ($2), emitting each as "\n===THEME:<s|u>:<slug>===\n<json>" so
        // QML can split + parse it; a user theme of the same slug replaces the
        // shipped one. Quickshell has no reliable N-file reader for a
        // non-visual singleton (Instantiator+FileView didn't populate; Qt
        // blocks file:// XHR), so this small shell read is the robust path.
        readonly property var listCommand: ["sh", "-c",
            "for f in \"$1\"/*.json \"$2\"/*.json; do [ -e \"$f\" ] || continue; " +
            "case \"$f\" in \"$1\"/*) k=s ;; *) k=u ;; esac; " +
            "printf '\\n===THEME:%s:%s===\\n' \"$k\" \"$(basename \"$f\" .json)\"; cat \"$f\"; done",
            "sh", root.themesDir, root.userThemesDir]

        property Lib.QueuedProcess listProc: Lib.QueuedProcess {
            stdout: StdioCollector {
                onStreamFinished: {
                    let map = {};
                    for (let c of this.text.split("\n===THEME:")) {
                        let end = c.indexOf("===\n");
                        if (end < 0) continue;
                        const tag = c.slice(0, end);   // "s:<slug>" shipped, "u:<slug>" user
                        internal.ingestInto(map, tag.slice(2), c.slice(end + 4), tag.charAt(0) === "s");
                    }
                    internal.themeMap = map;
                    internal.rebuild();
                    internal.migrate();
                }
            }
        }

        // Parse one theme file into `map` (name + ordered swatches + dark).
        function ingestInto(map, slug, txt, shipped) {
            let name = slug, swatches = [], dark = true;
            try {
                let j = JSON.parse(txt || "{}");
                dark = darkOf(j);
                if (typeof j.meta?.name === "string" && j.meta.name.trim()) name = j.meta.name;
                let pal = j.palette || {};
                let order = ["bg", "red", "green", "yellow", "blue", "mauve", "cyan", "fg"];
                for (let k of order) {
                    let v = pal[k];
                    if (v) swatches.push(String(v).startsWith("#") ? String(v) : "#" + v);
                }
            } catch (e) {
                console.warn("Theme: failed to parse", slug, e);
            }
            // `shipped` stays true when a user theme overrides a shipped slug,
            // so the builder still won't write over the shipped file's name.
            map[slug] = { slug: slug, name: name, swatches: swatches, dark: dark,
                shipped: shipped || (map[slug]?.shipped ?? false), userFile: !shipped };
        }

        /// Is a parsed theme file dark? meta.dark when it is a bool, else
        /// palette.bg's luminance < 0.5.
        function darkOf(j) {
            const flag = j?.meta?.dark;
            return typeof flag === "boolean" ? flag : luminance(j?.palette?.bg) < 0.5;
        }

        /// Perceived brightness (0–1) of a hex colour ("1e1e2e" or "#1e1e2e");
        /// 0 (dark) when it isn't one.
        function luminance(hex) {
            const m = /^#?([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})/i.exec(String(hex ?? ""));
            if (!m)
                return 0;
            return (parseInt(m[1], 16) * 0.299 + parseInt(m[2], 16) * 0.587 + parseInt(m[3], 16) * 0.114) / 255;
        }

        // Old theme -> wallpaper links become presets once both the themes
        // (for their names) and settings.json are read; see Settings.
        function migrate() {
            if (Services.Settings.ready && root.themes.length > 0)
                Services.Settings.migrateThemeWallpapers(root.names);
        }
        property Connections settingsReady: Connections {
            target: Services.Settings
            function onReadyChanged() { internal.migrate(); }
            function onThemeHooksDisabledChanged() { Qt.callLater(internal.pumpExternals); }
        }

        function applyExternals(slug) {
            pendingExternal = slug;
            pumpExternals();
        }

        function pumpExternals() {
            if (!pendingExternal || externalsProc.busy) return;
            const disabled = Services.Settings.themeHooksDisabled;
            const slug = pendingExternal;
            pendingExternal = "";
            // The user theme hooks; see theme-hooks.py.
            // Read the switches at dispatch, never from an older queued request.
            externalsProc.run(["env", "REVENANT_HOOKS_DISABLED=" + JSON.stringify(disabled),
                "python3", "-B", Services.Paths.script("theming/theme-hooks.py"), "apply", slug]);
        }

        function queueTemplates(palette, ids = Services.Settings.themeTemplates) {
            if (!Services.Settings.ready || !ids.length) return;
            const queued = pendingTemplates?.ids ?? [];
            pendingTemplates = { palette, ids: [...new Set(queued.concat(ids))] };
            pumpTemplates();
        }

        function pumpTemplates() {
            if (!pendingTemplates || templateWorker.running) return;
            const request = pendingTemplates;
            pendingTemplates = null;
            const enabled = Services.Settings.themeTemplates;
            const ids = request.ids.filter(id => enabled.includes(id));
            if (!ids.length) return;
            templateError = "";
            templateWorker.run("apply", [Services.Paths.configDir, JSON.stringify(ids),
                request.palette, JSON.stringify(Services.Settings.themeHooksDisabled)]);
        }

        property Lib.JsonScript templateWorker: Lib.JsonScript {
            script: "theming/theme-templates.py"
            environment: ({ REVENANT_WM_BACKEND: Services.Wm.backend })
            onRunningChanged: if (!running) Qt.callLater(internal.pumpTemplates)
            onSucceeded: (result, operation) => {
                if (operation === "apply") {
                    internal.templateResults = Object.assign({}, internal.templateResults, result.templates);
                    return;
                }
                const id = internal.setupId;
                const status = result.templates[id];
                internal.setupId = "";
                if (!status.error) {
                    const enabled = Services.Settings.themeTemplates;
                    if (operation === "disconnect-kitty") {
                        Services.Settings.themeTemplates = enabled.filter(value => value !== id);
                        const results = Object.assign({}, internal.templateResults);
                        delete results[id];
                        internal.templateResults = results;
                    } else {
                        if (!enabled.includes(id)) Services.Settings.themeTemplates = enabled.concat(id);
                        if (internal.setupSlug !== root.activeSlug) root.reapplyTemplates();
                    }
                }
                root.templateSetupFinished(id, status);
            }
            onFailed: (message, operation) => {
                if (operation !== "apply") {
                    const id = internal.setupId;
                    internal.setupId = "";
                    root.templateSetupFinished(id, { error: message });
                } else {
                    internal.templateError = message;
                }
            }
        }

        // FileView 0.3 can report saved() even if QSaveFile's commit failed.
        readonly property string saveThemeCode: `
import json, os, sys, tempfile
from pathlib import Path
path = Path(sys.argv[1])
text = sys.argv[2]
json.loads(text)
fd, temp = tempfile.mkstemp(dir=path.parent)
try:
    with os.fdopen(fd, "w", encoding="utf-8") as stream:
        stream.write(text)
        stream.flush()
        os.fsync(stream.fileno())
    os.replace(temp, path)
finally:
    Path(temp).unlink(missing_ok=True)
`
        property Lib.QueuedProcess saveProc: Lib.QueuedProcess {
            keepAll: true
            stderr: StdioCollector {}
            onFinished: (code, argv) => {
                if (code !== 0) { console.warn("Theme: save failed:", this.stderr.text.trim()); return; }
                root.refresh();
                const serial = Number(argv[6]);
                if (serial === internal.serial)
                    internal.applyTheme(argv[5], null, serial, internal.palettePayload(JSON.parse(argv[4])));
            }
        }

        property Lib.QueuedProcess writeProc: Lib.QueuedProcess {
            onFinished: (code, argv) => {
                if (code !== 0) { console.warn("Theme: could not save the current theme"); return; }
                const serial = Number(argv[6]);
                if (serial === internal.serial) {
                    internal.queueTemplates(argv[7]);
                    internal.applyExternals(argv[5]);
                }
            }
        }
        property Lib.QueuedProcess externalsProc: Lib.QueuedProcess {
            onBusyChanged: if (!busy) Qt.callLater(internal.pumpExternals)
            // The Now strip links to the personal hooks when lastError is set.
            onFinished: code => {
                if (code === 0) return;
                console.warn("Theme: re-theming external apps failed");
                root.lastError = "Some apps didn't follow the theme";
            }
        }

        // Track the persisted current slug so the UI can highlight it.
        property FileView currentView: FileView {
            path: Qt.resolvedUrl("file://" + root.statePath)
            watchChanges: true
            preload: true
            // No theme picked yet on a first run is normal; other errors aren't.
            printErrors: false
            onLoadFailed: error => {
                if (error !== FileViewError.FileNotFound)
                    console.warn("Theme: could not read", root.statePath + ":", FileViewError.toString(error));
            }
            onFileChanged: this.reload()
            onTextChanged: root.currentSlug = this.text().trim()
            Component.onCompleted: root.currentSlug = this.text().trim()
        }
    }
}
