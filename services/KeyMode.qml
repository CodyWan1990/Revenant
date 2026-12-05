pragma Singleton

import QtQuick
import "." as Services

/// Vim mode's state (docs/vim-mode.md): whether it is on, which keyboard
/// panel the mode belongs to, and NORMAL / INSERT for that panel.
///
/// Only one panel handles keys at a time. Opening claims the mode, closing
/// releases it, and Settings also hands it off when keyboard focus changes.
/// The mode is written two ways, by the panel's `keyModel`:
///   "explicit"  the panel's search field always holds focus (launcher,
///               clipboard, …); components/VimKeys.qml flips the mode with
///               enterInsert() / leaveInsert() on `/`, Enter, Esc.
///   "focus"     the Settings window: INSERT while an editable text item has
///               active focus; OverlayPanel calls syncFocus() when that
///               changes, so no field has to signal anything itself.
///   "insert"    the password prompts: always INSERT, no NORMAL keys.
///   "none"      no vim keys and no badge.
///
/// With vim mode off (`enabled` false) nothing reads `mode`: the badge
/// hides and VimKeys passes every key through.
QtObject {
    id: root

    /// Settings → Shell style → Vim keys.
    readonly property bool enabled: Services.Settings.shellVimMode

    /// The OverlayPanel the mode belongs to, or null when unclaimed.
    property var owner: null
    /// "normal" | "insert"
    property string mode: "normal"

    readonly property bool insert: enabled && mode === "insert"
    readonly property bool normal: enabled && mode === "normal"

    /// The mode to show for `panel`: "" when vim mode is off or the panel
    /// doesn't hold the mode, else "normal" / "insert". The badge binds this.
    function modeFor(panel) {
        return enabled && panel !== null && owner === panel ? mode : "";
    }

    /// OverlayPanel.open(): `panel` takes the mode, starting in `startMode`.
    function claim(panel, startMode) {
        owner = panel;
        mode = startMode === "insert" ? "insert" : "normal";
    }

    /// OverlayPanel.close(): drop the mode if `panel` still holds it.
    function release(panel) {
        if (owner === panel) {
            owner = null;
            mode = "normal";
        }
    }

    /// Start typing in `panel` (no-op unless it holds the mode).
    function enterInsert(panel) {
        if (owner === panel)
            mode = "insert";
    }

    /// Stop typing in `panel` (no-op unless it holds the mode).
    function leaveInsert(panel) {
        if (owner === panel)
            mode = "normal";
    }

    /// "focus" panels: OverlayPanel reports whether an editable text item
    /// holds active focus in `panel`.
    function syncFocus(panel, editableFocused) {
        if (owner === panel)
            mode = editableFocused ? "insert" : "normal";
    }

    /// Whether `item` is an editable text item: a TextInput or TextEdit
    /// (duck-typed: has `cursorPosition` and `readOnly`) that is not read-only
    /// and is enabled. null/undefined → false.
    function isEditable(item) {
        return !!item && item.cursorPosition !== undefined && item.readOnly === false && item.enabled !== false;
    }
}
