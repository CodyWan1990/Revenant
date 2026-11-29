import QtQuick
import Quickshell
import Quickshell.Io
import "services" as Services

/// Regression test for scripts/i3/i3-key-editor.py's `replace` (Settings →
/// Keybinds, "Replace the other one"): taking keys from one shortcut and
/// saving or adding another with them is one change, all or nothing. Runs the
/// script's main() in Python against a staged i3 config in the staged $HOME
/// (loaded_module points there); the reload is a stand-in that records it, so
/// the real i3 config is never read or written and i3 is never reloaded.
/// `i3 -C` checks the staged copy when i3 is installed.
/// Run with scripts/dev/run-qs-tests.sh.
ShellRoot {
    id: root
    property int failures: 0
    function check(cond, what) {
        if (!cond) { console.warn("FAIL: " + what); failures++; }
        else console.warn("  ok: " + what);
    }

    readonly property string harness: `
import importlib.util, json, os, shutil, sys
from pathlib import Path
scripts = Path(sys.argv[1])
sys.path.insert(0, str(scripts))
import i3_config
spec = importlib.util.spec_from_file_location("key_editor", scripts / "i3-key-editor.py")
ed = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ed)

base = Path(os.environ["HOME"]) / "i3-staging"
keys_dir = base / "modules" / "keys"
GENERAL = ("## ───── General ─────\\n# Action: Say hi\\nbindsym $mod+F9 exec --no-startup-id true\\n"
           "# Action: Say bye\\nbindsym $mod+F10 exec --no-startup-id false\\n")
APPS = ("## ───── Custom Apps ─────\\n# Action: Open Foo\\nbindsym $mod+F11 exec --no-startup-id foo\\n"
        "# Action: Open Bar\\nbindsym $mod+F12 exec --no-startup-id bar\\n")

def stage():
    shutil.rmtree(base, ignore_errors=True)
    keys_dir.mkdir(parents=True)
    (base / "config").write_text("set $mod Mod4\\ninclude modules/keys.config\\n")
    (base / "modules" / "keys.config").write_text("include keys/*.config\\n")
    (keys_dir / "10-general.config").write_text(GENERAL)
    (keys_dir / "11-custom-apps.config").write_text(APPS)

ed.loaded_module = lambda name: (base / "config", base / "modules" / "keys.config")
has_i3 = shutil.which("i3") is not None
if not has_i3:
    ed.validate_config = lambda staged, directory: None
reloads = []
fail_reload = [False]
def fake_command(text):
    reloads.append(text)
    if fail_reload[0]:
        raise ValueError("i3 declined the command.")
i3_config.command = fake_command

def run(*args):
    sys.argv = ["i3-key-editor.py", *map(str, args)]
    try:
        return ed.main()
    except ValueError as error:
        return {"error": str(error)}

def files():
    return {path.name: path.read_text() for path in sorted(keys_dir.glob("*.config"))}

def listing():
    state = run("list")
    by_action = {item["action"]: item for item in state["bindings"]}
    return state, by_action

def replace(other, *edit):
    state, _ = listing()
    return run("replace", other["section"], state["revisions"][other["section"]], other["line"], *edit)

checks = []
def check(cond, what):
    checks.append([bool(cond), what])

# 1. An invalid new binding: the other one stays as it was, nothing reloads.
stage()
state, b = listing()
before = files()
out = replace(b["Say bye"], "save", "General", state["revisions"]["General"], b["Say hi"]["line"],
              "not a chord!", "false", "")
check("error" in out, "an invalid chord is refused: " + out.get("error", ""))
check(files() == before and not reloads, "and the other shortcut keeps its keys (no write, no reload)")

# 2. i3 rejects the result (the new keys are also a third shortcut's): untouched.
if has_i3:
    out = replace(b["Say bye"], "save", "General", state["revisions"]["General"], b["Say hi"]["line"],
                  "$mod+F11", "false", "")
    check("rejected" in out.get("error", ""), "i3 -C refuses a duplicate: " + out.get("error", ""))
    check(files() == before and not reloads, "and nothing is written")
else:
    check(True, "i3 not installed: the i3 -C case is skipped")

# 3. The reload fails: both files are restored.
fail_reload[0] = True
out = replace(b["Open Foo"], "save", "General", state["revisions"]["General"], b["Say hi"]["line"],
              "$mod+F11", "false", "")
fail_reload[0] = False
check("restored" in out.get("error", ""), "a failed reload is reported: " + out.get("error", ""))
check(files() == before, "and both shortcut files are restored")
reloads.clear()

# 4. Success across modules: Foo (Custom Apps, deleted) gives $mod+F11 to Say hi.
out = replace(b["Open Foo"], "save", "General", state["revisions"]["General"], b["Say hi"]["line"],
              "$mod+F11", "false", "")
check("error" not in out, "replace across sections succeeds: " + out.get("error", ""))
after = files()
check("Open Foo" not in after["11-custom-apps.config"] and "foo" not in after["11-custom-apps.config"],
      "the other shortcut is removed")
check("bindsym $mod+F11 exec --no-startup-id true" in after["10-general.config"]
      and "$mod+F9" not in after["10-general.config"], "and this one has its keys")
check("$mod+F12 exec --no-startup-id bar" in after["11-custom-apps.config"], "a third shortcut is untouched")
check(reloads == ["reload"], "with one reload: " + str(reloads))

# 5. Same module, save after deleted lines: Bar's line moved up, still edited right.
stage()
state, b = listing()
out = replace(b["Open Foo"], "save", "Custom Apps", state["revisions"]["Custom Apps"], b["Open Bar"]["line"],
              "$mod+F11", "false", "bar")
apps = files()["11-custom-apps.config"]
check("error" not in out, "replace within one section succeeds: " + out.get("error", ""))
check(apps == "## ───── Custom Apps ─────\\n# Action: Open Bar\\nbindsym $mod+F11 exec --no-startup-id bar\\n",
      "Foo is gone and Bar has its keys: " + repr(apps))

# 6. Adding a new custom shortcut with taken keys, at the end of the same module.
stage()
state, b = listing()
out = replace(b["Open Bar"], "add", "Custom Apps", state["revisions"]["Custom Apps"], -1,
              "$mod+F12", "Open Baz", "baz", "false")
apps = files()["11-custom-apps.config"]
check("error" not in out, "replace + add succeeds: " + out.get("error", ""))
check(apps == "## ───── Custom Apps ─────\\n# Action: Open Foo\\nbindsym $mod+F11 exec --no-startup-id foo\\n"
              "# Action: Open Baz\\nbindsym $mod+F12 exec --no-startup-id baz\\n",
      "Bar is gone and Baz is added with no stray blank line: " + repr(apps))
_, b = listing()
check(b["Open Baz"]["keys"] != "" and "Open Bar" not in b, "and the list shows it")

# 7. Disabling (not deleting) the other one outside Custom Apps.
stage()
state, b = listing()
out = replace(b["Say bye"], "save", "General", state["revisions"]["General"], b["Say hi"]["line"],
              "$mod+F10", "false", "")
general = files()["10-general.config"]
check("error" not in out and "# Disabled shortcut: bindsym $mod+F10 exec --no-startup-id false" in general
      and "bindsym $mod+F10 exec --no-startup-id true" in general, "a General shortcut is disabled, not deleted")

# 8. Taking keys from the shortcut being saved is refused, and a stale revision too.
stage()
state, b = listing()
out = run("replace", "General", state["revisions"]["General"], b["Say hi"]["line"], "save", "General",
          state["revisions"]["General"], b["Say hi"]["line"], "$mod+F9", "true", "")
check("already on this shortcut" in out.get("error", ""), "replacing a shortcut with itself is refused")
out = run("replace", "General", "stale", b["Say bye"]["line"], "save", "General",
          state["revisions"]["General"], b["Say hi"]["line"], "$mod+F10", "false", "")
check("changed" in out.get("error", "") and files()["10-general.config"] == GENERAL,
      "a stale revision for the other one changes nothing")

# 9. Plain remove and save still work on their own.
out = run("remove", "Custom Apps", state["revisions"]["Custom Apps"], b["Open Foo"]["line"])
check(files()["11-custom-apps.config"] == "## ───── Custom Apps ─────\\n# Action: Open Bar\\n"
      "bindsym $mod+F12 exec --no-startup-id bar\\n", "remove deletes a Custom Apps shortcut")
out = run("save", "General", state["revisions"]["General"], b["Say hi"]["line"], "$mod+F8", "true", "")
check("bindsym --release $mod+F8 exec --no-startup-id true" in files()["10-general.config"],
      "save changes keys and no-repeat: " + out.get("error", ""))
print(json.dumps(checks))
`
    property var results: null
    Process {
        command: ["python3", "-B", "-c", root.harness, Services.Paths.script("i3")]
        running: true
        stdout: StdioCollector {
            onStreamFinished: {
                try { root.results = JSON.parse(text); }
                catch (error) { root.results = [[false, "the harness printed no JSON: " + text.trim()]]; }
            }
        }
        stderr: StdioCollector { onStreamFinished: if (text.trim()) console.warn("harness:", text.trim()) }
    }

    onResultsChanged: {
        if (!results) return;
        for (const [ok, what] of results) check(ok, what);
        if (results.length < 10) check(false, "the harness ran every case (" + results.length + " checks)");
        console.warn(failures === 0 ? "RESULT: all key-editor tests passed"
                                    : "RESULT: " + failures + " key-editor test(s) FAILED");
    }
}
