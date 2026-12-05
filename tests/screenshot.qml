import QtQuick
import Quickshell
import "panels" as Panels
import "services" as Services

ShellRoot {
    id: root
    property int failures: 0

    function check(ok, message) {
        console.warn((ok ? "  ok: " : "FAIL: ") + message);
        if (!ok) failures++;
    }

    Panels.ScreenshotSelector {
        id: selector
        Item { id: probe }
    }

    Timer {
        interval: 25
        repeat: true
        running: true
        onTriggered: {
            if (!Services.Settings.ready) return;
            stop();
            Services.Settings.wmBackend = "bspwm";
            selector.visible = true;
            const window = probe.Window.window;
            root.check(!!window && (window.flags & Qt.X11BypassWindowManagerHint) !== 0
                && window.x === 0 && window.y === 0, "BSPWM selector bypasses tiling at the root origin");
            selector.visible = false;
            Services.Settings.wmBackend = "i3";
            root.check(!selector.unmanaged, "i3 uses its global fullscreen rule");
            console.warn(root.failures ? "RESULT: screenshot tests FAILED" : "RESULT: all screenshot tests passed");
        }
    }
}
