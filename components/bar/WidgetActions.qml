import QtQuick
import Quickshell
import "../../services" as Services
import "../../lib" as Lib
import "../../lib/ClickAction.js" as ClickAction
import "../../lib/OptionSpec.js" as OptionSpec

/// What clicking or scrolling a bar widget does, from its `action` option
/// rows (WidgetCatalog `type: "action"`; values in lib/ClickAction.js). A
/// widget puts one over its body instead of its own MouseArea:
///
///   BarUi.WidgetActions {
///       anchors.fill: body
///       bar: root.bar
///       instance: root.instance
///       builtins: ({ calendar: () => popup.toggle() })
///   }
///
/// A gesture with no row, or whose value is "none", does nothing (and the
/// event passes on where Qt allows). While `bar.preview` it never runs
/// anything: the options editor's preview describes gestures instead.
Item {
    id: root

    property var bar: null
    property var instance: ({})
    /// The widget's action rows; WidgetCatalog.actionsFor(instance.type) by default.
    property var rows: Services.WidgetCatalog.actionsFor(instance?.type ?? "")
    /// Built-in action id → function(dir). `dir` is "up"/"down" for scroll.
    property var builtins: ({})
    /// Built-in ids that can't do anything right now (Keyboard's next layout
    /// with fewer than two listed): a gesture set to one counts as "none", so
    /// the widget doesn't look clickable.
    property var unavailable: []
    /// Hover feedback for the host (a pointer cursor while any click is bound).
    readonly property bool hovered: mouse.containsMouse
    /// The resolved value for each gesture: { left: "calendar", … }.
    readonly property var actions: {
        const out = {};
        for (const row of rows ?? []) {
            const value = OptionSpec.valueOf(instance, row);
            const action = ClickAction.parse(value);
            out[row.gesture] = action.kind === "builtin" && (unavailable ?? []).includes(action.arg) ? "none" : value;
        }
        return out;
    }
    readonly property bool clickable: ["left", "middle", "right", "doubleLeft"]
        .some(g => ClickAction.parse(actions[g]).kind !== "none")

    /// After running one: gesture + the value that ran.
    signal ran(string gesture, string value)

    /// Run what `gesture` is set to. dir: "up" | "down" for "scroll".
    function run(gesture, dir) {
        if (root.bar?.preview === true)
            return false;
        const value = actions[gesture];
        const action = ClickAction.parse(value);
        switch (action.kind) {
        case "builtin": {
            const fn = builtins?.[action.arg];
            if (typeof fn !== "function") {
                warnOnce("no built-in action \"" + action.arg + "\" on " + (instance?.type ?? "?"));
                return false;
            }
            fn(dir);
            break;
        }
        case "panel":
            if (!ClickAction.isValid(value)) {
                warnOnce("unknown panel \"" + action.arg + "\"");
                return false;
            }
            Services.Actions[action.arg]();
            break;
        case "page":
            Services.Actions.settingsPage(action.arg);
            break;
        case "cmd":
            Quickshell.execDetached(["sh", "-c", ClickAction.commandFor(value, dir)]);
            break;
        default:
            if (action.kind === "invalid")
                warnOnce("can't run \"" + action.arg + "\" (not an action value)");
            return false;
        }
        ran(gesture, String(value));
        return true;
    }

    // One warning per bad value, not one per click.
    property var warned: ({})
    function warnOnce(message) {
        if (warned[message])
            return;
        warned[message] = true;   // bookkeeping only: emits nothing, on purpose
        console.warn("WidgetActions:", message);
    }

    /// A double-click action is set: a single left click waits out the
    /// double-click interval, so a double click doesn't also run "left".
    readonly property bool hasDouble: ClickAction.parse(actions.doubleLeft).kind !== "none"
    function gestureOf(button) {
        return button === Qt.RightButton ? "right" : button === Qt.MiddleButton ? "middle" : "left";
    }
    Timer {
        id: singleLeft
        interval: Qt.styleHints.mouseDoubleClickInterval  // qmllint disable missing-property
        onTriggered: root.run("left", "")
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        enabled: root.clickable
        hoverEnabled: true
        cursorShape: root.clickable ? Qt.PointingHandCursor : Qt.ArrowCursor
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton | Qt.RightButton
        onClicked: mouse => {
            if (mouse.button === Qt.LeftButton && root.hasDouble)
                singleLeft.restart();
            else
                root.run(root.gestureOf(mouse.button), "");
        }
        onDoubleClicked: mouse => {
            // A connected doubleClicked takes the second click (no clicked
            // follows, accepted or not), so without a double-click action
            // the second click runs here as an ordinary one.
            if (mouse.button !== Qt.LeftButton || !root.hasDouble) {
                root.run(root.gestureOf(mouse.button), "");
                return;
            }
            singleLeft.stop();
            root.run("doubleLeft", "");
        }
    }

    function wheelDelta(delta, now) { wheel.feed(delta, now); }

    Lib.WheelSteps {
        id: wheel
        enabled: ClickAction.parse(root.actions.scroll).kind !== "none"
        onStepped: direction => root.run("scroll", direction)
    }
}
