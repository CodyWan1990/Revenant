//@ pragma UseQApplication
import QtQuick
import Quickshell
import Quickshell.Io
import "panels" as Panels
import "services" as Services

ShellRoot {
    id: root
    property int step: 0
    property int failures: 0
    property string initialWorkspaces: ""
    readonly property string options: Services.Paths.home + "/bspwm-fake/config/"

    Panels.SettingsWindow { id: win; closeOnFocusLoss: false }
    FileView { id: gap; path: root.options + "window_gap"; blockAllReads: true; blockWrites: true }
    FileView { id: colour; path: root.options + "focused_border_color"; blockAllReads: true; blockWrites: true }
    FileView { id: disk; path: Services.Paths.settingsPath; blockAllReads: true; printErrors: false }
    FileView { id: state; path: Services.Paths.home + "/bspwm-fake/state.json"; blockAllReads: true; blockWrites: true }

    function check(ok, message) {
        console.warn((ok ? "  ok: " : "FAIL: ") + message);
        if (!ok) failures++;
    }

    function find(item, name) {
        if (item.objectName === name) return item;
        for (const child of item.children ?? []) {
            const found = find(child, name);
            if (found) return found;
        }
        return null;
    }

    function addWorkspace(name, output) {
        find(win.loadedPage, "bspwmWorkspaceName").text = name;
        find(win.loadedPage, "bspwmWorkspaceMonitor").selected(output);
        find(win.loadedPage, "addBspwmWorkspace").keyActivate();
    }

    function editWorkspace(name) {
        const button = find(win.loadedPage, "editBspwmWorkspace:" + name);
        button.keyActivate();
        return button.parent.parent;
    }

    function finish() {
        poll.stop();
        console.warn(failures ? "RESULT: BSPWM settings tests FAILED" : "RESULT: all BSPWM settings tests passed");
    }

    Timer {
        id: poll
        interval: 100
        repeat: true
        running: true
        property int ticks: 0
        onTriggered: {
            if (++ticks > 125) {
                root.check(false, "timed out at step " + root.step);
                root.finish();
                return;
            }
            const settings = Services.Settings;
            const wm = Services.Wm;
            const theme = Services.Theme;
            if (!settings.ready) return;
            switch (root.step) {
            case 0:
                settings.wmBackend = "bspwm";
                win.openPage("bspwm_options");
                break;
            case 1:
                if (!win.loadedPage?.saved) return;
                root.check(win.pageId === "bspwm_options" && !Services.SettingsTabs.pageById("keybinds")
                    && win.loadedPage.saved.window_gap === 10 && win.loadedPage.saved.single_monocle,
                    "BSPWM opens its own options page and reads live values");
                win.loadedPage.setOption("window_gap", 19);
                gap.reload();
                root.check(gap.text().trim() === "10" && win.loadedPage.dirty, "draft edits leave the live session alone");
                root.check(wm.bspwm.applyOptions(win.loadedPage.changes), "the page's apply path starts");
                break;
            case 2:
                if (wm.bspwm.optionsBusy || theme.loading) return;
                gap.reload();
                root.check(gap.text().trim() === "19" && !win.loadedPage.dirty && settings.bspwmOptions.window_gap === 19,
                    "apply changes the live gap and saves the user's choice");
                settings.themeTemplates = ["bspwm"];
                Services.Colors.previewSlug = "nord";
                colour.reload();
                root.check(colour.text().trim() === "#000000", "theme previews leave BSPWM colours alone");
                Services.Colors.previewSlug = "";
                theme.apply("nord");
                break;
            case 3:
                if (!theme.templateResults.bspwm) return;
                colour.reload();
                disk.reload();
                if (JSON.parse(disk.text() || "{}").plugins?.bspwmSettings?.options?.window_gap !== 19) return;
                root.check(colour.text().trim() === "#81a1c1" && theme.templateResults.bspwm.message,
                    "a committed theme applies the live BSPWM palette");
                root.initialWorkspaces = state.text();
                win.openPage("bspwm_workspaces");
                break;
            case 4: {
                const page = win.loadedPage;
                if (win.pageId !== "bspwm_workspaces" || !page?.editable) return;
                const workspace = name => page.workspaces.find(w => w.name === name);
                root.check(workspace("2").output === "DP-1" && workspace("3").output === "DP-0",
                    "the placement editor shows the live desktop assignments");
                page.setOutput(workspace("2"), "DP-0");
                root.check(page.leavesMonitorEmpty, "an edit cannot leave a monitor with no desktop");
                page.setOutput(workspace("3"), "DP-1");
                root.check(page.dirty && !page.leavesMonitorEmpty && wm.bspwm.placeWorkspaces(page.placement),
                    "pending workspace moves apply together");
                break;
            }
            case 5:
                if (wm.bspwm.optionsBusy || win.loadedPage.dirty
                    || wm.workspaces.find(w => w.name === "2")?.output !== "DP-0") return;
                disk.reload();
                if (!JSON.parse(disk.text() || "{}").plugins?.bspwmSettings?.workspacePlacement
                    ?.some(row => row.workspace === "3" && row.output === "DP-1")) return;
                root.check(wm.workspaces.find(w => w.name === "3")?.output === "DP-1",
                    "the existing desktops move and their assignments are saved");
                root.addWorkspace("10", "DP-1");
                break;
            case 6:
                if (wm.bspwm.optionsBusy || !wm.workspaces.some(w => w.name === "10")) return;
                root.check(wm.workspaces.find(w => w.name === "10").output === "DP-1",
                    "the add form creates a numbered workspace on the selected monitor");
                root.addWorkspace("Chat notes", "DP-0");
                break;
            case 7: {
                if (wm.bspwm.optionsBusy || !wm.workspaces.some(w => w.name === "Chat notes")) return;
                root.check(wm.workspaces.find(w => w.name === "Chat notes").output === "DP-0",
                    "the same form creates a named workspace containing a space");
                root.check(wm.workspaces.find(w => w.name === "Chat notes").indexLabel === "Chat notes"
                    && wm.workspaces.find(w => w.name === "10").indexLabel === 10,
                    "number-format bar widgets receive labels for both named and numbered workspaces");
                const page = win.loadedPage;
                page.setOutput(page.workspaces.find(w => w.name === "10"), "DP-0");
                root.check(wm.bspwm.placeWorkspaces(page.placement), "an added workspace can be moved");
                break;
            }
            case 8: {
                if (wm.bspwm.optionsBusy || wm.workspaces.find(w => w.name === "10")?.output !== "DP-0") return;
                disk.reload();
                if (!JSON.parse(disk.text() || "{}").plugins?.bspwmSettings?.workspacePlacement
                    ?.some(row => row.workspace === "10" && row.created && row.output === "DP-0")) return;
                root.check(!win.loadedPage.dirty, "moving an added workspace saves its new monitor and keeps its creation record");
                const last = root.editWorkspace("3");
                root.check(!find(last, "removeBspwmWorkspace").enabled, "the last workspace on a monitor cannot be removed");
                const row = root.editWorkspace("1");
                find(row, "renameBspwmWorkspaceName").text = "2";
                root.check(!find(row, "renameBspwmWorkspace").enabled, "renaming to an existing name is disabled");
                find(row, "renameBspwmWorkspaceName").text = "Desk one";
                find(row, "renameBspwmWorkspace").keyActivate();
                break;
            }
            case 9: {
                if (wm.bspwm.optionsBusy || !wm.workspaces.some(w => w.name === "Desk one")) return;
                root.check(wm.workspaces.find(w => w.name === "Desk one").id === 257
                    && wm.windows.some(w => w.id === 1024 && w.workspaceId === 257),
                    "renaming preserves the workspace and its window");
                const remove = find(root.editWorkspace("2"), "removeBspwmWorkspace");
                remove.keyActivate();
                root.check(remove.armed && wm.workspaces.some(w => w.name === "2"), "removal asks for confirmation");
                remove.keyAdjust(-1);
                remove.keyActivate();
                break;
            }
            case 10: {
                if (wm.bspwm.optionsBusy || wm.workspaces.some(w => w.name === "2")) return;
                const remove = find(root.editWorkspace("Chat notes"), "removeBspwmWorkspace");
                remove.keyActivate();
                remove.keyAdjust(-1);
                remove.keyActivate();
                break;
            }
            case 11: {
                if (wm.bspwm.optionsBusy || wm.workspaces.some(w => w.name === "Chat notes")) return;
                disk.reload();
                const saved = JSON.parse(disk.text() || "{}").plugins?.bspwmSettings;
                if (!saved?.removedWorkspaces?.includes("2") || saved.workspacePlacement.some(row => row.workspace === "Chat notes")) return;
                root.check(saved.removedWorkspaces.includes("1") && !saved.removedWorkspaces.includes("Chat notes")
                    && saved.workspacePlacement.some(row => row.workspace === "Desk one" && row.renamedFrom === "1"),
                    "startup edits and removal of a shell-created workspace are saved");
                settings.bspwmSettingsEnabled = false;
                root.check(!Services.SettingsTabs.pageById("bspwm_options") && !Services.SettingsTabs.pageById("bspwm_workspaces"),
                    "the BSPWM editor switch removes both pages");
                state.setText(root.initialWorkspaces);
                gap.setText("10\n");
                colour.setText("#000000\n");
                break;
            }
            case 12:
                Quickshell.execDetached(["sh", "-c", "printf '%s\\n' \"$2\" >> \"$1\"", "sh",
                    Services.Paths.home + "/bspwm-fake/titles", JSON.stringify({ wmRestarted: true })]);
                break;
            case 13:
                if (!wm.ready || wm.bspwm.optionsBusy) return;
                gap.reload();
                colour.reload();
                if (gap.text().trim() !== "19" || colour.text().trim() !== "#81a1c1"
                    || wm.workspaces.find(w => w.name === "10")?.output !== "DP-0"
                    || wm.workspaces.find(w => w.name === "Desk one")?.id !== 257
                    || wm.workspaces.some(w => ["1", "2", "Chat notes"].includes(w.name))) return;
                root.check(wm.workspaces.find(w => w.name === "3")?.output === "DP-1",
                    "a restart restores options, colours, placement and workspace edits");
                root.finish();
                return;
            }
            root.step++;
        }
    }
}
