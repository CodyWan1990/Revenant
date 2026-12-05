import QtQuick
import Quickshell
import Quickshell.Io
import "lib" as Lib
import "services" as Services

/// Latest-wins runs only the newest queued request; keepAll runs every one,
/// in order. Exercise the same handoff through Theme's refresh and save paths.
/// Run with scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: root
    property int failures: 0
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }

    property var latestRuns: []
    property var allRuns: []

    // Each run sleeps a little, so the next requests arrive mid-run.
    function req(tag) { return ["sh", "-c", "sleep 0.15; echo " + tag]; }

    Lib.QueuedProcess {
        id: latest
        onFinished: (code, argv) => root.latestRuns = root.latestRuns.concat([argv[2].split(" ").pop()])
    }
    Lib.QueuedProcess {
        id: all
        keepAll: true
        onFinished: (code, argv) => root.allRuns = root.allRuns.concat([argv[2].split(" ").pop()])
    }

    Timer {
        running: true
        interval: 50
        onTriggered: {
            for (const t of ["a", "b", "c"]) { latest.run(root.req(t)); all.run(root.req(t)); }
            check(latest.busy && all.busy, "busy while a run is going or queued");
            done.start();
        }
    }

    Timer {
        id: done
        interval: 1500
        onTriggered: {
            check(root.latestRuns.join() === "a,c", "latest wins: a, then only the newest (c); got " + root.latestRuns.join());
            check(root.allRuns.join() === "a,b,c", "keepAll: every request, in order; got " + root.allRuns.join());
            check(!latest.busy && !all.busy, "idle afterwards");
            root.startScanFixture("initial");
        }
    }

    // Hold a real Theme scan inside cat, after it has expanded the file glob.
    // Replace the FIFO with a normal file for subsequent scans, but keep its
    // first reader blocked until a refresh or save has arrived.
    property var theme: null
    property string stage: ""
    property var snapshots: []
    property bool loadingAfterFirst: false

    function startScanFixture(name) {
        stage = name;
        snapshots = [];
        loadingAfterFirst = false;
        scanFixture.run(["sh", "-ec",
            'mkdir -p "$1" "$3"; ln -sf "$(command -v env)" "$3/env"; ' +
            'printf \'#!/bin/sh\\nprintf "%%s" "$2" > "$HOME/theme-test-hook"\\n\' > "$3/bash"; chmod +x "$3/bash"; ' +
            'fifo="$1/$2.json"; mkfifo "$fifo"; echo prepared; ' +
            'exec 3>"$fifo"; rm "$fifo"; printf \'{}\\n\' > "$fifo"; echo reading; ' +
            'read -r release; printf \'{}\\n\' >&3',
            "sh", Services.Paths.userThemesDir, stage, Services.Paths.home + "/theme-test-bin"]);
    }

    Lib.QueuedProcess {
        id: scanFixture
        stdinEnabled: true
        stdout: SplitParser { onRead: line => root.fixtureReady(line) }
    }

    FileView {
        id: newTheme
        path: Services.Paths.userThemesDir + (root.stage === "second" ? "/saved.json" : "/new.json")
        blockWrites: true
        printErrors: false
    }
    FileView {
        id: hookLog
        path: Services.Paths.home + "/theme-test-hook"
        blockLoading: true
        blockAllReads: true
        printErrors: false
    }
    Connections {
        target: root.theme
        function onThemesChanged() {
            root.snapshots.push(root.theme.themes.map(t => t.slug).join());
        }
    }
    Connections {
        target: root.theme?.internal.listProc ?? null
        function onRunningChanged() {
            if (!target.running && root.snapshots.length === 1)
                root.loadingAfterFirst = root.theme.loading;
        }
    }
    Connections {
        target: root.stage === "second" ? root.theme.internal.saveProc : null
        function onFinished(code) {
            root.check(code === 0, "theme save worker exited successfully");
            root.resumeScan();
        }
    }

    function fixtureReady(line) {
        if (line === "prepared") {
            if (stage === "initial") theme = Services.Theme;
            else theme.refresh();
        } else if (line === "reading") {
            check(theme.loading, stage + ": scan is loading while the snapshot is held");
            // Created after the first glob. For the save case, give the
            // builder an existing file to overwrite and verify the new value.
            newTheme.setText("{}");
            if (stage === "initial") {
                theme.refresh();
                theme.refresh();
                resumeScan();
            } else {
                // Only this sandboxed hook process sees the no-op bash.
                // The save and active-slug write still use the scratch XDG dirs.
                theme.internal.externalsProc.environment = {
                    PATH: Services.Paths.home + "/theme-test-bin"
                };
                theme.saveTheme("Saved", { bg: "142857" });
            }
        }
    }

    function resumeScan() {
        scanFixture.write("release\n");
        waitForScans.start();
    }

    Timer {
        id: waitForScans
        interval: 50
        repeat: true
        onTriggered: {
            if (root.theme.loading || scanFixture.busy || root.theme.internal.externalsProc.busy) return;
            stop();
            const seen = JSON.stringify(root.snapshots);
            root.check(root.loadingAfterFirst, root.stage + ": loading stays true on first exit when a rescan is pending");
            if (root.stage === "initial") {
                root.check(seen === '["initial","initial,new"]', "overlapping refreshes produce exactly one follow-up snapshot: " + seen);
                root.startScanFixture("second");
            } else {
                root.check(seen === '["initial,new,second","initial,new,saved,second"]', "saving queues a follow-up snapshot: " + seen);
                root.check(root.theme.swatchesBySlug.saved?.[0] === "#142857", "follow-up scan reads the saved palette from disk");
                root.check(root.theme.currentSlug === "saved", "save still selects the saved slug");
                hookLog.reload();
                hookLog.waitForJob();
                root.check(hookLog.text() === "saved" && root.theme.lastError === "", "only the sandbox hook stand-in receives the saved slug");
                root.finish();
            }
        }
    }

    function finish() {
        watchdog.stop();
        console.warn(failures === 0 ? "RESULT: all queued-process tests passed"
                                   : "RESULT: " + failures + " queued-process test(s) FAILED");
    }
    Timer {
        id: watchdog
        running: true
        interval: 10000
        onTriggered: {
            root.check(false, "theme scan fixture timed out at " + root.stage);
            root.finish();
        }
    }
}
