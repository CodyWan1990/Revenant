.pragma library

const idPattern = /^[A-Za-z0-9][A-Za-z0-9_-]*$/;
const reserved = ["color", "iconSet", "id", "style", "surface", "type"];
const rowTypes = ["bool", "text", "note", "csv", "int", "float", "preset", "choice", "enum", "palette", "multi",
                  "format", "parts", "threshold", "action"];
const levels = ["warn", "high", "crit"];

function object(value) {
    return value !== null && typeof value === "object" && !Array.isArray(value);
}

function own(value, key) {
    return Object.prototype.hasOwnProperty.call(value, key);
}

function field(value, key, fallback) {
    return own(value, key) ? value[key] : fallback;
}

function requireThat(ok, message) {
    if (!ok) throw new Error(message);
}

function equal(a, b) {
    if (a === b) return true;
    if (!(Array.isArray(a) && Array.isArray(b)) && !(object(a) && object(b))) return false;
    const keys = Object.keys(a);
    return keys.length === Object.keys(b).length && keys.every(key => own(b, key) && equal(a[key], b[key]));
}

function normalizeFallback(row, where) {
    if (!own(row, "default")) return;
    requireThat(!own(row, "fallback") || equal(row.fallback, row.default),
                where + ': give "default" or "fallback", not both');
    row.fallback = row.default;
    delete row.default;
}

function checkKey(key, where, seen) {
    requireThat(typeof key === "string" && key.length, where + ': needs a "key"');
    requireThat(!reserved.includes(key), where + ': key "' + key + '" is reserved (' + reserved.join(", ") + ")");
    requireThat(!seen.has(key), where + ': key "' + key + '" is used twice');
    seen.add(key);
}

function checkRow(row, where, seen) {
    requireThat(object(row), where + " must be an object");
    if (own(row, "group"))
        requireThat(["main", "appearance", "actions", "advanced"].includes(row.group),
                    where + ": group must be one of actions, advanced, appearance, main");
    if (own(row, "advanced"))
        requireThat(typeof row.advanced === "boolean", where + ": advanced must be true or false");
    if (own(row, "section")) return;

    normalizeFallback(row, where);
    const kind = row.type;
    requireThat(rowTypes.includes(kind), where + ": type must be one of " + rowTypes.join(", "));
    const cond = field(row, "showIf", null);
    requireThat(cond === null || typeof cond === "string" || (object(cond) && typeof cond.key === "string"
        && (own(cond, "is") || Array.isArray(cond.in) || own(cond, "not") || own(cond, "has"))),
        where + ': showIf must be "key", "!key" or {"key", "is" | "in" | "not" | "has"}');
    if (kind === "note") return;

    for (const key of ["label", "unit", "suffix"])
        requireThat(typeof field(row, key, "") === "string", where + ": " + key + " must be text");
    if (own(row, "resettable"))
        requireThat(typeof row.resettable === "boolean", where + ": resettable must be true or false");
    if (own(row, "presets"))
        requireThat(Array.isArray(row.presets) && row.presets.every(p => object(p) && own(p, "value")),
                    where + ': presets must be a list of {"value", "label"}');

    const store = field(row, "store", "keys");
    if (!(kind === "parts" && store === "keys") && kind !== "threshold") checkKey(row.key, where, seen);
    if (["preset", "choice", "enum"].includes(kind))
        requireThat(Array.isArray(row.choices), where + ': a ' + kind + ' row needs "choices"');
    if (kind === "format") {
        requireThat(["template", "qtdate", "strftime"].includes(field(row, "engine", "template")),
                    where + ": engine must be one of qtdate, strftime, template");
        const tokens = field(row, "tokens", []);
        requireThat(Array.isArray(tokens) && tokens.every(t => object(t) && typeof t.token === "string"),
                    where + ': tokens must be a list of {"token": "…"}');
    }
    if (kind === "parts") {
        requireThat(["keys", "array"].includes(store), where + ': store must be "keys" or "array"');
        requireThat(Array.isArray(row.parts) && row.parts.length, where + ': a parts row needs a non-empty "parts" list');
        row.parts.forEach((part, index) => {
            const location = where + ".parts[" + index + "]";
            requireThat(object(part), location + " must be an object");
            normalizeFallback(part, location);
            if (store === "keys") checkKey(part.key, location, seen);
            else requireThat(own(part, "value"), location + ': needs a "value"');
        });
    }
    if (kind === "threshold") {
        requireThat(object(row.keys) && Object.keys(row.keys).length >= 2
            && Object.keys(row.keys).every(key => levels.includes(key)),
            where + ": keys must give 2 or 3 of " + levels.join(", "));
        for (const level of levels)
            if (own(row.keys, level)) checkKey(row.keys[level], where + ".keys." + level, seen);
        requireThat(["up", "down"].includes(field(row, "direction", "up")),
                    where + ': direction must be "up" or "down"');
    }
    if (kind === "action") {
        requireThat(["left", "middle", "right", "scroll", "doubleLeft"].includes(row.gesture),
                    where + ": gesture must be left, middle, right, scroll or doubleLeft");
        if (own(row, "fallback")) {
            const value = row.fallback;
            requireThat(typeof value === "string" && (value === "" || /^[A-Za-z][A-Za-z0-9_-]*$/.test(value)
                || /^(cmd|panel|page|settings|builtin):/.test(value)),
                where + ': fallback must be "none", a builtin id or start with cmd:, panel: or page:');
        }
    }
}

function parse(id, text) {
    requireThat(idPattern.test(id), "folder name must be letters, digits, - or _");
    const spec = JSON.parse(text);
    requireThat(object(spec), "must be an object");
    for (const key of ["name", "icon", "about", "previewSample", "clickHint"])
        requireThat(typeof field(spec, key, "") === "string", key + " must be text");

    const options = field(spec, "options", []);
    requireThat(Array.isArray(options), "options must be a list");
    const seen = new Set();
    options.forEach((row, i) => checkRow(row, "options[" + i + "]", seen));

    const preview = field(spec, "preview", "drawn");
    requireThat(["live", "sample", "drawn"].includes(preview), "preview must be one of drawn, live, sample");
    const look = field(spec, "look", {});
    requireThat(object(look) && Object.keys(look).every(key =>
        ["surface", "decoration", "color", "icon"].includes(key) && typeof look[key] === "boolean"),
        "look must map color, decoration, icon, surface to true or false");

    const entry = { type: "user:" + id, id, name: spec.name || id, icon: spec.icon || "", about: spec.about || "",
                    options, preview };
    for (const key of ["previewSample", "clickHint", "look"])
        if (own(spec, key)) entry[key] = spec[key];
    return entry;
}
