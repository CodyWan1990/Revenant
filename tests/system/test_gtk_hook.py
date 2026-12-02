"""Exercise the GTK theme hook with isolated GSettings and xsettingsd."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
HOOK = ROOT / "scripts/theming/hooks/40-gtk.sh"
SCHEMA = "org.gnome.desktop.interface"


@unittest.skipUnless(shutil.which("gsettings", path=os.defpath), "gsettings is not installed")
class GtkHookTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        home = Path(scratch.name)
        self.config = home / "config"
        self.data = home / "data"
        self.schemas = home / "system-data/glib-2.0/schemas"
        self.schemas.mkdir(parents=True)
        self.xsettings = self.config / "xsettingsd/xsettingsd.conf"
        self.log = home / "xsettings.log"
        commands = home / "bin"
        commands.mkdir()
        for name, body in {
            "xsettingsd": "exit 1",
            "pgrep": "exit 1",
            "systemctl": 'echo "systemctl $*" >> "$HOME/xsettings.log"',
            "pkill": 'echo "pkill $*" >> "$HOME/xsettings.log"',
        }.items():
            command = commands / name
            command.write_text(f"#!/bin/sh\n{body}\n")
            command.chmod(0o755)
        self.env = dict(
            PATH=os.pathsep.join((str(commands), os.defpath)), HOME=str(home),
            XDG_CONFIG_HOME=str(self.config), XDG_DATA_HOME=str(self.data),
            XDG_DATA_DIRS=str(self.schemas.parents[1]), XDG_CONFIG_DIRS=str(home / "system-config"),
            XDG_RUNTIME_DIR=str(home), GSETTINGS_BACKEND="memory", LC_ALL="C",
            REVENANT_CONFIG=str(self.config / "revenant"),
        )
        theme = json.loads((ROOT / "themes/dracula.json").read_text())
        self.env.update(THEME_NAME=theme["meta"]["name"])
        self.env.update({f"THEME_{key.upper()}": value for key, value in theme["palette"].items()})
        self.themes = self.data / "themes"
        base = self.themes / "adw-gtk3-dark"
        (base / "gtk-3.0").mkdir(parents=True)
        (base / "index.theme").write_text("[Desktop Entry]\nName=adw-gtk3-dark\n")
        for name in ("gtk.css", "gtk-dark.css"):
            (base / "gtk-3.0" / name).write_text("/* base theme fixture */\n")

    def run_command(self, *args):
        return subprocess.run(args, env=self.env, capture_output=True, text=True, timeout=10)

    def apply_first_theme(self):
        self.assertFalse(self.xsettings.exists())
        result = self.run_command("bash", HOOK)
        self.assertTrue((self.config / "gtk-4.0/gtk.css").is_file())
        self.assertTrue((self.themes / "X11ThemeA/gtk-3.0/gtk.css").is_file())
        self.assertEqual(result.returncode, 0,
                         f"xsettingsd.conf exists: {self.xsettings.exists()}; {result.stderr}")
        self.assertEqual(self.log.read_text().splitlines(), [
            "systemctl --user start xsettingsd.service", "pkill -HUP -x xsettingsd",
        ])
        settings = self.xsettings.read_text().splitlines()
        self.assertIn('Net/ThemeName "X11ThemeA"', settings)
        return settings

    def unmanaged_css(self):
        css = self.config / "gtk-4.0/gtk.css"
        css.parent.mkdir(parents=True)
        css.write_bytes(b"/* fresh personal CSS */\n\n")
        return css, css.with_suffix(".css.nirbak")

    def test_refuses_to_replace_css_when_legacy_backup_differs(self):
        css, backup = self.unmanaged_css()
        backup.write_bytes(b"/* older personal CSS */\n")
        result = self.run_command("bash", HOOK)
        self.assertEqual(css.read_bytes(), b"/* fresh personal CSS */\n\n")
        self.assertEqual(backup.read_bytes(), b"/* older personal CSS */\n")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("backup", result.stderr)

    def test_refuses_to_replace_css_when_backup_cannot_be_created(self):
        css, backup = self.unmanaged_css()
        commands = Path(self.env["PATH"].split(os.pathsep)[0])
        for name in ("cp", "ln"):
            command = commands / name
            command.write_text("#!/bin/sh\nexit 1\n")
            command.chmod(0o755)
        result = self.run_command("bash", HOOK)
        self.assertEqual(css.read_bytes(), b"/* fresh personal CSS */\n\n")
        self.assertFalse(backup.exists())
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("backup", result.stderr)

    def test_replaces_css_only_after_current_bytes_are_in_backup(self):
        for existing in (False, True):
            with self.subTest(existing=existing):
                css, backup = self.unmanaged_css()
                if existing:
                    backup.write_bytes(css.read_bytes())
                result = self.run_command("bash", HOOK)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn("/* nirishell theme:", css.read_text())
                self.assertEqual(backup.read_bytes(), b"/* fresh personal CSS */\n\n")
                shutil.rmtree(css.parent)

    def test_first_apply_seeds_defaults_without_gnome_schema(self):
        probe = self.run_command("gsettings", "get", SCHEMA, "icon-theme")
        self.assertNotEqual(probe.returncode, 0)
        self.assertRegex(probe.stderr, "No schemas installed|No such schema")
        settings = self.apply_first_theme()
        for entry in ('Net/IconThemeName "Adwaita"', 'Gtk/CursorThemeName "Adwaita"',
                      'Gtk/CursorThemeSize 24', 'Gtk/FontName "Sans 10"'):
            self.assertIn(entry, settings)

    @unittest.skipUnless(shutil.which("glib-compile-schemas", path=os.defpath),
                         "glib-compile-schemas is not installed")
    def test_first_apply_uses_available_gnome_values(self):
        (self.schemas / f"{SCHEMA}.gschema.xml").write_text(f"""\
<schemalist>
  <schema id="{SCHEMA}" path="/org/gnome/desktop/interface/">
    <key name="gtk-theme" type="s"><default>'Adwaita'</default></key>
    <key name="icon-theme" type="s"><default>'Fixture Icons'</default></key>
    <key name="cursor-theme" type="s"><default>'Fixture Cursor'</default></key>
    <key name="cursor-size" type="i"><default>42</default></key>
    <key name="font-name" type="s"><default>'Fixture Font 13'</default></key>
  </schema>
</schemalist>
""")
        compiled = self.run_command("glib-compile-schemas", "--strict", self.schemas)
        self.assertEqual(compiled.returncode, 0, compiled.stderr)
        settings = self.apply_first_theme()
        for entry in ('Net/IconThemeName "Fixture Icons"', 'Gtk/CursorThemeName "Fixture Cursor"',
                      'Gtk/CursorThemeSize 42', 'Gtk/FontName "Fixture Font 13"'):
            self.assertIn(entry, settings)
