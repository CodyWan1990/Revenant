import QtQuick
import "../../services" as Services
import ".." as Components

/// A "try it" button on a Settings page: shows the setting working right now
/// ("Send test notification", "Show the volume popup"), then says so for a
/// moment ("Sent") so a click that shows nothing on screen still answers.
/// The caller does the work in `onTried` (notify-send, Services.Osd.show, …).
///
///   text          the caption
///   doneText      shown on the button for feedbackMs after a try; "" = none
///   feedbackMs    how long doneText stays
///   tried()       do the preview here
///
/// Keyboard: a KeyNavCursor leaf through TextButton (Enter = click).
Components.TextButton {
    id: root

    fontFamily: Services.Ui.uiFont
    shownText: done && doneText !== "" ? doneText : text
    // Room for the wider caption, so the button doesn't jump when it swaps.
    implicitWidth: Math.max(textMetrics.advanceWidth, doneMetrics.advanceWidth) + horizontalPadding * 2

    property string doneText: ""
    property int feedbackMs: 1500
    /// doneText is showing.
    readonly property bool done: feedback.running

    signal tried()

    onClicked: {
        tried();
        if (doneText !== "")
            feedback.restart();
    }

    Timer {
        id: feedback
        interval: root.feedbackMs
    }
    TextMetrics {
        id: textMetrics
        text: root.text
        font.family: root.fontFamily
        font.pixelSize: root.fontSize
        font.bold: root.fontBold
    }
    TextMetrics {
        id: doneMetrics
        text: root.doneText
        font.family: root.fontFamily
        font.pixelSize: root.fontSize
        font.bold: root.fontBold
    }
}
