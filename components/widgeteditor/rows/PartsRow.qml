import QtQuick
import "../../../services" as Services
import "../.." as Components

/// Control for a `parts` option row: which pieces a widget shows
/// (WidgetCatalog header), as toggle chips. Two storage modes:
///   store "keys"   value = { <partKey>: bool } (OptionSpec.valueOf), each
///                  part its own stored key; edits emit the whole object.
///   store "array"  value = [shown part values], in display order;
///                  `reorderable` lets the shown ones be moved (‹ ›).
/// `min` keeps at least that many on: a chip that would go below is greyed.
/// Draws the control only; the label comes from the host.
///
/// Keyboard: one stop for the whole row. h/l (Left/Right) move between
/// chips, Enter or Space toggles, Shift+h/l (Shift+arrows) moves the chip
/// when reorderable.
Column {
    id: root
    width: parent ? parent.width : 0
    spacing: Services.Ui.spaceXs

    property var spec: ({})
    property var value: undefined
    signal valueEdited(var value)

    readonly property bool arrayMode: spec.store === "array"
    readonly property bool reorderable: arrayMode && spec.reorderable === true
    readonly property var parts: spec.parts ?? []
    // Array.from: a saved list can arrive list-like rather than a JS array.
    readonly property var shown: arrayMode && value?.length !== undefined ? Array.from(value) : []
    readonly property int min: spec.min ?? 0

    function isOn(part) {
        return arrayMode ? shown.includes(part.value) : !!value?.[part.key];
    }
    /// How many parts are on now; `min` keeps at least that many.
    readonly property int onCount: parts.filter(part => isOn(part)).length
    /// A chip that is on but can't go off (it would leave fewer than `min`).
    function locked(part) { return isOn(part) && onCount <= min; }

    /// Chips in display order: reorderable → the shown ones in their saved
    /// order, then the rest in catalog order; else catalog order.
    readonly property var ordered: {
        if (!reorderable)
            return parts;
        const on = shown.map(v => parts.find(p => p.value === v)).filter(p => p !== undefined);
        return on.concat(parts.filter(p => !on.includes(p)));
    }

    function setOn(part, on) {
        if (on === isOn(part) || (!on && onCount <= min))
            return;
        if (arrayMode) {
            // Keep the saved order; a part turned on goes in its catalog place.
            const wanted = new Set(shown);
            if (on) wanted.add(part.value); else wanted.delete(part.value);
            const kept = shown.filter(v => wanted.has(v));
            const added = parts.map(p => p.value).filter(v => wanted.has(v) && !kept.includes(v));
            root.valueEdited(kept.concat(added));
        } else {
            root.valueEdited(Object.assign({}, value ?? {}, { [part.key]: on }));
        }
    }
    /// Move a shown part one place left (-1) or right (+1) in the order.
    function moveBy(part, dir) {
        const i = shown.indexOf(part?.value);
        const j = i + dir;
        if (!reorderable || i < 0 || j < 0 || j >= shown.length)
            return false;
        const next = shown.slice();
        next[i] = next[j];
        next[j] = part.value;
        root.valueEdited(next);
        focusIndex = j;
        return true;
    }

    // ─── One stop; the chip under the keyboard cursor is focusIndex ───
    property bool cursor: false
    property int focusIndex: 0
    readonly property var focusedPart: ordered[Math.min(focusIndex, ordered.length - 1)] ?? null
    function keyActivate() { if (focusedPart) setOn(focusedPart, !isOn(focusedPart)); }
    function keyAdjust(delta) {
        focusIndex = Math.max(0, Math.min(ordered.length - 1, focusIndex + delta));
    }
    function keyPress(key, text, modifiers) {
        if (!cursor)
            return false;
        if (key === Qt.Key_Space) {
            keyActivate();
            return true;
        }
        const shift = (modifiers & Qt.ShiftModifier) !== 0;
        const dir = text === "H" || (shift && key === Qt.Key_Left) ? -1
            : text === "L" || (shift && key === Qt.Key_Right) ? 1 : 0;
        return dir !== 0 && reorderable && moveBy(focusedPart, dir);
    }

    Flow {
        width: parent.width
        spacing: Services.Ui.spaceSm

        Repeater {
            model: root.ordered

            Rectangle {
                id: chip
                required property var modelData
                required property int index
                readonly property bool on: root.isOn(modelData)
                readonly property bool focused: root.cursor && index === root.focusIndex
                readonly property bool showMove: root.reorderable && on && (focused || area.containsMouse)
                width: content.implicitWidth + Services.Ui.spaceMd * 2
                height: content.implicitHeight + Services.Ui.spaceSm * 2
                color: area.containsMouse || focused ? Services.Ui.menuHoverColor : "transparent"
                border.width: focused ? 2 : 1
                border.color: on || focused ? Services.Colors.accent : Services.Ui.subtleBorder
                opacity: root.locked(modelData) ? 0.6 : 1

                MouseArea {
                    id: area
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: root.locked(chip.modelData) ? Qt.ArrowCursor : Qt.PointingHandCursor
                    onClicked: {
                        root.focusIndex = chip.index;
                        root.setOn(chip.modelData, !chip.on);
                    }
                }

                Row {
                    id: content
                    x: Services.Ui.spaceMd
                    y: Services.Ui.spaceSm
                    spacing: Services.Ui.spaceSm

                    Components.TextButton {
                        visible: chip.showMove
                        anchors.verticalCenter: parent.verticalCenter
                        text: "\u2039"
                        horizontalPadding: 6
                        buttonHeight: Services.Ui.px(22)
                        onClicked: root.moveBy(chip.modelData, -1)
                    }
                    // The check: filled while on.
                    Rectangle {
                        anchors.verticalCenter: label.verticalCenter
                        width: Services.Ui.px(12)
                        height: width
                        color: chip.on ? Services.Colors.accent : "transparent"
                        border.width: chip.on ? 0 : 1
                        border.color: Services.Colors.surfaceVariantText
                    }
                    Column {
                        id: label
                        spacing: 0
                        Components.StyledText {
                            text: chip.modelData.label ?? chip.modelData.key ?? chip.modelData.value
                            color: chip.on ? Services.Colors.foreground : Services.Colors.surfaceVariantText
                            font.family: Services.Ui.uiFont
                            font.pixelSize: Services.Ui.textBody
                        }
                        Components.StyledText {
                            visible: text !== ""
                            text: chip.modelData.sample !== undefined ? String(chip.modelData.sample) : ""
                            color: Services.Colors.surfaceVariantText
                            font.family: Services.Ui.monoFont
                            font.pixelSize: Services.Ui.textCaption
                        }
                    }
                    Components.TextButton {
                        visible: chip.showMove
                        anchors.verticalCenter: parent.verticalCenter
                        text: "\u203a"
                        horizontalPadding: 6
                        buttonHeight: Services.Ui.px(22)
                        onClicked: root.moveBy(chip.modelData, 1)
                    }
                }
            }
        }
    }

    Components.StyledText {
        width: parent.width
        visible: root.min > 0 && root.onCount <= root.min
        text: root.min === 1 ? "Keep at least one on." : "Keep at least " + root.min + " on."
        color: Services.Colors.surfaceVariantText
        font.family: Services.Ui.uiFont
        font.pixelSize: Services.Ui.textSmall
    }
}
