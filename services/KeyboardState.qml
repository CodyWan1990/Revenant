pragma Singleton

import QtQuick
import "../lib" as Lib

/// X11 keyboard readings shared by all live Keyboard widgets.
QtObject {
    id: root

    property string layout: ""
    property bool caps: false
    property bool num: false
    property bool ready: false
    property int viewers: 0
    signal capsToggled()

    function watch(hold) {
        viewers += hold ? 1 : -1;
        if (viewers === 0) ready = false;
    }

    readonly property Lib.PolledProcess locks: Lib.PolledProcess {
        command: ["xset", "q"]
        interval: 1000
        running: root.viewers > 0
        onOutput: text => {
            if (!root.viewers) return;
            const caps = /Caps Lock:\s+on/.test(text);
            const changed = root.ready && caps !== root.caps;
            root.caps = caps;
            root.num = /Num Lock:\s+on/.test(text);
            root.ready = true;
            if (changed) root.capsToggled();
        }
    }

    readonly property Lib.PolledProcess layouts: Lib.PolledProcess {
        command: ["setxkbmap", "-query"]
        interval: 5000
        running: root.viewers > 0
        onOutput: text => {
            const match = text.match(/^layout:\s+(\S+)/m);
            if (match) root.layout = match[1].split(",")[0];
        }
    }
}
