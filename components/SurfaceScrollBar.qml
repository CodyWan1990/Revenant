import QtQuick
import QtQuick.Controls as Controls
import "../services" as Services

/// The slim scroll bar used by shell menus and Settings pages.
Controls.ScrollBar {
    width: Services.Ui.spaceMd
    policy: Controls.ScrollBar.AlwaysOn
    minimumSize: 0.08
    leftPadding: Services.Ui.spaceXs
    rightPadding: Services.Ui.spaceXs
    background: null
    contentItem: Rectangle {
        implicitWidth: Services.Ui.spaceXs
        radius: Services.Ui.radiusSm
        color: Services.Colors.outline
    }
}
