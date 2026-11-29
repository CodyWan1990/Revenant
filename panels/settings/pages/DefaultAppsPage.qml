import QtQuick
import "../../../services" as Services
import "../../../components" as Components
import "../../../components/settings" as SettingsUi
import "../../../lib" as Lib

/// Desktop file associations and the terminal the shell uses.
SettingsUi.SettingsPage {
    id: root
    anchors.fill: parent
    horizontalPadding: 24
    signal keybindsRequested()

    property var handlers: ({})
    property string updateMessage: ""
    property bool loaded: false
    /// Shared with the Keybinds page's "Open …" actions (DefaultApps.mimeGroups).
    readonly property var groups: Services.DefaultApps.mimeGroups

    readonly property var mimeTypes: groups.reduce((types, group) =>
        types.concat(group.rows.reduce((result, row) => result.concat(row.types), [])), [])

    function choicesFor(types) {
        const candidates = {};
        for (const type of types) {
            for (const app of handlers[type]?.apps ?? []) {
                if (!candidates[app.id])
                    candidates[app.id] = { id: app.id, name: app.name, types: [] };
                candidates[app.id].types.push(type);
            }
        }
        const choices = Object.values(candidates);
        return choices.map(app => ({
            id: app.id,
            label: choices.filter(other => other.name === app.name).length > 1
                ? app.name + " (" + app.id + ")" : app.name,
            types: app.types
        })).sort((a, b) => a.label.localeCompare(b.label));
    }

    function currentFor(types, choices) {
        const defaults = types.map(type => handlers[type]?.default ?? null);
        const first = defaults.find(app => app !== null);
        if (!first)
            return loaded ? (choices.length ? "Not chosen" : "None installed") : "Checking…";
        if (defaults.some(app => app && app.id !== first.id))
            return "Mixed defaults";
        return choices.find(app => app.id === first.id)?.label ?? first.name;
    }

    /// A warn line when the app that opens a row's files isn't that kind of
    /// app by its desktop Categories (row.categories), e.g. Xarchiver
    /// claiming word-processor files. "" when it fits, or when the app or
    /// the row names no categories (nothing to judge by).
    function fitWarning(row) {
        if (!loaded || !(row.categories?.length)) return "";
        const fits = app => (app.categories ?? []).some(category => row.categories.includes(category));
        const misfit = row.types.map(type => handlers[type]?.default)
            .find(app => app && (app.categories ?? []).length > 0 && !fits(app));
        if (!misfit) return "";
        const kind = /^[A-Z][a-z]/.test(row.label) ? row.label.charAt(0).toLowerCase() + row.label.slice(1) : row.label;
        const better = [...new Set(row.types.reduce((apps, type) => apps.concat(handlers[type]?.apps ?? []), [])
            .filter(fits).map(app => app.name))];
        if (better.length === 0)
            return "No " + kind + " installed — " + misfit.name + " opens these.";
        return misfit.name + " opens these, but it isn't " + (/^[aeiou]/i.test(kind) ? "an " : "a ") + kind
            + ". Pick " + better.join(" or ") + " instead.";
    }

    function updateAssociations(app: var) {
        const args = app ? ["--set", app.id, JSON.stringify(app.types)] : [];
        if (associationProc.run("", args.concat(mimeTypes)))
            updateMessage = "";
    }

    Component.onCompleted: updateAssociations()

    Lib.JsonScript {
        id: associationProc
        script: "system/default-apps.py"
        fallbackError: "Could not read or update desktop defaults."
        onFailed: message => root.updateMessage = message
        onSucceeded: result => {
            root.handlers = result.handlers;
            root.loaded = true;
            root.updateMessage = result.errors.join(" ");
        }
    }

    /// The icon name of a desktop id ("brave-origin.desktop"), or "". Looked
    /// up in Apps.all, not DesktopEntries.byId, so a binding re-runs when the
    /// entries finish loading.
    function iconOf(desktopId) {
        if (!desktopId) return "";
        const id = String(desktopId).replace(/\.desktop$/, "");
        return Services.Apps.all.find(entry => entry.id === id)?.icon ?? "";
    }
    /// The icon of the app that opens a row's files now, or "" (none, or
    /// mixed defaults).
    function rowIcon(types) {
        const ids = [...new Set(types.map(type => handlers[type]?.default?.id).filter(id => !!id))];
        return ids.length === 1 ? iconOf(ids[0]) : "";
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        title: "Default apps"
        description: "Which app opens each kind of link or file — what starts when you click a web link, "
            + "or double-click a photo or a PDF. Picking an app for a row changes only the kinds of file "
            + "that row covers; anything else it can open keeps its own app."

        Components.StatusLine {
            kind: "error"
            text: root.updateMessage
        }

        Row {
            spacing: Services.Ui.spaceLg
            Components.TextButton {
                id: checkAgain
                text: associationProc.running ? "Checking…" : "Check again"
                fontFamily: Services.Ui.uiFont
                enabled: !associationProc.running
                onClicked: root.updateAssociations()
            }
            Components.LinkButton {
                anchors.verticalCenter: checkAgain.verticalCenter
                visible: Services.Wm.has("i3Config")
                text: "Keyboard shortcuts for these apps"
                onClicked: root.keybindsRequested()
            }
        }

        Repeater {
            model: root.groups

            delegate: Column {
                id: group
                required property var modelData
                width: parent.width
                spacing: Services.Ui.spaceXs

                SettingsUi.SectionHeader {
                    text: group.modelData.title
                    size: Services.Ui.textBodyLarge
                }

                Repeater {
                    model: group.modelData.rows

                    delegate: Column {
                        id: appRow
                        required property var modelData
                        readonly property var choices: root.choicesFor(modelData.types)
                        width: group.width
                        spacing: Services.Ui.spaceXs

                        SettingsUi.DefaultAppRow {
                            id: pick
                            label: appRow.modelData.label
                            icon: root.rowIcon(appRow.modelData.types)
                            model: appRow.choices.map(app => app.label)
                            currentValue: root.currentFor(appRow.modelData.types, appRow.choices)
                            enabled: root.loaded && appRow.choices.length > 0 && !associationProc.running
                            onSelected: name => root.updateAssociations(appRow.choices.find(app => app.label === name))
                        }
                        Components.StatusLine {
                            x: pick.fieldX
                            width: parent.width - x
                            kind: "warn"
                            text: root.fitWarning(appRow.modelData)
                        }
                    }
                }
            }
        }

        Column {
            width: parent.width
            spacing: Services.Ui.spaceXs

            SettingsUi.SectionHeader {
                text: "Other"
                size: Services.Ui.textBodyLarge
            }
            // Detected from installed desktop entries rather than typed: the entry
            // carries its own parsed argv, so nothing here has to guess how to launch it.
            SettingsUi.DefaultAppRow {
                id: terminalRow
                label: "Terminal"
                icon: Services.DefaultApps.effectiveTerminal?.icon ?? ""
                model: Services.DefaultApps.terminalNames
                currentValue: Services.DefaultApps.terminalName
                onSelected: v => Services.DefaultApps.setTerminalByName(v)
            }
            Components.Prose {
                x: terminalRow.fieldX
                width: Math.min(parent.width - x, Services.Ui.proseWidth)
                text: "The text-command window the shell opens for things like installing updates. "
                    + "(The shortcut that opens a terminal is set under Window manager → Keybinds.)"
            }
        }
    }
}
