import QtQuick
import Quickshell
import Quickshell.Io
import "panels" as Panels
import "services" as Services

ShellRoot {
    id: root
    readonly property string capture: Services.Paths.runtimeDir + "/selector-test.ppm"

    Panels.ScreenshotSelector { id: selector }
    Process {
        command: ["sh", "-c", "printf 'P6\\n4 2\\n255\\nabcdefghijklmnopqrstuvwx' > \"$1\"", "sh", root.capture]
        running: true
        onExited: selector.openCapture(root.capture, "", "")
    }
    Timer {
        interval: 25
        repeat: true
        running: true
        onTriggered: {
            if (!selector.visible) return;
            stop();
            if (!(selector.flags & Qt.X11BypassWindowManagerHint) || selector.x !== 0 || selector.y !== 0
                    || selector.rootWidth !== 4 || selector.rootHeight !== 2) {
                console.warn("RESULT: screenshot tests FAILED: unmanaged selector did not cover the capture at the root origin");
                return;
            }
            console.warn("  ok: the unmanaged selector covers the capture at the root origin");
            selector.cancel();
            if (selector.visible || selector.isOpen || selector.source) {
                console.warn("RESULT: screenshot tests FAILED: cancel did not clear the capture");
                return;
            }
            console.warn("  ok: cancelling closes the selector and clears its capture");
            console.warn("RESULT: all screenshot tests passed");
        }
    }
}
