import QtQuick
import "../../components" as Components
import "../../components/settings" as SettingsUi
import "../../services" as Services

SettingsUi.SettingsPage {
    id: root
    anchors.fill: parent
    horizontalPadding: Services.Ui.spaceXl

    readonly property var backend: Services.Wm.bspwm
    property var saved: null
    property var draft: ({})
    property bool needsRead: true
    property string message: ""
    property string messageKind: "info"
    readonly property bool editable: backend.ready && !backend.optionsBusy && saved !== null
    readonly property var changes: {
        const edits = {};
        for (const key of Object.keys(draft))
            if (draft[key] !== saved?.[key]) edits[key] = draft[key];
        return edits;
    }
    readonly property bool dirty: Object.keys(changes).length > 0

    function readOptions() {
        if (pageShown && needsRead && backend.loadOptions()) needsRead = false;
    }

    function setOption(key, value) {
        draft = Object.assign({}, draft, { [key]: value });
    }

    onPageShownChanged: if (pageShown) Qt.callLater(root.readOptions)
    Component.onCompleted: Qt.callLater(root.readOptions)

    Connections {
        target: Services.Wm.bspwm
        function onReadyChanged() {
            root.needsRead = true;
            Qt.callLater(root.readOptions);
        }
        function onOptionsBusyChanged() { Qt.callLater(root.readOptions); }
        function onOptionsLoaded(values) {
            root.saved = root.draft = values;
            root.message = "";
        }
        function onOptionsApplied(values, warning) {
            root.draft = Object.assign({}, values, root.changes);
            root.saved = values;
            root.message = warning || "Applied to BSPWM.";
            root.messageKind = warning ? "warn" : "ok";
        }
        function onOptionsFailed(message) {
            root.message = message;
            root.messageKind = "error";
        }
    }

    Components.StatusLine {
        x: root.horizontalPadding
        width: root.rowWidth
        kind: "loading"
        text: !root.backend.ready ? "Waiting for BSPWM…"
            : root.saved === null && root.backend.optionsBusy ? "Reading window options…" : ""
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth

        Row {
            spacing: Services.Ui.spaceSm

            Components.TextButton {
                text: "Apply changes"
                enabled: root.editable && root.dirty
                fontBold: true
                idleColor: Services.Colors.accent
                idleTextColor: Services.Colors.background
                onClicked: root.backend.applyOptions(root.changes)
            }

            Components.LinkButton {
                text: "Discard"
                enabled: root.editable && root.dirty
                onClicked: { root.draft = root.saved; root.message = ""; }
            }

            Components.LinkButton {
                text: "Read current options"
                enabled: root.backend.ready && !root.backend.optionsBusy && !root.dirty
                onClicked: { root.needsRead = true; root.readOptions(); }
            }
        }

        Components.StatusLine {
            kind: root.backend.optionsBusy ? "loading" : root.messageKind
            text: root.backend.optionsBusy && root.saved !== null ? "Working…" : root.message
        }
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        title: "Gaps and borders"
        description: "Changes apply to every desktop and open window. Negative gaps overlap window borders."
        enabled: root.editable

        Components.StyledSlider {
            label: "Window gap"
            from: Math.min(-32, root.saved?.window_gap ?? 0)
            to: Math.max(64, root.saved?.window_gap ?? 0)
            value: root.draft.window_gap ?? 0
            suffix: " px"
            onMoved: value => root.setOption("window_gap", value)
        }

        Components.StyledSlider {
            label: "Border width"
            to: Math.max(24, root.saved?.border_width ?? 0)
            value: root.draft.border_width ?? 0
            suffix: " px"
            onMoved: value => root.setOption("border_width", value)
        }
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        title: "Tiling and focus"
        enabled: root.editable

        SettingsUi.OptionRow {
            title: "Split direction for new windows"

            Components.SegmentedControl {
                model: [{ value: "longest_side", label: "Longest side" },
                    { value: "alternate", label: "Alternate" }, { value: "spiral", label: "Spiral" }]
                textRole: "label"
                valueRole: "value"
                currentValue: root.draft.automatic_scheme ?? ""
                onSelected: value => root.setOption("automatic_scheme", value)
            }
        }

        SettingsUi.OptionRow {
            title: "New window position in the first split"

            Components.SegmentedControl {
                model: [{ value: "first_child", label: "Left or top" },
                    { value: "second_child", label: "Right or bottom" }]
                textRole: "label"
                valueRole: "value"
                currentValue: root.draft.initial_polarity ?? ""
                onSelected: value => root.setOption("initial_polarity", value)
            }
        }

        Components.StyledSlider {
            label: "Default split ratio"
            from: 1
            to: 99
            suffix: "%"
            value: 100 * (root.draft.split_ratio ?? 0.5)
            onMoved: value => root.setOption("split_ratio", value / 100)
        }

        Repeater {
            model: [
                { key: "focus_follows_pointer", label: "Focus follows the pointer" },
                { key: "single_monocle", label: "Use monocle for a single tiled window" },
                { key: "gapless_monocle", label: "Remove gaps in monocle" },
                { key: "borderless_monocle", label: "Remove borders in monocle" }
            ]

            delegate: Components.SettingsToggle {
                required property var modelData
                width: parent.width
                label: modelData.label
                checked: root.draft[modelData.key] === true
                onToggled: value => root.setOption(modelData.key, value)
            }
        }
    }
}
