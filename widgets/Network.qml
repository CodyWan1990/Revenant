import QtQuick
import "../services" as Services
import "../components" as Components
import "../components/bar" as BarUi

/// Network speed widget — download/upload rates, in bytes or bits (`units`). Click: a popup with both,
/// and their history (download filled, upload as a line).
BarUi.BarWidget {
    id: root
    icon: "net"
    defaultAccent: Services.Colors.networkUnderline
    clickable: true
    onClicked: popup.isOpen ? popup.close() : popup.open()
    /// The options (WidgetCatalog), fallbacks filled in.
    readonly property var opts: Services.WidgetCatalog.values("network", instance)
    readonly property bool bits: opts.units === "bits"
    text: Services.Fmt.fill(opts.format, {
        rx: bits ? Services.SystemStats.formatRate(Services.SystemStats.netRxBps, true) : Services.SystemStats.netRx,
        tx: bits ? Services.SystemStats.formatRate(Services.SystemStats.netTxBps, true) : Services.SystemStats.netTx
    })

    Components.WidgetPopup {
        id: popup
        bar: root.bar
        parentWidget: root
        contentWidth: 360
        title: "Network"
        titleIcon: "net"
        accentColor: root.accent

        Components.StatPopup {
            leftValue: root.bits ? Services.SystemStats.formatRate(Services.SystemStats.netRxBps, true) : Services.SystemStats.netRx
            leftLabel: "download"
            rightValue: root.bits ? Services.SystemStats.formatRate(Services.SystemStats.netTxBps, true) : Services.SystemStats.netTx
            rightLabel: "upload"
            graphValues: Services.SystemStats.rxHistory
            graphColor: root.accent
            graphValues2: Services.SystemStats.txHistory
            graphColor2: Services.Colors.color5
            graphMax: 0
            graphName: "Download"
            graphName2: "Upload"
            graphFormat: value => Services.SystemStats.formatRate(value, root.bits)
        }
    }
}
