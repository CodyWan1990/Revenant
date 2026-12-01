import QtQuick
import "../../../components" as Components
import "../../../components/settings" as SettingsUi
import "../../../services" as Services

/// Devices → Touchpad: show live X11 settings and send explicit edits only.
SettingsUi.SettingsPage {
    id: root
    anchors.fill: parent
    horizontalPadding: 24

    readonly property var touchpad: Services.Touchpad

    function refresh(): void {
        if (pageShown) touchpad.refresh();
    }

    function setOption(key: string, checked: bool): void {
        if (pageShown) touchpad.setOption(key, checked);
    }

    // The Loader sets pageShown after construction, including while closed.
    Component.onCompleted: Qt.callLater(root.refresh)
    onPageShownChanged: refresh()

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        title: "Touchpad options"
        description: "Changes apply immediately and are saved for this touchpad."

        Components.StatusLine {
            objectName: "touchpadStatus"
            kind: root.touchpad.error ? "error" : root.touchpad.busy ? "loading" : "info"
            text: root.touchpad.error || (root.touchpad.busy
                ? (root.touchpad.applying ? "Applying change…" : "Checking touchpad…")
                : (root.touchpad.snapshot?.device ?? ""))
        }

        Repeater {
            model: [
                { key: "tapToClick", label: "Tap to click" },
                { key: "naturalScrolling", label: "Natural scrolling" },
                { key: "disableWhileTyping", label: "Disable while typing" }
            ]
            delegate: Components.SettingsToggle {
                required property var modelData
                readonly property var liveValue: root.touchpad.snapshot?.values[modelData.key]
                objectName: modelData.key
                label: modelData.label
                description: root.touchpad.snapshot && typeof liveValue !== "boolean" ? "Not supported on this touchpad." : ""
                checked: liveValue === true
                enabled: root.pageShown && !root.touchpad.busy && typeof liveValue === "boolean"
                onToggled: checked => root.setOption(modelData.key, checked)
            }
        }
    }
}
