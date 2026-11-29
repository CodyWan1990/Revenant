import QtQuick
import Quickshell
import Quickshell.Io
import "panels/settings/pages" as Pages
import "services" as Services

/// Regression test for Settings → Network (NetworkPage: status, Saved
/// networks & VPNs, Troubleshooting) with the canned nmcli from tests/bin
/// (the real network is never read or changed): the old page ids open the
/// right part; private values stay hidden until "Show addresses", which the
/// window closing turns off; terse fields with escaped colons parse;
/// bridges go under "Other"; delete asks first (ConfirmButton), and so does
/// disconnecting the last link. Run with scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: root
    property int failures: 0
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }

    FloatingWindow {
        implicitWidth: 900; implicitHeight: 900
        // pageShown false: no Wi-Fi scan and no polling during the test.
        Pages.NetworkPage { id: page; width: 900; height: 900; pageShown: false }
    }
    // Read on demand only. A watchChanges reload is asynchronous: when one was
    // still running as logged() asked, text() returned the file from before
    // the last nmcli call (the "second click deletes" flake under load).
    FileView { id: log; path: Quickshell.env("HOME") + "/nmcli.log"; blockLoading: true; blockAllReads: true }
    function logged() { log.reload(); log.waitForJob(); return log.text(); }

    function texts(item) {
        let out = [];
        if (item.text !== undefined && item.visible !== false) out.push(String(item.text));
        for (const child of item.children ?? []) out = out.concat(texts(child));
        return out;
    }

    function named(item, name) {
        let out = item.objectName === name ? [item] : [];
        for (const child of item.children ?? []) out = out.concat(named(child, name));
        return out;
    }
    property var deleteButton: null

    property int step: 0
    function advance() {
        switch (step) {
        case 0: {
            const tabs = Services.SettingsTabs;
            check(tabs.pageById("network")?.source === "settings/pages/NetworkPage.qml", "Network is one page");
            check(["network_overview", "wifi", "network_details", "connections"].every(id => !tabs.pageById(id)),
                  "the old Network pages are gone from the sidebar");
            check(tabs.aliases.network_overview.section === "status" && tabs.aliases.wifi.section === "wifi"
                  && tabs.aliases.network_details.section === "details" && tabs.aliases.connections.section === "saved"
                  && ["network_overview", "wifi", "network_details", "connections"].every(id => tabs.aliases[id].page === "network"),
                  "the old ids open their part of the Network page");
            check(page.connections.length === 0, "saved networks are not read while their card is collapsed");
            page.section = "saved";   // what `settingsPage connections` sets
            break;
        }
        case 1: {
            if (page.devices.length === 0 || page.connections.length === 0) return false;
            check(page.section === "" && page.shownSection === "saved", "the section is taken (so the same id works twice)");
            check(named(page, "delete").some(b => b.visible), "opening the saved section expands its card");
            page.section = "details";
            check(page.devices.length === 1 && page.devices[0].device === "eth0", "loopback is left out of the devices");
            check(page.connectivity === "full", "the internet check is read");
            const shown = texts(page).join("\n");
            check(!shown.includes("192.0.2.10") && !shown.includes("AA:BB:CC"), "addresses and MAC are hidden by default");
            check(shown.includes("1 Gb/s"), "non-private details still show, the speed through Fmt.linkSpeed");
            check(Services.Fmt.linkSpeed("1000 Mb/s") === "1 Gb/s" && Services.Fmt.linkSpeed(2500) === "2.5 Gb/s"
                  && Services.Fmt.linkSpeed(100) === "100 Mb/s" && Services.Fmt.linkSpeed("100 Mb/s") === "100 Mb/s",
                  "link speeds read the same from nmcli text and from a number");
            check(Services.Fmt.linkSpeed("unknown") === "" && Services.Fmt.linkSpeed(0) === "" && Services.Fmt.linkSpeed(undefined) === "",
                  "an unknown speed is empty");
            break;
        }
        case 2: {
            const shown = texts(page).join("\n");
            check(shown.includes("Hardware (MAC)") && !shown.includes("AA:BB:CC"), "Troubleshooting opens with the MAC hidden");
            page.showAll = true;
            break;
        }
        case 3: {
            const shown = texts(page).join("\n");
            check(shown.includes("192.0.2.10/24") && shown.includes("AA:BB:CC:DD:EE:FF"), "Show all reveals them");
            page.windowClosed();
            check(!page.showAll, "closing Settings turns Show all off");
            const names = page.connections.map(c => c.name);
            check(names.includes("Cafe: guest"), "an escaped colon in a name parses");
            check(!names.includes("lo"), "loopback is not a saved connection");
            check(page.connections.find(c => c.name === "Work VPN")?.type === "VPN", "VPN profiles are labelled");
            check(page.otherConnections.map(c => c.name).join() === "virbr0"
                  && !page.mainConnections.some(c => c.name === "virbr0"), "bridges go under Other");
            page.run("autoconnect", ["22222222-2222-2222-2222-222222222222", "no"]);
            break;
        }
        case 4:
            if (page.busy) return false;
            check(logged().includes("connection modify uuid 22222222-2222-2222-2222-222222222222 connection.autoconnect no"),
                  "the auto-connect switch modifies that profile");
            const wired = page.connections.find(c => c.name === "Wired one");
            const cafe = page.connections.find(c => c.name.startsWith("Cafe"));
            check(page.isLastLink(wired) && !page.isLastLink(cafe), "only the one active uplink counts as the last link");
            check(!page.isLastLink({ name: "virbr0", type: "Bridge", active: true }), "a bridge is never the last link");
            const deletes = named(page, "delete");
            const disconnects = named(page, "disconnect").filter(b => b.visible);
            check(deletes.length === page.connections.length, "every saved network has a Delete");
            check(disconnects.length === 1, "disconnecting the last link asks first");
            deleteButton = deletes.find(b => b.question.includes("Work VPN")) ?? null;
            deleteButton.keyActivate();   // first press arms
            check(deleteButton.armed && !logged().includes("delete"), "one press does not delete");
            deleteButton.keyAdjust(-1);
            deleteButton.keyActivate();   // confirm
            break;
        case 5:
            if (page.busy) return false;
            check(logged().includes("connection delete uuid 33333333-3333-3333-3333-333333333333"), "confirming deletes (log: " + logged().replace(/\n/g, " / ") + " msg: " + page.savedMessage + ")");
            check(!deleteButton.armed, "and the confirmation resets");
            console.warn(failures === 0 ? "RESULT: all network tests passed"
                                        : "RESULT: " + failures + " network test(s) FAILED");
            poll.stop();
            return true;
        }
        step++;
        return true;
    }

    Timer {
        id: poll
        interval: 150
        repeat: true
        running: true
        property int ticks: 0
        onTriggered: {
            if (++ticks > 150) { console.warn("RESULT: network tests FAILED — timed out at step " + root.step); stop(); return; }
            try { root.advance(); }
            catch (error) { console.warn("RESULT: network tests FAILED with " + error); stop(); }
        }
    }
}
