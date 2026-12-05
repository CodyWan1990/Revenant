import QtQuick
import Quickshell
import "services" as Services
import "widgets" as Widgets

/// Regression tests for bar widget fixes: SysMonitor honours an old CPU /
/// Memory widget's `format`, Brightness hides without a backlight (through
/// tests/bin/brightnessctl, which only logs), Workspaces treats a cleared
/// glyph as unset, WindowTitle escapes its prefix, an Audio scroll up never
/// lowers a volume above the cap, and the widgets run without a bar.
/// Run with scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: root
    property int failures: 0
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }

    /// The first visual descendant of `item` that passes `pred`, or null.
    function find(item, pred) {
        for (const child of item.children) {
            if (pred(child)) return child;
            const hit = find(child, pred);
            if (hit) return hit;
        }
        return null;
    }

    readonly property var stats: Services.SystemStats
    function colouredPct(text) { return /^<font color='#[0-9a-f]{6}'>\d+%<\/font>$/.test(text); }

    Item {
        // The user's three migrated instances, as stored in settings.json.
        Widgets.SysMonitor { id: cpuPct; instance: ({ type: "sysMonitor", style: "none", color: "cyan",
            format: "{pct}", showCpu: true, showMemory: false, showGpu: false }) }
        Widgets.SysMonitor { id: cpuGhz; instance: ({ type: "sysMonitor", style: "none", color: "cyan",
            format: "{ghz}GHz", showCpu: true, showTemp: false, showMemory: false, showGpu: false }) }
        Widgets.SysMonitor { id: memUsed; instance: ({ type: "sysMonitor", style: "none", color: "mauve",
            format: "{used}GB ({pct})", showCpu: false, showMemory: true, showGpu: false }) }
        // An old string-form CPU entry, migrated the way Settings does it.
        Widgets.SysMonitor { id: migrated; instance: Services.Settings.normalizeSection([{ type: "cpu", format: "{pct}" }])[0] }
        Widgets.SysMonitor { id: customWins; instance: ({ format: "{ghz}GHz", cpuCustom: "{cores} cores",
            showCpu: true, showMemory: false, showGpu: false }) }
        // Not a migrated shape: every part on, so `format` is not a CPU template.
        Widgets.SysMonitor { id: allParts; instance: ({ format: "{ghz}GHz ({pct}){temp}", cpuClock: true }) }
        // The user's wu5u2sk (a System monitor with a stray format), then
        // with Memory and CPU usage switched off: still not a migrated shape.
        Widgets.SysMonitor { id: strayFormat; instance: ({ type: "sysMonitor", format: "{ghz}GHz ({pct}){temp}",
            labelStyle: "icon", cpuClock: true, memUsed: true, gpuVram: true, gpuCustom: "" }) }
        Widgets.SysMonitor { id: strayMemOff; instance: ({ type: "sysMonitor", format: "{ghz}GHz ({pct}){temp}",
            labelStyle: "icon", cpuClock: true, memUsed: true, gpuVram: true, gpuCustom: "",
            showMemory: false, cpuUsage: false }) }
        // Memory off by hand on a plain System monitor (GPU still on).
        Widgets.SysMonitor { id: memOffByHand; instance: ({ type: "sysMonitor", format: "{ghz}GHz", showMemory: false }) }

        Widgets.Brightness { id: brightness }
        Widgets.Brightness { id: noBacklight; instance: ({ command: "no-such-brightness-tool" }) }

        Widgets.Workspaces { id: workspaces }
        Widgets.WindowTitle { id: windowTitle; instance: ({ prefix: "<b>x</b> & " }) }
        Widgets.Audio { id: audio; instance: ({ scrollStep: 5, maxVolume: 100 }) }
        Widgets.Clock { id: clock }
        Widgets.Privacy { id: privacy; instance: ({ color: "red" }) }
        Widgets.RunningApps { id: runningApps; instance: ({ itemSpacing: 11 }) }
    }

    function syncChecks() {
        console.warn("— SysMonitor: an old CPU / Memory widget's format");
        check(cpuPct.segments.length === 1 && colouredPct(cpuPct.segments[0].text),
              "{pct} on a migrated CPU widget: just the percentage (" + cpuPct.segments[0]?.text + ")");
        check(cpuGhz.segments.length === 1 && cpuGhz.segments[0].text === stats.cpuFreqGhz + "GHz",
              "{ghz}GHz on a migrated CPU widget (" + cpuGhz.segments[0]?.text + ")");
        const mem = memUsed.segments[0]?.text ?? "";
        check(memUsed.segments.length === 1 && mem.startsWith(stats.memUsedGb + "GB (")
              && colouredPct(mem.slice(mem.indexOf("(") + 1, -1)),
              "{used}GB ({pct}) on a migrated Memory widget (" + mem + ")");
        check(migrated.instance.type === "sysMonitor" && colouredPct(migrated.segments[0]?.text ?? ""),
              "a legacy cpu entry migrated by Settings keeps its format");
        check(customWins.segments[0]?.text === stats.cpuCores + " cores", "the part's own Custom text beats format");
        check(!/^[\d.]+GHz \(/.test(allParts.segments[0]?.text ?? ""),
              "an instance with every part on ignores a stray format");
        check(strayFormat.legacyPart === "" && strayMemOff.legacyPart === "" && memOffByHand.legacyPart === "",
              "a System monitor with Memory switched off is not an old CPU widget ("
              + [strayFormat.legacyPart, strayMemOff.legacyPart, memOffByHand.legacyPart] + ")");
        const strayCpu = strayMemOff.segments[0]?.text ?? "";
        check(strayCpu === (stats.cpuTemp > 0 ? strayMemOff.colored(strayMemOff.cpuTempColor, Services.Fmt.temp(stats.cpuTemp)) + " " : "")
              + stats.cpuFreqGhz + "GHz", "…its switches draw the CPU, Usage off honoured (" + strayCpu + ")");

        console.warn("— Brightness: no backlight, no widget");
        brightness.applyReading("input3::capslock,leds,0,0%,1\n");
        check(!brightness.visible && brightness.implicitWidth === 0, "only an LEDs device: hidden at zero width");
        brightness.applyReading("");
        check(!brightness.visible && brightness.implicitWidth === 0, "no output (backend missing): hidden");
        brightness.applyReading("intel_backlight,backlight,300,25%,1200\n");
        check(brightness.visible && brightness.implicitWidth > 0 && brightness.brightnessPercent === 25,
              "a backlight line: shown with its percentage");

        console.warn("— Workspaces: a cleared glyph is unset");
        const def = workspaces.defaultIndicator;
        workspaces.instance = { focusedGlyph: "", indicator: "" };
        check(workspaces.indicatorFor(false, true, false) === def, "all cleared: the default indicator");
        workspaces.instance = { focusedGlyph: "", indicator: "x" };
        check(workspaces.indicatorFor(false, true, false) === "x", "cleared state glyph: the static indicator");
        workspaces.instance = { focusedGlyph: "F", urgentGlyph: "U", otherGlyph: "O", visibleGlyph: "V" };
        check(workspaces.indicatorFor(false, true, false) === "F", "focused glyph");
        check(workspaces.indicatorFor(true, true, false) === "U", "urgent beats focused");
        check(workspaces.indicatorFor(false, false, true) === "V", "visible on another output");
        check(workspaces.indicatorFor(false, false, false) === "O", "every other workspace");

        console.warn("— WindowTitle: the prefix is text, not markup");
        const icon = find(windowTitle, c => c.textFormat === Text.RichText && typeof c.text === "string");
        check(icon && icon.text.startsWith("&lt;b&gt;x&lt;/b&gt; &amp; "), "prefix escaped (" + icon?.text + ")");

        console.warn("— Audio: scroll and the Loudest-allowed cap");
        const near = (a, b) => Math.abs(a - b) < 1e-9;
        check(near(audio.scrolledVolume(1.2, true), 1.2), "above the cap, scrolling up leaves it");
        check(near(audio.scrolledVolume(0.98, true), 1.0), "a raise stops at the cap");
        check(near(audio.scrolledVolume(0.5, true), 0.55), "a raise below the cap is one step");
        check(near(audio.scrolledVolume(1.2, false), 1.15), "above the cap, scrolling down steps from there");
        check(near(audio.scrolledVolume(0.02, false), 0), "never below 0");

        console.warn("— no bar (a preview)");
        check(clock.fontFamily === Services.Settings.fontFamily && clock.fontSize === Services.Settings.fontSize,
              "Clock falls back to the settings' font");
        const clickArea = find(clock, c => typeof c.run === "function" && c.parent === clock);
        check(clickArea && clickArea.clickable && clickArea.width === clock.width && clock.width > 0,
              "the whole clock is one click area for the calendar");
        check(cpuPct.implicitWidth > 0, "SysMonitor lays out without a bar");

        console.warn("— colours and spacing");
        check(Qt.colorEqual(privacy.accent, Services.Colors.red), "Privacy follows the widget colour");
        const row = find(runningApps, c => c instanceof Row);
        check(row && row.spacing === 11, "RunningApps spacing comes from itemSpacing");

        console.warn("— Running apps focus decoration");
        runningApps.bar = { preview: true, implicitHeight: 32, profile: { widgetStyle: "pills" } };
        const icons = row.children.filter(child => child.focused !== undefined);
        const focused = icons.find(icon => icon.focused);
        const unfocused = icons.find(icon => !icon.focused);
        const mark = icon => icon?.children.find(child => child instanceof Rectangle && child.visible);
        check(focused && unfocused && mark(focused)?.height === 3 && mark(unfocused)?.width === 4,
              "existing instances keep the focus underline and the other windows' dots in preview");
        for (const [value, isExpected] of [
            ["highlight", shape => shape.border.width === 0 && shape.color.a > 0 && shape.radius === 0],
            ["box", shape => shape.border.width === 1 && shape.color.a === 0],
            ["bubble", shape => shape.border.width === 0 && shape.color.a > 0 && shape.radius === Services.Ui.pillRadius(shape.height)]
        ]) {
            runningApps.instance = { itemSpacing: 11, style: "underline", focusDecoration: value };
            const shape = mark(focused);
            check(shape && isExpected(shape) && !mark(unfocused), value + " marks only the focused window");
        }
        check(find(runningApps, c => c.effectiveStyle !== undefined)?.effectiveStyle === "none",
              "focus decoration works on Pills with the Classic widget decoration suppressed");

        console.warn("— Headset icon");
        check(Services.Icons.glyph("headset", "emoji") === "\u{1F3A7}", "emoji glyph");
        check(Services.Icons.glyph("headset", "material") !== "", "a Material name");
    }

    // The polls run brightnessctl (tests/bin's stand-in, 40%) and a missing tool.
    property int ticks: 0
    Timer {
        interval: 100; repeat: true; running: true
        onTriggered: {
            root.ticks++;
            if (root.ticks === 1) root.pollStart();
            else if (root.ticks === 1 + 30 || (root.ticks > 1 && root.polled())) { stop(); root.finish(); }
        }
    }
    function pollStart() {
        brightness.applyReading("");
        brightness.instance = { intervalSec: 1 };   // a new command: polls again
    }
    function polled() { return brightness.available; }
    function finish() {
        console.warn("— Brightness polls");
        check(brightness.available && brightness.brightnessPercent === 40, "the backend's backlight: shown at 40%");
        check(!noBacklight.visible && noBacklight.implicitWidth === 0, "a missing backend: hidden");
        console.warn(failures === 0 ? "RESULT: all widget-bug tests passed"
                                    : "RESULT: " + failures + " widget-bug test(s) FAILED");
    }

    Component.onCompleted: syncChecks()
}
