//@ pragma UseQApplication
import QtQuick
import Quickshell
import "services" as Services
import "widgets" as Widgets
import "components/bar" as BarUi
import "lib/OptionSpec.js" as OptionSpec

/// The reading widgets (System monitor, Disks, Temperature, Battery) read
/// their options through WidgetCatalog.values(), and their warning colours
/// from per-widget threshold rows. With nothing set, every colour at every
/// value is the one the old hard-coded levels gave (SystemStats' 50/65/80
/// and 65/75/100 / 70/85/100, Disks 60/80/90, Temperature 65/75/90,
/// Battery 50/30/15 at or below). Temperatures show in °F when Weather
/// does; stored levels stay °C.
/// Run with scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: root
    property int failures: 0
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }
    function eq(a, b) { return JSON.stringify(a) === JSON.stringify(b); }
    function strip(markup) { return String(markup).replace(/<[^>]*>/g, ""); }
    readonly property var colors: Services.Colors
    /// The old SystemStats / widget rule: below t1 green, then yellow, orange, red.
    function old(v, t1, t2, t3) { return colors.threshold(v, t1, t2, t3); }
    /// Every whole value in [from, to] gives the same colour from both.
    function sweep(from, to, a, b) {
        for (let v = from; v <= to; v++)
            if (!Qt.colorEqual(a(v), b(v))) return "differs at " + v;
        return "";
    }

    readonly property var stats: Services.SystemStats.internal
    BarUi.PreviewBar { id: previewBar }

    Item {
        Widgets.SysMonitor { id: sys }
        Widgets.SysMonitor { id: sysOwn; instance: ({ type: "sysMonitor", warnPct: 10, highPct: 20, critPct: 30,
            cpuTempWarn: 40, cpuTempHigh: 41, cpuTempCrit: 42, gpuTempWarn: 40, gpuTempHigh: 41, gpuTempCrit: 42 }) }
        Widgets.DiskUsage { id: disk }
        Widgets.Temperature { id: temp }
        Widgets.Battery { id: batt; bar: previewBar }
        Widgets.Battery { id: battLive }
    }

    function sysMonitorCases() {
        console.warn("— System monitor");
        stats.sampleTimer.running = false;
        stats.cpuPoll.running = false;
        const at = (prop, field) => v => { stats[prop] = v; return sys[field]; };
        check(sweep(0, 110, at("cpuPercent", "cpuColor"), v => old(v, 50, 65, 80)) === "", "CPU usage colours as before");
        stats.cpuPercent = 64.6;
        check(Qt.colorEqual(sys.cpuColor, old(64.6, 50, 65, 80)), "…between whole values too");
        check(sweep(0, 110, at("memPercent", "memColor"), v => old(v, 50, 65, 80)) === "", "memory colours as before");
        check(sweep(0, 110, at("gpuPercent", "gpuColor"), v => old(v, 50, 65, 80)) === "", "GPU usage colours as before");
        check(sweep(0, 130, at("cpuTemp", "cpuTempColor"), v => old(v, 65, 75, 100)) === "", "CPU heat colours as before");
        check(sweep(0, 130, at("gpuTemp", "gpuTempColor"), v => old(v, 70, 85, 100)) === "", "GPU heat colours as before");

        stats.cpuPercent = 25; stats.memPercent = 5; stats.cpuTemp = 41;
        check(Qt.colorEqual(sysOwn.cpuColor, colors.orange) && Qt.colorEqual(sysOwn.memColor, colors.green)
            && Qt.colorEqual(sysOwn.cpuTempColor, colors.orange), "a widget's own levels");
        check(Qt.colorEqual(sys.cpuColor, colors.green), "…only for that widget");
        check(sysOwn.segments[0].text.includes(Services.Icons.hex(colors.orange)) || sysOwn.segments[0].text.includes(String(colors.orange)),
            "…and the bar text uses them (" + sysOwn.segments[0].text + ")");

        sys.instance = { showMemory: false, showGpu: false, cpuUsage: false, showTemp: false, cpuClock: true };
        stats.cpuFreqGhz = "3.10";
        check(sys.segments.length === 1 && sys.segments[0].text === "3.10GHz", "parts: only the CPU speed (" + sys.segments[0]?.text + ")");
        sys.instance = { showCpu: false, showGpu: false, memUsage: false, memUsed: true };
        stats.memUsedGb = 12; stats.memTotalGb = 32;
        check(sys.segments.length === 1 && sys.segments[0].text === "12/32GB", "parts: memory used / total");
        sys.instance = {};

        // The user's migrated CPU widget (i3w54 as stored): format still drives it.
        const legacy = sysComponent.createObject(root, { instance: { type: "sysMonitor", style: "none", color: "cyan",
            iconSet: "auto", surface: "inherit", format: "{pct}", showCpu: true, showMemory: false, showGpu: false } });
        stats.cpuPercent = 70;
        check(legacy.legacyPart === "cpu" && legacy.segments.length === 1 && strip(legacy.segments[0].text) === "70%"
            && legacy.segments[0].text.includes(String(colors.orange)), "an old CPU widget's {pct}: coloured as before");
        legacy.instance = Object.assign({}, legacy.instance, { warnPct: 90 });
        check(legacy.legacyPart === "", "a migrated widget with its own levels is a System monitor");
        legacy.destroy();
    }
    Component { id: sysComponent; Widgets.SysMonitor {} }

    function diskCases() {
        console.warn("— Disks");
        check(sweep(0, 100, v => disk.percentColor(v), v => old(v, 60, 80, 90)) === "", "drive colours as before");
        disk.instance = { warnPct: 20, highPct: 30, critPct: 40 };
        check(Qt.colorEqual(disk.percentColor(35), colors.orange), "a widget's own levels");
        Services.Disks.poll.running = false;
        Services.Disks.mounts = [{ target: "/", name: "root", size: 500 * 1073741824, used: 120 * 1073741824,
                                   avail: 380 * 1073741824, percent: 24, fstype: "ext4", source: "/dev/x" }];
        disk.instance = { showPercent: false, showFree: true };
        check(disk.textFor(Services.Disks.mounts[0]) === "380G free", "parts: free space only");
        // The user's i3w60 as stored: an old `format` is still its text.
        disk.instance = { format: "{used}/{total}GB", path: "/" };
        check(disk.textFor(Services.Disks.mounts[0]) === "120/500GB", "an old format template still shows");
        disk.instance = { format: "{used}/{total}GB", custom: "", showFree: true, showPercent: false };
        check(disk.textFor(Services.Disks.mounts[0]) === "380G free", "…but an emptied Your own text means the switches");
        Services.Disks.mounts = ["/", "/home", "/var"].map(target => Object.assign({}, Services.Disks.mounts[0], { target }));
        for (const [options, want] of [[{ path: "/home" }, ["/home"]],
                                       [{ path: "/home", mounts: ["/var"] }, ["/var"]],
                                       [{ path: "/home", mounts: [] }, []],
                                       [{ path: "/home", mounts: { 0: "/var", length: 1 } }, ["/var"]],
                                       [{ path: "" }, ["/"]], [{}, ["/"]]]) {
            disk.instance = options;
            check(eq(disk.shown.map(m => m.target), want), "Disks renders " + JSON.stringify(want) + " from " + JSON.stringify(options));
        }
    }

    function temperatureCases() {
        console.warn("— Temperature");
        Services.Temps.poll.running = false;
        Services.Temps.sensors = [{ id: "k10temp@pci:Tctl", chip: "k10temp", dev: "pci", label: "Tctl", c: 52 },
                                  { id: "nvme@nvme1:Composite", chip: "nvme", dev: "nvme1", label: "Composite", c: 80 }];
        check(sweep(0, 130, v => temp.colorFor(v), v => old(v, 65, 75, 90)) === "", "heat colours as before");
        check(strip(temp.text) === "52\u00b0C", "°C by default (" + strip(temp.text) + ")");
        Services.Settings.weatherUnits = "imperial";
        check(strip(temp.text) === "126\u00b0F", "°F when Weather uses °F (" + strip(temp.text) + ")");
        const row = Services.WidgetCatalog.spec("temperature", "warn");
        check(OptionSpec.describeDefault(row, { fahrenheit: true }) === "149 / 167 / 194\u00b0F"
            && OptionSpec.toStored(row, 149, { fahrenheit: true }) === 65, "its levels show in °F, stored in °C");
        Services.Settings.weatherUnits = "metric";
        temp.instance = { sensorId: "nvme@nvme1:Composite", warn: 70, high: 75, crit: 85 };
        check(temp.sensor?.label === "Composite" && Qt.colorEqual(temp.tempColor, colors.orange), "another sensor, its own levels");
        check(eq(Services.Temps.choices.map(c => c.label), ["CPU \u00b7 Tctl", "NVMe nvme1 \u00b7 Composite"]),
            "the sensors as choices (" + JSON.stringify(Services.Temps.choices) + ")");
        temp.instance = {};
    }

    function batteryCases() {
        console.warn("— Battery");
        const before = (p, crit, low, warn) => p <= crit ? colors.red : p <= low ? colors.orange : p <= warn ? colors.yellow : colors.green;
        check(sweep(0, 100, v => batt.batteryColor(v, false), v => before(v, 15, 30, 50)) === "", "colours as before (at or below)");
        check(Qt.colorEqual(batt.batteryColor(5, true), colors.green), "green while charging");
        batt.instance = { critPct: 40, lowPct: 60, warnPct: 70 };
        check(Qt.colorEqual(batt.batteryColor(55, false), colors.orange), "a widget's own levels");
        check(!battLive.present ? !battLive.visible && battLive.implicitWidth === 0 : true, "no battery on a real bar: hidden");
        batt.instance = {};
        if (batt.present) {
            console.warn("  (this machine has a battery: sample cases skipped)");
            return;
        }
        check(batt.sampled && batt.visible && strip(batt.children[0].text).endsWith("80%"), "a preview shows a sample battery");
        batt.instance = { showPercent: false, showTime: true };
        check(strip(batt.children[0].text).endsWith("2h 30m") && !strip(batt.children[0].text).includes("%"),
            "parts: time left only (" + strip(batt.children[0].text) + ")");
        batt.instance = { hideWhenFull: true };
        check(batt.visible, "Hide when full: shown while not full");
    }

    function catalogCases() {
        console.warn("— catalog");
        const cat = Services.WidgetCatalog;
        const keys = cat.optionKeys;
        check(["cpuTempWarn", "gpuTempCrit", "hideWhenFull", "showPercent", "lowPct"].every(k => keys.includes(k)),
            "optionKeys keeps the new keys");
        const kept = Services.Settings.normalizeWidget({ type: "sysMonitor", cpuTempWarn: 60, warnPct: 40 });
        check(kept.cpuTempWarn === 60 && kept.warnPct === 40, "…through a save");
        check(eq(cat.values("sysMonitor", {}).critPct, 80) && cat.values("battery", {}).showPercent === true,
            "fallbacks are the old values");
        const groups = type => OptionSpec.groups(cat.rows(type)).map(g => g.id + ":" + g.rows.filter(r => r.key).map(r => r.key).join(","));
        check(eq(groups("sysMonitor"), ["main:devices,cpuParts,memParts,gpuParts",
            "appearance:labelStyle,usageLevels,cpuTempLevels,gpuTempLevels", "actions:onLeftClick,onMiddleClick,onRightClick",
            "advanced:cpuCustom,memCustom,gpuCustom"]),
            "System monitor's cards (" + groups("sysMonitor") + ")");
        check(cat.rows("battery").find(r => r.type === "threshold").direction === "down", "Battery's levels go down");
        check(cat.previewMode("battery") === "sample", "Battery previews a sample");
    }

    Component.onCompleted: {
        sysMonitorCases();
        diskCases();
        temperatureCases();
        batteryCases();
        catalogCases();
        console.warn(failures === 0 ? "RESULT: all widget-reading tests passed"
                                    : "RESULT: " + failures + " widget-reading test(s) FAILED");
    }
}
