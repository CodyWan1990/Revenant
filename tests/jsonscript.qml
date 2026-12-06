import QtQuick
import Quickshell
import "lib" as Lib
import "services" as Services

ShellRoot {
    id: root
    property bool reportedFailure: false

    Lib.JsonScript {
        id: worker
        script: "system/user-widgets.py"
        onFailed: (message, operation) => {
            root.reportedFailure = operation === "check";
        }
        onSucceeded: (result, operation) => {
            if (root.reportedFailure && operation === "list" && Array.isArray(result.widgets))
                console.warn("RESULT: all JsonScript tests passed");
            else
                console.warn("RESULT: JsonScript deferred action ran out of order");
        }
    }

    Component.onCompleted: {
        if (!worker.run("check", [Services.Paths.configDir + "/missing"])
                || !worker.defer("list") || worker.run("list") || worker.defer("check"))
            console.warn("RESULT: JsonScript did not reserve its pending action");
    }

    Timer {
        running: true
        interval: 10000
        onTriggered: console.warn("RESULT: JsonScript never dispatched the deferred action")
    }
}
