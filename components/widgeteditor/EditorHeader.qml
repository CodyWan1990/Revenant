import QtQuick
import QtQuick.Layouts
import "../../services" as Services
import ".." as Components

/// The widget options editor's header: ‹ Back, the widget's icon, name,
/// what it does, where it sits, and Reset all… (a ConfirmButton) with the
/// "Options reset. Undo" line after it. Draws and reports; WidgetEditor
/// owns the reset and its undo snapshot.
Column {
    id: root
    width: parent ? parent.width : 0
    spacing: Services.Ui.spaceSm

    /// The widget's type (for icon and about) and its shown name.
    property string type: ""
    property string title: ""
    /// The icon set and colour of the widget (instance iconSet / resolved colour).
    property string iconSet: "auto"
    property color accent: Services.Colors.accent
    /// "Bar on DP-1  ·  Right part  ·  position 4".
    property string meta: ""
    /// Show Reset all… (something differs from the defaults).
    property bool canReset: false
    /// Show the "Options reset." line with Undo (a snapshot is held).
    property bool canUndo: false

    signal back()
    signal resetAll()
    signal undo()

    /// Esc: an armed Reset all… disarms first. true = it did.
    function disarm() {
        if (!reset.armed)
            return false;
        reset.disarm();
        return true;
    }

    RowLayout {
        width: parent.width
        spacing: Services.Ui.spaceLg

        Components.TextButton {
            Layout.alignment: Qt.AlignTop
            text: "‹ Back"
            onClicked: root.back()
        }

        // The catalog icon in a 32 px square, in the widget's colour.
        Item {
            Layout.alignment: Qt.AlignTop
            implicitWidth: Services.Ui.px(32)
            implicitHeight: Services.Ui.px(32)
            visible: icon.text !== ""
            Components.StyledText {
                id: icon
                anchors.centerIn: parent
                textFormat: Text.RichText   // Icons.markup output only
                text: Services.WidgetCatalog.icon(root.type)
                    ? Services.Icons.markup(Services.WidgetCatalog.icon(root.type), root.iconSet, root.accent) : ""
                font.pixelSize: Services.Ui.textHeading
            }
        }

        Column {
            Layout.fillWidth: true
            spacing: 2

            Components.StyledText {
                width: parent.width
                text: root.title
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textHeading
                font.bold: true
                elide: Text.ElideRight
            }
            Components.Prose {
                visible: text !== ""
                text: Services.WidgetCatalog.about(root.type)
                color: Services.Colors.foreground
            }
            Components.StyledText {
                width: parent.width
                text: root.meta
                color: Services.Colors.surfaceVariantText
                font.family: Services.Ui.uiFont
                font.pixelSize: Services.Ui.textSmall
            }
        }

        Components.ConfirmButton {
            id: reset
            Layout.alignment: Qt.AlignTop
            visible: root.canReset
            maxWidth: Services.Ui.px(320)
            text: "Reset all\u2026"
            confirmText: "Reset"
            question: "Reset every option of " + root.title + "?"
            onConfirmed: root.resetAll()
        }
    }

    Row {
        visible: root.canUndo
        spacing: Services.Ui.spaceSm
        Components.StatusLine {
            width: implicitWidth
            kind: "ok"
            text: "Options reset."
        }
        Components.LinkButton {
            text: "Undo"
            onClicked: root.undo()
        }
    }
}
