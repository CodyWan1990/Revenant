//@ pragma UseQApplication
import QtQuick
import Quickshell
import "services" as Services
import "components" as Components
import "panels" as Panels
import "components/settings" as SettingsUi
import "lib/VimKeys.js" as Vim

/// Regression test for vim mode (docs/vim-mode.md): the key map
/// (lib/VimKeys.js translate), KeyMode's focus rules, the translator
/// (components/VimKeys.qml: gg timer, Ctrl+d/u, q, NORMAL never types,
/// INSERT and back) with key objects, then real key events through Qt's key
/// delivery into a bare panel, the launcher and the Settings window, with vim
/// mode on and off.
///
/// The real-key part needs the QtTest QML module (TestCase.keyClick; Debian:
/// qml6-module-qttest). Without it that part is skipped and says so; the rest
/// still runs. Run with scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: root
    property int failures: 0
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }

    // ─── Fake key events for VimKeys.handle ───
    function ev(key, text, modifiers) { return { key: key, text: text ?? "", modifiers: modifiers ?? 0, accepted: false }; }
    /// Send a fake event to `vk`; returns whether it was accepted.
    function send(vk, key, text, modifiers) { const e = ev(key, text, modifiers); vk.handle(e); return e.accepted; }
    function tr(key, text, modifiers, mode, pending, multiline, editor) {
        return Vim.translate(key, text ?? "", modifiers ?? 0,
            { mode: mode ?? "normal", pending: pending ?? "", multiline: multiline ?? false, editor: editor ?? false });
    }
    /// translate() for a text editor (Notepad) in NORMAL.
    function trEd(key, text, modifiers) { return tr(key, text, modifiers, "normal", "", true, true); }

    // Ctrl+d / Ctrl+u over a layout built here (rowTops), so the check
    // doesn't depend on the window or font size.
    property var rowTops: []
    Flickable {
        id: halfFlick
        width: 300
        height: 636
        contentHeight: 2000
        Repeater {
            model: root.rowTops
            Item {
                required property var modelData
                y: modelData
                width: 10
                height: 20
                property bool cursor: false
                function keyActivate() {}
            }
        }
    }
    SettingsUi.KeyNavCursor { id: halfNav; scope: halfFlick.contentItem; flick: halfFlick }
    /// Ctrl+d then Ctrl+u from every row that a full Ctrl+d doesn't clamp:
    /// back where it started, at least one row each way. "" or what failed.
    function halfPageRoundTrips() {
        for (let i = 0; i < halfNav.stopCount; i++) {
            halfNav.setCursor(i);
            halfNav.halfPage(1);
            const down = halfNav.cursorIndex;
            if (down === halfNav.stopCount - 1 && down - i < halfNav.halfPageStops())
                continue;   // clamped at the end
            halfNav.halfPage(-1);
            if (down <= i || halfNav.cursorIndex !== i)
                return "from " + i + ": d → " + down + ", u → " + halfNav.cursorIndex;
        }
        return "";
    }

    // A stand-in panel for the translator: records the contract calls.
    QtObject {
        id: fakeHost
        property string keyModel: "explicit"
        property bool vimPassthrough: false
        property bool activateResult: false
        property var calls: []
        property int closed: 0
        function close() { closed++; }
        function vimStep(dx, dy) { calls = calls.concat(["step " + dx + "," + dy]); }
        function vimEdge(dir) { calls = calls.concat(["edge " + dir]); }
        function vimHalfPage(dir) { calls = calls.concat(["half " + dir]); }
        function vimToSidebar() { calls = calls.concat(["sidebar"]); }
        function vimLeaveInsert() { calls = calls.concat(["leave"]); }
        function vimActivate() { calls = calls.concat(["activate"]); return activateResult; }
        function vimOtherKey(key, text, mods) { calls = calls.concat(["other " + text]); return false; }
    }
    Components.VimKeys { id: vk; host: fakeHost; prefixTimeoutMs: 150 }

    // A bare panel with a real TextInput: what reaches the panel's own handlers.
    Components.OverlayPanel {
        id: bare
        closeOnFocusLoss: false
        property var log: []
        function vimStep(dx, dy) { log = log.concat(["step " + dx + "," + dy]); }
        onFocusRequested: bareInput.forceActiveFocus()
        Rectangle {
            readonly property bool isOverlaySurface: true
            width: 320; height: 120
            TextInput {
                id: bareInput
                anchors.fill: parent
                Keys.forwardTo: bare.vimForward
                Keys.onEscapePressed: bare.log = bare.log.concat(["panel Esc"])
                Keys.onReturnPressed: bare.log = bare.log.concat(["panel Enter"])
                Keys.onDownPressed: bare.log = bare.log.concat(["panel Down"])
            }
        }
    }

    Panels.AppLauncher { id: launcher; closeOnFocusLoss: false }
    Panels.SettingsWindow { id: settings; closeOnFocusLoss: false }
    Panels.ClipboardPanel { id: clip; closeOnFocusLoss: false }
    Panels.PowerMenu { id: power; closeOnFocusLoss: false }
    Panels.NotepadPanel { id: notepad; closeOnFocusLoss: false }
    Panels.ThemePicker { id: themePicker; closeOnFocusLoss: false }

    /// TestCase from QtTest, made at run time so a missing module only skips the real-key part.
    property var tc: null
    function makeTestCase() {
        try {
            tc = Qt.createQmlObject('import QtTest; TestCase { when: false; name: "vimkeys" }', bare.contentItem);
        } catch (error) {
            console.warn("  skip: real key events (QtTest QML module not installed: " + String(error).split("\n")[0] + ")");
        }
    }
    /// Make `panel` the focus window and put the TestCase in it (keyClick goes to the focus window).
    function target(panel) {
        tc.parent = panel.contentItem;
        panel.contentItem.Window.window.requestActivate();
    }
    function key(k, modifiers) { tc.keyClick(k, modifiers ?? Qt.NoModifier); }
    function type(s) { for (const c of s) tc.keyClick(c); }
    function find(item, test) {
        if (!item) return null;
        if (test(item)) return item;
        for (const child of (item.children ?? [])) { const hit = find(child, test); if (hit) return hit; }
        return null;
    }
    function settingsSearch() { return find(settings.contentItem, i => i.objectName === "settingsSearch"); }
    function focusedText(panel) { const item = panel.contentItem.Window.activeFocusItem; return item?.text ?? null; }
    function launcherSearch() { return find(launcher.contentItem, i => i.text !== undefined && i.cursorPosition !== undefined); }
    readonly property bool normal: Services.KeyMode.mode === "normal"

    property int step: 0
    property var steps: [
        function () {
            console.warn("— translate()");
            const r = tr(Qt.Key_J, "j");
            check(r.action === "step" && r.dx === 0 && r.dy === 1 && r.dir === 0 && r.pending === "", "j: step down, all five fields");
            check(tr(Qt.Key_K, "k").dy === -1 && tr(Qt.Key_H, "h").dx === -1 && tr(Qt.Key_L, "l").dx === 1, "k up, h left, l right");
            check(tr(Qt.Key_G, "g").action === "pending" && tr(Qt.Key_G, "g").pending === "g", "a lone g waits");
            check(tr(Qt.Key_G, "g", 0, "normal", "g").action === "edge" && tr(Qt.Key_G, "g", 0, "normal", "g").dir === -1, "gg: first");
            check(tr(Qt.Key_G, "G", Qt.ShiftModifier).action === "edge" && tr(Qt.Key_G, "G", Qt.ShiftModifier).dir === 1, "G: last");
            check(tr(Qt.Key_J, "j", 0, "normal", "g").action === "step" && tr(Qt.Key_J, "j", 0, "normal", "g").pending === "", "g then j: the j, prefix gone");
            check(tr(Qt.Key_D, "\u0004", Qt.ControlModifier).action === "halfPage" && tr(Qt.Key_D, "\u0004", Qt.ControlModifier).dir === 1, "Ctrl+d: half page down");
            check(tr(Qt.Key_U, "\u0015", Qt.ControlModifier).dir === -1, "Ctrl+u: half page up");
            check(tr(Qt.Key_H, "\b", Qt.ControlModifier).action === "toSidebar", "Ctrl+h: to the sidebar");
            check(tr(Qt.Key_1, "1", Qt.ControlModifier).action === "pass" && tr(Qt.Key_J, "j", Qt.AltModifier).action === "pass", "other Ctrl, Alt: pass");
            check(tr(Qt.Key_Slash, "/").action === "search" && tr(Qt.Key_Q, "q").action === "close", "/ search, q close");
            check(tr(Qt.Key_I, "i").action === "other", "i is not bound (just another letter)");
            check(tr(Qt.Key_Return, "\r").action === "activate" && tr(Qt.Key_Enter, "\r", Qt.KeypadModifier).action === "activate", "Enter (and keypad Enter) in NORMAL: activate");
            check(tr(Qt.Key_Escape, "\u001b").action === "pass", "Esc in NORMAL: the panel's own Esc");
            check(tr(Qt.Key_Backspace, "\b").action === "swallow", "Backspace in NORMAL: nothing");
            check(tr(Qt.Key_X, "x").action === "other" && tr(Qt.Key_Space, " ").action === "other", "other printable keys: offered, never typed");
            check(["Up", "Down", "Left", "Right", "Tab", "Delete", "PageDown", "Home"].every(k => tr(Qt["Key_" + k], k === "Tab" ? "\t" : k === "Delete" ? "\u007f" : "").action === "pass"), "arrows, Tab, Delete, PageDown, Home: pass");
            check(tr(Qt.Key_Escape, "\u001b", 0, "insert").action === "leaveInsert", "INSERT: Esc leaves");
            check(tr(Qt.Key_Return, "\r", 0, "insert").action === "leaveInsert", "INSERT: Enter leaves");
            check(tr(Qt.Key_Return, "\r", Qt.ControlModifier, "insert").action === "pass", "INSERT: Ctrl+Enter keeps its meaning");
            check(tr(Qt.Key_Return, "\r", 0, "insert", "", true).action === "pass", "INSERT, multi-line: Enter types");
            check(["j", "q", "/", "g", "x"].every(c => tr(Qt.Key_A, c, 0, "insert").action === "pass") && tr(Qt.Key_D, "", Qt.ControlModifier, "insert").action === "pass", "INSERT: everything else passes");
            check(["Tab", "Delete", "Insert"].every(k => trEd(Qt["Key_" + k], k === "Tab" ? "\t" : k === "Delete" ? "\u007f" : "").action === "swallow")
                  && trEd(Qt.Key_Backtab, "", Qt.ShiftModifier).action === "swallow", "editor NORMAL: Tab, Shift+Tab, Delete, Insert swallowed");
            check(["V", "X", "Z", "K", "Y", "Backspace", "Delete"].every(k => trEd(Qt["Key_" + k], "", Qt.ControlModifier).action === "swallow")
                  && trEd(Qt.Key_Insert, "", Qt.ShiftModifier).action === "swallow" && trEd(Qt.Key_X, "x", Qt.AltModifier).action === "swallow",
                  "editor NORMAL: Ctrl+V/X/Z/K/Y/Backspace/Delete, Shift+Insert, Alt+x swallowed");
            check(["Up", "Down", "Left", "Right", "Home", "End", "PageUp", "PageDown", "Escape", "Shift"].every(k => trEd(Qt["Key_" + k], "").action === "pass")
                  && ["S", "C", "A"].every(k => trEd(Qt["Key_" + k], "", Qt.ControlModifier).action === "pass")
                  && trEd(Qt.Key_Left, "", Qt.ShiftModifier | Qt.ControlModifier).action === "pass",
                  "editor NORMAL: arrows, Home/End, PageUp/Down, Esc, Ctrl+S/C/A pass (they don't edit)");
            check(trEd(Qt.Key_J, "j").action === "step" && trEd(Qt.Key_Return, "\r").action === "activate"
                  && trEd(Qt.Key_D, "\u0004", Qt.ControlModifier).action === "halfPage" && trEd(Qt.Key_X, "x").action === "other",
                  "editor NORMAL: the vim map is unchanged");
            check(tr(Qt.Key_Tab, "\t", 0, "insert", "", true, true).action === "pass", "editor INSERT: Tab types");
            check(Vim.halfRows(300, 30) === 5 && Vim.halfRows(10, 30) === 1 && Vim.halfRows(100, 0) === 50, "halfRows: half the rows that fit, at least one");
            // kix's Screenshots page: stops at 0/244/294/338/660, a 636 px view.
            rowTops = [0, 244, 294, 338, 660, 700, 980, 1300];
            halfNav.refresh();
            let trip = halfPageRoundTrips();
            check(halfNav.stopCount === 8 && trip === "", "uneven rows: Ctrl+d then Ctrl+u comes back, >= 1 row (" + trip + ")");
            rowTops = Array.from({ length: 30 }, (_, i) => i * 40);
            halfNav.refresh();
            halfNav.setCursor(0);
            halfNav.halfPage(1);
            trip = halfPageRoundTrips();
            check(halfNav.halfPageStops() === 7 && trip === "", "40 px rows, 636 px view: 7 rows each way, symmetric (" + halfNav.halfPageStops() + " " + trip + ")");
            rowTops = [0];
            halfNav.refresh();
            halfNav.setCursor(0);
            halfNav.halfPage(1);
            check(halfNav.cursorIndex === 0, "one row: Ctrl+d stays");
        },
        function () {
            console.warn("— KeyMode");
            const K = Services.KeyMode;
            check(!K.isEditable(null) && !K.isEditable(undefined), "isEditable: null → false");
            check(K.isEditable(bareInput), "a TextInput is editable");
            bareInput.readOnly = true;
            check(!K.isEditable(bareInput), "…not while read-only");
            bareInput.readOnly = false;
            bareInput.enabled = false;
            check(!K.isEditable(bareInput), "…nor disabled");
            bareInput.enabled = true;
            check(!K.isEditable(settings.contentItem), "an item without a text cursor isn't");
            K.claim(fakeHost, "normal");
            K.syncFocus(bare, true);
            check(K.mode === "normal", "syncFocus from a panel that doesn't own the mode: no-op");
            K.syncFocus(fakeHost, true);
            check(K.mode === "insert", "syncFocus(owner, true): INSERT");
            K.syncFocus(fakeHost, false);
            check(K.mode === "normal", "syncFocus(owner, false): NORMAL");
            check(Services.Settings.shellVimMode === false && bare.vimForward.length === 0, "vim mode starts off: nothing is forwarded");
            Services.Settings.shellVimMode = true;
            check(K.enabled && bare.vimForward.length === 1, "on: the panel forwards to its VimKeys");
        },
        function () {
            console.warn("— VimKeys (key objects)");
            const K = Services.KeyMode;
            K.claim(fakeHost, "normal");
            fakeHost.calls = [];
            check(send(vk, Qt.Key_J, "j") && fakeHost.calls.join() === "step 0,1", "j → vimStep(0, 1), accepted");
            check(send(vk, Qt.Key_L, "l") && fakeHost.calls[1] === "step 1,0", "l → vimStep(1, 0)");
            fakeHost.calls = [];
            check(send(vk, Qt.Key_X, "x") && fakeHost.calls.join() === "other x", "x: offered to vimOtherKey, swallowed though declined");
            check(send(vk, Qt.Key_Backspace, "\b"), "Backspace: swallowed");
            check(!send(vk, Qt.Key_Down, ""), "Down: passes");
            fakeHost.calls = [];
            check(send(vk, Qt.Key_D, "\u0004", Qt.ControlModifier) && send(vk, Qt.Key_U, "\u0015", Qt.ControlModifier)
                  && fakeHost.calls.join() === "half 1,half -1", "Ctrl+d / Ctrl+u → vimHalfPage(±1)");
            fakeHost.calls = [];
            check(send(vk, Qt.Key_G, "G", Qt.ShiftModifier) && fakeHost.calls.join() === "edge 1", "G → vimEdge(1)");
            fakeHost.calls = [];
            check(send(vk, Qt.Key_G, "g") && vk.pending === "g" && fakeHost.calls.length === 0, "g: accepted, waiting");
            send(vk, Qt.Key_G, "g");
            check(fakeHost.calls.join() === "edge -1" && vk.pending === "", "gg → vimEdge(-1)");
            fakeHost.calls = [];
            send(vk, Qt.Key_G, "g");
            send(vk, Qt.Key_J, "j");
            check(fakeHost.calls.join() === "step 0,1" && vk.pending === "", "g then j: just the j");
            fakeHost.calls = [];
            send(vk, Qt.Key_G, "g");    // the next step checks the timeout cleared it
        },
        function () {
            check(vk.pending === "", "the g prefix times out (prefixTimeoutMs)");
            send(vk, Qt.Key_G, "g");
            check(fakeHost.calls.length === 0 && vk.pending === "g", "…so a late g starts a new prefix, no gg");
            send(vk, Qt.Key_Escape, "\u001b");
            const K = Services.KeyMode;
            fakeHost.calls = [];
            check(!send(vk, Qt.Key_Return, "\r") && fakeHost.calls.join() === "activate", "Enter: offered to vimActivate, passes when declined");
            fakeHost.activateResult = true;
            check(send(vk, Qt.Key_Return, "\r"), "…accepted when vimActivate takes it");
            fakeHost.activateResult = false;
            check(send(vk, Qt.Key_Slash, "/") && K.mode === "insert", "/ (explicit panel): INSERT");
            check(!send(vk, Qt.Key_A, "a") && !send(vk, Qt.Key_J, "j") && !send(vk, Qt.Key_Q, "q"), "INSERT: letters pass (they type)");
            fakeHost.calls = [];
            check(send(vk, Qt.Key_Escape, "\u001b") && K.mode === "normal" && fakeHost.calls.join() === "leave", "Esc in INSERT: NORMAL, vimLeaveInsert, not the panel's Esc");
            send(vk, Qt.Key_Slash, "/");
            check(send(vk, Qt.Key_Return, "\r") && K.mode === "normal", "Enter in INSERT: NORMAL, not the panel's Enter");
            vk.multiline = true;
            send(vk, Qt.Key_Slash, "/");
            check(!send(vk, Qt.Key_Return, "\r") && K.mode === "insert", "multi-line INSERT: Enter passes (a newline)");
            send(vk, Qt.Key_Escape, "\u001b");
            vk.multiline = false;
            fakeHost.keyModel = "focus";
            check(send(vk, Qt.Key_Slash, "/") && K.mode === "normal", "/ without vimSearch on a focus panel: stays NORMAL");
            fakeHost.keyModel = "explicit";
            fakeHost.calls = [];
            check(send(vk, Qt.Key_H, "\b", Qt.ControlModifier) && fakeHost.calls.join() === "sidebar", "Ctrl+h → vimToSidebar");
            const closedBefore = fakeHost.closed;
            check(send(vk, Qt.Key_Q, "q") && fakeHost.closed === closedBefore + 1, "q: host.close()");
            fakeHost.vimPassthrough = true;
            check(!send(vk, Qt.Key_J, "j") && !send(vk, Qt.Key_X, "x"), "vimPassthrough: nothing translated");
            fakeHost.vimPassthrough = false;
            K.claim(bare, "normal");
            check(!send(vk, Qt.Key_J, "j"), "a panel that doesn't own the mode translates nothing");
            K.claim(fakeHost, "normal");
            Services.Settings.shellVimMode = false;
            check(!send(vk, Qt.Key_J, "j") && !send(vk, Qt.Key_X, "x"), "vim mode off: every key passes");
            Services.Settings.shellVimMode = true;
            K.release(fakeHost);
            themePicker.open();
            themePicker.openCreateTheme();
            check(K.modeFor(themePicker) === "insert", "theme picker: the new-theme form is INSERT while open");
            themePicker.creatingTheme = false;
            check(K.modeFor(themePicker) === "normal", "…and NORMAL again when it closes");
            themePicker.close();
            makeTestCase();
        },
        // ─── Real key events ───
        function () {
            if (!tc) { root.step = root.steps.length - 3; return; }   // on to the loose-end check
            console.warn("— real keys: a bare panel with a TextInput");
            bare.open();
        },
        function () {
            target(bare);
            bare.log = [];
            check(bareInput.activeFocus && Services.KeyMode.modeFor(bare) === "normal", "opens in NORMAL with the field focused");
            key(Qt.Key_J);
            check(bare.log.join() === "step 0,1" && bareInput.text === "", "j reaches VimKeys before the TextInput: a step, no text");
            key(Qt.Key_X);
            check(bareInput.text === "", "x in NORMAL doesn't type");
            key(Qt.Key_Down);
            check(bare.log[1] === "panel Down", "Down (not ours) carries on to the panel's handler");
            key(Qt.Key_Return);
            check(bare.log[2] === "panel Enter", "Enter in NORMAL: the panel's Enter");
            type("/ab");
            check(Services.KeyMode.mode === "insert" && bareInput.text === "ab", "/ then typing: INSERT, the field gets the text");
            key(Qt.Key_Return);
            check(normal && bare.log.length === 3 && bareInput.text === "ab", "Enter in INSERT: NORMAL, the panel's Enter didn't run, text kept");
            type("/");
            key(Qt.Key_Escape);
            check(normal && bare.log.length === 3, "Esc in INSERT: NORMAL, not the panel's Esc");
            key(Qt.Key_Escape);
            check(bare.log[3] === "panel Esc", "Esc in NORMAL: the panel's Esc");
            key(Qt.Key_Q);
            check(!bare.isOpen, "q closes");
            Services.Settings.shellVimMode = false;
            bare.log = [];
            bareInput.text = "";
            bare.open();
        },
        function () {
            target(bare);
            type("jq");
            key(Qt.Key_Return);
            check(bareInput.text === "jq" && bare.log.join() === "panel Enter" && bare.isOpen, "vim mode off: letters type, Enter is the panel's, q doesn't close");
            bare.close();
            Services.Settings.shellVimMode = true;
            console.warn("— real keys: the launcher");
            launcher.open();
        },
        function () {
            target(launcher);
            const s = launcherSearch();
            const cols = launcher.appGridColumns;
            check(s !== null && s.activeFocus, "the launcher's search has focus");
            check(launcher.appSelectedIndex === 0 && normal, "opens in NORMAL on the first app");
            type("xyz");
            check(s.text === "", "letters in NORMAL don't type into the search");
            const apps = Services.Apps.entries.length;
            key(Qt.Key_J);
            check(apps <= cols || launcher.appSelectedIndex === cols, "j: a row down (" + launcher.appSelectedIndex + ", " + cols + " columns, " + apps + " apps)");
            type("G");
            check(launcher.appSelectedIndex === Math.max(0, apps - 1), "G: the last app");
            type("gg");
            check(launcher.appSelectedIndex === 0, "gg: the first app");
            key(Qt.Key_L);
            check(launcher.appSelectedIndex === Math.min(1, Math.max(0, apps - 1)), "l: right in the grid");
            type("/zzqqxx");
            check(Services.KeyMode.mode === "insert" && s.text === "zzqqxx", "/ then typing searches");
            key(Qt.Key_Return);
            check(normal && launcher.isOpen && s.text === "zzqqxx", "Enter in INSERT: NORMAL, nothing launched, search kept");
            key(Qt.Key_Escape);
            check(!launcher.isOpen, "Esc in NORMAL: the launcher's own Esc (close)");
            console.warn("— real keys: the Settings window");
            settings.openPage("bar_appearance");
        },
        function () {
            target(settings);
            check(settings.zone === "sidebar" && normal, "Settings opens in the sidebar, NORMAL");
            const pages = settings.visiblePages;
            const at = pages.findIndex(p => p.id === settings.pageId);
            key(Qt.Key_J);
            check(settings.pageId === pages[at + 1].id, "j: the next page (" + settings.pageId + ")");
            key(Qt.Key_K);
            check(settings.pageId === pages[at].id, "k: back");
            type("G");
            check(settings.pageId === pages[pages.length - 1].id, "G: the last page");
            type("gg");
            check(settings.pageId === pages[0].id, "gg: the first page");
            type("xb");
            check(settingsSearch().text === "", "letters in NORMAL don't type into the sidebar search");
            type("/");
            check(settingsSearch().activeFocus && Services.KeyMode.mode === "insert", "/: the sidebar search, INSERT (focus)");
            type("vim");
            check(settingsSearch().text === "vim", "typing searches");
        },
        function () {
            check(settings.pageId === "shell_style", "\"vim\" finds Shell style (" + settings.pageId + ")");
            key(Qt.Key_Escape);
            check(normal && settingsSearch().text === "vim" && settings.isOpen && !settingsSearch().activeFocus,
                  "Esc: NORMAL, the filter stays (" + Services.KeyMode.mode + ", \"" + settingsSearch().text + "\", open " + settings.isOpen + ")");
            type("/");
            key(Qt.Key_Return);
            check(normal && settings.zone === "sidebar", "Enter in the search: NORMAL, still in the sidebar");
            key(Qt.Key_Escape);
            check(settingsSearch().text === "" && settings.isOpen, "Esc in NORMAL: clears the filter first");
            settings.openPage("screenshots");
        },
        function () {
            key(Qt.Key_L);
            check(settings.zone === "page" && settings.pageItem.cursorIndex === 0, "l: into the page, first row");
            key(Qt.Key_J);
            check(settings.pageItem.cursorIndex === 1, "j: the next row");
            key(Qt.Key_K);
            key(Qt.Key_K);
            check(settings.zone === "sidebar", "k past the first row: back to the sidebar");
            key(Qt.Key_L);
            type("G");
            check(settings.pageItem.cursorIndex === settings.pageItem.stopCount - 1, "G: the last row");
            type("gg");
            check(settings.pageItem.cursorIndex === 0, "gg: the first row");
            key(Qt.Key_D, Qt.ControlModifier);
            check(settings.pageItem.cursorIndex > 0, "Ctrl+d: further down (" + settings.pageItem.cursorIndex + ")");
            const down = settings.pageItem.cursorIndex;
            key(Qt.Key_U, Qt.ControlModifier);
            check(settings.pageItem.cursorIndex === 0, "Ctrl+u: back up");
            if (1 + down < settings.pageItem.stopCount) {
                settings.pageItem.setCursor(1);
                key(Qt.Key_D, Qt.ControlModifier);
                key(Qt.Key_U, Qt.ControlModifier);
                check(settings.pageItem.cursorIndex === 1, "Ctrl+d, Ctrl+u from row 1: back to row 1 (" + settings.pageItem.cursorIndex + ")");
            }
            key(Qt.Key_H, Qt.ControlModifier);
            check(settings.zone === "sidebar", "Ctrl+h: to the sidebar");
            key(Qt.Key_L);
            const stops = settings.pageItem.nav.stops;
            const field = stops.findIndex(s => s.item.typeKey !== undefined);
            check(field >= 0, "Screenshots has a text field stop");
            settings.pageItem.setCursor(field);
            key(Qt.Key_Return);
            check(Services.KeyMode.mode === "insert", "Enter on a text field: INSERT");
            key(Qt.Key_Escape);
            check(normal && settings.isOpen && settings.zone === "page", "Esc in the field: NORMAL, the window stays open");
            key(Qt.Key_Return);
            check(Services.KeyMode.mode === "insert", "Enter again: typing");
            key(Qt.Key_Return);
            check(normal && settings.isOpen && settings.zone === "page", "Enter in the field: NORMAL, still on the page");
            key(Qt.Key_Q);
            check(!settings.isOpen, "q closes Settings");
            settings.openPage("colours");
        },
        function () {
            target(settings);
            key(Qt.Key_L);
            check(settings.zone === "page" && settings.pageId === "theme", "the theme page, in the page zone");
            type("/");
            check(Services.KeyMode.mode === "insert" && settings.pageItem.nav.stops[settings.pageItem.cursorIndex]?.item.typeKey !== undefined,
                  "/ in the page: the Colours tab's own search field, typing");
            type("ab");
            check(focusedText(settings) === "ab" && settingsSearch().text === "", "…typing goes there, not to the sidebar search");
            key(Qt.Key_Escape);
            check(normal && settings.isOpen, "Esc: NORMAL");
            settings.close();
            console.warn("— real keys: the clipboard's emoji grid");
            clip.openSection("emoji");
        },
        function () {
            if (clip.current.length < 20) return root.step--;   // the emoji table loads
            target(clip);
            const view = find(clip.contentItem, i => i.cellWidth !== undefined && i.visible && i.count === clip.current.length);
            const cols = Math.max(1, Math.floor(view.width / view.cellWidth));
            check(clip.selectedIndex === 0 && normal, "emoji open in NORMAL on the first");
            key(Qt.Key_L);
            check(clip.selectedIndex === 1, "l: right in the grid");
            key(Qt.Key_J);
            check(clip.selectedIndex === 1 + cols, "j: a row down (" + cols + " columns)");
            key(Qt.Key_H);
            key(Qt.Key_K);
            check(clip.selectedIndex === 0, "h, k: back");
            type("G");
            check(clip.selectedIndex === clip.current.length - 1, "G: the last");
            type("gg");
            check(clip.selectedIndex === 0, "gg: the first");
            key(Qt.Key_D, Qt.ControlModifier);
            check(clip.selectedIndex > 0 && clip.selectedIndex % cols === 0, "Ctrl+d: whole rows down (" + clip.selectedIndex + ")");
            type("smile");
            check(clip.query === "", "letters in NORMAL don't search");
            key(Qt.Key_Q);
            check(!clip.isOpen, "q closes");
            console.warn("— real keys: the power menu");
            power.open();
        },
        function () {
            if (!power.contentItem.Window.window) return root.step--;
            target(power);
            key(Qt.Key_L);
            check(power.selectedButton === 1, "l: the next button");
            key(Qt.Key_J);
            check(power.selectedButton === 2, "j: right too (one row)");
            key(Qt.Key_J);
            check(power.selectedButton === 2, "…stopping at the last");
            type("gg");
            check(power.selectedButton === 0, "gg: the first");
            type("G");
            check(power.selectedButton === 2, "G: the last");
            type("/");
            check(normal, "/: no search here, stays NORMAL");
            key(Qt.Key_Return);
            check(power.pendingAction === "shutdown" && power.selectedButton === 0, "Enter: the menu's own Enter (asks to confirm)");
            type("G");
            check(power.selectedButton === 1, "G while confirming: Yes, the last of two");
            // Never Enter on Yes: that runs the action (shutdown).
            key(Qt.Key_Escape);
            check(power.pendingAction === "" && power.isOpen, "Esc: disarms first, the menu stays");
            key(Qt.Key_Q);
            check(!power.isOpen, "q closes");
            console.warn("— real keys: the notepad");
            notepad.open();
        },
        function () {
            if (!notepad.loaded) return root.step--;
            target(notepad);
            const editor = notepad.contentItem.Window.activeFocusItem;
            editor.text = "";
            type("abc");
            check(editor.text === "" && normal, "NORMAL: letters don't type into the note");
            key(Qt.Key_Return);
            check(Services.KeyMode.mode === "insert" && editor.text === "", "Enter in NORMAL: INSERT, no newline");
            type("ab");
            key(Qt.Key_Return);
            type("cd");
            check(editor.text === "ab\ncd" && Services.KeyMode.mode === "insert", "INSERT: Enter types a newline, stays INSERT");
            key(Qt.Key_Escape);
            check(normal && notepad.isOpen, "Esc: NORMAL, the note stays open");
            editor.selectAll();
            editor.copy();   // something for Ctrl+V to paste
            editor.cursorPosition = 5;
            for (const [k, mods] of [[Qt.Key_Tab], [Qt.Key_Delete], [Qt.Key_Backspace], [Qt.Key_V, Qt.ControlModifier],
                                      [Qt.Key_X, Qt.ControlModifier], [Qt.Key_Z, Qt.ControlModifier], [Qt.Key_K, Qt.ControlModifier]])
                key(k, mods);
            check(editor.text === "ab\ncd" && normal && editor.cursorPosition === 5,
                  "NORMAL: Tab, Delete, Backspace, Ctrl+V/X/Z/K don't edit (\"" + editor.text + "\")");
            editor.cursorPosition = 0;
            key(Qt.Key_Delete);
            check(editor.text === "ab\ncd", "NORMAL: Delete at the start doesn't edit either");
            key(Qt.Key_Right);
            key(Qt.Key_Right);
            check(editor.cursorPosition === 2, "NORMAL: arrows still move the caret");
            key(Qt.Key_Return);
            check(editor.text === "ab\ncd" && Services.KeyMode.mode === "insert", "Enter in NORMAL: INSERT, the text unchanged");
            key(Qt.Key_Escape);
            editor.cursorPosition = 5;
            key(Qt.Key_K);
            check(editor.cursorPosition === 2, "k: a line up, same column (" + editor.cursorPosition + ")");
            key(Qt.Key_H);
            check(editor.cursorPosition === 1, "h: a character left");
            type("G");
            check(editor.cursorPosition === 5, "G: the end");
            type("gg");
            check(editor.cursorPosition === 0, "gg: the start");
            key(Qt.Key_J);
            check(editor.cursorPosition === 3, "j: a line down (" + editor.cursorPosition + ")");
            editor.text = "";
            key(Qt.Key_Escape);
            check(!notepad.isOpen, "Esc in NORMAL: closes as before");
            Services.Settings.shellVimMode = false;
            settings.openPage("bar_appearance");
        },
        function () {
            target(settings);
            type("xb");
            check(settingsSearch().text === "xb", "vim mode off: typing in the sidebar searches as before");
            key(Qt.Key_Escape);
            key(Qt.Key_Escape);
            check(!settings.isOpen, "…and Esc clears, then closes");
        },
        // ─── Loose end: Enter from a search that scrolled to a section ───
        function () {
            console.warn("— entering a page scrolled to a section");
            settings.openPage("desktop_appearance");
        },
        function () {
            const page = settings.pageItem;
            const card = page.entryItem;
            check(card !== null && card.title === "Desktop icons & cursor", "the Fonts page jumped to its desktop part");
            const scrolled = page.contentY;
            settings.enterPage();
            const row = page.nav.stops[page.cursorIndex]?.item;
            const inCard = row && card && row.mapToItem(card, 0, 0).y >= 0 && row.mapToItem(card, 0, 0).y < card.height;
            check(page.cursorIndex > 0 && inCard && page.contentY >= scrolled,
                  "Enter lands on that part's first row, no scroll back up (cursor " + page.cursorIndex + ", contentY "
                  + scrolled + " → " + page.contentY + ")");
            check(page.entryItem === null, "…once: the hint is used up");
            settings.leavePage();
            settings.enterPage();
            check(page.cursorIndex === 0, "entering again starts at the top as before");
            settings.close();
        },
        function () {
            console.warn(failures === 0 ? "RESULT: all vimkeys tests passed" : "RESULT: " + failures + " vimkeys test(s) FAILED");
            poll.stop();
        }
    ]

    Timer {
        id: poll
        interval: 250
        running: true
        property int ticks: 0
        onTriggered: {
            if (++ticks > 120) { console.warn("RESULT: vimkeys tests FAILED — timed out at step " + root.step); stop(); return; }
            try {
                // QtTest key delivery processes events. Schedule the next step only after this one returns.
                root.steps[root.step++]();
                if (root.step < root.steps.length) restart();
            }
            catch (error) { console.warn("RESULT: vimkeys tests FAILED with " + error + " at step " + (root.step - 1)); stop(); }
        }
    }
}
