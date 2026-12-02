import QtQuick
import "../../../services" as Services
import "../../../components" as Components
import "../../../components/settings" as SettingsUi
import "../../../lib" as Lib

/// Settings → Network: one page for what used to be four (Overview, Wi-Fi,
/// Connection details, Saved networks), top to bottom in order of use:
///
///   status     online or not, through which connection, the internet
///              check, and the network cable(s)
///   wifi       Wi-Fi on/off (PrimarySwitch), the connected network pinned
///              first, then nearby networks by signal (Services.Wifi; scans
///              only while the page is shown)
///   saved      Saved networks & VPNs (collapsed): every NetworkManager
///              profile, bridges and other virtual links under "Other"
///   details    Troubleshooting (collapsed): each device's state, speed and
///              addresses; addresses, MAC and DNS stay hidden until "Show
///              addresses", which turns off again when Settings closes
///
/// `section` scrolls to one part and opens it when it is collapsed; the old
/// page ids map onto them (SettingsTabs.aliases: network_overview → status,
/// wifi, network_details → details, connections → saved).
/// Details and saved profiles come from scripts/system/network.py (nmcli).
/// Changing a system-wide profile may ask for your password (polkit).
SettingsUi.SettingsPage {
    id: root
    anchors.fill: parent
    horizontalPadding: 24

    // ─── Sections ───
    property string section: ""
    onSectionChanged: if (section !== "") Qt.callLater(showSection)

    function sectionItem(id) {
        return ({ status: statusCard, wifi: wifiSwitch.visible ? wifiSwitch : statusCard,
                  saved: savedCard, details: detailsCard })[id] ?? null;
    }
    /// Lists fill in after the page opens (scan results, nmcli), moving the
    /// part down; for a moment after a jump the page keeps it in view.
    property string shownSection: ""
    function showSection() {
        const target = sectionItem(section);
        shownSection = section;
        section = "";
        if (!target) return;
        if (target.collapsible && !target.expanded) target.toggle();
        entryItem = target;
        sectionHold.restart();
        Qt.callLater(scrollToSection);
    }
    function scrollToSection() {
        const target = sectionItem(shownSection);
        if (target)
            contentY = Math.max(0, Math.min(target.y - verticalPadding, contentHeight - height));
    }
    Timer { id: sectionHold; interval: 2000 }
    onContentHeightChanged: if (sectionHold.running) Qt.callLater(scrollToSection)

    // ─── Details (status header, Troubleshooting) ───
    property var devices: []
    property string connectivity: ""
    property string detailsMessage: ""
    property bool showAll: false

    /// Called by SettingsWindow when it closes.
    function windowClosed() { showAll = false; }

    readonly property var wiredDevices: devices.filter(d => d.type === "ethernet")
    readonly property var activeDevices: devices.filter(d => d.state.startsWith("connected"))

    function kindName(type) { return ({ ethernet: "Network cable", wifi: "Wi-Fi" })[type] ?? type; }
    function hidden(value) { return showAll ? value : "Hidden"; }
    function detailRows(device) {
        const out = [
            { label: "Status", value: device.state + (device.connection ? " · " + device.connection : "") },
            { label: "Speed", value: Services.Fmt.linkSpeed(device.speed) }
        ];
        const secret = [
            ["IP address", device.ip4.join(", ")], ["Router", device.gateway4], ["DNS servers", device.dns4.join(", ")],
            ["IPv6 address", device.ip6.join(", ")], ["IPv6 router", device.gateway6], ["IPv6 DNS", device.dns6.join(", ")],
            ["Hardware (MAC)", device.mac]
        ];
        for (const [label, value] of secret) out.push({ label: label, value: value, secret: true });
        return out.filter(row => row.value);
    }

    /// "Through the network cable (1 Gb/s)." / "Through the Wi-Fi network "Home"."
    /// Only uplinks and VPNs: bridges (virbr0, docker0) and the like are left out.
    readonly property var viaDeviceTypes: ["ethernet", "wifi", "gsm", "bt", "wireguard", "tun", "vpn"]
    readonly property string via: {
        const parts = [];
        for (const d of activeDevices) {
            if (!viaDeviceTypes.includes(d.type)) continue;
            if (d.type === "ethernet") {
                const speed = Services.Fmt.linkSpeed(d.speed);
                parts.push("the network cable" + (speed ? " (" + speed + ")" : ""));
            } else if (d.type === "wifi") {
                parts.push("the Wi-Fi network \"" + (Services.Wifi.current?.name ?? d.connection) + "\"");
            } else if (d.connection) {
                parts.push(d.connection);
            }
        }
        return parts.length ? "Through " + parts.join(" and ") + "." : "";
    }
    readonly property var check: ({
        full: { title: "You're online", kind: "ok", text: "The internet is reachable." },
        limited: { title: "Connected, but no internet", kind: "warn",
                   text: "Connected to the network, but the internet can't be reached. Try restarting your router." },
        portal: { title: "Sign-in needed", kind: "warn",
                  text: "This network wants you to sign in first (as in a hotel or café). Open a web page to see its sign-in page." },
        none: { title: "You're offline", kind: "error",
                text: Services.Wifi.wifi ? "Plug in a network cable, or turn Wi-Fi on and pick a network below."
                                         : "Plug in a network cable to get online." },
        unknown: { title: "Couldn't check", kind: "info", text: "Couldn't check whether the internet is reachable." }
    })[connectivity] ?? { title: "Checking…", kind: "loading", text: "" }

    // Keep it current while shown (cable plugged, DHCP lease, …).
    Timer { interval: 5000; repeat: true; running: root.watching; onTriggered: details.run("details") }

    Lib.JsonScript {
        id: details
        script: "system/network.py"
        fallbackError: "Could not read the network details."
        onFailed: message => root.detailsMessage = message
        onSucceeded: result => {
            root.devices = result.devices;
            root.connectivity = result.connectivity;
            root.detailsMessage = "";
        }
    }

    // ─── Saved networks & VPNs ───
    property var connections: []
    property string savedMessage: ""
    property string savedMessageKind: "ok"
    readonly property bool busy: saved.running || queued !== null

    /// A click that lands during the background refresh would be refused
    /// (one nmcli run at a time), so it waits here and runs right after.
    property var queued: null
    function run(operation, args = []) {
        if (saved.run(operation, args)) savedMessage = "";
        else queued = { operation: operation, args: args };
    }
    function runQueued() {
        if (!queued) return;
        const next = queued;
        queued = null;
        run(next.operation, next.args);
    }

    /// Kinds that carry the computer's own way out (a VPN or a bridge such
    /// as libvirt's virbr0 rides on top of one, so it doesn't count).
    readonly property var uplinkTypes: ["Ethernet", "Wi-Fi", "Mobile", "Bluetooth"]
    function isUplink(c) { return uplinkTypes.includes(c.type); }
    /// Disconnecting `c` would leave no active uplink: that asks first.
    function isLastLink(c) {
        return c.active && isUplink(c) && connections.filter(o => o.active && isUplink(o)).length === 1;
    }
    /// What people pick themselves (uplinks and VPNs) vs. virtual links other
    /// programs made (bridges, bonds, tunnels), which go under "Other".
    function isOther(c) { return !isUplink(c) && c.type !== "VPN"; }
    readonly property var mainConnections: connections.filter(c => !isOther(c))
    readonly property var otherConnections: connections.filter(c => isOther(c))

    Timer {
        interval: 5000; repeat: true
        running: root.watching && savedCard.expanded && !root.busy
        onTriggered: saved.run("connections")
    }

    Lib.JsonScript {
        id: saved
        script: "system/network.py"
        fallbackError: "Could not read or change the saved connections."
        onFailed: message => {
            root.savedMessageKind = "error";
            root.savedMessage = message;
            root.runQueued();
        }
        onSucceeded: (result, operation) => {
            root.connections = result.connections;
            Qt.callLater(root.runQueued);
            root.savedMessageKind = "ok";
            if (operation !== "connections") root.savedMessage = ({
                up: "Connected.", down: "Disconnected.", autoconnect: "Saved.", delete: "Deleted."
            })[operation] ?? "";
        }
    }

    // ─── Background scans: only while the window shows this page ───
    property bool loaded: false
    readonly property bool watching: loaded && pageShown
    // holdScan counts holders, so setHold() takes or releases exactly one.
    property bool holding: false
    function setHold(on) {
        if (on === holding) return;
        holding = on;
        Services.Wifi.holdScan(on);
    }
    onWatchingChanged: {
        setHold(watching);
        if (watching) {
            details.run("details");
            if (savedCard.expanded && !busy) run("connections");
        }
    }
    Component.onCompleted: loaded = true
    Component.onDestruction: setHold(false)

    /// Everything but the connected network (pinned above them), strongest first.
    readonly property var nearby: Services.Wifi.on
        ? Services.Wifi.networks.filter(n => !n.connected).sort((a, b) => b.signalStrength - a.signalStrength)
        : []
    // Rows change their stops when a network connects or a device appears.
    onNearbyChanged: Qt.callLater(refreshStops)

    // ─── Status ───
    Components.Card {
        id: statusCard
        x: root.horizontalPadding
        width: root.rowWidth
        title: root.check.title
        description: root.via

        Components.StatusLine {
            kind: root.detailsMessage ? "error" : root.check.kind
            text: root.detailsMessage || root.check.text
        }
        Repeater {
            model: root.wiredDevices
            SettingsUi.InfoRow {
                required property var modelData
                label: "Network cable"
                value: modelData.state.startsWith("connected")
                    ? "Connected" + (Services.Fmt.linkSpeed(modelData.speed) ? " · " + Services.Fmt.linkSpeed(modelData.speed) : "")
                    : modelData.state === "unavailable" ? "Not plugged in" : modelData.state
            }
        }
    }

    // ─── Wi-Fi ───
    SettingsUi.PrimarySwitch {
        id: wifiSwitch
        x: root.horizontalPadding
        width: root.rowWidth
        visible: !!Services.Wifi.wifi
        label: "Wi-Fi"
        description: !Services.Wifi.hardwareEnabled ? "Turned off by a switch or key on the computer (often Fn + a key with an antenna on it)."
            : Services.Wifi.current ? "Connected to " + Services.Wifi.current.name + "."
            : Services.Wifi.on ? "On, but not connected. Pick a network below." : "Off. Turn it on to see networks nearby."
        checked: Services.Wifi.on
        onToggled: value => Services.Wifi.setOn(value)
    }

    Components.Card {
        x: root.horizontalPadding
        width: root.rowWidth
        visible: !!Services.Wifi.wifi && Services.Wifi.on
        title: "Networks nearby"
        description: !Services.Wifi.current && root.nearby.length === 0 ? "Looking for networks…"
            : "Click a network to join it. A locked one asks for its password once; after that it connects by itself."

        Repeater {
            model: Services.Wifi.current && Services.Wifi.on ? [Services.Wifi.current].concat(root.nearby) : root.nearby
            SettingsUi.WifiNetworkRow {
                required property var modelData
                net: modelData
                wide: true
            }
        }
    }

    // ─── Saved networks & VPNs ───
    Components.Card {
        id: savedCard
        x: root.horizontalPadding
        width: root.rowWidth
        title: "Saved networks & VPNs"
        description: "Networks and VPNs this computer remembers. Turn on Connect automatically to have one connect by itself whenever it's in reach."
        collapsible: true
        expanded: Services.SettingsTabs.recall("network", "saved", false)
        onToggled: open => {
            Services.SettingsTabs.remember("network", "saved", open);
            if (open) root.run("connections");
        }

        Components.StatusLine {
            kind: root.busy ? "loading" : root.savedMessageKind
            text: root.busy ? "Working…" : root.savedMessage
        }
        Repeater {
            model: root.mainConnections
            SettingsUi.SavedConnectionRow {
                required property var modelData
                conn: modelData
                busy: root.busy
                lastLink: root.isLastLink(modelData)
                onRequested: (operation, args) => root.run(operation, args)
            }
        }
        Components.Card {
            visible: root.otherConnections.length > 0
            title: "Other (" + root.otherConnections.length + ")"
            description: "Bridges and virtual links that other programs made (virtual machines, containers). Usually best left alone."
            collapsible: true
            expanded: Services.SettingsTabs.recall("network", "other", false)
            onToggled: open => Services.SettingsTabs.remember("network", "other", open)

            Repeater {
                model: root.otherConnections
                SettingsUi.SavedConnectionRow {
                    required property var modelData
                    conn: modelData
                    busy: root.busy
                    onRequested: (operation, args) => root.run(operation, args)
                }
            }
        }
    }

    // ─── Troubleshooting ───
    Components.Card {
        id: detailsCard
        x: root.horizontalPadding
        width: root.rowWidth
        title: "Troubleshooting"
        description: "Each network device's state, speed and addresses: what someone helping you might ask for."
        collapsible: true
        expanded: Services.SettingsTabs.recall("network", "details", false)
        onToggled: open => Services.SettingsTabs.remember("network", "details", open)

        Components.SettingsToggle {
            width: parent.width
            label: "Show addresses"
            description: "Hidden again when you close Settings."
            checked: root.showAll
            onToggled: value => root.showAll = value
        }

        Repeater {
            model: root.devices

            Column {
                id: deviceDetails
                required property var modelData
                width: parent.width
                spacing: Services.Ui.spaceXs

                SettingsUi.SectionHeader {
                    text: root.kindName(deviceDetails.modelData.type) + "  ·  " + deviceDetails.modelData.device
                    size: Services.Ui.textBodyLarge
                }
                Repeater {
                    model: root.detailRows(deviceDetails.modelData)
                    SettingsUi.InfoRow {
                        required property var modelData
                        label: modelData.label
                        value: modelData.secret ? root.hidden(modelData.value) : modelData.value
                        mono: true
                    }
                }
            }
        }
    }
}
