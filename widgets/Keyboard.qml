import QtQuick
import Quickshell
import "../services" as Services
import "../components/bar" as BarUi

/// Keyboard: layout name + Caps / Num Lock, modelled on Dux Shell's
/// KeyboardLayoutName and CapsLockIndicator (MIT). X11 has no lock-key events,
/// so `xset q` is read every second; Caps Lock toggles show the OSD.
/// Clicks and scroll follow its Click & scroll options; by default a left
/// click moves to the next of the instance's `layouts` (e.g. "us,ca") via
/// setxkbmap.
BarUi.BarWidget {
    id: root

    readonly property bool preview: bar?.preview === true
    property bool initialized: false
    readonly property bool watching: initialized && !preview
    onWatchingChanged: Services.KeyboardState.watch(watching)
    Component.onCompleted: initialized = true
    Component.onDestruction: if (watching) Services.KeyboardState.watch(false)

    readonly property string layout: preview
        ? Services.WidgetCatalog.sample("keyboard") ?? "us" : Services.KeyboardState.layout
    readonly property bool caps: !preview && Services.KeyboardState.caps
    readonly property bool num: !preview && Services.KeyboardState.num

    readonly property var layouts: String(instance.layouts ?? "").split(",").map(s => s.trim()).filter(s => s)

    icon: "keyboard"
    defaultAccent: Services.Colors.color13

    /// Switch `step` places along `layouts` (1 = the next one).
    function cycle(step) {
        const i = layouts.indexOf(layout);
        const next = layouts[((i < 0 && step < 0 ? 0 : i) + step + layouts.length) % layouts.length];
        Quickshell.execDetached(["setxkbmap", next]);
        Services.KeyboardState.layout = next;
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

    Connections {
        target: Services.KeyboardState
        enabled: root.watching && (root.instance.capsOsd ?? true)
        function onCapsToggled() {
            Services.Osd.showMessage("caps", Services.Icons.glyph("caps", "nerd"),
                root.caps ? "Caps Lock on" : "Caps Lock off");
        }
    }
}
