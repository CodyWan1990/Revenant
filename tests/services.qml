import QtQuick
import Quickshell
import "panels/settings/pages" as Pages
import "components/settings" as SettingsUi

/// Regression test for Settings → System → Services (panels/settings/pages/
/// ServicesPage.qml + scripts/system/services.py). Only reads the service
/// list: every check either asks "are you sure?" (then keeps) on a fake row,
/// or filters. Nothing is started, stopped, enabled or created.
/// Run with scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: root
    property int failures: 0
    property int ticks: 0
    property int phase: 0
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }

    FloatingWindow {
        implicitWidth: 900; implicitHeight: 700
        Pages.ServicesPage { id: page }
    }

    // A made-up core service: its row asks before stopping or turning off
    // autostart, and only a confirmed answer reaches `actions`.
    FloatingWindow {
        implicitWidth: 700; implicitHeight: 400
        SettingsUi.ServiceRow {
            id: fakeRow
            width: 680
            property var actions: []
            expanded: true
            service: ({ unit: "fake-core.service", name: "Fake core", essential: true, running: true,
                        sub: "running", state: "active", enabled: "enabled", transient: false, about: "" })
            onAction: operation => actions = actions.concat([operation])
        }
    }

    function findAll(node, pred, out) {
        const kids = node.children ?? [];
        for (let i = 0; i < kids.length; i++) {
            const kid = kids[i];
            if (pred(kid)) out.push(kid);
            findAll(kid, pred, out);
        }
        return out;
    }
    function confirmButton(text) {
        return findAll(fakeRow, k => k.question !== undefined && k.text === text, [])[0];
    }

    function finish(message) {
        console.warn(message ?? (failures === 0 ? "RESULT: all services tests passed"
                                                : "RESULT: " + failures + " services test(s) FAILED"));
        poll.stop();
    }

    function run() {
        const all = page.userServices.concat(page.systemServices);
        check(all.every(s => typeof s.unit === "string" && typeof s.essential === "boolean"
                             && typeof s.transient === "boolean" && "about" in s),
              "every service has unit, essential, transient and about");

        // Services the session needs ask first, and keeping leaves no trace.
        const stop = confirmButton("Stop");
        const plainStop = findAll(fakeRow, k => k.question === undefined && k.keyActivate !== undefined && k.text === "Stop", [])[0];
        check(stop && stop.visible && plainStop && !plainStop.visible, "a core service's Stop is a ConfirmButton");
        stop.keyActivate();
        check(stop.armed && fakeRow.actions.length === 0, "stopping a core service asks first and runs nothing");
        stop.keyActivate();
        check(!stop.armed && fakeRow.actions.length === 0, "\"Keep it\" clears the question");
        const autostart = findAll(fakeRow, k => k.label === "Start automatically", [])[0];
        const disable = confirmButton("Turn it off");
        autostart.keyActivate();
        check(disable.armed && disable.visible && fakeRow.actions.length === 0,
              "switching off a core service's auto-start asks first");
        disable.keyAdjust(-1);
        disable.keyActivate();
        check(fakeRow.actions.join() === "disable" && !disable.visible, "confirming sends the operation once");

        // Core services are tucked away by default, but never when searched for.
        check(page.isTucked({ essential: true, state: "active" }), "a healthy core service is tucked away");
        check(!page.isTucked({ essential: true, state: "failed" }), "a failed core service is always shown");
        page.query = "dbus";
        check(!page.isTucked({ essential: true, state: "active" }), "a search shows core services too");
        page.query = "";

        // Temporary services that apps start are hidden unless asked for.
        const temp = { unit: "run-x.service", name: "x", state: "active", running: true, transient: true, about: "" };
        check(page.shown([temp], "user").length === 0, "temporary services are hidden");
        page.showTemporary = true;
        check(page.shown([temp], "user").length === 1, "\"Show temporary\" shows them");
        page.showTemporary = false;

        // Plain words: the about line is searchable, and failed sorts first.
        page.query = "wi-fi";
        check(page.shown([{ unit: "NetworkManager.service", name: "Network Manager", about: "Wi-Fi, Ethernet and VPN connections.",
                            state: "active", running: true, transient: false }], "system").length === 1,
              "searching \"wi-fi\" finds NetworkManager by its description");
        page.query = "";
        const order = page.shown([
            { unit: "b.service", name: "B", state: "inactive", running: false, transient: false, about: "" },
            { unit: "a.service", name: "A", state: "active", running: true, transient: false, about: "" },
            { unit: "c.service", name: "C", state: "failed", running: false, transient: false, about: "" }
        ], "system").map(s => s.name).join("");
        check(order === "CAB", "failed first, then running, then stopped (got " + order + ")");

        // Filter chips: Running / Problems / Made by you; a filter opens both lists.
        const mixed = [
            { unit: "r.service", name: "R", state: "active", running: true, transient: false, about: "" },
            { unit: "f.service", name: "F", state: "failed", running: false, transient: false, about: "" },
            { unit: "m.service", name: "M", state: "inactive", running: false, transient: false, about: "", created: true }
        ];
        check(page.shown(mixed, "system", "running").map(s => s.name).join() === "R", "Running shows running ones");
        check(page.shown(mixed, "system", "problems").map(s => s.name).join() === "F", "Problems shows failed ones");
        check(page.shown(mixed, "system", "mine").map(s => s.name).join() === "M", "Made by you shows created ones");
        check(page.countFor("all") === page.shown(page.userServices, "user", "all").length
              + page.shown(page.systemServices, "system", "all").length, "the All count is what All shows");
        page.openLists = { user: true, system: false };
        page.pickFilter("problems");
        check(page.onlyProblems && page.openLists.system === true, "a filter opens both lists");
        page.pickFilter("all");

        check(page.friendlyError("Interactive authentication required.").startsWith("Nothing changed"),
              "a cancelled password prompt reads as \"nothing changed\"");
        page.formOpen = true;
        const field = findAll(page, item => item.placeholder?.startsWith("The command you'd type"), [])[0];
        field.text = "xrandr";
        field.liveEdited(field.text);
        phase = 1;
    }

    Timer {
        id: poll
        interval: 50
        repeat: true
        running: true
        onTriggered: {
            if (++root.ticks > 400) { root.finish("RESULT: services tests FAILED — the list never loaded"); return; }
            try {
                if (root.phase === 0) {
                    if (page.userServices.length + page.systemServices.length > 0) root.run();
                } else if (root.phase === 1 && page.programChecked) {
                    root.check(page.programPath.endsWith("/tests/bin/xrandr"), "user scope previews the PATH entry");
                    page.formScope = "system";
                    root.check(!page.programChecked && !page.programPath, "changing scope clears the stale preview");
                    if (page.programChecked) { root.finish(); return; }
                    root.phase = 2;
                } else if (root.phase === 2 && page.programChecked) {
                    root.check(!page.programPath.endsWith("/tests/bin/xrandr"), "system scope does not preview the desktop PATH entry");
                    root.finish();
                }
            }
            catch (error) { root.finish("RESULT: services tests FAILED with " + error); }
        }
    }
}
