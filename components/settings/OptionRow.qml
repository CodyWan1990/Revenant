import QtQuick
import "../../services" as Services
import ".." as Components

/// A setting explained for someone meeting it for the first time: a title, a
/// sentence on what it is, then the control at full width, and under it what
/// the current choice does (`hint`). Stacking the control under the words,
/// rather than beside a label column, gives long choice names room.
///
/// The control is the child; give it an empty label. The keyboard cursor
/// (KeyNavCursor) descends through this wrapper to the control.
/// `enabled: false` dims the whole row once (Ui.enabledOpacity), not the
/// control a second time.
Column {
    id: row
    width: parent?.width ?? 0
    spacing: Services.Ui.spaceSm
    topPadding: Services.Ui.spaceXs
    bottomPadding: Services.Ui.spaceXs
    opacity: Services.Ui.enabledOpacity(row)

    property string title: ""
    property string description: ""
    property string hint: ""
    /// Show the title and description above the control. Off when the
    /// control carries the title itself (a compact SliderRow); the
    /// description then goes under the control, before the hint.
    property bool showHeading: true
    default property alias content: slot.data

    Column {
        width: parent.width
        spacing: Services.Ui.spaceXs
        visible: row.showHeading

        Components.StyledText {
            width: parent.width
            text: row.title
            color: Services.Colors.foreground
            font.family: Services.Ui.uiFont
            font.pixelSize: Services.Ui.textBodyLarge
            font.bold: true
            wrapMode: Text.WordWrap
        }
        Components.Prose {
            visible: text !== ""
            text: row.description
        }
    }

    Item {
        id: slot
        width: parent.width
        height: childrenRect.height
    }

    Components.Prose {
        visible: !row.showHeading && text !== ""
        text: row.description
    }
    Components.Prose {
        visible: text !== ""
        text: row.hint
    }
}
