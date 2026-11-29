import QtQuick
import Quickshell.Io
import "../../../services" as Services
import "../../../components" as Components
import "../../../components/settings" as SettingsUi
import "../../../lib" as Lib

/// Settings → Password prompts: who draws polkit's password prompts (pkexec,
/// mounting disks, system settings). The keyring (gnome-keyring/libsecret)
/// is separate and unaffected either way.
SettingsUi.SettingsPage {
    id: root
    anchors.fill: parent
    horizontalPadding: 24

    readonly property bool shellMode: Services.Settings.polkitAgent === "shell"
    /// The system agent, from `polkit-agent.sh status`: { state:
    /// "running" | "installed" | "none" | "" (not checked yet), name }.
    property var systemAgent: ({ state: "", name: "" })
    /// What the last Test said: { kind, text } for a StatusLine, or null.
    property var testResult: null

    /// The status line under the chosen prompt: { kind, text }.
    readonly property var status: shellMode
        ? (Services.Polkit.registered
            ? { kind: "ok", text: "Working. (For the moment while the shell restarts, commands typed in a terminal ask there instead.)" }
            : Services.Polkit.testing ? { kind: "info", text: "" }
            : { kind: "error", text: "Revenant couldn't take over the prompts — another prompt program may already be "
                + "running. Try using the system's prompt and then this one again." })
        : ({
            running: { kind: "ok", text: "Working: " + systemAgent.name + " shows the prompts." },
            installed: { kind: "warn", text: systemAgent.name + " is installed but not running, so nothing can ask for "
                + "your password. Use Revenant's prompt and then this one again to start it." },
            none: { kind: "error", text: "No system prompt is installed (such as polkit-gnome or lxpolkit), so anything "
                + "that needs your password will fail. Install one, or use Revenant's prompt." }
        })[systemAgent.state] ?? { kind: "loading", text: "Checking…" }

    function choose(mode) {
        testResult = null;
        Services.Settings.polkitAgent = mode;
    }

    /// pkexec's exit codes: 0 = asked and allowed, 126 = the prompt was
    /// closed, 127 = not allowed or no prompt could be shown.
    function test() {
        if (Services.Polkit.testing) {
            testResult = { kind: "info", text: "Not tried: the shell is running its tests." };
            return;
        }
        testResult = { kind: "loading", text: "A password prompt should appear now…" };
        tryProc.running = true;
    }

    // Only the system's prompt needs watching; the shell's reports itself.
    Lib.PolledProcess {
        running: !root.shellMode && root.pageShown
        interval: 3000
        command: ["sh", Services.Paths.script("system/polkit-agent.sh"), "status"]
        onOutput: text => {
            const [state, name] = text.trim().split(" ");
            root.systemAgent = { state: state ?? "", name: (name ?? "").replace(/-authentication-agent-1$/, "") };
        }
    }

    // Started only by the Test button (asks for your password; never in tests).
    Process {
        id: tryProc
        command: ["pkexec", "true"]
        onExited: code => {  // qmllint disable signal-handler-parameters
            root.testResult = code === 0 ? { kind: "ok", text: "It worked: the prompt appeared and took your password." }
                : code === 126 ? { kind: "info", text: "The prompt appeared and was closed." }
                : { kind: "error", text: "No prompt could be shown, or the password wasn't accepted (pkexec exit " + code + ")." };
        }
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        title: "Password prompts"
        description: "When something needs administrator rights — like mounting a drive or changing a system "
            + "setting — a box asks for your password. This picks which box you see. "
            + "It doesn't touch your saved passwords."

        Components.StyledText {
            text: "Use"
            color: Services.Colors.foreground
            font.family: Services.Ui.uiFont
            font.pixelSize: Services.Ui.textBodyLarge
            font.bold: true
        }

        Repeater {
            // "gnome": the value predates the other system agents; kept for old settings.
            model: [
                { value: "shell", title: "Revenant's prompt", description: "Matches the rest of the shell and your theme." },
                { value: "gnome", title: "The system's prompt", description: "The one that came with your system (polkit-gnome, lxpolkit, …)." }
            ]
            SettingsUi.ChoiceCard {
                required property var modelData
                objectName: "choice-" + modelData.value
                title: modelData.title
                description: modelData.description
                chosen: Services.Settings.polkitAgent === modelData.value
                onPicked: root.choose(modelData.value)

                Components.StatusLine {
                    kind: root.status.kind
                    text: root.status.text
                }
                SettingsUi.TryButton {
                    objectName: "testButton"
                    visible: root.status.kind === "ok"
                    text: "Test"
                    onTried: root.test()
                    enabled: !tryProc.running
                }
                Components.StatusLine {
                    kind: root.testResult?.kind ?? "info"
                    text: root.testResult?.text ?? ""
                }
            }
        }
    }
}
