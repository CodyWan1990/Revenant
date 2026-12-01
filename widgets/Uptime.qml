import QtQuick
import Quickshell.Io
import "../services" as Services
import "../components/bar" as BarUi

/// System uptime widget — reads /proc/uptime and shows it as Xd Xh Xm (or
/// in words, `format`).
BarUi.BarWidget {
    id: root

    icon: "uptime"
    defaultAccent: Services.Colors.uptimeUnderline
    /// The options (WidgetCatalog), fallbacks filled in.
    readonly property var opts: Services.WidgetCatalog.values("uptime", instance)
    /// Seconds since boot from the last read (-1 before the first). The
    /// text is a binding on it, so a changed format shows at once.
    property real seconds: -1
    text: seconds < 0 ? "..." : formatUptime(seconds)

    // Fixed modes rather than a template: the default "auto" drops leading zero
    // units, which a placeholder string can't express.
    function formatUptime(seconds) {
        let s = Math.floor(seconds);
        let d = Math.floor(s / 86400);
        let h = Math.floor((s % 86400) / 3600);
        let m = Math.floor((s % 3600) / 60);
        switch (root.opts.format) {
        case "dhm": return d + "d " + h + "h " + m + "m";
        case "hm":  return Math.floor(s / 3600) + "h " + m + "m";
        case "d":   return d + "d";
        case "long": return root.inWords(d, h, m);
        default:
            if (d > 0) return d + "d " + h + "h " + m + "m";
            if (h > 0) return h + "h " + m + "m";
            return m + "m";
        }
    }

    /// "3 days, 4 hours, 20 minutes": units that are 0 left out (but never
    /// all of them).
    function inWords(d, h, m) {
        const word = (n, unit) => n + " " + unit + (n === 1 ? "" : "s");
        const out = [];
        if (d > 0) out.push(word(d, "day"));
        if (h > 0) out.push(word(h, "hour"));
        if (m > 0 || out.length === 0) out.push(word(m, "minute"));
        return out.join(", ");
    }

    // Native file read (no Process spawn). /proc has no inotify, so re-read on a timer.
    FileView {
        id: uptimeView
        path: "file:///proc/uptime"
        onLoaded: {
            try {
                const secs = parseFloat(this.text().trim().split(" ")[0]);
                if (isNaN(secs))
                    throw new Error("no number in " + JSON.stringify(this.text()));
                root.seconds = secs;
            } catch (e) {
                console.warn("Uptime: parse error:", e);
            }
        }
    }

    Timer {
        interval: root.opts.intervalSec * 1000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: uptimeView.reload()
    }
}
