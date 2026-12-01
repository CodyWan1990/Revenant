import QtQuick
import QtQuick.Layouts
import "../services" as Services
import "../components" as Components
import "../components/bar" as BarUi
import "../lib/LegacyOptions.js" as LegacyOptions
import "../lib/Thresholds.js" as Thresholds

/// System monitor: CPU, memory and GPU (with CPU and GPU temperatures) in one
/// widget, each part switchable in its options (WidgetCatalog "sysMonitor").
/// Each enabled part is a segment on the bar; a click on any of them does
/// what its Click & scroll options say (left: one popup with a history graph
/// per part, headline tiles and the details).
/// GPU: AMD cards through amdgpu's sysfs files (Services.SystemStats).
Item {
    id: root

    property var bar: null
    property var instance: ({})
    readonly property var s: Services.SystemStats
    readonly property color accent: Services.Colors.byKey(instance.color, Services.Colors.cpuUnderline)
    // The bar's font, or the settings' (TopBar's small size) when there is no
    // bar (a preview).
    readonly property string fontFamily: bar?.fontFamily ?? Services.Settings.fontFamily
    readonly property int smallFontSize: bar?.smallFontSize ?? Math.max(1, Services.Settings.fontSize - 3)

    readonly property var opts: Services.WidgetCatalog.values("sysMonitor", instance)
    readonly property bool showCpu: opts.showCpu
    readonly property bool showCpuTemp: opts.showTemp && s.cpuTemp > 0
    readonly property bool showMemory: opts.showMemory
    readonly property bool showGpu: opts.showGpu && s.gpuAvailable
    readonly property bool showGpuTemp: opts.showGpuTemp && s.gpuTemp > 0

    // Warning colours, per widget (its threshold rows; the fallbacks are the
    // levels SystemStats used for every widget before).
    function levelColor(value, warn, high, crit) {
        return Services.Colors.levelColor(Thresholds.level(value, { warn: warn, high: high, crit: crit }, "up"));
    }
    readonly property color cpuColor: levelColor(s.cpuPercent, opts.warnPct, opts.highPct, opts.critPct)
    readonly property color memColor: levelColor(s.memPercent, opts.warnPct, opts.highPct, opts.critPct)
    readonly property color gpuColor: levelColor(s.gpuPercent, opts.warnPct, opts.highPct, opts.critPct)
    readonly property color cpuTempColor: levelColor(s.cpuTemp, opts.cpuTempWarn, opts.cpuTempHigh, opts.cpuTempCrit)
    readonly property color gpuTempColor: levelColor(s.gpuTemp, opts.gpuTempWarn, opts.gpuTempHigh, opts.gpuTempCrit)

    /// "cpu" or "memory" when this instance is an old CPU or Memory widget
    /// (lib/LegacyOptions.js): its `format` template still drives that part
    /// until its Custom text is set (the options editor moves it there).
    readonly property string legacyPart: LegacyOptions.sysMonitorPart(instance)
    readonly property var cpuCustom: instance.cpuCustom ?? (legacyPart === "cpu" ? instance.format : undefined)
    readonly property var memCustom: instance.memCustom ?? (legacyPart === "memory" ? instance.format : undefined)

    function colored(color, text) { return "<font color='" + color + "'>" + text + "</font>"; }

    /// The bar's segments: [{ icon, short, text }] for the enabled parts.
    /// Each part's text is its switched-on pieces in a fixed order, unless
    /// its Custom text template is set.
    function compose(custom, values, pieces) {
        if ((custom ?? "").trim() !== "") return Services.Fmt.fill(custom, values);
        return pieces.filter(piece => piece[0]).map(piece => piece[1]).join(" ");
    }
    readonly property var segments: {
        const o = opts;
        const out = [];
        if (showCpu) {
            const values = { pct: colored(cpuColor, s.cpuPercent.toFixed(0) + "%"),
                temp: showCpuTemp ? colored(cpuTempColor, Services.Fmt.temp(s.cpuTemp)) : "",
                ghz: s.cpuFreqGhz, cores: s.cpuCores };
            out.push({ icon: "cpu", short: "CPU", text: compose(root.cpuCustom, values, [
                [o.cpuUsage, values.pct], [showCpuTemp, values.temp],
                [o.cpuClock, s.cpuFreqGhz + "GHz"]]) });
        }
        if (showMemory) {
            const values = { pct: colored(memColor, s.memPercent + "%"),
                used: s.memUsedGb, total: s.memTotalGb, free: s.memFreeGb };
            out.push({ icon: "memory", short: "RAM", text: compose(root.memCustom, values, [
                [o.memUsage, values.pct],
                [o.memUsed, s.memUsedGb + "/" + s.memTotalGb + "GB"]]) });
        }
        if (showGpu) {
            const values = { pct: colored(gpuColor, s.gpuPercent + "%"),
                temp: showGpuTemp ? colored(gpuTempColor, Services.Fmt.temp(s.gpuTemp)) : "",
                vram: s.gpuVramUsedGb.toFixed(1), vramTotal: s.gpuVramTotalGb.toFixed(0) };
            out.push({ icon: "gpu", short: "GPU", text: compose(o.gpuCustom, values, [
                [o.gpuUsage, values.pct], [showGpuTemp, values.temp],
                [o.gpuVram, values.vram + "/" + values.vramTotal + "GB"]]) });
        }
        return out.filter(segment => segment.text !== "");
    }
    readonly property string labelStyle: opts.labelStyle
    function prefix(segment) {
        if (labelStyle === "none") return "";
        if (labelStyle === "text") return colored(accent, segment.short) + " ";
        return Services.Icons.prefix(segment.icon, instance.iconSet ?? "emoji", accent);
    }

    Layout.fillHeight: true
    implicitWidth: segments.length ? row.implicitWidth : 0
    visible: segments.length > 0

    BarUi.BarItem {
        style: root.instance.style ?? "underline"
        accentColor: root.accent

        RowLayout {
            id: row
            anchors.fill: parent
            spacing: 0

            Repeater {
                model: root.segments
                Item {
                    required property var modelData
                    Layout.fillHeight: true
                    Layout.preferredWidth: label.implicitWidth + 10
                    Layout.topMargin: 1
                    Layout.bottomMargin: 1

                    Text {
                        id: label
                        anchors.centerIn: parent
                        font.family: root.fontFamily
                        font.pixelSize: root.smallFontSize
                        font.weight: Font.Bold
                        textFormat: Text.RichText
                        color: Services.Colors.foreground
                        text: root.prefix(modelData) + modelData.text
                    }
                }
            }
        }

        // Over every segment: its Click & scroll options.
        BarUi.WidgetActions {
            anchors.fill: row
            bar: root.bar
            instance: root.instance
            rows: Services.WidgetCatalog.actionsFor("sysMonitor")
            builtins: ({
                popup: () => popup.isOpen ? popup.close() : popup.open(),
                processes: () => Services.Actions.processes()
            })
        }
    }

    Components.WidgetPopup {
        id: popup
        bar: root.bar
        parentWidget: root
        contentWidth: 400
        accentColor: root.accent
        alignLeft: true
        xClamp: 0

        Components.StatPopup {
            headerText: "System monitor"
            graphHeight: 80
            // CPU and GPU temperatures ride along as lines on their usage
            // graph: °C reads fine on a 0–100 scale.
            graphs: {
                const celsius = value => Services.Fmt.temp(value);
                const out = [];
                if (root.showCpu) out.push({ values: root.s.cpuHistory, color: Services.Colors.cpuUnderline,
                    name: "CPU", values2: root.showCpuTemp ? root.s.tempHistory : [],
                    color2: Services.Colors.orange, name2: root.showCpuTemp ? "CPU temperature" : "", format2: celsius });
                if (root.showMemory) out.push({ values: root.s.memHistory, color: Services.Colors.memoryUnderline,
                    name: "Memory" });
                if (root.showGpu) out.push({ values: root.s.gpuHistory, color: Services.Colors.color4,
                    name: "GPU", values2: root.showGpuTemp ? root.s.gpuTempHistory : [],
                    color2: Services.Colors.red, name2: root.showGpuTemp ? "GPU temperature" : "", format2: celsius });
                return out;
            }
            tiles: {
                const out = [];
                if (root.showCpu) out.push({ value: root.colored(root.cpuColor, root.s.cpuPercent.toFixed(0) + "%"), label: "CPU" });
                if (root.showMemory) out.push({ value: root.colored(root.memColor, root.s.memPercent + "%"), label: "memory" });
                if (root.showGpu) out.push({ value: root.colored(root.gpuColor, root.s.gpuPercent + "%"), label: "GPU" });
                return out;
            }
            entries: {
                let out = [];
                if (root.showCpu) out = out.concat([
                    ["CPU", root.s.cpuModel],
                    ["Cores / clock", root.s.cpuCores + " / " + root.s.cpuFreqGhz + " GHz"]]);
                if (root.showCpuTemp) out.push(["CPU temp", root.colored(root.cpuTempColor, Services.Fmt.temp(root.s.cpuTemp)), true]);
                if (root.showMemory) out.push(["Memory", root.s.memUsedGb + " / " + root.s.memTotalGb + " GB ("
                    + root.s.memFreeGb + " GB free)"]);
                if (root.showGpu) out.push(["VRAM", root.s.gpuVramUsedGb.toFixed(1) + " / "
                    + root.s.gpuVramTotalGb.toFixed(0) + " GB (" + root.s.gpuVramPercent + "%)"]);
                if (root.showGpuTemp) out.push(["GPU temp", root.colored(root.gpuTempColor, Services.Fmt.temp(root.s.gpuTemp)), true]);
                return out;
            }

            Components.TextButton {
                text: "Task Manager"
                onClicked: { popup.close(); Services.Actions.processes(); }
            }
        }
    }
}
