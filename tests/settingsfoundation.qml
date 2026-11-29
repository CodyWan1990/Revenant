//@ pragma UseQApplication
import QtQuick
import Quickshell
import "components" as Components
import "components/settings" as SettingsUi
import "services" as Services

/// The Settings foundation: Ui tokens and the shared controls added for them
/// (StatusLine, ConfirmButton, LinkButton, PresetChoice, TryButton,
/// PrimarySwitch), checked as the keyboard cursor sees them. Staged and run
/// like navcursor.qml (scripts/dev/run-qs-tests.sh).
ShellRoot {
    id: root

    property int failures: 0
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }

    SettingsUi.SettingsPage {
        id: page
        width: 600
        height: 600

        SettingsUi.PrimarySwitch {
            id: primary
            width: 560
            label: "Wi-Fi"
            property bool held: false
            checked: held
            onToggled: v => held = v
        }

        Components.StatusLine { id: emptyStatus; width: 560; kind: "warn"; text: "" }
        Components.StatusLine { id: status; width: 560; kind: "error"; text: "It failed." }

        Components.LinkButton {
            id: link
            width: 560
            text: "Open Keybinds"
            property int clicks: 0
            onClicked: clicks++
        }

        Components.ConfirmButton {
            id: confirm
            text: "Remove"
            question: "Remove it?"
            property int fired: 0
            onConfirmed: fired++
        }

        SettingsUi.TryButton {
            id: tryButton
            text: "Send test notification"
            doneText: "Sent"
            property int tries: 0
            onTried: tries++
        }

        SettingsUi.PresetChoice {
            id: preset
            width: 560
            title: "Turn the screen off after"
            choices: [{ value: 0, label: "Never" }, { value: 5, label: "5 min" }, { value: 10, label: "10 min", hint: "Ten" }]
            from: 1; to: 120; suffix: " min"
            property real held: 5
            value: held
            onSelected: v => held = v
        }

        Components.Card {
            id: offCard
            width: 560
            title: "Off"
            enabled: false
            Components.SettingsToggle {
                id: offToggle
                label: "Inside a disabled card"
                property bool held: false
                checked: held
                onToggled: v => held = v
            }
        }

        Components.Card {
            id: foldCard
            width: 560
            title: "Advanced"
            collapsible: true
            expanded: false
            Components.SettingsToggle { label: "Shown when open" }
        }
    }

    function findAll(node, pred, out) {
        const kids = node.children ?? [];
        for (let i = 0; i < kids.length; i++) {
            if (pred(kids[i])) out.push(kids[i]);
            findAll(kids[i], pred, out);
        }
        return out;
    }

    Timer {
        interval: 200
        running: true
        onTriggered: root.run()
    }

    function run() {
        console.warn("— tokens");
        check(Services.Ui.uiFont !== "", "Ui.uiFont resolves (got \"" + Services.Ui.uiFont + "\")");
        check(Services.Ui.monoFont === Services.Settings.fontFamily, "Ui.monoFont is Settings.fontFamily");
        check(Services.Ui.cardSpacing > Services.Ui.rowSpacing, "cards are spaced wider than rows");
        check(Services.Ui.proseWidth > 0 && Services.Ui.labelWidth > 0 && Services.Ui.sliderMaxWidth > 0,
            "width tokens are set");
        check(Services.Ui.disabledOpacity > 0 && Services.Ui.disabledOpacity < 1, "disabledOpacity dims");
        check(Services.Ui.pillRadius(26) === Math.min(13, Services.Ui.radiusLg),
            "pillRadius follows the Radius setting (got " + Services.Ui.pillRadius(26) + ")");

        console.warn("— stops");
        page.refreshStops();
        // PrimarySwitch, LinkButton, ConfirmButton, TryButton, the preset
        // segments (the custom slider is hidden while the value is a preset),
        // the disabled Card's toggle (its plain title is no stop), the
        // collapsed Card's title (its row is hidden).
        check(page.stopCount === 7, "seven stops, StatusLines skipped (got " + page.stopCount + ")");
        check(!emptyStatus.visible && status.visible, "a StatusLine hides while its text is empty");

        page.setCursor(0);
        page.activate();
        check(primary.held === true, "Enter toggles the PrimarySwitch");

        page.setCursor(1);
        check(link.cursor === true, "the cursor reaches the LinkButton");
        page.activate();
        check(link.clicks === 1, "Enter follows the link");

        page.setCursor(3);
        const tryWidth = tryButton.width;
        page.activate();
        check(tryButton.tries === 1 && tryButton.done, "Enter tries, and the button shows it was done");
        check(tryButton.shownText === "Sent" && tryButton.width === tryWidth, "the caption swaps without resizing");

        console.warn("— confirm button");
        check(!confirm.armed && confirm.fired === 0, "ConfirmButton starts idle");
        page.setCursor(2);
        page.adjust(-1);
        check(!confirm.armed, "Left/Right over an idle ConfirmButton doesn't arm it");
        page.activate();
        check(confirm.armed && confirm.choice === 1 && confirm.fired === 0, "Enter arms it with Keep highlighted");
        page.adjust(-1);
        check(confirm.choice === 0, "Left moves to the confirm button");
        page.activate();
        check(confirm.fired === 1 && !confirm.armed, "Enter on confirm fires once and disarms");
        page.activate();
        page.activate();
        check(confirm.fired === 1 && !confirm.armed, "Enter on Keep disarms without firing");
        page.activate();
        page.setCursor(3);
        check(!confirm.armed, "moving the cursor away disarms it");
        confirm.enabled = false;
        confirm.arm();
        check(!confirm.armed, "a disabled ConfirmButton doesn't arm");
        confirm.enabled = true;

        console.warn("— disabled and collapsible cards");
        check(offCard.opacity === Services.Ui.disabledOpacity, "a disabled Card dims");
        check(offToggle.opacity === 1, "its rows don't dim a second time");
        page.setCursor(5);
        check(offToggle.cursor, "the cursor still reaches a disabled row");
        page.activate();
        page.adjust(1);
        check(offToggle.held === false, "Enter and Right do nothing on a disabled toggle");
        page.setCursor(6);
        page.activate();
        check(foldCard.expanded, "Enter on a collapsible title opens it");
        page.refreshStops();
        check(page.stopCount === 8, "its rows become stops (got " + page.stopCount + ")");
        page.activate();
        page.refreshStops();
        check(!foldCard.expanded && page.stopCount === 7, "Enter again closes it");

        console.warn("— preset choice");
        check(!preset.custom, "a preset value is not custom");
        page.setCursor(4);
        page.adjust(1);
        check(preset.held === 10 && !preset.custom, "Right on the segments picks the next preset");
        check(preset.hint === "Ten", "the hint follows the preset (got \"" + preset.hint + "\")");
        page.adjust(1);
        check(preset.custom && preset.held === 10, "picking Custom keeps the value and opens the slider");
        check(preset.hint === "", "no preset hint while custom");
        page.refreshStops();
        check(page.stopCount === 8, "the custom slider becomes a stop (got " + page.stopCount + ")");
        page.adjust(1);
        check(preset.held === 0 && !preset.custom, "a preset after Custom closes the slider");
        preset.held = 7;
        check(preset.custom, "a value outside the presets opens Custom");

        console.warn("— radius 0");
        Services.Settings.shellRadius = 0;
        const track = findAll(primary, k => k.width === 46 && k.height === 26, [])[0];
        check(track && track.radius === 0 && track.children[0].radius === 0,
            "the switch track and thumb are square at Radius 0");
        check(Services.Ui.pillRadius(16) === 0, "pillRadius is 0 at Radius 0");

        console.warn(failures === 0
            ? "\nRESULT: all settings-foundation tests passed"
            : "\nRESULT: " + failures + " test(s) FAILED");
        Qt.quit();
    }
}
