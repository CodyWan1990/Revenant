import QtQuick
import QtQuick.Layouts
import "../services" as Services
import "../components" as Components
import "../components/bar" as BarUi

/// Power profile (power-profiles-daemon via powerprofilesctl), modelled on
/// Dux Shell's power-profile picker (MIT). Click: choose Performance /
/// Balanced / Power saver.
BarUi.BarWidget {
    id: root

    /// The options editor's preview: no polling, a sample profile.
    readonly property bool preview: bar?.preview === true
    property bool ready: false
    readonly property bool watching: ready && !preview
    onWatchingChanged: Services.PowerProfile.watch(watching)
    Component.onCompleted: ready = true
    Component.onDestruction: if (watching) Services.PowerProfile.watch(false)

    readonly property string profile: preview ? "balanced" : Services.PowerProfile.profile
    readonly property var profiles: preview ? Services.PowerProfile.profiles : Services.PowerProfile.availableProfiles
    readonly property var current: profiles.find(p => p.id === profile) ?? null

    function set(id) {
        if (!preview) Services.PowerProfile.set(id);
    }

    icon: "profile-" + (profile || "balanced")
    defaultAccent: Services.Colors.color5

    text: (instance.showName ?? false) && current ? current.name : ""
    // Hidden without power-profiles-daemon (the poll then says "unavailable").
    visible: profile !== "unavailable" || Services.PowerProfile.error !== ""

    function cycle(direction) {
        if (preview || !profiles.length) return;
        const start = Services.PowerProfile.requested || profile;
        const index = profiles.findIndex(p => p.id === start);
        if (direction === "" || index < 0) set(profiles[(index + 1) % profiles.length].id);
        else {
            const next = profiles[index + (direction === "up" ? -1 : 1)];
            if (next) set(next.id);
        }
    }

    BarUi.WidgetActions {
        anchors.fill: parent
        bar: root.bar
        instance: root.instance
        rows: Services.WidgetCatalog.actionsFor("powerProfile")
        builtins: ({ popup: () => popup.isOpen ? popup.close() : popup.open(), cycle: dir => root.cycle(dir) })
    }

    Components.WidgetPopup {
        id: popup
        bar: root.bar
        parentWidget: root
        contentWidth: 280
        accentColor: root.accent

        Column {
            width: parent.width
            spacing: 6

            Components.PopupHeader { width: parent.width; text: "Power profile"; separatorOpacity: 0.3 }
            Components.StatusLine {
                kind: "info"
                text: root.preview ? "" : Services.PowerProfile.pendingText
            }
            Components.StatusLine {
                kind: "error"
                text: root.preview ? "" : Services.PowerProfile.error
            }

            Repeater {
                model: root.profiles
                delegate: Rectangle {
                    id: option
                    required property var modelData
                    readonly property bool selected: modelData.id === root.profile
                    width: parent.width
                    height: 46
                    radius: Services.Ui.radiusMd
                    color: selected ? Services.Colors.primaryContainer
                        : hover.containsMouse ? Services.Colors.surfaceContainer : "transparent"

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        spacing: 12
                        Components.StyledText {
                            textFormat: Text.RichText
                            text: Services.Icons.markup("profile-" + option.modelData.id,
                                root.instance.iconSet ?? "auto",
                                option.selected ? Services.Colors.primaryContainerText : root.accent)
                            font.pixelSize: Services.Ui.px(18)
                        }
                        Column {
                            Layout.fillWidth: true
                            Components.StyledText {
                                text: option.modelData.name
                                color: option.selected ? Services.Colors.primaryContainerText : Services.Colors.foreground
                                font.pixelSize: Services.Ui.textBodyLarge
                                font.bold: option.selected
                            }
                            Components.StyledText {
                                text: option.modelData.hint
                                color: Services.Colors.surfaceVariantText
                                font.pixelSize: Services.Ui.textCaption
                            }
                        }
                    }
                    MouseArea {
                        id: hover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.set(option.modelData.id)
                    }
                }
            }
        }
    }
}
