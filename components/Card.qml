import QtQuick
import "../services" as Services

/// Settings card in Dux Shell's style (MIT): a rounded tonal surface with an
/// accent title and optional description; children flow into a padded Column.
/// With `collapsible`, clicking the title row shows or hides the children
/// (`expanded`, which the owner may bind to keep it across rebuilds;
/// `toggled` reports clicks).
/// Rounded corners are drawn inside the window by Qt, so they need no
/// compositor.
///
/// Advanced options: put them in a second Card with `collapsible: true`,
/// `expanded: false` and title "Advanced", right after the Card they belong
/// to, rather than a separate disclosure component.
///
/// Keyboard: a collapsible title is a KeyNavCursor stop (Enter opens or
/// closes it); the stop is the title item, not the Card, so the cursor still
/// walks into the Card's rows. `enabled: false` dims the Card once
/// (Ui.enabledOpacity) and disables its rows.
Rectangle {
    id: card
    width: parent ? parent.width : 0
    implicitHeight: body.implicitHeight + Services.Ui.spaceLg * 2
    radius: Services.Ui.radiusLg
    color: Services.Ui.cardColor
    border.color: Services.Ui.subtleBorder
    border.width: Services.Ui.surfaceStyle === "flat" ? 0 : 1
    opacity: Services.Ui.enabledOpacity(card)

    property string title: ""
    property string description: ""
    property bool collapsible: false
    property bool expanded: true
    signal toggled(bool expanded)
    default property alias content: inner.data

    function toggle() {
        expanded = !expanded;
        toggled(expanded);
    }

    Column {
        id: body
        x: Services.Ui.spaceLg
        y: Services.Ui.spaceLg
        width: card.width - Services.Ui.spaceLg * 2
        spacing: Services.Ui.spaceMd

        Column {
            width: parent.width
            spacing: Services.Ui.spaceXs
            visible: card.title !== "" || card.description !== ""

            Item {
                id: titleStop
                /// KeyNavCursor leaf while the Card is collapsible; skipped
                /// (keyNavSkip) otherwise, so a plain title is no stop.
                property bool cursor: false
                readonly property bool keyNavSkip: !card.collapsible
                function keyActivate() { if (card.enabled) card.toggle(); }

                visible: card.title !== ""
                width: parent.width
                implicitHeight: titleRow.implicitHeight

                // The cursor / hover mark sits outside the text, so it
                // doesn't move the title.
                Rectangle {
                    anchors.fill: titleRow
                    anchors.margins: -Services.Ui.spaceXs
                    radius: Services.Ui.radiusSm
                    color: Services.Ui.menuHoverColor
                    visible: card.collapsible && (titleStop.cursor || titleArea.containsMouse)
                }

                Row {
                    id: titleRow
                    spacing: Services.Ui.spaceSm
                    StyledText {
                        id: chevron
                        visible: card.collapsible
                        anchors.verticalCenter: parent.verticalCenter
                        text: card.expanded ? "\uf078" : "\uf054"
                        color: Services.Colors.surfaceVariantText
                        font.pixelSize: Services.Ui.textSmall
                    }
                    StyledText {
                        width: Math.min(implicitWidth, titleStop.width - (chevron.visible ? chevron.width + titleRow.spacing : 0))
                        text: card.title
                        color: Services.Colors.foreground
                        font.family: Services.Ui.uiFont
                        font.pixelSize: Services.Ui.textSubtitle
                        font.bold: true
                        elide: Text.ElideRight
                    }
                }

                MouseArea {
                    id: titleArea
                    anchors.fill: parent
                    enabled: card.collapsible
                    hoverEnabled: true
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: card.toggle()
                }
            }
            Prose {
                visible: card.description !== ""
                text: card.description
            }
        }

        Column {
            id: inner
            width: parent.width
            spacing: Services.Ui.rowSpacing
            visible: !card.collapsible || card.expanded
        }
    }
}
