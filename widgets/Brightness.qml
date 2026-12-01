import QtQuick
import QtQuick.Layouts
import "../services" as Services
import "../components" as Components
import "../components/bar" as BarUi
import "../lib" as Lib

/// Brightness widget — shows current brightness %. Clicks and scroll follow
/// its Click & scroll options (left click: the slider popup).
Item {
    id: root

    property var bar: null
    property var instance: ({})
    readonly property color accent: Services.Colors.byKey(instance.color, Services.Colors.brightnessUnderline)
    Layout.fillHeight: true
    // Hidden, at zero width, until the backend reports a backlight (desktops
    // have none; brightnessctl may be missing).
    visible: available || preview
    implicitWidth: visible ? brightItem.implicitWidth : 0

    property int brightnessPercent: 100
    property bool available: false
    /// The options editor's preview: no polling, a sample level.
    readonly property bool preview: bar?.preview === true
    Component.onCompleted: if (preview) brightnessPercent = parseInt(Services.WidgetCatalog.sample("brightness")) || 60

    // Backend is swappable (brightnessctl, light, …) as long as it speaks
    // brightnessctl's -m/set interface.
    readonly property string backend: instance.command ?? "brightnessctl"
    readonly property int minPercent: instance.minPercent ?? 1

    function brightnessIcon() {
        let set = root.instance.iconSet ?? "emoji";
        let acc = root.accent;
        if (brightnessPercent < 25) return Services.Icons.prefix("bright-low", set, acc);
        return Services.Icons.prefix("bright-high", set, acc);
    }

    BarUi.BarText {
        id: brightItem
        bar: root.bar
        style: root.instance.style ?? "underline"
        accent: root.accent
        small: false
        text: root.brightnessIcon() + root.brightnessPercent + "%"
    }

    BarUi.WidgetActions {
        anchors.fill: parent
        bar: root.bar
        instance: root.instance
        rows: Services.WidgetCatalog.actionsFor("brightness")
        builtins: ({
            popup: () => brightPopup.isOpen ? brightPopup.close() : brightPopup.open(),
            adjust: dir => root.setPercent(root.brightnessPercent + (dir === "up" ? 1 : -1) * (root.instance.scrollStep ?? 5))
        })
    }

    /// Set the backlight, kept between Lowest brightness and 100%.
    function setPercent(percent) {
        const pct = Math.round(Math.max(minPercent, Math.min(100, percent)));
        brightnessPercent = pct;
        setProc.run([backend, "set", pct + "%"]);
    }

    Lib.PolledProcess {
        id: brightPoll
        // The backend is a setting: passed as $1, never pasted into the script.
        // A missing backend prints nothing.
        command: ["sh", "-c", 'command -v "$1" >/dev/null 2>&1 && "$1" -m', "sh", root.backend]
        interval: (root.instance.intervalSec ?? 5) * 1000
        running: !root.preview
        onOutput: text => root.applyReading(text)
    }

    /// brightnessctl -m prints "device,class,current,percent%,max". Without a
    /// backlight it falls back to another class (keyboard LEDs), so only a
    /// "backlight" line counts.
    function applyReading(text) {
        const parts = text.trim().split("\n")[0].split(",");
        const pct = parts.length >= 4 ? parseInt(parts[3]) : NaN;
        available = parts[1] === "backlight" && !isNaN(pct);
        if (available) brightnessPercent = pct;
        else brightPopup.close();
    }

    // Queued: a drag sends a value per step, and a plain Process drops the
    // ones that arrive mid-run, so the final value could be lost.
    Lib.QueuedProcess {
        id: setProc
        onFinished: brightPoll.poll()
    }

    Components.WidgetPopup {
        id: brightPopup
        bar: root.bar
        parentWidget: root
        contentWidth: 260
        contentHeight: 80
        contentMargins: 12
        accentColor: Services.Colors.brightnessUnderline
        xClamp: 0

        Column {
            width: parent.width
            spacing: 8

            Components.StyledText {
                text: "Brightness: " + root.brightnessPercent + "%"
                color: Services.Colors.foreground
                font.pixelSize: Services.Ui.textBodyLarge
                font.bold: true
            }

            Components.PopupSlider {
                value: root.brightnessPercent / 100
                accentColor: Services.Colors.brightnessUnderline
                onMoved: val => root.setPercent(val * 100)
            }
        }
    }
}
