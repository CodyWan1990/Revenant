pragma Singleton

import QtQuick
import "." as Services

/// Tiny template helper for widget display formats.
/// Widgets expose a `format` option like "{used}/{total}GB ({pct}%)" via
/// services/WidgetCatalog.qml; this expands it. Values may contain RichText markup
/// (the colored <font> spans the monitors use), so nothing is escaped here —
/// callers escape untrusted parts before handing them over.
QtObject {
    /// Replace every {name} in tmpl with vals[name]. Unknown names expand to "".
    function fill(tmpl, vals) {
        return String(tmpl).replace(/\{(\w+)\}/g, (m, k) => vals[k] !== undefined ? String(vals[k]) : "");
    }

    /// The temperature unit Weather uses: "°C", or "°F" with imperial units.
    readonly property string tempUnit: Services.Settings.weatherUnits === "imperial" ? "\u00b0F" : "\u00b0C"
    /// A reading taken in °C, shown in that unit: temp(52) = "52°C" or
    /// "126°F". Readings and thresholds stay °C everywhere else.
    function temp(celsius) {
        const value = tempUnit === "\u00b0F" ? celsius * 9 / 5 + 32 : celsius;
        return Math.round(value) + tempUnit;
    }

    /// Strip <img> from a notification body before it reaches a StyledText.
    ///
    /// The freedesktop spec's markup subset is <b> <i> <u> <a> <img>, and any
    /// session-bus peer can send it. Qt honours <img src="..."> by fetching the
    /// URL, so an unread notification is enough to leak a read-receipt and the
    /// machine's IP, or to pull a local file into the rendered surface. The
    /// other four tags are inert; only this one reaches out.
    function safeMarkup(s) {
        return String(s ?? "").replace(/<\s*img\b[^>]*>/gi, "");
    }

    /// Plain text for a RichText label (BarText renders rich text): a device
    /// or network name chosen by someone else must not inject markup.
    function escapeHtml(s) {
        return String(s ?? "").replace(/&/g, "&amp;").replace(/</g, "&lt;")
            .replace(/>/g, "&gt;").replace(/"/g, "&quot;");
    }

    /// Whether a notification link is safe to hand to xdg-open on a click.
    /// The href is attacker-chosen, and Qt.openUrlExternally will happily launch
    /// a file:// path or a registered custom scheme.
    function openableUrl(url) {
        return /^(https?|mailto):/i.test(String(url ?? ""));
    }

    /// A network link speed as "100 Mb/s" or "2.5 Gb/s", from Mb/s as a
    /// number (Wifi.wired.linkSpeed) or as nmcli prints it ("1000 Mb/s").
    /// "" when unknown (nmcli's "unknown", 0, a negative or no value).
    function linkSpeed(speed) {
        const mbps = typeof speed === "number" ? speed : parseFloat(String(speed ?? ""));
        if (!(mbps > 0)) return "";
        return mbps >= 1000 ? Math.round(mbps / 100) / 10 + " Gb/s" : Math.round(mbps) + " Mb/s";
    }

    /// "just now", "5 min ago", "today 14:05", "Mon 3 Nov 14:05" for a time
    /// in ms since the epoch.
    function ago(ms) {
        const s = Math.max(0, Math.round((Date.now() - ms) / 1000));
        if (s < 60) return "just now";
        if (s < 3600) return Math.floor(s / 60) + " min ago";
        const d = new Date(ms);
        const time = Qt.formatTime(d, "hh:mm");
        if (new Date().toDateString() === d.toDateString()) return "today " + time;
        return Qt.formatDate(d, "ddd d MMM") + " " + time;
    }
}
