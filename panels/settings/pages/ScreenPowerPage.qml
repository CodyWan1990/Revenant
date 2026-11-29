import QtQuick
import "../../../services" as Services
import "../../../components" as Components
import "../../../components/settings" as SettingsUi

/// Settings → Screen & power: X screen blanking (xset s) and monitor power
/// saving (DPMS), via Services.Session — saved per machine and re-applied at
/// every X login. Fullscreen video and the bar's keep-awake toggle can still
/// hold the screen on.
SettingsUi.SettingsPage {
    id: root
    anchors.fill: parent
    horizontalPadding: 24

    readonly property var v: Services.Session.values
    readonly property bool dpms: v.DPMS === "on"

    /// Usual idle times in minutes; 0 = Never.
    readonly property var minuteChoices: [
        { value: 0, label: "Never" }, { value: 1, label: "1 min" }, { value: 5, label: "5 min" },
        { value: 10, label: "10 min" }, { value: 15, label: "15 min" }, { value: 30, label: "30 min" },
        { value: 60, label: "1 h" }
    ]

    /// One line for what happens when you're away, from a values map like
    /// Session.values: "Black at 10 min, off at 15 min."
    function summary(vals) {
        const blank = vals.SCREEN_BLANK_MIN ?? 0;
        const on = vals.DPMS === "on";
        const standby = vals.DPMS_STANDBY_MIN ?? 10;
        const off = vals.DPMS_OFF_MIN ?? 10;
        if (blank === 0 && !on)
            return "The screen stays on.";
        const black = blank > 0 ? "Black at " + blank + " min" : "Never goes black";
        if (!on)
            return black + ", the monitors stay on.";
        const sleep = standby < off ? "starts sleeping at " + standby + " min, fully off at " + off + " min"
            : "off at " + off + " min";
        return black + ", " + sleep + ".";
    }

    /// X refuses DPMS times out of order, so moving one past its neighbour
    /// pushes the neighbour along: standby ≤ suspend ≤ off.
    function setDpms(key, minutes) {
        const order = ["DPMS_STANDBY_MIN", "DPMS_SUSPEND_MIN", "DPMS_OFF_MIN"];
        const at = order.indexOf(key);
        Services.Session.set(key, minutes);
        for (let i = at + 1; i < order.length; i++)
            if ((v[order[i]] ?? 10) < minutes) Services.Session.set(order[i], minutes);
        for (let i = at - 1; i >= 0; i--)
            if ((v[order[i]] ?? 10) > minutes) Services.Session.set(order[i], minutes);
    }

    /// "Turn monitors off after": 0 (Never) turns power saving off; any other
    /// time turns it on with every stage at that time, so the monitor goes
    /// straight to off. The stages card can split them again.
    function setMonitorsOff(minutes) {
        if (minutes <= 0) {
            Services.Session.set("DPMS", "off");
            return;
        }
        Services.Session.set("DPMS", "on");
        for (const key of ["DPMS_STANDBY_MIN", "DPMS_SUSPEND_MIN", "DPMS_OFF_MIN"])
            Services.Session.set(key, minutes);
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        title: "When you're away"
        description: "What the screen does when you haven't touched the mouse or keyboard for a while. "
            + "Full-screen videos, and the coffee-cup widget on the bar, keep it on."
        enabled: Services.Session.ready

        Components.StatusLine {
            objectName: "summaryLine"
            kind: "info"
            text: Services.Session.ready ? root.summary(root.v) : ""
        }

        SettingsUi.PresetChoice {
            objectName: "blankChoice"
            title: "Turn screen black after"
            description: "The picture goes black, but the monitor stays on."
            choices: root.minuteChoices
            from: 0; to: 120; suffix: " min"
            value: root.v.SCREEN_BLANK_MIN ?? 0
            onSelected: value => Services.Session.set("SCREEN_BLANK_MIN", Math.round(value))
        }

        SettingsUi.PresetChoice {
            objectName: "offChoice"
            title: "Turn monitors off after"
            description: "Saves power. Moving the mouse or pressing a key turns them back on."
            choices: root.minuteChoices
            from: 1; to: 120; suffix: " min"
            value: root.dpms ? (root.v.DPMS_OFF_MIN ?? 10) : 0
            onSelected: value => root.setMonitorsOff(Math.round(value))
        }

        Components.StatusLine {
            readonly property int sleepAt: Services.Session.sleepsBeforeBlank(root.v)
            kind: "warn"
            text: sleepAt > 0
                ? "The monitor starts sleeping after " + sleepAt + " min, before the screen would go black, so "
                    + "the black screen never shows. Turn it black sooner, or set that to Never."
                : ""
        }
        Components.StatusLine {
            kind: "error"
            text: Services.Session.error
        }
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        visible: root.dpms
        title: "Advanced: power-saving stages"
        description: "Some monitors power down in steps, each using less power and taking a little longer to wake. "
            + "Each step comes no sooner than the one before it."
        collapsible: true
        expanded: false

        Repeater {
            model: [
                { key: "DPMS_STANDBY_MIN", title: "Standby after", description: "The lightest sleep; wakes almost instantly." },
                { key: "DPMS_SUSPEND_MIN", title: "Deeper sleep after", description: "" },
                { key: "DPMS_OFF_MIN", title: "Fully off after", description: "" }
            ]
            SettingsUi.SliderRow {
                required property var modelData
                title: modelData.title
                description: modelData.description
                from: 1; to: 120; suffix: " min"
                value: root.v[modelData.key] ?? 10
                onMoved: value => root.setDpms(modelData.key, Math.round(value))
            }
        }
    }
}
