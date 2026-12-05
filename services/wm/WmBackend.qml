import QtQuick

/// The window-manager backend contract: the base every backend in this
/// folder extends, and the type services/Wm.qml holds as `impl`. Wm forwards
/// every property and function below unchanged, so a backend is one file:
///
///     services/wm/BspwmBackend.qml   BspwmBackend extends WmBackend { … }
///
/// plus one instance, its `backends` entry and one detection rule in
/// services/Wm.qml (see
/// services/wm/README.md). Overriding: redeclare a property with a binding in
/// the backend (`workspaces: …`, `features: ({ … })`) and redefine a function
/// with the same name and parameters; Wm calls through `impl`, so the
/// backend's version runs.
///
/// Rules for a backend:
/// - Do nothing while `active` is false: no Process running, no Timer, no
///   command sent. Wm instantiates every backend and activates one.
/// - Only a backend talks to its WM (i3-msg, bspc, awesome-client, …). Shell
///   QML goes through Services.Wm, never a WM tool directly.
/// - A feature it can't do is `false` in `features` and its function is a
///   no-op (the base's), never an error.
QtObject {
    id: root

    /// Set by services/Wm.qml: true for the one selected backend.
    property bool active: false

    /// True once the first full state (workspaces, windows, outputs) arrived.
    /// A backend with nothing to fetch is ready as soon as it is active.
    property bool ready: false

    /// What this backend can do. Every key is always present (Wm.features
    /// is read as `features.<key>` from bindings):
    ///   workspaces      `workspaces` is populated and focusWorkspace() works
    ///   windows         `windows`, `focusedWindowId` and `focusedWindowTitle` are populated
    ///   focusWindow     focusWindow(id) works
    ///   resizeFloating  resizeFloating(title, w, h) resizes and re-centres a floating window
    ///   i3Config        the WM reads the i3 config, so the i3 config editors apply. In
    ///                   QML it gates the Settings tabs Keybinds and Windows & gaps
    ///                   (`requires:` in services/SettingsTabs.qml) and the wording of
    ///                   AutostartPage's "dex isn't installed" hint (i3 exec line vs.
    ///                   generic WM startup). autostart.py's i3 exec-line source
    ///                   follows Wm.backend instead (AutostartPage passes it as
    ///                   REVENANT_WM_BACKEND).
    ///   keybindList     the keybind cheat sheet (panels/KeybindsPanel.qml) has a source
    /// No window-picker key: scripts/screenshot/screenshot-capture.sh lists window
    /// rects itself (i3 tree, else EWMH via ewmh-windows.py) and needs no flag.
    property var features: ({
        workspaces: false, windows: false, focusWindow: false, resizeFloating: false,
        i3Config: false, keybindList: false
    })
    /// With keybindList: the script under scripts/ that prints the WM's binds
    /// as JSON [{ section, keys, action, source, note }]; "" without.
    property string keybindScript: ""

    /// All workspaces: [{ id, idx, name, output, isActive, isFocused, isUrgent, isOccupied, activeWindowId }]
    property var workspaces: []
    /// All open windows, most-recently-used first: [{ id, title, appId, workspaceId }].
    property var windows: []
    /// ID of the focused window (null when no window has focus).
    property var focusedWindowId: null
    /// Title of the currently focused window ("" when none).
    property string focusedWindowTitle: ""
    /// RandR primary output name ("" until known).
    property string primaryOutput: ""
    /// ShellScreen the user is working on (null when unknown).
    property var focusedScreen: null

    /// Emitted when focus moves to another window or workspace. Dropdowns
    /// close on it: on X11 there is no other way to see an outside click.
    signal focusMoved()

    function focusWorkspace(idx) {}
    function focusWindow(id) {}
    /// End the WM session (Power menu → Logout).
    function quit() {}
    /// Resize the floating window titled exactly `title` to w × h px and
    /// centre it (components/OverlayPanel.qml keeps panels fitted this way).
    function resizeFloating(title, w, h) {}
}
