import QtQuick
import "../services" as Services

/// Selection/hover surface for result rows and grid tiles: the one selection
/// treatment. Selected = menuSelectionColor fill plus an accent mark, a 3px
/// leading bar on a row or a 2px border on a `tile`; hover = menuHoverColor.
/// Callers colour their own text (Ui.menuSelectionText when selected).
Rectangle {
    id: root

    default property alias content: contentItem.data
    property bool selected: false
    /// Grid tile: marks the selection with a border instead of the leading bar.
    property bool tile: false
    property color accentColor: Services.Colors.accent
    property color hoverColor: Services.Ui.menuHoverColor
    property color selectedColor: Services.Ui.menuSelectionColor
    /// Neither hovered nor selected. The default is the hover colour at alpha 0,
    /// so the colour fade doesn't pass through black.
    property color idleColor: Services.Colors.withAlpha(hoverColor, 0)
    property int clickRightMargin: 0
    readonly property bool hovered: mouse.containsMouse

    signal clicked()
    signal entered()
    signal pointerMoved()

    color: selected ? selectedColor : (hovered ? hoverColor : idleColor)
    Behavior on color { ColorAnimation { duration: Services.Ui.durFast } }

    Item {
        id: contentItem
        anchors.fill: parent
    }

    Rectangle {
        visible: !root.tile
        width: root.selected ? 3 : 0
        height: parent.height
        color: root.accentColor
        opacity: root.selected ? 1 : 0
        Behavior on width { NumberAnimation { duration: Services.Ui.durFast } }
        Behavior on opacity { NumberAnimation { duration: Services.Ui.durFast } }
    }

    Rectangle {
        visible: root.tile
        anchors.fill: parent
        radius: root.radius
        color: "transparent"
        border.color: root.accentColor
        border.width: 2
        opacity: root.selected ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Services.Ui.durFast } }
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        anchors.rightMargin: root.clickRightMargin
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onEntered: root.entered()
        onPositionChanged: root.pointerMoved()
        onClicked: root.clicked()
    }
}
