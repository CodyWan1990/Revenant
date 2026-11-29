import QtQuick
import "../../../services" as Services
import "../../../components" as Components
import "../../../components/settings" as SettingsUi

/// Volume popup (on-screen display): the volume / mic popup (services/Osd.qml).
SettingsUi.SettingsPage {
    id: root
    anchors.fill: parent
    horizontalPadding: 24

    /// Pops the volume popup at the current level (50% when there is no
    /// output device), through the same path a volume key takes.
    function preview() {
        const audio = Services.Osd.sink?.audio;
        const pct = audio ? Math.round(audio.volume * 100) : 50;
        const muted = audio?.muted ?? false;
        const key = muted ? "vol-muted" : pct < 33 ? "vol-low" : pct < 66 ? "vol-med" : "vol-high";
        Services.Osd.show("volume", Services.Icons.glyph(key, "nerd"), pct, muted);
    }

    SettingsUi.PrimarySwitch {
        x: root.horizontalPadding; width: root.rowWidth
        label: "Volume popup"
        description: "A small bar near the bottom of the screen that shows the volume while you change it "
            + "— from the keyboard's volume keys, a shortcut or an app."
        checked: Services.Settings.osdEnabled
        onToggled: v => Services.Settings.osdEnabled = v
    }

    Components.Card {
        objectName: "osdOptions"
        x: root.horizontalPadding; width: root.rowWidth
        title: "Options"
        description: Services.Settings.osdEnabled ? "" : "Turn the volume popup on to change these."
        enabled: Services.Settings.osdEnabled

        Components.SettingsToggle {
            label: "Also when the microphone is muted or unmuted"
            checked: Services.Settings.osdMic
            onToggled: v => Services.Settings.osdMic = v
        }
        SettingsUi.PresetChoice {
            title: "How long it stays"
            choices: [{ value: 1, label: "1 s" }, { value: 1.5, label: "1.5 s" },
                      { value: 2, label: "2 s" }, { value: 3, label: "3 s" }]
            from: 0.5; to: 5; stepSize: 0.5; suffix: " s"; decimals: 1
            value: Services.Settings.osdTimeoutMs / 1000
            onSelected: v => Services.Settings.osdTimeoutMs = Math.round(v * 1000)
        }
        SettingsUi.TryButton {
            objectName: "previewButton"
            text: "Show preview"
            doneText: "Shown"
            onTried: root.preview()
        }
    }
}
