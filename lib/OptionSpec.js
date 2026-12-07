.pragma library
.import "ClickAction.js" as ClickAction
.import "Thresholds.js" as Thresholds
.import "Strftime.js" as Strftime

// Option rows of a bar widget type (services/WidgetCatalog.qml header has
// the schema), as the widget options editor and the catalog read them.
// Pure: no QML, nothing saved. The editor edits through valueOf /
// patchFor / resetPatch; WidgetCatalog derives optionKeys from keysOf.
//
// A row is one of:
//   { section: "Title", group? }          a heading (no key)
//   { type: "note", text, showIf? }        text only (no key)
//   { key, type, label, fallback, … }     a keyed row (one stored key)
//   parts (store "keys") / threshold      a row storing several keys
//
// Context `ctx` (optional, for units): { fahrenheit: bool } — °C rows are
// shown in °F when the Weather units are imperial; stored values stay °C.

var GROUPS = [
    { id: "main", title: "Main" },
    { id: "appearance", title: "Appearance" },
    { id: "actions", title: "Click & scroll" },
    { id: "advanced", title: "Advanced" }
];
var GROUP_IDS = ["main", "appearance", "actions", "advanced"];

/// Allowed `unit`s. Word units get a space before them ("12 chars").
var UNITS = ["px", "%", "s", "ms", "min", "\u00b0C", "GB", "\u00d7", "chars", ""];
var WORD_UNITS = ["chars", "s", "min"];

/// Qt date/time format tokens, for `format` rows with engine "qtdate" that
/// list no `tokens` of their own. Samples are for Mon 5 Jan 2026, 15:04:05.
var QT_DATE_TOKENS = [
    { token: "dddd", label: "Weekday", sample: "Monday" },
    { token: "ddd", label: "Weekday, short", sample: "Mon" },
    { token: "d", label: "Day", sample: "5" },
    { token: "dd", label: "Day, 2 digits", sample: "05" },
    { token: "MMMM", label: "Month", sample: "January" },
    { token: "MMM", label: "Month, short", sample: "Jan" },
    { token: "M", label: "Month number", sample: "1" },
    { token: "MM", label: "Month number, 2 digits", sample: "01" },
    { token: "yyyy", label: "Year", sample: "2026" },
    { token: "yy", label: "Year, 2 digits", sample: "26" },
    { token: "h", label: "Hour, 12-hour with AP", sample: "3" },
    { token: "hh", label: "Hour, 12-hour, 2 digits", sample: "03" },
    { token: "H", label: "Hour, 24-hour", sample: "15" },
    { token: "HH", label: "Hour, 24-hour, 2 digits", sample: "15" },
    { token: "mm", label: "Minutes", sample: "04" },
    { token: "ss", label: "Seconds", sample: "05" },
    { token: "AP", label: "AM / PM", sample: "PM" },
    { token: "ap", label: "am / pm", sample: "pm" }
];

var TEMPLATE_TOKEN = /\{(\w+)\}/g;

function isSection(row) { return !!row && row.section !== undefined; }
function isNote(row) { return !!row && row.type === "note"; }

/// A row whose value lives in more than one stored key (or whose row `key`
/// is only a label): parts in "keys" mode, threshold. Their value is an
/// object (see valueOf), and patchFor maps it back to stored keys.
function isMultiKey(row) {
    return !!row && ((row.type === "parts" && row.store !== "array") || row.type === "threshold");
}

/// The stored keys a row owns: [key] for a plain row, each part's key for
/// parts in "keys" mode, each level's key for threshold, [] for sections
/// and notes. (Not legacyKey: an old key survives only if it is declared.)
function keysOf(row) {
    if (!row || isSection(row) || isNote(row))
        return [];
    if (row.type === "parts" && row.store !== "array")
        return (row.parts ?? []).map(function (p) { return p.key; })
            .filter(function (k) { return typeof k === "string" && k !== ""; });
    if (row.type === "threshold")
        return Thresholds.levelsOf(row).map(function (l) { return row.keys[l]; });
    return typeof row.key === "string" && row.key !== "" ? [row.key] : [];
}

/// Every stored key of a list of rows, in order, without repeats.
function allKeys(options) {
    var seen = {}, out = [];
    (options ?? []).forEach(function (row) {
        keysOf(row).forEach(function (k) { if (!seen[k]) { seen[k] = true; out.push(k); } });
    });
    return out;
}

/// The `{name}` tokens a legacy preset's `hint` documents ("{rx} {tx}").
function hintTokens(hint) {
    var out = [], seen = {}, m;
    var re = new RegExp(TEMPLATE_TOKEN.source, "g");
    while ((m = re.exec(String(hint ?? ""))) !== null)
        if (!seen[m[1]]) { seen[m[1]] = true; out.push({ token: m[1], label: "", sample: "" }); }
    return out;
}

/// A legacy `preset` row that is really a template ({tokens} in its hint
/// and a custom field) renders as a `format` row.
function isTemplatePreset(row) {
    return row?.type === "preset" && row.allowCustom !== false && /\{\w+\}/.test(String(row.hint ?? ""));
}

/// Copy a list of option rows into the editor's form (the input is not
/// changed):
///   - `default` → `fallback` (on rows and on parts) when no fallback;
///   - `suffix` ↔ `unit` (each fills the other when missing);
///   - `resettable` defaults to true;
///   - a legacy template `preset` becomes `type: "format"`,
///     `engine: "template"`, tokens from its hint (`legacyType: "preset"`);
///   - `group` is resolved on every row (section rows included):
///       row.group → "advanced" if row.advanced → the group of the nearest
///       section above that set one → "actions" for action rows → "main".
///     A list where no row or section sets `group` or `advanced` puts every
///     row in "main", in its order (today's single Options card).
function normalize(options) {
    var rows = (options ?? []).map(function (row) { return Object.assign({}, row); });
    var grouped = rows.some(function (row) { return row.group !== undefined || row.advanced === true; });
    var sectionGroup = "";
    rows.forEach(function (row) {
        if (row.fallback === undefined && row.default !== undefined)
            row.fallback = row.default;
        if (Array.isArray(row.parts))
            row.parts = row.parts.map(function (p) {
                var part = Object.assign({}, p);
                if (part.fallback === undefined && part.default !== undefined)
                    part.fallback = part.default;
                return part;
            });
        if (row.unit === undefined && row.suffix !== undefined)
            row.unit = row.suffix;
        if (row.suffix === undefined && row.unit !== undefined)
            row.suffix = row.unit;
        row.resettable = row.resettable !== false;
        if (isTemplatePreset(row)) {
            row.legacyType = "preset";
            row.type = "format";
            row.engine = "template";
            if (!row.tokens)
                row.tokens = hintTokens(row.hint).map(function (t) {
                    var sample = row.sampleValues ? row.sampleValues[t.token] : undefined;
                    return sample !== undefined ? Object.assign(t, { sample: String(sample) }) : t;
                });
        }
        if (!grouped) {
            row.group = "main";
            return;
        }
        if (isSection(row)) {
            if (GROUP_IDS.indexOf(row.group) >= 0)
                sectionGroup = row.group;
            else if (row.advanced === true)
                sectionGroup = "advanced";
            row.group = sectionGroup || "main";
            return;
        }
        row.group = GROUP_IDS.indexOf(row.group) >= 0 ? row.group
            : row.advanced === true ? "advanced"
            : sectionGroup ? sectionGroup
            : row.type === "action" ? "actions"
            : "main";
    });
    return rows;
}

/// normalize()d rows → [{ id, title, rows }] in GROUPS order. Hidden rows
/// are left out; a group with nothing but sections and notes is left out.
/// (showIf is not applied here: rows come and go with values, the cards
/// don't.)
function groups(rows) {
    return GROUPS.map(function (g) {
        return { id: g.id, title: g.title, rows: (rows ?? []).filter(function (row) {
            return row.group === g.id && row.hidden !== true;
        }) };
    }).filter(function (g) {
        return g.rows.some(function (row) { return !isSection(row) && !isNote(row); });
    });
}

/// Whether a row shows now. `valueOf(key)` returns a key's current value
/// (saved, else fallback). `hidden` rows never show. showIf forms:
///   "key"                 the value is truthy
///   "!key"                the value is falsy
///   { key, is: v }        equals v
///   { key, in: [v, …] }   is one of them
///   { key, not: v }       anything but v
///   { key, has: v }       a list value (parts "array", multi, csv) holds v
/// An unknown form shows the row.
function visible(row, valueOf) {
    if (!row || row.hidden === true)
        return false;
    var cond = row.showIf;
    if (cond === undefined || cond === null || cond === "")
        return true;
    if (typeof cond === "string")
        return cond.charAt(0) === "!" ? !valueOf(cond.slice(1)) : !!valueOf(cond);
    if (typeof cond === "object" && typeof cond.key === "string") {
        var v = valueOf(cond.key);
        if (cond.is !== undefined) return same(v, cond.is);
        if (Array.isArray(cond.in)) return cond.in.some(function (x) { return same(v, x); });
        if (cond.not !== undefined) return !same(v, cond.not);
        if (cond.has !== undefined)
            return !!v && v.length !== undefined && typeof v !== "string"
                && Array.from(v).some(function (x) { return same(x, cond.has); });
    }
    return true;
}

function same(a, b) {
    if (a === b)
        return true;
    if (a === null || b === null || typeof a !== "object" || typeof b !== "object")
        return false;
    return JSON.stringify(a) === JSON.stringify(b);
}

/// A row's default, in valueOf's shape.
function defaultOf(row) {
    if (row?.type === "parts" && row.store !== "array") {
        var d = {};
        (row.parts ?? []).forEach(function (p) { if (p.key) d[p.key] = p.fallback ?? false; });
        return d;
    }
    if (row?.type === "threshold") {
        var t = {};
        Thresholds.levelsOf(row).forEach(function (l) { t[l] = row.fallback?.[l]; });
        return t;
    }
    return row?.fallback;
}

/// A row's current value for a widget instance:
///   plain row     saved ?? saved legacyKey ?? fallback. For an `action`
///                 row a legacy value (from legacyKey) is a plain command
///                 and reads as "cmd:<it>".
///   parts "keys"  { <partKey>: bool } (each saved ?? the part's fallback)
///   threshold     { warn, high, crit } (Thresholds.read)
function valueOf(instance, row) {
    var inst = instance ?? {};
    if (row?.type === "parts" && row.store !== "array") {
        var d = {};
        (row.parts ?? []).forEach(function (p) { if (p.key) d[p.key] = inst[p.key] ?? p.fallback ?? false; });
        return d;
    }
    if (row?.type === "threshold")
        return Thresholds.read(inst, row);
    if (!row || row.key === undefined)
        return undefined;
    var saved = inst[row.key];
    if (saved !== undefined && saved !== null)
        return saved;
    if (row.legacyKey) {
        var legacy = inst[row.legacyKey];
        if (legacy !== undefined && legacy !== null && legacy !== "")
            return row.type === "action" ? ClickAction.fromLegacy(legacy) : legacy;
    }
    return row.fallback;
}

/// One stored key's value, looked up across a list of rows (a plain row's
/// key, a part's key or a threshold level's key). What
/// WidgetCatalog.valueOf(instance, key) uses.
function valueOfKey(rows, instance, key) {
    var inst = instance ?? {};
    for (var i = 0; i < (rows ?? []).length; i++) {
        var row = rows[i];
        if (keysOf(row).indexOf(key) < 0)
            continue;
        return storedValue(row, key, valueOf(inst, row));
    }
    return inst[key];
}

function storedValue(row, key, value) {
    if (row.type === "parts" && row.store !== "array")
        return value[key];
    if (row.type === "threshold") {
        for (var level in row.keys)
            if (row.keys[level] === key)
                return value[level];
    }
    return value;
}

/// Resolve every stored key in one pass, taking the first row that owns it.
function values(rows, instance) {
    const out = {};
    for (const row of rows) {
        const keys = keysOf(row);
        if (!keys.length) continue;
        const value = valueOf(instance, row);
        for (const key of keys)
            if (!(key in out)) out[key] = storedValue(row, key, value);
    }
    return out;
}

/// A row's value (valueOf's shape) → the patch to save: { <storedKey>: v }.
function patchFor(row, value) {
    var patch = {};
    if (row?.type === "parts" && row.store !== "array") {
        keysOf(row).forEach(function (k) { if (value && value[k] !== undefined) patch[k] = !!value[k]; });
        return patch;
    }
    if (row?.type === "threshold") {
        Thresholds.levelsOf(row).forEach(function (l) {
            if (value && value[l] !== undefined) patch[row.keys[l]] = value[l];
        });
        return patch;
    }
    // A format row that can't be empty: clearing it puts it back to its
    // default (a stored "" would show nothing, or hide a clock part).
    if (row?.type === "format" && !row.allowEmpty && !row.legacyType && value === "") {
        patch[row.key] = undefined;
        return patch;
    }
    if (row?.key !== undefined)
        patch[row.key] = value;
    return patch;
}

/// The patch that puts a row back to its default: every key it owns →
/// undefined (removed on save, so the fallback applies). A `legacyKey` is
/// cleared too, or its old value would show again. {} for a row with
/// `resettable: false`.
function resetPatch(row) {
    var patch = {};
    if (!row || row.resettable === false)
        return patch;
    keysOf(row).forEach(function (k) { patch[k] = undefined; });
    if (row.legacyKey)
        patch[row.legacyKey] = undefined;
    return patch;
}

/// Reset every resettable row of a list (Reset all…).
function resetAllPatch(rows) {
    var patch = {};
    (rows ?? []).forEach(function (row) { Object.assign(patch, resetPatch(row)); });
    return patch;
}

/// Whether the row shows its default (no dot, no ↺). Rows without keys are.
function isDefault(row, instance) {
    return isDefaultValue(row, valueOf(instance, row));
}

/// isDefault for a value the host worked out itself (the separator's width
/// and symbol switch are read through Settings, not straight from the keys).
function isDefaultValue(row, value) {
    if (keysOf(row).length === 0)
        return true;
    return same(value, defaultOf(row));
}

/// Shown unit for a row: `unit` (or `suffix`), °C → °F when ctx.fahrenheit.
function unitOf(row, ctx) {
    var u = row?.unit ?? row?.suffix ?? "";
    return u === "\u00b0C" && ctx?.fahrenheit ? "\u00b0F" : u;
}

/// Stored → shown number: divides by `scale`, converts °C → °F when asked.
function toShown(row, stored, ctx) {
    var v = Number(stored) / (row?.scale ?? 1);
    if ((row?.unit ?? row?.suffix) === "\u00b0C" && ctx?.fahrenheit)
        v = v * 9 / 5 + 32;
    return v;
}

/// Shown → stored number (toShown's inverse), rounded to the row's step
/// for int rows.
function toStored(row, shown, ctx) {
    var v = Number(shown);
    if ((row?.unit ?? row?.suffix) === "\u00b0C" && ctx?.fahrenheit)
        v = (v - 32) * 5 / 9;
    v = v * (row?.scale ?? 1);
    return row?.type === "int" || row?.type === "threshold" ? Math.round(v) : v;
}

/// "12px", "40%", "5 min", "12 chars": number then unit, a space only
/// before word units.
function formatNumber(value, unit, decimals) {
    var n = decimals !== undefined ? Number(value).toFixed(decimals) : String(value);
    if (!unit)
        return n;
    return WORD_UNITS.indexOf(unit) >= 0 ? n + " " + unit : n + unit;
}

function choiceLabel(choices, value) {
    for (var i = 0; i < (choices ?? []).length; i++) {
        var c = choices[i];
        if ((typeof c === "object" ? c.value : c) === value)
            return typeof c === "object" ? c.label : c;
    }
    return undefined;
}

/// The "Default: …" caption text for a row: the default's label where one
/// exists (choice label, "On"/"Off", "12px", the parts that are on, the
/// levels, what the action does), else the raw value; "" for rows without
/// keys.
function describeDefault(row, ctx) {
    if (keysOf(row).length === 0)
        return "";
    var d = defaultOf(row);
    switch (row.type) {
    case "bool":
        return d ? "On" : "Off";
    case "int":
    case "float":
        var preset = choiceLabel(row.presets, d);
        if (preset !== undefined)
            return preset;
        return formatNumber(toShown(row, d, ctx), unitOf(row, ctx), row.type === "float" ? row.decimals ?? 1 : undefined);
    case "threshold":
        return Thresholds.levelsOf(row).map(function (l) {
            return formatNumber(Math.round(toShown(row, d[l], ctx)), "");
        }).join(" / ") + unitOf(row, ctx);
    case "parts":
        var labels = (row.parts ?? []).filter(function (p) {
            return row.store === "array" ? (d ?? []).indexOf(p.value) >= 0 : d[p.key];
        }).map(function (p) { return p.label; });
        return labels.length ? labels.join(", ") : "None";
    case "action":
        return ClickAction.describe(d, row.builtins);
    case "csv":
    case "multi":
        return (d ?? []).length ? (d ?? []).join(", ") : "None";
    }
    if (d === "" && row.emptyLabel)
        return row.emptyLabel;
    var label = choiceLabel(row.choices, d);
    if (label !== undefined)
        return label;
    return d === "" || d === undefined ? "(empty)" : String(d);
}

/// The tokens a `format` row offers: its own `tokens`, else (qtdate) the Qt
/// date table, else [] (a legacy preset's come from normalize()).
function tokensOf(row) {
    if (row?.tokens)
        return row.tokens;
    if (row?.engine === "qtdate")
        return QT_DATE_TOKENS;
    return [];
}

/// `{name}` tokens used in a template value that the row doesn't list
/// (validation). [] for other engines or rows without a token list.
function unknownTokens(row, value) {
    if ((row?.engine ?? "template") !== "template")
        return [];
    var known = tokensOf(row).map(function (t) { return t.token; });
    if (known.length === 0)
        return [];
    var out = [], m;
    var re = new RegExp(TEMPLATE_TOKEN.source, "g");
    while ((m = re.exec(String(value ?? ""))) !== null)
        if (known.indexOf(m[1]) < 0 && out.indexOf(m[1]) < 0)
            out.push(m[1]);
    return out;
}

/// The live example under a `format` row: what `value` looks like.
///   qtdate    Qt.formatDateTime(now, value)
///   strftime  lib/Strftime.js format(value, now)
///   template  `{name}` filled from `values` (the widget's formatValues),
///             else row.sampleValues, else each token's `sample`; an unknown
///             token becomes "" (as Fmt.fill does on the bar)
/// "" for an empty value.
function exampleFor(row, value, now, values) {
    var s = String(value ?? "");
    if (s === "")
        return "";
    var when = now ?? new Date();
    var engine = row?.engine ?? "template";
    if (engine === "qtdate")
        return Qt.formatDateTime(when, s);
    if (engine === "strftime")
        return Strftime.format(s, when);
    var samples = {};
    tokensOf(row).forEach(function (t) { if (t.sample !== undefined) samples[t.token] = t.sample; });
    Object.assign(samples, row?.sampleValues ?? {}, values ?? {});
    return s.replace(new RegExp(TEMPLATE_TOKEN.source, "g"), function (m, k) {
        return samples[k] !== undefined ? String(samples[k]) : "";
    });
}
