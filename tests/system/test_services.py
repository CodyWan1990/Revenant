"""Test service creation without pkexec, a real system manager, or host writes."""
import importlib.util
import os
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[2] / "scripts/system/services.py"
SPEC = importlib.util.spec_from_file_location("service_editor", SCRIPT)
assert SPEC is not None and SPEC.loader is not None
SERVICES = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(SERVICES)
RUN = subprocess.run
LSTAT = Path.lstat


class ServiceCreateTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.home = Path(scratch.name)
        self.bin = self.home / "system-bin"
        self.user_bin = self.home / "user-bin"
        self.ops = self.home / "fake-operations"
        self.system_dir = self.home / "system-units"
        self.user_dir = self.home / "user-units"
        for directory in (self.bin, self.user_bin, self.ops, self.system_dir):
            directory.mkdir()
        self.system_program = self.bin / "real-program"
        shutil.copy2("/bin/true", self.system_program)
        self.alias = self.bin / "example"
        self.alias.symlink_to(self.system_program.name)
        self.executable(self.user_bin / "example", "exit 0")
        self.target = self.system_dir / "example.service"
        self.log = self.home / "manager.log"
        self.unit_files = self.home / "unit-files"
        self.unit_files.write_text("unrelated.service static -\n")
        self.state = self.home / "state"
        self.state.write_text("LoadState=not-found\nActiveState=inactive\n")
        self.executable(self.ops / "systemctl", '''printf '%s\\n' "$*" >> "$HOME/manager.log"
case " $* " in
    *' show '*) cat "$HOME/state"; test ! -f "$HOME/unavailable" ;;
    *' list-unit-files '*) cat "$HOME/unit-files"; test ! -f "$HOME/list-unavailable" ;;
    *' daemon-reload '*|*' enable '*) exit 0 ;;
    *) exit 2 ;;
esac''')
        self.executable(self.ops / "ln", '''if [ -f "$HOME/arrive" ]; then
    printf 'concurrent unit\\n' > "$HOME/system-units/example.service"
fi
exec /usr/bin/ln "$@"''')
        self.executable(self.ops / "install", "exec /usr/bin/install \"$@\"")
        self.env = dict(HOME=str(self.home), LC_ALL="C", PATH=str(self.user_bin) + os.pathsep + os.defpath)
        self.unsafe = {}
        self.addCleanup(patch.stopall)
        patch.dict(os.environ, self.env, clear=True).start()
        patch.multiple(SERVICES, SYSTEM_DIR=self.system_dir, USER_DIR=self.user_dir).start()
        patch.object(SERVICES, "SYSTEM_PATH", str(self.bin), create=True).start()
        patch.object(Path, "lstat", autospec=True, side_effect=self.metadata).start()
        self.privileged = patch.object(SERVICES.subprocess, "run", side_effect=self.run_fake).start()

    def executable(self, path, script):
        path.write_text(f"#!/bin/sh\n{script}\n")
        path.chmod(0o755)

    def metadata(self, path):
        actual = LSTAT(path)
        return self.unsafe.get(path, SimpleNamespace(st_uid=0, st_mode=actual.st_mode & ~0o022))

    def run_fake(self, argv, **kwargs):
        env = dict(self.env, PATH=str(self.ops) + os.pathsep + os.defpath)
        if Path(argv[0]).name == "pkexec":
            self.assertEqual(Path(argv[1]).name, "sh")
            # Execute only the inline publication logic as the test user, with fake
            # manager commands and all targets under the scratch root.
            script = argv[3].replace('PATH=/usr/bin:/usr/sbin:/bin:/sbin', 'PATH="$PATH"')
            argv = ["/bin/sh", "-c", script, *argv[4:]]
        else:
            self.assertEqual(argv[0], "systemctl")
        return RUN(argv, env=env, **kwargs)

    def test_system_executes_canonical_path_with_alias_argv_zero(self):
        SERVICES.create("system", "example", "1", "'two words' '100%' '$HOME' 'say \"hi\"'")
        text = self.target.read_text()
        self.assertIn(f'ExecStart=:@"{self.system_program}" "{self.alias}" "two words" "100%%" "$HOME" "say \\"hi\\""\n', text)
        self.assertNotIn(str(self.user_bin), text)
        self.assertIn("enable --now", self.log.read_text())
        self.assertEqual(list(self.system_dir.iterdir()), [self.target])

    def test_user_scope_still_uses_desktop_path(self):
        SERVICES.create("user", "example", "0")
        self.assertIn(str(self.user_bin / "example"), (self.user_dir / self.target.name).read_text())
        self.assertFalse(self.target.exists())

    def test_system_script_alias_is_unavailable_but_direct_script_works(self):
        self.executable(self.system_program, "exit 0")
        self.assertEqual(SERVICES.main("which", "example", "system"), {"which": ""})
        with self.assertRaisesRegex(ValueError, "script.*direct"):
            SERVICES.create("system", "example", "0")
        self.privileged.assert_not_called()
        self.assertEqual(list(self.system_dir.iterdir()), [])

        self.assertEqual(SERVICES.main("which", "real-program", "system"), {"which": str(self.system_program)})
        SERVICES.create("system", "real-program", "0")
        unit = self.system_dir / "real-program.service"
        self.assertIn(f'ExecStart=:"{self.system_program}"\n', unit.read_text())
        self.assertEqual(list(self.system_dir.iterdir()), [unit])

        user_alias = self.user_bin / "user-alias"
        user_alias.symlink_to("example")
        self.assertEqual(SERVICES.main("which", "user-alias", "user"), {"which": str(user_alias)})
        SERVICES.create("user", "user-alias", "0")
        self.assertIn(f"ExecStart={user_alias}\n", (self.user_dir / "user-alias.service").read_text())

    def test_form_probe_reports_the_executable_for_each_scope(self):
        self.assertEqual(SERVICES.main("which", "example"), {"which": str(self.user_bin / "example")})
        self.assertEqual(SERVICES.main("which", "example", "system"),
                         {"which": str(self.alias), "resolved": str(self.system_program)})
        self.assertEqual(SERVICES.main("which", "real-program", "system"), {"which": str(self.system_program)})
        self.alias.unlink()
        self.assertEqual(SERVICES.main("which", "example", "system")["which"], "")
        self.privileged.assert_not_called()

    def test_user_path_only_program_is_not_considered_for_system(self):
        self.alias.unlink()
        with self.assertRaisesRegex(ValueError, "trusted|system"):
            SERVICES.create("system", "example", "0")
        self.privileged.assert_not_called()

    def test_refuses_executable_resolved_outside_trusted_directories(self):
        self.alias.unlink()
        self.alias.symlink_to(self.user_bin / "example")
        with self.assertRaisesRegex(ValueError, "trusted"):
            SERVICES.create("system", "example", "0")
        self.privileged.assert_not_called()

    def test_refuses_untrusted_ownership_or_write_bits_on_executable_and_ancestry(self):
        for path, uid, mode in ((self.system_program, 1000, stat.S_IFREG | 0o755),
                                (self.system_program, 0, stat.S_IFREG | 0o775),
                                (self.bin, 0, stat.S_IFDIR | 0o777),
                                (self.home, 1000, stat.S_IFDIR | 0o755)):
            with self.subTest(path=path, uid=uid, mode=mode):
                self.unsafe = {path: SimpleNamespace(st_uid=uid, st_mode=mode)}
                with self.assertRaisesRegex(ValueError, "trusted"):
                    SERVICES.create("system", "example", "0")
        self.privileged.assert_not_called()

    def test_refuses_vendor_unit_alias_and_bad_alias_even_if_manager_has_not_loaded_them(self):
        for kind in ("disabled", "alias", "bad"):
            with self.subTest(kind=kind):
                self.unit_files.write_text(f"example.service {kind} -\n")
                with self.assertRaisesRegex(ValueError, "already exists"):
                    SERVICES.create("system", "example", "0")
                self.assertFalse(self.target.exists())

    def test_refuses_unknown_manager_state_and_active_unit(self):
        for state in ("", "LoadState=error\nActiveState=inactive\n",
                      "LoadState=not-found\nActiveState=active\n"):
            with self.subTest(state=state):
                self.state.write_text(state)
                with self.assertRaises(ValueError):
                    SERVICES.create("system", "example", "0")
                self.assertFalse(self.target.exists())
        self.state.write_text("LoadState=not-found\nActiveState=inactive\n")
        for name in ("unavailable", "list-unavailable"):
            with self.subTest(name=name):
                failure = self.home / name
                failure.touch()
                with self.assertRaises(ValueError):
                    SERVICES.create("system", "example", "0")
                self.assertFalse(self.target.exists())
                failure.unlink()

    def test_no_overwrite_of_entry_arriving_at_publication(self):
        (self.home / "arrive").touch()
        with self.assertRaises(ValueError):
            SERVICES.create("system", "example", "0")
        self.assertEqual(self.target.read_text(), "concurrent unit\n")
        self.assertEqual(list(self.system_dir.iterdir()), [self.target])
        self.assertNotIn("daemon-reload", self.log.read_text())

    def test_existing_dangling_link_is_not_changed(self):
        self.target.symlink_to("unrelated.service")
        with self.assertRaisesRegex(ValueError, "already exists"):
            SERVICES.create("system", "example", "0")
        self.assertTrue(self.target.is_symlink())
        self.assertFalse((self.system_dir / "unrelated.service").exists())
