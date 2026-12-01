import QtQuick
import Quickshell
import "../services" as Services
import "../components/bar" as BarUi
import "../lib" as Lib

/// Keyboard: layout name + Caps / Num Lock, modelled on Dux Shell's
/// KeyboardLayoutName and CapsLockIndicator (MIT). X11 has no lock-key events,
/// so `xset q` is read every second; Caps Lock toggles show the OSD.
/// Clicks and scroll follow its Click & scroll options; by default a left
/// click moves to the next of the instance's `layouts` (e.g. "us,ca") via
/// setxkbmap.
BarUi.BarWidget {
    id: root

    property string layout: ""
    property bool caps: false
    property bool num: false
    property bool ready: false     // first read done (no OSD for the initial state)
    /// The options editor's preview: no polling, a sample layout.
    readonly property bool preview: bar?.preview === true
    Component.onCompleted: if (preview) layout = Services.WidgetCatalog.sample("keyboard") ?? "us"

    readonly property var layouts: String(instance.layouts ?? "").split(",").map(s => s.trim()).filter(s => s)

    icon: "keyboard"
    defaultAccent: Services.Colors.color13

    /// Switch `step` places along `layouts` (1 = the next one).
    function cycle(step) {
        const i = layouts.indexOf(layout);
        const next = layouts[((i < 0 && step < 0 ? 0 : i) + step + layouts.length) % layouts.length];
        Quickshell.execDetached(["setxkbmap", next]);
        root.layout = next;
        Services.Osd.showMessage("layout", Services.Icons.glyph("keyboard", "nerd"), "Layout: " + next.toUpperCase());
    }

    BarUi.WidgetActions {
        anchors.fill: parent
        bar: root.bar
        instance: root.instance
        rows: Services.WidgetCatalog.actionsFor("keyboard")
        builtins: ({ next: () => root.cycle(1), cycle: dir => root.cycle(dir === "down" ? 1 : -1) })
        // Nothing to switch between: not clickable, as before.
        unavailable: root.layouts.length > 1 ? [] : ["next", "cycle"]
    }

    text: {
        const on = Services.Icons.hex(Services.Colors.yellow);
        let t = (instance.showLayout ?? true) ? root.layout.toUpperCase() : "";
        if (root.caps) t += (t ? " " : "") + "<font color='" + on + "'>"
            + Services.Icons.span(Services.Icons.glyph("caps", root.instance.iconSet ?? "auto"),
                root.instance.iconSet ?? "auto", Services.Colors.yellow) + "</font>";
        if (root.num && (instance.showNum ?? false)) t += (t ? " " : "") + "<font color='" + on + "'>NUM</font>";
        return t;
    }

    onCapsChanged: if (ready && (instance.capsOsd ?? true))
        Services.Osd.showMessage("caps", Services.Icons.glyph("caps", "nerd"),
            caps ? "Caps Lock on" : "Caps Lock off")

    Lib.PolledProcess {
        command: ["xset", "q"]
        interval: 1000
        running: !root.preview
        onOutput: text => {
            root.caps = /Caps Lock:\s+on/.test(text);
            root.num = /Num Lock:\s+on/.test(text);
            root.ready = true;
        }
    }
    Lib.PolledProcess {
        command: ["setxkbmap", "-query"]
        interval: 5000
        running: !root.preview
        onOutput: text => {
            const m = text.match(/^layout:\s+(\S+)/m);
            if (m) root.layout = m[1].split(",")[0];
        }
    }
}
