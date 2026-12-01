import QtQuick

/// One step per wheel notch; smooth scrolling may span several events.
WheelHandler {
    id: root
    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
    property real remainder: 0
    property double lastDeltaAt: 0
    signal stepped(string direction)

    function feed(delta, now) {
        if (!enabled || !delta) return;
        if (now - lastDeltaAt >= 300 || now < lastDeltaAt || remainder * delta < 0)
            remainder = 0;
        lastDeltaAt = now;
        remainder += delta;
        while (Math.abs(remainder) >= 120) {
            const up = remainder > 0;
            remainder += up ? -120 : 120;
            stepped(up ? "up" : "down");
        }
    }

    onEnabledChanged: if (!enabled) remainder = 0
    onWheel: event => root.feed(event.angleDelta.y, Date.now())
}