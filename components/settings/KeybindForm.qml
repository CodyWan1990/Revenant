import QtQuick
import "../../services" as Services
import ".." as Components
import "." as SettingsUi

/// Settings → Keybinds: the add / edit form (action, command or app, the
/// key combination with recording, no-repeat, save / remove, another key
/// combination for the same action). "Select a shortcut" until a list row is
/// picked or a new one started. When the keys are taken, "Replace the other
/// one" asks, then moves them here in one change (page.replaceClash). The page
/// places and sizes it.
Components.Card {
    /// The keybind editor page: what's being edited, and its actions.
    required property var page
    // The page reads and fills these fields.
    property alias actionName: actionName
    property alias installedPicker: installedPicker
    property alias actionCommand: actionCommand
    property alias shortcutInput: shortcutInput
    property alias chordField: chordField
    property alias editorCard: bindingEditor
    id: bindingEditor
    title: page.adding
        ? (page.template && !page.template.disabled ? "Another shortcut for " + page.template.action : "New shortcut")
        : (page.selected?.action ?? "Select a shortcut")
    description: page.adding || page.selected ? ""
        : "Pick one in the list to change its keys, or use + New shortcut."

    /// The shortcut already using the keys entered here, if any.
    readonly property var clash: page.clashFor(chordField.text, page.adding ? -1 : page.selectedLine)
    readonly property bool showForm: page.adding ? page.actionChosen : !!page.selected
    /// The form is complete enough to write: keys entered, the fields this kind
    /// of shortcut needs filled, and (when editing) something changed. Save and
    /// Add also need the keys free; Replace needs them taken.
    readonly property bool canSubmit: !page.busy && chordField.text.trim() !== "" && (page.adding
        ? page.actionChosen
            && (!page.customAction || actionName.text.trim() !== "")
            && (!(page.customAction || page.editableExec) || actionCommand.text.trim() !== "")
        : !!page.selected
            && (!page.editableExec || actionCommand.text.trim() !== "")
            && (chordField.text.trim() !== page.selected.chord || page.noRepeat !== page.selected.noRepeat
                || (page.editableExec && actionCommand.text.trim() !== page.selected.appCommand)))

    SettingsUi.OptionRow {
        title: "Group"
        visible: page.adding
        Components.StyledDropdown {
            width: parent.width
            labelWidth: 0
            enabled: !page.busy
            model: page.configSections
            descriptions: page.sectionDescriptions
            currentValue: page.addSection
            onSelected: value => {
                page.addSection = value;
                page.chooseTemplate(page.noTemplate);
            }
        }
    }

    SettingsUi.OptionRow {
        title: "What it does"
        description: "Type to search. \"Custom command\" runs anything you like."
        visible: page.adding
        Components.StyledDropdown {
            width: parent.width
            labelWidth: 0
            enabled: !page.busy
            filterable: true
            placeholder: "Choose an action\u2026"
            model: page.actionOptions
            currentValue: page.templateLine === page.customTemplate ? "Custom command"
                : (page.template?.action ?? "")
            onSelected: title => page.chooseAction(title)
        }
    }

    SettingsUi.OptionRow {
        title: "Name"
        description: "How it shows in the list, like \"Open calculator\"."
        visible: page.customAction
        Components.SettingField { id: actionName; width: parent.width; enabled: !page.busy }
    }

    SettingsUi.OptionRow {
        title: "App"
        visible: page.appForm && page.installedApps.length > 0
        AppPicker {
            id: installedPicker
            width: parent.width
            label: ""
            labelWidth: 0
            enabled: !page.busy
            placeholder: "Choose an app\u2026"
            currentValue: page.pickedApp
            onPicked: app => page.pickApp(app.title)
        }
    }

    SettingsUi.OptionRow {
        title: page.appForm ? "Or type the app or command" : "Command"
        description: page.appForm ? "An installed app's name, or a program and its options."
            : "An i3 command, like \"exec firefox\" or \"workspace 3\"."
        visible: page.customAction || page.editableExec
        Components.SettingField {
            id: actionCommand
            width: parent.width
            enabled: !page.busy
            onLiveEdited: value => { if (value !== page.pickedApp) page.pickedApp = ""; }
        }
    }

    SettingsUi.OptionRow {
        title: "Keys"
        description: page.manualShortcut ? "In i3's words, like $mod+Shift+q ($mod is Super)."
            : "Click the box, then press the keys together."
        visible: bindingEditor.showForm
        Item {
            id: shortcutInput
            width: parent.width
            height: 36
            property bool cursor: false

            function keyActivate() {
                if (page.manualShortcut) chordField.keyActivate();
                else page.run("capture", [page.mod]);
            }

            Components.TextButton {
                width: parent.width
                anchors.verticalCenter: parent.verticalCenter
                fontFamily: Services.Ui.monoFont
                visible: !page.manualShortcut
                enabled: !page.busy
                cursor: shortcutInput.cursor
                fontBold: chordField.text !== ""
                text: page.recordingShortcut ? "Listening… press the keys"
                    : (chordField.text ? page.prettyChord(chordField.text)
                        : "Click to set the keys")
                onClicked: shortcutInput.keyActivate()
            }

            Components.SettingField {
                id: chordField
                width: parent.width
                anchors.verticalCenter: parent.verticalCenter
                visible: page.manualShortcut
                enabled: !page.busy
                cursor: shortcutInput.cursor
            }
        }
    }

    Column {
        width: parent.width
        spacing: Services.Ui.spaceSm
        visible: bindingEditor.showForm && bindingEditor.clash !== null
        Components.StatusLine {
            kind: "warn"
            text: "These keys already do \"" + (bindingEditor.clash?.action ?? "") + "\". "
                + "i3 keeps only one of them: pick other keys, or take them from that one."
        }
        Components.ConfirmButton {
            objectName: "replaceClash"
            text: "Replace the other one"
            confirmText: "Replace"
            question: "Take " + page.prettyChord(chordField.text) + " from \"" + (bindingEditor.clash?.action ?? "") + "\"?"
            maxWidth: parent.width
            enabled: bindingEditor.canSubmit && bindingEditor.clash !== null
            Accessible.name: "Take these keys from " + (bindingEditor.clash?.action ?? "")
            onConfirmed: page.replaceClash()
        }
    }

    Components.LinkButton {
        text: page.manualShortcut ? "Press the keys instead" : "Type the keys instead"
        visible: bindingEditor.showForm
        enabled: !page.busy
        onClicked: {
            page.manualShortcut = !page.manualShortcut;
            if (page.manualShortcut) chordField.keyActivate();
        }
    }

    Components.SettingsToggle {
        label: "Only once while held"
        description: "Holding the keys does it once, instead of again and again."
        checked: page.noRepeat
        visible: bindingEditor.showForm
        enabled: !page.busy
        onToggled: value => page.noRepeat = value
    }

    Components.StyledText {
        width: parent.width
        visible: text !== "" && !page.editableExec && !page.customAction
        text: page.adding
            ? (page.availableActions.find(item => item.line === page.templateLine)?.command ?? "")
            : (page.selected?.command ?? "")
        wrapMode: Text.WrapAnywhere
        color: Services.Colors.surfaceVariantText
        font.pixelSize: Services.Ui.textSmall
    }

    Components.Divider {
        visible: page.adding || !!page.selected
    }

    Flow {
        width: parent.width
        spacing: 8
        SettingsUi.PrimaryButton {
            text: "Save"
            visible: !page.adding && !!page.selected
            enabled: bindingEditor.canSubmit && bindingEditor.clash === null
            onClicked: page.run("save", page.editArgs())
        }
        SettingsUi.PrimaryButton {
            text: "Add shortcut"
            visible: page.adding
            enabled: bindingEditor.canSubmit && bindingEditor.clash === null
            onClicked: page.run("add", page.editArgs())
        }
        Components.ConfirmButton {
            text: "Remove this shortcut"
            confirmText: "Remove"
            question: page.selected ? "Remove " + page.selected.chord + "?" : ""
            maxWidth: parent.width
            visible: !page.adding && !!page.selected
            enabled: !page.busy
            onConfirmed: page.run("remove", [page.selected.section, page.revisions[page.selected.section],
                String(page.selectedLine)])
        }
        Components.TextButton {
            text: "Cancel"
            fontFamily: Services.Ui.uiFont
            visible: page.adding
            enabled: !page.busy
            onClicked: {
                page.adding = false;
                chordField.text = page.selected?.chord ?? "";
                actionCommand.text = page.selected?.appCommand ?? "";
                page.noRepeat = page.selected?.noRepeat ?? false;
                page.message = "";
            }
        }
    }

    Components.LinkButton {
        objectName: "addAlternate"
        visible: !page.adding && !!page.selected
        enabled: !page.busy
        text: "Add another key combination for this"
        onClicked: page.beginAdd(page.selected)
    }

    Components.StatusLine {
        kind: page.messageKind
        text: page.message
    }
}
