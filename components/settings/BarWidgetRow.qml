import QtQuick
import QtQuick.Layouts
import "../../services" as Services
import ".." as Components

/// One widget row on Settings → Bar → Widgets: drag handle, icon, name, then
/// Move, Options and remove (which asks first). Move opens a strip under the
/// row with Up / Down / the other two parts (the page's `movingId`), so the
/// row itself stays short and every move is still a keyboard stop. The drop
/// zones reorder it on drag (panels/settings/pages/BarWidgetsPage.qml).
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
    readonly property bool moving: page.movingId === modelData.id

    Rectangle {
        id: rowItem
        readonly property var modelData: rowWrap.modelData
        readonly property int index: rowWrap.index
        width: parent.width
        height: 44
        radius: Services.Ui.radiusMd
        opacity: page.draggingId === rowWrap.modelData.id ? 0.4 : 1.0
        color: rowHover.hovered || rowWrap.moving ? Services.Ui.menuHoverColor : "transparent"

        HoverHandler { id: rowHover }

        // Each half of the row selects its nearest insertion edge.
        DropArea {
            id: rowDrop
            anchors.fill: parent
            keys: ["barwidget"]
            readonly property bool insertAfter: drag.y >= height / 2
            /* Deferred: reordering reassigns the section array,
             * which rebuilds every row delegate — including the
             * MouseArea whose onReleased is running us right now.
             * Let it finish before pulling the rug. */
            onDropped: drop => {
                const widgetId = page.draggingId;
                const section = card.section;
                const index = rowItem.index + (drop.y >= height / 2 ? 1 : 0);
                Qt.callLater(() => page.moveWidget(widgetId, section, index));
            }

            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                y: rowDrop.insertAfter ? parent.height - height : 0
                height: 2
                color: Services.Colors.accent
                visible: parent.containsDrag
            }
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Services.Ui.spaceMd
            anchors.rightMargin: Services.Ui.spaceMd
            spacing: Services.Ui.spaceSm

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
                    drag.target: ghost
                    onPressed: mouse => {
                        ghost.label = rowWrap.widgetName;
                        let gp = mapToItem(page.contentItem, mouse.x, mouse.y);
                        ghost.x = gp.x - ghost.width / 2;
                        ghost.y = gp.y - ghost.height / 2;
                        page.draggingId = rowItem.modelData.id;
                        ghost.Drag.active = true;
                    }
                    onReleased: {
                        ghost.Drag.drop();
                        ghost.Drag.active = false;
                        page.draggingId = "";
                    }
                    /* No released delivery when the panel closes
                     * mid-drag, and draggingId gates interactive
                     * and the ghost — strand it and the tab is
                     * dead until the Loader recreates it. */
                    onCanceled: {
                        ghost.Drag.cancel();
                        ghost.Drag.active = false;
                        page.draggingId = "";
                    }
                }
            }

            // Widget icon (follows the icon set) + friendly name.
            Components.StyledText {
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
                text: rowWrap.moving ? "Move \u25b4" : "Move \u25be"
                fontFamily: Services.Ui.uiFont
                horizontalPadding: 9
                buttonHeight: 26
                Accessible.name: "Move " + rowWrap.widgetName
                onClicked: page.movingId = rowWrap.moving ? "" : rowItem.modelData.id
            }

            Components.TextButton {
                text: "Options"
                fontFamily: Services.Ui.uiFont
                horizontalPadding: 9
                buttonHeight: 26
                Accessible.name: "Options for " + rowWrap.widgetName
                onClicked: page.editingId = rowItem.modelData.id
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
        leftPadding: Services.Ui.px(58)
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
