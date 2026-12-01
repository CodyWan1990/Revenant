pragma Singleton

import QtQuick
import "." as Services
import "../lib" as Lib

/// Own the apply/read-back/save transaction even when Settings unloads its page.
QtObject {
    id: root

    property var snapshot: null
    property string error: ""
    readonly property bool busy: script.running || _readPending
    readonly property bool applying: script.running && script.operation === "set"
    property bool _readPending: false

    function refresh(): void {
        if (!busy) error = "";
        _requestRead();
    }

    function setOption(key: string, checked: bool): void {
        if (busy || typeof snapshot?.values[key] !== "boolean") return;
        error = "";
        script.run("set", [Services.Paths.configDir + "/touchpad.json", snapshot.device, key, checked ? "1" : "0"]);
    }

    function _requestRead(): void {
        _readPending = true;
        Qt.callLater(root._runRead);
    }

    function _runRead(): void {
        if (_readPending && script.run("get")) _readPending = false;
    }

    readonly property Lib.JsonScript script: Lib.JsonScript {
        script: "system/touchpad.py"
        fallbackError: "Could not read or change the touchpad settings."
        onRunningChanged: if (!running && root._readPending) Qt.callLater(root._runRead)
        onSucceeded: result => { root.snapshot = result; }
        onFailed: (message, operation) => {
            root.snapshot = null;
            root.error = root.error ? root.error + " " + message : message;
            if (operation === "set") root._requestRead();
        }
    }
}