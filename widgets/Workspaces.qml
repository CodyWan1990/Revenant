import QtQuick
import QtQuick.Layouts
import "../services" as Services
import "../components" as Components
import "../components/bar" as BarUi
import "../lib/BarState.js" as BarState

/// Workspace indicators (click to switch), filtered to this bar's output.
/// Middle and right click follow its Click & scroll options; scrolling is
/// its own (Scroll to switch).
Item {
    id: root
    // A Nerd Font dot; a plain one when no Nerd Font is installed (the
    // glyph would be an empty box).
    readonly property string defaultIndicator: Services.Settings.hasNerdFont ? "" : "●"

    /// A state's glyph (polybar's per-state labels), else the one static
    /// indicator, else the default. A cleared field is stored as "", which
    /// means unset here, so the fallbacks use ||.
    function indicatorFor(urgent, focused, visibleElsewhere) {
        const i = opts;
        const glyph = urgent ? i.urgentGlyph : focused ? i.focusedGlyph
            : visibleElsewhere ? i.visibleGlyph : i.otherGlyph;
        return glyph || i.indicator || defaultIndicator;
    }

    property var bar: null
    property var instance: ({})
    /// The options (WidgetCatalog), fallbacks filled in.
    readonly property var opts: Services.WidgetCatalog.values("workspaces", instance)
    // Hidden, at zero width (the bar drops its gap), when the WM has no workspaces.
    readonly property bool supported: Services.Wm.has("workspaces") || preview
    /// The options editor's preview has no screen: its bar names one, and it
    /// shows sample workspaces when that monitor has none.
    readonly property bool preview: bar?.preview === true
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
    // current green, on another monitor yellow, the rest orange, hover unchanged.
    readonly property color activeColor: Services.Colors.byKey(instance.activeColor, Services.Colors.green)
    readonly property color visibleColor: Services.Colors.byKey(instance.visibleColor, Services.Colors.yellow)
    readonly property color urgentColor: Services.Colors.byKey(instance.urgentColor, Services.Colors.red)
    readonly property color occupiedColor: Services.Colors.byKey(instance.occupiedColor, Services.Colors.orange)
    readonly property color vacantColor: Services.Colors.byKey(instance.vacantColor, Services.Colors.orange)
    // null while "auto": hovering only lights the button, it keeps its colour.
    readonly property var hoverColor: Services.Colors.byKey(instance.hoverColor, null)

    // Labels: the bar's font size times the widget's scale.
    readonly property real labelSize: (bar ? bar.fontSize : Services.Settings.fontSize)
        * opts.tagScale

    // workspace.output matches the connector name.
    readonly property string outputName: bar?.screen?.name ?? bar?.screenName ?? ""

    readonly property var ownWsList: Services.Wm.workspaces
        .filter(w => w.output === root.outputName)
        .slice().sort((a, b) => a.idx - b.idx)
    readonly property var allWsList: preview && ownWsList.length === 0 ? [
        { idx: 1, name: "1", isFocused: true, isActive: true, isOccupied: true, isUrgent: false },
        { idx: 2, name: "2", isFocused: false, isActive: false, isOccupied: true, isUrgent: false },
        { idx: 3, name: "3", isFocused: false, isActive: false, isOccupied: true, isUrgent: true },
        { idx: 4, name: "4", isFocused: false, isActive: false, isOccupied: false, isUrgent: false }
    ] : ownWsList

    readonly property var wsList: {
        let list = root.allWsList;
        const vacantMode = root.opts.vacantMode;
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

    // Under the buttons: they take left clicks (go to that workspace), so
    // only middle / right clicks and the gaps reach this.
    BarUi.WidgetActions {
        anchors.fill: parent
        bar: root.bar
        instance: root.instance
        rows: Services.WidgetCatalog.actionsFor("workspaces")
    }

    BarUi.BarItem {
        style: root.instance.style ?? "none"
        accentColor: Services.Colors.byKey(root.instance.color, Services.Colors.workspaceActive)

    RowLayout {
        id: row
        anchors.fill: parent
        spacing: root.opts.itemSpacing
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
                          visible: root.visibleColor, occupied: root.occupiedColor,
                          vacant: root.vacantColor });
                }

                Layout.fillHeight: true
                Layout.preferredWidth: wsLabel.implicitWidth
                    + 2 * root.opts.tagPadding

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
                    text: Services.Fmt.fill(root.opts.format, {
                        index: wsButton.modelData.indexLabel ?? wsButton.modelData.idx,
                        name: wsButton.dispVal,
                        indicator: root.indicatorFor(wsButton.urgent, wsButton.focused, wsButton.active)
                    })
                    color: wsButton.stateColor()
                    font.pixelSize: Math.round(root.labelSize)
                    font.bold: root.opts.bold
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
            height: root.opts.underlineHeight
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
                if (!root.opts.scrollEnabled
                        || wheel.angleDelta.y === 0) {
                    wheel.accepted = false;
                    return;
                }

                let step = wheel.angleDelta.y < 0 ? 1 : -1;
                if (root.opts.reverseScroll) step *= -1;
                root.cycleWorkspace(step);
                wheel.accepted = true;
            }
        }
    }
}
