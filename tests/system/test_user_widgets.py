"""Exercise the user-widget listing with mixed valid and malformed manifests."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts/system/user-widgets.py"


class UserWidgetsTest(unittest.TestCase):
    def test_malformed_enums_do_not_hide_valid_widgets(self):
        cases = {
            "engine": ("options", {"type": "format", "key": "format"}),
            "gesture": ("options", {"type": "action", "key": "action"}),
            "group": ("options", {"section": "Heading"}),
            "type": ("options", {"key": "setting"}),
            "preview": (None, {}),
        }
        with tempfile.TemporaryDirectory() as scratch:
            directory = Path(scratch) / ROOT.name / "widgets"

            def write_widget(wid, manifest):
                folder = directory / wid
                folder.mkdir(parents=True)
                (folder / "Widget.qml").write_text("import QtQuick\nItem {}\n", encoding="utf-8")
                (folder / "widget.json").write_text(json.dumps(manifest), encoding="utf-8")

            write_widget("z-good", {"name": "Good widget", "preview": "live", "options": [
                {"group": "main", "type": "format", "key": "format", "engine": "template"},
                {"type": "action", "key": "action", "gesture": "left", "default": "none"},
            ]})
            expected_errors = {}
            for field, (parent, fields) in cases.items():
                for shape, value in (("array", []), ("object", {})):
                    wid = f"{field}-{shape}"
                    data = {**fields, field: value}
                    write_widget(wid, {parent: [data]} if parent else data)
                    expected_errors[wid] = f"options[0]: {field}" if parent else field

            result = subprocess.run([sys.executable, "-B", str(SCRIPT), "list"],
                                    env={**os.environ, "HOME": scratch, "XDG_CONFIG_HOME": scratch},
                                    capture_output=True, text=True, timeout=10)
            self.assertEqual(result.returncode, 0, f"stdout={result.stdout!r}\n{result.stderr}")
            self.assertEqual(result.stderr, "")
            catalog = json.loads(result.stdout)
            self.assertEqual(catalog["dir"], str(directory))
            self.assertEqual([widget["type"] for widget in catalog["widgets"]], ["user:z-good"])
            widget = catalog["widgets"][0]
            self.assertEqual(widget["preview"], "live")
            self.assertEqual(widget["options"][1]["fallback"], "none")
            self.assertCountEqual([error["id"] for error in catalog["errors"]], expected_errors)
            for error in catalog["errors"]:
                with self.subTest(folder=error["id"]):
                    self.assertTrue(error["message"].startswith("widget.json: " + expected_errors[error["id"]]),
                                    error["message"])
