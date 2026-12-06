"""Exercise the shipped template runner with isolated app configuration."""
import errno
import hashlib
import json
import os
from pathlib import Path
import runpy
import signal
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


REPO = Path(__file__).resolve().parents[2]
WORKER = REPO / "scripts/theming/theme-templates.py"
PALETTE = dict.fromkeys("bg fg comment selection red green yellow blue mauve cyan".split(), "#123456")


class ThemeTemplatesTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        config = self.home / "config"
        config.mkdir()
        self.root = config / REPO.name
        self.generated = self.root / "integrations"
        self.env = dict(HOME=temp.name, PATH=os.defpath, XDG_CONFIG_HOME=str(config),
                        XDG_DATA_HOME=str(self.home / "share"))

    def apply(self, *ids, palette=PALETTE, disabled=()):
        return self.worker("apply", json.dumps(ids), json.dumps(palette), json.dumps(disabled))

    def worker(self, operation, *args):
        result = subprocess.run(
            [sys.executable, "-B", str(WORKER), operation, str(self.root), *args],
            env=self.env, capture_output=True, text=True, check=True, timeout=10,
        )
        return json.loads(result.stdout)

    def test_kitty_switch_reuses_the_linked_config_and_preserves_other_includes(self):
        config = self.home / 'custom kitty'
        self.env['KITTY_CONFIG_DIRECTORY'] = str(config)
        config.mkdir()
        self.assertIn('message', self.worker('disconnect-kitty')['templates']['kitty'])
        self.assertFalse((config / 'kitty.conf').exists())
        target = self.home / 'dotfiles/kitty.conf'
        target.parent.mkdir()
        original = b'# keep me\r\ninclude my-colors.conf\r\nfont_size 12'
        target.write_bytes(original)
        target.chmod(0o664)
        link = config / 'kitty.conf'
        link.symlink_to(target)
        self.assertFalse(self.worker('status')['templates']['kitty']['ready'])
        self.assertEqual(target.read_bytes(), original)
        include = b'include ' + os.fsencode(self.generated / 'kitty/revenant.conf')
        args = ('["kitty"]', json.dumps(PALETTE), '[]')
        reply = self.worker('setup', *args)['templates']['kitty']
        self.assertTrue(reply['ready'], reply)
        self.assertTrue(self.worker('status')['templates']['kitty']['ready'])
        self.assertTrue(link.is_symlink())
        self.assertEqual(target.read_bytes(), original + b'\r\n' + include)
        self.assertEqual(target.stat().st_mode & 0o777, 0o664)
        backup, = target.parent.glob('kitty.conf.before-revenant-*')
        self.assertEqual(backup.read_bytes(), original)
        inode = target.stat().st_ino
        self.assertIn('message', self.worker('setup', *args)['templates']['kitty'])
        self.assertEqual(target.stat().st_ino, inode)
        self.assertIn('message', self.worker('disconnect-kitty')['templates']['kitty'])
        self.assertEqual(target.read_bytes(), original)
        self.assertFalse(self.worker('status')['templates']['kitty']['ready'])
        self.assertTrue((self.generated / 'kitty/revenant.conf').is_file())
        # Existing manual includes use the same palette and follow the switch.
        custom = config / 'custom.conf'
        custom.write_bytes(b'background #233448\n')
        palette_file = self.generated / 'kitty/revenant.conf'
        palette_file.unlink()
        palette_file.symlink_to(custom)
        target.write_bytes(b'include $XDG_CONFIG_HOME/' + REPO.name.encode()
                           + b'/integrations/kitty/revenant.conf\ninclude custom.conf\n')
        self.assertIn('message', self.worker('disconnect-kitty')['templates']['kitty'])
        self.assertEqual(target.read_bytes(), b'include custom.conf\n')
        self.assertEqual(custom.read_bytes(), b'background #233448\n')

    def test_qt_setup_preserves_other_settings_and_is_safe_to_repeat(self):
        tools = self.home / 'bin'
        tools.mkdir()
        for tool in ('qt5ct', 'qt6ct'):
            executable = tools / tool
            executable.write_text('#!/bin/sh\nexit 1\n')
            executable.chmod(0o755)
        self.env.update(PATH=str(tools), QT_QPA_PLATFORMTHEME='qt5ct')
        config = self.root.parent / 'qt5ct/qt5ct.conf'
        config.parent.mkdir()
        original = b'[Appearance]\nstyle=Adwaita\n\n[Fonts]\n# personal\nfixed=Monospace\n'
        config.write_bytes(original)
        config.chmod(0o644)
        args = ('["qt"]', json.dumps(PALETTE), '[]')
        self.assertFalse(self.worker('status')['templates']['qt']['ready'])
        result = self.worker('setup', *args)['templates']['qt']
        self.assertTrue(result.get('ready'), result)
        self.assertTrue(self.worker('status')['templates']['qt']['ready'])
        self.assertIn(b'\n[Fonts]\n# personal\nfixed=Monospace\n', config.read_bytes())
        self.assertIn(b'style=Fusion\n', config.read_bytes())
        backup, = config.parent.glob('qt5ct.conf.before-revenant-*')
        self.assertEqual(backup.read_bytes(), original)
        for tool in ('qt5ct', 'qt6ct'):
            link = self.root.parent / tool / 'colors/revenant.conf'
            self.assertEqual(link.resolve(), self.generated / 'qt/palette.conf')
            self.assertIn(str(link).encode(), (link.parents[1] / (tool + '.conf')).read_bytes())
        previous = config.stat().st_ino
        self.assertTrue(self.worker('setup', *args)['templates']['qt']['ready'])
        self.assertEqual(config.stat().st_ino, previous)
        self.assertEqual(list(config.parent.glob('qt5ct.conf.before-revenant-*')), [backup])

        for platform, expected in (
            ('', 'Set QT_QPA_PLATFORMTHEME=qt5ct in your X11 login profile'),
            ('qt5ct:qt6ct', 'Some Qt 6 builds also accept qt5ct'),
            ('qt6ct', 'Launch Qt 5 apps with QT_QPA_PLATFORMTHEME=qt5ct'),
            ('gtk3', 'This session selects a different platform theme'),
        ):
            with self.subTest(platform=platform):
                self.env['QT_QPA_PLATFORMTHEME'] = platform
                status = self.worker('status')['templates']['qt']
                self.assertTrue(status['ready'], status)
                self.assertIn('Palette connected for Qt 5 and Qt 6.', status['message'])
                self.assertIn(expected, status['message'])
                self.assertEqual(status.get('sessionAction'), {'': 'login', 'gtk3': 'launch'}.get(platform))
        (tools / 'qt5ct').unlink()
        self.env['QT_QPA_PLATFORMTHEME'] = 'qt6ct'
        status = self.worker('status')['templates']['qt']
        self.assertEqual(status, {'ready': True, 'message': 'Palette connected for Qt 6. Reopen Qt 6 apps using qt6ct.'})

    def test_gtk_setup_connects_both_versions_and_starts_xsettingsd_once_on_bspwm(self):
        base = self.home / 'share/themes/adw-gtk3-dark/gtk-3.0'
        base.mkdir(parents=True)
        for leaf in ('gtk.css', 'gtk-dark.css'):
            (base / leaf).write_text('window {}\n')
        gtk4 = self.root.parent / 'gtk-4.0/gtk.css'
        gtk4.parent.mkdir()
        original = b'@charset "UTF-8";\nwindow { margin: 1px; }\n'
        gtk4.write_bytes(original)
        gtk4.chmod(0o644)
        gtk3 = self.root.parent / 'xsettingsd/xsettingsd.conf'
        gtk3.parent.mkdir()
        gtk3.write_bytes(b'Gtk/CursorThemeSize 24\nNet/ThemeName "Adwaita"\n')
        gtk3.chmod(0o644)
        active = None
        with patch.dict(os.environ, {**self.env, 'DISPLAY': ':fixture', 'REVENANT_WM_BACKEND': 'bspwm'}, clear=True):
            worker = runpy.run_path(str(WORKER))
            apply = worker['apply']

            def provider(_):
                if active is None:
                    raise worker['NoXSettingsProvider'](0)
                return gtk3, 41, lambda: active

            def start(command, **_):
                nonlocal active
                self.assertEqual(command, ['xsettingsd', '-s', '0', '-c', str(gtk3)])
                active = b'RevenantGtkA'

            with (patch.dict(apply.__globals__, xsettingsd_provider=provider),
                  patch.object(subprocess, 'Popen', side_effect=start) as launch,
                  patch.object(worker['shutil'], 'which', return_value='/bin/xsettingsd')):
                result = apply(self.root, ['gtk'], PALETTE, [], setup=True)['gtk']
                self.assertTrue(result.get('ready'), result)
                self.assertTrue(worker['setup_status'](self.root)['gtk']['ready'])
                self.assertTrue(apply(self.root, ['gtk'], PALETTE, [], setup=True)['gtk']['ready'])
                self.assertEqual(launch.call_count, 1)
        self.assertEqual(gtk3.read_bytes(), b'Gtk/CursorThemeSize 24\nNet/ThemeName "RevenantGtkA"\n')
        self.assertEqual(gtk4.read_bytes().splitlines()[0], original.splitlines()[0])
        self.assertEqual(gtk4.read_bytes().count(b'@import'), 1)
        self.assertTrue(gtk4.read_bytes().endswith(original.splitlines(keepends=True)[1]))
        backup, = gtk4.parent.glob('gtk.css.before-revenant-*')
        self.assertEqual(backup.read_bytes(), original)
        for slot in worker['GTK_SLOTS']:
            self.assertEqual((base.parents[1] / slot).resolve(), self.generated / 'gtk' / slot)

    def test_publishes_fixed_paths_and_updates_only_managed_files(self):
        self.assertIn("error", self.apply("kitty", palette={"bg": "invalid"}))
        self.assertFalse(self.root.exists())
        wrap = self.home / "dotfiles" / REPO.name
        wrap.mkdir(parents=True)
        self.root.symlink_to(wrap, target_is_directory=True)
        base = self.home / "share/themes/adw-gtk3-dark/gtk-3.0"
        base.mkdir(parents=True)
        for leaf in ("gtk.css", "gtk-dark.css"):
            (base / leaf).write_text("window {}\n")
        replies = self.apply("kitty", "qt", "gtk", "i3")["templates"]
        self.assertTrue(all("message" in result for result in replies.values()), replies)
        kitty = self.generated / "kitty/revenant.conf"
        qt = self.generated / "qt/palette.conf"
        gtk = self.generated / "gtk/gtk4.css"
        i3 = self.generated / "i3/colors.config"
        for path in (kitty, qt, gtk, i3):
            self.assertIn("#123456", path.read_text())
        gtk3 = self.generated / "gtk/RevenantGtkA/gtk-3.0/gtk.css"
        self.assertIn((base / "gtk.css").as_uri(), gtk3.read_text())
        original = kitty.stat()
        self.apply("kitty")
        self.assertEqual((original.st_ino, original.st_mtime_ns),
                         (kitty.stat().st_ino, kitty.stat().st_mtime_ns))

        gtk.write_text(gtk.read_text() + "/* My edits */\n")
        sentinel = self.home / "outside"
        sentinel.write_text("custom")
        qt.unlink()
        qt.symlink_to(sentinel)
        changed = dict(PALETTE, bg="#654321")
        replies = self.apply("qt", "gtk", "i3", palette=changed)["templates"]
        self.assertIn("error", replies["qt"])
        self.assertIn("error", replies["gtk"])
        self.assertEqual(sentinel.read_text(), "custom")
        self.assertIn("My edits", gtk.read_text())
        self.assertIn("client.background #654321", i3.read_text())
        self.assertIn("background #123456", kitty.read_text())

    def test_migrates_previous_i3_colours_and_reports_conflicting_hook(self):
        path = self.generated / "i3/colors.config"
        self.generated.mkdir(parents=True, mode=0o700)
        path.parent.mkdir(mode=0o700)
        body = b"# No colours published yet. Your existing i3 colours are unchanged.\n"
        digest = hashlib.sha256(os.fsencode(path) + b"\0" + body).hexdigest()
        path.write_bytes(f"# Revenant i3 integration v1: {digest}\n".encode() + body)
        path.chmod(0o600)
        hooks = self.root / "hooks/theme.d"
        hooks.mkdir(parents=True)
        hook = hooks / "10-i3.sh"
        hook.write_text("#!/bin/sh\nexit 0\n")
        hook.chmod(0o700)

        self.assertIn("personal i3 hook", self.apply("i3")["templates"]["i3"]["error"])
        self.assertTrue(path.read_bytes().endswith(body))
        (self.root / "settings.json").write_text('{"theme":{"hooksDisabled":["i3"]}}')
        self.assertIn("message", self.apply("i3", disabled=("i3",))["templates"]["i3"])
        self.assertIn("client.focused #123456", path.read_text())

    def test_bspwm_palette_is_managed_and_live_only_in_bspwm(self):
        binaries = self.home / 'bin'
        binaries.mkdir()
        tool = binaries / 'bspc'
        tool.write_text('#!/bin/sh\ncase $# in\n2) printf "#000000\\n" ;;\n3) printf "%s %s\\n" "$2" "$3" >> "$HOME/bspwm.log" ;;\nesac\n')
        tool.chmod(0o700)
        self.env['PATH'] = str(binaries) + ':' + self.env['PATH']
        log = self.home / 'bspwm.log'
        palette = self.generated / 'bspwm/colors.conf'
        self.assertIn('message', self.apply('bspwm')['templates']['bspwm'])
        self.assertFalse(log.exists())
        self.assertIn('focused_border_color #123456', palette.read_text())

        self.env['REVENANT_WM_BACKEND'] = 'bspwm'
        self.assertIn('message', self.apply('bspwm')['templates']['bspwm'])
        self.assertIn('focused_border_color #123456', log.read_text())
        old_log = log.read_text()
        palette.write_text(palette.read_text() + '# local edit\n')
        self.assertIn('foreign or edited', self.apply('bspwm')['templates']['bspwm']['error'])
        self.assertEqual(log.read_text(), old_log)

    def test_adopts_unchanged_palette_with_legacy_kitty_seal(self):
        self.apply("kitty")
        path = self.generated / "kitty/revenant.conf"
        body = b"# Managed by Revenant. Do not edit.\nbackground #ffffff\n"
        path.write_bytes(body)

        def identity(entry):
            info = entry.stat()
            return info.st_dev, info.st_ino

        def digest(value):
            return hashlib.sha256(json.dumps(value, sort_keys=True).encode()).hexdigest()

        pin = digest([str(path), str(self.root), [], identity(self.root)])
        seal = digest([pin, identity(path.parent), identity(path), hashlib.sha256(body).hexdigest()])
        try:
            os.setxattr(path, 'user.revenant.kitty.v1', seal.encode())
        except OSError as error:
            if error.errno != errno.ENOTSUP:
                raise
            self.skipTest('legacy palettes need extended attributes')
        self.assertIn("message", self.apply("kitty")["templates"]["kitty"])
        self.assertIn("background #123456", path.read_text())

    def test_qt_palette_changes_notify_existing_qtct_directories(self):
        configs = []
        for tool in ('qt5ct', 'qt6ct'):
            config = self.root.parent / tool / f'{tool}.conf'
            config.parent.mkdir()
            config.write_bytes(b'[Appearance]\nstyle=Fusion\n')
            os.utime(config.parent, (1, 1))
            configs.append(config)
        contents = [(path.read_bytes(), path.stat().st_mtime_ns) for path in configs]
        self.assertIn('Live reload requested', self.apply('qt')['templates']['qt']['message'])
        notified = [path.parent.stat().st_mtime_ns for path in configs]
        self.assertTrue(all(stamp > 1_000_000_000 for stamp in notified))
        self.assertEqual(contents, [(path.read_bytes(), path.stat().st_mtime_ns) for path in configs])
        self.assertIn('message', self.apply('qt')['templates']['qt'])
        self.assertEqual(notified, [path.parent.stat().st_mtime_ns for path in configs])

    def test_gtk3_alternates_slots_and_only_edits_the_live_theme_name(self):
        base = self.home / 'share/themes/adw-gtk3-dark/gtk-3.0'
        base.mkdir(parents=True)
        for leaf in ('gtk.css', 'gtk-dark.css'):
            (base / leaf).write_text('window {}\n')
        for slot in ('RevenantGtkA', 'RevenantGtkB'):
            (base.parents[1] / slot).symlink_to(self.generated / 'gtk' / slot)
        config = self.root.parent / 'xsettingsd/xsettingsd.conf'
        config.parent.mkdir()
        initial = b'# settings\r\nNet/ThemeName "Adwaita" # desktop\r\nGtk/CursorThemeSize 24\r\n'
        config.write_bytes(initial)
        config.chmod(0o640)
        current = b'Adwaita'

        def reload(pidfd, signum):
            nonlocal current
            self.assertEqual((pidfd, signum), (41, signal.SIGHUP))
            current = worker['THEME_NAME'].search(config.read_bytes())[1]
            for leaf in ('gtk.css', 'gtk-dark.css'):
                self.assertTrue((self.generated / 'gtk' / current.decode() / 'gtk-3.0' / leaf).is_file())

        with patch.dict(os.environ, {**self.env, 'DISPLAY': ':fixture'}, clear=True):
            worker = runpy.run_path(str(WORKER))
            apply = worker['apply']
            with (patch.dict(apply.__globals__, xsettingsd_provider=lambda _: (config, 41, lambda: current)),
                  patch.object(signal, 'pidfd_send_signal', side_effect=reload) as request,
                  patch.object(os, 'listxattr', return_value=['security.selinux']),
                  patch.object(os, 'getxattr', return_value=b'config_home_t') as label):
                self.assertIn('switched live', apply(self.root, ['gtk'], PALETTE, [])['gtk']['message'])
                self.assertEqual(config.read_bytes(), initial.replace(b'Adwaita', b'RevenantGtkA'))
                a = self.generated / 'gtk/RevenantGtkA/gtk-3.0/gtk.css'
                first = a.read_bytes()
                self.assertIn('switched live', apply(self.root, ['gtk'], dict(PALETTE, bg='#654321'), [])['gtk']['message'])
                self.assertEqual(config.read_bytes(), initial.replace(b'Adwaita', b'RevenantGtkB'))
                self.assertEqual(a.read_bytes(), first)
                self.assertEqual(config.stat().st_mode & 0o777, 0o640)
                self.assertEqual(request.call_count, 2)
                label.side_effect = [b'config_home_t', b'different_t']
                existing = config.read_bytes()
                result = apply(self.root, ['gtk'], PALETTE, [])['gtk']
                self.assertIn('would change the SELinux label', result['error'])
                self.assertEqual(config.read_bytes(), existing)
                config.write_bytes(initial)
                result = apply(self.root, ['gtk'], PALETTE, [])['gtk']
                self.assertIn('matching the live selection', result['error'])
                self.assertEqual(config.read_bytes(), initial)
                self.assertEqual(request.call_count, 2)

    def test_kde_uses_native_tool_only_when_enabled(self):
        binaries = self.home / "bin"
        binaries.mkdir()
        tool = binaries / "plasma-apply-colorscheme"
        tool.write_text(
            '#!/bin/sh\numask 077\n'
            'test -s "$XDG_DATA_HOME/color-schemes/$1.colors" || exit 1\n'
            'printf "[General]\\nColorScheme=%s\\n" "$1" > "$XDG_CONFIG_HOME/kdeglobals"\n'
        )
        tool.chmod(0o700)
        self.env["PATH"] = str(binaries) + ":" + os.defpath
        globals_file = self.root.parent / "kdeglobals"
        self.apply("kitty")
        self.assertFalse(globals_file.exists())
        self.assertIn("Selected RevenantA", self.apply("kde")["templates"]["kde"]["message"])
        self.assertIn("already selected", self.apply("kde")["templates"]["kde"]["message"])
        self.assertIn("Selected RevenantB", self.apply("kde", palette=dict(PALETTE, bg="#654321"))
                      ["templates"]["kde"]["message"])
        self.assertIn("ColorScheme=RevenantB", globals_file.read_text())
