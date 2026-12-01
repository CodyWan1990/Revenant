"""Exercise touchpad.py and session.py with the sandbox xinput on PATH."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
TOUCHPAD = ROOT / "scripts/system/touchpad.py"
SESSION = ROOT / "scripts/system/session.py"
FAKES = ROOT / "tests/bin"
MOUSE = "Test Mouse"
PAD = "Example Vendor's Trackpad  "
TAP = "libinput Tapping Enabled"
NATURAL = "libinput Natural Scrolling Enabled"
DWT = "libinput Disable While Typing Enabled"


class TouchpadTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.home = Path(scratch.name)
        self.env = dict(os.environ, HOME=str(self.home), XDG_CONFIG_HOME=str(self.home),
                        XDG_RUNTIME_DIR=str(self.home), DISPLAY=":fixture",
                        PATH=os.pathsep.join((str(FAKES), os.defpath)))
        self.fixture = self.home / ".touchpad-fixture.json"
        self.log = self.home / ".touchpad-writes"
        self.config = self.home / ROOT.name / "touchpad.json"
        self.devices = {"12": [MOUSE, {NATURAL: 0}],
                        "14": [PAD, {TAP: 0, NATURAL: 1, DWT: 1}]}
        self.seed()

    def seed(self, **extra):
        self.fixture.write_text(json.dumps(dict(devices=self.devices, **extra)))

    def command(self, script, *args, env=None):
        return json.loads(subprocess.check_output([sys.executable, "-B", script, *args],
                                                   env=env or self.env, timeout=12))

    def edit(self, key="tapToClick", value="1", name=PAD):
        return self.command(TOUCHPAD, "set", self.config, name, key, value)

    def writes(self):
        return [json.loads(line) for line in self.log.read_text().splitlines()] if self.log.exists() else []

    def test_probe_live_bools_and_exact_name(self):
        self.assertEqual(self.command(TOUCHPAD, "get"), {
            "device": PAD, "values": {"tapToClick": False, "naturalScrolling": True,
                                       "disableWhileTyping": True},
        })
        self.assertFalse(self.config.exists())
        self.assertEqual(self.writes(), [])
    def test_edit_saves_only_the_verified_choice(self):
        self.config.parent.mkdir()
        self.config.write_text(json.dumps({"Old Pad": {"disableWhileTyping": False}}))
        result = self.edit()
        self.assertEqual(result.get("values"), {"tapToClick": True, "naturalScrolling": True,
                                                "disableWhileTyping": True})
        self.assertEqual(json.loads(self.config.read_text()), {
            "Old Pad": {"disableWhileTyping": False}, PAD: {"tapToClick": True},
        })
        self.assertEqual(self.writes(), [[PAD, TAP, "1"]])
        self.assertEqual(json.loads(self.fixture.read_text())["devices"]["12"], self.devices["12"])

    def test_unsupported_option_is_omitted_and_cannot_be_written(self):
        del self.devices["14"][1][DWT]
        self.seed()
        self.assertNotIn("disableWhileTyping", self.command(TOUCHPAD, "get")["values"])
        self.assertIn("not supported", self.edit("disableWhileTyping")["error"])
        self.assertEqual(self.writes(), [])

    def test_mouse_with_natural_scrolling_is_not_a_touchpad(self):
        self.devices.pop("14")
        self.seed()
        self.assertIn("No libinput touchpad", self.command(TOUCHPAD, "get")["error"])
        self.assertIn("No libinput touchpad", self.edit()["error"])
        self.assertEqual(self.writes(), [])

    def test_missing_tool_and_display_are_clear(self):
        missing = dict(self.env, PATH=str(self.home))
        self.assertIn("xinput is not installed", self.command(TOUCHPAD, "get", env=missing)["error"])
        self.assertIn("X11 display", self.command(TOUCHPAD, "get", env=dict(self.env, DISPLAY=""))["error"])

    def test_foreign_name_invalid_key_and_invalid_bool_do_not_write(self):
        for result in (self.edit(name=MOUSE), self.edit(name=PAD.rstrip()), self.edit("14"),
                       self.edit(value="true")):
            self.assertIn("error", result)
        self.assertFalse(self.config.exists())
        self.assertEqual(self.writes(), [])

    def test_ambiguous_touchpads_or_literal_selector_collisions_do_not_write(self):
        self.devices["15"] = ["Second Pad", {TAP: 1}]
        self.seed()
        self.assertIn("Multiple libinput touchpads", self.edit()["error"])
        self.devices["15"] = ["pointer:" + PAD, {NATURAL: 1}]
        self.seed()
        self.assertIn("ambiguous", self.edit()["error"])
        self.assertEqual(self.writes(), [])

    def test_rejected_or_unverified_write_does_not_replace_saved_choice(self):
        self.config.parent.mkdir()
        saved = json.dumps({PAD: {"tapToClick": False}})
        self.config.write_text(saved)
        for failure, message in [("reject", "fixture rejected"), ("ignore", "read back")]:
            with self.subTest(failure=failure):
                self.seed(failure=failure)
                self.assertIn(message, self.edit()["error"])
                self.assertEqual(self.config.read_text(), saved)
        self.assertEqual(len(self.writes()), 2)

    def test_same_name_mouse_at_new_id_is_not_written(self):
        replacement = {"45": [PAD, {NATURAL: 1}], "12": self.devices["12"]}
        self.seed(replaceBeforeWrite=replacement)
        result = self.edit("naturalScrolling", "0")
        self.assertEqual(json.loads(self.fixture.read_text())["devices"], replacement)
        self.assertIn("error", result)
        self.assertFalse(self.config.exists())
        self.assertEqual(self.writes(), [])

    def test_changed_evidence_at_same_id_is_refused_before_write(self):
        self.devices["14"][1]["Device Node"] = '"/dev/input/event18"'
        for props in ({NATURAL: 1, "Device Node": '"/dev/input/event18"'},
                      {**self.devices["14"][1], "Device Node": '"/dev/input/event19"'}):
            with self.subTest(props=props):
                replacement = {**self.devices, "14": [PAD, props]}
                self.seed(replaceAfterProbe=["14", replacement])
                result = self.edit("naturalScrolling", "0")
                self.assertEqual(json.loads(self.fixture.read_text())["devices"], replacement)
                self.assertIn("error", result)
                self.assertFalse(self.config.exists())
                self.assertEqual(self.writes(), [])

    def test_readback_rejects_matching_value_on_replacement_touchpad(self):
        self.devices["14"][1]["Device Node"] = '"/dev/input/event18"'
        for device_id, node in (("45", '"/dev/input/event18"'), ("14", '"/dev/input/event19"')):
            with self.subTest(device_id=device_id, node=node):
                replacement = {"12": self.devices["12"], device_id: [PAD, {
                    **self.devices["14"][1], TAP: 1, "Device Node": node,
                }]}
                self.seed(replaceAfterWrite=replacement)
                self.log.unlink(missing_ok=True)
                self.assertIn("read back", self.edit().get("error", ""))
                self.assertEqual(self.writes(), [[PAD, TAP, "1"]])
                self.assertFalse(self.config.exists())

    def test_invalid_config_stops_edit_before_writing_to_x(self):
        self.config.parent.mkdir()
        self.config.write_text("not JSON")
        self.assertIn("touchpad.json", self.edit()["error"])
        self.assertEqual(self.config.read_text(), "not JSON")
        self.assertEqual(self.writes(), [])

    def test_pending_write_serializes_conflicting_callers_using_same_config(self):
        self.config.parent.mkdir()
        alias = self.home / "alias"
        alias.symlink_to(self.config.parent, target_is_directory=True)
        marker = self.home / "pending"
        argv = [sys.executable, "-B", TOUCHPAD, "set"]
        with subprocess.Popen([*argv, self.config, PAD, "tapToClick", "1"], stdout=subprocess.PIPE,
                              env=dict(self.env, TOUCHPAD_DELAY_WRITE=str(marker)), text=True) as first:
            self.assertTrue(self.wait_for_marker(marker))
            with subprocess.Popen([*argv, alias / self.config.name, PAD, "tapToClick", "0"],
                                  stdout=subprocess.PIPE, env=self.env, text=True) as second:
                with self.assertRaises(subprocess.TimeoutExpired):
                    second.wait(timeout=0.25)
                marker.with_suffix(".release").touch()
                self.assertIs(json.loads(first.communicate(timeout=6)[0])["values"]["tapToClick"], True)
                self.assertIs(json.loads(second.communicate(timeout=6)[0])["values"]["tapToClick"], False)
        self.assertEqual(self.writes(), [[PAD, TAP, "1"], [PAD, TAP, "0"]])
        self.assertEqual(json.loads(self.config.read_text()), {PAD: {"tapToClick": False}})
        self.assertIs(self.command(TOUCHPAD, "get")["values"]["tapToClick"], False)

    @staticmethod
    def wait_for_marker(marker):
        import time
        deadline = time.monotonic() + 2
        while time.monotonic() < deadline:
            if marker.exists():
                return True
            time.sleep(0.01)
        return False
    def test_start_and_login_restore_sparse_choices_after_id_changes(self):
        self.assertIs(self.edit()["values"]["tapToClick"], True)
        self.assertIs(self.edit("disableWhileTyping", "0")["values"]["disableWhileTyping"], False)
        self.devices["14"] = [MOUSE, {NATURAL: 1}]
        del self.devices["12"]
        self.devices["39"] = [PAD, {TAP: 0, NATURAL: 0, DWT: 1}]
        saved = self.config.read_bytes()
        for action in ("start", "login"):
            with self.subTest(action=action):
                self.seed()
                self.log.unlink(missing_ok=True)
                self.assertIn("live", self.command(SESSION, action))
                self.assertEqual(self.writes(), [[PAD, TAP, "1"], [PAD, DWT, "0"]])
                self.assertEqual(self.command(TOUCHPAD, "get")["values"], {
                    "tapToClick": True, "naturalScrolling": False, "disableWhileTyping": False,
                })
                self.assertEqual(json.loads(self.fixture.read_text())["devices"]["14"], self.devices["14"])
                self.assertEqual(self.config.read_bytes(), saved)

    def test_start_and_login_restore_even_when_xset_fails(self):
        self.assertIn("values", self.edit())
        commands = self.home / "commands"
        commands.mkdir()
        xset = commands / "xset"
        xset.write_text("#!/bin/sh\necho 'fixture xset failed' >&2\nexit 1\n")
        xset.chmod(0o755)
        env = dict(self.env, PATH=f"{commands}:{self.env['PATH']}")
        saved = self.config.read_bytes()
        for action in ("start", "login"):
            with self.subTest(action=action):
                self.seed()
                self.log.unlink(missing_ok=True)
                self.assertEqual(self.command(SESSION, action, env=env), {"error": "fixture xset failed"})
                self.assertEqual(self.writes(), [[PAD, TAP, "1"]])
                self.assertTrue(self.command(TOUCHPAD, "get")["values"]["tapToClick"])
                self.assertEqual(self.config.read_bytes(), saved)

    def test_start_continues_if_saved_device_is_gone_or_write_fails(self):
        self.assertIn("values", self.edit())
        saved = self.config.read_bytes()
        self.log.unlink()
        self.devices["14"][0] = "Different Touchpad"
        self.seed()
        self.assertIn("live", self.command(SESSION, "start"))
        self.assertEqual(self.writes(), [])
        self.devices["14"][0] = PAD
        self.seed(failure="reject")
        self.assertIn("live", self.command(SESSION, "start"))
        self.assertEqual(self.writes(), [[PAD, TAP, "1"]])
        self.assertEqual(self.config.read_bytes(), saved)
