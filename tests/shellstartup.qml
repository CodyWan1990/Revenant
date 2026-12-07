import QtQuick
import "." as Local
import "services" as Services

Local.Revenant {
    Timer {
        interval: 100
        running: true
        onTriggered: {
            try {
                Services.Actions.launcher();
                const launcher = Services.Ui.exclusivePanel;
                if (!launcher?.isOpen || typeof launcher.launchApp !== "function")
                    throw new Error("launcher did not open on its first action");
                if (!(launcher.flags & Qt.X11BypassWindowManagerHint))
                    throw new Error("the launcher must request an unmanaged X11 window");
                Services.Actions.launcher();
                Services.Actions.launcher();
                if (Services.Ui.exclusivePanel !== launcher || !launcher.isOpen)
                    throw new Error("launcher instance was not reused");

                Services.Actions.clipimages();
                const clipboard = Services.Ui.exclusivePanel;
                if (!clipboard?.isOpen || clipboard.section !== "images" || launcher.isOpen
                        || clipboard.emojiRequested || clipboard.filteredEmoji.length)
                    throw new Error("image history did not open and replace the launcher");
                Services.Actions.emoji();
                if (Services.Ui.exclusivePanel !== clipboard || clipboard.section !== "emoji")
                    throw new Error("emoji action did not switch the existing clipboard panel");
                console.warn("  ok: unopened panels open on demand and retain their instance");
                console.warn("RESULT: all shell-startup tests passed");
            } catch (error) {
                console.warn("RESULT: shell-startup test failed:", error);
            }
        }
    }
}
