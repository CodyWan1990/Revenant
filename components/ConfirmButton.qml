import QtQuick
import "../services" as Services

/// A destructive action that asks inline before it acts: "Remove" becomes
/// "Remove Firefox?  [Remove] [Keep]" in place, and goes back by itself.
/// Only the confirm button turns red; nothing happens until it is pressed.
///
///   text          the idle button ("Remove", "Forget", "Disconnect")
///   question      shown while armed ("Remove Firefox?"); "" = just the buttons
///   confirmText   the red button while armed (defaults to `text`)
///   keepText      the safe button while armed
///   timeoutMs     disarm after this long without a decision
///   keepMouseConfirmation  keep a mouse-armed prompt through pointer and cursor changes
///   maxWidth      widest the armed row may get; a long question wraps
///   confirmed()   the only signal that should do the destructive thing
///
/// Keyboard (KeyNavCursor leaf): Enter arms; while armed the highlight starts
/// on Keep, Left/Right moves it between confirm and Keep, Enter takes it.
/// Disarms on timeout. By default it also disarms when the keyboard cursor
/// or pointer leaves the control. arm() may be called by the owner, e.g. when a
/// switch asks before turning something off. Extracted from ServiceRow's
/// "Are you sure?" box.
Item {
    id: root

    property string text: "Remove"
    property string question: ""
    property string confirmText: text
    property string keepText: "Keep"
    property int timeoutMs: 4000
    property bool keepMouseConfirmation: false
    property int buttonHeight: 28
    property string fontFamily: Services.Ui.uiFont
    property real maxWidth: parent ? parent.width : Services.Ui.proseWidth
    /// Set by a host whose keyboard cursor is on this control.
    property bool cursor: false

    /// Showing the question and the two buttons.
    readonly property bool armed: priv.armed
    /// While armed: 0 = confirm highlighted, 1 = Keep (the default).
    readonly property int choice: priv.choice

    signal confirmed()

    function arm(fromMouse = false) {
        if (!enabled)
            return;
        priv.mouseArmed = fromMouse;
        priv.armed = true;
        priv.choice = 1;
        priv.pointerIn = false;
        resetTimer.restart();
    }
    function disarm() {
        priv.armed = false;
        resetTimer.stop();
    }
    function confirm() {
        disarm();
        confirmed();
    }

    /// Keyboard surface (see SettingsPage).
    function keyActivate() {
        if (!enabled)
            return;
        if (!armed)
            arm();
        else if (choice === 0)
            confirm();
        else
            disarm();
    }
    function keyAdjust(delta) {
        if (!armed)
            return;
        priv.choice = delta < 0 ? 0 : 1;
        resetTimer.restart();
    }

    onCursorChanged: if (!cursor && armed && !(keepMouseConfirmation && priv.mouseArmed)) disarm()
    onEnabledChanged: if (!enabled) disarm()

    implicitWidth: armed ? armedRow.implicitWidth : idleButton.implicitWidth
    implicitHeight: armed ? armedRow.implicitHeight : buttonHeight
    opacity: Services.Ui.enabledOpacity(root)

    QtObject {
        id: priv
        property bool armed: false
        property bool mouseArmed: false
        property int choice: 1
        /// The pointer has been over the armed row since it armed.
        property bool pointerIn: false
    }

    Timer {
        id: resetTimer
        interval: root.timeoutMs
        onTriggered: root.disarm()
    }

    TextButton {
        id: idleButton
        visible: !root.armed
        text: root.text
        fontFamily: root.fontFamily
        buttonHeight: root.buttonHeight
        hoverColor: Services.Colors.red
        cursor: root.cursor
        onClicked: root.arm(true)
    }

    Row {
        id: armedRow
        visible: root.armed
        spacing: Services.Ui.spaceSm

        // The pointer leaving the question counts as "keep". Only once it
        // has been over it: when the row reflows elsewhere (a Flow wrapping
        // it to the next line), the pointer starts outside and must not
        // disarm it on the spot.
        HoverHandler {
            enabled: !(root.keepMouseConfirmation && priv.mouseArmed)
            onHoveredChanged: {
                if (hovered)
                    priv.pointerIn = true;
                else if (root.armed && priv.pointerIn)
                    root.disarm();
            }
        }

        StyledText {
            id: questionText
            visible: root.question !== ""
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(0, Math.min(implicitWidth, Services.Ui.proseWidth,
                root.maxWidth - confirmButton.implicitWidth - keepButton.implicitWidth - armedRow.spacing * 2))
            text: root.question
            color: Services.Colors.foreground
            font.family: Services.Ui.uiFont
            font.pixelSize: Services.Ui.textSmall
            wrapMode: Text.WordWrap
        }
        TextButton {
            id: confirmButton
            anchors.verticalCenter: parent.verticalCenter
            text: root.confirmText
            fontFamily: root.fontFamily
            buttonHeight: root.buttonHeight
            idleColor: Services.Colors.red
            idleTextColor: Services.Colors.background
            idleBorderColor: Services.Colors.red
            hoverColor: Services.Colors.red
            hoverBorderColor: Services.Colors.foreground
            cursor: root.cursor && root.choice === 0
            onClicked: root.confirm()
        }
        TextButton {
            id: keepButton
            anchors.verticalCenter: parent.verticalCenter
            text: root.keepText
            fontFamily: root.fontFamily
            fontBold: true
            buttonHeight: root.buttonHeight
            cursor: root.cursor && root.choice === 1
            onClicked: root.disarm()
        }
    }
}
