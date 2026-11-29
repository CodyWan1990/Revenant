import QtQuick
import "../../../services" as Services
import "../../../components" as Components
import "../../../components/settings" as SettingsUi
import "../../../lib" as Lib

/// Notifications: do-not-disturb and how toasts / history behave
/// (services/NotifManager.qml, panels/NotificationToast.qml).
SettingsUi.SettingsPage {
    id: root
    anchors.fill: parent
    horizontalPadding: 24

    readonly property int historyCount: Services.NotifManager.history.length
    /// autoDismissSeconds 0 means "until closed"; the choice row shows it as
    /// its own option, so the slider below never has to mean "never".
    readonly property bool autoHide: Services.Settings.autoDismissSeconds > 0
    /// The test notification's result: "" until sent, then an error if
    /// notify-send couldn't send it.
    property string testError: ""

    /// Turning auto-hide back on restores the last time used this session
    /// (the setting's default, 10 s, otherwise).
    function setAutoHide(on) {
        if (on === autoHide)
            return;
        if (on) {
            Services.Settings.autoDismissSeconds = Math.max(1, Services.SettingsTabs.recall("notifications", "autoSeconds", 10));
        } else {
            Services.SettingsTabs.remember("notifications", "autoSeconds", Services.Settings.autoDismissSeconds);
            Services.Settings.autoDismissSeconds = 0;
        }
    }
    function countText(n) {
        return n === 1 ? "1 notification" : n + " notifications";
    }
    /// Sends one through the session's notification server, which is this
    /// shell's own NotifManager, so it shows exactly as an app's would.
    function sendTest() {
        testError = "";
        testProc.run(["sh", "-c", 'command -v notify-send >/dev/null || exit 127; exec notify-send "$@"', "sh",
            "-a", Services.Paths.shellName, "Test notification",
            "This is how notifications from your apps look."]);
    }

    Lib.QueuedProcess {
        id: testProc
        onFinished: code => root.testError = code === 127
            ? "notify-send isn't installed (it comes with libnotify), so no test can be sent."
            : code !== 0 ? "notify-send failed (exit code " + code + ")." : ""
    }

    SettingsUi.PrimarySwitch {
        x: root.horizontalPadding; width: root.rowWidth
        label: "Do not disturb"
        description: "No popups. Notifications are still kept, so you can read them later from the bell on the bar."
        checked: Services.NotifManager.dndEnabled
        onToggled: v => Services.NotifManager.dndEnabled = v
    }
    Components.StatusLine {
        objectName: "dndStatus"
        x: root.horizontalPadding + Services.Ui.spaceLg; width: root.rowWidth - Services.Ui.spaceLg * 2
        kind: "info"
        text: Services.NotifManager.dndEnabled
            ? "On: new notifications go straight to the bell"
                + (root.historyCount > 0 ? " (" + root.countText(root.historyCount) + " there now)." : ".")
            : "Off: messages from apps pop up in the corner of the screen."
    }

    Components.Card {
        x: root.horizontalPadding; width: root.rowWidth
        title: "Popups"

        SettingsUi.ChoiceRow {
            objectName: "lifetimeChoice"
            title: "How long popups stay"
            choices: [
                { value: "closed", label: "Until I close them", hint: "Each popup stays until you click it away." },
                { value: "auto", label: "Hide by themselves", hint: "Hidden popups are still in the bell." }
            ]
            value: root.autoHide ? "auto" : "closed"
            onSelected: value => root.setAutoHide(value === "auto")
        }
        SettingsUi.SliderRow {
            objectName: "lifetimeSlider"
            visible: root.autoHide
            compact: true
            title: "Hide after"
            description: "Urgent ones stay until you close them, and some apps set their own time."
            from: 1; to: 30; suffix: " s"
            value: Services.Settings.autoDismissSeconds
            onMoved: v => Services.Settings.autoDismissSeconds = Math.round(v)
        }
        SettingsUi.SliderRow {
            compact: true
            title: "At most on screen"
            description: "More wait their turn."
            from: 1; to: 10
            value: Services.Settings.maxVisible
            onMoved: v => Services.Settings.maxVisible = Math.round(v)
        }

        SettingsUi.TryButton {
            id: testButton
            objectName: "testButton"
            text: "Send test notification"
            doneText: "Sent"
            onTried: root.sendTest()
        }
        Components.StatusLine {
            objectName: "testStatus"
            kind: root.testError !== "" ? "error" : "info"
            text: root.testError !== "" ? root.testError
                : Services.NotifManager.dndEnabled && testButton.done ? "Do not disturb is on, so it went to the bell." : ""
        }
    }

    Components.Card {
        x: root.horizontalPadding; width: root.rowWidth
        title: "History"
        description: root.historyCount === 0 ? "The bell is empty."
            : "The bell holds " + root.countText(root.historyCount) + "."

        SettingsUi.PresetChoice {
            objectName: "historyChoice"
            title: "Notifications to keep"
            description: "Older ones are removed once there are more than this."
            choices: [{ value: 25, label: "25" }, { value: 50, label: "50" },
                      { value: 100, label: "100" }, { value: 200, label: "200" }]
            from: 10; to: 200; stepSize: 10
            value: Services.Settings.historyLimit
            onSelected: v => Services.Settings.historyLimit = Math.round(v)
        }

        Components.ConfirmButton {
            objectName: "clearHistory"
            visible: root.historyCount > 0
            text: "Clear history"
            question: "Remove all " + root.countText(root.historyCount) + " from the bell?"
            confirmText: "Clear"
            onConfirmed: Services.NotifManager.dismissAll()
        }
    }
}
