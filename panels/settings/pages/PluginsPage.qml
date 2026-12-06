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
        target: Services.Wm
        function onBackendChanged() {
            if (root.pageShown) setupStatus.defer("status", [Services.Paths.configDir]);
        }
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

            Flow {
                id: themeGrid
                width: parent.width
                spacing: Services.Ui.spaceMd
                readonly property int cardWidth: width >= Services.Ui.px(630) ? Math.floor((width - spacing) / 2) : width
                Repeater {
                    model: [
                        { id: "kitty", name: "Kitty Theme", description: "Terminal colours", icon: "keyboard",
                          setup: "include " + Services.Paths.configDir + "/integrations/kitty/revenant.conf" },
                        { id: "qt", name: "Qt Theme", description: "Qt 5 and Qt 6 app colours", icon: "apps",
                          setup: Services.Paths.configDir + "/integrations/qt/palette.conf" },
                        { id: "gtk", name: "GTK Theme", description: "GTK3 and libadwaita colours", icon: "apps",
                          setup: Services.Paths.configDir + "/integrations/gtk/" },
                        { id: "kde", name: "KDE Theme", description: "KDE application colours", icon: "theme", setup: "" },
                        { id: "i3", name: "i3 Theme", description: "Window borders and titles", icon: "window",
                          setup: "include " + (Services.Paths.configDir + "/integrations/i3/colors.config").replace(/ /g, "\\ ") },
                        { id: "bspwm", name: "BSPWM Theme", description: "Window borders and split previews", icon: "window", setup: "" }
                    ]

                    delegate: SettingsUi.PluginCard {
                        id: template
                        required property var modelData
                        readonly property bool canSetUp: modelData.id === "qt" || modelData.id === "gtk"
                            || (modelData.id === "i3" && Services.Wm.backend === "i3")
                            || (modelData.id === "kitty" && template.checked)
                        readonly property var status: root.themeSetup[modelData.id]
                        readonly property var result: Services.Theme.templateResults[modelData.id]
                        property bool showDetails: false
                        readonly property bool settingUp: Services.Theme.templateSetupId === modelData.id
                        readonly property bool needsSetup: canSetUp && !status?.ready
                        readonly property string problem: checked
                            ? (result?.error ?? status?.error ?? "") : (status?.error ?? "")
                        readonly property string resultMessage: checked && !result?.error ? (result?.message ?? "") : ""
                        readonly property string setupMessage: status?.message ?? ""
                        readonly property bool hasDetails: modelData.setup !== "" || problem !== ""
                            || setupMessage !== "" || resultMessage !== ""
                        readonly property string cardSummary: {
                            if (settingUp) return "Connecting…";
                            if (problem) return "Needs attention";
                            if (!checked) return modelData.description;
                            if (modelData.id === "i3" && Services.Wm.backend !== "i3") return "Applies in i3";
                            if (modelData.id === "bspwm" && Services.Wm.backend !== "bspwm") return "Applies in BSPWM";
                            if (!canSetUp) return modelData.description;
                            if (!status) return "Checking connection…";
                            if (status.sessionAction === "login") return "Login setup needed";
                            if (status.sessionAction === "launch") return "App launch setting needed";
                            if (status.gtk4Connected && needsSetup) return "Libadwaita connected · GTK3 setup needed";
                            return status.ready ? "Connected" : "Setup needed";
                        }
                        objectName: modelData.id + "ThemeCard"
                        width: themeGrid.cardWidth
                        icon: modelData.icon
                        name: modelData.name
                        summary: cardSummary
                        toggleName: modelData.id + "ThemeToggle"
                        checked: Services.Settings.themeTemplates.includes(modelData.id)
                        toggleEnabled: Services.Settings.ready && !settingUp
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

                        Flow {
                            width: parent.width
                            spacing: Services.Ui.spaceMd
                            visible: template.needsSetup || template.hasDetails

                            Components.LinkButton {
                                objectName: modelData.id + "ThemeSetup"
                                visible: template.needsSetup
                                onVisibleChanged: Qt.callLater(root.refreshStops)
                                enabled: visible && Services.Settings.ready && !setupStatus.busy
                                    && !Services.Theme.templatesRunning && !Services.Theme.loading
                                text: template.settingUp ? "Connecting…"
                                    : modelData.id === "kitty" ? "Connect palette"
                                    : template.checked ? "Set up" : "Set up and enable"
                                onClicked: Services.Theme.setupTemplate(modelData.id)
                            }

                            Components.LinkButton {
                                objectName: modelData.id + "ThemeDetailsButton"
                                visible: template.hasDetails
                                onVisibleChanged: Qt.callLater(root.refreshStops)
                                text: template.showDetails ? "Hide details"
                                    : template.problem ? "View error"
                                    : template.status?.sessionAction === "login" ? "Login instructions"
                                    : template.status?.sessionAction === "launch" ? "Launch instructions"
                                    : "Details"
                                onClicked: template.showDetails = !template.showDetails
                            }
                        }

                        Column {
                            objectName: modelData.id + "ThemeDetails"
                            visible: template.showDetails && template.hasDetails
                            width: parent.width
                            spacing: Services.Ui.spaceSm

                            Components.StatusLine {
                                kind: "error"
                                text: template.problem
                            }

                            Components.Prose {
                                visible: text !== ""
                                text: template.setupMessage
                            }

                            Components.Prose {
                                visible: text !== ""
                                text: template.resultMessage !== template.setupMessage ? template.resultMessage : ""
                            }

                            TextEdit {
                                objectName: modelData.id + "ThemePath"
                                width: parent.width
                                visible: text !== ""
                                text: modelData.setup
                                textFormat: TextEdit.PlainText
                                color: Services.Colors.surfaceVariantText
                                font.family: Services.Ui.monoFont
                                font.pixelSize: Services.Ui.textSmall
                                readOnly: true
                                selectByMouse: true
                                wrapMode: TextEdit.WrapAnywhere
                            }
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
                text: Services.Theme.templatesRunning ? "Applying theme…" : "Apply to enabled integrations"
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
