import QtQuick
import Quickshell
import "../../../services" as Services
import "../../../lib/ClickAction.js" as ClickAction
import "../.." as Components

/// Control for an `action` option row: what one gesture (spec.gesture) on
/// the widget does. value = an action string (lib/ClickAction.js: "none",
/// a builtin id, "panel:<name>", "page:<id>", "cmd:<command>"); emits the
/// new string, or undefined for "Default" (the row's fallback applies).
/// Draws the control only; the label comes from the host.
///
/// [ what ▾ ] then, for "Open a panel…" / "Open a Settings page…", a second
/// dropdown, and for "Run a command…" a command field with "Run it now".
/// Composite: the kind dropdown, the argument, Run it now (commands only).
Column {
    id: root
    width: parent ? parent.width : 0
    spacing: Services.Ui.spaceXs

    property var spec: ({})
    property var value: undefined
    signal valueEdited(var value)

    /// Kinds the dropdown offers: spec.allow (none | builtin | panel | page |
    /// command), all by default.
    readonly property var allow: spec.allow ?? ["none", "builtin", "panel", "page", "command"]
    readonly property var parsed: ClickAction.parse(value)
    readonly property bool isDefault: ClickAction.normalize(value) === ClickAction.normalize(spec.fallback)
    /// A kind picked whose argument isn't chosen yet ("panel", "page",
    /// "cmd"); "" = follow the value.
    property string pendingKind: ""
    readonly property string kind: pendingKind !== "" ? pendingKind : parsed.kind
    readonly property bool wantsArg: kind === "panel" || kind === "page" || kind === "cmd"

    function pageTitle(id) { return Services.SettingsTabs.pageById(id)?.text ?? ""; }
    readonly property var pages: Services.SettingsTabs.pages.map(p => ({ value: p.id, label: p.text }))

    /// Kind dropdown entries: value → label. The default's own entry is left
    /// out: "Default (…)" stands for it.
    readonly property var entries: {
        const fallback = ClickAction.normalize(spec.fallback);
        const out = [{ value: "__default", label: "Default (" + ClickAction.describe(spec.fallback, spec.builtins, pageTitle) + ")" }];
        if (allow.includes("none") && fallback !== "none")
            out.push({ value: "none", label: "Nothing" });
        if (allow.includes("builtin"))
            for (const b of spec.builtins ?? [])
                if (b.value !== fallback)
                    out.push({ value: b.value, label: b.label });
        if (allow.includes("panel"))
            out.push({ value: "__panel", label: "Open a panel\u2026" });
        if (allow.includes("page"))
            out.push({ value: "__page", label: "Open a Settings page\u2026" });
        if (allow.includes("command") || allow.includes("cmd"))
            out.push({ value: "__cmd", label: "Run a command\u2026" });
        return out;
    }
    readonly property string current: pendingKind !== "" ? "__" + pendingKind
        : isDefault ? "__default"
        : parsed.kind === "panel" ? "__panel" : parsed.kind === "page" ? "__page"
        : parsed.kind === "cmd" ? "__cmd" : ClickAction.normalize(value)

    function pick(entry) {
        if (entry === "__panel" || entry === "__page" || entry === "__cmd") {
            const k = entry.slice(2);
            pendingKind = parsed.kind === k ? "" : k;
            return;
        }
        pendingKind = "";
        root.valueEdited(entry === "__default" ? undefined : entry);
    }
    function setArg(kind, arg) {
        pendingKind = "";
        root.valueEdited(ClickAction.format(kind, arg));
    }
    /// The command a value runs, "" for other kinds. Parsed here, not read
    /// from `parsed`: in onValueChanged that binding may not have caught up.
    function commandOf(v) {
        const action = ClickAction.parse(v);
        return action.kind === "cmd" ? action.arg : "";
    }
    onValueChanged: if (!command.editing) command.text = commandOf(value)

    // ─── Composite cursor contract: kind · argument · Run it now ───
    property int cursorIndex: -1
    readonly property int selectableCount: 1 + (wantsArg ? 1 : 0) + (kind === "cmd" ? 1 : 0)
    function argControl() { return kind === "panel" ? panelPick : kind === "page" ? pagePick : command; }
    function activateAt(i) {
        if (i === 0) dropdown.keyActivate();
        else if (i === 1) argControl().keyActivate();
        else if (i === 2) tryButton.keyActivate();
    }
    function adjustAt(i, delta) {
        if (i === 0) dropdown.keyAdjust(delta);
        else if (i === 1 && kind !== "cmd") argControl().keyAdjust(delta);
    }

    Components.StyledDropdown {
        id: dropdown
        width: parent.width
        labelWidth: 0
        cursor: root.cursorIndex === 0
        model: root.entries.map(e => e.value)
        labels: root.entries.reduce((map, e) => Object.assign(map, { [e.value]: e.label }), {})
        currentValue: root.current
        onSelected: value => root.pick(value)
    }

    Components.StyledDropdown {
        id: panelPick
        width: parent.width
        visible: root.kind === "panel"
        labelWidth: 0
        filterable: true
        placeholder: "Choose a panel"
        cursor: root.cursorIndex === 1 && visible
        model: ClickAction.PANELS.map(p => p.value)
        labels: ClickAction.PANELS.reduce((map, p) => Object.assign(map, { [p.value]: p.label }), {})
        currentValue: root.parsed.kind === "panel" ? root.parsed.arg : ""
        onSelected: value => root.setArg("panel", value)
    }

    Components.StyledDropdown {
        id: pagePick
        width: parent.width
        visible: root.kind === "page"
        labelWidth: 0
        filterable: true
        placeholder: "Choose a page"
        cursor: root.cursorIndex === 1 && visible
        model: root.pages.map(p => p.value)
        labels: root.pages.reduce((map, p) => Object.assign(map, { [p.value]: p.label }), {})
        currentValue: root.parsed.kind === "page" ? root.parsed.arg : ""
        onSelected: value => root.setArg("page", value)
    }

    Row {
        width: parent.width
        spacing: Services.Ui.spaceSm
        visible: root.kind === "cmd"

        Components.SettingField {
            id: command
            width: parent.width - tryButton.width - parent.spacing
            cursor: root.cursorIndex === 1 && root.kind === "cmd"
            placeholder: root.spec.gesture === "scroll" ? "a command; {dir} is up or down" : "a command"
            Component.onCompleted: text = root.commandOf(root.value)
            onEdited: typed => {
                if (typed.trim() !== "")
                    root.setArg("cmd", typed);
            }
        }
        // TryButton's behaviour ("Run it now" → "Ran"); not TryButton itself:
        // components/settings imports these rows, and a cycle back breaks loading.
        Components.TextButton {
            id: tryButton
            text: "Run it now"
            shownText: ran.running ? "Ran" : text
            fontFamily: Services.Ui.uiFont
            enabled: command.text.trim() !== ""
            cursor: root.cursorIndex === 2
            onClicked: {
                Quickshell.execDetached(["sh", "-c",
                    ClickAction.commandFor("cmd:" + command.text, root.spec.gesture === "scroll" ? "up" : "")]);
                ran.restart();
            }
            Timer {
                id: ran
                interval: 1500
            }
        }
    }

    Components.Prose {
        width: parent.width
        visible: root.kind === "cmd"
        text: "Commands run as you, through sh -c." + (root.spec.gesture === "scroll"
            ? " {dir} becomes up or down, the way you scrolled." : "")
        font.pixelSize: Services.Ui.textSmall
    }
}
