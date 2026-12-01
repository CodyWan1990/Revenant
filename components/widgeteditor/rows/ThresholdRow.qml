import QtQuick
import "../../../services" as Services
import "../../../lib/OptionSpec.js" as OptionSpec
import "../../../lib/Thresholds.js" as Thresholds
import "../.." as Components

/// Control for a `threshold` option row: up to three ordered warning levels
/// (warn / high / crit), each its own stored key (WidgetCatalog header,
/// lib/Thresholds.js). value = { warn, high, crit } (OptionSpec.valueOf);
/// edits emit the whole object, kept in order by Thresholds.clampOrdered
/// (moving one past a neighbour pushes it; they never cross).
/// °C rows show °F when `ctx.fahrenheit` (Weather units); stored stays °C.
/// Draws the control only; the label comes from the host.
///
/// A scale from..to split into coloured zones with a handle per level
/// (drag one), and a number field per level. Composite: one stop per level;
/// h/l (Left/Right) ±step, Shift ±10 steps, Enter types a number.
Column {
    id: root
    width: parent ? parent.width : 0
    spacing: Services.Ui.spaceXs

    property var spec: ({})
    property var value: ({})
    /// Units context for OptionSpec.toShown/toStored/unitOf.
    property var ctx: ({ fahrenheit: Services.Settings.weatherUnits === "imperial" })
    signal valueEdited(var value)

    readonly property var levels: Thresholds.levelsOf(spec)
    readonly property string direction: spec.direction ?? "up"
    readonly property var names: ({ warn: "Yellow", high: "Orange", crit: "Red" })
    readonly property real from: spec.from ?? 0
    readonly property real to: spec.to ?? 100
    readonly property real step: spec.step ?? 1
    readonly property string unit: OptionSpec.unitOf(spec, ctx)

    function shown(stored) { return Math.round(OptionSpec.toShown(spec, stored, ctx)); }
    function levelColor(level) { return Services.Colors.byKey(Thresholds.colorKey(spec, level), Services.Colors.red); }
    /// Where a stored value sits on the scale, 0..1.
    function fraction(v) { return Math.max(0, Math.min(1, (v - from) / Math.max(1e-9, to - from))); }

    /// Set a level from a stored-unit number, keeping the order.
    function setStored(level, stored) {
        const next = Thresholds.clampOrdered(value ?? {}, level, stored, from, to, direction);
        if (JSON.stringify(next) !== JSON.stringify(value))
            root.valueEdited(next);
    }
    /// Set a level from a number in shown units (°F when shown so).
    function setLevel(level, shownValue) {
        setStored(level, OptionSpec.toStored(spec, shownValue, ctx));
    }
    function nudge(i, steps) {
        const level = levels[i];
        if (level !== undefined)
            setStored(level, (value?.[level] ?? from) + steps * step);
    }

    /// Coloured zones, low to high: [{ from, to, color }]. "up": fine below
    /// the first level, then each level's colour from it on. "down" (a
    /// battery): each level's colour up to it, fine above the last.
    readonly property var zones: {
        const sorted = levels.map(l => ({ level: l, at: value?.[l] ?? from }))
            .sort((a, b) => a.at - b.at);
        const fine = Services.Colors.green;
        const out = [];
        let start = from;
        if (direction === "down") {
            for (const s of sorted) {
                out.push({ from: start, to: s.at, color: levelColor(s.level) });
                start = s.at;
            }
            out.push({ from: start, to: to, color: fine });
        } else {
            let color = fine;
            for (const s of sorted) {
                out.push({ from: start, to: s.at, color: color });
                start = s.at;
                color = levelColor(s.level);
            }
            out.push({ from: start, to: to, color: color });
        }
        return out;
    }

    // ─── Composite cursor contract: one stop per level ───
    property int cursorIndex: -1
    readonly property int selectableCount: levels.length
    // `var`: the fields are SettingFields in a Repeater (qmllint sees Items).
    readonly property var fieldList: fields
    function activateAt(i) { fieldList.itemAt(i)?.field.keyActivate(); }
    function adjustAt(i, delta) { nudge(i, delta); }
    /// Shift+Left/Right (or vim H/L): ten steps.
    function keyPress(key, text, modifiers) {
        if (cursorIndex < 0)
            return false;
        const shift = (modifiers & Qt.ShiftModifier) !== 0;
        const dir = text === "H" || (shift && key === Qt.Key_Left) ? -1
            : text === "L" || (shift && key === Qt.Key_Right) ? 1 : 0;
        if (dir === 0)
            return false;
        nudge(cursorIndex, dir * 10);
        return true;
    }

    // The scale: zones, a handle per level; drag the nearest handle.
    Item {
        id: track
        width: parent.width
        height: Services.Ui.px(22)

        Repeater {
            model: root.zones
            Rectangle {
                required property var modelData
                x: root.fraction(modelData.from) * track.width
                width: Math.max(0, (root.fraction(modelData.to) - root.fraction(modelData.from)) * track.width)
                y: Services.Ui.px(5)
                height: track.height - Services.Ui.px(10)
                color: modelData.color
            }
        }

        Repeater {
            model: root.levels
            Rectangle {
                required property string modelData
                required property int index
                readonly property bool current: index === root.cursorIndex
                x: Math.round(root.fraction(root.value?.[modelData] ?? root.from) * track.width - width / 2)
                width: current ? Services.Ui.px(6) : Services.Ui.px(4)
                height: track.height
                color: current ? Services.Colors.accent : Services.Colors.foreground
                border.color: Services.Colors.background
                border.width: 1
            }
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.SizeHorCursor
            property string dragging: ""
            function storedAt(mouseX) {
                const raw = root.from + Math.max(0, Math.min(1, mouseX / track.width)) * (root.to - root.from);
                return Math.round(raw / root.step) * root.step;
            }
            onPressed: mouse => {
                const at = storedAt(mouse.x);
                let best = "", gap = Infinity;
                for (const l of root.levels) {
                    const d = Math.abs((root.value?.[l] ?? root.from) - at);
                    if (d < gap) { gap = d; best = l; }
                }
                dragging = best;
                if (best) root.setStored(best, at);
            }
            onPositionChanged: mouse => { if (dragging) root.setStored(dragging, storedAt(mouse.x)); }
            onReleased: dragging = ""
        }
    }

    // from · middle · to, in the shown unit.
    Item {
        width: parent.width
        height: fromText.implicitHeight
        Components.StyledText {
            id: fromText
            text: root.shown(root.from) + root.unit
            color: Services.Colors.surfaceVariantText
            font.family: Services.Ui.monoFont
            font.pixelSize: Services.Ui.textCaption
        }
        Components.StyledText {
            anchors.horizontalCenter: parent.horizontalCenter
            text: root.shown((root.from + root.to) / 2)
            color: Services.Colors.surfaceVariantText
            font.family: Services.Ui.monoFont
            font.pixelSize: Services.Ui.textCaption
        }
        Components.StyledText {
            anchors.right: parent.right
            text: root.shown(root.to) + root.unit
            color: Services.Colors.surfaceVariantText
            font.family: Services.Ui.monoFont
            font.pixelSize: Services.Ui.textCaption
        }
    }

    // "Yellow from [60] %", one per level.
    Flow {
        width: parent.width
        spacing: Services.Ui.spaceLg

        Repeater {
            id: fields
            model: root.levels
            Row {
                required property string modelData
                required property int index
                property alias field: number
                spacing: Services.Ui.spaceSm

                Components.StyledText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.names[parent.modelData] + (root.direction === "down" ? " at or below" : " from")
                    color: Services.Colors.surfaceVariantText
                    font.family: Services.Ui.uiFont
                    font.pixelSize: Services.Ui.textBody
                }
                Components.SettingField {
                    id: number
                    readonly property int current: root.shown(root.value?.[parent.modelData] ?? root.from)
                    width: Services.Ui.px(64)
                    cursor: parent.index === root.cursorIndex
                    text: String(current)
                    onCurrentChanged: if (!editing) text = String(current)
                    onEdited: typed => {
                        const n = parseFloat(typed);
                        if (!isNaN(n))
                            root.setLevel(parent.modelData, n);
                        // Show what was kept (clamped, ordered, or unchanged).
                        Qt.callLater(() => { if (!number.editing) number.text = String(number.current); });
                    }
                }
                Components.StyledText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.unit
                    color: Services.Colors.surfaceVariantText
                    font.family: Services.Ui.monoFont
                    font.pixelSize: Services.Ui.textBody
                }
            }
        }
    }
}
