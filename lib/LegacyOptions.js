.pragma library

// Old option shapes a widget type still reads, in one place so the widget
// and the options editor agree on them. Pure.
//
// sysMonitor: an old CPU or Memory widget (Settings.retiredTypes) became a
// System monitor with only that part on and kept its `format` template,
// which sysMonitor itself never writes. Told apart by that shape plus none
// of the System monitor's own keys: a System monitor you switched Memory off
// on, or one carrying a stray `format`, is not one.
//
// clock: before the `show` parts row, a part was hidden by leaving its
// format empty (""). That still hides it; the editor shows it as the part
// switched off (with the format back at its default), and the first edit
// stores it that way.

/// sysMonitor keys a migrated CPU/Memory widget never had (showCpu,
/// showMemory and showGpu come from the migration, showTemp from the old CPU
/// widget).
var SYSMONITOR_OWN_KEYS = ["labelStyle", "cpuUsage", "cpuClock", "cpuCustom", "memUsage", "memUsed", "memCustom",
                           "gpuUsage", "showGpuTemp", "gpuVram", "gpuCustom", "warnPct", "highPct", "critPct",
                           "cpuTempWarn", "cpuTempHigh", "cpuTempCrit", "gpuTempWarn", "gpuTempHigh", "gpuTempCrit"];

/// "cpu" or "memory" when `instance` is a migrated CPU / Memory widget whose
/// `format` still drives that part, else "".
function sysMonitorPart(instance) {
    var inst = instance ?? {};
    if (typeof inst.format !== "string" || inst.format === "" || inst.showGpu !== false)
        return "";
    if (SYSMONITOR_OWN_KEYS.some(function (k) { return inst[k] !== undefined; }))
        return "";
    if (inst.showCpu === false && inst.showMemory !== false) return "memory";
    if (inst.showMemory === false && inst.showCpu !== false) return "cpu";
    return "";
}

/// The current key a legacy key stands in for on `instance`:
/// { from: "format", to: "cpuCustom" }, or null.
function moved(type, instance) {
    if (type !== "sysMonitor")
        return null;
    var part = sysMonitorPart(instance);
    return part === "" ? null : { from: "format", to: part === "cpu" ? "cpuCustom" : "memCustom" };
}

/// The clock's parts and the format key of each, in the default order.
var CLOCK_PARTS = [{ part: "day", key: "weekdayFormat" }, { part: "date", key: "dateFormat" },
                   { part: "time", key: "timeFormat" }];

/// The clock parts `instance` shows, in order: its `show` (all three when
/// unset) without any whose format is "".
function clockParts(instance) {
    var inst = instance ?? {};
    var show = inst.show && inst.show.length !== undefined ? Array.from(inst.show)
        : CLOCK_PARTS.map(function (c) { return c.part; });
    return show.filter(function (part) {
        var c = CLOCK_PARTS.find(function (x) { return x.part === part; });
        return c !== undefined && inst[c.key] !== "";
    });
}

/// The format keys a clock instance has left empty (the old way to hide).
function clockEmptyKeys(instance) {
    var inst = instance ?? {};
    return CLOCK_PARTS.filter(function (c) { return inst[c.key] === ""; })
        .map(function (c) { return c.key; });
}

// A saved list can reach QML as a list-like object rather than a JS array.
function hasDiskMounts(instance) {
    return instance?.mounts?.length !== undefined;
}

/// Disks' chosen mount points. A modern list, even [], wins over the old path.
function diskMounts(instance) {
    return hasDiskMounts(instance) ? Array.from(instance.mounts) : [instance?.path || "/"];
}

/// `instance` as its current keys say it: what the options editor shows.
function view(type, instance) {
    if (type === "diskUsage")
        return Object.assign({}, instance, { mounts: diskMounts(instance) });
    if (type === "clock") {
        var empty = clockEmptyKeys(instance);
        if (empty.length === 0)
            return instance;
        var shown = Object.assign({}, instance, { show: clockParts(instance) });
        empty.forEach(function (k) { delete shown[k]; });
        return shown;
    }
    var m = moved(type, instance);
    if (!m)
        return instance;
    var out = Object.assign({}, instance);
    out[m.to] = instance[m.from];
    delete out[m.from];
    return out;
}

/// `patch` plus the move to the current key, so the first edit of a legacy
/// instance stores it the current way (and a reset of that row, or Reset
/// all, clears the old key too). A patch that sets the current key wins.
/// clock: a format stored as "" becomes its part switched off in `show`,
/// unless the patch sets `show` itself (a reset of that row puts every part
/// back). A format the patch clears ("") is reset to its default instead:
/// switching that part off could leave no part at all.
function upgrade(type, instance, patch) {
    if (type === "diskUsage" && instance?.path !== undefined) {
        var disks = Object.assign({}, patch, { path: undefined });
        if (!("mounts" in patch) && !hasDiskMounts(instance) && instance.path)
            disks.mounts = diskMounts(instance);
        return disks;
    }
    if (type === "clock") {
        patch = Object.assign({}, patch);
        CLOCK_PARTS.forEach(function (c) { if (patch[c.key] === "") patch[c.key] = undefined; });
        var merged = Object.assign({}, instance, patch);
        var empty = clockEmptyKeys(merged);
        if (empty.length === 0)
            return patch;
        var next = Object.assign({}, patch);
        if (!("show" in patch))
            next.show = clockParts(merged);
        empty.forEach(function (k) { next[k] = undefined; });
        return next;
    }
    var m = moved(type, instance);
    if (!m)
        return patch;
    var out = Object.assign({}, patch);
    if (!(m.to in out))
        out[m.to] = instance[m.from];
    out[m.from] = undefined;
    return out;
}
