"""Run the editor's shared write path in a private config tree."""
from contextlib import contextmanager
import os
from pathlib import Path
import runpy
import tempfile
import unittest
from unittest.mock import patch


CONFIG = runpy.run_path(str(Path(__file__).resolve().parents[2] / "scripts/i3/i3_config.py"))


class ConfigTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.home = Path(scratch.name)
        self.enterContext(patch.dict(os.environ, HOME=str(self.home)))
        self.main = self.home / "i3/config"
        self.main.parent.mkdir()
        self.main.write_bytes(b"# original\r\n")
        self.sibling = self.main.with_name("unrelated")
        self.sibling.write_text("untouched")

    def test_lock_survives_main_replacement_through_folded_alias(self):
        alias = self.home / "alias"
        alias.symlink_to(self.main.parent)
        lock = CONFIG["config_lock"]
        with lock(alias / "config", True):
            with lock(self.sibling, True):
                pass
            for replaced in (False, True):
                with self.subTest(replaced=replaced):
                    if replaced:
                        staged = self.main.with_name("editor-save")
                        staged.write_text("# newer\n")
                        staged.replace(self.main)
                    with self.assertRaises(BlockingIOError):
                        with lock(self.main, True):
                            pass
        self.assertEqual(self.main.read_bytes(), b"# newer\n")
        self.assertEqual(self.sibling.read_text(), "untouched")

    def test_reload_failure_does_not_claim_external_edit_was_restored(self):
        write = CONFIG["replace_and_reload"]

        def reload(_):
            editor = self.main.with_name("editor-save")
            editor.write_bytes(b"# independent save after publication\r\n")
            editor.replace(self.main)
            raise ValueError("reload rejected by fixture")

        with patch.dict(write.__globals__, command=reload):
            with self.assertRaises(ValueError) as failure:
                write(self.main, self.main.read_text(), "# proposed\n")
        self.assertEqual(self.main.read_bytes(), b"# independent save after publication\r\n")
        self.assertIn("Rollback not confirmed", str(failure.exception))
        recovery, = self.main.parent.glob(".keys-*")
        self.assertIn(str(recovery), str(failure.exception))
        self.assertEqual(recovery.read_bytes(), b"# original\r\n")
        self.assertEqual(self.sibling.read_text(), "untouched")

    def test_atomic_editor_save_at_publication_is_not_lost(self):
        write = CONFIG["replace_and_reload"]
        exchange = write.__globals__["rename"]
        calls = []
        displaced = b"# independent save at publication\r\n"

        def rename_with_editor(old, new, parent, flags):
            if new == self.main.name and not calls:
                editor = self.main.with_name("editor-save")
                editor.write_bytes(displaced)
                editor.replace(self.main)
                calls.append("editor saved")
            exchange(old, new, parent, flags)

        with patch.dict(write.__globals__, rename=rename_with_editor, command=calls.append):
            with self.assertRaisesRegex(ValueError, "changed during publication"):
                write(self.main, self.main.read_text(), "# proposed\n")
        self.assertEqual(self.main.read_bytes(), displaced)
        self.assertNotIn("reload", calls)
        self.assertEqual(list(self.main.parent.glob(".keys-*")), [])
        self.assertEqual(self.sibling.read_text(), "untouched")

    def test_palette_setup_and_reload_use_the_active_config(self):
        apply = CONFIG["apply_palette"]
        palette = self.home / "theme with spaces/colors.config"
        palette.parent.mkdir()
        palette.write_text("client.background #123456\n")
        self.main.write_text("include unrelated\n")
        included = [
            {"path": str(self.main), "raw_contents": self.main.read_text()},
            {"path": str(self.sibling), "raw_contents": self.sibling.read_text()},
        ]
        calls = []

        @contextmanager
        def lock(editing):
            self.assertTrue(editing)
            yield self.main, included

        def validate(path, cwd):
            self.assertEqual(path.parent, self.main.parent)
            self.assertEqual(cwd, self.main.parent)
            self.assertIn("include unrelated\n", path.read_text())
            calls.append("validate")

        with patch.dict(apply.__globals__, active_config_lock=lock, validate_config=validate, command=calls.append):
            self.assertFalse(apply(palette))
            self.assertEqual(calls, [])
            unsafe = palette.with_name("invalid$path")
            unsafe.write_text(palette.read_text())
            with self.assertRaisesRegex(ValueError, "safely"):
                apply(unsafe, connect=True)
            self.assertEqual(self.main.read_text(), "include unrelated\n")
            self.assertTrue(apply(palette, connect=True))
            installed = self.main.read_text()
            self.assertIn(r"theme\ with\ spaces/colors.config", installed)
            self.assertEqual(calls, ["validate", "reload"])
            included[0]["raw_contents"] = installed
            included.append({"path": str(palette), "raw_contents": palette.read_text()})
            self.assertTrue(apply(palette, connect=True))
            self.assertEqual(calls, ["validate", "reload"])

            palette.write_text("client.background #abcdef\n")
            self.sibling.write_text("external edit")
            with self.assertRaisesRegex(ValueError, "other config changes"):
                apply(palette)
            self.assertEqual(calls, ["validate", "reload"])
            self.sibling.write_text("untouched")
            self.assertTrue(apply(palette))
            self.assertEqual(calls, ["validate", "reload", "validate", "reload"])
            self.assertEqual(self.main.read_text(), installed)
