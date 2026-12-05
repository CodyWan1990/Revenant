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
    readonly property var i3: Services.PluginCatalog.i3Settings
    readonly property var kitty: Services.PluginCatalog.kittyTheme
    readonly property var gtk: Services.PluginCatalog.gtkTheme
    readonly property var qt: Services.PluginCatalog.qtTheme
    readonly property var kde: Services.PluginCatalog.kdeTheme
    function cancelReviews() {
        i3.cancelReview();
        gtk.cancelReview();
    }
    onPageShownChanged: {
        if (pageShown) hookList.run("list");
        else cancelReviews();
    }
    Component.onDestruction: cancelReviews()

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

    Component.onCompleted: if (pageShown) hookList.run("list")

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
        title: "Bundled plugins"

        Components.SettingsToggle {
            objectName: "i3SettingsToggle"
            width: parent.width
            label: root.i3.name
            description: root.i3.description
            checked: Services.Settings.i3SettingsEnabled
            onToggled: value => root.i3.setEnabled(value)
        }

        Components.StatusLine {
            objectName: "i3SettingsStatus"
            width: parent.width
            kind: root.i3.status.startsWith("Blocked:") || Services.Settings.i3IntegrationSaveError
                || root.i3.integrationWriteOutcome?.kind === "error" ? "error" : "info"
            text: !root.i3.enabled && root.i3.integrationWriteOutcome?.kind === "error"
                ? root.i3.integrationWriteOutcome.message : root.i3.status
        }

        Components.LinkButton {
            id: i3Details
            objectName: "i3SettingsDetails"
            property bool expanded: false
            visible: recovery.text !== ""
            text: expanded ? "Hide details" : "Details"
            onClicked: expanded = !expanded
        }

        TextEdit {
            id: recovery
            objectName: "i3IntegrationRecovery"
            width: parent.width
            visible: i3Details.visible && i3Details.expanded
            text: root.i3.integrationWriteOutcome?.recovery ?? ""
            textFormat: TextEdit.PlainText
            color: Services.Colors.foreground
            font.family: Services.Ui.monoFont
            font.pixelSize: Services.Ui.textSmall
            readOnly: true
            selectByMouse: true
            wrapMode: TextEdit.Wrap
        }

        SettingsUi.PrimaryButton {
            objectName: "i3SettingsReview"
            visible: root.i3.canReview && root.i3.needsReview && !root.i3.reviewPlan
            enabled: !root.i3.integrationWorker.running
            text: "Review i3 approval"
            onClicked: root.i3.requestReview()
        }

        Components.StatusLine {
            width: parent.width
            visible: !!root.i3.reviewPlan
            kind: "info"
            text: root.i3.reviewPlan ? "Loaded main: " + root.i3.reviewPlan.loaded
                + "\nResolved main: " + root.i3.reviewPlan.config
                + "\nResolved settings: " + root.i3.reviewPlan.root
                + "\nManaged colours: " + root.i3.reviewPlan.colors
                + "\nConfirmation does not edit the main config or reload i3 now. Future changed theme palettes will update the managed colours and reload the entire i3 config." : ""
        }

        Row {
            visible: !!root.i3.reviewPlan
            spacing: Services.Ui.spaceMd

            SettingsUi.PrimaryButton {
                objectName: "i3SettingsConfirm"
                text: "Confirm"
                onClicked: root.i3.confirmReview()
            }

            SettingsUi.PrimaryButton {
                objectName: "i3SettingsCancel"
                text: "Cancel"
                onClicked: root.i3.cancelReview()
            }
        }

        Components.SettingsToggle {
            objectName: "kittyThemeToggle"
            width: parent.width
            label: root.kitty.name
            description: root.kitty.description
            checked: root.kitty.checked
            onToggled: value => root.kitty.setEnabled(value)
        }

        Components.StatusLine {
            objectName: "kittyThemeStatus"
            width: parent.width
            kind: root.kitty.status.startsWith("Blocked:") || Services.Settings.kittyThemeSaveError ? "error" : "info"
            text: root.kitty.status
        }

        Components.LinkButton {
            id: kittySetup
            objectName: "kittyThemeSetup"
            property bool expanded: false
            text: expanded ? "Hide Kitty setup" : "Kitty setup"
            onClicked: expanded = !expanded
        }

        Column {
            width: parent.width
            spacing: Services.Ui.spaceXs
            visible: kittySetup.expanded

            Components.Prose { text: root.kitty.setup }

            TextEdit {
                objectName: "kittyThemeInclude"
                width: parent.width
                text: root.kitty.includeLine
                textFormat: TextEdit.PlainText
                color: Services.Colors.foreground
                font.family: Services.Ui.monoFont
                font.pixelSize: Services.Ui.textSmall
                readOnly: true
                selectByMouse: true
                wrapMode: TextEdit.Wrap
            }
        }

        Components.LinkButton {
            id: kittyDetails
            property bool expanded: false
            visible: kittyRecovery.text !== ""
            text: expanded ? "Hide details" : "Details"
            onClicked: expanded = !expanded
        }

        TextEdit {
            id: kittyRecovery
            objectName: "kittyThemeRecovery"
            width: parent.width
            visible: kittyDetails.visible && kittyDetails.expanded
            text: root.kitty.outcome?.recovery ? "Recovery: " + root.kitty.outcome.recovery : ""
            textFormat: TextEdit.PlainText
            color: Services.Colors.foreground
            font.family: Services.Ui.monoFont
            font.pixelSize: Services.Ui.textSmall
            readOnly: true
            selectByMouse: true
            wrapMode: TextEdit.Wrap
        }

        Components.SettingsToggle {
            objectName: "gtkThemeToggle"
            width: parent.width
            label: root.gtk.name
            description: root.gtk.description
            checked: root.gtk.policy?.enabled === true
            visible: checked
            onToggled: value => { if (!value) root.gtk.disable(); }
        }

        SettingsUi.PrimaryButton {
            objectName: "gtkThemeReview"
            visible: root.gtk.policy?.enabled !== true && !root.gtk.reviewPlan
            enabled: Services.Settings.ready && !root.gtk.busy
            text: "Review GTK Theme setup"
            onClicked: root.gtk.requestReview()
        }

        Components.StatusLine {
            objectName: "gtkThemeStatus"
            width: parent.width
            kind: root.gtk.status.includes("Blocked:") || Services.Settings.gtkThemeSaveError ? "error" : "info"
            text: root.gtk.status
        }

        Components.Prose {
            visible: !!root.gtk.reviewPlan
            text: "Enable GTK Theme saves permission for the Settings root and xsettingsd provider shown below. Nothing is recoloured or signalled now. Later theme applies write the inactive GTK3 slot and libadwaita palette, edit only Net/ThemeName in that provider’s config, and send SIGHUP to that xsettingsd to reload and verify the selection. Stop any other GTK writers first. Turning the plugin off leaves the files and selection in place."
        }

        TextEdit {
            objectName: "gtkThemePlan"
            width: parent.width
            visible: text !== ""
            text: {
                const plan = root.gtk.reviewPlan;
                if (!plan) return "";
                return "Display " + plan.display + " · xsettingsd PID " + plan.pid + " · owner " + plan.owner
                    + "\nProvider config: " + plan.config + "\nCurrent selection: " + plan.active
                    + "\nResolved Settings: " + plan.root + "\nManaged assets:\n" + plan.outputs.join("\n")
                    + "\nGTK3 base:\n" + plan.base.join("\n") + "\nYour GTK3 links:\n" + plan.bridges.join("\n")
                    + "\nOptional: add this import before other rules in " + plan.css4 + " and reopen compatible libadwaita apps:\n"
                    + plan.importLine + "\nExisting overrides and sandbox visibility can prevent recolouring. Plain GTK4 is not covered.";
            }
            textFormat: TextEdit.PlainText
            color: Services.Colors.foreground
            font.family: Services.Ui.monoFont
            font.pixelSize: Services.Ui.textSmall
            readOnly: true
            selectByMouse: true
            wrapMode: TextEdit.Wrap
        }

        Row {
            visible: !!root.gtk.reviewPlan
            spacing: Services.Ui.spaceMd

            SettingsUi.PrimaryButton {
                objectName: "gtkThemeEnable"
                text: "Enable GTK Theme"
                onClicked: root.gtk.enableReviewed()
            }

            SettingsUi.PrimaryButton {
                objectName: "gtkThemeCancel"
                text: "Cancel"
                onClicked: root.gtk.cancelReview()
            }
        }

        Components.LinkButton {
            id: gtkDetails
            property bool expanded: false
            visible: gtkRecovery.text !== ""
            text: expanded ? "Hide details" : "Details"
            onClicked: expanded = !expanded
        }

        TextEdit {
            id: gtkRecovery
            objectName: "gtkThemeRecovery"
            width: parent.width
            visible: gtkDetails.visible && gtkDetails.expanded
            text: root.gtk.recovery.length ? "Recovery files:\n" + root.gtk.recovery.join("\n") : ""
            textFormat: TextEdit.PlainText
            color: Services.Colors.foreground
            font.family: Services.Ui.monoFont
            font.pixelSize: Services.Ui.textSmall
            readOnly: true
            selectByMouse: true
            wrapMode: TextEdit.Wrap
        }

        Components.SettingsToggle {
            objectName: "kdeThemeToggle"
            width: parent.width
            label: root.kde.name
            description: root.kde.description
            checked: root.kde.enabled
            enabled: Services.Settings.ready
            onToggled: value => root.kde.setEnabled(value)
        }

        Components.StatusLine {
            objectName: "kdeThemeStatus"
            width: parent.width
            kind: root.kde.status.startsWith("Blocked:") ? "error" : "info"
            text: root.kde.status
        }

        Components.SettingsToggle {
            objectName: "qtThemeToggle"
            width: parent.width
            label: root.qt.name
            description: root.qt.description
            checked: root.qt.enabled
            enabled: Services.Settings.ready
            onToggled: value => root.qt.setEnabled(value)
        }

        Components.StatusLine {
            width: parent.width
            kind: root.qt.status.startsWith("Blocked:") || Services.Settings.qtThemeSaveError ? "error" : "info"
            text: root.qt.status
        }

        Components.LinkButton {
            id: qtDetails
            objectName: "qtThemeDetails"
            property bool expanded: false
            visible: qtRecovery.text !== ""
            text: expanded ? "Hide details" : "Details"
            onClicked: expanded = !expanded
        }

        TextEdit {
            id: qtRecovery
            objectName: "qtThemeRecovery"
            width: parent.width
            visible: qtDetails.visible && qtDetails.expanded
            text: root.qt.recovery.length ? "Retained Qt palette:\n" + root.qt.recovery.join("\n") : ""
            textFormat: TextEdit.PlainText
            color: Services.Colors.foreground
            font.family: Services.Ui.monoFont
            font.pixelSize: Services.Ui.textSmall
            readOnly: true
            selectByMouse: true
            wrapMode: TextEdit.Wrap
        }

        TextEdit {
            width: parent.width
            text: "Apply a theme to create the palette if needed. In qt5ct or qt6ct, choose Fusion and select this custom palette:\n"
                + Services.Paths.configDir + "/integrations/qt/palette.conf"
            textFormat: TextEdit.PlainText
            color: Services.Colors.foreground
            font.family: Services.Ui.monoFont
            font.pixelSize: Services.Ui.textSmall
            readOnly: true
            selectByMouse: true
            wrapMode: TextEdit.Wrap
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
                + "Turn off any script that duplicates a bundled plugin you use."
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
