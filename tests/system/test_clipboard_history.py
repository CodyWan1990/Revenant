"""Check the private CopyQ launcher without using the desktop clipboard."""
import json
import os
from pathlib import Path
import subprocess
import struct
import sys
import tempfile
import unittest
import zlib


SCRIPT = Path(__file__).resolve().parents[2] / "scripts/clipboard/text-history.sh"
IMAGE_LIST = SCRIPT.with_name("clip-image-list.py")


class ClipboardHistory(unittest.TestCase):
    def test_list_reads_png_dimensions_and_keeps_other_images(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            header = b"IHDR" + struct.pack(">IIBBBBB", 7680, 4320, 8, 6, 0, 0, 0)
            png = b"\x89PNG\r\n\x1a\n" + struct.pack(">I", 13) + header + struct.pack(">I", zlib.crc32(header))
            (root / "30-ab.png").write_bytes(png)
            (root / "20-ab.png").write_bytes(png[:-1] + bytes([png[-1] ^ 1]))
            (root / "10-ab.jpg").touch()
            (root / "40-ab.png").symlink_to("30-ab.png")
            (root / ".tmp-50-ab.png").touch()

            result = json.loads(subprocess.check_output([sys.executable, IMAGE_LIST, root]))
            png_entry, corrupt, jpeg = result["entries"]
            self.assertEqual((png_entry["time"], png_entry["width"], png_entry["height"]), (30, 7680, 4320))
            self.assertEqual((corrupt["time"], jpeg["time"], jpeg["mime"]), (20, 10, "image/jpeg"))
            self.assertNotIn("width", corrupt)
            self.assertNotIn("width", jpeg)

    def test_server_and_clients_share_the_private_settings(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            store = root / "history with spaces"
            binary = root / "copyq"
            binary.write_text(
                f"#!{sys.executable}\n"
                "import json, os, sys\n"
                "keys = ('COPYQ_SETTINGS_PATH', 'COPYQ_ITEM_DATA_PATH', 'XDG_DATA_HOME')\n"
                "print(json.dumps(dict(args=sys.argv[1:], paths={k: os.environ[k] for k in keys})))\n"
            )
            binary.chmod(0o755)
            env = os.environ | {"PATH": f"{root}:{os.environ['PATH']}"}
            command = ["bash", str(SCRIPT), str(store)]
            server = json.loads(subprocess.check_output(command + ["start"], env=env, text=True))
            client = json.loads(subprocess.check_output(
                command + ["remove", "example+fingerprint="], env=env, text=True))
            self.assertEqual(server["args"], ["--session=revenant"])
            self.assertEqual(client["paths"], {
                "COPYQ_SETTINGS_PATH": str(store),
                "COPYQ_ITEM_DATA_PATH": str(store / "items"),
                "XDG_DATA_HOME": str(store / "data"),
            })
            self.assertEqual(client["paths"], server["paths"])
            self.assertEqual(client["args"][:3], ["--session=revenant", "eval", "--"])
            self.assertEqual(client["args"][4:], ["remove", "example+fingerprint="])
            config = store / "copyq-revenant/copyq-revenant.ini"
            self.assertEqual(store.stat().st_mode & 0o777, 0o700)
            self.assertEqual(config.stat().st_mode & 0o777, 0o600)
            self.assertIn("clipboard_tab=History", config.read_text())
            self.assertIn("disable_tray=true", config.read_text())
