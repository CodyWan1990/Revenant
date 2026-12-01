import QtQuick
import Quickshell
import "services" as Services
import "widgets" as Widgets
import "lib/LegacyOptions.js" as LegacyOptions

/// The format widgets read their options through WidgetCatalog.values():
/// Clock (parts in order, a part hidden by an empty format, coloured text,
/// icons), Uptime (each format, in words), Network (bytes or bits), Media
/// (hide when paused, preferred player), Weather (town, sky, feels like)
/// and Workspaces (the colour for a workspace on another monitor). The
/// user's own instances, as stored, keep their old look.
/// Run with scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: root
    property int failures: 0
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }
    function eq(a, b) { return JSON.stringify(a) === JSON.stringify(b); }

    /// Every visible Text's text under `item`, in tree order.
    function texts(item, out) {
        for (const child of item.children) {
            if (child.visible && child instanceof Text) out.push(child.text);
            texts(child, out);
        }
        return out;
    }
    function strip(markup) { return String(markup).replace(/<[^>]*>/g, ""); }

    Item {
        // The user's clocks as stored (settings.json i3w53 / i3w03).
        Widgets.Clock { id: userClock; instance: ({ type: "clock", style: "none", color: "green", iconSet: "auto",
            weekdayFormat: "dddd", dateFormat: "MMMM dd yyyy,", timeIcon: false, timeFormat: "hh:mm AP" }) }
        Widgets.Clock { id: clock }
        Widgets.Uptime { id: uptime }
        Widgets.Network { id: network }
        Widgets.Weather { id: weather }
        Widgets.Workspaces { id: workspaces }
    }

    function clockCases() {
        console.warn("— Clock");
        const now = userClock.now;
        const user = texts(userClock, []);
        check(user.length === 3 && strip(user[0]).endsWith(now.toLocaleDateString(Qt.locale(), "dddd"))
            && user[1] === now.toLocaleDateString(Qt.locale(), "MMMM dd yyyy,")
            && user[2] === now.toLocaleTimeString(Qt.locale(), "hh:mm AP"),
            "the user's clock: weekday, date, time, no clock icon (" + user + ")");

        clock.instance = { show: ["time", "day"], timeIcon: false, dayIcon: false };
        let t = texts(clock, []);
        check(eq(t, [now.toLocaleTimeString(Qt.locale(), "hh:mm AP"), now.toLocaleDateString(Qt.locale(), "dddd")]),
            "show: only those parts, in that order, without icons (" + t + ")");
        clock.instance = { weekdayFormat: "", timeFormat: "HH:mm" };
        t = texts(clock, []);
        check(eq(clock.parts, ["date", "time"]) && t.length === 2 && strip(t[1]).endsWith(now.toLocaleTimeString(Qt.locale(), "HH:mm")),
            "an empty format still hides its part (" + t + ")");
        check(eq(LegacyOptions.clockParts({ show: ["date", "day"], dateFormat: "" }), ["day"]), "…also with show set");
        clock.instance = { show: ["day"], color: "red", colorText: true };
        const label = (function find(item) {
            for (const c of item.children) { if (c instanceof Text && c.visible) return c; const hit = find(c); if (hit) return hit; }
            return null;
        })(clock);
        check(label && Qt.colorEqual(label.color, Services.Colors.red), "Coloured text: the widget's colour");
        clock.instance = { show: ["day"] };
        check(Qt.colorEqual(label.color, Services.Colors.foreground), "…else the bar's text colour");
        clock.instance = { show: ["time"], timeFormat: "HH:mm:ss" };
        check(clock.timeFormat === "HH:mm:ss" && clock.resources.some(c => c.precision === SystemClock.Seconds),
            "a time format with seconds ticks every second");
        clock.instance = { show: ["date"], timeFormat: "HH:mm:ss" };
        check(clock.timeFormat === "", "…but not while the time is hidden");
    }

    function uptimeCases() {
        console.warn("— Uptime");
        const s = 3 * 86400 + 4 * 3600 + 20 * 60 + 7;
        const as = format => { uptime.instance = format === undefined ? {} : { format: format }; return uptime.formatUptime(s); };
        check(as(undefined) === "3d 4h 20m" && as("dhm") === "3d 4h 20m" && as("hm") === "76h 20m" && as("d") === "3d",
            "the four short formats");
        check(as("long") === "3 days, 4 hours, 20 minutes", "in words (" + as("long") + ")");
        check(uptime.inWords(0, 1, 0) === "1 hour" && uptime.inWords(0, 0, 0) === "0 minutes" && uptime.inWords(1, 0, 1) === "1 day, 1 minute",
            "in words: zero units left out, singulars");
        uptime.instance = { format: "long" };
        uptime.seconds = 3600 * 2;
        check(uptime.text === "2 hours", "the shown text follows the format at once");
        uptime.instance = { format: "hm" };
        check(uptime.text === "2h 0m", "…when it changes too");
        check(uptime.resources.some(c => c.interval === 60000), "updates every 60s by default");
    }

    function networkCases() {
        console.warn("— Network");
        const stats = Services.SystemStats;
        check(stats.formatRate(1250000, true) === "10.0Mb/s" && stats.formatRate(100, true) === "800b/s"
            && stats.formatRate(2500, true) === "20.0kb/s" && stats.formatRate(1250000) === "1.2MB/s",
            "formatRate: bits in powers of 1000, bytes as before");
        network.instance = {};
        check(network.text === "↓" + stats.netRx + " ↑" + stats.netTx, "bytes by default (" + network.text + ")");
        network.instance = { units: "bits", format: "{rx}/{tx}" };
        check(network.text === stats.formatRate(stats.netRxBps, true) + "/" + stats.formatRate(stats.netTxBps, true),
            "bits, with the format (" + network.text + ")");
    }

    function weatherCases() {
        console.warn("— Weather");
        const w = Services.Weather.internal;
        w.loaded = true; w.temp = 14; w.feelsLike = 12; w.description = "Cloudy"; w.cityName = "Paris";
        weather.instance = {};
        const unit = Services.Weather.unitSymbol;
        const plain = () => strip(texts(weather, [])[0] ?? "").trim();
        check(plain().endsWith("14" + unit) && !plain().includes("Paris") && !plain().includes("Cloudy"), "temperature only by default (" + plain() + ")");
        weather.instance = { showCity: true, showCondition: true, showFeelsLike: true };
        check(plain().endsWith("Paris 14" + unit + " Cloudy (feels 12" + unit + ")"), "town, sky, feels like (" + plain() + ")");
        weather.instance = { showUnit: false, showFeelsLike: true };
        check(plain().endsWith("14 (feels 12\u00b0)"), "without the unit (" + plain() + ")");
    }

    function workspacesCases() {
        console.warn("— Workspaces");
        workspaces.instance = {};
        check(Qt.colorEqual(workspaces.visibleColor, Services.Colors.yellow), "on another monitor: yellow by default");
        workspaces.instance = { visibleColor: "cyan", format: "{index}" };
        check(Qt.colorEqual(workspaces.visibleColor, Services.Colors.color6) && workspaces.opts.format === "{index}"
            && workspaces.opts.tagScale === 1.3, "…its own colour; other options with fallbacks");
    }

    function mediaCases() {
        console.warn("— Media");
        check(Services.Media.pick("") === Services.Media.playingPlayer && Services.Media.pick("spotify") === Services.Media.playingPlayer,
            "pick(): the playing player when none matches");
        const st = Services.Media.playbackStates;
        const fake = (identity, state) => ({ identity: identity, playbackState: state,
            isPlaying: state === st.playing, trackTitle: identity, trackArtist: "" });
        const spotifyPaused = fake("Spotify", st.paused);
        const firefoxPlaying = fake("Mozilla Firefox", st.playing);
        const spotifyPlaying = fake("Spotify", st.playing);
        const stopped = fake("mpv", st.stopped);
        const pickFrom = Services.Media.pickFrom;
        check(pickFrom([spotifyPaused, firefoxPlaying], "spotify") === firefoxPlaying,
            "pick(): a paused preferred player gives way to one playing");
        check(pickFrom([firefoxPlaying, spotifyPlaying], "spotify") === spotifyPlaying, "…a playing preferred one wins");
        check(pickFrom([stopped, spotifyPaused], "spotify") === spotifyPaused, "…paused preferred when nothing plays");
        check(pickFrom([spotifyPaused, firefoxPlaying], "") === spotifyPaused && pickFrom([stopped], "spotify") === null,
            "…no preference: the first not stopped, as before");
        const both = mediaComponent.createObject(root, { instance: { hideWhenPaused: true, preferredPlayer: "spotify" } });
        both.activePlayer = pickFrom([spotifyPaused, firefoxPlaying], both.opts.preferredPlayer);
        check(both.shown && both.implicitWidth > 0, "Hide when paused + Preferred player: shown while another app plays");
        both.destroy();
        const media = mediaComponent.createObject(root, { instance: { hideWhenPaused: true } });
        check(media.opts.hideWhenPaused === true && media.opts.maxChars === 35, "Media reads its options");
        check(!media.shown && media.implicitWidth === 0, "no player: nothing to show");
        media.destroy();
    }
    Component { id: mediaComponent; Widgets.Media {} }

    Component.onCompleted: {
        clockCases();
        uptimeCases();
        networkCases();
        weatherCases();
        workspacesCases();
        mediaCases();
        console.warn(failures === 0 ? "RESULT: all widget-format tests passed"
                                    : "RESULT: " + failures + " widget-format test(s) FAILED");
    }
}
