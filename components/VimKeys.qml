import QtQuick
import "../services" as Services
import "../lib/VimKeys.js" as Vim

/// Vim mode's shared key translator (docs/vim-mode.md). One per
/// OverlayPanel (`panel.vimKeys`); a panel opts in by forwarding its focused
/// item's keys here: `Keys.forwardTo: panel.vimForward` (empty while vim
/// mode is off, so nothing changes then).
///
/// Keys.forwardTo delivers a key to this item *before* the focused item's
/// own Keys handlers and before a TextInput inserts it. A key accepted here
/// stops there; one left unaccepted carries on to the panel's handlers
/// exactly as today. So no panel reimplements the vim keys: it only answers
/// the target contract below (every member optional, duck-typed like
/// KeyNavCursor's stops):
///
///   vimStep(dx, dy)            j/k (dy ±1), h/l (dx ±1): what the arrows do
///   vimEdge(dir)               gg (-1) / G (+1): first / last item
///   vimHalfPage(dir)           Ctrl+d (+1) / Ctrl+u (-1)
///   vimToSidebar()             Ctrl+h (Settings window only)
///   vimSearch() → bool         `/`: focus/prepare the search field; true =
///                              INSERT, false = no search here (stay NORMAL).
///                              Missing: INSERT when keyModel is "explicit"
///                              (the panel's search field already has focus)
///   vimActivate() → bool       Enter in NORMAL; true = handled here
///                              (Notepad starts typing). Default: pass to the
///                              panel's own Enter handler
///   vimLeaveInsert()           after Esc/Enter leave INSERT ("focus" panels
///                              drop the field's focus here)
///   vimOtherKey(key, text, mods) → bool
///                              other printable keys in NORMAL (Settings: the
///                              cursor stop's keyPress); false = swallowed
///   vimClose()                 q. Default: host.close()
///   vimPassthrough (bool)      true = translate nothing (a shortcut being
///                              recorded)
Item {
    id: root

    /// The OverlayPanel whose mode this drives (Services.KeyMode.owner).
    property var host: null
    /// Who answers the contract above; the panel itself by default.
    property var target: host
    /// Enter types a newline in INSERT; only Esc leaves it (Notepad).
    property bool multiline: false
    /// The target is a text editor: NORMAL swallows every key that could
    /// edit it (lib/VimKeys.js editorSafe), not just letters (Notepad).
    property bool editor: false
    /// How long the `g` of `gg` waits for the second key, ms (Vim's timeoutlen).
    property int prefixTimeoutMs: 1000
    /// "" or "g": the prefix typed so far.
    property string pending: ""

    width: 0
    height: 0
    Keys.enabled: Services.KeyMode.enabled
    Keys.onPressed: event => root.handle(event)

    /// One forwarded key: translate it (lib/VimKeys.js) and dispatch it.
    /// An event left unaccepted carries on to the panel's own handlers.
    function handle(event) {
        if (!Services.KeyMode.enabled || Services.KeyMode.owner !== host || !target || target.vimPassthrough === true)
            return;
        dispatch(Vim.translate(event.key, event.text, event.modifiers,
            { mode: Services.KeyMode.mode, pending: root.pending, multiline: root.multiline, editor: root.editor }), event);
    }

    /// Do what translate() returned (`r`) and set event.accepted.
    function dispatch(r, event) {
        root.pending = r.pending;
        if (r.pending === "g") prefixTimer.restart();
        else prefixTimer.stop();

        const t = root.target;
        const call = (name, ...args) => typeof t[name] === "function" ? t[name](...args) : undefined;
        switch (r.action) {
        case "pass":
            return;
        case "step": call("vimStep", r.dx, r.dy); break;
        case "edge": call("vimEdge", r.dir); break;
        case "halfPage": call("vimHalfPage", r.dir); break;
        case "toSidebar": call("vimToSidebar"); break;
        case "search": {
            const found = typeof t.vimSearch === "function" ? t.vimSearch() === true : host.keyModel === "explicit";
            if (found) Services.KeyMode.enterInsert(host);
            break;
        }
        case "leaveInsert":
            Services.KeyMode.leaveInsert(host);
            call("vimLeaveInsert");
            break;
        case "close":
            if (typeof t.vimClose === "function") t.vimClose();
            else host.close();
            break;
        case "activate":
            if (call("vimActivate") !== true) return;   // the panel's own Enter
            break;
        case "other": call("vimOtherKey", event.key, event.text, event.modifiers); break;
        }
        event.accepted = true;   // "swallow", "pending" and every action above
    }

    Timer {
        id: prefixTimer
        interval: root.prefixTimeoutMs
        onTriggered: root.pending = ""
    }
}
