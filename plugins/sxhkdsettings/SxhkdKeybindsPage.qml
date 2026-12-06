import QtQuick
import "../../services" as Services
import "../../components" as Components
import "../../components/settings" as SettingsUi
import "../../lib" as Lib
import "../../services/wm/BspwmActions.js" as BspwmActions

SettingsUi.SettingsPage {
    id: root
    anchors.fill: parent
    horizontalPadding: Services.Ui.spaceXl

    property var config: null
    property alias query: searchField.text
    property string message: ""
    property string messageKind: "info"
    property bool adding: false
    property string selectedLine: "-1"
    onSelectedLineChanged: removeShortcut?.disarm()
    property string actionChoice: ""
    property string suggestedSection: ""
    property string keyLayout: ""
    readonly property string customAction: "Custom command"
    readonly property string appAction: "Open an app"
    readonly property var apps: Services.Apps.pickable
    readonly property var actionChoices: [appAction, customAction].concat(BspwmActions.presets.map(preset => preset.title))
    readonly property var chosenPreset: BspwmActions.presets.find(preset => preset.title === actionChoice)
    readonly property var draftApp: BspwmActions.appFor(command.text.trim(), apps, Services.Apps.entries)
    readonly property var bindings: {
        const result = [];
        for (const group of config?.bindings ?? []) {
            if (group.members) {
                group.members.forEach((member, index) => result.push(presentBinding(Object.assign({}, group, member, {
                    line: String(group.line) + ":" + index, splitCount: 0
                }))));
            } else {
                result.push(presentBinding(Object.assign({}, group, { line: String(group.line) })));
            }
        }
        return result;
    }
    readonly property var selected: bindings.find(binding => binding.line === selectedLine)
    readonly property bool directional: !!chosenPreset?.keys || (!!selected?.directional && command.text.trim() === selected.command)
    readonly property bool busy: worker.running
    readonly property bool capturing: worker.operation === "capture"
    readonly property bool editing: adding || !!selected
    readonly property bool dirty: editing && (adding || sectionName.text.trim() !== selected?.section
            || hotkey.text.trim() !== selected?.keys || command.text.trim() !== selected?.command
            || actionName.text.trim() !== (selected?.label ?? ""))
    readonly property bool canSave: !busy && dirty && sectionName.text.trim() !== "" && hotkey.text.trim() !== ""
        && command.text.trim() !== ""

    readonly property var rows: {
        const words = query.trim().toLowerCase().split(/\s+/);
        const result = [];
        for (const name of config?.sections ?? []) {
            const entries = bindings.filter(binding => binding.section === name && words.every(word =>
                (name + " " + binding.keys + " " + binding.action + " " + binding.command).toLowerCase().includes(word)));
            if (entries.length === 0) continue;
            result.push({ heading: name, count: entries.length });
            for (const binding of entries)
                result.push({ binding: binding, section: name });
        }
        return result;
    }
    readonly property SettingsUi.KeybindSections sectionState: SettingsUi.KeybindSections {
        pageId: "sxhkd_keybinds"
        sections: root.rows.filter(row => row.heading).map(row => row.heading)
        expanded: Services.SettingsTabs.recall(pageId, "expanded", sections.slice(0, 1))
        query: root.query
        onToggled: Qt.callLater(root.refreshStops)
    }

    function describe(value) { return BspwmActions.describe(value, apps, Services.Apps.entries); }

    function presentBinding(binding) {
        binding.action = binding.label || describe(binding.command);
        binding.disabled = false;
        return binding;
    }

    function suggestSection(name) {
        if (!adding || sectionName.text !== suggestedSection) return;
        const key = name.toLowerCase();
        const match = config.sections.find(section => section.toLowerCase() === key)
            ?? config.sections.find(section => section.toLowerCase().includes(key.replace(/s$/, "")));
        suggestedSection = match ?? name;
        sectionName.text = suggestedSection;
    }

    function chooseAction(value) {
        const wasDirectional = directional;
        actionChoice = value;
        if (chosenPreset) {
            command.text = chosenPreset.command;
            actionName.text = "";
            suggestSection(chosenPreset.section);
            if (chosenPreset.keys && !wasDirectional) {
                hotkey.text = chosenPreset.keys;
                keyLayout = "Arrow keys";
            }
        } else if (value === appAction) {
            suggestSection("Applications");
            appPicker.expand();
        }
    }

    function openEditor(binding) {
        suggestedSection = binding?.section ?? selected?.section ?? config.sections[0];
        sectionName.text = suggestedSection;
        selectedLine = binding?.line ?? "-1";
        adding = !binding;
        hotkey.text = binding?.keys ?? "";
        keyLayout = binding?.layout ?? "";
        command.text = binding?.command ?? "";
        actionName.text = binding?.label ?? "";
        actionChoice = binding ? BspwmActions.presetFor(binding.command)?.title ?? (draftApp ? appAction : customAction) : "";
        message = "";
        Qt.callLater(() => {
            layoutNow();
            if (area.stacked) {
                const position = editor.mapToItem(contentItem, 0, 0);
                contentY = Math.max(0, Math.min(position.y - verticalPadding, contentHeight - height));
            }
            if (cursorIndex >= 0) {
                refreshStops();
                const stop = nav.stops.findIndex(item => item.item === (binding ? hotkey : actionPicker));
                if (stop >= 0) setCursor(stop);
            }
        });
    }

    function selectBinding(binding) { openEditor(binding); }

    function closeDetail() {
        if (!removeShortcut.armed) return false;
        removeShortcut.disarm();
        return true;
    }

    function windowClosed() { removeShortcut.disarm(); }

    function useCapturedKeys(chord) {
        // Keep release and replay flags when replacing a single chord.
        const prefix = hotkey.text.trim().match(/^(?:\w+\s*\+\s*)*(~?@?)\w+$/)?.[1] ?? "";
        hotkey.text = chord.replace(/\w+$/, prefix + "$&");
    }

    Component.onCompleted: worker.run("list")

    Lib.JsonScript {
        id: worker
        script: "sxhkd/key_editor.py"
        fallbackError: "Could not complete the sxhkd operation."
        onFailed: error => {
            root.message = error;
            root.messageKind = "error";
        }
        onSucceeded: (result, operation) => {
            if (operation === "direction") {
                hotkey.text = result.chord;
                root.keyLayout = result.layout;
                root.message = "";
                return;
            }
            if (operation === "capture") {
                if (result.chord) root.useCapturedKeys(result.chord);
                root.message = result.chord ? "Keys recorded." : "Recording cancelled.";
                root.messageKind = result.chord ? "ok" : "info";
                return;
            }
            const changed = root.config && (root.config.revision !== result.revision || root.config.path !== result.path);
            const splitSection = operation === "split" ? root.selected?.section : "";
            root.message = operation === "reload" ? "Reload requested."
                : operation === "save" ? "Shortcut saved. Use Reload sxhkd to apply it."
                : operation === "remove" ? "Shortcut removed. Use Reload sxhkd to apply the change."
                : operation === "split" ? "Split into individual shortcuts."
                : "";
            root.messageKind = operation === "list" ? "info" : "ok";
            if (changed || operation === "save" || operation === "remove" || operation === "split") {
                root.selectedLine = "-1";
                root.adding = false;
            }
            root.config = result;
            if (operation === "save") root.sectionState.setOpen(sectionName.text.trim(), true);
            if (splitSection) {
                root.query = "";
                root.sectionState.setOpen(splitSection, true);
            }
        }
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth

        Flow {
            width: parent.width
            spacing: Services.Ui.spaceSm

            Components.SettingField {
                id: searchField
                width: parent.width >= Services.Ui.px(360)
                    ? parent.width - addShortcut.width - parent.spacing : parent.width
                placeholder: "Search shortcuts"
                Accessible.name: "Search by action, key or command"
            }
            SettingsUi.PrimaryButton {
                id: addShortcut
                objectName: "newSxhkdShortcut"
                text: "+ New shortcut"
                enabled: !root.busy && !!root.config
                onClicked: root.openEditor(null)
            }
        }

        Flow {
            width: parent.width
            spacing: Services.Ui.spaceSm

            Components.TextButton {
                text: root.sectionState.allOpen ? "Collapse all" : "Expand all"
                enabled: root.sectionState.sections.length > 0
                onClicked: root.sectionState.setAll(!root.sectionState.allOpen)
            }
            Components.TextButton {
                objectName: "reloadSxhkd"
                text: "Reload sxhkd"
                enabled: !root.busy && root.config?.running === true
                onClicked: worker.run("reload", [root.config.path])
            }
            Components.TextButton {
                text: "Refresh from disk"
                enabled: !root.busy
                onClicked: worker.run("list")
            }
        }

        Components.StatusLine {
            kind: root.busy ? "loading" : root.messageKind
            text: root.capturing ? "" : root.busy ? "Working…" : root.message
        }
    }

    Item {
        id: area
        x: root.horizontalPadding
        width: root.rowWidth
        visible: !!root.config
        readonly property int gap: Services.Ui.spaceLg
        readonly property bool stacked: width < Services.Ui.px(690)
        readonly property int editorWidth: stacked ? width : Math.round(width * 0.48)
        readonly property int listWidth: !root.editing || stacked ? width : width - editorWidth - gap
        implicitHeight: list.y + (stacked || !root.editing ? list.height : Math.max(editor.height, list.height))

        Components.Card {
            id: editor
            visible: root.editing
            x: area.stacked ? 0 : area.listWidth + area.gap
            y: area.stacked ? 0 : Math.max(0, Math.min(root.contentY - area.y, list.height - height))
            width: area.editorWidth
            title: root.adding ? "New shortcut" : root.selected?.action ?? "Edit shortcut"

            Column {
                width: parent.width
                spacing: Services.Ui.rowSpacing
                enabled: !root.busy

                SettingsUi.OptionRow {
                    title: "What it does"
                    Components.StyledDropdown {
                        id: actionPicker
                        objectName: "sxhkdActionPicker"
                        labelWidth: 0
                        filterable: true
                        placeholder: "Choose an action…"
                        model: root.actionChoices
                        currentValue: root.actionChoice
                        Accessible.name: "What it does"
                        onSelected: value => root.chooseAction(value)
                    }
                }

                SettingsUi.OptionRow {
                    title: "App"
                    visible: root.actionChoice === root.appAction
                    SettingsUi.AppPicker {
                        id: appPicker
                        objectName: "sxhkdAppPicker"
                        width: parent.width
                        label: ""
                        labelWidth: 0
                        placeholder: "Choose an app…"
                        currentValue: root.draftApp?.title ?? ""
                        Accessible.name: "Installed app"
                        onPicked: app => {
                            command.text = "gtk-launch " + app.id;
                            actionName.text = "";
                        }
                    }
                }

                SettingsUi.OptionRow {
                    title: "Name (optional)"
                    visible: root.actionChoice !== ""
                    Components.SettingField {
                        id: actionName
                        objectName: "sxhkdActionName"
                        width: parent.width
                        placeholder: command.text.trim() ? root.describe(command.text.trim()) : "Name shown in the shortcut list"
                        Accessible.name: "Shortcut name"
                    }
                }

                SettingsUi.OptionRow {
                    title: "Section"
                    Components.SettingField {
                        id: sectionName
                        objectName: "sxhkdSection"
                        width: parent.width
                        placeholder: "Existing or new section name"
                        Accessible.name: "Section"
                    }
                }

                SettingsUi.OptionRow {
                    title: "Directional keys"
                    visible: root.directional
                    Components.StyledDropdown {
                        objectName: "sxhkdDirectionLayout"
                        labelWidth: 0
                        placeholder: "Custom keys"
                        model: ["Arrow keys", "Vim keys"]
                        currentValue: root.keyLayout
                        Accessible.name: "Directional keys"
                        onSelected: value => worker.run("direction", [hotkey.text, command.text, value])
                    }
                }

                SettingsUi.OptionRow {
                    title: "Hotkey"
                    Row {
                        width: parent.width
                        spacing: Services.Ui.spaceSm
                        Components.SettingField {
                            id: hotkey
                            objectName: "sxhkdHotkey"
                            width: recordKeys.visible ? parent.width - recordKeys.width - parent.spacing : parent.width
                            placeholder: "super + Return"
                            Accessible.name: "Hotkey"
                            onLiveEdited: root.keyLayout = ""
                        }
                        Components.TextButton {
                            id: recordKeys
                            objectName: "recordSxhkdKeys"
                            anchors.verticalCenter: hotkey.verticalCenter
                            visible: !root.directional
                            text: "Record keys"
                            onClicked: worker.run("capture", [Services.Paths.shellName + "-settings"])
                        }
                    }
                }

                Components.StatusLine {
                    kind: root.busy ? "loading" : root.messageKind
                    text: !root.capturing ? "" : root.busy ? "Press the keys together. Esc cancels." : root.message
                }
                Components.TextButton {
                    objectName: "splitSxhkdShortcut"
                    visible: !root.adding && (root.selected?.splitCount ?? 0) > 1
                    enabled: !root.dirty
                    text: root.dirty ? "Save edits before splitting"
                        : "Split into " + (root.selected?.splitCount ?? 0) + " shortcuts"
                    onClicked: worker.run("split", [root.config.path, root.config.revision, root.selectedLine])
                }
                SettingsUi.OptionRow {
                    title: root.actionChoice === root.appAction ? "App command" : "Command"
                    visible: root.actionChoice !== "" && !root.chosenPreset
                    Components.SettingField {
                        id: command
                        objectName: "sxhkdCommand"
                        width: parent.width
                        placeholder: "Command to run"
                        Accessible.name: "Command"
                    }
                }

                Flow {
                    width: parent.width
                    spacing: Services.Ui.spaceSm
                    SettingsUi.PrimaryButton {
                        objectName: "saveSxhkdShortcut"
                        text: root.adding ? "Add shortcut" : "Save shortcut"
                        enabled: root.canSave
                        onClicked: worker.run("save", [root.config.path, root.config.revision, root.selectedLine,
                            sectionName.text, hotkey.text, command.text, actionName.text])
                    }
                    Components.ConfirmButton {
                        id: removeShortcut
                        objectName: "removeSxhkdShortcut"
                        visible: !!root.selected
                        text: "Remove"
                        question: "Remove this shortcut?"
                        maxWidth: parent.width
                        keepMouseConfirmation: true
                        timeoutMs: 10000
                        onConfirmed: worker.run("remove", [root.config.path, root.config.revision, root.selectedLine])
                    }
                }
            }
        }

        SettingsUi.KeybindList {
            id: list
            objectName: "sxhkdShortcutList"
            page: root
            showKeyCaps: false
            y: root.editing && area.stacked ? editor.height + area.gap : 0
            width: area.listWidth
        }
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        visible: !!root.config
        title: "Configuration file"

        Components.StyledText {
            width: parent.width
            text: root.config?.path ?? ""
            font.pixelSize: Services.Ui.textSmall
            color: Services.Colors.surfaceVariantText
            wrapMode: Text.Wrap
        }

        Components.StatusLine {
            text: root.config?.running === false ? "No sxhkd daemon on this display. You can still edit the file." : ""
        }
    }
}
