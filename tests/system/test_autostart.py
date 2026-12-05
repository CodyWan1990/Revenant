"""Exercise the i3 starter and Autostart helper without launching real apps."""
import json
import os
from pathlib import Path
import shlex
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts/system/autostart.py"
DEX_CASES = (("dex-autostart",), ("dex",), ("dex-autostart", "dex"), ())
PERSONAL = b"[Desktop Entry]\nType=Application\nName=My Viewer\nExec=/bin/true --personal\nHidden=true\n"
PACKAGED = b"[Desktop Entry]\nType=Application\nName=Viewer\nExec=/bin/true --packaged\n"


class AutostartTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        home = Path(scratch.name)
        bin_dir = home / "bin"
        bin_dir.mkdir()
        for name in ("i3", "i3-msg", "ps", "systemctl"):
            fake = bin_dir / name
            fake.write_text("#!/bin/sh\nexit 1\n")
            fake.chmod(0o755)
        self.env = dict(HOME=str(home), XDG_CONFIG_HOME=str(home / "config"),
                        XDG_CONFIG_DIRS=str(home / "vendor-config"), XDG_DATA_HOME=str(home / "data"),
                        XDG_DATA_DIRS=str(home / "vendor-data"), XDG_RUNTIME_DIR=str(home / "run"),
                        PATH=str(bin_dir) + os.pathsep + os.defpath)
        self.app = home / "data/applications/example/viewer.desktop"
        self.target = home / "config/autostart/example-viewer.desktop"
        for path in (self.app, self.target):
            path.parent.mkdir(parents=True)
        self.app.write_bytes(PACKAGED)

    def command(self, *args):
        result = subprocess.run([sys.executable, "-B", SCRIPT, *args], env=self.env,
                                capture_output=True, text=True, timeout=10, check=True)
        return json.loads(result.stdout)

    def fake(self, name, body):
        path = Path(self.env["PATH"]) / name
        path.write_text("#!/bin/sh\n" + body)
        path.chmod(0o755)

    def test_starter_schedules_login_items_after_tray_probe(self):
        lines = (ROOT / "i3/starter/config").read_text().splitlines()
        line, = (line for line in lines if line.startswith("exec ") and "--autostart" in line)
        directive, no_notification, shell, flag, script = shlex.split(line)
        self.assertEqual((directive, no_notification, shell, flag), ("exec", "--no-startup-id", "sh", "-c"))
        for names in DEX_CASES:
            with self.subTest(tools=names), tempfile.TemporaryDirectory() as folder:
                self.env["PATH"] = folder
                trace = Path(folder) / "trace"
                self.env["TRACE"] = str(trace)
                self.fake("seq", '[ "$*" = 50 ] && printf "1\\n2\\n3\\n"\n')
                self.fake("busctl", 'printf "busctl:%s\\n" "$@" >> "$TRACE"\n'
                          '[ -f "$TRACE.waited" ]\n')
                self.fake("sleep", 'printf "sleep:%s\\n" "$@" >> "$TRACE"\n: > "$TRACE.waited"\n')
                for name in names:
                    self.fake(name, 'printf "%s\\n" "${0##*/}" "$@" >> "$TRACE"\n')
                subprocess.run(["/bin/sh", "-c", script], env=self.env, check=True, timeout=5)
                if names:
                    runner = "dex" if "dex" in names else "dex-autostart"
                    probe = ["busctl:--user", "busctl:status", "busctl:org.kde.StatusNotifierWatcher"]
                    events = trace.read_text().splitlines() if trace.exists() else []
                    self.assertEqual(events, probe + ["sleep:0.1"] + probe +
                                     [runner, "--autostart", "--environment", "i3"])
                else:
                    self.assertFalse(trace.exists())

    def test_xdg_list_and_run_use_either_dex_name(self):
        config = self.target.parent.parent
        alias = config.with_name("config alias")
        alias.symlink_to(config, target_is_directory=True)
        self.env["XDG_CONFIG_HOME"] = str(alias)
        self.env["XDG_CURRENT_DESKTOP"] = "i3:Other"
        self.env["PATH"] = self.env["PATH"].split(os.pathsep)[0]
        trace = config / "dex-args"
        self.env["TRACE"] = str(trace)
        self.target.write_bytes(PERSONAL)
        sibling = self.target.with_name("other.desktop")
        sibling.write_bytes(PACKAGED)
        for names in DEX_CASES:
            with self.subTest(tools=names):
                for name in ("dex", "dex-autostart"):
                    (Path(self.env["PATH"]) / name).unlink(missing_ok=True)
                trace.unlink(missing_ok=True)
                for name in names:
                    self.fake(name, 'printf "%s\\n" "${0##*/}" "$@" > "$TRACE.tmp"\n'
                              '/bin/mv "$TRACE.tmp" "$TRACE"\n')
                with self.subTest(operation="list"):
                    listing = self.command("list")
                    self.assertIs(listing["dex"], bool(names))
                    self.assertEqual(listing["environment"], "i3")
                    self.assertFalse(trace.exists())
                result = self.command("run", "xdg:example-viewer")
                if names:
                    self.assertNotIn("error", result, result)
                    deadline = time.monotonic() + 5
                    while not trace.exists() and time.monotonic() < deadline:
                        time.sleep(0.01)
                    self.assertTrue(trace.exists(), "the detached dex runner did not report its arguments")
                    runner = "dex" if "dex" in names else "dex-autostart"
                    self.assertEqual(trace.read_text().splitlines(),
                                     [runner, str(alias / "autostart" / self.target.name)])
                else:
                    self.assertIn("dex", result["error"])
                    self.assertFalse(trace.exists())
                self.assertEqual(self.target.read_bytes(), PERSONAL)
                self.assertEqual(sibling.read_bytes(), PACKAGED)

    def test_i3_ipc_loss_never_writes_the_fallback_config(self):
        self.env["PATH"] = self.env["PATH"].split(os.pathsep)[0]
        self.env["REVENANT_WM_BACKEND"] = "i3"
        main = Path(self.env["XDG_CONFIG_HOME"]) / "i3/config"
        main.parent.mkdir()
        main.write_bytes(b"exec /bin/true\n")
        alias = main.parent.with_name("folded-i3")
        alias.symlink_to(main.parent)
        sibling = main.with_name("unrelated")
        sibling.write_bytes(b"unchanged")
        home = Path(self.env["HOME"])
        self.env["IPC"] = json.dumps({"included_configs": [{"path": str(alias / "config")}]})
        self.fake("i3", 'printf "%s\\n" "$*" >> "$HOME/validation"\n')
        self.fake("i3-msg", 'case "$*" in\n'
                  '  "-r -t get_config") printf "%s\\n" "$IPC" ;;\n'
                  '  *) printf "%s\\n" "$*" >> "$HOME/commands"; exit 1 ;;\n'
                  'esac\n')
        entry, = [entry for entry in self.command("list")["entries"] if entry["source"] == "i3"]
        result = self.command("disable", entry["id"])
        self.assertNotIn("error", result, result)
        disabled = main.read_bytes()
        self.assertNotEqual(disabled, b"exec /bin/true\n")
        self.assertTrue((home / "validation").read_text().startswith("-C -c "))
        (home / "validation").unlink()
        self.fake("i3-msg", 'if [ -f "$HOME/first-query" ]; then echo "fixture IPC lost" >&2; exit 1; fi\n'
                  '/usr/bin/touch "$HOME/first-query"; printf "%s\\n" "$IPC"\n')
        result = self.command("enable", result["entries"][0]["id"])
        self.assertEqual(main.read_bytes(), disabled, result)
        self.assertIn("fixture IPC lost", result["error"])
        self.assertEqual(sibling.read_bytes(), b"unchanged")
        self.assertFalse((home / "validation").exists())
        self.assertFalse((home / "commands").exists())

    def test_add_refuses_disabled_entry_and_enable_preserves_personal_command(self):
        self.target.write_bytes(PERSONAL)
        result = self.command("add-app", "example-viewer")
        self.assertEqual(self.target.read_bytes(), PERSONAL)
        self.assertIn("enable", result["error"].lower())
        self.assertNotIn("error", self.command("enable", "xdg:example-viewer"))
        self.assertEqual(self.target.read_bytes(), PERSONAL.replace(b"Hidden=true\n", b""))
        self.assertEqual(self.app.read_bytes(), PACKAGED)

    def test_add_refuses_links_to_existing_and_missing_paths(self):
        linked = self.target.parent / "user-managed"
        for present in (True, False):
            with self.subTest(present=present):
                if present:
                    linked.write_bytes(PERSONAL)
                self.target.unlink(missing_ok=True)
                self.target.symlink_to(linked.name)
                result = self.command("add-app", "example-viewer")
                self.assertTrue(self.target.is_symlink())
                self.assertIn("link", result["error"])
                if present:
                    self.assertEqual(linked.read_bytes(), PERSONAL)
                    linked.unlink()
                else:
                    self.assertFalse(linked.exists())
                self.target.unlink()

    def test_add_resolves_nested_desktop_id_and_preserves_source(self):
        self.assertNotIn("error", self.command("add-app", "example-viewer"))
        self.assertEqual(self.target.read_bytes(), PACKAGED)
        self.assertEqual(self.app.read_bytes(), PACKAGED)
        self.assertIn("error", self.command("add-app", "viewer"))
        self.assertFalse(self.target.with_name("viewer.desktop").exists())

    def test_add_custom_preserves_dangling_link_and_uses_next_free_name(self):
        linked = self.target.with_name("custom-my-viewer.desktop")
        linked.symlink_to("missing-entry.desktop")
        existing = linked.with_name("custom-my-viewer-2.desktop")
        existing.write_bytes(PERSONAL)
        command = "/bin/true --distinctive 'two words'"
        result = self.command("add-custom", "My Viewer", command)
        self.assertTrue(linked.is_symlink())
        self.assertEqual(os.readlink(linked), "missing-entry.desktop")
        self.assertFalse(linked.resolve().exists())
        self.assertEqual(existing.read_bytes(), PERSONAL)
        self.assertEqual(self.app.read_bytes(), PACKAGED)
        self.assertNotIn("error", result)
        entry, = (entry for entry in result["entries"] if entry["id"] == "xdg:custom-my-viewer-3")
        self.assertEqual(entry["command"], command)
        added = linked.with_name("custom-my-viewer-3.desktop")
        self.assertIn("[Desktop Entry]\nType=Application\nName=My Viewer\nExec=", added.read_text())
        self.assertEqual(set(linked.parent.iterdir()), {linked, existing, added})

    def test_add_custom_reports_a_non_directory_instead_of_retrying(self):
        directory = self.target.parent
        directory.rmdir()
        directory.write_text("not a directory\n")
        result = self.command("add-custom", "My Viewer", "/bin/true")
        self.assertIn(str(directory), result["error"])
        self.assertEqual(directory.read_text(), "not a directory\n")
