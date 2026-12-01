import QtQuick
import QtQuick.Layouts
import Quickshell.Services.UPower
import "../services" as Services
import "../components" as Components
import "../components/bar" as BarUi
import "../lib/Thresholds.js" as Thresholds

/// Battery bar widget — native UPower, laptops only. Auto-hides when no laptop battery
/// is present (e.g. desktops). Click opens a detail popup (state, time, health).
Item {
    id: root

    property var bar: null
    property var instance: ({})
    readonly property color accent: Services.Colors.byKey(instance.color, Services.Colors.batteryUnderline)

    readonly property var opts: Services.WidgetCatalog.values("battery", instance)
    readonly property var dev: UPower.displayDevice
    readonly property bool present: dev && dev.isPresent && dev.isLaptopBattery
    /// The options editor's preview on a machine without a battery: a
    /// sample battery (80%, discharging, 2h 30m left) instead of nothing.
    readonly property bool sampled: bar?.preview === true && !present

    // UPower may report percentage as 0–1 or 0–100 depending on version; handle both.
    readonly property int pct: sampled ? 80 : !dev ? 0
        : (dev.percentage <= 1.0 ? Math.round(dev.percentage * 100) : Math.round(dev.percentage))
    readonly property bool charging: !sampled && dev
        && (dev.state === UPowerDeviceState.Charging || dev.state === UPowerDeviceState.PendingCharge)
    /// Seconds to full while charging, else to empty; 0 when unknown.
    readonly property real secondsLeft: sampled ? 9000 : !dev ? 0 : charging ? dev.timeToFull : dev.timeToEmpty
    /// Full and on the charger (Hide when full and plugged in).
    readonly property bool fullOnAc: !sampled && dev
        && (dev.state === UPowerDeviceState.FullyCharged || (pct >= 100 && !UPower.onBattery))
    readonly property bool shown: (present || sampled) && !(opts.hideWhenFull && fullOnAc)

    Layout.fillHeight: true
    visible: shown
    implicitWidth: shown ? body.implicitWidth : 0

    // Low charge is the alarming end: the Warning colours row is "down".
    function batteryColor(p, ch) {
        if (ch) return Services.Colors.green;
        return Services.Colors.levelColor(Thresholds.level(p, { warn: opts.warnPct, high: opts.lowPct, crit: opts.critPct }, "down"));
    }

    function formatTime(seconds) {
        let s = Math.floor(seconds);
        if (s <= 0) return "";
        let h = Math.floor(s / 3600);
        let m = Math.floor((s % 3600) / 60);
        if (h > 0) return h + "h " + m + "m";
        return m + "m";
    }

    BarUi.BarText {
        id: body
        bar: root.bar
        style: root.instance.style ?? "underline"
        accent: root.accent
        clickable: true
        onClicked: battPopup.isOpen ? battPopup.close() : battPopup.open()
        text: {
            let col = Services.Icons.hex(root.batteryColor(root.pct, root.charging));
            const time = root.opts.showTime ? root.formatTime(root.secondsLeft) : "";
            const parts = (root.opts.showPercent ? ["<font color='" + col + "'>" + root.pct + "%</font>"] : [])
                .concat(time === "" ? [] : [time]);
            return Services.Icons.batteryPrefix(root.pct, root.charging, root.instance.iconSet ?? "emoji", root.accent)
                + parts.join(" ");
        }
    }

    Components.WidgetPopup {
        id: battPopup
        bar: root.bar
        parentWidget: root
        contentWidth: 300
        accentColor: Services.Colors.batteryUnderline

        Column {
            width: parent.width
            spacing: 12

            Components.PopupHeader {
                text: "🔋 Battery"
                separatorOpacity: 0.3
            }

            Components.StyledText {
                anchors.horizontalCenter: parent.horizontalCenter
                textFormat: Text.RichText
                font.pixelSize: Services.Ui.px(36)
                font.bold: true
                text: "<font color='" + Services.Icons.hex(root.batteryColor(root.pct, root.charging)) + "'>"
                    + root.pct + "%</font>"
            }

            Components.ProgressBar {
                value: root.pct
                fillColor: root.batteryColor(root.pct, root.charging)
            }

            Components.Divider { }

            Components.StatRows {
                readonly property string timeLeft: root.formatTime(root.secondsLeft)

                entries: [
                    ["State", root.dev ? UPowerDeviceState.toString(root.dev.state) : "Unknown"]
                ].concat(timeLeft.length > 0
                    ? [[root.charging ? "Time to full" : "Time to empty", timeLeft]] : []
                ).concat(root.dev && root.dev.healthSupported
                    ? [["Health", Math.round(root.dev.healthPercentage) + "%"]] : []
                )
            }
        }
    }
}
