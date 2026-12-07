//@ pragma UseQApplication
import QtQuick
import Quickshell
import "components" as Components
import "panels" as Panels
import "services" as Services

ShellRoot {
    id: root
    property int failures: 0
    property int step: 0

    Panels.SettingsWindow { id: win; pageId: "about" }
    Components.OverlayPanel { id: sibling }
    Components.OverlayPanel { id: nextSibling }

    function check(condition, message) {
        if (condition) console.warn("  ok: " + message);
        else { failures++; console.warn("FAIL: " + message); }
    }

    Timer {
        interval: 240
        running: true
        repeat: true
        onTriggered: {
            switch (root.step++) {
            case 0:
                win.openPage("wallpapers");
                win.width = 540;
                win.height = 420;
                break;
            case 1:
                root.check(win.title === Services.Paths.shellName + "-settings" && !win.closeOnFocusLoss,
                    "Settings has a distinct title and remains open on focus loss");
                root.check(win.loadedPage?.pageShown && win.pageId === "theme" && win.loadedPage?.tab === "wallpapers",
                    "opening loads the routed page and section");
                root.check(win.surface.width === win.width && win.surface.height === win.height
                    && win.loadedPage.width > 0 && win.loadedPage.width < win.width,
                    "the surface and Loader fit the window's actual allocation");
                sibling.open();
                break;
            case 2:
                root.check(win.isOpen && win.loadedPage?.pageShown && Services.Ui.exclusivePanel === sibling,
                    "opening a transient overlay leaves Settings open");
                nextSibling.open();
                root.check(!sibling.isOpen && nextSibling.isOpen && nextSibling.closeOnFocusLoss
                    && (nextSibling.flags & Qt.X11BypassWindowManagerHint), "unmanaged overlays still replace one another");
                win.openPage("about");
                break;
            case 3:
                root.check(win.isOpen && win.loadedPage?.pageShown && win.pageId === "about",
                    "routing works while Settings is open and another overlay is present");
                win.visible = false; // offscreen equivalent of the backing window hiding after WM close
                break;
            case 4:
                root.check(!win.isOpen && !win.visible && !win.loadedPage?.pageShown && nextSibling.isOpen,
                    "hiding the window closes Settings logically without closing the overlay");
                win.openPage("colours");
                break;
            case 5: {
                root.check(win.isOpen && win.visible && win.loadedPage?.pageShown && win.loadedPage?.tab === "colours",
                    "Settings can reopen at a different section after hiding");
                const find = item => {
                    if (item.objectName === "settingsCloseButton") return item;
                    for (const child of item.children) {
                        const hit = find(child);
                        if (hit) return hit;
                    }
                    return null;
                };
                const button = find(win.surface);
                root.check(button?.visible, "the close button is visible in the tiled header");
                button?.clicked();
                break;
            }
            case 6:
                root.check(!win.isOpen && !win.visible && !win.loadedPage?.pageShown,
                    "the close button closes and hides Settings");
                stop();
                console.warn(root.failures === 0 ? "RESULT: all tiled Settings tests passed"
                                                : "RESULT: tiled Settings tests FAILED");
            }
        }
    }
}
