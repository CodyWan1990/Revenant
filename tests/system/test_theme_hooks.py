"""Exercise the hook runner with scratch hooks and marker files."""
from contextlib import redirect_stderr
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[2] / "scripts/theming/theme-hooks.py"
SPEC = importlib.util.spec_from_file_location("theme_hooks", SCRIPT)
assert SPEC is not None and SPEC.loader is not None
HOOKS = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(HOOKS)


class ThemeHooksTest(unittest.TestCase):
    def test_retired_gtk_hook_and_custom_dispatch(self):
        with tempfile.TemporaryDirectory() as scratch:
            home = Path(scratch)
            config = home / 'config'
            root = config / HOOKS.ROOT.name
            directory = root / 'hooks/theme.d'
            directory.mkdir(parents=True)
            log = home / 'dispatch'
            env = dict(PATH=os.defpath, HOME=scratch, XDG_CONFIG_HOME=str(config),
                       XDG_DATA_HOME=str(home / 'data'), GSETTINGS_BACKEND='memory')

            def run(*argv, **extra_env):
                result = subprocess.run(argv, env=env | extra_env, capture_output=True, text=True, timeout=10)
                self.assertEqual(result.returncode, 0, result.stderr)
                return result

            def listing():
                result = run(sys.executable, '-B', SCRIPT, 'list')
                return {hook['id']: hook for hook in json.loads(result.stdout)['hooks']}

            hooks = listing()
            self.assertNotIn('gtk', hooks)
            self.assertNotIn('qt', hooks)
            self.assertNotIn('kde', hooks)

            custom = directory / 'gtk.sh'
            for hook in (custom, directory / '45-observer.sh'):
                hook.write_text('#!/bin/sh\nprintf "%s:%s\\n" "${0##*/}" "$THEME_BG" >> "$HOME/dispatch"\n')
                hook.chmod(0o755)
            hook = listing()['gtk']
            self.assertEqual(hook['order'], 40)
            self.assertFalse(hook['builtin'] or hook['overrides'])
            prefixed = custom.rename(custom.with_name('75-gtk.sh'))
            self.assertEqual(listing()['gtk']['order'], 75)
            prefixed.rename(custom)

            settings = root / 'settings.json'
            for saved_off, live_off in ((False, False), (True, False), (False, True)):
                with self.subTest(saved_off=saved_off, live_off=live_off):
                    log.unlink(missing_ok=True)
                    off = ['gtk'] if saved_off else []
                    settings.write_text(json.dumps({'theme': {'hooksDisabled': off, 'templates': ['gtk']}}))
                    initial = settings.read_bytes()
                    run(SCRIPT.parent / 'apply-theme.sh', 'Fixture', *(['aaddef'] * 10),
                        REVENANT_HOOKS_DISABLED=json.dumps(['gtk'] if live_off else []))
                    expected = ['gtk.sh:aaddef'] if not (saved_off or live_off) else []
                    self.assertEqual(log.read_text().splitlines(), expected + ['45-observer.sh:aaddef'])
                    self.assertEqual(settings.read_bytes(), initial)

    def test_apply_uses_personal_palette_without_jq(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch) / HOOKS.ROOT.name
            themes = root / "themes"
            themes.mkdir(parents=True)
            directory = root / "hooks/theme.d"
            directory.mkdir(parents=True)
            hook = directory / "observe"
            hook.write_text('#!/bin/sh\nprintf "%s|%s|%s|%s|%s|%s" "$1" "$2" "$3" "$THEME_SLUG" "$THEME_ORANGE" "$THEME_TEAL"\n')
            hook.chmod(0o755)
            palette = themes / "dracula.json"
            palette.write_text(json.dumps({"meta": {"name": "Local theme"}, "palette": {
                "bg": "123456", "fg": "abcdef", "orange": "fedcba",
            }}))
            env = {**os.environ, "XDG_CONFIG_HOME": scratch, "PATH": scratch}
            command = [sys.executable, "-B", str(SCRIPT), "apply", "dracula"]
            result = subprocess.run(command, env=env, capture_output=True, text=True, timeout=5)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout, "Local theme|123456|abcdef|dracula|fedcba|abcdef")
            palette.write_text(json.dumps({"palette": {"orange": 0}}))
            result = subprocess.run(command, env=env, capture_output=True, text=True, timeout=5)
            self.assertEqual(result.returncode, 1)
            self.assertIn("orange is not a hex colour", result.stderr)
            self.assertEqual(result.stdout, "")

    def test_timeout_stops_group_but_not_detached_worker_or_next_hook(self):
        with tempfile.TemporaryDirectory() as scratch:
            home = Path(scratch)
            directory = home / "hooks"
            directory.mkdir()
            hung = directory / "10-hung"
            hung.write_text(f"#!{sys.executable}\n" + '''import subprocess
import sys
import time
from pathlib import Path
import os
os.chdir(os.environ["HOME"])
for marker, detached, delay in (("group", False, 1.5), ("detached", True, 2)):
    subprocess.Popen([sys.executable, "-c",
                      "from pathlib import Path; import sys,time; "
                      "Path(sys.argv[1] + '.ready').touch(); time.sleep(float(sys.argv[2])); "
                      "Path(sys.argv[1]).touch()", marker, str(delay)],
                     start_new_session=detached)
time.sleep(4)
''')
            next_hook = directory / "20-next"
            next_hook.write_text('#!/bin/sh\nprintf "%s\\n" "$THEME_BG" > "$HOME/next"\n')
            for hook in (hung, next_hook):
                hook.chmod(0o755)
            errors = io.StringIO()
            with patch.multiple(HOOKS, CONFIG=home,
                                USER_DIR=directory, HOOK_TIMEOUT=1), \
                    patch.dict(os.environ, {"HOME": scratch, "REVENANT_HOOKS_DISABLED": "[]"}), \
                    redirect_stderr(errors):
                self.assertEqual(HOOKS.cmd_run(["Test", *(["123456"] * 10)]), 0)
            until = time.monotonic() + 4
            while not (home / "detached").exists() and time.monotonic() < until:
                time.sleep(0.02)
            self.assertTrue((home / "group.ready").exists(), "fixture child never started")
            self.assertTrue((home / "detached").exists(), "detached session should finish")
            self.assertFalse((home / "group").exists(), "timed-out hook left its child running")
            self.assertIn("hook hung timed out", errors.getvalue())
            self.assertEqual((home / "next").read_text(), "123456\n")
