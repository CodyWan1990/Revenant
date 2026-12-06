import QtQuick
import QtQuick.Layouts
import "../../services" as Services
import ".." as Components

/// Settings → Keybinds: every shortcut under its section's header, each row
/// selecting it for editing, its keys drawn as key caps. A header (chevron,
/// name, shortcut count) opens or closes its section (`page.sectionState`);
/// a closed section's rows are hidden. Full height, no scroller of its own:
/// the page scrolls. The editor's "Add another key combination" adds a
/// second shortcut for the same action.
///
/// Keyboard: headers and the open sections' rows are KeyNavCursor leaves.
/// Header: Enter toggles, Left/Right (vim h/l) close/open. Row: Enter = edit
/// it (the page then moves the cursor into the editor).
Rectangle {
    id: root
    /// The keybind editor page: bindings, selection and actions.
    required property var page
    property bool showKeyCaps: true

    readonly property int rowHeight: Services.Ui.px(42)
    readonly property int headingHeight: Services.Ui.px(34)
    readonly property int rowSpacing: 2
    readonly property int margin: Services.Ui.spaceSm

    /// A section heading's y in this list, -1 when it isn't shown. Worked
    /// out from the row heights and the open sections rather than read from
    /// the rows, so it is right before the Column has positioned them.
    function headingY(name) {
        let y = margin;
        for (const row of page.rows) {
            if (row.heading === name) return y;
            if (row.binding && !page.sectionState.isExpanded(row.section)) continue;
            y += (row.binding ? rowHeight : headingHeight) + rowSpacing;
        }
        return -1;
    }

    /// Position the rows now (after a section opened or closed).
    function layoutNow() { rows.forceLayout(); }

    implicitHeight: Math.max(Services.Ui.px(120), rows.implicitHeight + margin * 2)
    color: Services.Ui.cardColor
    radius: Services.Ui.radiusLg
    border.color: Services.Ui.subtleBorder
    border.width: Services.Ui.surfaceStyle === "flat" ? 0 : 1

    Components.StyledText {
        anchors.centerIn: parent
        width: parent.width - 32
        visible: page.rows.length === 0 && !page.busy
        horizontalAlignment: Text.AlignHCenter
        wrapMode: Text.WordWrap
        text: page.query.trim() !== "" ? "No shortcuts match \"" + page.query.trim() + "\"." : "Nothing here yet."
        color: Services.Colors.surfaceVariantText
        font.family: Services.Ui.uiFont
    }

    Column {
        id: rows
        x: root.margin
        y: root.margin
        width: root.width - root.margin * 2
        spacing: root.rowSpacing

        Repeater {
            model: page.rows

            delegate: Components.InteractiveListRow {
                id: shortcutRow
                required property var modelData
                readonly property var binding: modelData.binding
                readonly property string heading: modelData.heading ?? ""
                readonly property bool open: page.sectionState.isExpanded(binding ? modelData.section : heading)
                /// KeyNavCursor leaf.
                property bool cursor: false
                function keyActivate() {
                    if (!binding) page.sectionState.toggle(heading);
                    else if (enabled) page.selectBinding(binding);
                }
                function keyAdjust(delta) { if (!binding) page.sectionState.setOpen(heading, delta > 0); }

                visible: !binding || open
                width: rows.width
                height: binding ? root.rowHeight : root.headingHeight
                radius: Services.Ui.radiusSm
                enabled: !binding || !page.busy
                selected: !!binding && (page.adding ? binding.line === page.templateLine : binding.line === page.selectedLine)
                onClicked: keyActivate()
                Accessible.name: binding ? binding.action
                    : heading + ", " + modelData.count + (open ? ", open" : ", closed")

                // The keyboard cursor's mark.
                Rectangle {
                    anchors.fill: parent
                    radius: shortcutRow.radius
                    color: "transparent"
                    border.color: Services.Colors.accent
                    border.width: 2
                    visible: shortcutRow.cursor
                }

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 10
                    spacing: 8

                    // Header: ▸ turning to ▾ as the section opens.
                    Components.StyledText {
                        visible: !shortcutRow.binding
                        text: "\u25b8"
                        rotation: shortcutRow.open ? 90 : 0
                        Behavior on rotation { NumberAnimation { duration: Services.Ui.durFast } }
                        font.family: Services.Ui.uiFont
                        font.pixelSize: Services.Ui.textBody
                        color: Services.Colors.accent
                    }

                    Components.StyledText {
                        Layout.fillWidth: true
                        text: shortcutRow.binding?.action ?? shortcutRow.modelData.heading
                        elide: Text.ElideRight
                        font.family: Services.Ui.uiFont
                        font.pixelSize: shortcutRow.binding ? Services.Ui.textBody : Services.Ui.textBodyLarge
                        font.bold: !shortcutRow.binding || shortcutRow.selected
                        color: !shortcutRow.binding ? Services.Colors.accent
                            : shortcutRow.selected ? Services.Ui.menuSelectionText : Services.Colors.foreground
                    }

                    // Header: how many shortcuts the section holds (under the search).
                    Components.StyledText {
                        visible: !shortcutRow.binding
                        text: shortcutRow.modelData.count + (shortcutRow.modelData.count === 1 ? " shortcut" : " shortcuts")
                        font.family: Services.Ui.uiFont
                        font.pixelSize: Services.Ui.textSmall
                        color: Services.Colors.surfaceVariantText
                    }

                    // Unset: say why, in words.
                    Components.StyledText {
                        visible: !!shortcutRow.binding && shortcutRow.binding.disabled
                        text: shortcutRow.binding?.defaultRole && page.defaultHandlersReady
                                && !page.defaultApp(shortcutRow.binding) && !shortcutRow.binding?.appCommand
                            ? "No app installed" : "No shortcut"
                        font.family: Services.Ui.uiFont
                        font.pixelSize: Services.Ui.textSmall
                        color: shortcutRow.selected ? Services.Ui.menuSelectionText
                            : Services.Colors.surfaceVariantText
                    }

                    // Set: one key cap per key ("Super", "Shift", "Q").
                    Row {
                        visible: root.showKeyCaps && !!shortcutRow.binding && !shortcutRow.binding.disabled
                        spacing: 4
                        Repeater {
                            model: root.showKeyCaps && shortcutRow.binding && !shortcutRow.binding.disabled
                                ? (shortcutRow.binding.keys ?? "").split(" + ") : []
                            Rectangle {
                                required property string modelData
                                width: Math.max(22, cap.implicitWidth + 12)
                                height: 22
                                radius: Services.Ui.radiusSm
                                color: Services.Ui.fieldColor
                                border.color: Services.Colors.outlineVariant
                                border.width: 1
                                Components.StyledText {
                                    id: cap
                                    anchors.centerIn: parent
                                    text: parent.modelData
                                    font.pixelSize: Services.Ui.textSmall
                                    color: Services.Colors.foreground
                                }
                            }
                        }
                    }

                    Rectangle {
                        visible: !root.showKeyCaps && !!shortcutRow.binding && !shortcutRow.binding.disabled
                        Layout.preferredWidth: Math.min(parent.width * 0.48, chord.implicitWidth + 2 * Services.Ui.spaceSm)
                        Layout.preferredHeight: chord.implicitHeight + Services.Ui.spaceXs
                        radius: Services.Ui.radiusSm
                        color: Services.Ui.fieldColor
                        border.color: Services.Colors.outlineVariant
                        border.width: 1

                        Components.StyledText {
                            id: chord
                            anchors.fill: parent
                            anchors.leftMargin: Services.Ui.spaceSm
                            anchors.rightMargin: Services.Ui.spaceSm
                            verticalAlignment: Text.AlignVCenter
                            text: shortcutRow.binding?.keys ?? ""
                            elide: Text.ElideRight
                            font.family: Services.Ui.monoFont
                            font.pixelSize: Services.Ui.textSmall
                        }
                    }
                }
            }
        }
    }
}
