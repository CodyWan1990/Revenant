import QtQuick
import QtQuick.Layouts
import "../../services" as Services
import ".." as Components

/// One widget row on Settings → Bar → Widgets: drag handle, icon, name, then
/// Move, Options and remove (which asks first). Move opens a strip under the
/// row with Up / Down / the other two parts (the page's `movingId`), so the
/// row itself stays short and every move is still a keyboard stop. The page
/// resolves the destination after a pointer drag.
Column {
    id: rowWrap
    required property var modelData
    required property int index
    /// The Bar widgets page (its layout operations and drag state), the
    /// section card this row is in, and the page's drag ghost.
    required property var page
    required property var card
    required property Item ghost
    width: parent.width
    spacing: 0

    readonly property string widgetName: page.displayName(modelData)
    readonly property bool compact: width < Services.Ui.px(355)
    readonly property bool moving: page.movingId === modelData.id

    Rectangle {
        id: rowItem
        readonly property var modelData: rowWrap.modelData
        readonly property int index: rowWrap.index
        width: parent.width
        height: Math.max(44, Services.Ui.textBodyLarge + Services.Ui.spaceLg)
        radius: Services.Ui.radiusMd
        opacity: page.draggingId === rowWrap.modelData.id ? 0.4 : 1.0
        color: rowHover.hovered || rowWrap.moving ? Services.Ui.menuHoverColor : "transparent"

        HoverHandler { id: rowHover }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: rowWrap.compact ? Services.Ui.spaceXs : Services.Ui.spaceMd
            anchors.rightMargin: anchors.leftMargin
            spacing: rowWrap.compact ? Services.Ui.spaceXs : Services.Ui.spaceSm

            Components.StyledText {
                text: "☰"
                color: Services.Colors.surfaceVariantText
                font.pixelSize: Services.Ui.textSubtitleLarge
                Layout.alignment: Qt.AlignVCenter

                MouseArea {
                    id: rowDrag
                    anchors.fill: parent
                    anchors.margins: -6
                    cursorShape: page.draggingId === rowItem.modelData.id
                        ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                    preventStealing: true
                    drag.target: ghost
                    drag.smoothed: false
                    drag.onActiveChanged: if (drag.active) page.draggingId = rowItem.modelData.id

                    function positionGhost(mouse) {
                        const point = mapToItem(page, mouse.x, mouse.y);
                        ghost.x = point.x - ghost.width / 2;
                        ghost.y = point.y - ghost.height / 2;
                    }

                    onPressed: mouse => {
                        ghost.label = rowWrap.widgetName;
                        positionGhost(mouse);
                    }
                    onPositionChanged: mouse => { if (pressed) positionGhost(mouse); }
                    onReleased: mouse => {
                        positionGhost(mouse);
                        page.finishDrag(true);
                    }
                    onCanceled: page.finishDrag(false)
                }
            }

            // Widget icon (follows the icon set) + friendly name.
            Components.StyledText {
                visible: rowWrap.width >= Services.Ui.px(245)
                Layout.preferredWidth: Services.Ui.px(22)
                Layout.alignment: Qt.AlignVCenter
                horizontalAlignment: Text.AlignHCenter
                textFormat: Text.RichText
                text: Services.Icons.markup(Services.WidgetCatalog.icon(rowItem.modelData.type),
                    rowItem.modelData.iconSet ?? "auto", Services.Colors.surfaceVariantText)
                font.pixelSize: Services.Ui.textSubtitleLarge
            }
            Components.StyledText {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                text: {
                    const widget = rowItem.modelData;
                    if (widget.type !== "separator" && widget.type !== "spacer") return rowWrap.widgetName;
                    const glyph = widget.hideGlyph ? "" : (widget.glyph ?? "").trim();
                    return rowWrap.widgetName + " · " + (glyph || "empty space");
                }
                color: Services.Colors.foreground
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textBodyLarge
                elide: Text.ElideRight
            }

            Components.TextButton {
                readonly property string moveAction: "toggle"
                readonly property string widgetId: rowItem.modelData.id
                text: rowWrap.compact ? "↕" : rowWrap.moving ? "Move \u25b4" : "Move \u25be"
                fontFamily: Services.Ui.uiFont
                horizontalPadding: 9
                buttonHeight: 26
                Accessible.name: "Move " + rowWrap.widgetName
                onClicked: {
                    page.activeSection = card.section;
                    page.movingId = rowWrap.moving ? "" : rowItem.modelData.id;
                }
            }

            Components.TextButton {
                text: rowWrap.width < Services.Ui.px(230) ? "⚙" : "Options"
                fontFamily: Services.Ui.uiFont
                horizontalPadding: 9
                buttonHeight: 26
                Accessible.name: "Options for " + rowWrap.widgetName
                onClicked: {
                    page.activeSection = card.section;
                    page.editingId = rowItem.modelData.id;
                }
            }

            Components.ConfirmButton {
                text: "✕"
                confirmText: "Remove"
                buttonHeight: 26
                Layout.alignment: Qt.AlignVCenter
                Accessible.name: "Remove " + rowWrap.widgetName
                onConfirmed: page.removeAt(card.section, rowItem.index)
            }
        }

        Rectangle {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            height: 1
            color: Services.Ui.subtleBorder
            visible: rowItem.index < card.items.length - 1 && !rowWrap.moving
        }
    }

    // The Move strip: one button per move, each a keyboard stop (Up/Down
    // only while they can move). The page
    // keeps the cursor on the pressed button after the rows rebuild
    // (`moveAction` + `widgetId` find it again).
    Flow {
        visible: rowWrap.moving
        width: parent.width
        leftPadding: rowWrap.compact ? Services.Ui.spaceXs : Services.Ui.px(58)
        topPadding: Services.Ui.spaceXs
        bottomPadding: Services.Ui.spaceSm
        spacing: Services.Ui.spaceSm

        Components.TextButton {
            readonly property string moveAction: "up"
            readonly property string widgetId: rowItem.modelData.id
            text: "\u2191 Up"
            fontFamily: Services.Ui.uiFont
            buttonHeight: 26
            horizontalPadding: 9
            enabled: rowItem.index > 0
            readonly property bool keyNavSkip: !enabled
            Accessible.name: "Move " + rowWrap.widgetName + " up"
            onClicked: page.moveFromStrip(widgetId, moveAction)
        }
        Components.TextButton {
            readonly property string moveAction: "down"
            readonly property string widgetId: rowItem.modelData.id
            text: "\u2193 Down"
            fontFamily: Services.Ui.uiFont
            buttonHeight: 26
            horizontalPadding: 9
            enabled: rowItem.index + 1 < card.items.length
            readonly property bool keyNavSkip: !enabled
            Accessible.name: "Move " + rowWrap.widgetName + " down"
            onClicked: page.moveFromStrip(widgetId, moveAction)
        }
        Repeater {
            model: page.sectionOrder.filter(section => section !== card.section)
            Components.TextButton {
                required property string modelData
                readonly property string moveAction: modelData
                readonly property string widgetId: rowItem.modelData.id
                text: "\u2192 " + page.sectionLabel(modelData)
                fontFamily: Services.Ui.uiFont
                buttonHeight: 26
                horizontalPadding: 9
                Accessible.name: "Move " + rowWrap.widgetName + " to the " + page.sectionLabel(modelData).toLowerCase()
                onClicked: page.moveFromStrip(widgetId, moveAction)
            }
        }
        Components.TextButton {
            readonly property string moveAction: "done"
            readonly property string widgetId: rowItem.modelData.id
            text: "Done"
            fontFamily: Services.Ui.uiFont
            buttonHeight: 26
            horizontalPadding: 9
            onClicked: page.moveFromStrip(widgetId, moveAction)
        }
    }
}
