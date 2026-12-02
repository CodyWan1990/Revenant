import QtQuick
import "../../../services" as Services
import "../../../components" as Components
import "../../../components/settings" as SettingsUi
import "../../../lib" as Lib

/// Settings → System → Services, written for people who have never heard of
/// systemd (scripts/system/services.py does the work):
///   Problems      a banner on top when one has failed
///   About         what services are, a search, the All · Running · Problems ·
///                 Made by you filter, and "+ Add a service", which opens a
///                 guided form in place: it checks the program exists as you
///                 type and shows what will run before anything is created
///   Your services / System services
///                 compact rows (ServiceRow) with plain statuses; click one
///                 for what it is, a "Start automatically" switch, Start /
///                 Stop / Restart and its log. Services the session needs
///                 ask before they're stopped or switched off. Temporary
///                 services apps start are hidden unless asked for.
/// Which row is open, the pending "are you sure?" and the shown log live
/// here: the rows are rebuilt each time the list refreshes (every 5 s).
SettingsUi.SettingsPage {
    id: root
    anchors.fill: parent
    horizontalPadding: 24

    property var userServices: []
    property var systemServices: []
    property string message: ""
    property bool messageIsError: false
    property string query: ""
    /// "all" | "running" | "problems" | "mine" (made on this page)
    property string filter: "all"
    readonly property bool onlyProblems: filter === "problems"
    property bool showTemporary: false
    /// Per list: are the core services (the session needs them) shown?
    property var showCore: ({ user: false, system: false })
    /// Which lists are open (the cards are rebuilt on every refresh).
    property var openLists: ({ user: true, system: false })
    property string expandedKey: ""
    property string logKey: ""
    property string logText: ""

    // New-service form.
    property bool formOpen: false
    property string formScope: "user"
    property bool customArgs: false
    property bool startNow: true
    property var program: ({})
    readonly property string programPath: program.which ?? ""
    property bool programChecked: false
    onFormScopeChanged: checkProgramAgain()

    function checkProgramAgain() {
        program = {};
        programChecked = false;
        probeDelay.restart();
    }

    /// Only your own actions make the page busy; the background refresh
    /// runs separately, so a click never lands on a disabled button.
    readonly property bool busy: worker.running
    /// Counts finished actions, so a refresh that started before one ended
    /// can't show the state from before it.
    property int actionsDone: 0
    property int refreshFrom: 0
    function refresh() {
        const from = actionsDone;
        if (lister.run("list")) refreshFrom = from;
    }
    readonly property var allServices: userServices.concat(systemServices)
    readonly property var failedServices: allServices.filter(s => s.state === "failed")
    function passesFilter(s, which) {
        return which === "running" ? s.running === true
            : which === "problems" ? s.state === "failed"
            : which === "mine" ? s.created === true
            : true;
    }
    function pickFilter(value) {
        filter = value;
        // A filter looks through both lists, so open them.
        if (value !== "all") openLists = { user: true, system: true };
    }

    function keyOf(scope, service) { return scope + ":" + service.unit; }
    function matches(s) {
        const q = query.trim().toLowerCase();
        return q === "" || s.name.toLowerCase().includes(q) || s.unit.toLowerCase().includes(q)
            || (s.about ?? "").toLowerCase().includes(q);
    }
    /// Failed first, then running, then the rest; each by name.
    function rank(s) { return s.state === "failed" ? 0 : s.running ? 1 : 2; }
    function byRank(a, b) { return rank(a) - rank(b) || a.name.localeCompare(b.name); }
    /// Core services stay tucked away unless shown, searched for, or failed.
    function isTucked(s) { return s.essential && s.state !== "failed" && query.trim() === ""; }
    function shown(list, scope, which = filter) {
        return list.filter(s => matches(s) && passesFilter(s, which)
                                && (scope !== "user" || showTemporary || !s.transient))
            .sort(byRank);
    }
    /// How many services a filter chip would show (both lists).
    function countFor(which) {
        return shown(userServices, "user", which).length + shown(systemServices, "system", which).length;
    }

    function run(operation, args = []) {
        if (worker.run(operation, args)) { message = ""; messageIsError = false; }
    }

    /// A row's button or switch. Services the session needs have already
    /// asked (ServiceRow's ConfirmButtons) before stop/disable gets here.
    function handle(scope, service, operation) {
        const key = keyOf(scope, service);
        const args = [scope, service.unit];
        switch (operation) {
        case "log":
            logKey = key;
            logText = "";
            run("log", args);
            return;
        case "hidelog":
            logKey = "";
            logText = "";
            return;
        default:
            run(operation, args);
        }
    }

    /// systemctl/pkexec wording → something a newcomer can act on.
    function friendlyError(text) {
        if (/not authori[sz]ed|authentication|cancel|dismissed|Access denied/i.test(text))
            return "Nothing changed: the password prompt was cancelled.";
        return "That didn't work: " + text;
    }

    Component.onCompleted: refresh()
    Timer { interval: 5000; repeat: true; running: root.pageShown; onTriggered: root.refresh() }

    Lib.JsonScript {
        id: lister
        script: "system/services.py"
        fallbackError: "Could not read the services."
        onFailed: message => { root.message = message; root.messageIsError = true; }
        onSucceeded: result => {
            if (root.refreshFrom !== root.actionsDone) return;  // older than the last action
            root.userServices = result.user ?? [];
            root.systemServices = result.system ?? [];
        }
    }

    Lib.JsonScript {
        id: worker
        script: "system/services.py"
        fallbackError: "Could not read or change the services."
        onFailed: message => { root.message = root.friendlyError(message); root.messageIsError = true; }
        onSucceeded: (result, operation) => {
            if (operation === "log") { root.logText = result.log ?? ""; return; }
            root.actionsDone++;
            root.userServices = result.user ?? [];
            root.systemServices = result.system ?? [];
            if (operation === "create") {
                programField.text = "";
                argsField.text = "";
                root.program = {};
                root.programChecked = false;
                root.formOpen = false;
            }
            if (operation !== "list") root.message = ({
                create: "Created. It's in the list below.", start: "Started.", stop: "Stopped.",
                restart: "Restarted.", remove: "Removed.",
                enable: "It will start automatically from now on.", disable: "It won't start automatically any more."
            })[operation] ?? "";
        }
    }

    // Checks the program name as it's typed (debounced).
    Lib.JsonScript {
        id: probe
        script: "system/services.py"
        property string requestedScope: ""
        property string requestedName: ""
        onSucceeded: result => {
            if (requestedScope !== root.formScope || requestedName !== programField.text.trim()) return;
            root.program = result;
            root.programChecked = true;
        }
    }
    Timer {
        id: probeDelay
        interval: 300
        onTriggered: {
            const name = programField.text.trim();
            if (name === "") { root.program = {}; root.programChecked = false; return; }
            if (probe.run("which", [name, root.formScope])) {
                probe.requestedScope = root.formScope;
                probe.requestedName = name;
            } else restart();
        }
    }

    // ─── Problems ───
    Rectangle {
        objectName: "problemsBanner"
        x: root.horizontalPadding
        width: root.rowWidth
        visible: root.failedServices.length > 0
        implicitHeight: problemRow.implicitHeight + Services.Ui.spaceMd * 2
        radius: Services.Ui.radiusMd
        color: Services.Ui.cardColor
        border.color: Services.Colors.red
        border.width: 1
        Row {
            id: problemRow
            x: Services.Ui.spaceLg
            y: Services.Ui.spaceMd
            width: parent.width - Services.Ui.spaceLg * 2
            spacing: Services.Ui.spaceMd
            Components.StatusLine {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width - problemButton.width - parent.spacing
                kind: "error"
                text: (root.failedServices.length === 1 ? "1 service has" : root.failedServices.length + " services have")
                    + " stopped with an error: " + root.failedServices.map(s => s.name).join(", ")
            }
            Components.TextButton {
                id: problemButton
                text: root.onlyProblems ? "Show all" : "Show problems"
                fontFamily: Services.Ui.uiFont
                onClicked: root.pickFilter(root.onlyProblems ? "all" : "problems")
            }
        }
    }

    // ─── About, search, filter, add ───
    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        title: "Background services"
        description: "Services are programs that run without a window: sound, Wi-Fi, file syncing, the login "
            + "screen. Your services run as you while you're logged in; system services run for the whole "
            + "computer and need your password to change. Click a service to see what it does."

        Row {
            width: parent.width
            spacing: Services.Ui.spaceMd
            visible: !root.formOpen
            Components.SettingField {
                width: parent.width - addButton.width - parent.spacing
                placeholder: "Search services, e.g. sound, wifi, bluetooth"
                onLiveEdited: value => root.query = value
            }
            Components.TextButton {
                id: addButton
                objectName: "addService"
                text: "+ Add a service"
                fontFamily: Services.Ui.uiFont
                onClicked: root.formOpen = true
            }
        }

        Components.SegmentedControl {
            objectName: "filterChips"
            visible: !root.formOpen
            labelWidth: 0
            width: Math.min(parent.width, Services.Ui.px(520))
            valueRole: "value"; textRole: "text"
            model: [
                { value: "all", text: "All " + root.countFor("all") },
                { value: "running", text: "Running " + root.countFor("running") },
                { value: "problems", text: "Problems " + root.countFor("problems") },
                { value: "mine", text: "Made by you " + root.countFor("mine") }
            ]
            currentValue: root.filter
            onSelected: value => root.pickFilter(value)
        }

        Components.StatusLine {
            text: root.message
            kind: root.messageIsError ? "error" : "ok"
        }

        // ─── Add a service: a step in place of the search ───
        Column {
            width: parent.width
            spacing: Services.Ui.rowSpacing
            visible: root.formOpen

            SettingsUi.SectionHeader {
                text: "Add a service"
                size: Services.Ui.textBodyLarge
            }
            Components.Prose {
                text: "Keeps a program running in the background, starts it automatically, and restarts it if it crashes."
            }

            Components.LabeledSettingRow {
                width: parent.width
                label: "Program"
                Components.SettingField {
                    id: programField
                    width: parent.width
                    placeholder: "The command you'd type in a terminal, e.g. syncthing"
                    onLiveEdited: root.checkProgramAgain()
                }
            }
            Components.StatusLine {
                x: Services.Ui.labelWidth
                width: parent.width - x
                visible: programField.text.trim() !== ""
                kind: !root.programChecked ? "loading" : root.programPath ? "ok" : "error"
                text: !root.programChecked ? "Checking…"
                    : root.programPath ? "Found " + root.programPath
                    : root.formScope === "system" ? "No trusted system executable found for \"" + programField.text.trim() + "\"."
                    : "There's no program called \"" + programField.text.trim() + "\". Check the spelling, or install it first."
            }

            Components.SegmentedControl {
                label: "Run it for"
                model: [{ value: "user", label: "Just me" }, { value: "system", label: "Everyone (as administrator)" }]
                valueRole: "value"; textRole: "label"
                currentValue: root.formScope
                onSelected: value => root.formScope = value
            }
            Components.StatusLine {
                kind: root.formScope === "user" ? "info" : "warn"
                text: root.formScope === "user"
                    ? "Runs as you, from when you log in until you log out. Right for most apps."
                    : "Runs as the administrator (root) from when the computer starts, even before anyone logs in. "
                      + "Only for programs that need it; creating it asks for your password."
            }

            Components.SettingsToggle {
                width: parent.width
                label: "Add options"
                description: "Extra things to pass to the program, as you'd type them after its name."
                checked: root.customArgs
                onToggled: value => root.customArgs = value
            }
            Components.LabeledSettingRow {
                width: parent.width
                visible: root.customArgs
                label: "Options"
                Components.SettingField {
                    id: argsField
                    width: parent.width
                    placeholder: "e.g. --no-browser"
                }
            }
            Components.SettingsToggle {
                width: parent.width
                label: "Start it now"
                description: "Otherwise it first starts " + (root.formScope === "user" ? "the next time you log in." : "the next time the computer starts.")
                checked: root.startNow
                onToggled: value => root.startNow = value
            }

            Components.Prose {
                visible: root.programPath !== ""
                color: Services.Colors.foreground
                text: "It will run " + root.programPath + (root.customArgs && argsField.text.trim() ? " " + argsField.text.trim() : "")
                    + (root.program.resolved ? " (resolved executable: " + root.program.resolved + ")" : "")
                    + " " + (root.formScope === "user" ? "whenever you log in" : "whenever the computer starts")
                    + (root.startNow ? ", starting now" : "") + "."
            }
            Row {
                spacing: Services.Ui.spaceSm
                SettingsUi.PrimaryButton {
                    text: "Create"
                    enabled: !root.busy && root.programPath !== ""
                    onClicked: root.run("create", [root.formScope, programField.text.trim(), root.startNow ? "1" : "0",
                        root.customArgs ? argsField.text : ""])
                }
                Components.TextButton {
                    text: "Cancel"
                    fontFamily: Services.Ui.uiFont
                    onClicked: root.formOpen = false
                }
            }
        }
    }

    // ─── The lists ───
    Repeater {
        model: [
            { scope: "user", title: "Your services", list: root.userServices },
            { scope: "system", title: "System services", list: root.systemServices }
        ]

        Components.Card {
            id: group
            required property var modelData
            readonly property var all: root.shown(modelData.list, modelData.scope)
            readonly property var core: all.filter(root.isTucked)
            readonly property var rows: root.showCore[modelData.scope] ? all : all.filter(s => !root.isTucked(s))
            readonly property int temporary: modelData.list.filter(s => s.transient).length
            x: root.horizontalPadding
            width: root.rowWidth
            title: modelData.title + "  ·  " + all.filter(s => s.running).length + " running"
                + (all.length > all.filter(s => s.running).length ? ", " + (all.length - all.filter(s => s.running).length) + " not running" : "")
            collapsible: true
            // A search opens both (a filter does via pickFilter), so matches are never hidden.
            expanded: root.openLists[modelData.scope] || root.query.trim() !== ""
            onToggled: value => {
                root.openLists = Object.assign({}, root.openLists, { [modelData.scope]: value });
                // The card's own click replaced the binding above; put it back.
                expanded = Qt.binding(() => root.openLists[modelData.scope] || root.query.trim() !== "");
            }

            Components.StatusLine {
                visible: group.rows.length === 0
                kind: "info"
                text: root.query || root.filter !== "all" ? "Nothing matches." : "Only core services here."
            }
            Column {
                width: parent.width
                spacing: 2
                Repeater {
                    model: group.rows
                    SettingsUi.ServiceRow {
                        required property var modelData
                        readonly property string key: root.keyOf(group.modelData.scope, modelData)
                        service: modelData
                        scope: group.modelData.scope
                        busy: root.busy
                        expanded: root.expandedKey === key
                        logText: root.logKey === key ? (root.logText || "Loading…") : ""
                        onToggleExpanded: root.expandedKey = expanded ? "" : key
                        onAction: operation => root.handle(group.modelData.scope, modelData, operation)
                    }
                }
            }
            Components.LinkButton {
                width: Math.min(parent.width, Services.Ui.proseWidth)
                visible: group.core.length > 0 && root.filter === "all"
                text: (root.showCore[group.modelData.scope] ? "Hide the " : "Show ") + group.core.length
                    + " core service" + (group.core.length === 1 ? "" : "s")
                    + (root.showCore[group.modelData.scope] ? "" : " your " + (group.modelData.scope === "user" ? "session" : "computer")
                       + " needs (sound, network, login…). Best left alone.")
                onClicked: root.showCore = Object.assign({}, root.showCore,
                    { [group.modelData.scope]: !root.showCore[group.modelData.scope] })
            }
            Components.LinkButton {
                visible: group.modelData.scope === "user" && group.temporary > 0 && root.filter === "all"
                text: (root.showTemporary ? "Hide" : "Show") + " " + group.temporary
                    + " temporary service" + (group.temporary === 1 ? "" : "s") + " started by apps"
                onClicked: root.showTemporary = !root.showTemporary
            }
        }
    }
}
