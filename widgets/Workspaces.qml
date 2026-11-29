import QtQuick
import QtQuick.Layouts
import "../services" as Services
import "../components" as Components
import "../components/bar" as BarUi
import "../lib/BarState.js" as BarState

/// Workspace indicators (click to switch), filtered to this bar's output.
Item {
    id: root
    // A Nerd Font dot; a plain one when no Nerd Font is installed (the
    // glyph would be an empty box).
    readonly property string defaultIndicator: Services.Settings.hasNerdFont ? "" : "●"

    property var bar: null
    property var instance: ({})
    // Hidden, at zero width (the bar drops its gap), when the WM has no workspaces.
    readonly property bool supported: Services.Wm.has("workspaces")
    visible: supported
    Layout.fillHeight: true
    implicitWidth: supported ? row.implicitWidth : 0
    // Each button lights up on its own (below), not the whole widget.
    readonly property bool ownHoverFeedback: true

    property int delegateEpoch: 0
    // The button of the focused workspace if it is on this output, else null.
    readonly property Item focusedButton: {
        void delegateEpoch;
        const i = wsList.findIndex(w => w.isFocused);
        return i < 0 ? null : buttons.itemAt(i);
    }

    // State colours. The fallbacks are the look before these were wired up:
    // current green, the rest orange, hover unchanged.
    readonly property color activeColor: Services.Colors.byKey(instance.activeColor, Services.Colors.green)
    readonly property color urgentColor: Services.Colors.byKey(instance.urgentColor, Services.Colors.red)
    readonly property color occupiedColor: Services.Colors.byKey(instance.occupiedColor, Services.Colors.orange)
    readonly property color vacantColor: Services.Colors.byKey(instance.vacantColor, Services.Colors.orange)
    // null while "auto": hovering only lights the button, it keeps its colour.
    readonly property var hoverColor: Services.Colors.byKey(instance.hoverColor, null)

    // Labels: the bar's font size times the widget's scale.
    readonly property real labelSize: (bar ? bar.fontSize : Services.Settings.fontSize)
        * (instance.tagScale ?? 1.3)

    // workspace.output matches the connector name.
    readonly property string outputName: bar && bar.screen ? bar.screen.name : ""

    readonly property var allWsList: Services.Wm.workspaces
        .filter(w => w.output === root.outputName)
        .slice().sort((a, b) => a.idx - b.idx)

    readonly property var wsList: {
        let list = root.allWsList;
        const vacantMode = root.instance.vacantMode ?? "inherit";
        const hideVacant = vacantMode === "hide"
            || (vacantMode === "inherit" && (root.bar?.profile?.hideVacant ?? Services.Settings.barHideVacantTags));
        if (hideVacant) {
            // Selected stays visible so the widget never empties out and leaves
            // nothing to click; urgent stays so an alert is never swallowed.
            list = list.filter(w => w.isOccupied || w.isActive || w.isUrgent);
        }
        return list;
    }

    function cycleWorkspace(step) {
        const list = root.allWsList;
        if (list.length === 0) return;

        const activeIndex = list.findIndex(w => w.isActive);
        const targetIndex = activeIndex < 0
            ? (step > 0 ? 0 : list.length - 1)
            : (activeIndex + step + list.length) % list.length;
        Services.Wm.focusWorkspace(list[targetIndex].idx);
    }

    BarUi.BarItem {
        style: root.instance.style ?? "none"
        accentColor: Services.Colors.byKey(root.instance.color, Services.Colors.workspaceActive)

    RowLayout {
        id: row
        anchors.fill: parent
        spacing: root.instance.itemSpacing ?? 4
        anchors.leftMargin: 2
        anchors.rightMargin: 2

        Repeater {
            id: buttons
            model: root.wsList
            // itemAt() isn't a binding source: count delegate changes instead.
            onItemAdded: root.delegateEpoch++
            onItemRemoved: root.delegateEpoch++

            delegate: Item {
                id: wsButton
                required property var modelData

                readonly property bool focused: modelData.isFocused
                readonly property bool active: modelData.isActive && !modelData.isFocused
                readonly property bool occupied: modelData.isOccupied === true
                readonly property bool urgent: modelData.isUrgent === true
                readonly property string dispVal: (modelData.name && modelData.name.length > 0)
                    ? modelData.name : String(modelData.idx)
                function stateColor() {
                    return BarState.workspaceColor(
                        { focused: focused, urgent: urgent, hovered: wsHover.containsMouse,
                          visible: active, occupied: occupied },
                        { active: root.activeColor, urgent: root.urgentColor, hover: root.hoverColor,
                          visible: Services.Colors.yellow, occupied: root.occupiedColor,
                          vacant: root.vacantColor });
                }

                Layout.fillHeight: true
                Layout.preferredWidth: wsLabel.implicitWidth
                    + 2 * (root.instance.tagPadding ?? 4)

                // 3px in from BarItem's 1px margin: the same height as a pill surface.
                BarUi.HoverFill {
                    anchors.fill: parent
                    anchors.topMargin: 3
                    anchors.bottomMargin: 3
                    level: BarState.feedbackLevel(true, wsHover.containsMouse, wsHover.pressed, false)
                }

                Components.StyledText {
                    id: wsLabel
                    anchors.centerIn: parent
                    text: Services.Fmt.fill(root.instance.format ?? "{indicator} {name}", {
                        index: wsButton.modelData.idx,
                        name: wsButton.dispVal,
                        // Per-state glyph (polybar's per-state labels), else the one static indicator.
                        indicator: wsButton.urgent ? (root.instance.urgentGlyph ?? root.instance.indicator ?? root.defaultIndicator)
                            : wsButton.focused ? (root.instance.focusedGlyph ?? root.instance.indicator ?? root.defaultIndicator)
                            : wsButton.active ? (root.instance.visibleGlyph ?? root.instance.indicator ?? root.defaultIndicator)
                            : (root.instance.otherGlyph ?? root.instance.indicator ?? root.defaultIndicator)
                    })
                    color: wsButton.stateColor()
                    font.pixelSize: Math.round(root.labelSize)
                    font.bold: root.instance.bold ?? true
                    horizontalAlignment: Text.AlignHCenter
                }

                MouseArea {
                    id: wsHover
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: Services.Wm.focusWorkspace(wsButton.modelData.idx)
                }
            }
        }
    }

        // One focus underline for the row, sliding to the focused workspace.
        Rectangle {
            id: indicator
            // Slides between this output's buttons; appears in place when focus
            // comes (back) to this output.
            property bool placed: false
            anchors.bottom: parent.bottom
            height: root.instance.underlineHeight ?? 2
            visible: root.focusedButton !== null && height > 0
            onVisibleChanged: {
                placed = false;
                if (visible) settle.restart();
            }
            Component.onCompleted: if (visible) settle.restart()
            // Past the row's next layout pass, so the first position isn't slid to.
            Timer {
                id: settle
                interval: 100
                onTriggered: indicator.placed = true
            }
            x: root.focusedButton ? row.x + root.focusedButton.x : 0
            width: root.focusedButton ? root.focusedButton.width : 0
            color: root.activeColor
            Behavior on x {
                enabled: indicator.placed
                NumberAnimation { duration: Services.Ui.durOpen; easing.type: Easing.OutCubic }
            }
            Behavior on width {
                enabled: indicator.placed
                NumberAnimation { duration: Services.Ui.durOpen; easing.type: Easing.OutCubic }
            }
        }

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.NoButton
            onWheel: wheel => {
                if (!(root.instance.scrollEnabled ?? false)
                        || wheel.angleDelta.y === 0) {
                    wheel.accepted = false;
                    return;
                }

                let step = wheel.angleDelta.y < 0 ? 1 : -1;
                if (root.instance.reverseScroll ?? false) step *= -1;
                root.cycleWorkspace(step);
                wheel.accepted = true;
            }
        }
    }
}
