import QtQuick
import Quickshell.Services.UPower
import "../../../services" as Services
import "../../../services/power" as Power
import "../../../components" as Components
import "../../../components/settings" as SettingsUi

/// Settings → Screen & power: machine profiles, system suspend, and X11 displays.
SettingsUi.SettingsPage {
    id: root
    anchors.fill: parent
    horizontalPadding: 24

    readonly property var v: Services.Session.values
    readonly property bool dpms: v.DPMS === "on"

    property bool loaded: false
    readonly property bool watching: loaded && pageShown
    onWatchingChanged: {
        Services.PowerProfile.watch(watching);
        Power.SleepPolicy.setPageShown(watching);
    }
    Component.onCompleted: loaded = true
    Component.onDestruction: {
        if (watching) {
            Services.PowerProfile.watch(false);
            Power.SleepPolicy.setPageShown(false);
        }
    }

    readonly property var battery: Power.SleepPolicy.battery
    readonly property var policyStatus: Power.SleepPolicy.status
    readonly property var sleepChoices: [
        { id: "default", name: "System default" }, { id: "never", name: "Never" }
    ]

    function sleepStatusText(): string {
        if (Power.SleepPolicy.error) return Power.SleepPolicy.error;
        if (!policyStatus) return "Checking sleep controls…";
        if (!policyStatus.active) return "Sleep policy is unavailable outside an active local X11 session.";
        if (!policyStatus.sourceVerified) return "Could not verify the power source; no idle policy is applied.";
        if (!Power.SleepPolicy.inhibitIdle) return "System default: Revenant leaves idle sleep to logind on this power source.";
        return policyStatus.idleHeld ? "Logind’s automatic idle action is inhibited."
            : policyStatus.idleError || "Logind’s automatic idle action could not be inhibited.";
    }

    /// Usual display idle times in minutes; 0 = Never.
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
        title: "Machine power profile"
        description: "Sets the system-wide power profile. The bar’s Power profile widget uses the same setting."

        Components.StatusLine {
            kind: "info"
            text: Services.PowerProfile.profile === "unavailable" ? "No confirmed machine power profile."
                : !Services.PowerProfile.profile ? "Checking available power profiles…"
                : "Current profile: " + Services.PowerProfile.nameOf(Services.PowerProfile.profile)
        }
        Components.SegmentedControl {
            objectName: "powerProfileChoice"
            visible: count > 0
            model: Services.PowerProfile.availableProfiles
            valueRole: "id"; textRole: "name"
            currentValue: Services.PowerProfile.profile
            stepFromValue: Services.PowerProfile.requested
            onSelected: id => Services.PowerProfile.set(id)
        }
        Components.StatusLine { kind: "info"; text: Services.PowerProfile.pendingText }
        Components.StatusLine { kind: "error"; text: Services.PowerProfile.error }
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        title: "System sleep"
        description: "Controls system sleep, not just the monitors. Never blocks logind’s automatic idle action only; "
            + "it does not block manual, lid-triggered or critical-battery sleep."

        Components.StatusLine {
            kind: "info"
            text: Power.SleepPolicy.source === "unknown" ? "Power source unknown"
                : Power.SleepPolicy.source === "battery" ? "On battery power" : "On AC power"
        }
        Components.StatusLine {
            kind: "info"
            text: root.battery ? Math.round(root.battery.percentage * 100) + "% · "
                + UPowerDeviceState.toString(root.battery.state) : ""
        }
        SettingsUi.OptionRow {
            title: "On AC power"
            enabled: Services.Settings.ready
            Components.SegmentedControl {
                objectName: "acSleepChoice"
                model: root.sleepChoices
                valueRole: "id"; textRole: "name"
                currentValue: Power.SleepPolicy.neverOnAc ? "never" : "default"
                onSelected: value => Services.Settings.idleAcMinutes = value === "never" ? 0 : -1
            }
        }
        SettingsUi.OptionRow {
            visible: Power.SleepPolicy.hasBattery
            title: "On battery power"
            enabled: Services.Settings.ready
            Components.SegmentedControl {
                objectName: "batterySleepChoice"
                model: root.sleepChoices
                valueRole: "id"; textRole: "name"
                currentValue: Power.SleepPolicy.neverOnBattery ? "never" : "default"
                onSelected: value => Services.Settings.idleBatteryMinutes = value === "never" ? 0 : -1
            }
        }
        Components.StatusLine {
            kind: Power.SleepPolicy.error || root.policyStatus?.idleError ? "error" : "info"
            text: root.sleepStatusText()
        }
        SettingsUi.OptionRow {
            objectName: "lidChoice"
            visible: Power.SleepPolicy.lidPresent
            title: "When the lid closes"
            description: "Do nothing inhibits logind’s lid switch action while Revenant is running in this session."
            enabled: Services.Settings.ready
            Components.SegmentedControl {
                model: [{ id: "default", name: "System default" }, { id: "ignore", name: "Do nothing" }]
                valueRole: "id"; textRole: "name"
                currentValue: Power.SleepPolicy.lidAction
                onSelected: value => Services.Settings.lidAction = value
            }
        }
        Components.StatusLine {
            kind: root.policyStatus?.lidError ? "error" : "info"
            text: Power.SleepPolicy.lidAction !== "ignore" || !root.policyStatus ? ""
                : root.policyStatus.lidHeld ? "Logind’s lid switch action is inhibited."
                : root.policyStatus.lidError || "The lid switch action is not inhibited."
        }
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        title: "Display idle"
        description: "Controls screen blanking and monitor power saving (DPMS), not computer suspend. "
            + "Full-screen videos and the coffee-cup widget on the bar can keep the display on."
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
