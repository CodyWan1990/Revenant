"""Run the editor's shared write path in a private config tree."""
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
