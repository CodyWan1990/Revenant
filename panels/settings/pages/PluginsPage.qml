import QtQuick
import QtQuick.Layouts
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
        environment: ({ REVENANT_WM_BACKEND: Services.Wm.backend })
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

    Column {
        objectName: "bundledPlugins"
        x: root.horizontalPadding
        width: root.rowWidth
        spacing: Services.Ui.spaceMd

        SettingsUi.SectionHeader {
            text: "Bundled"
            showDivider: false
            size: Services.Ui.textHeading
        }

        Column {
            objectName: "windowManagerPlugins"
            width: parent.width
            spacing: Services.Ui.spaceSm

            SettingsUi.SectionHeader { text: "Window managers"; showDivider: false }

            GridLayout {
                width: parent.width
                columns: Math.max(1, Math.min(3, Math.floor((width + columnSpacing) / Services.Ui.px(315))))
                columnSpacing: Services.Ui.spaceMd
                rowSpacing: Services.Ui.spaceMd
                uniformCellWidths: true

                Repeater {
                    model: [
                        { id: "i3", name: "i3 Settings", summary: "Edit keybinds, window options and gaps in i3 sessions.", icon: "window" },
                        { id: "bspwm", name: "BSPWM Settings", summary: "Arrange workspaces and adjust windows and gaps in BSPWM sessions.", icon: "window" },
                        { id: "sxhkd", name: "sxhkd Settings", summary: "Edit, record and reload sxhkd shortcuts.", icon: "keyboard" }
                    ]

                    delegate: SettingsUi.PluginCard {
                        required property var modelData
                        readonly property string preference: modelData.id + "SettingsEnabled"
                        objectName: modelData.id + "SettingsCard"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        icon: modelData.icon
                        name: modelData.name
                        summary: modelData.summary
                        toggleName: modelData.id + "SettingsToggle"
                        checked: Services.Settings[preference]
                        toggleEnabled: Services.Settings.ready
                        onToggled: value => Services.Settings[preference] = value
                    }
                }
            }
        }

        Column {
            objectName: "themeIntegrationPlugins"
            width: parent.width
            spacing: Services.Ui.spaceSm

            SettingsUi.SectionHeader { text: "Theme integrations" }

            GridLayout {
                width: parent.width
                columns: width >= Services.Ui.px(630) ? 2 : 1
                columnSpacing: Services.Ui.spaceMd
                rowSpacing: Services.Ui.spaceMd
                uniformCellWidths: true
                Repeater {
                    model: [
                        { id: "kitty", name: "Kitty Theme", description: "Use the current palette in Kitty.", icon: "keyboard",
                          setup: "include " + Services.Paths.configDir + "/integrations/kitty/revenant.conf" },
                        { id: "qt", name: "Qt Theme", description: "Use the Revenant palette with Fusion in qt5ct and qt6ct.", icon: "apps",
                          setup: Services.Paths.configDir + "/integrations/qt/palette.conf" },
                        { id: "gtk", name: "GTK Theme", description: "Connect live GTK3 colours and the libadwaita palette.", icon: "apps",
                          setup: Services.Paths.configDir + "/integrations/gtk/" },
                        { id: "kde", name: "KDE Theme", description: "Set the KDE application colour scheme.", icon: "theme", setup: "" },
                        { id: "i3", name: "i3 Theme", description: "Colour i3 window borders and titles.", icon: "window",
                          setup: "include " + (Services.Paths.configDir + "/integrations/i3/colors.config").replace(/ /g, "\\ ") },
                        { id: "bspwm", name: "BSPWM Theme", description: "Colour BSPWM borders and split preselection.", icon: "window", setup: "" }
                    ]

                    delegate: SettingsUi.PluginCard {
                        id: template
                        required property var modelData
                        readonly property bool canSetUp: modelData.id === "qt" || modelData.id === "gtk"
                            || (modelData.id === "i3" && Services.Wm.backend === "i3")
                        readonly property var status: root.themeSetup[modelData.id]
                        readonly property var result: Services.Theme.templateResults[modelData.id]
                        objectName: modelData.id + "ThemeCard"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        icon: modelData.icon
                        name: modelData.name
                        summary: modelData.description
                        toggleName: modelData.id + "ThemeToggle"
                        checked: Services.Settings.themeTemplates.includes(modelData.id)
                        toggleEnabled: Services.Settings.ready && Services.Theme.templateSetupId !== modelData.id
                            && (modelData.id !== "kitty" || (!Services.Theme.templatesRunning && (checked || !Services.Theme.loading)))
                        onToggled: value => {
                            if (modelData.id === "kitty") {
                                Services.Theme.setupTemplate(modelData.id, value);
                                return;
                            }
                            const ids = Services.Settings.themeTemplates;
                            Services.Settings.themeTemplates = value ? ids.concat(modelData.id)
                                : ids.filter(id => id !== modelData.id);
                            if (value) Services.Theme.reapplyTemplates([modelData.id]);
                        }

                        Components.LinkButton {
                            objectName: modelData.id + "ThemeSetup"
                            visible: template.canSetUp
                            enabled: Services.Settings.ready && !setupStatus.running
                                && !Services.Theme.templatesRunning && !Services.Theme.loading
                            text: Services.Theme.templateSetupId === modelData.id ? "Setting up…"
                                : template.status?.ready ? "Run setup again" : template.checked ? "Set up" : "Set up and enable"
                            onClicked: Services.Theme.setupTemplate(modelData.id)
                        }

                        Components.StatusLine {
                            kind: template.status?.error ? "error" : "info"
                            text: template.status?.error ?? template.status?.message ?? ""
                        }

                        TextEdit {
                            width: parent.width
                            visible: template.checked && text !== ""
                            text: modelData.setup
                            textFormat: TextEdit.PlainText
                            color: Services.Colors.surfaceVariantText
                            font.family: Services.Ui.monoFont
                            font.pixelSize: Services.Ui.textSmall
                            readOnly: true
                            selectByMouse: true
                            wrapMode: TextEdit.Wrap
                        }

                        Components.StatusLine {
                            kind: template.result?.error ? "error" : "info"
                            text: template.checked ? template.result?.error ?? template.result?.message ?? "" : ""
                        }
                    }
                }
            }

            Components.StatusLine {
                kind: "error"
                text: Services.Theme.templateError
            }

            SettingsUi.PrimaryButton {
                objectName: "applyThemeTemplates"
                text: Services.Theme.templatesRunning ? "Applying templates…" : "Apply current theme to templates"
                enabled: !Services.Theme.templatesRunning && !Services.Theme.loading
                    && Services.Settings.themeTemplates.length > 0
                onClicked: Services.Theme.reapplyTemplates()
            }
        }
    }

    Column {
        id: personal
        objectName: "personalPlugins"
        x: root.horizontalPadding
        width: root.rowWidth
        spacing: Services.Ui.spaceMd

        SettingsUi.SectionHeader { text: "Personal"; size: Services.Ui.textHeading }

        Components.Prose {
            text: "Executable scripts from your hooks folder run when you apply a theme."
        }

        Flow {
            width: parent.width
            spacing: Services.Ui.spaceSm

            Components.TextButton {
                objectName: "reapplyPersonalHooks"
                text: "Re-apply current theme"
                fontFamily: Services.Ui.uiFont
                onClicked: Services.Theme.reapplyExternals()
            }

            Components.TextButton {
                text: "Refresh scripts"
                fontFamily: Services.Ui.uiFont
                enabled: !hookList.running
                onClicked: hookList.run("list")
            }

            Components.LinkButton {
                text: "Open hooks folder"
                onClicked: Quickshell.execDetached(["sh", "-c", "mkdir -p \"$1\" && exec xdg-open \"$1\"", "sh", root.userDir])
            }
        }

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
    }
}
