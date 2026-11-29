import QtQuick
import Quickshell
import "../../services" as Services
import ".." as Components

/// The monitors as a picture: one box per screen (Quickshell.screens), laid
/// out and scaled from their real geometry, each showing its wallpaper with a
/// MiniBar along the top. Read-only map (MonitorsPage has the editable one).
/// Used by the Now strip (CurrentLook) and the wallpaper target picker.
///
///   wallpapers   a set { "*": path, <output>: path } (default: what's on screen)
///   selected     output name drawn as the target (fill under its name +
///                2 px accent border), "" for none
///   clickable    boxes take clicks: monitorClicked(output); hover = cursor look
///   showNames    "<output> · <file>" under each box (Ui.textCaption, mono);
///                forced off with one monitor
///   barBg/barFg/barAccent  the MiniBar's colours (default: the live theme)
///   pictureHeight          height of the whole layout's pictures; every box
///                          scales with it
///   maxPictureWidth        cap on the layout's width (0 = none): a wide
///                          layout scales down below pictureHeight instead
Item {
    id: root

    property var wallpapers: Services.Wallpaper.current
    property string selected: ""
    property bool clickable: false
    property bool showNames: true
    property color barBg: Services.Colors.surfaceContainer
    property color barFg: Services.Colors.foreground
    property color barAccent: Services.Colors.accent
    property int pictureHeight: Services.Ui.px(96)
    property int maxPictureWidth: 0
    /// { name, x, y, width, height } per screen, left to right.
    readonly property var screens: Quickshell.screens
        .map(s => ({ name: s.name, x: s.x, y: s.y, width: s.width, height: s.height }))
        .sort((a, b) => a.x - b.x)

    // The layout's bounding box in screen pixels, and its scale to the picture.
    readonly property real minX: screens.length ? Math.min(...screens.map(s => s.x)) : 0
    readonly property real minY: screens.length ? Math.min(...screens.map(s => s.y)) : 0
    readonly property real maxX: screens.length ? Math.max(...screens.map(s => s.x + s.width)) : 0
    readonly property real maxY: screens.length ? Math.max(...screens.map(s => s.y + s.height)) : 0
    readonly property real mapScale: maxPictureWidth > 0
        ? Math.min(pictureHeight / Math.max(1, maxY - minY), maxPictureWidth / Math.max(1, maxX - minX))
        : pictureHeight / Math.max(1, maxY - minY)
    /// Space between neighbouring boxes, taken from their touching edges.
    readonly property int gap: screens.length > 1 ? Services.Ui.spaceSm : 0
    readonly property bool namesShown: showNames && screens.length > 1
    readonly property int nameHeight: Services.Ui.textCaption + Services.Ui.spaceXs * 2

    signal monitorClicked(string output)

    /// The picture a monitor shows in `wallpapers`: its own, else "*"'s.
    function imageFor(output) {
        const p = wallpapers?.[output] ?? wallpapers?.["*"] ?? "";
        return p ? Services.Wallpaper.pathOf(p) : "";
    }

    implicitWidth: Math.round((maxX - minX) * mapScale)
    implicitHeight: Math.round((maxY - minY) * mapScale) + (namesShown ? nameHeight : 0)

    Repeater {
        model: root.screens

        delegate: Item {
            id: box
            required property var modelData
            readonly property string image: root.imageFor(modelData.name)
            readonly property bool isSelected: root.selected === modelData.name
            readonly property bool hovered: root.clickable && area.containsMouse

            x: Math.round((modelData.x - root.minX) * root.mapScale + root.gap / 2)
            y: Math.round((modelData.y - root.minY) * root.mapScale)
            width: Math.round(modelData.width * root.mapScale - root.gap)
            height: Math.round(modelData.height * root.mapScale) + (root.namesShown ? root.nameHeight : 0)

            Rectangle {
                id: frame
                width: parent.width
                height: Math.round(box.modelData.height * root.mapScale)
                radius: Services.Ui.radiusSm
                color: Services.Colors.color0
                border.color: box.isSelected || box.hovered ? Services.Colors.accent : Services.Colors.outlineVariant
                border.width: box.isSelected || box.hovered ? 2 : 1
                Behavior on border.color { ColorAnimation { duration: Services.Ui.durFast } }

                Image {
                    id: picture
                    anchors.fill: parent
                    anchors.margins: parent.border.width
                    source: box.image ? "file://" + box.image : ""
                    sourceSize.width: parent.width * 2
                    sourceSize.height: parent.height * 2
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    // A new picture fades in; no size animation.
                    opacity: status === Image.Ready ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: Services.Ui.durOpen } }
                }
                Components.StyledText {
                    anchors.centerIn: parent
                    visible: box.image === "" || picture.status === Image.Error
                    text: box.image === "" ? "No wallpaper" : "Picture missing"
                    color: Services.Colors.surfaceVariantText
                    font.family: Services.Ui.uiFont
                    font.pixelSize: Services.Ui.textCaption
                }
                MiniBar {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: parent.border.width
                    height: Services.Ui.px(6)
                    bg: root.barBg
                    fg: root.barFg
                    accent: root.barAccent
                }
            }

            Rectangle {
                visible: root.namesShown
                anchors.top: frame.bottom
                width: parent.width
                height: root.nameHeight
                color: box.isSelected ? Services.Ui.menuSelectionColor
                    : box.hovered ? Services.Ui.menuHoverColor : "transparent"
                Components.StyledText {
                    anchors.fill: parent
                    anchors.leftMargin: Services.Ui.spaceXs
                    anchors.rightMargin: Services.Ui.spaceXs
                    verticalAlignment: Text.AlignVCenter
                    text: box.modelData.name + (box.image ? " · " + box.image.split("/").pop() : "")
                    color: box.isSelected ? Services.Ui.menuSelectionText : Services.Colors.surfaceVariantText
                    font.pixelSize: Services.Ui.textCaption
                    elide: Text.ElideMiddle
                }
            }

            MouseArea {
                id: area
                anchors.fill: parent
                enabled: root.clickable
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.monitorClicked(box.modelData.name)
            }
        }
    }
}
