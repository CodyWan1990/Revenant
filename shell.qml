//@ pragma UseQApplication
// Tray (SNI) icons are looked up by name in an icon theme; without one they
// render as the magenta "missing" checkerboard. Set it with QS_ICON_THEME in
// the session environment (e.g. ~/.profile or ~/.xprofile: export QS_ICON_THEME=Papirus-Dark).
import QtQuick
import Quickshell
import Quickshell.Io
import "panels" as Panels
import "services" as Services
import "services/power" as Power

/// Entry point — spawns a TopBar on every connected screen,
/// plus single-instance overlay panels (launcher, etc.).
ShellRoot {
    // These services collect data before their panels are opened.
    readonly property QtObject clipboardImages: Services.ClipImages
    readonly property QtObject applications: Services.Apps

    PersistentProperties {
        id: startup
        property bool monitorsRestored: false
    }

    Process {
        id: monitorRestore
        command: ["python3", Services.Paths.script("system/monitor-layout.py"),
            "restore", Services.Paths.monitorLayoutPath]
        running: !startup.monitorsRestored
        stdout: StdioCollector { id: monitorRestoreOutput }
        onExited: code => {  // qmllint disable signal-handler-parameters
            startup.monitorsRestored = true;
            if (code !== 0) console.warn("Monitor layout:", monitorRestoreOutput.text.trim());
            else {
                const result = JSON.parse(monitorRestoreOutput.text);
                if (result.outputs) console.info("Monitor layout restored");
                else if (result.skipped) console.info("Monitor layout:", result.skipped);
            }
        }
    }

    // Session settings and the wallpaper, applied by the shell itself (as a
    // desktop's settings daemon would), so no login file is needed. Both are
    // safe to repeat: a restart re-applies key repeat / blanking / DPMS and
    // repaints the wallpaper, and the login volume is set once per session.
    Process {
        command: ["python3", "-B", Services.Paths.script("system/session.py"), "start"]
        running: true
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const result = JSON.parse(text);
                    if (result.error) console.warn("Session settings:", result.error);
                } catch (e) { console.warn("Session settings: unreadable reply"); }
            }
        }
    }
    // Repaint after the startup layout and after hotplug, resolution or position changes.
    readonly property string wallpaperLayout: Quickshell.screens
        .map(screen => [screen.name, screen.x, screen.y, screen.width, screen.height].join(",")).join(";")
    onWallpaperLayoutChanged: if (startup.monitorsRestored) repaintWallpaper.restart()

    Connections {
        target: startup
        function onMonitorsRestoredChanged() {
            if (startup.monitorsRestored) repaintWallpaper.restart();
        }
    }
    Component.onCompleted: {
        Power.SleepPolicy.setPageShown(false);
        if (startup.monitorsRestored) repaintWallpaper.restart();
    }

    Timer {
        id: repaintWallpaper
        interval: 350
        onTriggered: Services.Wallpaper.restore()
    }

    Process {
        id: textHistory
        command: Services.Paths.clipboardHistoryCommand.concat("start")
        running: !Quickshell.env("I3SHELL_TEST")
        onExited: code => {  // qmllint disable signal-handler-parameters
            if (code === 3) console.warn("Clipboard: could not start CopyQ text history");
            else if (!Quickshell.env("I3SHELL_TEST")) textHistoryRestart.start();
        }
    }

    Timer {
        id: textHistoryRestart
        interval: 5000
        onTriggered: textHistory.running = true
    }

    // The agents' guide, copied where agents look (<config>/AGENTS.md).
    Process {
        command: ["bash", Services.Paths.script("system/agents-doc.sh"),
            Services.Paths.base + "/AGENTS.md", Services.Paths.configDir]
        running: true
        onExited: code => { if (code !== 0) console.warn("AGENTS.md: could not copy it to", Services.Paths.configDir); }  // qmllint disable signal-handler-parameters
    }

    Variants {
        model: Quickshell.screens

        Panels.TopBar { screenshotActive: screenshotSelector.visible }
    }

    LazyLoader { id: appLauncher; source: "panels/AppLauncher.qml" }

    LazyLoader { id: themePicker; source: "panels/ThemePicker.qml" }

    LazyLoader { id: clipboardPicker; source: "panels/ClipboardPanel.qml" }

    LazyLoader { id: powerMenu; source: "panels/PowerMenu.qml" }

    Panels.ScreenshotSelector {
        id: screenshotSelector
    }

    LazyLoader { id: windowSwitcher; source: "panels/WindowSwitcher.qml" }

    LazyLoader { id: taskManager; source: "panels/TaskManager.qml" }

    LazyLoader { id: keybindsPanel; source: "panels/KeybindsPanel.qml" }

    LazyLoader { id: notepadPanel; source: "panels/NotepadPanel.qml" }

    LazyLoader { id: settingsWindow; source: "panels/SettingsWindow.qml" }

    LazyLoader { id: wifiPasswordPanel; source: "panels/WifiPasswordPanel.qml" }

    // polkit's admin prompts, when the shell is the agent (services/Polkit.qml).
    Panels.PolkitPanel {
        flow: Services.Polkit.flow
    }

    /// A panel the current WM backend can't feed: say so instead of opening it empty.
    function notAvailable(what) {
        const wm = Services.Wm.backend === "none" || Services.Wm.backend === "" ? "this window manager" : Services.Wm.backend;
        Quickshell.execDetached(["notify-send", "-a", Services.Paths.shellName, what, "Not available on " + wm + "."]);
    }

    // Retain a panel after its first use so close/reopen preserves its state.
    function panel(loader) {
        loader.active = true;
        return loader.item;
    }

    // ─── Action bus ───
    Connections {
        target: Services.Actions
        function onLauncher() { panel(appLauncher).toggle(); }
        // One panel, three sections: each bind opens (or toggles) its own section.
        function onClipboard() { panel(clipboardPicker).openSection("text"); }
        function onClipimages() { panel(clipboardPicker).openSection("images"); }
        function onPowermenu() { panel(powerMenu).toggle(); }
        function onWallpaper() { panel(settingsWindow).openPage("wallpapers"); }
        function onThemeSettings() { panel(settingsWindow).openPage("theme"); }
        function onThemePicker() { panel(themePicker).toggle(); }
        function onCreateTheme() {
            const picker = panel(themePicker);
            if (!picker.isOpen) picker.open();
            picker.openCreateTheme();
        }
        function onSettings() { panel(settingsWindow).toggle(); }
        function onSettingsPage(id) { panel(settingsWindow).openPage(id, true); }
        // Capture first, then the selector opens over IPC (screenshotSelect).
        function onScreenshot() {
            Quickshell.execDetached(["bash", Services.Paths.script("screenshot/screenshot-capture.sh"), "region", String(Quickshell.processId)]);
        }
        // It lists the WM's windows and focuses the one picked.
        function onWindowswitcher() {
            if (Services.Wm.has("windows") && Services.Wm.has("focusWindow")) panel(windowSwitcher).toggle();
            else notAvailable("Window switcher");
        }
        function onEmoji() { panel(clipboardPicker).openSection("emoji"); }
        function onProcesses() { panel(taskManager).toggle(); }
        // Every way in (IPC, the KeybindsButton widget, …) comes through here.
        function onKeybinds() {
            if (Services.Wm.has("keybindList")) panel(keybindsPanel).toggle();
            else notAvailable("Keybinds");
        }
        function onNotepad() { panel(notepadPanel).toggle(); }
        function onWifiPassword(network, error) { panel(wifiPasswordPanel).ask(network, error); }
    }

    // ─── IPC entry points ─── bound in i3/.config/i3/modules/keys.config
    // (exec qs -c revenant ipc call shell <name>; i3/revenant-keys.config).
    IpcHandler {
        target: "shell"

        function launcher(): void { Services.Actions.launcher(); }
        function clipboard(): void { Services.Actions.clipboard(); }
        function clipimages(): void { Services.Actions.clipimages(); }
        function powermenu(): void { Services.Actions.powermenu(); }
        function wallpaper(): void { Services.Actions.wallpaper(); }
        function themes(): void { Services.Actions.themeSettings(); }
        function settings(): void { Services.Actions.settings(); }
        /// Opens Settings at one page, by its id in services/SettingsTabs.qml
        /// (e.g. "services", "wallpapers", "keybinds").
        function settingsPage(id: string): void { panel(settingsWindow).openPage(id); }
        /// Apply a saved theme preset by id or name (Settings → Themes & wallpapers).
        function themePreset(name: string): string { return Services.Theme.applyPreset(name) ? "ok" : "no such preset"; }
        function screenshot(): void { Services.Actions.screenshot(); }
        /// Called by scripts/screenshot/screenshot-capture.sh with the frozen capture,
        /// the visible windows ("x,y,w,h;…") and an optional preselection.
        function screenshotSelect(image: string, windows: string, preset: string): void {
            screenshotSelector.openCapture(image, windows, preset);
        }
        function windowswitcher(): void { Services.Actions.windowswitcher(); }
        function weather(): void { Services.Actions.weather(); }
        function emoji(): void { Services.Actions.emoji(); }
        function processes(): void { Services.Actions.processes(); }
        function keybinds(): void { Services.Actions.keybinds(); }
        function notepad(): void { Services.Actions.notepad(); }
        /// Called by scripts/system/sys-updates.sh when an upgrade finishes.
        function updatesRefresh(): void { Services.Updates.refresh(); }
        /// Re-read ~/.config/<shell>/widgets (a new widget folder).
        function reloadWidgets(): void { Services.WidgetCatalog.rescanUser(); }
    }
}
