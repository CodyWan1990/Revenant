import QtQuick
import Quickshell
import "components/settings" as SettingsUi

/// Regression test for the Wi-Fi and Bluetooth list rows (bar dropdown and
/// Settings): a click anywhere on a row, or Enter, only does the row's safe
/// action (connect / pair), so it never disconnects a connected network or
/// device; only the explicit Disconnect button does, which the Settings
/// keyboard cursor reaches as the row's second stop, like Forget (it asks
/// first). When Wi-Fi is the only uplink, Disconnect asks first too, by
/// mouse and by keyboard. Fake networks and
/// devices log their calls, so nothing real is touched. Run with
/// scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: root
    property int failures: 0
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }

    component FakeNet: QtObject {
        property string name: "net"
        property bool connected: false
        property bool known: true
        property bool stateChanging: false
        property int state: 0
        property int security: 0
        property real signalStrength: 0.8
        property var calls: []
        function connect() { calls = calls.concat("connect"); }
        function disconnect() { calls = calls.concat("disconnect"); }
        function forget() { calls = calls.concat("forget"); }
    }
    component FakeDev: QtObject {
        property string name: "dev"
        property string address: "00:11:22:33:44:55"
        property bool connected: false
        property bool paired: true
        property bool pairing: false
        property int state: 0
        property bool batteryAvailable: false
        property real battery: 0
        property bool trusted: true
        property var calls: []
        function connect() { calls = calls.concat("connect"); }
        function disconnect() { calls = calls.concat("disconnect"); }
        function pair() { calls = calls.concat("pair"); }
        function forget() { calls = calls.concat("forget"); }
    }

    FakeNet { id: netOn; name: "home"; connected: true }
    FakeNet { id: netOff; name: "cafe" }
    FakeNet { id: netLast; name: "only"; connected: true }
    FakeDev { id: devOn; name: "headset"; connected: true }
    FakeDev { id: devOff; name: "mouse" }

    FloatingWindow {
        implicitWidth: 400; implicitHeight: 250
        Column {
            width: 400
            SettingsUi.WifiNetworkRow { id: wifiOn; net: netOn; lastLink: false }
            SettingsUi.WifiNetworkRow { id: wifiLast; net: netLast; wide: true; lastLink: true }
            SettingsUi.WifiNetworkRow { id: wifiOff; net: netOff; wide: true }
            SettingsUi.BluetoothDeviceRow { id: btOn; dev: devOn }
            SettingsUi.BluetoothDeviceRow { id: btOff; dev: devOff; wide: true }
        }
    }

    function named(item, name) {
        let out = item.objectName === name ? [item] : [];
        for (const child of item.children ?? []) out = out.concat(named(child, name));
        return out;
    }
    function clickRow(row) { named(row, "rowArea")[0].clicked(null); }
    function clickButton(row) { named(row, "toggleButton")[0].clicked(); }

    Component.onCompleted: Qt.callLater(run)
    function run() {
        try {
            for (const [row, fake, what] of [[wifiOn, netOn, "Wi-Fi network"], [btOn, devOn, "Bluetooth device"]]) {
                clickRow(row);
                row.activateAt(0);
                check(fake.calls.length === 0, "a click or Enter on a connected " + what + " does nothing (" + fake.calls + ")");
                clickButton(row);
                check(fake.calls.join() === "disconnect", "its Disconnect button disconnects (" + fake.calls + ")");
                check(row.stops.join() === "row,toggle", "the keyboard reaches a connected " + what + "'s Disconnect (" + row.stops + ")");
                row.activateAt(1);
                check(fake.calls.join() === "disconnect,disconnect", "and Enter on it disconnects (" + fake.calls + ")");
            }
            {
                const confirm = named(wifiLast, "disconnectButton")[0];
                check(!named(wifiLast, "toggleButton")[0].visible && confirm.visible,
                      "the only uplink's Disconnect is a confirm button");
                clickRow(wifiLast);
                wifiLast.activateAt(0);
                check(netLast.calls.length === 0, "a click or Enter on the only uplink does nothing (" + netLast.calls + ")");
                confirm.arm();
                check(confirm.armed && netLast.calls.length === 0, "a click on its Disconnect only asks");
                confirm.disarm();
                check(wifiLast.stops.join() === "row,toggle", "the keyboard reaches it (" + wifiLast.stops + ")");
                wifiLast.cursorIndex = 1;
                check(confirm.cursor, "the cursor shows on the confirm button");
                wifiLast.activateAt(1);
                check(confirm.armed && netLast.calls.length === 0, "Enter on it only asks");
                wifiLast.adjustAt(1, -1);
                wifiLast.activateAt(1);
                check(netLast.calls.join() === "disconnect", "Left, then Enter, disconnects (" + netLast.calls + ")");
                wifiLast.cursorIndex = -1;
            }
            for (const [row, fake, what] of [[wifiOff, netOff, "Wi-Fi network"], [btOff, devOff, "Bluetooth device"]]) {
                clickRow(row);
                check(fake.calls.join() === "connect", "a click on a saved " + what + " connects (" + fake.calls + ")");
                row.activateAt(0);
                check(fake.calls.join() === "connect,connect", "and so does Enter (" + fake.calls + ")");
                check(row.stops.join() === "row,forget", "a saved " + what + "'s Forget is a stop (" + row.stops + ")");
                const forget = named(row, "forgetButton")[0];
                row.cursorIndex = 1;
                row.activateAt(1);
                check(forget.cursor && forget.armed && fake.calls.join() === "connect,connect", "Enter on Forget only asks");
                row.adjustAt(1, -1);
                row.activateAt(1);
                check(fake.calls.join() === "connect,connect,forget", "Left, then Enter, forgets (" + fake.calls + ")");
                row.activateAt(1);
                row.cursorIndex = 0;
                check(!forget.armed, "the question goes away when the cursor leaves Forget");
            }
        } catch (error) {
            console.warn("FAIL: " + error);
            failures++;
        }
        console.warn(failures === 0 ? "RESULT: all row-action tests passed"
                                    : "RESULT: " + failures + " row-action test(s) FAILED");
    }
}
