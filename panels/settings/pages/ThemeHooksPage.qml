import QtQuick
import Quickshell
import "../../../components" as Components
import "../../../components/settings" as SettingsUi
import "../../../lib" as Lib
import "../../../services" as Services

/// Appearance ▸ Theme hooks: everything a theme switch recolours outside the
/// shell, one switch each. The list (order, labels, summaries, which of yours
/// replace a built-in) comes from scripts/theming/theme-hooks.py; the on/off
/// state is Settings.themeHooksDisabled, which that script also reads.
SettingsUi.SettingsPage {
    id: root
    anchors.fill: parent
    horizontalPadding: 24

    property var hooks: []
    property string userDir: Services.Paths.configDir + "/hooks/theme.d"
    property string message: ""

    onPageShownChanged: if (pageShown) hookList.run("list")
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
        x: root.horizontalPadding; width: root.rowWidth
        title: "Where the theme goes"
        description: "When you switch theme, each of these recolours one app outside the shell, top to bottom. "
            + "Switch one off to leave that app's colours as they are."

        Row {
            spacing: Services.Ui.spaceSm
            Components.TextButton {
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

        Components.StatusLine {
            kind: root.message ? "error" : Services.Theme.lastError ? "warn" : "loading"
            text: root.message
                || (Services.Theme.lastError ? Services.Theme.lastError + ": a hook failed on the last theme switch (the shell's log says which)." : "")
                || (hookList.running && root.hooks.length === 0 ? "Looking for hooks…" : "")
        }

        Repeater {
            model: root.hooks

            delegate: SettingsUi.ThemeHookRow {
                required property var modelData
                hook: modelData
                checked: !Services.Settings.themeHooksDisabled.includes(modelData.id)
                onToggled: on => root.setEnabled(modelData.id, on)
            }
        }
    }

    Components.Card {
        x: root.horizontalPadding; width: root.rowWidth
        title: "For script authors"
        description: "Add a hook of your own: any executable script in your hooks folder runs on every theme switch."
        collapsible: true
        expanded: Services.SettingsTabs.recall("theme_hooks", "authors", false)
        onToggled: open => Services.SettingsTabs.remember("theme_hooks", "authors", open)

        Components.Prose {
            text: "It gets the theme name and colours as arguments (NAME BG FG COMMENT SELECTION RED GREEN YELLOW "
                + "BLUE MAUVE CYAN, hex without #) and as THEME_BG, THEME_FG, … variables, including THEME_ORANGE, "
                + "THEME_TEAL, THEME_MAROON and THEME_LAVENDER."
        }
        Components.Prose {
            text: "A line \"# theme-hook: Name\" near the top names it here. The comment line under it is the "
                + "one-line summary; further comment lines go under Details."
        }
        Components.Prose {
            text: "Give it a built-in's name (say kitty) to replace that one. A number at the front (25-foo) sets the order."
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
