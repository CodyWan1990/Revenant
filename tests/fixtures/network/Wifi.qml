pragma Singleton

import QtQuick

// Record every call, including a hold and release in the same loading tick.
QtObject {
    readonly property var wifi: null
    readonly property var current: null
    readonly property var networks: []
    readonly property bool on: false
    readonly property bool hardwareEnabled: true
    property var holds: []
    function holdScan(hold) { holds = holds.concat(hold); }
}