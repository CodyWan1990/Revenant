import errno
import fcntl
import importlib.util
import json
import os
from pathlib import Path
import pty
import select
import shutil
import signal
import struct
import subprocess
import tempfile
import termios
import time
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[2]


class Installer(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix='revenant-install-')
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.src = self.root / 'source'
        self.src.mkdir()
        self.home = self.root / 'home'
        self.home.mkdir()
        self.config = self.root / 'custom config'
        self.target = self.config / 'quickshell/revenant'
        self.bin = self.root / 'bin'
        self.bin.mkdir()
        self.log = self.root / 'commands'
        self.env = dict(PATH=f'{self.bin}:/usr/bin:/bin', HOME=str(self.home),
                        XDG_CONFIG_HOME=str(self.config), XDG_STATE_HOME=str(self.root / 'state'),
                        XDG_CACHE_HOME=str(self.root / 'cache'), XDG_DATA_HOME=str(self.root / 'data'),
                        XDG_RUNTIME_DIR=str(self.root / 'runtime'), LOG=str(self.log),
                        TERM='dumb', LC_ALL='C.UTF-8')
        self.put('shell.qml', '// first version\n')
        self.put('i3/revenant.config', '# rules\n')
        self.put('i3/revenant-keys.config', '# keys\n')
        self.put('i3/starter/config', 'include ~/.config/quickshell/revenant/i3/revenant.config\n')
        for rel in ('install.sh', 'scripts/install/shell-copy.py', 'scripts/i3/i3_config.py'):
            if (ROOT / rel).exists():
                (self.src / rel).parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(ROOT / rel, self.src / rel)
        for name in ('sudo', 'apt-get', 'apt-cache', 'dpkg', 'pacman', 'dnf', 'i3-msg', 'curl', 'systemctl', 'make', 'fc-list'):
            self.fake(name, 'echo "unexpected: $0 $*" >> "$LOG"; exit 91')
        self.fake('i3', 'echo "i3 $*" >> "$LOG"; [ "$1" = -C ] && [ "${REJECT_I3:-0}" = 0 ]')
        self.fake('git', '''case " $* " in
*' clone '*|*' pull '*|*' fetch '*) echo "unexpected git $*" >> "$LOG"; exit 91;;
*) exec /usr/bin/git "$@";;
esac''')
        self.fake('qs', '''case "$*" in
--version) echo 'Quickshell 0.3.0';;
list*) printf '%s\\n' "${QS_LIST:-[]}";;
*) echo "unexpected qs $*" >> "$LOG"; exit 91;;
esac''')

    def fake(self, name, body):
        path = self.bin / name
        path.write_text('#!/bin/sh\n' + body + '\n')
        path.chmod(0o755)

    def put(self, rel, text):
        path = self.src / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
        return path

    def install(self, *args, env=None):
        result = subprocess.run(['bash', str(self.src / 'install.sh'), *args], cwd=self.home,
                                env=self.env | (env or {}), stdin=subprocess.DEVNULL,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=20)
        return result.returncode, result.stdout

    def fresh(self):
        code, out = self.install('--fresh', '--no-packages', '--yes')
        self.assertEqual(code, 0, out)
        self.assertTrue((self.target / '.installed-from.json').is_file(), out)

    def copy_helper(self):
        spec = importlib.util.spec_from_file_location('shell_copy', self.src / 'scripts/install/shell-copy.py')
        assert spec is not None and spec.loader is not None
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        return module

    def package_env(self, distro):
        release = self.root / 'os-release'
        release.write_text(f'ID={distro}\nVERSION_CODENAME=trixie\n')
        sysroot = self.root / 'system'
        (sysroot / 'usr/bin').mkdir(parents=True)
        xorg = sysroot / 'usr/bin/Xorg'
        xorg.touch()
        xorg.chmod(0o755)
        (sysroot / 'etc/X11').mkdir(parents=True)
        (sysroot / 'etc/X11/default-display-manager').write_text('existing\n')
        self.fake('apt-cache', 'echo "  Candidate: 1.0"')
        self.fake('pacman', '[ "$1" = -Si ]')
        self.fake('rpm', 'exit 1')
        self.fake('dpkg-query', 'exit 1')
        self.fake('dpkg', 'exit 1')
        self.fake('fc-list', "echo 'Cascadia Code NF'")
        self.fake('clipmenud', 'exit 0')  # A script stands in for the old implementation.
        self.fake('xwallpaper', 'exit 0')
        return {'REVENANT_OS_RELEASE': str(release), 'REVENANT_SYSTEM_ROOT': str(sysroot),
                'TMPDIR': str(self.root)}

    def test_fresh_debian_preview_shows_commands_without_mutation(self):
        env = self.package_env('debian')
        code, out = self.install('--fresh', '-n', '-y', env=env)
        self.assertEqual(code, 0, out)
        self.assertIn('would run: sudo apt-get install', out)
        self.assertIn('would run: git clone', out)
        self.assertNotIn('would run: sudo apt-get update', out)
        self.assertNotIn('lightdm-gtk-greeter', out)
        self.assertFalse(self.config.exists())
        self.assertFalse(self.log.exists(), out)

    def test_fresh_with_unavailable_quickshell_is_not_ready(self):
        env = self.package_env('debian')
        self.fake('apt-cache', "echo '  Candidate: (none)'")
        self.fake('qs', '[ "$1" != --version ] && [ "$1" = list ] && echo "[]"')
        for case, package_flags in (('no candidates', ()), ('manual', ('--no-packages',)), ('declined', ())):
            with self.subTest(case=case):
                args = ('--fresh', '--yes', *package_flags)
                code, out = self.install(*args, '--dry-run', env=env)
                self.assertEqual(code, 0, out)
                self.assertIn('deferred: check qs --version', out)
                self.assertNotIn('not ready', out)
                self.assertFalse(self.config.exists(), out)
                self.assertFalse(self.log.exists(), out)

                if case == 'declined':
                    self.fake('apt-cache', "echo '  Candidate: 1.0'")
                    code, out = self.terminal('--fresh', env=env, reply=['y', 'n', 'n', 'y', 'y'])
                    self.assertIn('skip: package transaction not approved', out)
                else:
                    code, out = self.install(*args, env=env)
                self.assertEqual(code, 1, out)
                self.assertIn('partial setup', out)
                self.assertIn('applied: shell copy', out)
                self.assertIn('Quickshell 0.3 or later not verified', out)
                self.assertIn('not ready', out)
                self.assertIn('Install Quickshell 0.3 or later', out)
                self.assertNotIn('Use the new i3 config at your next login', out)
                self.assertTrue((self.target / '.installed-from.json').is_file(), out)
                self.assertTrue((self.config / 'i3/config').is_file(), out)
                calls = self.log.read_text().splitlines()
                self.assertTrue(calls and all(line.startswith('i3 -C ') for line in calls), calls)
                shutil.rmtree(self.config)
                self.log.unlink()

    def test_fresh_arch_combines_sync_upgrade_and_install(self):
        env = self.package_env('arch')
        code, out = self.install('--fresh', '-n', '-y', env=env)
        self.assertEqual(code, 0, out)
        self.assertRegex(out, r'would run: sudo pacman -Syu .*i3-wm')
        self.assertNotIn('pacman -S ', out)
        self.assertFalse(self.log.exists(), out)

    def test_fresh_fedora_reports_failed_transaction_without_repo_write(self):
        env = self.package_env('fedora')
        self.fake('sudo', 'echo "sudo $*" >> "$LOG"; exit 42')
        code, out = self.install('--fresh', '-y', env=env)
        self.assertEqual(code, 1, out)
        self.assertIn('partial setup', out)
        self.assertIn('error: package transaction failed', out)
        calls = [line for line in self.log.read_text().splitlines() if line.startswith('sudo ')]
        self.assertEqual(len(calls), 1, (calls, out))
        self.assertTrue(calls[0].startswith('sudo dnf install '), calls)
        self.assertNotIn('copr enable', calls[0])

    def test_fresh_foreign_blocks_package_stage(self):
        env = self.package_env('ubuntu')
        self.target.mkdir(parents=True)
        (self.target / 'unowned').touch()
        code, out = self.install('--fresh', '-y', env=env)
        self.assertEqual(code, 3, out)
        self.assertNotIn('Packages', out)
        self.assertFalse(self.log.exists(), out)

    def test_package_stage_cannot_be_enabled_by_environment(self):
        env = {'setup_packages': '1', 'REVENANT_OS_RELEASE': str(self.root / 'missing')}
        for args in (('-y',), ('--fresh', '--no-packages', '-n', '-y')):
            with self.subTest(args=args):
                code, out = self.install(*args, env=env)
                self.assertEqual(code, 0, out)
                self.assertNotIn('Packages', out)
                self.assertFalse(self.log.exists(), out)

    def test_fresh_without_python_prints_manual_prerequisite(self):
        for cmd in ('dirname', 'readlink'):
            path = shutil.which(cmd)
            assert path is not None, cmd
            (self.bin / cmd).symlink_to(path)
        proc = subprocess.run(['/bin/bash', str(self.src / 'install.sh'), '--fresh', '-y'],
                              env=self.env | {'PATH': str(self.bin)}, stdin=subprocess.DEVNULL,
                              capture_output=True, text=True, timeout=10)
        self.assertEqual(proc.returncode, 1, proc.stdout + proc.stderr)
        self.assertIn('sudo apt-get install python3', proc.stdout)
        self.assertFalse(self.config.exists())
        self.assertFalse(self.log.exists())

    def test_fresh_ubuntu_skips_unavailable_package_and_uses_private_build(self):
        env = self.package_env('ubuntu')
        cache = self.root / 'cache/clipmenu'
        cache.mkdir(parents=True)
        marker = cache / 'keep'
        marker.write_text('keep\n')
        self.fake('apt-cache', '''for p do :; done
[ "$p" != quickshell ] || { echo '  Candidate: (none)'; exit 0; }
echo '  Candidate: 1.0' ''')
        self.fake('sudo', 'echo "sudo $*" >> "$LOG"')
        self.fake('git', '''case "$1" in
clone) printf 'clone cwd=%s\n' "$PWD" >> "$LOG"; mkdir clipmenu;;
*) echo "unexpected git $*" >> "$LOG"; exit 91;;
esac''')
        self.fake('make', '[ "$*" = "-s -C clipmenu" ] && [ -d clipmenu ]')
        code, out = self.terminal('--fresh', '-y', env=env, reply=['n', 'y'])
        self.assertEqual(code, 0, out)
        self.assertIn('not in local package metadata: quickshell', out)
        self.assertIn('applied: clipmenu source install completed', out)
        log = self.log.read_text().splitlines()
        self.assertNotIn('quickshell', next(line for line in log if 'sudo apt-get install' in line).split())
        self.assertFalse(any('apt-get update' in line or 'git pull' in line for line in log), log)
        self.assertIn('sudo make -s -C clipmenu install', log)
        clone = Path(next(line.split('=', 1)[1] for line in log if line.startswith('clone cwd=')))
        self.assertEqual(clone.parent, self.root)
        self.assertTrue(clone.name.startswith('revenant-build.'), clone)
        self.assertFalse(clone.exists())
        self.assertEqual(marker.read_text(), 'keep\n')

    def test_default_missing_has_no_side_effects(self):
        code, out = self.install('--yes', '--no-packages')
        self.assertEqual(code, 0, out)
        self.assertIn('./install.sh --fresh --dry-run', out)
        self.assertFalse(self.config.exists())
        self.assertFalse(self.log.exists())

    def test_help_and_usage(self):
        code, out = self.install('--help', env={'HOME': ''})
        self.assertEqual(code, 0, out)
        self.assertIn('--fresh', out)
        self.assertEqual(self.install('operand')[0], 2)
        self.assertFalse(self.config.exists())

    def test_managed_preview_update_retains_rollback_and_noop_is_exact(self):
        self.fresh()
        old = self.target.stat().st_ino
        self.put('shell.qml', '// second version\n')
        self.put('scripts/new.sh', '#!/bin/sh\n').chmod(0o755)
        code, out = self.install('-n', '-y')
        self.assertEqual(code, 0, out)
        self.assertIn('update: shell.qml', out)
        self.assertIn('add: scripts/new.sh', out)
        self.assertEqual(self.target.stat().st_ino, old)
        code, out = self.install()
        self.assertEqual(code, 0, out)
        self.assertIn('Use --yes to apply', out)
        self.assertNotIn('[y/N]', out)
        code, out = self.install('-y')
        self.assertEqual(code, 0, out)
        backups = list(self.target.parent.glob('revenant.before-*'))
        self.assertEqual(len(backups), 1, out)
        self.assertEqual(backups[0].stat().st_ino, old)
        self.assertEqual((backups[0] / 'shell.qml').read_text(), '// first version\n')
        self.assertEqual((self.target / 'scripts/new.sh').stat().st_mode & 0o777, 0o755)
        snapshot = {p.name: p.stat().st_ino for p in self.target.parent.iterdir()}
        code, out = self.install('-y')
        self.assertEqual(code, 0, out)
        self.assertIn('unchanged', out)
        self.assertEqual({p.name: p.stat().st_ino for p in self.target.parent.iterdir()}, snapshot)

    def test_selinux_labels_allow_preview_and_atomic_update(self):
        self.fresh()
        self.put('shell.qml', '// incoming\n')
        helper = self.copy_helper()
        entries = ('.', 'i3', 'shell.qml', '.installed-from.json')
        old = {entry: (self.target / entry).stat().st_ino for entry in entries}
        inspected = {}

        def labelled(fd):
            path = Path(os.readlink(f'/proc/self/fd/{fd}'))
            inspected.setdefault(path, set()).add(os.fstat(fd).st_ino)
            return ['security.selinux']

        # Simulate SELinux's mandatory label without setting it on this host.
        with (patch.dict(os.environ, self.env, clear=True),
              patch.object(os, 'listxattr', side_effect=labelled),
              patch.object(os, 'getxattr', side_effect=AssertionError('read xattr value')),
              patch.object(os, 'setxattr', side_effect=AssertionError('wrote xattr')),
              patch.object(os, 'removexattr', side_effect=AssertionError('removed xattr'))):
            kind, _, plan = helper.shell_plan(self.src, self.target, 'update')
            self.assertEqual(kind, 'change')
            for entry in entries:
                self.assertEqual(inspected[self.target / entry], {old[entry]})
            self.assertEqual(list(self.target.parent.iterdir()), [self.target])
            backup = helper.shell_apply(self.src, self.target, 'update', plan[0])

        self.assertEqual((backup / 'shell.qml').read_text(), '// first version\n')
        self.assertEqual((self.target / 'shell.qml').read_text(), '// incoming\n')
        self.assertEqual(list(self.target.parent.glob('.revenant.recovery-*')), [])
        stages = [path for path in inspected if path.parent == self.target.parent
                  and path.name.startswith('.revenant.recovery-')]
        stage, = stages
        for entry in entries:
            with self.subTest(entry=entry):
                self.assertEqual((backup / entry).stat().st_ino, old[entry])
                new = (self.target / entry).stat().st_ino
                self.assertNotEqual(new, old[entry])
                self.assertIn(new, inspected[stage / entry])
                self.assertIn(new, inspected[self.target / entry])

    def test_selinux_does_not_exempt_other_xattrs(self):
        self.fresh()
        self.put('shell.qml', '// incoming\n')
        helper = self.copy_helper()
        cases = (('.', ['user.local', 'user.note']), ('i3', ['system.posix_acl_access']),
                 ('.installed-from.json', ['user.marker']), ('shell.qml', ['security.capability']))
        with patch.dict(os.environ, self.env, clear=True):
            for entry, attrs in cases:
                path = self.target / entry
                inode = path.stat().st_ino

                def labelled(fd):
                    return ['security.selinux', *attrs] if os.fstat(fd).st_ino == inode else ['security.selinux']

                with self.subTest(entry=entry), patch.object(os, 'listxattr', side_effect=labelled):
                    with self.assertRaises(helper.Blocked) as refusal:
                        helper.shell_plan(self.src, self.target, 'update')
                    message = str(refusal.exception)
                    self.assertIn(path.name, message)
                    for attr in attrs:
                        self.assertIn(attr, message)
                    self.assertNotIn('security.selinux', message)
        self.assertEqual(list(self.target.parent.iterdir()), [self.target])
        self.assertEqual((self.target / 'shell.qml').read_text(), '// first version\n')

    def test_selinux_does_not_exempt_staged_xattr(self):
        self.fresh()
        self.put('shell.qml', '// incoming\n')
        helper = self.copy_helper()
        old = self.target.stat().st_ino

        def labelled(fd):
            path = Path(os.readlink(f'/proc/self/fd/{fd}'))
            if path.name == 'shell.qml' and path.parent.name.startswith('.revenant.recovery-'):
                return ['security.selinux', 'user.staged']
            return ['security.selinux']

        with patch.dict(os.environ, self.env, clear=True), patch.object(os, 'listxattr', side_effect=labelled):
            plan = helper.shell_plan(self.src, self.target, 'update')[2]
            with self.assertRaisesRegex(OSError, r'shell\.qml: .*user\.staged'):
                helper.shell_apply(self.src, self.target, 'update', plan[0])

        self.assertEqual(list(self.target.parent.iterdir()), [self.target])
        self.assertEqual(self.target.stat().st_ino, old)
        self.assertEqual((self.target / 'shell.qml').read_text(), '// first version\n')

    def test_local_edits_collision_and_active_copy_are_blocked(self):
        self.fresh()
        self.put('shell.qml', '// second version\n')
        (self.root / 'runtime/quickshell').mkdir(parents=True)
        active = json.dumps([{'config_path': str(self.target / 'shell.qml'), 'pid': 9999}])
        code, out = self.install('-y', env={'QS_LIST': active})
        self.assertEqual(code, 3, out)
        self.assertIn('running', out)
        (self.target / 'shell.qml').write_text('// local\n')
        self.put('themes/added.json', '{}')
        (self.target / 'themes').mkdir()
        (self.target / 'themes/added.json').write_text('{}')
        code, out = self.install('-y')
        self.assertEqual(code, 3, out)
        self.assertIn('shell.qml', out)
        self.assertIn('extra: themes', out)
        self.assertEqual((self.target / 'shell.qml').read_text(), '// local\n')
        self.assertEqual(list(self.target.parent.glob('revenant.before-*')), [])

    def test_foreign_link_and_relative_xdg(self):
        self.target.parent.mkdir(parents=True)
        self.target.symlink_to(self.root / 'missing')
        self.assertEqual(self.install('-y')[0], 0)
        code, out = self.install('--fresh', '-y', '--no-packages')
        self.assertEqual(code, 3, out)
        self.assertIn('link', out)
        self.assertTrue(self.target.is_symlink())
        self.assertEqual(self.install('-n', env={'XDG_CONFIG_HOME': '../unsafe'})[0], 3)
        self.assertFalse(self.log.exists())

    def test_legacy_requires_complete_historical_baseline(self):
        def git(*args):
            return subprocess.check_output(['git', '-C', str(self.root), *args], env=self.env, text=True).strip()
        self.put('.gitignore', 'private\n')
        git('init', '-q')
        git('add', 'source')
        git('-c', 'user.name=Test', '-c', 'user.email=test@example.invalid', 'commit', '-qm', 'baseline')
        for path in self.src.rglob('*'):
            if '.git' not in path.relative_to(self.src).parts:
                path.chmod(0o755 if path.is_dir() or path.stat().st_mode & 0o100 else 0o644)
        shutil.copytree(self.src, self.target, ignore=shutil.ignore_patterns('.git'))
        marker = self.target / '.installed-from'
        marker.write_text(f'{self.src}\n{git("rev-parse", "--short", "HEAD")}\n')
        code, out = self.install('-y')
        self.assertEqual(code, 0, out)
        self.assertTrue(marker.exists())
        self.put('shell.qml', '// incoming\n')
        extra = self.target / 'private'
        extra.touch()
        code, out = self.install('-y')
        self.assertEqual(code, 3, out)
        self.assertIn('private', out)
        extra.unlink()
        code, out = self.install('-y')
        self.assertEqual(code, 0, out)
        self.assertFalse(marker.exists())
        self.assertTrue((self.target / '.installed-from.json').exists())

    def test_i3_rejected_never_publishes_and_existing_requires_phrase(self):
        self.fresh()
        i3 = self.config / 'i3/config'
        i3.write_text('# custom\n')
        code, out = self.install('--i3-starter', '-y')
        self.assertEqual(code, 3, out)
        self.assertIn('interactive terminal', out)
        self.assertEqual(i3.read_text(), '# custom\n')
        i3.unlink()
        code, out = self.install('--i3-starter', '-y', env={'REJECT_I3': '1'})
        self.assertEqual(code, 1, out)
        self.assertFalse(i3.exists(), out)
        self.assertNotIn('unexpected', self.log.read_text())

    def test_i3_refuses_resolved_revenant_data_overlap(self):
        self.fresh()
        folder = self.config / 'i3'
        main = folder / 'config'
        main.write_text('# custom\n')
        notes = folder / 'notepad.md'
        notes.write_text('my notes\n')
        state = Path(self.env['XDG_STATE_HOME']) / 'revenant'
        state.parent.mkdir()
        for label, alias in (('state', state), ('settings', self.config / 'revenant')):
            with self.subTest(label=label):
                alias.symlink_to(folder, target_is_directory=True)
                self.addCleanup(alias.unlink, missing_ok=True)
                preview, plan = self.install('--i3-starter', '-n', '-y')
                code, out = self.terminal('--i3-starter', '-y', reply='replace i3')
                self.assertEqual((main.read_text(), (alias / 'notepad.md').is_file()),
                                 ('# custom\n', True), out)
                self.assertEqual((alias / 'notepad.md').read_text(), 'my notes\n')
                self.assertEqual(list(self.config.glob('i3*.bak')), [])
                for status, text in ((preview, plan), (code, out)):
                    self.assertEqual(status, 3, text)
                    self.assertIn(f'overlaps Revenant {label}', text)
                code, out = self.terminal('--fresh', '--no-packages', '-y', reply='y')
                self.assertEqual(code, 0, out)
                self.assertIn(f'overlaps Revenant {label}', out)
                self.assertEqual(main.read_text(), '# custom\n')
                self.assertFalse(main.with_suffix('.bak').exists())
                alias.unlink()

    def test_i3_rechecks_state_alias_after_staged_validation(self):
        self.fresh()
        folder = self.config / 'i3'
        main = folder / 'config'
        main.write_text('# custom\n')
        (folder / 'notepad.md').write_text('my notes\n')
        state = Path(self.env['XDG_STATE_HOME']) / 'revenant'
        state.parent.mkdir()
        self.fake('i3', '[ "$1" = -C ] && ln -s -- "$I3_FOLDER" "$STATE_ALIAS"')
        code, out = self.terminal('--i3-starter', '-y', reply='replace i3',
                                  env={'I3_FOLDER': str(folder), 'STATE_ALIAS': str(state)})
        self.assertTrue(state.is_symlink(), out)
        self.assertEqual(main.read_text(), '# custom\n', out)
        self.assertEqual((state / 'notepad.md').read_text(), 'my notes\n')
        self.assertEqual(list(self.config.glob('i3*.bak')), [])
        self.assertEqual(list(self.config.glob('.i3.recovery-*')), [])
        self.assertEqual(code, 3, out)
        self.assertIn('overlaps Revenant state', out)

    def test_i3_quickshell_default_blocks_fresh_starter_and_append(self):
        shutil.copy2(ROOT / 'i3/starter/config', self.src / 'i3/starter/config')
        self.target.parent.mkdir(parents=True)
        default = self.target.parent / 'shell.qml'
        default.write_text('// other shell\n')
        main = self.config / 'i3/config'
        code, out = self.install('--fresh', '--no-packages', '-y')
        self.assertEqual(code, 0, out)  # Copy succeeds; optional i3 setup is blocked.
        self.assertTrue((self.target / 'shell.qml').is_file(), out)
        self.assertFalse(main.exists(), out)
        self.assertIn('hides named configurations', out)
        self.assertNotIn('Start Revenant manually when ready', out)
        main.parent.mkdir()
        main.write_text('# custom\n')
        code, out = self.terminal('--fresh', '--no-packages', '-y', reply='y')
        self.assertEqual(code, 0, out)
        self.assertEqual(main.read_text(), '# custom\n', out)
        self.assertIn('hides named configurations', out)
        self.assertFalse(main.with_suffix('.bak').exists())
        self.assertEqual(default.read_text(), '// other shell\n')
        self.assertFalse(self.log.exists(), out)

    def test_i3_quickshell_manifest_and_environment_block_named_launch(self):
        self.fresh()
        main = self.config / 'i3/config'
        original = main.read_bytes()
        manifest = self.target.parent / 'manifest.conf'
        manifest.write_text('revenant = other\n')
        code, out = self.install('--i3-starter', '-n', '-y')
        self.assertEqual(code, 3, out)
        self.assertIn('manifest.conf', out)
        self.assertEqual(manifest.read_text(), 'revenant = other\n')
        manifest.unlink()
        for variable in ('QS_MANIFEST', 'QS_CONFIG_PATH'):
            with self.subTest(variable=variable):
                code, out = self.install('--i3-starter', '-y', env={variable: '/elsewhere'})
                self.assertEqual(code, 3, out)
                self.assertIn(f'unset {variable}', out)
        self.assertEqual(main.read_bytes(), original)
        self.assertEqual(list(self.config.glob('i3*.bak')), [])

    def test_i3_append_rechecks_quickshell_default_after_staged_validation(self):
        self.fresh()
        main = self.config / 'i3/config'
        main.write_text('# custom\n')
        default = self.target.parent / 'shell.qml'
        self.fake('i3', '''[ "$1" = -C ] || exit 91
case "$3" in
    */.config.recovery-*) printf '// other shell\\n' > "$DEFAULT_SHELL";;
esac''')
        code, out = self.terminal('--fresh', '--no-packages', '-y', reply='y',
                                  env={'DEFAULT_SHELL': str(default)})
        self.assertEqual(default.read_text(), '// other shell\n', out)
        self.assertEqual(main.read_text(), '# custom\n', out)
        self.assertFalse(main.with_suffix('.bak').exists())
        self.assertEqual(list(main.parent.glob('.config.recovery-*')), [])
        self.assertEqual(code, 1, out)
        self.assertIn('hides named configurations', out)

    def test_i3_starter_rejects_named_entrypoint_redirect_during_validation(self):
        self.fresh()
        main = self.config / 'i3/config'
        main.write_text('# custom\n')
        entry = self.target / 'shell.qml'
        other = self.put('other/shell.qml', '// other shell\n')
        self.fake('i3', '[ "$1" = -C ] && ln -sf -- "$OTHER" "$ENTRY"')
        code, out = self.terminal('--i3-starter', '-y', reply='replace i3',
                                  env={'OTHER': str(other), 'ENTRY': str(entry)})
        self.assertEqual(entry.resolve(), other, out)
        self.assertEqual(main.read_text(), '# custom\n', out)
        self.assertEqual(list(self.config.glob('i3*.bak')), [])
        self.assertEqual(code, 3, out)
        self.assertIn('linked shell entrypoint', out)

    def test_starter_backup_collision(self):
        self.fresh()
        (self.config / 'i3/config').write_text('# custom\n')
        old = self.config / 'i3.bak'
        old.mkdir()
        (old / 'config').write_text('# retained\n')
        code, out = self.terminal('--i3-starter', '--yes', reply='replace i3')
        self.assertEqual(code, 0, out)
        backup = self.config / 'i3.1.bak/config'
        self.assertEqual(backup.read_text(), '# custom\n')
        self.assertEqual((old / 'config').read_text(), '# retained\n')
        self.assertIn(str(backup.parent), out)

    def test_i3_append_preserves_existing_revenant_startup(self):
        self.fresh()
        main = self.config / 'i3/config'
        launches = ('qs --config revenant', 'quickshell -c revenant',
                    f'qs --path "{self.target / "shell.qml"}"',
                    f'/usr/bin/quickshell -d --path="{self.target}"',
                    'qs --config=revenant', 'qs -crevenant',
                    'qs --config revenant/', 'qs --config=revenant/')
        uncertain = ('env QT_QPA_PLATFORM=xcb qs -c revenant',
                     'sleep 1 && qs -c "$SHELL_NAME"', 'qs -c "$SHELL_NAME"')
        for command in launches + uncertain:
            with self.subTest(command=command):
                original = f'# custom\nexec --no-startup-id {command}\n'
                main.write_text(original)
                code, out = self.terminal('--fresh', '--no-packages', '-y', reply='y')
                self.assertEqual(code, 0, out)
                self.assertEqual(main.read_text(), original, out)
                self.assertEqual(list(main.parent.glob('config*.bak')), [], out)
                reason = ('existing Revenant startup' if command in launches
                          else 'cannot rule out an existing Quickshell startup')
                self.assertIn(f'skip: {reason}; integrate i3 manually', out)

    def test_i3_append_does_not_mistake_ipc_or_another_config_for_startup(self):
        self.fresh()
        main = self.config / 'i3/config'
        original = ('# custom\n'
                    'exec --no-startup-id qs -c revenant ipc call shell launcher\n'
                    'exec_always --no-startup-id quickshell --config=revenant-tools\n'
                    f'exec qs -p "{self.target.parent / "other/shell.qml"}"\n'
                    'bindsym Mod4+F1 exec qs -c revenant ipc call shell settings\n')
        main.write_text(original)
        code, out = self.terminal('--fresh', '--no-packages', '-y', reply='y')
        self.assertEqual(code, 0, out)
        self.assertTrue(main.read_text().startswith(original), out)
        self.assertEqual(main.read_text().splitlines().count('exec --no-startup-id qs -c revenant'), 1, out)
        self.assertEqual(main.with_suffix('.bak').read_text(), original)

    def test_i3_append_rechecks_path_launch_after_staged_validation(self):
        self.fresh()
        main = self.config / 'i3/config'
        other = self.put('other/shell.qml', '// other shell\n')
        alias = self.root / 'alias.qml'
        alias.symlink_to(other)
        original = f'exec --no-startup-id qs --path "{alias}"\n'
        main.write_text(original)
        self.fake('i3', '''[ "$1" = -C ] || exit 91
case "$3" in
    */.config.recovery-*) ln -sf -- "$REVENANT_ENTRY" "$PATH_ALIAS";;
esac''')
        code, out = self.terminal('--fresh', '--no-packages', '-y', reply='y',
                                  env={'REVENANT_ENTRY': str(self.target / 'shell.qml'), 'PATH_ALIAS': str(alias)})
        self.assertEqual(alias.resolve(), self.target / 'shell.qml', out)
        self.assertEqual(code, 1, out)
        self.assertIn('integration files changed', out)
        self.assertEqual(main.read_text(), original, out)
        self.assertFalse(main.with_suffix('.bak').exists())
        self.assertEqual(list(main.parent.glob('.config.recovery-*')), [])

    def test_append_backup_collision(self):
        self.fresh()
        config = self.config / 'i3/config'
        config.write_text('# custom\n')
        old = config.with_suffix('.bak')
        old.write_text('# retained\n')
        code, out = self.terminal('--fresh', '--no-packages', '--yes', reply='y')
        self.assertEqual(code, 0, out)
        self.assertEqual(config.with_suffix('.1.bak').read_text(), '# custom\n')
        self.assertEqual(old.read_text(), '# retained\n')
        self.assertIn('include', config.read_text())

    def test_stale_shell_plan_does_not_republish(self):
        self.fresh()
        self.put('shell.qml', '// previewed\n')
        script = str(self.src / 'scripts/install/shell-copy.py')
        command = ['python3', '-B', script]
        paths = [str(self.src), str(self.target), 'update']
        result = subprocess.run(command + ['plan', *paths], env=self.env, capture_output=True, text=True, check=True)
        token = result.stdout.splitlines()[0].split()[1]
        self.put('shell.qml', '// not approved\n')
        actual = subprocess.run(command + ['apply', *paths, token], env=self.env, capture_output=True, text=True)
        self.assertEqual(actual.returncode, 3, actual.stderr)
        self.assertIn('plan changed', actual.stderr)
        self.assertEqual((self.target / 'shell.qml').read_text(), '// first version\n')
        self.assertEqual(list(self.target.parent.glob('revenant.before-*')), [])

    def test_swap_rollback_when_backup_cannot_publish(self):
        self.fresh()
        self.put('shell.qml', '// new\n')
        code = '''
import importlib.util, sys
from pathlib import Path
src, dest = map(Path, sys.argv[1:])
spec = importlib.util.spec_from_file_location('copy', src / 'scripts/install/shell-copy.py')
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
real_rename = mod.rename
def reject_backup(fd, old, new, flags):
    if new.startswith('revenant.before-'):
        filename = Path(f'/proc/self/fd/{fd}') / new
        assert (dest / 'shell.qml').read_text() == '// new\\n'
        filename.mkdir()  # Simulate another writer obtaining the backup name.
    real_rename(fd, old, new, flags)
mod.rename = reject_backup
plan = mod.shell_plan(src, dest, 'update')[2]
try:
    mod.shell_apply(src, dest, 'update', plan[0])
except FileExistsError:
    pass
else:
    raise AssertionError('the backup obstruction was ignored')
'''
        old = self.target.stat().st_ino
        result = subprocess.run(['python3', '-B', '-c', code, str(self.src), str(self.target)],
                                env=self.env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.target.stat().st_ino, old)
        self.assertEqual((self.target / 'shell.qml').read_text(), '// first version\n')
        self.assertEqual(list(self.target.parent.glob('.revenant.recovery-*')), [])
        backup, = self.target.parent.glob('revenant.before-*')
        self.assertEqual(list(backup.iterdir()), [])

    def test_manifest_validation_and_unknown_paths(self):
        self.fresh()
        marker = self.target / '.installed-from.json'
        original = marker.read_text()
        self.put('shell.qml', '// incoming\n')
        for raw in ('{"version":1,"version":1}', original.replace('"shell.qml"', '"../outside"'),
                    original.replace(str(self.src), str(self.home))):
            with self.subTest(raw=raw):
                marker.write_text(raw)
                code, out = self.install('-y')
                self.assertEqual(code, 3, out)
                self.assertIn('.installed-from.json', out)
                self.assertEqual(marker.read_text(), raw)
        marker.write_text(original)
        (self.target / 'shell.qml').unlink()
        code, out = self.install('-y')
        self.assertEqual(code, 3, out)
        self.assertIn('missing: shell.qml', out)
        self.assertFalse((self.target / 'shell.qml').exists())

    def test_fresh_preview_does_not_create_any_paths(self):
        code, out = self.install('--fresh', '--no-packages', '-n', '-y')
        self.assertEqual(code, 0, out)
        self.assertIn('i3 -C', out)
        self.assertIn('would apply', out)
        self.assertFalse(self.config.exists())
        self.assertFalse(self.log.exists())
        self.assertEqual(list(self.home.iterdir()), [])

    def test_competing_i3_publication_is_rejected_and_first_completes(self):
        self.fresh()
        folder = self.config / 'i3'
        shutil.rmtree(folder)
        ready, release = self.root / 'ready', self.root / 'release'
        self.fake('i3', '''[ "$1" = -C ] || exit 91
: > "$READY"
while [ ! -e "$RELEASE" ]; do sleep 0.02; done''')
        with subprocess.Popen(['bash', str(self.src / 'install.sh'), '--i3-starter', '-y'],
                              env=self.env | {'READY': str(ready), 'RELEASE': str(release)},
                              stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              text=True, start_new_session=True) as first:
            try:
                deadline = time.monotonic() + 8
                while not ready.exists() and first.poll() is None and time.monotonic() < deadline:
                    time.sleep(0.02)
                self.assertTrue(ready.exists())
                self.assertFalse(folder.exists())
                code, out = self.install('--i3-starter', '-y')
                self.assertEqual(code, 3, out)
                self.assertIn('another installer', out)
                self.assertFalse(folder.exists())
                release.touch()
                out, _ = first.communicate(timeout=10)
                self.assertEqual(first.returncode, 0, out)
            finally:
                if first.poll() is None:
                    os.killpg(first.pid, signal.SIGKILL)
        self.assertTrue((folder / 'config').is_file())
        code, out = self.install('--i3-starter', '-y')
        self.assertEqual(code, 0, out)
        self.assertIn('starter unchanged', out)
        self.assertEqual(list(self.config.glob('i3*.bak')), [])

    def terminal(self, *args, reply=None, width=40, env=None):
        replies = iter([reply] if isinstance(reply, str) else (reply or []))
        master, slave = pty.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack('HHHH', 24, width, 0, 0))
        with subprocess.Popen(['bash', str(self.src / 'install.sh'), *args], cwd=self.home,
                              env=self.env | (env or {}), stdin=slave, stdout=slave, stderr=slave,
                              start_new_session=True) as p:
            os.close(slave)
            try:
                data = bytearray()
                deadline = time.monotonic() + 15
                while True:
                    timeout = max(0, deadline - time.monotonic())
                    if not select.select([master], [], [], timeout)[0]:
                        self.fail(f'installer did not finish: {data!r}')
                    try:
                        data.extend(os.read(master, 4096))
                    except OSError as e:
                        if e.errno != errno.EIO:
                            raise
                        break
                    if data.endswith(b'[y/N] ') or data.endswith(b'to replace the entire i3 directory: '):
                        answer = next(replies, None)
                        if answer is not None:
                            os.write(master, answer.encode() + b'\n')
                return p.wait(timeout=2), data.decode().replace('\r\n', '\n')
            finally:
                if p.poll() is None:
                    os.killpg(p.pid, signal.SIGKILL)
                os.close(master)

    def test_terminal_dry_run_no_prompt_and_blank_declines(self):
        self.fresh()
        self.put('shell.qml', '// second version\n')
        code, out = self.terminal('-n', '-y')
        self.assertEqual(code, 0, out)
        self.assertNotIn('[y/N]', out)
        self.assertNotIn('\x1b', out)
        code, out = self.terminal(reply='', width=80, env={'TERM': 'xterm', 'NO_COLOR': '1'})
        self.assertEqual(code, 0, out)
        self.assertIn('Apply this shell update? [y/N]', out)
        self.assertNotIn('\x1b', out)
        self.assertEqual((self.target / 'shell.qml').read_text(), '// first version\n')


if __name__ == '__main__':
    unittest.main()