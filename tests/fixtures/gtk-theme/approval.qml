//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Io
import "services" as Services
import "panels" as Panels

ShellRoot {
    id: root
    property int step: 0
    property int pauseUntil: 0
    property bool heldReady: false
    readonly property var gtk: Services.PluginCatalog.gtkTheme
    Panels.SettingsWindow { id: window; closeOnFocusLoss: false }
    FileView {
        path: Services.Paths.home + "/gtk-held"
        watchChanges: true
        preload: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.heldReady = true
    }
    FileView { id: release; path: Services.Paths.home + "/gtk-release" }
    FileView {
        path: Services.Paths.home + "/gtk-record-held"
        watchChanges: true
        preload: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.recordReady = true
    }
    property bool recordReady: false
    FileView { id: releaseRecord; path: Services.Paths.home + "/gtk-record-release" }
    Component.onCompleted: window.openPage("plugins")

    function find(item, name) {
        if (!item) return null;
        if (item.objectName === name) return item;
        for (const child of item.children ?? []) {
            const found = find(child, name);
            if (found) return found;
        }
        return null;
    }

    function check(ok, message) {
        if (!ok) {
            timer.stop();
            console.warn("RESULT: failed: " + message);
        }
        return ok;
    }

    Timer {
        id: timer
        interval: 80
        repeat: true
        running: true
        property int ticks: 0
        onTriggered: {
            if (!root.check(++ticks < 140, "timed out at step " + root.step + ": " + root.gtk.status)) return;
            if (!Services.Settings.ready || !window.loadedPage || Services.Theme.loading || ticks < root.pauseUntil) return;
            const toggle = root.find(window.loadedPage, "gtkThemeToggle");
            if (!toggle) return;
            if (root.step === 0) {
                const review = root.find(window.loadedPage, "gtkThemeReview");
                if (!root.check(!toggle.checked && review?.visible, "GTK Theme did not default off with review available")) return;
                review.clicked();
                root.step++;
            } else if (root.step === 1 && root.gtk.reviewPlan) {
                const enable = root.find(window.loadedPage, "gtkThemeEnable");
                if (!root.check(!toggle.checked && enable?.visible && enable.text === "Enable GTK Theme"
                                && !root.find(window.loadedPage, "gtkThemeConfirm"),
                                "review must offer one named enable action without opt-in")) return;
                console.warn("GTK fixture: reviewed");
                enable.clicked();
                // This Apply is deliberately before saved consent is acknowledged.
                Services.Theme.apply("gtk-before-save");
                root.step++;
            } else if (root.step === 2 && root.gtk.permission) {
                if (!root.check(JSON.stringify(Services.Settings.themeHooksDisabled) === '["qt","kde"]',
                                "enabling GTK changed hook policy")) return;
                console.warn("GTK fixture: consent persisted");
                Services.Theme.reapplyExternals();
                root.pauseUntil = ticks + 6;
                root.step++;
            } else if (root.step === 3) {
                if (!root.check(!root.gtk.outcome && !root.gtk.busy, "review, confirmation, early apply or reapply published")) return;
                Services.Theme.apply("gtk-superseded");
                root.step++;
            } else if (root.step === 4 && root.heldReady) {
                if (!root.check(root.gtk.busy, "first apply was not held")) return;
                Services.Theme.apply("gtk-queued");
                Services.Theme.apply("gtk-approved");
                release.setText("release\n");
                root.step++;
            } else if (root.step === 5 && root.gtk.outcome.startsWith("GTK3 selection verified:")) {
                Services.Theme.apply("gtk-record-held");
                root.step++;
            } else if (root.step === 6 && root.recordReady) {
                if (!root.check(root.gtk.busy && toggle.checked, "expected an enabled apply holding a recovery record")) return;
                toggle.toggled(false);
                if (!root.check(!root.gtk.permission, "live consent survived opt-out")) return;
                releaseRecord.setText("release\n");
                Services.Theme.apply("gtk-after-off");
                root.step++;
            } else if (root.step === 7 && !root.gtk.busy) {
                if (!root.check(root.gtk.outcome.includes("Live gtk-signal permission was withdrawn"), root.gtk.outcome)) return;
                console.warn("GTK fixture: " + root.gtk.outcome);
                root.step++;
            } else if (root.step === 8 && Services.Settings.savedGtkTheme === '{"enabled":false}') {
                if (!root.check(!toggle.checked && !root.gtk.permission && !root.gtk.busy, "GTK Theme still on after disabling")) return;
                console.warn("RESULT: all GTK Settings approval tests passed");
                timer.stop();
            }
        }
    }
}
