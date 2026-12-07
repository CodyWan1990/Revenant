import QtQuick
import QtQuick.Layouts
import "../services" as Services
import "../components" as Components

/// Power menu overlay — replaces rofi-based powermenu.sh.
Components.OverlayPanel {
    id: menu

    title: Services.Paths.shellName + "-power-menu"

    onOpened: {
        pendingAction = "";
        pendingLabel = "";
        selectedButton = 0;
    }
    onFocusRequested: focusScope.forceActiveFocus()

    property string fontFamily: Services.Settings.fontFamily

    property string pendingAction: ""   // "logout", "reboot", "shutdown", or ""
    property string pendingLabel: ""
    property int selectedButton: 0      // 0=Logout, 1=Reboot, 2=Shutdown (or 0=No, 1=Yes in confirm)

    function requestAction(action, label) {
        pendingAction = action;
        pendingLabel = label;
    }

    /// The last button: Shutdown, or Yes while confirming.
    readonly property int lastButton: pendingAction !== "" ? 1 : 2

    // ─── Vim mode (components/VimKeys.qml): one row, so j = right, k = left ───
    function moveButton(step) { selectedButton = Math.max(0, Math.min(lastButton, selectedButton + step)); }
    function vimStep(dx, dy) { moveButton(dx !== 0 ? dx : dy); }
    function vimEdge(dir) { selectedButton = dir < 0 ? 0 : lastButton; }
    /// No search field: `/` stays in NORMAL.
    function vimSearch() { return false; }

    function confirm() {
        powerActions.perform(pendingAction);
        if (pendingAction !== "logout") close();
    }

    // Keys must be on an Item, not the PanelWindow, so the menu lives inside a
    // FocusScope rather than beside one — as a sibling it only ever saw a key
    // while it personally held focus, which is why none of these fired.
    FocusScope {
        id: focusScope
        anchors.fill: parent
        focus: true

        // Vim mode: keys go to the shared translator first (no-op while off).
        Keys.forwardTo: menu.vimForward
        Keys.onEscapePressed: {
            if (menu.pendingAction !== "")
                menu.pendingAction = "";
            else
                menu.close();
        }
        Keys.onLeftPressed: menu.moveButton(-1)
        Keys.onRightPressed: menu.moveButton(1)
        Keys.onReturnPressed: {
            if (menu.pendingAction !== "") {
                if (menu.selectedButton === 0) menu.pendingAction = "";
                else menu.confirm();
            } else {
                let actions = ["logout", "reboot", "shutdown"];
                let labels = ["Logout", "Reboot", "Shutdown"];
                menu.requestAction(actions[menu.selectedButton], labels[menu.selectedButton]);
                menu.selectedButton = 0;
            }
        }

        Components.OverlaySurface {
            anchors.centerIn: parent
            width: 380
            // One height for both steps: this surface sizes the X window, and i3
            // keeps a floating window at its mapped size, so growing it for the
            // confirm step clipped it top and bottom. Sized from the content
            // (margins + title + divider + the taller step + hint + 3 gaps).
            height: 2 * content.anchors.margins + 3 * content.spacing
                + title.implicitHeight + divider.height + hint.implicitHeight
                + Math.max(powerActions.implicitHeight, confirmStep.implicitHeight)
            opacity: menu.contentOpacity

            Column {
                id: content
                anchors.fill: parent
                anchors.margins: 20
                spacing: 16

                Text {
                    id: title
                    text: "\uF011  Power Menu"
                    color: Services.Colors.foreground
                    font.family: menu.fontFamily
                    font.pixelSize: Services.Ui.px(19)
                    font.bold: true
                    anchors.horizontalCenter: parent.horizontalCenter
                }

                Rectangle { id: divider; width: parent.width; height: 1; color: Services.Colors.color8 }

                // ─── Action buttons (hidden during confirmation) ───
                Components.PowerActions {
                    id: powerActions
                    width: parent.width
                    spacing: 10
                    visible: menu.pendingAction === ""
                    buttonHeight: 50
                    showIcons: true
                    confirm: true
                    selectedIndex: menu.pendingAction === "" ? menu.selectedButton : -1
                    onRequested: (action, label) => menu.requestAction(action, label)
                    onHovered: index => menu.selectedButton = index
                }

                // ─── Confirmation (shown after selecting an action) ───
                Column {
                    id: confirmStep
                    width: parent.width
                    spacing: 12
                    visible: menu.pendingAction !== ""

                    Text {
                        textFormat: Text.PlainText
                        text: menu.pendingLabel + "?"
                        color: Services.Colors.foreground
                        font.family: menu.fontFamily
                        font.pixelSize: Services.Ui.textTitle
                        font.bold: true
                        anchors.horizontalCenter: parent.horizontalCenter
                    }

                    RowLayout {
                        anchors.horizontalCenter: parent.horizontalCenter
                        spacing: 16

                        Components.InteractiveListRow {
                            id: cancelButton
                            Layout.preferredWidth: 120
                            Layout.preferredHeight: 40
                            radius: Services.Ui.radiusSm
                            tile: true
                            selected: menu.pendingAction !== "" && menu.selectedButton === 0
                            idleColor: Services.Colors.color0
                            border.color: Services.Colors.color8
                            border.width: 1
                            onEntered: menu.selectedButton = 0
                            onClicked: menu.pendingAction = ""

                            Text {
                                anchors.centerIn: parent
                                text: "No"
                                color: cancelButton.selected ? Services.Ui.menuSelectionText : Services.Colors.surfaceVariantText
                                font.family: menu.fontFamily
                                font.pixelSize: Services.Ui.textSubtitle
                            }
                        }

                        // A confirmed action is the one solid fill: red for danger.
                        Rectangle {
                            id: confirmButton
                            readonly property bool active: confirmHover.containsMouse || (menu.pendingAction !== "" && menu.selectedButton === 1)
                            readonly property color fill: menu.pendingAction === "shutdown" ? Services.Colors.red : Services.Colors.accent
                            Layout.preferredWidth: 120
                            Layout.preferredHeight: 40
                            radius: Services.Ui.radiusSm
                            color: active ? fill : Services.Colors.color0
                            border.color: active ? fill : Services.Colors.color8
                            border.width: 1
                            Behavior on color { ColorAnimation { duration: Services.Ui.durFast } }

                            Text {
                                anchors.centerIn: parent
                                text: "Yes"
                                color: confirmButton.active ? Services.Colors.textOn(confirmButton.fill) : confirmButton.fill
                                font.family: menu.fontFamily
                                font.pixelSize: Services.Ui.textSubtitle
                            }
                            MouseArea {
                                id: confirmHover
                                anchors.fill: parent
                                hoverEnabled: true
                                onClicked: menu.confirm()
                                onContainsMouseChanged: if (containsMouse) menu.selectedButton = 1
                            }
                        }
                    }
                }

                Text {
                    id: hint
                    text: "Press Escape to cancel"
                    color: Services.Colors.surfaceVariantText
                    font.family: menu.fontFamily
                    font.pixelSize: Services.Ui.textSmall
                    anchors.horizontalCenter: parent.horizontalCenter
                }
            }
        }
    }
}
