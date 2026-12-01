.pragma library

// What a click or scroll on a bar widget does: the value of an `action`
// option row (services/WidgetCatalog.qml header). Pure: no QML, no running.
// components/bar/WidgetActions.qml runs a value; the widget options editor
// describes one (the preview never runs it).
//
// A value is one flat string, so settings.json stays readable:
//   "none"            nothing
//   "<id>"            one of the widget's own `builtins` (e.g. "calendar")
//   "panel:<name>"    a shell panel, one of PANELS (a Services.Actions signal)
//   "page:<id>"       a Settings page (an id or alias in services/SettingsTabs.qml)
//   "cmd:<command>"   a shell command, run as you through `sh -c`; for the
//                     scroll gesture `{dir}` becomes "up" or "down"
// "builtin:<id>" and "settings:<id>" are read too (older spelling), and
// written back in the forms above.

/// Shell panels an action may open: `value` is the Services.Actions signal.
var PANELS = [
    { value: "launcher", label: "App launcher" },
    { value: "clipboard", label: "Clipboard" },
    { value: "clipimages", label: "Copied images" },
    { value: "windowswitcher", label: "Window switcher" },
    { value: "powermenu", label: "Power menu" },
    { value: "wallpaper", label: "Wallpapers" },
    { value: "themePicker", label: "Quick theme" },
    { value: "settings", label: "Settings" },
    { value: "screenshot", label: "Screenshot" },
    { value: "weather", label: "Weather" },
    { value: "emoji", label: "Emoji" },
    { value: "processes", label: "Processes" },
    { value: "keybinds", label: "Keyboard shortcuts" },
    { value: "notepad", label: "Notepad" }
];

/// The kinds, in the order the editor's dropdown offers them.
var KINDS = ["none", "builtin", "panel", "page", "cmd"];

var GESTURES = ["left", "middle", "right", "scroll", "doubleLeft"];

var BUILTIN_ID = /^[A-Za-z][A-Za-z0-9_-]*$/;

/// value → { kind, arg }. kind ∈ KINDS, or "invalid" (arg = the raw value)
/// for a string none of the forms match. Empty / missing → none.
function parse(value) {
    if (value === undefined || value === null)
        return { kind: "none", arg: "" };
    var s = String(value);
    if (s === "" || s === "none")
        return { kind: "none", arg: "" };
    var colon = s.indexOf(":");
    if (colon > 0) {
        var prefix = s.slice(0, colon);
        var arg = s.slice(colon + 1);
        switch (prefix) {
        case "cmd": return arg.trim() ? { kind: "cmd", arg: arg } : { kind: "none", arg: "" };
        case "panel": return { kind: "panel", arg: arg };
        case "page":
        case "settings": return { kind: "page", arg: arg };
        case "builtin": return { kind: "builtin", arg: arg };
        }
    }
    if (BUILTIN_ID.test(s))
        return { kind: "builtin", arg: s };
    return { kind: "invalid", arg: s };
}

/// { kind, arg } (or kind, arg) → the stored string.
function format(kind, arg) {
    switch (kind) {
    case "builtin": return String(arg);
    case "panel": return "panel:" + arg;
    case "page": return "page:" + arg;
    case "cmd": return String(arg).trim() ? "cmd:" + arg : "none";
    default: return "none";
    }
}

/// The canonical spelling of a value ("builtin:x" → "x", "settings:y" → "page:y").
function normalize(value) {
    var p = parse(value);
    return p.kind === "invalid" ? String(value) : format(p.kind, p.arg);
}

/// A legacy plain command string (Custom's `onClick`) → an action value.
function fromLegacy(str) {
    var s = String(str ?? "");
    return s.trim() ? "cmd:" + s : "none";
}

/// Whether `value` parses and, for builtins, names one of `builtins`
/// ([{ value, label }]; omitted = any id is accepted).
function isValid(value, builtins) {
    var p = parse(value);
    if (p.kind === "invalid")
        return false;
    if (p.kind === "panel")
        return PANELS.some(function (panel) { return panel.value === p.arg; });
    if (p.kind === "builtin" && builtins)
        return builtins.some(function (b) { return b.value === p.arg; });
    return true;
}

function panelLabel(name) {
    for (var i = 0; i < PANELS.length; i++)
        if (PANELS[i].value === name)
            return PANELS[i].label;
    return name;
}

/// One plain line for what `value` does: "Show the calendar", "Nothing",
/// "Open Clipboard", "Open Settings → Bar", "Run notify-send hi".
/// `builtins`: [{ value, label }]; `pageTitle`: optional function(id) → title.
function describe(value, builtins, pageTitle) {
    var p = parse(value);
    switch (p.kind) {
    case "none": return "Nothing";
    case "builtin":
        for (var i = 0; i < (builtins ?? []).length; i++)
            if (builtins[i].value === p.arg)
                return builtins[i].label;
        return p.arg;
    case "panel": return "Open " + panelLabel(p.arg);
    case "page": return "Open Settings \u2192 " + (pageTitle ? pageTitle(p.arg) || p.arg : p.arg);
    case "cmd": return "Run " + p.arg;
    default: return "Unknown action \u201c" + p.arg + "\u201d";
    }
}

/// The shell command for a cmd value, `{dir}` filled for scroll gestures;
/// "" for any other kind.
function commandFor(value, dir) {
    var p = parse(value);
    if (p.kind !== "cmd")
        return "";
    return dir ? p.arg.replace(/\{dir\}/g, dir) : p.arg;
}
