import QtQuick
import Quickshell
import "services" as Services
import "widgets" as Widgets
import "components/bar" as BarUi

/// Click & scroll (WidgetCatalog `action` rows run by WidgetActions) on the
/// ten widgets that have them. With no action keys set (the user's own
/// instances as stored, and empty ones) every gesture does what the widget's
/// hard-coded handler did; a set action replaces it; on a preview bar nothing
/// runs. Effects are watched on stand-ins: a fake sink, player and Control
/// Center, the Actions signals, Do Not Disturb, the widgets' popups;
/// commands only reach tests/bin fakes (notify-send, setxkbmap).
/// Run with scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: root
    property int failures: 0
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }
    function eq(a, b) { return JSON.stringify(a) === JSON.stringify(b); }

    /// The first object under `item` (children and non-visual resources,
    /// where PopupWindows live) that `pred` accepts.
    function find(item, pred) {
        for (const child of new Set([...(item.data ?? []), ...(item.children ?? []), ...(item.resources ?? [])])) {
            if (child === item) continue;
            if (pred(child)) return child;
            const hit = find(child, pred);
            if (hit) return hit;
        }
        return null;
    }
    function actionsOf(widget) { return find(widget, o => typeof o.run === "function" && o.actions !== undefined && o.rows !== undefined); }
    function popupOf(widget) { return find(widget, o => o.isOpen !== undefined && o.parentWidget !== undefined); }
    /// Run a gesture; returns whether it ran.
    function gesture(widget, name, dir) { return actionsOf(widget).run(name, dir ?? ""); }
    /// Open → close by two left clicks; the popup is closed again at once
    /// (its outside-click watcher runs only while it's open).
    function togglesPopup(widget, name) {
        const popup = popupOf(widget);
        if (!popup || popup.isOpen) return false;
        gesture(widget, name);
        const opened = popup.isOpen;
        gesture(widget, name);
        const closed = !popup.isOpen;
        popup.close();
        return opened && closed;
    }

    // The Actions bus and Do Not Disturb, watched.
    property var signalled: []
    Connections {
        target: Services.Actions
        function onLauncher() { root.signalled.push("launcher"); }
        function onWindowswitcher() { root.signalled.push("windowswitcher"); }
        function onProcesses() { root.signalled.push("processes"); }
    }
    function takeSignals() { const out = signalled; signalled = []; return out; }
    function batchFourCases() {
        check(actionsOf(menu)?.actions.left === "open", "the launcher button has the same default action as before");
        check(actionsOf(menu) && gesture(menu, "left") && eq(takeSignals(), ["launcher"]),
            "the launcher button's default action actually opens the launcher");
        menu.instance = { type: "menu", onLeftClick: "none", onMiddleClick: "open" };
        check(actionsOf(menu) && !gesture(menu, "left") && gesture(menu, "middle") && eq(takeSignals(), ["launcher"]),
            "launcher opens on the configured button and not on left click");
        clipboard.running = false;
        check(clipboard.visible, "clipboard says off by default rather than hiding");
        clipboard.instance = { type: "clipboard", hideWhenOff: true };
        check(!clipboard.visible, "clipboard hides when off if requested");
        clipboard.running = true;
        check(clipboard.visible, "clipboard returns when the history is available");
    }
    function dndFlips(widget, name) {
        const before = Services.NotifManager.dndEnabled;
        gesture(widget, name);
        const flipped = Services.NotifManager.dndEnabled === !before;
        Services.NotifManager.dndEnabled = before;
        return flipped;
    }

    BarUi.PreviewBar { id: previewBar }

    // A real window as the bar, so the widgets' popups can open.
    FloatingWindow {
        id: bar
        implicitWidth: 1200
        implicitHeight: 30
        visible: true
        readonly property bool preview: false
        readonly property int fontSize: 14
        readonly property int smallFontSize: 12
        readonly property string fontFamily: Services.Settings.fontFamily
        readonly property var profile: Services.Settings.sharedBar
        readonly property QtObject controlCenter: QtObject {
            property var sections: []
            function toggleSection(section, widget) { sections = sections.concat([section]); }
        }

        Row {
            // The user's instances, as stored in settings.json.
            Widgets.Clock { id: userClock; bar: bar; height: 30
                instance: ({ id: "i3w53", type: "clock", style: "none", color: "green", iconSet: "auto", surface: "inherit",
                             weekdayFormat: "dddd", dateFormat: "MMMM dd yyyy,", timeIcon: false, timeFormat: "hh:mm AP" }) }
            Widgets.Audio { id: userAudio; bar: bar; height: 30
                instance: ({ id: "i3w64", type: "audio", style: "none", color: "orange", iconSet: "auto", surface: "inherit" }) }
            Widgets.Media { id: userMedia; bar: bar; height: 30
                instance: ({ id: "i3w62", type: "media", style: "none", color: "auto", iconSet: "auto", surface: "inherit", visualizer: "both" }) }
            Widgets.Workspaces { id: userWorkspaces; bar: bar; height: 30
                instance: ({ id: "i3w01", type: "workspaces", style: "none", color: "auto", iconSet: "auto", surface: "inherit",
                             format: "{indicator} {index}", indicator: "\uf444", bold: true, tagScale: 1, itemSpacing: 10, tagPadding: 2,
                             underlineHeight: 0, vacantMode: "inherit", scrollEnabled: false }) }
            Widgets.ControlCenter { id: userControlCenter; bar: bar; height: 30
                instance: ({ id: "wmgltoi", type: "controlCenter", style: "none", color: "auto", iconSet: "auto", surface: "inherit",
                             showNetwork: false, showNetworkName: false, showBluetooth: false, openOn: "notifications" }) }
            Widgets.ControlCenter { id: plainControlCenter; bar: bar; height: 30
                instance: ({ id: "w1nwukm", type: "controlCenter", style: "none", color: "auto", iconSet: "auto", surface: "inherit" }) }
            Widgets.SysMonitor { id: userSysMonitor; bar: bar; height: 30
                instance: ({ id: "wu5u2sk", type: "sysMonitor", style: "underline", color: "auto", iconSet: "auto", surface: "inherit",
                             format: "{ghz}GHz ({pct}){temp}", labelStyle: "icon", cpuClock: true, memUsed: true, gpuVram: true, gpuCustom: "" }) }
            // Types the user has none of: defaults.
            Widgets.Brightness { id: brightness; bar: bar; height: 30; instance: ({ type: "brightness" }) }
            Widgets.Notifications { id: notifications; bar: bar; height: 30; instance: ({ type: "notifications" }) }
            Widgets.Keyboard { id: keyboard; bar: bar; height: 30; instance: ({ type: "keyboard", layouts: "us,ca" }) }
            Widgets.Custom { id: custom; bar: bar; height: 30; instance: ({ type: "custom" }) }
            Widgets.Menu { id: menu; bar: bar; height: 30; instance: ({ type: "menu" }) }
            Widgets.Clipboard { id: clipboard; bar: previewBar; height: 30; instance: ({ type: "clipboard" }) }
        }
    }

    function clockCases() {
        console.warn("— Clock");
        check(eq(actionsOf(userClock).actions, { left: "calendar", middle: "none", right: "none" }),
            "the user's clock: left shows the calendar, nothing else");
        check(togglesPopup(userClock, "left"), "left click opens the calendar, a second one closes it");
        gesture(userClock, "left");
        const calendar = popupOf(userClock);
        const deltas = find(calendar.contentItem, o => typeof o.feed === "function");
        check(!!deltas, "the calendar has a wheel step handler");
        if (deltas) {
            userClock.viewDate = new Date(2026, 0, 1);
            deltas.feed(90, 0);
            deltas.feed(-60, 10);
            deltas.feed(-60, 20);
            check(userClock.viewDate.getMonth() === 1, "reversing a partial notch advances the calendar one month");
            deltas.feed(-90, 30);
            deltas.feed(-30, 330);
            check(userClock.viewDate.getMonth() === 1, "a new calendar gesture does not complete the old notch");
        }
        calendar.close();
        check(!gesture(userClock, "middle") && !gesture(userClock, "right"), "middle and right click do nothing");
        userClock.instance = Object.assign({}, userClock.instance, { onLeftClick: "panel:launcher" });
        check(gesture(userClock, "left") && eq(takeSignals(), ["launcher"]) && !popupOf(userClock).isOpen,
            "Left click set to the launcher: opens that instead of the calendar");
    }

    function audioCases() {
        console.warn("— Audio");
        check(eq(actionsOf(userAudio).actions, { left: "mute", middle: "none", right: "popup", scroll: "volume" }),
            "the user's audio: mute, nothing, popup, volume");
        const sink = { audio: { muted: false, volume: 0.5 } };
        const source = { audio: { muted: false, volume: 0.5 } };
        userAudio.sink = sink;
        userAudio.source = source;
        gesture(userAudio, "left");
        check(sink.audio.muted === true, "left click mutes the output");
        gesture(userAudio, "left");
        check(sink.audio.muted === false && source.audio.muted === false, "…and unmutes it (the microphone untouched)");
        check(togglesPopup(userAudio, "right"), "right click opens the volume popup, a second one closes it");
        check(!gesture(userAudio, "middle"), "middle click does nothing");
        gesture(userAudio, "scroll", "up");
        check(Math.abs(sink.audio.volume - 0.55) < 1e-9, "scroll up: +5% (" + sink.audio.volume + ")");
        for (let i = 0; i < 4; i++)
            gesture(userAudio, "scroll", "up");
        check(Math.abs(sink.audio.volume - 0.75) < 1e-9, "…5% per notch");
        sink.audio.volume = 0.98;
        gesture(userAudio, "scroll", "up");
        check(sink.audio.volume === 1, "…capped at Loudest allowed (100%)");
        gesture(userAudio, "scroll", "down");
        check(Math.abs(sink.audio.volume - 0.95) < 1e-9, "scroll down: -5%");
        userAudio.instance = Object.assign({}, userAudio.instance, { onLeftClick: "micMute", onScroll: "none" });
        gesture(userAudio, "left");
        check(source.audio.muted === true && sink.audio.muted === false, "Left click set to the microphone: mutes that instead");
        check(!gesture(userAudio, "scroll", "up") && Math.abs(sink.audio.volume - 0.95) < 1e-9, "Scroll set to nothing: the volume stays");
    }

    function brightnessCases() {
        console.warn("— Brightness");
        check(eq(actionsOf(brightness).actions, { left: "popup", middle: "none", right: "none", scroll: "none" }),
            "defaults: left shows the slider, no scroll (as before)");
        check(togglesPopup(brightness, "left"), "left click opens the slider, a second one closes it");
        check(!gesture(brightness, "scroll", "up"), "scroll does nothing by default");
        brightness.instance = { type: "brightness", onScroll: "adjust", scrollStep: 10, minPercent: 5 };
        brightness.brightnessPercent = 50;
        gesture(brightness, "scroll", "down");
        check(brightness.brightnessPercent === 40, "Scroll set to Change the brightness: down 10% (" + brightness.brightnessPercent + ")");
        brightness.brightnessPercent = 8;
        gesture(brightness, "scroll", "down");
        check(brightness.brightnessPercent === 5, "…never below Lowest brightness");
        brightness.brightnessPercent = 97;
        gesture(brightness, "scroll", "up");
        check(brightness.brightnessPercent === 100, "…nor above 100%");
    }

    property var player: ({
        isPlaying: true, trackTitle: "Song", trackArtist: "Artist", trackAlbum: "", identity: "spotify",
        canTogglePlaying: true, canGoNext: true, canGoPrevious: true, canSeek: true, calls: [],
        togglePlaying() { this.calls.push("toggle"); }, next() { this.calls.push("next"); },
        previous() { this.calls.push("previous"); }, seek(offset) { this.calls.push("seek " + offset); }
    })
    function mediaCases() {
        console.warn("— Media");
        userMedia.activePlayer = player;
        check(eq(actionsOf(userMedia).actions, { left: "popup", middle: "none", right: "none", scroll: "none" }),
            "the user's player: left shows the player, nothing else");
        check(togglesPopup(userMedia, "left"), "left click on the song opens the player, a second one closes it");
        check(!gesture(userMedia, "middle") && !gesture(userMedia, "right") && !gesture(userMedia, "scroll", "up")
            && player.calls.length === 0, "middle, right and scroll do nothing, the player untouched");
        userMedia.instance = Object.assign({}, userMedia.instance, { onMiddleClick: "playPause", onScroll: "skip" });
        gesture(userMedia, "middle");
        gesture(userMedia, "scroll", "down");
        gesture(userMedia, "scroll", "up");
        check(eq(player.calls, ["toggle", "next", "previous"]), "set: middle plays/pauses, scroll down next, up previous (" + player.calls + ")");
        userMedia.instance = Object.assign({}, userMedia.instance, { onScroll: "seek" });
        gesture(userMedia, "scroll", "up");
        check(player.calls[3] === "seek 5", "Scroll set to move through the song: +5 s");
        player.canGoNext = false;
        userMedia.instance = Object.assign({}, userMedia.instance, { onScroll: "skip" });
        gesture(userMedia, "scroll", "down");
        check(player.calls.length === 4, "a player that can't skip isn't asked to");
    }

    function workspacesCases() {
        console.warn("— Workspaces");
        const actions = actionsOf(userWorkspaces);
        check(eq(actions.actions, { middle: "none", right: "none" }) && !actions.clickable,
            "the user's workspaces: middle and right do nothing, so the runner takes no clicks (buttons keep theirs)");
        userWorkspaces.instance = Object.assign({}, userWorkspaces.instance, { onRightClick: "panel:windowswitcher" });
        check(actions.clickable && gesture(userWorkspaces, "right") && eq(takeSignals(), ["windowswitcher"]),
            "Right click set to the window switcher: opens it");
        check(!gesture(userWorkspaces, "left"), "…a left click between buttons still does nothing");
        const z = Array.from(actions.parent.children);
        check(z.indexOf(actions) < z.findIndex(c => c.effectiveStyle !== undefined), "the runner is under the buttons");
    }

    function controlCenterCases() {
        console.warn("— Control Center");
        check(eq(actionsOf(userControlCenter).actions, { left: "open", middle: "none", right: "dnd" }),
            "the user's Control Center: open, nothing, Do Not Disturb");
        gesture(userControlCenter, "left");
        gesture(plainControlCenter, "left");
        check(eq(bar.controlCenter.sections, ["notifications", "last"]), "left click opens it on Opens to (" + bar.controlCenter.sections + ")");
        check(dndFlips(userControlCenter, "right"), "right click turns Do Not Disturb on or off");
        check(!gesture(userControlCenter, "middle"), "middle click does nothing");
        userControlCenter.instance = Object.assign({}, userControlCenter.instance, { onRightClick: "none", onMiddleClick: "notifications" });
        const dnd = Services.NotifManager.dndEnabled;
        check(!gesture(userControlCenter, "right") && Services.NotifManager.dndEnabled === dnd, "Right click set to nothing: Do Not Disturb stays");
        gesture(userControlCenter, "middle");
        check(bar.controlCenter.sections[2] === "notifications", "Middle click set to notifications: opens it there");
    }

    function notificationsCases() {
        console.warn("— Notifications");
        check(eq(actionsOf(notifications).actions, { left: "popup", middle: "none", right: "dnd" }),
            "defaults: list, nothing, Do Not Disturb");
        check(togglesPopup(notifications, "left"), "left click opens the list, a second one closes it");
        check(dndFlips(notifications, "right"), "right click turns Do Not Disturb on or off");
        notifications.instance = { type: "notifications", onLeftClick: "dnd", onRightClick: "panel:launcher" };
        check(dndFlips(notifications, "left") && !popupOf(notifications).isOpen, "Left click set to Do Not Disturb: no list");
        check(gesture(notifications, "right") && eq(takeSignals(), ["launcher"]), "Right click set to the launcher: opens it");
    }

    function keyboardCases() {
        console.warn("— Keyboard");
        const actions = actionsOf(keyboard);
        check(eq(actions.actions, { left: "next", middle: "none", right: "none", scroll: "none" }) && actions.clickable,
            "two layouts: left switches to the next one");
        Services.KeyboardState.layout = "us";
        gesture(keyboard, "left");
        check(keyboard.layout === "ca", "left click: us → ca");
        gesture(keyboard, "left");
        check(keyboard.layout === "us", "…and round again");
        check(!gesture(keyboard, "scroll", "down"), "scroll does nothing by default");
        keyboard.instance = { type: "keyboard", layouts: "us,ca,de", onScroll: "cycle" };
        gesture(keyboard, "scroll", "up");
        check(keyboard.layout === "de", "Scroll set to switch: up goes back (" + keyboard.layout + ")");
        gesture(keyboard, "scroll", "down");
        check(keyboard.layout === "us", "…down goes on");
        keyboard.instance = { type: "keyboard", layouts: "us" };
        check(actions.actions.left === "none" && !actions.clickable, "one layout: nothing to click, as before");
        keyboard.instance = { type: "keyboard" };
        check(!actions.clickable, "…none listed: the same");
    }

    function sysMonitorCases() {
        console.warn("— System monitor");
        check(eq(actionsOf(userSysMonitor).actions, { left: "popup", middle: "none", right: "none" }),
            "the user's monitor: left shows the details, nothing else");
        check(togglesPopup(userSysMonitor, "left"), "left click opens the details, a second one closes it");
        check(!gesture(userSysMonitor, "right") && takeSignals().length === 0, "right click does nothing by default");
        userSysMonitor.instance = Object.assign({}, userSysMonitor.instance, { onRightClick: "processes" });
        check(gesture(userSysMonitor, "right") && eq(takeSignals(), ["processes"]), "Right click set to the task manager: opens it");
    }

    property var ran: []
    Connections {
        id: customRan
        target: null
        function onRan(gesture, value) { root.ran = root.ran.concat([gesture + "=" + value]); }
    }
    function customCases() {
        console.warn("— Custom");
        const actions = actionsOf(custom);
        customRan.target = actions;
        check(!actions.clickable && actions.actions.left === "none", "no click command: not clickable, as before");
        custom.instance = { type: "custom", onClick: "notify-send clicked" };
        check(actions.actions.left === "cmd:notify-send clicked" && actions.clickable, "the older When clicked, run command is the left click");
        check(gesture(custom, "left") && eq(ran, ["left=cmd:notify-send clicked"]), "…and runs (tests/bin's notify-send)");
        const saved = Services.Settings.normalizeWidget({ type: "custom", onClick: "a", onLeftClick: "b", onMiddleClick: "c", onRightClick: "d", onScroll: "e" });
        check(saved.onClick === "a" && saved.onLeftClick === "b" && saved.onMiddleClick === "c" && saved.onRightClick === "d" && saved.onScroll === "e",
            "a save keeps the older command and every gesture's key");
        custom.instance = { type: "custom", onClick: "notify-send clicked", onLeftClick: "panel:launcher" };
        check(gesture(custom, "left") && eq(takeSignals(), ["launcher"]), "Left click set: replaces the older command");
        custom.instance = { type: "custom", onScroll: "cmd:notify-send {dir}" };
        check(!actions.clickable && gesture(custom, "scroll", "up") && ran[ran.length - 1] === "scroll=cmd:notify-send {dir}",
            "a scroll command runs; scroll alone makes it no click target");
    }

    function previewCases() {
        console.warn("— the preview bar runs nothing");
        const widgets = [userClock, userAudio, userMedia, userControlCenter, userSysMonitor, brightness, notifications, keyboard];
        keyboard.instance = { type: "keyboard", layouts: "us,ca" };
        custom.instance = { type: "custom", onClick: "notify-send never" };
        widgets.push(custom);
        const ranBefore = ran.length;
        let quiet = true;
        for (const w of widgets) {
            const real = w.bar;
            w.bar = previewBar;
            for (const g of ["left", "middle", "right", "scroll"])
                if (actionsOf(w).run(g, "up")) { quiet = false; console.warn("  ran in preview: " + w + " " + g); }
            w.bar = real;
        }
        check(quiet && ran.length === ranBefore && takeSignals().length === 0, "no gesture on any of them runs");
    }

    Timer {
        interval: 300
        running: true
        onTriggered: {
            clockCases();
            audioCases();
            brightnessCases();
            mediaCases();
            workspacesCases();
            controlCenterCases();
            notificationsCases();
            keyboardCases();
            sysMonitorCases();
            customCases();
            batchFourCases();
            previewCases();
            console.warn(root.failures === 0 ? "RESULT: all widget-click tests passed"
                                             : "RESULT: " + root.failures + " widget-click test(s) FAILED");
        }
    }
}
