.pragma library
// Vim mode's key map (docs/vim-mode.md), as one pure function so
// tests/vimkeys.qml can check it without a window. components/VimKeys.qml
// calls it for every key forwarded to it and does what it returns.
//
// `Qt.Key_*` works here (.pragma library still sees the Qt global).

/// What a key does in vim mode. `action` is one of:
///   "pass"        not ours: the panel's own handlers get the key (arrows,
///                 Tab, Delete, Esc/Enter in NORMAL, Ctrl+<other>, …)
///   "swallow"     eaten and nothing happens (unmapped printable keys and
///                 Backspace in NORMAL: NORMAL never types)
///   "pending"     first `g` of `gg`: wait for the next key
///   "step"        j/k/h/l: `dx`, `dy` ∈ -1/0/1
///   "edge"        gg (`dir` -1) / G (`dir` +1)
///   "halfPage"    Ctrl+d (`dir` +1) / Ctrl+u (`dir` -1)
///   "toSidebar"   Ctrl+h (the Settings window's Ctrl+Left)
///   "search"      `/`: the panel's search field, then INSERT
///   "close"       q
///   "activate"    Enter in NORMAL; VimKeys offers it to the target first
///                 (Notepad: start typing) and passes it on when declined
///   "leaveInsert" Esc in INSERT; Enter too unless `multiline`
///   "other"       any other printable key in NORMAL, for the target's
///                 vimOtherKey (Settings: the stop's keyPress, e.g. a grid's E);
///                 swallowed when the target declines
///
/// translate(key, text, modifiers, state) → { action, dx, dy, dir, pending }
///   key, text, modifiers  from the KeyEvent
///   state.mode            "normal" | "insert"
///   state.pending         "" or "g" (the prefix so far)
///   state.multiline       Enter types a newline in INSERT (Notepad)
///   state.editor          the target is a text editor (Notepad): in NORMAL,
///                         every key that would pass is swallowed unless it
///                         can't edit (editorSafe), so Tab, Delete, Ctrl+V, …
///                         never change the text
///   result.pending        the prefix to keep: "g" after the first g, else ""
///                         (any key other than a second g clears it, and that
///                         key is then translated on its own)
function translate(key, text, modifiers, state) {
    const result = (action, extra) => Object.assign({ action: action, dx: 0, dy: 0, dir: 0, pending: "" }, extra);
    const enter = key === Qt.Key_Return || key === Qt.Key_Enter;
    if (state.mode === "insert")
        // Ctrl+Enter keeps its own meaning (the launcher's force-launch).
        return result(key === Qt.Key_Escape || (enter && !state.multiline && !(modifiers & Qt.ControlModifier))
            ? "leaveInsert" : "pass");
    const r = translateNormal(key, text, modifiers, state, result);
    return state.editor && r.action === "pass" && !editorSafe(key, modifiers) ? result("swallow") : r;
}

/// NORMAL's map, before translate() applies `state.editor`.
function translateNormal(key, text, modifiers, state, result) {
    const enter = key === Qt.Key_Return || key === Qt.Key_Enter;
    if (modifiers & (Qt.AltModifier | Qt.MetaModifier))
        return result("pass");
    if (modifiers & Qt.ControlModifier) {
        if (key === Qt.Key_D) return result("halfPage", { dir: 1 });
        if (key === Qt.Key_U) return result("halfPage", { dir: -1 });
        if (key === Qt.Key_H) return result("toSidebar");
        return result("pass");
    }
    const steps = { j: [0, 1], k: [0, -1], h: [-1, 0], l: [1, 0] };
    if (steps[text] !== undefined)
        return result("step", { dx: steps[text][0], dy: steps[text][1] });
    if (text === "g")
        return state.pending === "g" ? result("edge", { dir: -1 }) : result("pending", { pending: "g" });
    if (text === "G") return result("edge", { dir: 1 });
    if (text === "/") return result("search");
    if (text === "q") return result("close");
    if (enter) return result("activate");
    if (key === Qt.Key_Escape) return result("pass");
    if (key === Qt.Key_Backspace) return result("swallow");
    if (isPrintable(text)) return result("other");
    return result("pass");
}

/// Keys a text editor may still get in NORMAL: they move the caret or the
/// selection, copy, save (Ctrl+S) or close (Esc), and never edit.
function editorSafe(key, modifiers) {
    const moves = [Qt.Key_Left, Qt.Key_Right, Qt.Key_Up, Qt.Key_Down, Qt.Key_Home, Qt.Key_End,
                   Qt.Key_PageUp, Qt.Key_PageDown, Qt.Key_Escape];
    const bare = [Qt.Key_Shift, Qt.Key_Control, Qt.Key_Alt, Qt.Key_Meta, Qt.Key_AltGr, Qt.Key_CapsLock];
    if (moves.includes(key) || bare.includes(key))
        return true;
    return (modifiers & Qt.ControlModifier) !== 0 && [Qt.Key_S, Qt.Key_C, Qt.Key_A].includes(key);
}

/// One printable character (not a control code, not DEL).
function isPrintable(text) {
    if (typeof text !== "string" || text.length !== 1)
        return false;
    const code = text.charCodeAt(0);
    return code >= 32 && code !== 127;
}

/// Half a view of `rowHeight`-tall rows, at least one (Ctrl+d / Ctrl+u).
function halfRows(viewHeight, rowHeight) {
    return Math.max(1, Math.floor(Math.floor(viewHeight / Math.max(1, rowHeight)) / 2));
}
