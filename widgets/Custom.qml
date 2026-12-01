import QtQuick
import QtQuick.Layouts
import "../services" as Services
import "../components/bar" as BarUi
import "../lib" as Lib

/// User-defined command/exec widget (waybar-style custom module), driven by its instance config.
Item {
    id: root

    property var bar: null
    property var instance: ({})
    readonly property color accent: Services.Colors.byKey(instance.color, Services.Colors.foreground)

    Layout.fillHeight: true
    implicitWidth: customItem.implicitWidth

    property string output: ""
    /// The options editor's preview: never run the command, show a stand-in.
    readonly property bool preview: bar?.preview === true

    readonly property string command: (instance && instance.command) ? instance.command : ""
    readonly property int intervalMs: (instance && instance.intervalMs)
        ? Math.max(500, instance.intervalMs) : 5000

    function firstLine(s) {
        if (!s) return "";
        let i = s.indexOf("\n");
        return (i >= 0 ? s.slice(0, i) : s).trim();
    }

    function displayText() {
        let icon = (instance && instance.icon) ? instance.icon + " " : "";
        const shownOutput = preview && command !== "" ? Services.WidgetCatalog.previewSample("custom") : output;
        let body = shownOutput !== "" ? shownOutput
            : ((instance && instance.label) ? instance.label : (command === "" ? "custom" : ""));
        return icon + body;
    }

    BarUi.BarText {
        id: customItem
        bar: root.bar
        style: root.instance.style ?? "underline"
        accent: root.accent
        // Output is arbitrary plain text — escape it for the RichText label.
        text: Services.Icons.esc(root.displayText())
    }

    // Its Click & scroll commands (Left click reads the older `onClick`).
    BarUi.WidgetActions {
        anchors.fill: parent
        bar: root.bar
        instance: root.instance
        rows: Services.WidgetCatalog.actionsFor("custom")
    }

    Lib.PolledProcess {
        command: ["sh", "-c", root.command]
        interval: root.intervalMs
        running: root.command !== "" && !root.preview
        onOutput: text => root.output = root.firstLine(text)
    }
}
