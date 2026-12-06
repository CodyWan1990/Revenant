import QtQuick
import QtQuick.Layouts
import "../services" as Services

/// Bordered single-line text field used across the settings tabs.
Rectangle {
    id: field

    property alias text: input.text
    property bool password: false
    /// Grey hint shown while the field is empty.
    property string placeholder: ""
    /// Set by a host whose keyboard cursor is on this row.
    property bool cursor: false
    signal edited(string value)
    /// Fires per keystroke — for live UI state (e.g. enabling a save button).
    /// Don't wire this to Settings writes; use edited() (editingFinished) for those.
    signal liveEdited(string value)
    /// Enter pressed in the field (editingFinished also fires on focus loss,
    /// so use this when only an explicit confirm may save).
    signal submitted(string value)
    /// Esc pressed in the field.
    signal cancelled()

    /// Keyboard surface (see SettingsPage). Enter starts editing; while the
    /// TextInput holds focus the arrows are its own, which is why the host's
    /// row cursor stops moving until Esc or Enter gives the keyboard back.
    function keyActivate() { input.forceActiveFocus(); }
    /// The text input has the keyboard (being edited).
    readonly property bool editing: input.activeFocus
    /// Put `s` in at the text cursor and start editing there (token chips).
    function insertAtCursor(s) {
        input.insert(input.cursorPosition, s);
        input.forceActiveFocus();
    }

    function vimSubmit(event) {
        event.accepted = Services.KeyMode.enabled;
        if (!event.accepted)
            return;
        field.submitted(input.text);
        input.focus = false;   // editingFinished → edited()
    }

    /// Type into the field without focusing it (type-to-search from a page):
    /// printable text appends, Backspace deletes. true when taken; false for
    /// anything else, and for Backspace on an empty field.
    function typeKey(key, text) {
        if (key === Qt.Key_Backspace) {
            if (input.text === "")
                return false;
            input.text = input.text.slice(0, -1);
            return true;
        }
        const code = text.length === 1 ? text.charCodeAt(0) : 0;
        if (code < 32 || code === 127)
            return false;
        input.text += text;
        return true;
    }

    Layout.fillWidth: true
    implicitHeight: Services.Ui.fieldHeight
    radius: Services.Ui.radiusSm
    color: Services.Ui.fieldColor
    border.color: input.activeFocus || field.cursor ? Services.Colors.accent
                                                    : Services.Ui.subtleBorder
    border.width: input.activeFocus || field.cursor ? 2 : 1

    TextInput {
        id: input
        anchors.fill: parent
        anchors.leftMargin: Services.Ui.spaceSm
        anchors.rightMargin: Services.Ui.spaceSm
        verticalAlignment: TextInput.AlignVCenter
        color: Services.Colors.foreground
        selectionColor: Services.Colors.accent
        selectedTextColor: Services.Colors.background
        font.family: Services.Settings.fontFamily
        font.pixelSize: Services.Ui.textBodyLarge
        clip: true
        selectByMouse: true
        echoMode: field.password ? TextInput.Password : TextInput.Normal
        // Explicit: the default mask "●" is missing from the UI font (renders as nothing).
        passwordCharacter: "*"
        onEditingFinished: field.edited(text)
        onTextChanged: field.liveEdited(text)

        // Esc abandons the keyboard without committing; Enter commits first
        // (onEditingFinished fires on accept). Either way focus goes back up to
        // the enclosing FocusScope, so the arrows return to the host's row
        // cursor and Esc reads as "leave the field", not "close the panel".
        Keys.onEscapePressed: event => {
            event.accepted = true;
            input.focus = false;
            field.cancelled();
        }
        onAccepted: {
            field.submitted(text);
            input.focus = false;
        }
        // Vim mode: Enter commits and leaves INSERT here, and is taken, so it
        // doesn't go on to the host's Enter (which would start editing again).
        // Off: unaccepted, so onAccepted above runs as always.
        Keys.onReturnPressed: event => field.vimSubmit(event)
        Keys.onEnterPressed: event => field.vimSubmit(event)
    }

    StyledText {
        anchors.left: parent.left
        anchors.leftMargin: Services.Ui.spaceSm
        anchors.verticalCenter: parent.verticalCenter
        visible: input.text === "" && field.placeholder !== ""
        text: field.placeholder
        width: Math.max(0, parent.width - 2 * Services.Ui.spaceSm)
        elide: Text.ElideRight
        color: Services.Colors.surfaceVariantText
        font.family: Services.Ui.uiFont
        font.pixelSize: Services.Ui.textBodyLarge
    }
}
