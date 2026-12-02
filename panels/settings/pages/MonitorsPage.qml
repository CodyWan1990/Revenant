import QtQuick
import "../../../services" as Services
import "../../../components" as Components
import "../../../components/settings" as SettingsUi
import "../../../lib" as Lib

/// Settings → Monitors: arrange the screens (drag the boxes; on the map
/// Left/Right picks a monitor), then change the picked one below. Edits stay
/// a draft until Apply (scripts/system/monitor-layout.py, xrandr); an applied
/// layout reverts by itself unless you keep it (the countdown banner at the
/// top). The live layout can be saved for every login whenever nothing is
/// pending: no unapplied edits and no countdown.
SettingsUi.SettingsPage {
    id: root
    anchors.fill: parent
    horizontalPadding: 24

    property var saved: []
    property var draft: []
    property double deadline: 0
    property int secondsRemaining: 0
    property bool rollbackOnly: false
    property bool rollbackFailed: false
    property bool deadlineReconciled: false
    onDeadlineChanged: deadlineReconciled = false
    readonly property bool awaitingConfirmation: deadline > 0
    readonly property bool confirmingMonitorLayout: awaitingConfirmation || (worker.running && worker.operation === "apply")
    property string outputName: ""
    property string message: ""
    property string messageKind: "ok"
    readonly property var selected: draft.find(output => output.name === outputName)
    readonly property var active: draft.filter(output => output.enabled)
    readonly property bool dirty: JSON.stringify(draft) !== JSON.stringify(saved)
    readonly property int changeCount: countChanges(saved, draft)
    /// "Use this layout at every login" saves the live layout, so it's only
    /// offered when that is what the page shows and nothing is waiting on Keep.
    readonly property bool canSaveForLogin: !dirty && !confirmingMonitorLayout

    /// Changed settings between two layouts; moving the main monitor counts once.
    function countChanges(before, after) {
        let count = 0;
        for (const output of after) {
            const old = before.find(o => o.name === output.name);
            if (!old) continue;
            for (const key of ["enabled", "x", "y", "rotation", "mode", "rate"])
                if (old[key] !== output[key]) count++;
        }
        const mainOf = list => list.find(o => o.primary)?.name ?? "";
        return count + (mainOf(before) !== mainOf(after) ? 1 : 0);
    }
    /// "165.00" → "165 Hz", "59.94" → "59.94 Hz" (xrandr's text stays the value).
    function rateLabel(rate) { return rate ? parseFloat(rate) + " Hz" : ""; }
    /// The map tiles round to whole Hz ("164.96" → "165 Hz"); the dropdown keeps the exact value.
    function tileRateLabel(rate) { return rate ? Math.round(parseFloat(rate)) + " Hz" : ""; }
    function modeLabel(mode) { return mode.replace("x", " × "); }
    function labelsFor(values, label) {
        const out = {};
        for (const value of values) out[value] = label(value);
        return out;
    }
    /// Monitors in the order Left/Right on the map walks them: on ones left
    /// to right, then the ones turned off.
    readonly property var walkOrder: active.slice().sort((a, b) => a.x - b.x || a.y - b.y)
        .concat(draft.filter(output => !output.enabled))
    function pickNext(delta) {
        const list = walkOrder;
        if (list.length === 0) return;
        const i = list.findIndex(output => output.name === outputName);
        outputName = list[Math.max(0, Math.min(list.length - 1, i + delta))].name;
    }

    function update(patch) {
        draft = draft.map(output => output.name === outputName ? Object.assign({}, output, patch) : output);
    }

    function run(operation) {
        const args = [Services.Paths.monitorLayoutPath];
        if (operation === "apply") args.push(JSON.stringify({ saved, draft }));
        if (operation === "keep" || operation === "revert") args.push(String(deadline));
        if (worker.run(operation, args)) message = "";
    }

    Component.onCompleted: run("read")

    function updateCountdown() {
        secondsRemaining = Math.max(0, Math.ceil((deadline - Date.now()) / 1000));
        if (!secondsRemaining && !worker.running) {
            // The watchdog may already have finished. Read the live state either way.
            deadlineReconciled = true;
            run("read");
        }
    }

    Timer {
        interval: 250
        repeat: true
        running: root.pageShown && root.awaitingConfirmation && !root.deadlineReconciled
        onTriggered: root.updateCountdown()
    }

    Lib.JsonScript {
        id: worker
        script: "system/monitor-layout.py"
        fallbackError: "Could not read the monitor layout."
        onFailed: (message, operation) => {
            const pendingDeadline = worker.lastResult?.deadline ?? 0;
            if (pendingDeadline > 0) {
                root.deadline = pendingDeadline;
                root.rollbackOnly = worker.lastResult.rollbackOnly === true;
            }
            if (root.awaitingConfirmation) {
                const failedRecovery = worker.lastResult?.rollbackFailed === true;
                if (operation === "read" && failedRecovery) root.deadlineReconciled = true;
                if (failedRecovery || operation === "revert" || (operation === "read" && root.deadlineReconciled))
                    root.rollbackFailed = true;
                root.secondsRemaining = Math.max(0, Math.ceil((root.deadline - Date.now()) / 1000));
            }
            root.messageKind = "error";
            root.message = message;
        }
        onSucceeded: (result, operation) => {
            root.rollbackFailed = false;
            root.rollbackOnly = result.rollbackOnly === true;
            root.deadline = result.deadline ?? 0;
            if (root.awaitingConfirmation)
                root.secondsRemaining = Math.max(0, Math.ceil((root.deadline - Date.now()) / 1000));
            root.saved = result.outputs;
            root.draft = result.outputs;
            if (!root.selected)
                root.outputName = root.active[0]?.name ?? root.draft[0]?.name ?? "";
            root.messageKind = root.draft.length && result.status !== "fallback" && result.status !== "expired" ? "ok" : "warn";
            root.message = result.status === "kept" ? "Monitor layout kept for this session."
                : result.status === "reverted" ? "Previous layout restored where supported."
                : result.status === "fallback" ? "Previous layout unavailable. Using a connected monitor instead."
                : result.status === "expired" ? "No layout is waiting for confirmation. Showing the current layout."
                : operation === "save" ? "Layout saved for future sessions."
                : root.draft.length ? "" : "No connected monitors found.";
        }
    }

    // ─── Countdown after Apply ───
    Rectangle {
        x: root.horizontalPadding
        width: root.rowWidth
        visible: root.awaitingConfirmation
        implicitHeight: banner.implicitHeight + Services.Ui.spaceLg * 2
        radius: Services.Ui.radiusLg
        color: Services.Colors.accent

        Column {
            id: banner
            x: Services.Ui.spaceLg
            y: Services.Ui.spaceLg
            width: parent.width - Services.Ui.spaceLg * 2
            spacing: Services.Ui.spaceMd

            Components.StyledText {
                width: parent.width
                text: root.rollbackFailed ? "Could not restore the previous layout. Reconnect a monitor if needed, then retry."
                    : root.rollbackOnly ? "The new layout cannot be kept. You can restore the previous layout now."
                    : "Does everything look right? If you do nothing, the shell tries to restore the old setup in "
                    + root.secondsRemaining + (root.secondsRemaining === 1 ? " second." : " seconds.")
                color: Services.Colors.background
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textBodyLarge
                font.bold: true
                wrapMode: Text.WordWrap
            }
            Row {
                spacing: Services.Ui.spaceSm
                Components.TextButton {
                    text: "Yes, keep it"
                    fontFamily: Services.Ui.uiFont
                    fontBold: true
                    idleColor: Services.Colors.background
                    idleBorderColor: Services.Colors.background
                    hoverColor: Services.Colors.foreground
                    enabled: !worker.running && !root.rollbackOnly && !root.rollbackFailed && root.secondsRemaining > 0
                    onClicked: root.run("keep")
                }
                Components.TextButton {
                    text: root.rollbackFailed ? "Retry rollback" : root.rollbackOnly ? "Revert now" : "No, go back"
                    fontFamily: Services.Ui.uiFont
                    idleColor: Services.Colors.accent
                    idleTextColor: Services.Colors.background
                    idleBorderColor: Services.Colors.background
                    hoverColor: Services.Colors.foreground
                    enabled: !worker.running
                    onClicked: root.run("revert")
                }
            }
        }
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        title: "Arrange your monitors"
        description: "Drag the boxes to match where your screens sit on your desk, and click one to change it below. "
            + "Nothing changes until you press Apply. If you don't confirm, the shell tries to switch back."

        Rectangle {
            id: map
            width: parent.width
            height: 250
            color: Services.Colors.background
            radius: Services.Ui.radiusSm
            clip: true
            border.color: cursor ? Services.Colors.accent : Services.Colors.outlineVariant
            border.width: cursor ? 2 : 1

            // KeyNavCursor leaf: Left/Right pick the monitor to change below.
            property bool cursor: false
            function keyActivate() { root.pickNext(1); }
            function keyAdjust(delta) { root.pickNext(delta); }

            property bool dragging: false
            property real dragScale: 1
            function extent(output, vertical) {
                const dimensions = output.mode.split("x");
                const sideways = output.rotation === "left" || output.rotation === "right";
                return Number(dimensions[vertical !== sideways ? 1 : 0]) || 1;
            }
            function snap(output, x, y) {
                const width = extent(output, false);
                const height = extent(output, true);
                const threshold = 12 / dragScale;
                let dx = threshold;
                let dy = threshold;
                for (const other of root.active) {
                    if (other.name === output.name) continue;
                    const right = other.x + extent(other, false);
                    const bottom = other.y + extent(other, true);
                    if (y <= bottom + threshold && y + height >= other.y - threshold) {
                        for (const edge of [other.x - width, other.x, right - width, right]) {
                            if (Math.abs(edge - x) < Math.abs(dx)) dx = edge - x;
                        }
                    }
                    if (x <= right + threshold && x + width >= other.x - threshold) {
                        for (const edge of [other.y - height, other.y, bottom - height, bottom]) {
                            if (Math.abs(edge - y) < Math.abs(dy)) dy = edge - y;
                        }
                    }
                }
                return Qt.point(Math.round(x + (Math.abs(dx) < threshold ? dx : 0)),
                    Math.round(y + (Math.abs(dy) < threshold ? dy : 0)));
            }

            readonly property real minX: Math.min(0, ...root.active.map(output => output.x))
            readonly property real minY: Math.min(0, ...root.active.map(output => output.y))
            readonly property real maxX: Math.max(1, ...root.active.map(output => output.x + extent(output, false)))
            readonly property real maxY: Math.max(1, ...root.active.map(output => output.y + extent(output, true)))
            readonly property real scaleFactor: Math.max(0.001, Math.min(
                (width - 32) / (maxX - minX), (height - 32) / (maxY - minY)))

            Repeater {
                model: root.active

                Rectangle {
                    id: screenTile
                    required property var modelData
                    x: 16 + (modelData.x - map.minX) * map.scaleFactor
                    y: 16 + (modelData.y - map.minY) * map.scaleFactor
                    width: map.extent(modelData, false) * map.scaleFactor
                    height: map.extent(modelData, true) * map.scaleFactor
                    color: modelData.name === root.outputName ? Services.Colors.primaryContainer : Services.Ui.cardColor
                    border.color: modelData.name === root.outputName ? Services.Colors.accent : Services.Colors.outlineVariant
                    radius: Services.Ui.radiusSm
                    z: drag.active ? 2 : modelData.name === root.outputName ? 1 : 0
                    clip: true

                    Column {
                        anchors.centerIn: parent
                        width: Math.max(0, parent.width - 8)
                        spacing: 2
                        readonly property color textColor: screenTile.modelData.name === root.outputName
                            ? Services.Colors.primaryContainerText : Services.Colors.foreground
                        Components.StyledText {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                            text: screenTile.modelData.name
                            color: parent.textColor
                            font.bold: true
                        }
                        Components.StyledText {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                            visible: screenTile.height > 56
                            text: root.modeLabel(screenTile.modelData.mode) + " · " + root.tileRateLabel(screenTile.modelData.rate)
                            color: parent.textColor
                            font.pixelSize: Services.Ui.textCaption
                        }
                        Components.StyledText {
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            visible: screenTile.modelData.primary
                            text: "Main"
                            color: Services.Colors.accent
                            font.family: Services.Ui.uiFont
                            font.pixelSize: Services.Ui.textCaption
                            font.bold: true
                        }
                    }

                    DragHandler {
                        id: drag
                        enabled: !worker.running && !root.awaitingConfirmation
                        cursorShape: active ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                        target: null
                        property point offset: Qt.point(0, 0)
                        readonly property point snapped: map.snap(screenTile.modelData,
                            screenTile.modelData.x + activeTranslation.x / map.dragScale,
                            screenTile.modelData.y + activeTranslation.y / map.dragScale)
                        onActiveTranslationChanged: if (active) offset = snapped
                        onActiveChanged: {
                            if (active) {
                                root.outputName = screenTile.modelData.name;
                                map.dragScale = map.scaleFactor;
                                offset = Qt.point(screenTile.modelData.x, screenTile.modelData.y);
                                map.dragging = true;
                            } else if (map.dragging) {
                                map.dragging = false;
                                root.update({
                                    x: offset.x,
                                    y: offset.y
                                });
                            }
                        }
                    }

                    transform: Translate {
                        x: drag.active ? (drag.offset.x - screenTile.modelData.x) * map.dragScale : 0
                        y: drag.active ? (drag.offset.y - screenTile.modelData.y) * map.dragScale : 0
                    }

                    TapHandler { onTapped: root.outputName = screenTile.modelData.name }
                }
            }
        }

        Flow {
            width: parent.width
            spacing: Services.Ui.spaceSm
            visible: root.draft.length > 0 && root.draft.some(output => !output.enabled)
            Components.StyledText {
                height: 28
                verticalAlignment: Text.AlignVCenter
                text: "Turned off:"
                color: Services.Colors.surfaceVariantText
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textSmall
            }
            Repeater {
                model: root.draft.filter(output => !output.enabled)
                Components.TextButton {
                    required property var modelData
                    buttonHeight: 28
                    text: modelData.name
                    idleColor: modelData.name === root.outputName ? Services.Colors.primaryContainer : Services.Ui.fieldColor
                    idleBorderColor: modelData.name === root.outputName ? Services.Colors.accent : Services.Ui.subtleBorder
                    onClicked: root.outputName = modelData.name
                }
            }
        }

        Row {
            width: parent.width
            spacing: Services.Ui.spaceSm
            visible: !root.awaitingConfirmation

            Components.TextButton {
                id: applyButton
                text: "Apply"
                fontFamily: Services.Ui.uiFont
                fontBold: true
                idleColor: enabled ? Services.Colors.accent : Services.Ui.fieldColor
                idleTextColor: enabled ? Services.Colors.background : Services.Colors.foreground
                idleBorderColor: enabled ? Services.Colors.accent : Services.Ui.subtleBorder
                enabled: !worker.running && root.dirty && root.active.length > 0
                onClicked: root.run("apply")
            }
            Components.TextButton {
                text: "Undo"
                fontFamily: Services.Ui.uiFont
                enabled: !worker.running && root.dirty
                onClicked: root.draft = root.saved
            }
            Components.StatusLine {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - x
                kind: "warn"
                text: root.dirty ? (root.changeCount === 1 ? "1 change not applied" : root.changeCount + " changes not applied") : ""
            }
        }

        Components.TextButton {
            visible: root.canSaveForLogin
            text: "Use this layout at every login"
            fontFamily: Services.Ui.uiFont
            enabled: !worker.running && root.active.length > 0
            onClicked: root.run("save")
        }

        Components.StatusLine {
            kind: worker.running ? "loading" : root.messageKind
            text: worker.running ? (worker.operation === "read" ? "Reading monitor layout…" : "Working…") : root.message
        }

        Components.LinkButton {
            text: "Look for monitors again"
            enabled: !worker.running && !root.awaitingConfirmation
            onClicked: root.run("read")
        }
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        title: root.outputName + (root.selected?.primary ? "  ·  Main" : "")
        description: "Monitors are named after the socket they're plugged into. "
            + (root.draft.length > 1 ? "To change another one, click its box above (or press ← → on the map)." : "")
        visible: root.draft.length > 0
        enabled: !worker.running && !root.awaitingConfirmation

        Components.SettingsToggle {
            label: "Use this monitor"
            description: "Turn off to leave it dark. At least one monitor stays on."
            checked: root.selected?.enabled ?? false
            enabled: !checked || root.active.length > 1
            onToggled: value => root.update({ enabled: value })
        }

        Components.SettingsToggle {
            label: "Main monitor"
            description: "Your main screen: some apps open on it first."
            checked: root.selected?.primary ?? false
            enabled: (root.selected?.enabled ?? false) && !checked
            onToggled: root.draft = root.draft.map(output =>
                Object.assign({}, output, { primary: output.name === root.outputName }))
        }
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        title: "Picture"
        visible: root.draft.length > 0
        enabled: !worker.running && !root.awaitingConfirmation

        SettingsUi.OptionRow {
            title: "Resolution"
            description: "How many dots make up the picture. The first one listed is usually the monitor's best."
            Components.StyledDropdown {
                width: parent.width
                labelWidth: 0
                model: Object.keys(root.selected?.modes ?? {})
                labels: root.labelsFor(model, root.modeLabel)
                currentValue: root.selected?.mode ?? ""
                onSelected: mode => root.update({ mode, rate: root.selected.modes[mode][0] })
            }
        }

        SettingsUi.OptionRow {
            title: "Refresh rate"
            description: "How many times a second the picture is redrawn. Higher looks smoother, if the monitor supports it."
            Components.StyledDropdown {
                width: parent.width
                labelWidth: 0
                model: root.selected?.modes?.[root.selected.mode] ?? []
                labels: root.labelsFor(model, root.rateLabel)
                currentValue: root.selected?.rate ?? ""
                onSelected: rate => root.update({ rate })
            }
        }

        SettingsUi.ChoiceRow {
            title: "Rotation"
            description: "For a monitor turned on its side."
            choices: [
                { value: "normal", label: "Normal", hint: "" },
                { value: "left", label: "Turned left", hint: "The top of the picture faces left." },
                { value: "right", label: "Turned right", hint: "The top of the picture faces right." },
                { value: "inverted", label: "Upside down", hint: "" }
            ]
            value: root.selected?.rotation ?? "normal"
            onSelected: value => root.update({ rotation: value })
        }
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        title: "Exact position"
        description: "Where this monitor's top-left corner sits, in pixels. Dragging above does the same thing."
        collapsible: true
        expanded: false
        visible: root.draft.length > 0
        enabled: !worker.running && !root.awaitingConfirmation

        Repeater {
            model: ["x", "y"]
            Components.LabeledSettingRow {
                required property string modelData
                width: parent.width
                label: modelData === "x" ? "From the left" : "From the top"
                labelWidth: 130
                Components.SettingField {
                    width: parent.width
                    text: String(root.selected?.[modelData] ?? 0)
                    onEdited: value => {
                        const number = Number(value);
                        if (value.trim() && Number.isInteger(number))
                            root.update({ [modelData]: number });
                        else
                            text = String(root.selected?.[modelData] ?? 0);
                    }
                }
            }
        }
    }
}
