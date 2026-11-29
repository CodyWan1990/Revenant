import QtQuick
import "../../../services" as Services
import "../../../components" as Components
import "../../../components/settings" as SettingsUi

/// Updates: what's pending and one button to install it, then how often to
/// check and which sources count.
SettingsUi.SettingsPage {
    id: root
    anchors.fill: parent
    horizontalPadding: 24

    readonly property var u: Services.Updates
    /// Sources with pending updates, for the breakdown and the per-source
    /// buttons (shown only when there is more than one).
    readonly property var pending: [
        { count: u.count, what: " for the system", button: "System only", upgrade: () => u.upgradeSystem() },
        { count: u.flatpakCount, what: " for Flatpak apps", button: "Flatpak only", upgrade: () => u.upgradeFlatpaks() },
        { count: u.snapCount, what: " for Snap apps", button: "Snap only", upgrade: () => u.upgradeSnaps() }
    ].filter(source => source.count > 0)

    /// Re-evaluates "Last checked …" while the page is open.
    property real now: Date.now()
    Timer {
        interval: 30000
        repeat: true
        running: root.pageShown
        onTriggered: root.now = Date.now()
    }
    // `now` is only there so the binding re-runs on each tick.
    function lastCheckedText(now) {
        if (u.checking) return "Checking…";
        return u.lastChecked > 0 && now > 0 ? "Last checked " + Services.Fmt.ago(u.lastChecked) : "Not checked yet";
    }

    Components.Card {
        x: root.horizontalPadding; width: root.rowWidth
        title: root.u.checking ? "Checking for updates…"
            : root.u.totalCount === 0 ? (root.u.errors.length > 0 ? "Couldn't check for updates" : "You're up to date")
            : root.u.totalCount === 1 ? "1 update is ready" : root.u.totalCount + " updates are ready"
        description: root.u.checking || root.u.totalCount === 0 ? ""
            : root.pending.map(source => source.count + source.what).join(", ")
              + ". Installing opens a terminal window, which may ask for your password."

        Components.StatusLine {
            kind: "error"
            text: root.u.errors.length > 0 ? "Some sources couldn't be checked (" + root.u.errors.join(", ") + ")." : ""
        }

        Row {
            visible: root.u.totalCount > 0
            spacing: Services.Ui.spaceSm
            SettingsUi.PrimaryButton {
                objectName: "installAll"
                text: "Install all"
                onClicked: root.u.upgradeAll()
            }
            Repeater {
                model: root.pending.length > 1 ? root.pending : []
                Components.TextButton {
                    required property var modelData
                    text: modelData.button
                    fontFamily: Services.Ui.uiFont
                    onClicked: modelData.upgrade()
                }
            }
        }
    }

    Components.Card {
        x: root.horizontalPadding; width: root.rowWidth
        title: "Checking"
        description: "Checking only looks — nothing is installed until you press a button above."

        Row {
            spacing: Services.Ui.spaceMd
            Components.TextButton {
                id: checkNow
                objectName: "checkNow"
                text: "Check now"
                fontFamily: Services.Ui.uiFont
                enabled: !root.u.checking
                onClicked: root.u.refresh()
            }
            Components.StyledText {
                objectName: "lastChecked"
                anchors.verticalCenter: checkNow.verticalCenter
                text: root.lastCheckedText(root.now)
                color: Services.Colors.surfaceVariantText
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textSmall
            }
        }

        SettingsUi.PresetChoice {
            objectName: "intervalChoice"
            title: "Check every"
            choices: [{ value: 1, label: "Hourly" }, { value: 3, label: "3 h" }, { value: 6, label: "6 h" },
                      { value: 12, label: "12 h" }, { value: 24, label: "Daily" }]
            from: 1; to: 24; suffix: " h"
            value: Services.Settings.updatesIntervalHours
            onSelected: v => Services.Settings.updatesIntervalHours = Math.round(v)
        }
        Components.SettingsToggle {
            label: "Include Flatpak apps"
            description: "Apps installed from Flathub, often through a software store."
            checked: Services.Settings.updatesFlatpak
            onToggled: v => { Services.Settings.updatesFlatpak = v; root.u.refresh(); }
        }
        Components.SettingsToggle {
            label: "Include Snap apps"
            description: "Apps installed from the Snap Store (common on Ubuntu)."
            checked: Services.Settings.updatesSnap
            onToggled: v => { Services.Settings.updatesSnap = v; root.u.refresh(); }
        }
    }
}
