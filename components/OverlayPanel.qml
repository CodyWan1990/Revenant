import QtQuick
import Quickshell
import "../services" as Services

/// Shared chrome for the keyboard-driven panels (launcher, clipboard, power,
/// window switcher, screenshot): toggle/open/close, a delayed focus signal and
/// a content fade.
///
/// On X11 this is a FloatingWindow, the only Quickshell window i3 gives
/// keyboard focus to (spike-tested: PanelWindows become docks, PopupWindows are
/// override-redirect and never get keys). Quickshell sets no WM_CLASS, so i3
/// matches the title instead. i3/revenant.config (shipped here) floats it
/// borderless and centres it on the focused output each time it maps.
///
/// Transient panels size the window to their OverlaySurface and close on focus
/// loss by default. Settings uses the same chrome with a WM-sized surface.
FloatingWindow {
    id: panel

    property int focusDelayMs: 60
    /// False for a regular window that can stay open alongside an overlay.
    property bool transientPanel: true
    property bool closeOnFocusLoss: transientPanel
    /// Logical open state — true from open() until close(); visible stays true
    /// slightly longer so the fade-out can play.
    property bool isOpen: false
    /// Bind content root opacity to this.
    property real contentOpacity: 0

    signal opened()
    signal focusRequested()

    // ─── Vim mode (docs/vim-mode.md) ───
    /// How this panel's NORMAL / INSERT mode is kept (Services.KeyMode):
    /// "explicit" (its search field always holds focus; VimKeys flips the
    /// mode), "focus" (INSERT while a text field has focus: Settings),
    /// "insert" (always typing: the password prompts), "none" (no vim keys,
    /// no badge).
    property string keyModel: "explicit"
    /// The mode open() starts in.
    property string vimStartMode: keyModel === "insert" ? "insert" : "normal"
    /// Enter types a newline in INSERT, only Esc leaves it (Notepad).
    property bool vimMultiline: false
    /// NORMAL never edits the focused text item: Tab, Delete, Ctrl+V, … are
    /// swallowed too (Notepad; other panels need those keys).
    property bool vimEditor: false
    /// The shared translator; panels opt in with
    /// `Keys.forwardTo: <panel>.vimForward` on the item holding focus.
    readonly property alias vimKeys: vimKeysItem
    /// Empty while vim mode is off (or keyModel has no NORMAL), so forwarding
    /// is a no-op then and every key behaves as before.
    readonly property var vimForward: Services.KeyMode.enabled
        && (keyModel === "explicit" || keyModel === "focus") ? [vimKeysItem] : []

    // i3 matches panels by title (no WM_CLASS): the shell's name, see
    // i3/revenant.config.
    title: Services.Paths.shellName
    color: Services.Colors.background
    visible: false

    // Direct child, or one level down: PowerMenu wraps its surface in a
    // FocusScope that fills the window (so keys reach it).
    readonly property Item surface: {
        for (let c of panel.contentItem.children) {
            if (c.isOverlaySurface === true) return c;
            for (let g of c.children)
                if (g.isOverlaySurface === true) return g;
        }
        return null;
    }
    implicitWidth: surface ? surface.width : 600
    implicitHeight: surface ? surface.height : 400

    // ─── Fit the window to its content while open ───
    // i3 keeps a floating window's size once it is mapped and ignores the
    // window's own resize requests, so a panel whose content grows while open
    // (an error line, a message that wraps after the first layout) would be
    // clipped. Ask the WM directly instead (Wm.resizeFloating), and re-centre.
    // Panels are the only mapped windows titled with the shell's name, and
    // only one is open at a time. Without resizeFloating (a WM that honours
    // the window's own size requests, or none) the window already follows
    // implicitWidth/Height, so no command is needed.
    onImplicitWidthChanged: if (transientPanel && isOpen) fitDelay.restart()
    onImplicitHeightChanged: if (transientPanel && isOpen) fitDelay.restart()
    Timer {
        id: fitDelay
        interval: 30   // batch a burst of layout changes into one command
        onTriggered: if (panel.isOpen && panel.visible && Services.Wm.has("resizeFloating"))
            Services.Wm.resizeFloating(Services.Paths.shellName, panel.implicitWidth, panel.implicitHeight)
    }

    Behavior on contentOpacity {
        NumberAnimation {
            duration: panel.isOpen ? Services.Ui.durOpen : Services.Ui.durClose
            easing.type: Easing.OutCubic
        }
    }

    function toggle() { if (isOpen) close(); else open(); }

    function open() {
        // Close any transient panel or dropdown left hanging under this one.
        if (Services.Ui.exclusivePanel && Services.Ui.exclusivePanel !== panel)
            Services.Ui.exclusivePanel.close();
        if (transientPanel) Services.Ui.exclusivePanel = panel;
        if (Services.Ui.openPopup) Services.Ui.openPopup.close();

        isOpen = true;
        hadFocus = false;
        if (keyModel !== "none") Services.KeyMode.claim(panel, vimStartMode);
        if (keyModel === "focus") Services.KeyMode.syncFocus(panel, focusProbe.editableFocused);
        opened();
        visible = true;
        contentOpacity = 1;
        focusDelay.start();
        if (transientPanel) fitDelay.restart();   // layout can settle after the map
    }

    function close() {
        if (Services.Ui.exclusivePanel === panel)
            Services.Ui.exclusivePanel = null;
        isOpen = false;
        Services.KeyMode.release(panel);
        contentOpacity = 0;
        hideDelay.restart();
    }

    Timer { id: focusDelay; interval: panel.focusDelayMs; onTriggered: panel.focusRequested() }

    // Unmap after the fade-out; a reopen mid-fade leaves isOpen true so this no-ops.
    Timer {
        id: hideDelay
        interval: Services.Ui.durClose
        onTriggered: if (!panel.isOpen) panel.visible = false
    }

    // ─── Focus loss = clicked elsewhere ───
    // i3 runs with `focus_follows_mouse no`, so the panel only loses focus
    // when you click another window (or switch workspace by key). Close then.
    // hadFocus: ignore the "inactive" state before i3 first focuses the map.
    property bool hadFocus: false

    Item {
        Window.onActiveChanged: {
            if (Window.active) {
                panel.hadFocus = true;
                if (!panel.transientPanel && panel.isOpen && panel.keyModel !== "none") {
                    Services.KeyMode.claim(panel, panel.vimStartMode);
                    if (panel.keyModel === "focus") Services.KeyMode.syncFocus(panel, focusProbe.editableFocused);
                }
            } else if (panel.isOpen && panel.hadFocus && panel.closeOnFocusLoss) panel.close();
            else if (!panel.transientPanel) Services.KeyMode.release(panel);
        }
    }

    // ─── Vim mode: translator, focus tracking, badge ───
    VimKeys {
        id: vimKeysItem
        host: panel
        multiline: panel.vimMultiline
        editor: panel.vimEditor
    }

    // keyModel "focus": INSERT while an editable text item holds focus.
    Item {
        id: focusProbe
        readonly property bool editableFocused: Services.KeyMode.isEditable(Window.activeFocusItem)
        onEditableFocusedChanged: if (panel.keyModel === "focus") Services.KeyMode.syncFocus(panel, editableFocused)
    }

    // Over the content in the bottom-right corner, inside OverlaySurface's
    // 2 px border: no layout or window-size change when it shows.
    KeyModeBadge {
        host: panel
        z: 1000
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: Services.Ui.spaceSm
    }
}
