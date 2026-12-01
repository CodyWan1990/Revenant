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

    function micIcon() {
        let set = root.instance.iconSet ?? "emoji";
        return Services.Icons.prefix(micMuted ? "mic-muted" : "mic", set, root.accent);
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
        xClamp: 0
        onOpening: Services.Audio.loadDevices()

        Column {
            width: parent.width
            spacing: 12

            RowLayout {
                width: parent.width
                Components.StyledText {
                    // RichText because Icons.prefix() emits a <font color> span in
                    // nerd mode. Safe here: the glyph markup is ours and "Output"
                    // is a literal, so there is no untrusted input to escape.
                    text: root.volumeIcon() + "Output"
                    textFormat: Text.RichText
                    color: Services.Colors.foreground
                    font.pixelSize: Services.Ui.textSubtitle
                    font.bold: true
                    Layout.fillWidth: true
                }
                Components.StyledText {
                    text: root.muted ? "MUTE" : root.volumePercent + "%"
                    color: root.muted ? Services.Colors.color8 : Services.Colors.pulseaudioUnderline
                    font.pixelSize: Services.Ui.textSubtitle
                    font.bold: true
                }
            }

            Components.PopupSlider {
                value: root.volume
                accentColor: Services.Colors.pulseaudioUnderline
                muted: root.muted
                onMoved: val => { Services.Osd.suppressFor(600); if (root.sink?.audio) root.sink.audio.volume = val; }
            }

            Column {
                width: parent.width
                spacing: 2
                visible: Services.Audio.sinks.length > 1

                Repeater {
                    model: Services.Audio.sinks
                    delegate: Components.SelectableListItem {
                        required property var modelData
                        selected: modelData.name === Services.Audio.defaultSink
                        accentColor: Services.Colors.pulseaudioUnderline
                        label: modelData.description || modelData.name || "Unknown"
                        onClicked: Services.Audio.setDefaultSink(modelData.name)
                    }
                }
            }

            Components.Divider { }

            RowLayout {
                width: parent.width
                Components.StyledText {
                    text: root.micIcon() + "Input"
                    textFormat: Text.RichText
                    color: Services.Colors.foreground
                    font.pixelSize: Services.Ui.textSubtitle
                    font.bold: true
                    Layout.fillWidth: true
                }
                Components.StyledText {
                    text: root.micMuted ? "MUTE" : root.micPercent + "%"
                    color: root.micMuted ? Services.Colors.color8 : Services.Colors.pulseaudioUnderline
                    font.pixelSize: Services.Ui.textSubtitle
                    font.bold: true
                }
            }

            Components.PopupSlider {
                value: root.micVolume
                accentColor: Services.Colors.pulseaudioUnderline
                muted: root.micMuted
                onMoved: val => { Services.Osd.suppressFor(600); if (root.source?.audio) root.source.audio.volume = val; }
            }

            Rectangle {
                width: parent.width
                height: 28
                radius: Services.Ui.radiusSm
                color: root.micMuted
                    ? Services.Colors.withAlpha(Services.Colors.color1, 0.2)
                    : (micMuteMa.containsMouse ? Services.Colors.color0 : "transparent")

                Components.StyledText {
                    anchors.centerIn: parent
                    text: root.micMuted ? "Unmute Microphone" : "Mute Microphone"
                    color: root.micMuted ? Services.Colors.color1 : Services.Colors.color8
                    font.pixelSize: Services.Ui.textSmall
                }

                MouseArea {
                    id: micMuteMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (root.source?.audio)
                            root.source.audio.muted = !root.source.audio.muted;
                    }
                }
            }

            Column {
                width: parent.width
                spacing: 2
                visible: Services.Audio.sources.length > 1

                Repeater {
                    model: Services.Audio.sources
                    delegate: Components.SelectableListItem {
                        required property var modelData
                        selected: modelData.name === Services.Audio.defaultSource
                        accentColor: Services.Colors.pulseaudioUnderline
                        label: modelData.description || modelData.name || "Unknown"
                        onClicked: Services.Audio.setDefaultSource(modelData.name)
                    }
                }
            }
        }
    }
}
