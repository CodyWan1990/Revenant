pragma Singleton

import QtQuick
import Quickshell
import "../lib" as Lib

/// The installed apps the shell offers: Quickshell's DesktopEntries (which
/// already leaves out NoDisplay entries) minus those whose TryExec program is
/// missing. Quickshell does not read TryExec, so scripts/system/missing-tryexec.py
/// does, re-run whenever the installed entries change.
///
/// Use `entries` wherever the shell lists apps (launcher, Keybinds, default
/// terminal), so an app that can't start is never offered anywhere.
QtObject {
    id: root

    readonly property var all: DesktopEntries.applications.values
    /// Desktop ids to hide, from the last scan.
    property var missing: []
    readonly property var entries: {
        if (missing.length === 0) return all;
        const hidden = new Set(missing);
        return all.filter(entry => !hidden.has(entry.id));
    }

    /// Apps for a picker (Keybinds, Autostart): [{ name, id, title }], by
    /// title. `title` is the name, plus the id when two apps share a name.
    /// Only plain ids: Keybinds runs `gtk-launch <id>`, Autostart names a file by it.
    readonly property var pickable: {
        const apps = entries.filter(entry => !!entry.name && entry.command.length > 0
            && /^[A-Za-z0-9_.+-]+$/.test(entry.id));
        // A null ID marks a name shared by distinct desktop entries.
        const idByName = new Map();
        for (const entry of apps) {
            const id = idByName.get(entry.name);
            if (id === undefined) idByName.set(entry.name, entry.id);
            else if (id !== entry.id) idByName.set(entry.name, null);
        }
        return apps.map(entry => ({
            name: entry.name,
            id: entry.id,
            title: idByName.get(entry.name) === null
                ? entry.name + " (" + entry.id + ")" : entry.name
        })).sort((a, b) => a.title.localeCompare(b.title));
    }

    readonly property Lib.JsonScript scan: Lib.JsonScript {
        script: "system/missing-tryexec.py"
        fallbackError: "Could not check desktop entries' TryExec."
        onFailed: message => console.warn("Apps:", message)
        onSucceeded: result => root.missing = Array.isArray(result.missing) ? result.missing : []
    }

    // Installs and removals arrive as a burst of changes; scan once after.
    readonly property Timer rescan: Timer {
        interval: 500
        onTriggered: if (!root.scan.run("")) restart()
    }
    onAllChanged: rescan.restart()
    Component.onCompleted: rescan.restart()
}
