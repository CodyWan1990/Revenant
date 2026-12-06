import QtQuick
import "../../services" as Services
import "../settings" as SettingsUi
import ".." as Components

/// One option row of the widget options editor: the label column (label, a
/// changed dot, the description) beside the control column (the control,
/// a problem line, "Default: …" while changed) and a reset slot at the far
/// right that is always reserved, so controls never shift. Below
/// Ui.px(640) of width it stacks (label over control), as Settings does
/// elsewhere. Presentation only: WidgetEditor computes value / isDefault /
/// choices and saves what it emits.
///
/// Keyboard: a composite stop. Its stops are the control's, then ↺ while
/// the row is changed; Delete (vim NORMAL: x) on any of them resets too.
Item {
    id: root
    width: parent ? parent.width : 0
    implicitHeight: wide ? Math.max(labelColumn.implicitHeight, controlColumn.implicitHeight)
        : controlColumn.y + controlColumn.implicitHeight

    /// The normalized row (lib/OptionSpec.js normalize).
    property var spec: ({})
    /// Its value (OptionSpec.valueOf's shape), its choices, and whether it
    /// shows the default.
    property var value: undefined
    property var choices: spec.choices ?? []
    property bool isDefault: true
    /// "03:04 PM": OptionSpec.describeDefault(spec, ctx).
    property string defaultText: ""
    /// A problem with the value (thresholds out of order, …); "" = none.
    property string problem: ""
    /// Units context for the control ({ fahrenheit }).
    property var ctx: ({})

    readonly property bool keyed: !spec.section && spec.type !== "note"
    readonly property bool changed: keyed && !isDefault
    readonly property bool canReset: changed && spec.resettable !== false
    /// Two columns, or label over control on a narrow page.
    readonly property bool wide: width >= Services.Ui.px(640)
    readonly property real labelWidth: wide ? Math.min(Services.Ui.px(280), width * 0.38) : width
    readonly property int gap: Services.Ui.spaceLg

    signal valueEdited(var value)
    /// `fromKey`: the ↺ stop or Delete/x did it (the host then keeps the
    /// cursor on the row once ↺ goes away).
    signal resetRequested(bool fromKey)

    // ─── Cursor contract: the control's stops, then ↺ ───
    property int cursorIndex: -1
    readonly property int controlStops: control.selectableCount
    readonly property int selectableCount: controlStops + (canReset ? 1 : 0)
    readonly property bool onReset: canReset && cursorIndex === controlStops
    onCursorIndexChanged: control.cursorIndex = cursorIndex < controlStops ? cursorIndex : -1
    function activateAt(i) {
        if (i < controlStops)
            control.activateAt(i);
        else if (canReset)
            resetRequested(true);
    }
    function adjustAt(i, delta) {
        if (i < controlStops)
            control.adjustAt(i, delta);
    }
    /// Delete, or x in vim NORMAL: reset this row (taken only while the row
    /// is changed, so the key passes on otherwise). Other keys go to the
    /// control when it wants them (a threshold's Shift+h/l, parts' reorder).
    function keyPress(key, text, modifiers) {
        const reset = key === Qt.Key_Delete || (Services.KeyMode.normal && text === "x");
        if (reset && canReset) {
            resetRequested(true);
            return true;
        }
        return cursorIndex >= 0 && cursorIndex < controlStops && control.keyPress(key, text, modifiers);
    }

    Column {
        id: labelColumn
        width: root.labelWidth - (root.wide ? root.gap : 0)
        spacing: Services.Ui.spaceXs
        visible: root.keyed

        Row {
            spacing: Services.Ui.spaceSm
            width: parent.width
            Components.StyledText {
                id: labelText
                width: Math.min(implicitWidth, parent.width - dot.width - parent.spacing)
                text: root.spec.label ?? ""
                color: root.cursorIndex >= 0 ? Services.Colors.accent : Services.Colors.foreground
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textBodyLarge
                font.bold: true
                wrapMode: Text.Wrap
            }
            // Changed from its default.
            Rectangle {
                id: dot
                anchors.verticalCenter: labelText.verticalCenter
                width: Services.Ui.px(6)
                height: width
                color: Services.Colors.accent
                visible: root.changed
            }
        }
        Components.Prose {
            width: parent.width
            visible: text !== ""
            text: root.spec.description ?? ""
            font.pixelSize: Services.Ui.textSmall
        }
    }

    Column {
        id: controlColumn
        x: root.wide || !root.keyed ? (root.keyed ? root.labelWidth : 0) : 0
        y: root.wide || !root.keyed ? 0 : labelColumn.implicitHeight + Services.Ui.spaceSm
        width: root.width - x - (root.keyed ? resetSlot.width : 0)
        spacing: Services.Ui.spaceXs

        SettingsUi.SettingsOptionEditor {
            id: control
            width: parent.width
            // Sections and notes keep their own look, full width.
            showHeading: !root.keyed
            ctx: root.ctx
            spec: root.spec
            value: root.value
            choices: root.choices
            onValueEdited: value => root.valueEdited(value)
        }

        Components.StatusLine {
            width: parent.width
            kind: "warn"
            text: root.problem
        }

        // "Default: …" in mono, muted; only while changed.
        Components.StyledText {
            width: parent.width
            visible: root.changed && root.defaultText !== ""
            text: "Default: " + root.defaultText
            color: Services.Colors.surfaceVariantText
            font.family: Services.Ui.monoFont
            font.pixelSize: Services.Ui.textSmall
            elide: Text.ElideRight
        }
    }

    // Always reserved, so the control's width never changes.
    Item {
        id: resetSlot
        anchors.right: parent.right
        y: controlColumn.y
        width: Services.Ui.px(28)
        height: Services.Ui.px(28)
        visible: root.keyed
        Components.TextButton {
            anchors.centerIn: parent
            visible: root.canReset
            text: "\u21ba"
            horizontalPadding: 0
            buttonHeight: Services.Ui.px(24)
            width: Services.Ui.px(24)
            cursor: root.onReset
            // Not its own stop: the row's last sub-stop is ↺.
            readonly property bool keyNavSkip: true
            onClicked: root.resetRequested(false)
        }
    }
}
