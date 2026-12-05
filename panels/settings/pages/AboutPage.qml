import QtQuick
import Quickshell
import Quickshell.Io
import "../../../services" as Services
import "../../../components" as Components
import "../../../components/settings" as SettingsUi
import "../../../lib" as Lib

/// About: what this shell is, which version, where its files are and where
/// its pieces come from.
SettingsUi.SettingsPage {
    id: root
    anchors.fill: parent
    horizontalPadding: 24

    readonly property string displayName: Services.Paths.shellName.charAt(0).toUpperCase()
        + Services.Paths.shellName.slice(1)
    /// From `git describe` (only when the shell's own files are tracked there,
    /// so an install inside some other repo doesn't borrow its revision),
    /// `qs --version` and /etc/os-release; "" where unknown.
    property var facts: ({ checked: false, revision: "", quickshell: "", os: "" })
    /// The last copy's problem, "" when it worked.
    property string copyError: ""

    readonly property var barStyleNames: ({ polybar: "Classic", pills: "Pills", segments: "Segments", flat: "Flat" })
    readonly property var iconSetNames: ({ nerd: "Nerd Font", material: "Material", emoji: "Emoji" })
    readonly property string wmText: Services.Wm.backend === "none" ? "None detected" : Services.Wm.backend
    readonly property string themeText: Services.Theme.names[Services.Theme.currentSlug]
        ?? (Services.Theme.currentSlug || "None")
    readonly property string versionText: !facts.checked ? "Checking…"
        : facts.revision !== "" ? facts.revision : "Unknown (not a git checkout)"

    /// Parses the facts script's `key=value` lines.
    function parseFacts(text) {
        const out = { checked: true, revision: "", quickshell: "", os: "" };
        for (const line of text.split("\n")) {
            const eq = line.indexOf("=");
            if (eq > 0 && line.slice(0, eq) in out)
                out[line.slice(0, eq)] = line.slice(eq + 1).trim();
        }
        return out;
    }
    /// Plain text for a bug report.
    function systemInfo() {
        const screens = Quickshell.screens.map(s => s.name + " " + s.width + "×" + s.height).join(", ");
        return [
            root.displayName + " " + (facts.revision || "(version unknown)"),
            "Quickshell: " + (facts.quickshell || "unknown"),
            "System: " + (facts.os || "unknown"),
            "Window manager: " + root.wmText,
            "Session: " + (Quickshell.env("XDG_CURRENT_DESKTOP") || "unknown")
                + " (" + (Quickshell.env("XDG_SESSION_TYPE") || "unknown") + ")",
            "Screens: " + (screens || "none"),
            "Theme: " + root.themeText + (Services.Theme.currentSlug ? " (" + Services.Theme.currentSlug + ")" : ""),
            "Bar style: " + (root.barStyleNames[Services.Settings.barWidgetStyle] ?? Services.Settings.barWidgetStyle),
            "Icon set: " + (root.iconSetNames[Services.Settings.iconSet] ?? Services.Settings.iconSet),
            "Fonts: " + Services.Ui.uiFont + " / " + Services.Ui.monoFont,
            "Installed in: " + Services.Paths.base,
            "Settings: " + Services.Paths.configDir
        ].join("\n");
    }
    /// "~/…" for paths in the home folder: shorter to read (Copy and Open
    /// still use the full path).
    function tildePath(path) {
        const home = Services.Paths.home;
        return path === home || path.startsWith(home + "/") ? "~" + path.slice(home.length) : path;
    }
    function copy(text) {
        copyError = "";
        copyProc.run(["sh", "-c",
            'command -v xclip >/dev/null || exit 127; printf %s "$1" | xclip -selection clipboard', "sh", text]);
    }

    Process {
        running: true
        command: ["sh", "-c",
            'cd -- "$1" 2>/dev/null && git ls-files --error-unmatch shell.qml >/dev/null 2>&1 '
            + '&& printf "revision=%s\\n" "$(git describe --tags --always --dirty 2>/dev/null)"; '
            + 'printf "quickshell=%s\\n" "$(qs --version 2>/dev/null | sed -nE "1s/^[Qq]uickshell v?([0-9][0-9.]*).*/\\1/p")"; '
            + 'printf "os=%s\\n" "$(. /etc/os-release 2>/dev/null; printf %s "$PRETTY_NAME")"',
            "sh", Services.Paths.base]
        stdout: StdioCollector { onStreamFinished: root.facts = root.parseFacts(this.text) }
    }
    Lib.QueuedProcess {
        id: copyProc
        onFinished: code => root.copyError = code === 127 ? "Copying needs xclip, which isn't installed."
            : code !== 0 ? "Copying failed (xclip exit code " + code + ")." : ""
    }

    Components.Card {
        x: root.horizontalPadding; width: root.rowWidth
        title: root.displayName
        description: "The bar, menus, notifications and this Settings window on your "
            + (Services.Wm.backend === "none" ? "X11" : Services.Wm.backend) + " desktop. "
            + "Built with Quickshell, for X11 window managers."

        SettingsUi.InfoRow { label: "Version"; value: root.versionText; mono: root.facts.revision !== "" }
        SettingsUi.InfoRow { label: "Quickshell"; value: root.facts.quickshell || (root.facts.checked ? "Unknown" : "Checking…"); mono: root.facts.quickshell !== "" }

        SettingsUi.TryButton {
            objectName: "copyInfo"
            text: "Copy system info"
            doneText: "Copied"
            enabled: root.facts.checked
            onTried: root.copy(root.systemInfo())
        }
        Components.Prose {
            text: "Version, system, theme and paths as plain text, for a bug report."
        }
        Components.StatusLine {
            kind: "error"
            text: root.copyError
        }
    }

    Components.Card {
        x: root.horizontalPadding; width: root.rowWidth
        title: "Your setup"

        SettingsUi.InfoRow {
            label: "Theme"; value: root.themeText
            Components.LinkButton { text: "Change"; pageId: "theme" }
        }
        SettingsUi.InfoRow {
            label: "Bar style"
            value: root.barStyleNames[Services.Settings.barWidgetStyle] ?? Services.Settings.barWidgetStyle
            Components.LinkButton { text: "Change"; pageId: "bar_appearance" }
        }
        SettingsUi.InfoRow {
            label: "Icon set"
            value: root.iconSetNames[Services.Settings.iconSet] ?? Services.Settings.iconSet
            Components.LinkButton { text: "Change"; pageId: "fonts" }
        }
        SettingsUi.InfoRow {
            label: "Window manager"; value: root.wmText
            Components.LinkButton { visible: Services.SettingsTabs.pageById("keybinds") !== null; text: "Keybinds"; pageId: "keybinds" }
        }
    }

    Components.Card {
        x: root.horizontalPadding; width: root.rowWidth
        title: "Files"

        Repeater {
            model: [
                { label: "Installed in", path: Services.Paths.base },
                { label: "Your settings", path: Services.Paths.configDir },
                { label: "Saved state", path: Services.Paths.stateDir }
            ]
            delegate: SettingsUi.InfoRow {
                required property var modelData
                label: modelData.label; value: root.tildePath(modelData.path); mono: true
                SettingsUi.TryButton {
                    text: "Copy"; doneText: "Copied"
                    fontFamily: Services.Ui.uiFont
                    buttonHeight: 28
                    onTried: root.copy(modelData.path)
                }
                Components.TextButton {
                    text: "Open"
                    fontFamily: Services.Ui.uiFont
                    buttonHeight: 28
                    onClicked: Qt.openUrlExternally("file://" + modelData.path)
                }
            }
        }
    }

    Components.Card {
        x: root.horizontalPadding; width: root.rowWidth
        title: "Credits"

        Repeater {
            model: [
                { name: "Quickshell", url: "https://quickshell.org",
                  what: "The toolkit " + root.displayName + " is built with, by outfoxxed." },
                { name: "nirishell", url: "",
                  what: "The shell " + root.displayName + " was forked from." },
                { name: "Dux Shell (formerly DankMaterialShell)", url: "https://github.com/duxlabs-dev/dux-shell",
                  what: "The Settings window, widget styles, volume popup and several panels were ported from it. "
                      + "MIT licence, © 2025 Avenge Media LLC." },
                { name: "Material Symbols Rounded", url: "",
                  what: "The bundled icon font, by Google. Apache License 2.0." },
                { name: "Open-Meteo", url: "https://open-meteo.com/",
                  what: "Weather data for the weather widget." }
            ]
            delegate: Column {
                required property var modelData
                width: parent.width
                spacing: 2

                Components.LinkButton {
                    visible: modelData.url !== ""
                    text: modelData.name
                    font.pixelSize: Services.Ui.textBody
                    font.bold: true
                    onClicked: Qt.openUrlExternally(modelData.url)
                }
                Components.StyledText {
                    visible: modelData.url === ""
                    text: modelData.name
                    color: Services.Colors.foreground
                    font.family: Services.Ui.uiFont
                    font.pixelSize: Services.Ui.textBody
                    font.bold: true
                }
                Components.Prose { text: modelData.what }
            }
        }
    }
}
