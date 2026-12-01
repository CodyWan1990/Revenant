.pragma library

// Warning levels of a `threshold` option row (services/WidgetCatalog.qml
// header): up to three levels, each its own stored key, kept in order.
// Pure: widgets colour a reading with level() + Colors.levelColor(); the
// widget options editor edits them with clampOrdered().
//
//   row.keys      { warn: "<key>", high: "<key>", crit: "<key>" }  (2 or 3 of them)
//   row.fallback  { warn: 60, high: 80, crit: 90 }
//   row.direction "up" (colour once the value reaches a level: CPU, disk, heat)
//               | "down" (once it falls to a level: battery)

/// Level names, mildest first; level() returns their 1-based index.
var LEVELS = ["warn", "high", "crit"];
/// Default palette key per level (row.colors overrides).
var COLORS = { warn: "yellow", high: "orange", crit: "red" };

/// The levels a row declares, mildest first.
function levelsOf(row) {
    var keys = row?.keys ?? {};
    return LEVELS.filter(function (l) { return typeof keys[l] === "string" && keys[l] !== ""; });
}

/// The row's levels for this widget instance: { warn, high, crit } (only the
/// declared ones), saved value else the row's fallback.
function read(instance, row) {
    var out = {};
    var fallback = row?.fallback ?? {};
    levelsOf(row).forEach(function (l) {
        var saved = instance ? instance[row.keys[l]] : undefined;
        out[l] = saved !== undefined && saved !== null ? Number(saved) : fallback[l];
    });
    return out;
}

/// 0 (fine) … 3 (crit): the strongest level `value` has reached. "up":
/// value >= level (as Colors.threshold); "down": value <= level. A missing
/// level is skipped, so a warn + crit row returns 0, 1 or 3.
function level(value, t, direction) {
    if (value === undefined || value === null || isNaN(value))
        return 0;
    var down = direction === "down";
    for (var i = LEVELS.length - 1; i >= 0; i--) {
        var limit = t ? t[LEVELS[i]] : undefined;
        if (limit === undefined || limit === null)
            continue;
        if (down ? value <= limit : value >= limit)
            return i + 1;
    }
    return 0;
}

/// Set one level and keep the others in order without crossing: for "up"
/// warn ≤ high ≤ crit, for "down" crit ≤ high ≤ warn. A neighbour that
/// would cross is pushed to the new value. Values are clamped to
/// [from, to]. Returns a new object; `t` is not changed.
function clampOrdered(t, changed, value, from, to, direction) {
    var out = Object.assign({}, t);
    var lo = from ?? -Infinity, hi = to ?? Infinity;
    out[changed] = Math.max(lo, Math.min(hi, Number(value)));
    // Ascending order of the stored values.
    var order = LEVELS.filter(function (l) { return out[l] !== undefined; });
    if (direction === "down")
        order.reverse();
    var at = order.indexOf(changed);
    for (var i = at + 1; i < order.length; i++)
        if (out[order[i]] < out[order[i - 1]])
            out[order[i]] = out[order[i - 1]];
    for (var j = at - 1; j >= 0; j--)
        if (out[order[j]] > out[order[j + 1]])
            out[order[j]] = out[order[j + 1]];
    return out;
}

/// Whether the levels are in order (what clampOrdered keeps); settings.json
/// edited by hand may not be.
function isOrdered(t, direction) {
    var order = LEVELS.filter(function (l) { return t && t[l] !== undefined; });
    if (direction === "down")
        order.reverse();
    for (var i = 1; i < order.length; i++)
        if (t[order[i]] < t[order[i - 1]])
            return false;
    return true;
}

/// Palette key for a level name on this row.
function colorKey(row, levelName) {
    return row?.colors?.[levelName] ?? COLORS[levelName];
}
