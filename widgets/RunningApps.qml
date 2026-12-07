import QtQuick
import QtQuick.Layouts
import Quickshell
import "../services" as Services
import "../components" as Components
import "../components/bar" as BarUi

/// Running apps: an icon per open window, click to focus.
/// Modelled on Dux Shell's RunningApps (MIT). Scope: the workspace this bar's
/// monitor shows (default), every window on this monitor, or all windows.
Item {
    id: root

    property var bar: null
    property var instance: ({})
    readonly property color accent: Services.Colors.byKey(instance.color, Services.Colors.accent)
    readonly property string scope: instance.scope ?? "workspace"
    readonly property int iconSize: instance.iconSize ?? 18
    readonly property string focusDecoration: ["highlight", "box", "bubble"].includes(instance.focusDecoration)
        ? instance.focusDecoration : "underline"

    /// The options editor's preview has no screen: its bar names one, and it
    /// shows sample apps when that monitor has none.
    readonly property bool preview: bar?.preview === true
    readonly property string output: bar?.screen?.name ?? bar?.screenName ?? ""
    readonly property var visibleWs: Services.Wm.workspaces.find(w => w.output === root.output && w.isActive) ?? null
    readonly property var outputWsIds: Services.Wm.workspaces.filter(w => w.output === root.output).map(w => w.id)

    /// In stable ID order so icons don't shuffle as focus moves.
    readonly property var ownApps: Services.Wm.windows
        .filter(w => root.scope === "all"
            || (root.scope === "output" && root.outputWsIds.indexOf(w.workspaceId) >= 0)
            || (root.scope === "workspace" && root.visibleWs && w.workspaceId === root.visibleWs.id))
        .sort((a, b) => a.id - b.id)
    readonly property var apps: preview && ownApps.length === 0
        ? [{ id: -2, appId: "firefox", title: "Firefox" }, { id: -3, appId: "kitty", title: "Terminal" }]
        : ownApps
    // The Repeater only needs the displayed fields. Keep its delegates when
    // focus order or a title changes without changing an icon or initial.
    property var iconRows: []
    onAppsChanged: updateIconRows()
    Component.onCompleted: updateIconRows()

    function updateIconRows() {
        const rows = apps.map(w => ({
            id: w.id, appId: w.appId, initial: (w.appId || w.title || "?").charAt(0).toUpperCase()
        }));
        if (rows.length !== iconRows.length || rows.some((w, i) => {
            const old = iconRows[i];
            return w.id !== old.id || w.appId !== old.appId || w.initial !== old.initial;
        })) iconRows = rows;
    }
    readonly property var focusedId: {
        const focused = Services.Wm.focusedWindowId ?? -1;
        return preview && !apps.some(app => app.id === focused) ? (apps[0]?.id ?? -1) : focused;
    }

    function iconFor(appId) {
        const e = appId ? DesktopEntries.heuristicLookup(appId) : null;
        return e && e.icon ? Quickshell.iconPath(e.icon, true) : "";
    }

    // Hidden, at zero width (the bar drops its gap), when the WM lists no windows.
    readonly property bool supported: Services.Wm.has("windows") || preview
    visible: supported
    Layout.fillHeight: true
    implicitWidth: supported && apps.length > 0 ? row.implicitWidth + 4 : 0

    BarUi.BarItem {
        style: root.instance.style ?? "none"
        accentColor: root.accent

        Row {
            id: row
            anchors.centerIn: parent
            spacing: root.instance.itemSpacing ?? 6

            Repeater {
                model: root.iconRows

                delegate: Item {
                    id: app
                    required property var modelData
                    readonly property bool focused: modelData.id === root.focusedId
                    readonly property string iconSrc: root.iconFor(modelData.appId)
                    width: root.iconSize + 8
                    height: root.bar ? root.bar.implicitHeight - 4 : 28

                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: root.focusDecoration === "bubble" ? 2 : 1
                        visible: app.focused && root.focusDecoration !== "underline"
                        radius: root.focusDecoration === "bubble" ? Services.Ui.pillRadius(height) : 0
                        color: root.focusDecoration === "box" ? "transparent" : Services.Colors.withAlpha(
                            root.accent, root.focusDecoration === "bubble" ? 0.36 : 0.24)
                        border.color: root.accent
                        border.width: root.focusDecoration === "box" ? 1 : 0
                    }

                    Image {
                        anchors.centerIn: parent
                        width: root.iconSize
                        height: root.iconSize
                        sourceSize: Qt.size(root.iconSize * 2, root.iconSize * 2)
                        source: app.iconSrc
                        visible: app.iconSrc !== ""
                        smooth: true
                        opacity: !(root.instance.dimUnfocused ?? true) || app.focused || hover.containsMouse ? 1 : 0.65
                    }
                    // No icon theme entry: the app's initial.
                    Components.StyledText {
                        anchors.centerIn: parent
                        visible: app.iconSrc === ""
                        text: app.modelData.initial
                        color: app.focused ? root.accent : Services.Colors.foreground
                        font.pixelSize: root.iconSize - 4
                        font.bold: true
                    }
                    // In Underline, the other open windows keep their small dots.
                    Rectangle {
                        anchors.bottom: parent.bottom
                        anchors.horizontalCenter: parent.horizontalCenter
                        visible: root.focusDecoration === "underline"
                        width: app.focused ? root.iconSize : 4
                        height: 3
                        radius: Services.Ui.pillRadius(height)
                        color: app.focused ? root.accent : Services.Colors.color8
                        Behavior on width { NumberAnimation { duration: Services.Ui.durOpen } }
                    }

                    MouseArea {
                        id: hover
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Services.Wm.focusWindow(app.modelData.id)
                    }
                }
            }
        }
    }
}
