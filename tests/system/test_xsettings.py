"""Exercise XSETTINGS parsing and the Fonts & Icons reload against a fixture."""
import os
from pathlib import Path
import runpy
import struct
import sys
import tempfile
import unittest
from unittest.mock import patch

THEMING = Path(__file__).resolve().parents[2] / "scripts/theming"
read_string = runpy.run_path(str(THEMING / "xsettings.py"))["string_setting"]


class XSettingsTest(unittest.TestCase):
    def test_string_after_nonstring_settings_and_padding(self):
        for endian, order in (("<", 0), (">", 1)):
            with self.subTest(order=order):
                def setting(kind, name, value):
                    padded = name + bytes(-len(name) % 4)
                    return struct.pack(endian + "BxH", kind, len(name)) + padded + bytes(4) + value

                name = b"Adwaita"
                data = struct.pack(endian + "BxxxII", order, 1, 3)
                data += setting(0, b"Gtk/Size", struct.pack(endian + "I", 24))
                data += setting(2, b"Gtk/Color", bytes(8))
                data += setting(1, b"Net/ThemeName", struct.pack(endian + "I", len(name)) + name + b"\0")
                self.assertEqual(read_string(data, b"Net/ThemeName"), name)
                self.assertIsNone(read_string(data, b"Net/IconThemeName"))
                with self.assertRaisesRegex(ValueError, "Truncated"):
                    read_string(data[:-1], b"Net/ThemeName")

    def test_icons_update_the_active_providers_config(self):
        with tempfile.TemporaryDirectory() as scratch:
            home = Path(scratch)
            with patch.dict(os.environ, HOME=scratch, XDG_CONFIG_HOME=str(home / "config"), DISPLAY=":fixture"):
                with patch.object(sys, "path", [str(THEMING), *sys.path]):
                    appearance = runpy.run_path(str(THEMING / "desktop-appearance.py"))
                custom = home / "active.conf"
                custom.write_text('Net/ThemeName "RevenantGtkA"\nNet/IconThemeName "Old"\n')

                def live_setting(key):
                    self.assertEqual(key, b"Net/IconThemeName")
                    return custom.read_text().split('Net/IconThemeName "')[1].split('"')[0].encode()

                def reload(pidfd, read_setting, expected):
                    self.assertEqual(pidfd, 41)
                    self.assertEqual(read_setting(), expected)

                apply = appearance["apply"]
                with patch.dict(apply.__globals__, xsettingsd_provider=lambda _: (custom, 41, live_setting),
                                reload_xsettings=reload):
                    warnings, path = apply("icons", "New")
                self.assertEqual(warnings, [])
                self.assertEqual(path, custom)
                self.assertIn('Net/ThemeName "RevenantGtkA"', custom.read_text())
                self.assertEqual(appearance["current"]("icons", path), "New")
                self.assertFalse(appearance["XSETTINGS"].exists())
