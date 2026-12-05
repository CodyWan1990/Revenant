import QtQuick
import Quickshell
import "../../../components" as Components
import "../../../components/settings" as SettingsUi
import "../../../lib" as Lib
import "../../../services" as Services

SettingsUi.SettingsPage {
    id: root
    anchors.fill: parent
    horizontalPadding: Services.Ui.spaceXl
    onPageShownChanged: if (pageShown) refresh()

    property string section: ""
    onSectionChanged: if (section === "personal") Qt.callLater(showPersonal)

    function showPersonal() {
        layoutNow();
        contentY = Math.max(0, Math.min(personal.y - verticalPadding, contentHeight - height));
        entryItem = personal;
    }

    property var hooks: []
    property string userDir: Services.Paths.configDir + "/hooks/theme.d"
    property string message: ""
    property var themeSetup: ({})

    Component.onCompleted: if (pageShown) refresh()

    function refresh() {
        hookList.run("list");
        setupStatus.run("status", [Services.Paths.configDir]);
    }

    Lib.JsonScript {
        id: setupStatus
        script: "theming/theme-templates.py"
        onSucceeded: result => root.themeSetup = result.templates
    }

    Connections {
        target: Services.Theme
        function onTemplateSetupFinished(id, result) {
            root.themeSetup = Object.assign({}, root.themeSetup, { [id]: result });
        }
    }

    function setEnabled(id, on) {
        const off = Services.Settings.themeHooksDisabled.filter(x => x !== id);
        if (!on) off.push(id);
        Services.Settings.themeHooksDisabled = off;   // a new array: var compares by reference
    }

    Lib.JsonScript {
        id: hookList
        script: "theming/theme-hooks.py"
        fallbackError: "Could not list the theme hooks."
        onFailed: message => root.message = message
        onSucceeded: result => {
            root.hooks = result.hooks;
            root.userDir = result.userDir;
            root.message = "";
        }
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        title: "App theme templates"
        description: "Connect Qt or GTK once to use the current palette and follow future theme changes."

        Repeater {
            model: [
                { id: "kitty", name: "Kitty Theme", description: "Add the current palette to kitty.conf. Turn off to remove it.",
                  setup: "include " + Services.Paths.configDir + "/integrations/kitty/revenant.conf" },
                { id: "qt", name: "Qt Theme", description: "Use the Revenant palette with Fusion in qt5ct and qt6ct.",
                  setup: Services.Paths.configDir + "/integrations/qt/palette.conf" },
                { id: "gtk", name: "GTK Theme", description: "Connect live GTK3 colours and the libadwaita palette.",
                  setup: Services.Paths.configDir + "/integrations/gtk/" },
                { id: "kde", name: "KDE Theme", description: "Select a generated scheme through Plasma’s scheme tool.",
                  setup: "" },
                { id: "i3", name: "i3 Theme", description: "Include the generated colours after your window rules. Reload i3 to use them.",
                  setup: "include " + (Services.Paths.configDir + "/integrations/i3/colors.config").replace(/ /g, "\\ ") },
                { id: "bspwm", name: "BSPWM Theme", description: "Use the current palette for window borders and preselection feedback in BSPWM.",
                  setup: "" }
            ]

            delegate: Column {
                id: template
                required property var modelData
                readonly property bool canSetUp: modelData.id === "qt" || modelData.id === "gtk"
                readonly property var status: root.themeSetup[modelData.id]
                width: parent.width
                spacing: Services.Ui.spaceXs

                Components.SettingsToggle {
                    id: templateToggle
                    objectName: modelData.id + "ThemeToggle"
                    width: parent.width
                    label: modelData.name
                    description: modelData.description
                    enabled: Services.Settings.ready && Services.Theme.templateSetupId !== modelData.id
                        && (modelData.id !== "kitty" || (!Services.Theme.templatesRunning && (checked || !Services.Theme.loading)))
                    checked: Services.Settings.themeTemplates.includes(modelData.id)
                    onToggled: value => {
                        if (modelData.id === "kitty") {
                            Services.Theme.setupTemplate(modelData.id, value);
                            return;
                        }
                        const ids = Services.Settings.themeTemplates;
                        Services.Settings.themeTemplates = value ? ids.concat(modelData.id)
                            : ids.filter(id => id !== modelData.id);
                    }
                }

                Components.LinkButton {
                    objectName: modelData.id + "ThemeSetup"
                    visible: template.canSetUp
                    enabled: Services.Settings.ready && !setupStatus.running
                        && !Services.Theme.templatesRunning && !Services.Theme.loading
                    text: Services.Theme.templateSetupId === modelData.id ? "Setting up…"
                        : template.status?.ready ? "Run setup again" : templateToggle.checked ? "Set up" : "Set up and enable"
                    onClicked: Services.Theme.setupTemplate(modelData.id)
                }

                Components.StatusLine {
                    width: parent.width
                    kind: template.status?.error ? "error" : "info"
                    text: template.status?.error ?? template.status?.message ?? ""
                }

                TextEdit {
                    width: parent.width
                    visible: templateToggle.checked && text !== ""
                    text: modelData.setup
                    textFormat: TextEdit.PlainText
                    color: Services.Colors.foreground
                    font.family: Services.Ui.monoFont
                    font.pixelSize: Services.Ui.textSmall
                    readOnly: true
                    selectByMouse: true
                    wrapMode: TextEdit.Wrap
                }

                Components.StatusLine {
                    readonly property var result: Services.Theme.templateResults[modelData.id]
                    width: parent.width
                    kind: result?.error ? "error" : "info"
                    text: templateToggle.checked ? result?.error ?? result?.message ?? "" : ""
                }
            }
        }

        Components.StatusLine {
            kind: "error"
            text: Services.Theme.templateError
        }

        Components.LinkButton {
            objectName: "applyThemeTemplates"
            text: Services.Theme.templatesRunning ? "Applying templates…" : "Apply current theme to templates"
            enabled: !Services.Theme.templatesRunning && !Services.Theme.loading
                && Services.Settings.themeTemplates.length > 0
            onClicked: Services.Theme.reapplyTemplates()
        }
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        title: "Window manager"

        Components.SettingsToggle {
            objectName: "i3SettingsToggle"
            width: parent.width
            label: "i3 Settings"
            description: "Show Keybinds and Windows & gaps in i3 sessions."
            checked: Services.Settings.i3SettingsEnabled
            enabled: Services.Settings.ready
            onToggled: value => Services.Settings.i3SettingsEnabled = value
        }

        Components.SettingsToggle {
            objectName: "bspwmSettingsToggle"
            width: parent.width
            label: "BSPWM Settings"
            description: "Show Workspaces and Windows & gaps in BSPWM sessions."
            checked: Services.Settings.bspwmSettingsEnabled
            enabled: Services.Settings.ready
            onToggled: value => Services.Settings.bspwmSettingsEnabled = value
        }
    }

    Components.Card {
        id: personal
        objectName: "personalPlugins"
        x: root.horizontalPadding
        width: root.rowWidth
        title: "Personal"
        description: "Your scripts run in order when the theme changes. Turning one off leaves the app’s current colours in place."

        Components.StatusLine {
            kind: root.message ? "error" : Services.Theme.lastError ? "warn" : "loading"
            text: root.message
                || (Services.Theme.lastError ? Services.Theme.lastError + ". See the shell log for the failing script." : "")
                || (hookList.running && root.hooks.length === 0 ? "Looking for scripts…" : "")
        }

        Components.Prose {
            visible: root.hooks.length === 0 && !hookList.running && !root.message
            text: "No personal scripts found."
        }

        Repeater {
            model: root.hooks

            delegate: SettingsUi.ThemeHookRow {
                required property var modelData
                objectName: "personalHook-" + modelData.id
                hook: modelData
                checked: !Services.Settings.themeHooksDisabled.includes(modelData.id)
                onToggled: on => root.setEnabled(modelData.id, on)
            }
        }

        Row {
            spacing: Services.Ui.spaceSm

            Components.TextButton {
                objectName: "reapplyPersonalHooks"
                text: "Re-apply current theme"
                fontFamily: Services.Ui.uiFont
                fontBold: true
                idleColor: Services.Colors.accent
                idleTextColor: Services.Colors.background
                idleBorderColor: Services.Colors.accent
                onClicked: Services.Theme.reapplyExternals()
            }

            Components.TextButton {
                text: "Look again"
                fontFamily: Services.Ui.uiFont
                enabled: !hookList.running
                onClicked: hookList.run("list")
            }
        }

        Components.Prose {
            text: "Add an executable script to your hooks folder. A number at the start of the filename sets the order. "
                + "Use ‘# theme-hook: Name’ followed by comment lines for the summary and details. "
                + "Turn off any script that duplicates a theme template you use."
        }

        Components.StyledText {
            width: Math.min(parent.width, Services.Ui.proseWidth)
            text: root.userDir
            color: Services.Colors.surfaceVariantText
            font.pixelSize: Services.Ui.textSmall
            wrapMode: Text.WrapAnywhere
        }

        Components.TextButton {
            text: "Open hooks folder"
            fontFamily: Services.Ui.uiFont
            onClicked: Quickshell.execDetached(["sh", "-c", "mkdir -p \"$1\" && exec xdg-open \"$1\"", "sh", root.userDir])
        }
    }
}
