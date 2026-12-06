import QtQuick
import QtQuick.Layouts
import Quickshell.Services.Pipewire
import "../services" as Services
import "../components" as Components
import "../components/bar" as BarUi

/// Volume widget. By default (its Click & scroll options): scroll adjusts,
/// left click mutes, right click opens the slider popup.
Item {
    id: root

    property var bar: null
    property var instance: ({})
    readonly property color accent: Services.Colors.byKey(instance.color, Services.Colors.pulseaudioUnderline)
    Layout.fillHeight: true
    implicitWidth: audioItem.implicitWidth

    // Bind the default sink + source so properties stay live.
    PwObjectTracker {
        objects: [Pipewire.defaultAudioSink, Pipewire.defaultAudioSource]
    }

    property var sink: Pipewire.defaultAudioSink
    property real volume: sink?.audio?.volume ?? 0.5
    property bool muted: sink?.audio?.muted ?? false
    property int volumePercent: Math.round(volume * 100)

    property var source: Pipewire.defaultAudioSource
    property real micVolume: source?.audio?.volume ?? 0.5
    property bool micMuted: source?.audio?.muted ?? false
    property int micPercent: Math.round(micVolume * 100)

    function volumeIcon() {
        let set = root.instance.iconSet ?? "emoji";
        let acc = root.accent;
        if (muted) return Services.Icons.prefix("vol-muted", set, acc);
        if (volumePercent < 33) return Services.Icons.prefix("vol-low", set, acc);
        if (volumePercent < 66) return Services.Icons.prefix("vol-med", set, acc);
        return Services.Icons.prefix("vol-high", set, acc);
    }

    /// The volume after one scroll notch. The Loudest-allowed cap only stops
    /// a raise: a volume already above it (set elsewhere) is left alone by a
    /// scroll up and steps down from where it is.
    function scrolledVolume(current, up) {
        const step = (instance.scrollStep ?? 5) / 100;
        const max = (instance.maxVolume ?? 100) / 100;
        if (up) return Math.max(current, Math.min(max, current + step));
        return Math.max(0, current - step);
    }

    BarUi.BarText {
        id: audioItem
        bar: root.bar
        small: false
        style: root.instance.style ?? "underline"
        accent: root.accent
        textColor: root.muted ? Services.Colors.color8 : Services.Colors.foreground
        text: root.volumeIcon() + (root.muted
            ? (root.instance.muteLabel ?? "MUTE")
            : ((root.instance.showPercent ?? true) ? root.volumePercent + "%" : ""))
    }

    BarUi.WidgetActions {
        anchors.fill: parent
        bar: root.bar
        instance: root.instance
        rows: Services.WidgetCatalog.actionsFor("audio")
        builtins: ({
            mute: () => { if (root.sink?.audio) root.sink.audio.muted = !root.sink.audio.muted; },
            popup: () => volPopup.isOpen ? volPopup.close() : volPopup.open(),
            micMute: () => { if (root.source?.audio) root.source.audio.muted = !root.source.audio.muted; },
            volume: dir => { if (root.sink?.audio) root.sink.audio.volume = root.scrolledVolume(root.sink.audio.volume, dir === "up"); }
        })
    }

    Components.WidgetPopup {
        id: volPopup
        popupKind: "audio"
        bar: root.bar
        parentWidget: root
        contentWidth: 320
        accentColor: Services.Colors.pulseaudioUnderline
        title: "Audio"
        titleIcon: "vol-high"

        Column {
            width: parent.width
            spacing: Services.Ui.spaceMd

            Components.PopupHeader {
                text: "Output"
                showSeparator: false
                titleSize: Services.Ui.textSubtitle
            }

            Components.SettingsToggle {
                label: "Mute output"
                checked: root.muted
                enabled: !!root.sink?.audio
                accentColor: volPopup.widgetAccent
                onToggled: checked => root.sink.audio.muted = checked
            }

            RowLayout {
                width: parent.width
                Components.PopupSlider {
                    Layout.fillWidth: true
                    enabled: !!root.sink?.audio
                    value: root.volume
                    accentColor: volPopup.widgetAccent
                    muted: root.muted
                    onMoved: value => { Services.Osd.suppressFor(600); if (root.sink?.audio) root.sink.audio.volume = value; }
                }
                Components.StyledText {
                    text: root.volumePercent + "%"
                    font.pixelSize: Services.Ui.textBody
                }
            }

            Repeater {
                model: Services.Audio.sinks.length > 1 ? Services.Audio.sinks : []
                delegate: Components.SelectableListItem {
                    required property var modelData
                    selected: modelData.name === Services.Audio.defaultSink
                    accentColor: volPopup.widgetAccent
                    label: modelData.description || modelData.name || "Unknown"
                    onClicked: Services.Audio.setDefaultSink(modelData.name)
                }
            }

            Components.Divider {}

            Components.PopupHeader {
                text: "Input"
                showSeparator: false
                titleSize: Services.Ui.textSubtitle
            }

            Components.SettingsToggle {
                label: "Mute microphone"
                checked: root.micMuted
                enabled: !!root.source?.audio
                accentColor: volPopup.widgetAccent
                onToggled: checked => root.source.audio.muted = checked
            }

            RowLayout {
                width: parent.width
                Components.PopupSlider {
                    Layout.fillWidth: true
                    enabled: !!root.source?.audio
                    value: root.micVolume
                    accentColor: volPopup.widgetAccent
                    muted: root.micMuted
                    onMoved: value => { Services.Osd.suppressFor(600); if (root.source?.audio) root.source.audio.volume = value; }
                }
                Components.StyledText {
                    text: root.micPercent + "%"
                    font.pixelSize: Services.Ui.textBody
                }
            }

            Repeater {
                model: Services.Audio.sources.length > 1 ? Services.Audio.sources : []
                delegate: Components.SelectableListItem {
                    required property var modelData
                    selected: modelData.name === Services.Audio.defaultSource
                    accentColor: volPopup.widgetAccent
                    label: modelData.description || modelData.name || "Unknown"
                    onClicked: Services.Audio.setDefaultSource(modelData.name)
                }
            }
        }
    }
}
