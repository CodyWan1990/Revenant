import QtQuick
import Quickshell
import Quickshell.Io
import "../services" as Services
import "../components/bar" as BarUi

/// Colour picker, modelled on Dux Shell's ColorPicker (MIT). Click the widget,
/// then click any pixel: its #rrggbb goes to the clipboard and the OSD shows
/// it; right click / Esc cancels (scripts/system/color-pick.py grabs the pointer).
/// The last colour shows as a swatch next to the icon.
BarUi.BarWidget {
    id: root

    property string last: ""

    icon: "picker"
    defaultAccent: Services.Colors.color14
    clickable: true
    onClicked: if (!pick.running) pick.running = true
    text: root.last && (instance.showLast ?? true)
        ? "<font color='" + root.last + "'>●</font>" : ""

    function copyText(hex) {
        const c = Qt.color(hex);
        switch (instance.copyAs) {
        case "HEX": return hex.toUpperCase();
        case "rgb": return "rgb(" + [c.r, c.g, c.b].map(v => Math.round(v * 255)).join(", ") + ")";
        case "hsl": return "hsl(" + (Math.round(Math.max(0, c.hslHue) * 360) % 360) + ", "
            + Math.round(c.hslSaturation * 100) + "%, " + Math.round(c.hslLightness * 100) + "%)";
        default: return hex;
        }
    }

    Process {
        id: pick
        command: ["python3", Services.Paths.script("system/color-pick.py")]
        stdout: StdioCollector {
            onStreamFinished: {
                const hex = this.text.trim();
                if (!/^#[0-9a-f]{6}$/i.test(hex)) return;   // cancelled
                root.last = hex;
                const value = root.copyText(hex);
                // printf, not echo: no trailing newline in the clipboard.
                Quickshell.execDetached(["sh", "-c",
                    'printf %s "$1" | xclip -selection clipboard >/dev/null 2>&1', "sh", value]);
                Services.Osd.showMessage("picker",
                    Services.Icons.glyph("picker", "nerd"), (root.instance.copyAs === "rgb" || root.instance.copyAs === "hsl"
                        ? value : hex.toUpperCase()) + " copied");
            }
        }
    }
}
