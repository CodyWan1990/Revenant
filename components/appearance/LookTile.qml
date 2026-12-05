import QtQuick
import Quickshell
import "../../services" as Services
import ".." as Components

/// One saved look (a theme preset) as a picture tile in the Looks tab: its
/// wallpaper(s) with a MiniBar in the look's own theme colours, over a label
/// strip (name, theme name, ✓ when it is what's on screen).
///
///   preset     an entry of Settings.themePresets ({ id, name, theme,
///              wallpapers: path | { "*"|output: path }, bar? })
///   selected   keyboard cursor / hover (fill + 2 px accent border)
///   active     Theme.activePreset is this one (✓ + 2 px accent border)
///   editing    its Edit drawer is open
///   showEdit   exposes the editor action when the caller has one
///   armed      Delete was pressed once: the strip says "Delete? Enter to confirm"
/// clicked() / entered() as InteractiveListRow; editRequested() from Edit.
Components.InteractiveListRow {
    id: root

    property var preset: ({})
    property bool active: false
    property bool editing: false
    property bool armed: false
    property bool showEdit: true
    signal editRequested()

    readonly property var theme: Services.Theme.themes.find(t => t.slug === preset?.theme) ?? null
    readonly property var sw: theme?.swatches ?? []
    /// The pictures to show, left to right, as { path, share } (share = the
    /// slice's part of the width): one per monitor (by screen x, sized by
    /// its width) when the look sets monitors their own, else its one picture.
    readonly property var images: {
        const w = preset?.wallpapers;
        const resolve = p => p ? Services.Wallpaper.pathOf(p) : "";
        if (typeof w === "string")
            return [{ path: resolve(w), share: 1 }];
        const set = w ?? {};
        const screens = Quickshell.screens.slice().sort((a, b) => a.x - b.x);
        if (!Object.keys(set).some(k => k !== "*") || screens.length === 0)
            return [{ path: resolve(set["*"]), share: 1 }];
        const total = screens.reduce((sum, s) => sum + s.width, 0);
        return screens.map(s => ({ path: resolve(set[s.name] ?? set["*"]), share: s.width / Math.max(1, total) }));
    }
    readonly property int stripHeight: Services.Ui.px(44)
    readonly property int edge: border.width

    tile: true
    radius: Services.Ui.radiusMd
    idleColor: Services.Colors.color0
    border.color: active ? Services.Colors.accent : Services.Colors.outlineVariant
    border.width: active ? 2 : 1
    // Leave the Edit button's column to the button.
    clickRightMargin: showEdit ? edit.width + Services.Ui.spaceSm : 0

    // ─── the picture: one slice per monitor, the look's bar on top ───
    Item {
        id: picture
        x: root.edge
        y: root.edge
        width: parent.width - root.edge * 2
        height: parent.height - root.stripHeight - root.edge
        clip: true

        Row {
            anchors.fill: parent
            Repeater {
                model: root.images
                Rectangle {
                    id: slice
                    required property var modelData
                    width: Math.round(picture.width * modelData.share)
                    height: picture.height
                        color: Services.Colors.surfaceContainer
                        clip: true
                    Image {
                        id: img
                        anchors.fill: parent
                        source: slice.modelData.path ? "file://" + slice.modelData.path : ""
                        sourceSize.width: Services.Ui.px(480)
                        sourceSize.height: Services.Ui.px(270)
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                    }
                    Components.StyledText {
                        anchors.centerIn: parent
                        visible: slice.modelData.path === "" || img.status === Image.Error
                        text: slice.modelData.path === "" ? "No picture" : "Picture missing"
                        color: Services.Colors.surfaceVariantText
                        font.family: Services.Ui.uiFont
                        font.pixelSize: Services.Ui.textCaption
                    }
                    // Seam between monitors.
                    Rectangle {
                        visible: slice.x > 0
                        width: 1
                        height: parent.height
                        color: Services.Colors.outlineVariant
                    }
                }
            }
        }
        MiniBar {
            width: parent.width
            height: Services.Ui.px(6)
            bg: root.sw.length >= 8 ? root.sw[0] : Services.Colors.outlineVariant
            fg: root.sw.length >= 8 ? root.sw[7] : Services.Colors.outlineVariant
            accent: root.sw.length >= 8 ? root.sw[4] : Services.Colors.outlineVariant
        }
    }

    // ─── label strip ───
    Item {
        x: Services.Ui.spaceSm
        y: parent.height - root.stripHeight
        width: parent.width - Services.Ui.spaceSm * 2
        height: root.stripHeight

        Column {
            anchors.left: parent.left
            anchors.right: marks.left
            anchors.rightMargin: Services.Ui.spaceSm
            anchors.verticalCenter: parent.verticalCenter
            spacing: 2
            Components.StyledText {
                width: parent.width
                text: root.preset?.name ?? ""
                color: root.selected ? Services.Ui.menuSelectionText : Services.Colors.foreground
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textBody
                font.bold: root.active
                elide: Text.ElideRight
            }
            Components.StyledText {
                width: parent.width
                text: root.armed ? "Delete? Enter to confirm"
                    : root.theme ? root.theme.name
                    : root.preset?.theme ? root.preset.theme + " (missing) – keeps colours"
                    : "Keeps current colours"
                color: root.armed ? Services.Colors.red
                    : root.selected ? Services.Ui.menuSelectionText : Services.Colors.surfaceVariantText
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textCaption
                elide: Text.ElideRight
            }
        }
        Row {
            id: marks
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Services.Ui.spaceSm
            Components.StyledText {
                anchors.verticalCenter: parent.verticalCenter
                visible: root.active
                text: "\uf00c"
                color: Services.Colors.accent
                font.pixelSize: Services.Ui.textBody
            }
            Components.TextButton {
                id: edit
                anchors.verticalCenter: parent.verticalCenter
                visible: root.showEdit
                text: root.editing ? "Done" : "Edit"
                fontFamily: Services.Ui.uiFont
                horizontalPadding: Services.Ui.spaceSm
                buttonHeight: Services.Ui.px(24)
                onClicked: root.editRequested()
            }
        }
    }
}
