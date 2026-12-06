import QtQuick
import QtQuick.Layouts
import "../services" as Services
import "../components" as Components
import "../components/bar" as BarUi
import "../lib/Thresholds.js" as Thresholds

/// Temperature bar widget (CPU, GPU or any hwmon sensor), modelled on Dux
/// Shell's CPU/GPU temperature widgets (MIT). Click: every sensor, grouped by
/// device. Data: services/Temps.qml.
BarUi.BarWidget {
    id: root

    readonly property var opts: Services.WidgetCatalog.values("temperature", instance)
    readonly property string source: opts.sensorId !== "" ? opts.sensorId : opts.source
    readonly property var sensor: Services.Temps.resolve(root.source)
    readonly property int celsius: sensor ? sensor.c : 0
    /// Yellow / orange / red from the widget's Heat colours (°C).
    function colorFor(c) {
        return Services.Colors.levelColor(Thresholds.level(c, { warn: opts.warn, high: opts.high, crit: opts.crit }, "up"));
    }
    readonly property color tempColor: colorFor(celsius)

    icon: root.source === "gpu" ? "gpu" : "temp"
    defaultAccent: Services.Colors.cpuUnderline
    clickable: true
    onClicked: popup.isOpen ? popup.close() : popup.open()

    text: {
        if (!root.sensor) return "<font color='" + Services.Icons.hex(Services.Colors.color8) + "'>--" + Services.Fmt.tempUnit + "</font>";
        const label = root.opts.showLabel
            ? Services.Temps.chipName(root.sensor) + " " : "";
        return label + "<font color='" + Services.Icons.hex(root.tempColor) + "'>" + Services.Fmt.temp(root.celsius) + "</font>";
    }

    Components.WidgetPopup {
        id: popup
        bar: root.bar
        parentWidget: root
        contentWidth: 320
        title: "Temperatures"
        titleIcon: "temp"
        accentColor: root.accent

        Column {
            width: parent.width
            spacing: Services.Ui.spaceMd

            Repeater {
                // Group headers + rows, in sensor order.
                model: {
                    let out = [], last = "";
                    for (const s of Services.Temps.sensors) {
                        const g = Services.Temps.chipName(s);
                        if (g !== last) { out.push({ header: g }); last = g; }
                        out.push({ sensor: s });
                    }
                    return out;
                }

                delegate: Item {
                    id: entry
                    required property var modelData
                    width: parent.width
                    height: modelData.header ? Services.Ui.textSubtitle + Services.Ui.spaceMd
                        : Services.Ui.textBody + Services.Ui.spaceSm

                    Components.StyledText {
                        visible: !!entry.modelData.header
                        anchors.bottom: parent.bottom
                        text: entry.modelData.header ?? ""
                        color: popup.widgetAccent
                        font.family: Services.Ui.uiFont
                        font.pixelSize: Services.Ui.textSmall
                        font.bold: true
                    }

                    RowLayout {
                        visible: !entry.modelData.header
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        Components.StyledText {
                            font.family: Services.Ui.uiFont
                            text: entry.modelData.sensor?.label ?? ""
                            color: Services.Colors.foreground
                            font.pixelSize: Services.Ui.textBody
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                        }
                        Components.StyledText {
                            readonly property int c: entry.modelData.sensor?.c ?? 0
                            text: Services.Fmt.temp(c)
                            color: root.colorFor(c)
                            font.pixelSize: Services.Ui.textBody
                            font.bold: entry.modelData.sensor?.id === root.sensor?.id
                        }
                    }
                }
            }
        }
    }
}
