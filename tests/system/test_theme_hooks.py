"""Exercise a timed-out theme hook with scratch hooks and marker files."""
from contextlib import redirect_stderr
import importlib.util
import io
import os
from pathlib import Path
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
            with patch.multiple(HOOKS, BUILTIN_DIR=home / "empty", CONFIG=home,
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
