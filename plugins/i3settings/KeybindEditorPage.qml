import QtQuick
import "../../services" as Services
import "../../components" as Components
import "../../components/settings" as SettingsUi
import "../../lib" as Lib

/// Settings → Keybinds: search with "+ New shortcut ▾" beside it, the
/// sections as jump chips with Expand all / Collapse all, then the list of
/// every shortcut (KeybindList: a collapsible header per section, one
/// keyboard stop per header and per open row) with the editor (KeybindForm)
/// beside it. Sections start closed, so the list is an index; a chip opens
/// its section alone and scrolls to it (sectionState, KeybindSections). The
/// page is the only scroller: the list is full height and the editor stays in
/// view beside it. On a narrow window the editor sits above the list.
///   section    a section to open and jump to (SettingsWindow sets "Default Apps")
SettingsUi.SettingsPage {
    id: root
    anchors.fill: parent
    horizontalPadding: Services.Ui.spaceXl
    readonly property bool stackEditor: rowWidth < Services.Ui.px(690)

    property var bindings: []
    property var templates: []
    property var configSections: []
    property var revisions: ({})
    property string mod: "Mod4"
    // Names shared with scripts/i3/i3-key-editor.py: its section headings, and
    // the template line it reads as "Custom command". A template's `kind`
    // ("binding" | "action" | "role") says what it is; see the script's header.
    readonly property string defaultAppsSection: "Default Apps"
    readonly property string customAppsSection: "Custom Apps"
    readonly property int customTemplate: -1
    /// templateLine when no action is chosen yet (editor-only).
    readonly property int noTemplate: -2

    property int selectedLine: -1
    property string section: ""
    property string message: ""
    /// StatusLine kind of `message`, set where it is made.
    property string messageKind: "info"
    /// "+ New shortcut ▾" is showing its two choices.
    property bool newMenuOpen: false
    /// The edit a running "replace" makes, for the message and the selection
    /// after it; see replaceClash().
    property var replacing: null
    /// Search text: matches an action's name, its keys or its section.
    property string query: ""
    property bool adding: false
    property string addSection: ""
    property int templateLine: noTemplate
    property bool noRepeat: false
    property bool manualShortcut: false
    property string pickedApp: ""
    readonly property bool customAction: adding && templateLine === customTemplate
    readonly property bool actionChosen: templateLine !== noTemplate
    readonly property var availableActions: templates.filter(item => item.section === addSection)
    readonly property var template: availableActions.find(item => item.line === templateLine)
    readonly property bool editableExec: (adding ? template?.appCommand : selected?.appCommand) != null
    readonly property bool appForm: editableExec || (customAction && addSection === root.customAppsSection)
    readonly property var installedApps: Services.Apps.pickable
    readonly property var actionOptions: actionTitles(availableActions).concat(addSection === root.defaultAppsSection ? [] : ["Custom command"])
    readonly property bool busy: worker.running
    readonly property bool recordingShortcut: busy && worker.operation === "capture"
    readonly property var selected: bindings.find(binding => binding.line === selectedLine)
    readonly property var sectionDescriptions: ({
        [defaultAppsSection]: "Your browser, file manager, … (from Default apps)",
        [customAppsSection]: "Apps you've given a shortcut",
        "Shell panels": "Launcher and menus",
        "Windows": "Focus, move, and resize",
        "Scratchpad": "Hide and recall windows",
        "Workspaces": "Switch and move",
        "Monitors": "Switch and move across displays",
        "Audio": "Volume and mute",
        "Screenshots": "Capture the screen",
        "Session": "Reload, restart, and log out"
    })
    function matchesQuery(item) {
        const words = query.trim().toLowerCase().split(/\s+/).filter(word => word && word !== "+");
        const text = (item.action + " " + item.keys + " " + item.section).toLowerCase();
        return words.every(word => text.includes(word));
    }

    readonly property var rows: {
        const result = [];
        for (const name of configSections) {
            const entries = templates.filter(item => item.section === name && root.matchesQuery(item));
            if (!entries.length)
                continue;
            result.push({ heading: name, count: entries.length });
            for (const binding of entries)
                result.push({ binding: binding, section: name });
        }
        return result;
    }
    /// Sections with rows under the current search, for the jump chips.
    readonly property var shownSections: rows.filter(row => row.heading).map(row => row.heading)
    /// Which sections are open; the list and the chips read it.
    readonly property SettingsUi.KeybindSections sectionState: SettingsUi.KeybindSections {
        sections: root.shownSections
        query: root.query
        onToggled: Qt.callLater(root.refreshStops)
    }

    /// Scroll so a section's heading is at the top; false when it isn't
    /// listed (yet). Lays the list out first: a section may have just opened.
    function jumpTo(name) {
        const y = list.headingY(name);
        if (y < 0) return false;
        list.layoutNow();
        layoutNow();
        const top = area.parent.y + area.y + list.y + y - verticalPadding;
        contentY = Math.max(0, Math.min(top, contentHeight - height));
        return true;
    }
    /// A jump chip: open this section alone and scroll to it; clicking an open
    /// section's chip folds it again.
    function showSection(name) {
        if (!shownSections.includes(name)) return false;
        sectionState.only(name);
        return jumpTo(name);
    }
    /// A requested section is shown once, now or after the list loads.
    function jumpToRequested() {
        if (section !== "" && showSection(section)) section = "";
    }
    onSectionChanged: Qt.callLater(jumpToRequested)

    function say(text, kind) {
        message = text;
        messageKind = kind;
    }

    /// Move the keyboard cursor into the editor (only when the keyboard is
    /// in use): its Keys box, else its first stop.
    function focusEditor() {
        if (cursorIndex < 0) return;
        Qt.callLater(() => {
            refreshStops();
            const inForm = item => { for (let it = item; it; it = it.parent) if (it === form) return true; return false; };
            let at = nav.stops.findIndex(stop => stop.item === form.shortcutInput);
            if (at < 0) at = nav.stops.findIndex(stop => inForm(stop.item));
            if (at >= 0) setCursor(at);
        });
    }

    property var defaultHandlers: ({})
    property bool defaultHandlersReady: false

    function defaultApp(binding) {
        if (binding?.defaultRole === "terminal") {
            const terminal = Services.DefaultApps.terminalEntry;
            return terminal ? { name: terminal.name, id: terminal.id } : null;
        }
        return defaultHandlers[binding?.defaultRole]?.default ?? null;
    }

    Lib.JsonScript {
        id: defaultAppsQuery
        script: "system/default-apps.py"
        fallbackError: "Could not read the desktop default apps."
        onFailed: message => console.warn("Keybinds:", message)
        onSucceeded: result => {
            root.defaultHandlers = result.handlers;
            root.defaultHandlersReady = true;
            if (root.adding && root.template?.kind === "role" && form.actionCommand.text === "")
                root.fillDefaultCommand();
        }
    }

    function refreshDefaultApps() {
        const roles = templates.map(binding => binding.defaultRole)
            .filter((role, index, roles) => !!role && role !== "terminal" && roles.indexOf(role) === index);
        if (roles.length) defaultAppsQuery.run("", roles);
    }

    function fillDefaultCommand() {
        const app = defaultApp(template);
        if (app && /^[A-Za-z0-9_.+-]+$/.test(app.id))
            form.actionCommand.text = "gtk-launch " + app.id;
    }

    /// A chord compared the way i3 reads it: case and modifier order don't
    /// matter ("$mod+Shift+q" is "Shift+$mod+Q").
    function chordKey(chord) {
        const parts = String(chord ?? "").toLowerCase().split("+").map(part => part.trim()).filter(part => part);
        const key = parts.pop() ?? "";
        return parts.sort().concat([key]).join("+");
    }
    /// "$mod+Shift+q" as people read it: "Super + Shift + Q".
    function prettyChord(chord) {
        const names = { "$mod": "Super", "mod4": "Super", "mod1": "Alt", "return": "Enter", "ctrl": "Ctrl",
                        "control": "Ctrl", "shift": "Shift", "space": "Space", "escape": "Esc" };
        return String(chord ?? "").split("+").filter(part => part).map(part => names[part.toLowerCase()]
            ?? (part.length === 1 ? part.toUpperCase() : part)).join(" + ");
    }

    /// The other shortcut already using `chord`, if any.
    function clashFor(chord, exceptLine) {
        const wanted = chordKey(chord);
        if (!wanted) return null;
        return bindings.find(binding => !binding.disabled && binding.line !== exceptLine
            && chordKey(binding.chord) === wanted) ?? null;
    }

    function actionTitles(items) {
        return items.map(item => item.action)
            .filter((title, index, titles) => titles.indexOf(title) === index);
    }

    function chooseAction(title) {
        if (title === "Custom command") {
            chooseTemplate(root.customTemplate);
            return;
        }
        const choice = availableActions.find(item => item.action === title && item.disabled)
            ?? availableActions.find(item => item.action === title);
        chooseTemplate(choice?.line ?? -2);
    }

    function revealEditor() {
        if (stackEditor)
            Qt.callLater(() => {
                const position = form.mapToItem(contentItem, 0, 0);
                contentY = Math.min(position.y - verticalPadding, Math.max(0, contentHeight - height));
            });
        focusEditor();
    }

    function selectBinding(binding) {
        if (!binding || busy)
            return;
        if (binding.disabled) {
            beginAdd(binding);
            return;
        }
        adding = false;
        manualShortcut = false;
        selectedLine = binding.line;
        form.chordField.text = binding.chord;
        form.actionCommand.text = binding.appCommand ?? "";
        noRepeat = binding.noRepeat;
        message = "";
        revealEditor();
    }

    function beginAdd(binding: var) {
        newMenuOpen = false;
        addSection = binding?.section ?? selected?.section ?? configSections[0];
        adding = true;
        chooseTemplate(binding?.line ?? -2);
        form.actionName.text = "";
        message = "";
        revealEditor();
    }

    function beginAddApp() {
        beginAdd();
        addSection = root.customAppsSection;
        chooseTemplate(root.customTemplate);
        form.installedPicker.expand();
    }

    function commandForInput() {
        const command = form.actionCommand.text.trim();
        if (!appForm) return command;
        const input = command.toLowerCase();
        const matches = installedApps.filter(app => app.title.toLowerCase() === input || app.name.toLowerCase() === input);
        return matches.length === 1 ? "gtk-launch " + matches[0].id : command;
    }

    function pickApp(title) {
        const app = installedApps.find(item => item.title === title);
        if (!app) return;
        pickedApp = title;
        form.actionCommand.text = title;
        if (customAction) form.actionName.text = "Open " + app.name;
    }

    function chooseTemplate(line) {
        templateLine = line;
        manualShortcut = false;
        pickedApp = "";
        form.actionCommand.text = template?.appCommand ?? "";
        if (template?.kind === "role") fillDefaultCommand();
        noRepeat = template?.noRepeat ?? false;
        form.chordField.text = template?.disabled ? template.chord : "";
    }

    function run(operation, args = []) {
        if (worker.run(operation, args))
            say(operation === "capture" ? "Press the keys now, all together. Esc cancels." : "", "info");
    }

    /// The script's save or add arguments for what the form holds.
    function editArgs() {
        return adding
            ? [addSection, revisions[addSection], String(templateLine), form.chordField.text,
               form.actionName.text, commandForInput(), String(noRepeat)]
            : [selected.section, revisions[selected.section], String(selectedLine), form.chordField.text,
               String(noRepeat), commandForInput()];
    }

    /// "Replace the other one": take the keys off the shortcut that has them
    /// and save or add this one with them, as one change that i3 checks
    /// whole (the script's replace): if any of it fails, nothing is written.
    function replaceClash() {
        const clash = form.clash;
        // The other shortcut can lose these keys while Replace is armed (a
        // reload, an edit in the file): there is nothing left to take.
        if (!clash) {
            say("Those keys are free now — press " + (adding ? "Add shortcut" : "Save") + ".", "info");
            return;
        }
        if (!form.canSubmit) return;
        replacing = { other: clash.action, adding: adding, section: selected?.section ?? "",
                      action: selected?.action ?? "", chord: form.chordField.text };
        run("replace", [clash.section, revisions[clash.section], String(clash.line), adding ? "add" : "save"]
            .concat(editArgs()));
    }

    function findSameBinding(items, previous) {
        if (!previous) return undefined;
        return items.find(item => item.section === previous.section && item.action === previous.action
            && item.command === previous.command && item.chord === previous.chord
            && item.disabled === previous.disabled && item.noRepeat === previous.noRepeat);
    }

    Component.onCompleted: run("list")

    Lib.JsonScript {
        id: worker
        script: "i3/i3-key-editor.py"
        fallbackError: "Could not complete the keybind operation."
        onFailed: message => { root.replacing = null; root.say(message, "error"); }
        onSucceeded: (result, operation) => {
            if (operation === "capture") {
                if (result.chord) form.chordField.text = result.chord;
                root.say(result.chord ? "Got it." : "Stopped listening.", result.chord ? "ok" : "info");
            } else {
                const replaced = operation === "replace" ? root.replacing : null;
                root.replacing = null;
                const previous = root.selected;
                const previousTemplate = root.template;
                let keepDraft = false;
                root.bindings = result.bindings;
                root.templates = result.templates;
                root.configSections = result.sections;
                root.refreshDefaultApps();
                root.revisions = result.revisions;
                root.mod = result.mod;
                if (operation === "list") {
                    const matching = root.findSameBinding(root.bindings, previous);
                    root.selectedLine = matching?.line ?? -1;
                    keepDraft = !!matching;
                    if (root.adding && !root.configSections.includes(root.addSection)) {
                        root.adding = false;
                        keepDraft = false;
                        root.say("The shortcut section is no longer available.", "warn");
                    } else if (root.adding && previousTemplate) {
                        const matchingTemplate = root.findSameBinding(root.templates, previousTemplate);
                        if (matchingTemplate) {
                            root.templateLine = matchingTemplate.line;
                        } else {
                            root.chooseTemplate(root.noTemplate);
                            root.say("That action is no longer available.", "warn");
                        }
                    } else if (previous && !matching && !root.adding) {
                        root.say("That shortcut is no longer in the file.", "warn");
                    }
                }
                // The edited shortcut has new keys now, and its line may have
                // moved if the other one's lines were deleted above it.
                if (replaced && !replaced.adding)
                    root.selectedLine = root.bindings.find(binding => binding.section === replaced.section
                        && binding.action === replaced.action
                        && root.chordKey(binding.chord) === root.chordKey(replaced.chord))?.line ?? -1;
                const addedNew = operation === "add" || !!replaced?.adding;
                if (operation === "remove" || addedNew) {
                    const added = root.addSection;
                    root.adding = false;
                    root.selectedLine = -1;
                    root.say(addedNew ? "Shortcut added — try it." : "Shortcut removed.", "ok");
                    if (addedNew) {
                        root.sectionState.setOpen(added, true);
                        Qt.callLater(() => root.jumpTo(added));
                    }
                }
                if (!root.adding && !keepDraft) {
                    form.chordField.text = root.selected?.chord ?? "";
                    form.actionCommand.text = root.selected?.appCommand ?? "";
                    root.noRepeat = root.selected?.noRepeat ?? false;
                }
                if (operation === "save" || (replaced && !replaced.adding)) root.say("Saved — try it.", "ok");
                if (replaced) root.message = "\"" + replaced.other + "\" no longer has these keys. " + root.message;
                // The first list after SettingsWindow asked for a section.
                if (operation === "list") Qt.callLater(root.jumpToRequested);
            }
        }
    }

    // Shown when the running i3 config has no keys module yet.
    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        visible: worker.lastResult?.setup === true
        title: "One-time setup needed"
        description: (worker.lastResult?.error ?? "") + " Setting up adds a small file next to your "
            + "i3 config (in modules/) and one line to include it. i3 checks the result before anything is saved."
        Components.TextButton {
            text: "Set up"
            enabled: !worker.running
            onClicked: root.run("setup")
        }
    }

    Components.Card {
        id: filterCard
        x: root.horizontalPadding
        width: root.rowWidth
        title: "Keyboard shortcuts"
        description: "Press keys together to do things quickly, like Super + Enter to open a terminal. "
            + "Super is the Windows key on most keyboards. Pick a shortcut in the list to change it."

        Row {
            spacing: Services.Ui.spaceMd
            Components.StyledText {
                id: countLine
                text: root.bindings.length > 0 ? root.bindings.length + " shortcuts set up"
                    : root.busy ? "Reading your shortcuts…" : "No shortcuts found."
                color: Services.Colors.surfaceVariantText
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textSmall
            }
            Components.LinkButton {
                objectName: "reloadLink"
                anchors.verticalCenter: countLine.verticalCenter
                text: "Reload from the i3 config"
                enabled: !root.busy
                onClicked: root.run("list")
            }
        }

        Row {
            width: parent.width
            spacing: Services.Ui.spaceMd
            Components.SettingField {
                width: parent.width - newButton.width - parent.spacing
                placeholder: "Search — like \"browser\", \"volume\" or \"Super B\""
                enabled: root.bindings.length > 0
                onLiveEdited: value => root.query = value
            }
            SettingsUi.PrimaryButton {
                id: newButton
                objectName: "newShortcut"
                text: "+ New shortcut " + (root.newMenuOpen ? "\u25b4" : "\u25be")
                enabled: !root.busy && root.configSections.length > 0
                onClicked: root.newMenuOpen = !root.newMenuOpen
            }
        }
        // The ▾ menu, in place under the button.
        Flow {
            width: parent.width
            visible: root.newMenuOpen
            spacing: Services.Ui.spaceSm
            layoutDirection: Qt.RightToLeft
            Components.TextButton {
                objectName: "newAppShortcut"
                text: "Open an app"
                fontFamily: Services.Ui.uiFont
                enabled: !root.busy && root.configSections.includes(root.customAppsSection) && root.installedApps.length > 0
                onClicked: root.beginAddApp()
            }
            Components.TextButton {
                objectName: "newActionShortcut"
                text: "Do something (windows, volume, a command…)"
                fontFamily: Services.Ui.uiFont
                enabled: !root.busy
                onClicked: root.beginAdd()
            }
        }

        // Expand all / Collapse all, then the jump chips: one per section
        // with rows under the search, an open section's chip in the accent.
        Flow {
            width: parent.width
            spacing: Services.Ui.spaceXs
            visible: root.shownSections.length > 0
            Components.TextButton {
                objectName: "expandAll"
                text: root.sectionState.allOpen ? "Collapse all" : "Expand all"
                fontFamily: Services.Ui.uiFont
                fontSize: Services.Ui.textSmall
                fontBold: true
                buttonHeight: Services.Ui.px(26)
                horizontalPadding: Services.Ui.spaceSm
                onClicked: root.sectionState.setAll(!root.sectionState.allOpen)
            }
            Repeater {
                model: root.shownSections.length > 1 ? root.shownSections : []
                Components.TextButton {
                    required property string modelData
                    readonly property bool open: root.sectionState.openSections.includes(modelData)
                    text: modelData
                    fontFamily: Services.Ui.uiFont
                    fontSize: Services.Ui.textSmall
                    buttonHeight: Services.Ui.px(26)
                    horizontalPadding: Services.Ui.spaceSm
                    idleTextColor: open ? Services.Colors.accent : Services.Colors.foreground
                    idleBorderColor: open ? Services.Colors.accent : Services.Ui.subtleBorder
                    Accessible.name: (open ? "Hide " : "Show ") + modelData
                    // An open section's chip folds it again; a closed one opens it alone.
                    onClicked: open ? root.sectionState.setOpen(modelData, false) : root.showSection(modelData)
                }
            }
        }
    }

    // The editor first in the tree, so the keyboard cursor reaches it before
    // the long list; side by side it is drawn to the right and kept in view.
    Item {
        id: area
        x: root.horizontalPadding
        width: root.rowWidth
        readonly property int gap: Services.Ui.spaceLg
        readonly property int formWidth: root.stackEditor ? width : Math.min(Services.Ui.px(460), Math.round(width * 0.48))
        readonly property int listWidth: root.stackEditor ? width : width - formWidth - gap
        /// The editor's y beside the list: the top of the view, kept within the list.
        readonly property real stickyY: Math.max(0, Math.min(root.contentY - (area.parent.y + area.y) + Services.Ui.spaceMd,
            list.height - form.height))
        implicitHeight: root.stackEditor ? form.height + gap + list.height : Math.max(list.height, form.height)

        SettingsUi.KeybindForm {
            id: form
            page: root
            x: root.stackEditor ? 0 : area.listWidth + area.gap
            y: root.stackEditor ? 0 : area.stickyY
            width: area.formWidth
        }

        SettingsUi.KeybindList {
            id: list
            page: root
            y: root.stackEditor ? form.height + area.gap : 0
            width: area.listWidth
        }
    }
}
