import QtQuick
import QtQuick.Layouts
import "../services" as Services
import "../components" as Components
import "../components/bar" as BarUi

/// MPRIS media player widget — track info + prev/play/next controls. Clicks
/// and scroll on the track info follow its Click & scroll options (left
/// click: the player popup).
/// The audio visualiser is built in (Dux Shell's media widget, MIT): small bars
/// beside the track on the bar and/or a wide strip in the popup
/// (`visualizer`: both | bar | popup | off), fed by the shared cava.
Item {
    id: root

    property var bar: null
    property var instance: ({})
    Layout.fillHeight: true
    // Zero width (not just invisible) with no player, so the bar leaves no gap.
    implicitWidth: shown ? playerRow.implicitWidth + 10 : 0
    visible: shown
    /// A player to show (and, with Hide when paused, it is playing).
    readonly property bool shown: activePlayer !== null && (playing || !opts.hideWhenPaused)
    readonly property string previewNote: activePlayer !== null && !shown ? "nothing is playing." : ""

    /// The options (WidgetCatalog), fallbacks filled in.
    readonly property var opts: Services.WidgetCatalog.values("media", instance)

    /// The options editor's preview: the playing player, else a sample one
    /// (read only; nothing in a preview can call it).
    readonly property bool preview: bar?.preview === true
    property var activePlayer: Services.Media.pick(opts.preferredPlayer) ?? (preview ? samplePlayer : null)
    readonly property var samplePlayer: ({ isPlaying: true, trackTitle: Services.WidgetCatalog.sample("media") ?? "Song title",
                                           trackArtist: "Artist", trackAlbum: "Album", identity: "" })
    readonly property string viz: opts.visualizer
    readonly property bool playing: activePlayer?.isPlaying ?? false
    readonly property color accent: Services.Colors.byKey(instance.color, Services.Colors.mprisUnderline)

    /// The track info's built-in click / scroll actions (WidgetActions).
    readonly property var clickActions: ({
        popup: () => mprisPopup.isOpen ? mprisPopup.close() : mprisPopup.open(),
        playPause: () => { if (root.activePlayer?.canTogglePlaying) root.activePlayer.togglePlaying(); },
        next: () => { if (root.activePlayer?.canGoNext) root.activePlayer.next(); },
        previous: () => { if (root.activePlayer?.canGoPrevious) root.activePlayer.previous(); },
        skip: dir => root.clickActions[dir === "down" ? "next" : "previous"](),
        seek: dir => { if (root.activePlayer?.canSeek) root.activePlayer.seek(dir === "up" ? 5 : -5); }
    })

    BarUi.BarItem {
        style: root.instance.style ?? "underline"
        accentColor: root.accent

        RowLayout {
            id: playerRow
            anchors.centerIn: parent
            spacing: 6

            Components.MediaTransportControls {
                visible: root.opts.showControls
                player: root.activePlayer
                spacing: 8
                sideSize: root.bar?.fontSize ?? 14
                playSize: root.bar?.fontSize ?? 14
                accentColor: root.accent
                Layout.alignment: Qt.AlignVCenter
            }

            // Visualiser beside the track (only while playing).
            BarUi.CavaBars {
                visible: (root.viz === "both" || root.viz === "bar") && root.playing
                    && (Services.Cava.available || root.preview)
                active: visible
                still: root.preview
                bars: root.opts.vizBars
                barWidth: 3
                maxHeight: (root.bar ? root.bar.implicitHeight : 30) - 12
                color: root.accent
                Layout.alignment: Qt.AlignVCenter
            }

            Text {
                font.family: root.bar?.fontFamily ?? ""
                font.pixelSize: root.bar?.smallFontSize ?? Services.Settings.fontSize
                font.weight: Font.DemiBold
                color: root.playing ? Services.Colors.foreground : Services.Colors.surfaceVariantText
                elide: Text.ElideRight
                maximumLineCount: 1
                Layout.alignment: Qt.AlignVCenter
                Layout.maximumWidth: root.opts.maxWidth
                textFormat: Text.RichText

                text: {
                    if (!root.activePlayer) return "";
                    let set = Services.Icons.resolveSet(root.instance.iconSet ?? "auto");
                    let icon = set === "none" ? ""
                        : (set === "nerd" || set === "material") ? Services.Icons.markup("music", set, root.accent)
                        : Services.Media.playerIcon(root.activePlayer.identity);
                    let title = root.activePlayer.trackTitle || "";
                    let artist = root.activePlayer.trackArtist || "";
                    // Placeholders expand to "" when the player reports nothing, so
                    // collapse the separators an empty field leaves behind.
                    let display = Services.Fmt.fill(root.opts.format, {
                        artist: artist,
                        title: title,
                        album: root.activePlayer.trackAlbum || "",
                        player: root.activePlayer.identity || ""
                    }).replace(/^[\s\-—:]+|[\s\-—:]+$/g, "");
                    let max = root.opts.maxChars;
                    if (display.length > max) display = display.substring(0, Math.max(1, max - 3)) + "...";
                    return (icon === "" ? "" : icon + " ") + Services.Icons.esc(display);
                }

                BarUi.WidgetActions {
                    anchors.fill: parent
                    bar: root.bar
                    instance: root.instance
                    rows: Services.WidgetCatalog.actionsFor("media")
                    builtins: root.clickActions
                }
            }
        }
    }

    Components.WidgetPopup {
        id: mprisPopup
        bar: root.bar
        parentWidget: root
        contentWidth: 380
        accentColor: root.accent

        // Inner FocusScope for Space key (Escape bubbles up to WidgetPopup's FocusScope)
        // Must use explicit sizing (not anchors.fill) so childrenRect auto-height works
        FocusScope {
            width: parent.width
            height: popupCol.implicitHeight
            focus: true
            Keys.onSpacePressed: root.activePlayer?.togglePlaying()

            Column {
                id: popupCol
                width: parent.width
                spacing: 10

                Components.PopupHeader {
                    text: root.activePlayer?.identity || "Media"
                    showClose: true
                    showSeparator: false
                    onCloseClicked: mprisPopup.close()
                }

                Rectangle {
                    width: parent.width
                    height: trackInfo.implicitHeight + 20
                    color: Services.Colors.surfaceContainerHigh
                    border.color: Services.Colors.outlineVariant
                    border.width: 1

                    Components.MediaTrackInfo {
                        id: trackInfo
                        anchors.fill: parent
                        anchors.margins: 10
                        player: root.activePlayer
                        showArtworkPlaceholder: true
                        artSize: 80
                        titleSize: Services.Ui.textTitle
                        artistSize: Services.Ui.textBodyLarge
                        textSpacing: 4
                    }
                }

                // Wide visualiser strip under the track info.
                Item {
                    width: parent.width
                    height: 28
                    visible: (root.viz === "both" || root.viz === "popup") && Services.Cava.available

                    BarUi.CavaBars {
                        anchors.centerIn: parent
                        active: mprisPopup.isOpen && root.playing
                        bars: 32
                        barWidth: Math.max(1, Math.floor((parent.width - 31 * 3) / 32))
                        spacing: 3
                        maxHeight: 26
                        color: root.accent
                    }
                }

                Components.MediaSeekBar {
                    width: parent.width
                    player: root.activePlayer
                    accentColor: root.accent
                    trackColor: Services.Colors.surfaceContainerHighest
                    trackHeight: 6
                }

                Components.MediaTransportControls {
                    anchors.horizontalCenter: parent.horizontalCenter
                    player: root.activePlayer
                    accentColor: root.accent
                    buttonSurfaces: true
                    sideSize: 20
                    playSize: 24
                    spacing: 10
                }
            }
        }
    }
}
