import QtQuick
import Quickshell
import "components" as Components
import "panels" as Panels
import "panels/settings/pages" as Pages
import "widgets" as Widgets
import "services" as Services

ShellRoot {
    id: root

    property int failures: 0
    property int step: 0
    property real initialHeight: 0

    function check(ok, description) {
        console.warn((ok ? "  ok: " : "FAIL: ") + description);
        if (!ok) failures++;
    }

    function find(item, matches) {
        if (matches(item)) return item;
        for (const child of item.children ?? []) {
            const found = find(child, matches);
            if (found) return found;
        }
        return null;
    }

    FloatingWindow {
        id: bar
        visible: true
        implicitWidth: 700
        implicitHeight: 32
        readonly property var profile: Services.Settings.sharedBar

        Pages.NotificationsPage { id: settingsPage; width: 500; visible: false }
        Widgets.Notifications { id: notifications; bar: bar }

        Item {
            id: widget
            width: 60
            x: 350
            property var instance: ({ color: "green", iconSet: "none", surface: "polybar" })
        }
    }

    Panels.ControlCenter { id: controlCenter; bar: bar }

    Components.WidgetPopup {
        id: popup
        bar: bar
        parentWidget: widget
        title: "Popup title"
        titleIcon: "settings"
        contentWidth: 2000

        Column {
            width: parent.width

            Components.SelectableListItem {
                id: choice
                label: "Selected device"
                description: "Description"
                selected: true
                accentColor: popup.widgetAccent
            }

            Item { width: parent.width; height: 3000 }
        }
    }

    function checkSharedControls() {
        widget.instance = { color: "mauve", iconSet: "material" };
        controlCenter.openSection("last", widget);
        check(controlCenter.widgetAccent.toString() === Services.Colors.color5.toString()
            && controlCenter.widgetIconSet === "material", "Control Center uses the opening widget's appearance");
        const bell = notifications.resources.find(item => item instanceof Components.WidgetPopup);
        const popupToggle = find(bell.contentData[0], item => item.label === "Do Not Disturb");
        const quickToggle = find(controlCenter.contentItem, item => item.title === "Do Not Disturb");
        const settingsToggle = find(settingsPage.contentItem, item => item.label === "Do not disturb");
        if (popupToggle && quickToggle && settingsToggle) {
            popupToggle.toggled(true);
            check(settingsToggle.checked && quickToggle.active, "Do Not Disturb set in the popup updates Settings and Control Center");
            quickToggle.toggled();
            check(!settingsToggle.checked && !popupToggle.checked, "Do Not Disturb set in Control Center updates both switches");
        } else {
            check(false, "find Do Not Disturb on all three surfaces");
        }
        controlCenter.close();
        controlCenter.openSection("last");
        check(controlCenter.widgetIconSet === "auto"
            && controlCenter.widgetAccent.toString() === Services.Colors.accent.toString(),
            "Control Center without an opening widget uses shell appearance");
        controlCenter.close();
    }

    Timer {
        interval: 100
        running: true
        repeat: true
        onTriggered: {
            if (!Services.Settings.ready) return;
            if (root.step++ === 0) {
                popup.open();
                return;
            }
            if (root.step === 3) {
                stop();
                root.check(choice.height > root.initialHeight, "choice rows grow with the panel text scale");
                popup.close();
                root.checkSharedControls();
                console.warn(root.failures ? "RESULT: popup style tests FAILED" : "RESULT: all popup style tests passed");
                return;
            }

            const body = popup.contentData[0];
            const viewport = body.parent.parent.parent;
            const frame = viewport.parent;
            root.initialHeight = choice.height;
            root.check(popup.widgetAccent.toString() === Services.Colors.green.toString()
                && popup.widgetIconSet === "none", "the widget supplies its own accent and icons");
            root.check(popup.width <= popup.availableWidth && popup.height <= popup.availableHeight
                && viewport.interactive && viewport.contentHeight > viewport.height,
                "oversized content fits the monitor and scrolls under its title: " + popup.width + "×" + popup.height
                    + ", available " + popup.availableWidth + "×" + popup.availableHeight
                    + ", body " + viewport.contentHeight + "/" + viewport.height);

            Services.Settings.shellSurfaceStyle = "tonal";
            root.check(frame.color.toString() === Services.Ui.panelColor.toString()
                && frame.border.width === 1, "a Polybar widget uses the shell's shaded popup frame");
            Services.Settings.shellSurfaceStyle = "flat";
            Services.Settings.shellRadius = 0;
            Services.Settings.shellAnimations = false;
            root.check(frame.border.width === 0 && frame.radius === 0 && choice.radius === 0
                && popup.fadeInDuration === 0 && popup.fadeOutDuration === 0,
                "frame, rows and animation follow the live shell settings");

            Services.Settings.panelTextScale = 175;

            widget.instance = ({ color: "auto", iconSet: "auto" });
            Services.Settings.iconSet = "emoji";
            root.check(popup.widgetAccent.toString() === popup.accentColor.toString()
                && Services.Icons.resolveSet(popup.widgetIconSet) === "emoji",
                "Auto resolves to the default widget accent and the live shell icon set");
        }
    }
}
