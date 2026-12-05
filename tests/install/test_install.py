import errno
import fcntl
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import pty
import re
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
        for rel in ('install.sh', 'scripts/install/shell-copy.py', 'scripts/i3/i3_config.py',
                    'scripts/shared/integration_io.py'):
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
list*)
    if [ "$LC_ALL" = C ]; then echo 'WARN: Qt switched from C to C.UTF-8'; fi
    printf '%s\\n' "${QS_LIST:-[]}";;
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
        for name in ('Xorg', 'startx'):
            path = sysroot / 'usr/bin' / name
            path.touch()
            path.chmod(0o755)
        (sysroot / 'etc/X11').mkdir(parents=True)
        (sysroot / 'etc/X11/default-display-manager').write_text('existing\n')
        gtk = sysroot / 'usr/share/themes/adw-gtk3-dark/gtk-3.0'
        gtk.mkdir(parents=True)
        for css in ('gtk.css', 'gtk-dark.css'):
            (gtk / css).write_text('installed fixture\n')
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

    def backports_env(self):
        env = self.package_env('debian')
        apt = self.root / 'apt'
        parts = apt / 'sources.list.d'
        parts.mkdir(parents=True)
        lists = self.root / 'apt-lists'
        lists.mkdir()
        self.fake('apt-config', '''[ "$*" = 'shell parts Dir::Etc::sourceparts/d' ] || exit 91
printf "parts='/etc/apt/sources.list.d/'\\n"''')
        real_apt = shutil.which('apt-get', path='/usr/bin:/bin')
        if real_apt is None:
            self.skipTest('APT required for source lookup fixture')
        self.fake('apt-get', f'''[ "$1" = indextargets ] || exit 91
exec {real_apt} -o "Dir::Etc=$APT_FIXTURE" -o "Dir::State::lists=$APT_LISTS" \\
    -o "Dir::Cache::pkgcache=$APT_FIXTURE/pkgcache.bin" \\
    -o "Dir::Cache::srcpkgcache=$APT_FIXTURE/srcpkgcache.bin" "$@"''')
        self.fake('apt-cache', '''for p do :; done
case "$p" in
quickshell) echo '  Candidate: (none)';;
*) echo '  Candidate: 1.0';;
esac''')
        self.fake('dpkg', '''case "$1" in
--compare-versions|--print-architecture) exec /usr/bin/dpkg "$@";;
*) exit 1;;
esac''')
        self.fake('qs', '''case "$1" in
--version) if [ -f "$QS_INSTALLED" ]; then echo 'Quickshell 0.3.0'; else echo 'Quickshell 0.2.1'; fi;;
list) echo '[]';;
*) exit 91;;
esac''')
        self.fake('sudo', '''printf 'sudo %s %s\\n' "$1" "$2" >> "$LOG"
case "$1 $2" in
'/bin/sh -c')
    [ "$5" = /etc/apt/sources.list.d/revenant-trixie-backports.sources ] || exit 91
    if [ "${RACE_SOURCE:-0}" = 1 ]; then ln -s "$RACE_TARGET" "$APT_FIXTURE/sources.list.d/${5##*/}"; fi
    /bin/sh -c "$3" "$4" "$APT_FIXTURE/sources.list.d/${5##*/}" "$6";;
'apt-get update')
    [ "$*" = 'apt-get update -q -o APT::Update::Error-Mode=any' ] || exit 91
    [ "${FAIL_REFRESH:-0}" != 1 ] && touch "$REFRESHED";;
'apt-get install')
    shift 2
    printf 'install %s\\n' "$*" >> "$LOG"
    case "$*" in
       *' quickshell/trixie-backports')
           [ "${FAIL_INSTALL:-0}" != 1 ] && [ -f "$REFRESHED" ] && touch "$QS_INSTALLED";;
       *) :;;
    esac;;
*) exit 91;;
esac''')
        env |= {'APT_FIXTURE': str(apt), 'APT_LISTS': str(lists),
                'REFRESHED': str(self.root / 'refreshed'), 'QS_INSTALLED': str(self.root / 'qs-installed')}
        return env, parts / 'revenant-trixie-backports.sources'

    def test_debian_backports_literal_yes_installs_separately(self):
        env, source = self.backports_env()
        code, out = self.terminal('--fresh', '--yes', env=env, reply=['YES', 'n'])
        self.assertEqual(code, 0, out)
        prompt = out.index('Type YES to enable Debian Backports: ')
        for detail in ('Quickshell 0.3 or later', 'permanent APT source', 'https://deb.debian.org/debian',
                       '/etc/apt/sources.list.d/revenant-trixie-backports.sources', 'apt-get update',
                       'apt-get install -y -q --no-remove quickshell/trixie-backports'):
            self.assertIn(detail, out[:prompt])
        self.assertEqual(source.read_text(), 'Types: deb\nURIs: https://deb.debian.org/debian\n'
                         'Suites: trixie-backports\nComponents: main\n'
                         'Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg\n')
        self.assertEqual(source.stat().st_mode & 0o777, 0o644)
        calls = self.log.read_text().splitlines()
        targeted, ordinary = [line for line in calls if line.startswith('install ')]
        self.assertEqual(targeted, 'install -y -q --no-remove quickshell/trixie-backports')
        for call in calls:
            self.assertNotRegex(call, r' -t |--target-release|Default-Release|apt-get (dist-)?upgrade')
        self.assertIn(' i3 ', ordinary)
        self.assertNotIn('trixie-backports', ordinary)
        self.assertNotIn('quickshell', ordinary)
        self.assertIn('Quickshell 0.3.0 is installed.', out)

    def test_debian_backports_yes_does_not_approve_general_packages(self):
        env, _ = self.backports_env()
        code, out = self.terminal('--fresh', env=env, reply=['y', 'YES', 'n', 'n', 'n', 'n'])
        self.assertEqual(code, 0, out)
        self.assertIn('skip: package transaction not approved', out)
        installs = [line for line in self.log.read_text().splitlines() if line.startswith('install ')]
        self.assertEqual(installs, ['install -y -q --no-remove quickshell/trixie-backports'])

    def assert_backports_install_failure(self, ordinary_reply):
        env, source = self.backports_env()
        code, out = self.terminal('--fresh', env=env | {'FAIL_INSTALL': '1'},
                                  reply=['y', 'YES', ordinary_reply, 'n', 'n', 'n', 'n', 'n'])
        self.assertEqual(code, 1, out)
        self.assertTrue(source.is_file(), out)
        self.assertTrue(Path(env['REFRESHED']).is_file(), out)
        self.assertFalse(Path(env['QS_INSTALLED']).exists(), out)
        self.assertIn('Backports Quickshell install failed', out)
        self.assertIn('not verified (found: 0.2.1)', out)
        self.assertIn('not ready to run', out)
        self.assertNotIn('Quickshell 0.3.0 is installed.', out)
        self.assertIn('Install the listed packages?', out)
        installs = [line for line in self.log.read_text().splitlines() if line.startswith('install ')]
        self.assertEqual(installs[0], 'install -y -q --no-remove quickshell/trixie-backports')
        return out, installs[1:]

    def test_debian_backports_install_failure_preserves_bundle_refusal(self):
        out, ordinary = self.assert_backports_install_failure('n')
        self.assertEqual(ordinary, [], out)
        self.assertIn('skip: package transaction not approved', out)
        self.assertNotIn('applied: package transaction completed', out)

    def test_debian_backports_install_failure_allows_approved_bundle(self):
        out, ordinary = self.assert_backports_install_failure('y')
        (bundle,) = ordinary
        self.assertTrue(bundle.startswith('install -y -q --no-remove '), bundle)
        self.assertIn('i3', bundle.split())
        self.assertNotRegex(bundle, r'quickshell|backports| -t |--target-release|Default-Release')
        self.assertIn('applied: package transaction completed', out)

    def test_debian_backports_rejects_nonliteral_yes_even_with_yes_flag(self):
        env, source = self.backports_env()
        for reply in ('yes', 'YeS', 'y', '', ' YES', 'YES ', 'YES please', 'Y\0ES'):
            with self.subTest(reply=reply):
                code, out = self.terminal('--fresh', '--yes', env=env, reply=[reply, 'n'])
                self.assertEqual(code, 1, out)
                self.assertIn('Debian Backports was not confirmed', out)
                self.assertIn('not ready to run', out)
                self.assertFalse(source.exists(), out)
                self.assertFalse(Path(env['REFRESHED']).exists(), out)
                self.assertFalse(Path(env['QS_INSTALLED']).exists(), out)
        calls = self.log.read_text().splitlines()
        self.assertFalse(any('trixie-backports' in call or call == 'sudo /bin/sh -c' for call in calls), calls)

    def test_debian_backports_requires_tty_even_with_yes_flag(self):
        env, source = self.backports_env()
        code, out = self.install('--fresh', '--yes', env=env)
        self.assertEqual(code, 1, out)
        self.assertIn('requires an interactive terminal and literal YES', out)
        self.assertNotIn('Type YES to enable', out)
        self.assertIn('not ready to run', out)
        self.assertFalse(source.exists(), out)
        self.assertFalse(Path(env['REFRESHED']).exists(), out)

    def test_debian_backports_preview_describes_but_never_prompts_or_writes(self):
        env, source = self.backports_env()
        code, out = self.terminal('--fresh', '--yes', '--dry-run', env=env)
        self.assertEqual(code, 0, out)
        self.assertIn(str(source.name), out)
        self.assertIn('creating the source requires typing YES', out)
        self.assertNotIn('Type YES to enable', out)
        self.assertFalse(list(source.parent.iterdir()), out)
        self.assertFalse(list(source.parent.parent.glob('*pkgcache.bin')), out)
        self.assertFalse(self.log.exists(), out)

    def test_debian_backports_package_stage_is_not_used_in_default_or_no_packages_modes(self):
        env, source = self.backports_env()
        for args in (('--yes',), ('--fresh', '--no-packages', '--yes')):
            with self.subTest(args=args):
                _, out = self.install(*args, env=env)
                self.assertNotIn('Packages\n', out)
                self.assertNotIn(source.name, out)
        self.assertFalse(list(source.parent.iterdir()))
        self.assertFalse(any(line.startswith('sudo ') for line in self.log.read_text().splitlines()))

    def test_debian_backports_existing_unfetched_sources_are_kept(self):
        env, source = self.backports_env()
        apt = source.parent.parent
        deb822 = ('Types: deb\nURIs: https://example.invalid/debian\n'
                  'Suites: trixie\n trixie-backports\nComponents: main\n')
        legacy = 'deb [signed-by=/usr/share/keyrings/debian-archive-keyring.gpg] https://example.invalid/debian trixie-backports main\n'
        for config, text in ((source.parent / 'mirror.sources', deb822), (apt / 'sources.list', legacy)):
            with self.subTest(config=config):
                config.write_text(text)
                code, out = self.terminal('--fresh', '--yes', env=env, reply='n')
                self.assertEqual(code, 0, out)
                self.assertNotIn('Type YES to enable', out)
                self.assertIn('keep: existing Debian Backports source', out)
                self.assertTrue(Path(env['REFRESHED']).exists(), out)
                self.assertIn('Quickshell 0.3.0 is installed.', out)
                self.assertEqual(config.read_text(), text)
                self.assertFalse(source.exists(), out)
                config.unlink()
                Path(env['QS_INSTALLED']).unlink()
                Path(env['REFRESHED']).unlink()

    def cache_backports_alias(self, env, codename):
        arch = subprocess.check_output(['/usr/bin/dpkg', '--print-architecture'], text=True).strip()
        lists = Path(env['APT_LISTS'])
        prefix = 'example.invalid_debian_dists_oldstable-backports'
        packages = f'Package: fixture-package\nVersion: 1\nArchitecture: {arch}\n\n'.encode()
        (lists / f'{prefix}_main_binary-{arch}_Packages').write_bytes(packages)
        (lists / f'{prefix}_Release').write_text(
            f'Origin: Debian\nLabel: Debian Backports\nSuite: oldstable-backports\nCodename: {codename}\n'
            f'Architectures: {arch}\nComponents: main\nSHA256:\n'
            f' {hashlib.sha256(packages).hexdigest()} {len(packages)} main/binary-{arch}/Packages\n')
        # Verify that real APT reads this alias and its codename from our cache.
        result = subprocess.check_output(['apt-get', 'indextargets', '-o', 'Dir::Cache::pkgcache=',
                                          '-o', 'Dir::Cache::srcpkgcache=', '--format', '$(RELEASE) $(CODENAME)',
                                          'Created-By: Packages'], env=self.env | env, text=True)
        self.assertIn(f'oldstable-backports {codename}', result.splitlines())

    def check_backports_alias_needs_consent(self, codename):
        env, source = self.backports_env()
        alias = source.with_name('alias.list')
        text = 'deb https://example.invalid/debian oldstable-backports main\n'
        alias.write_text(text)
        if codename:
            self.cache_backports_alias(env, codename)
        code, out = self.terminal('--fresh', '--yes', env=env, reply=['no', 'n'])
        self.assertIn('Type YES to enable Debian Backports', out)
        self.assertEqual(code, 1, out)
        self.assertIn('Debian Backports was not confirmed', out)
        self.assertNotIn('keep: existing Debian Backports source', out)
        self.assertFalse(source.exists(), out)
        self.assertFalse(Path(env['REFRESHED']).exists(), out)
        self.assertFalse(Path(env['QS_INSTALLED']).exists(), out)
        self.assertFalse(list(source.parent.parent.glob('*pkgcache.bin')), out)
        self.assertEqual(alias.read_text(), text)
        code, out = self.terminal('--fresh', '--yes', env=env, reply=['YES', 'n'])
        self.assertEqual(code, 0, out)
        self.assertIn('Suites: trixie-backports\n', source.read_text())
        self.assertEqual(alias.read_text(), text)
        self.assertIn('install -y -q --no-remove quickshell/trixie-backports', self.log.read_text().splitlines())

    def test_debian_backports_unverified_alias_requires_literal_yes(self):
        self.check_backports_alias_needs_consent(None)

    def test_debian_backports_bookworm_alias_requires_literal_yes(self):
        self.check_backports_alias_needs_consent('bookworm-backports')

    def test_debian_backports_alias_with_cached_trixie_codename_is_reused(self):
        env, source = self.backports_env()
        alias = source.with_name('alias.list')
        text = 'deb https://example.invalid/debian oldstable-backports main\n'
        alias.write_text(text)
        self.cache_backports_alias(env, 'trixie-backports')
        code, out = self.terminal('--fresh', '--yes', env=env, reply='n')
        self.assertEqual(code, 0, out)
        self.assertIn('keep: existing Debian Backports source', out)
        self.assertNotIn('Type YES to enable', out)
        self.assertFalse(source.exists(), out)
        self.assertEqual(alias.read_text(), text)
        self.assertIn('install -y -q --no-remove quickshell/trixie-backports', self.log.read_text().splitlines())

    def test_debian_backports_does_not_treat_inactive_references_as_enabled(self):
        env, source = self.backports_env()
        apt = source.parent.parent
        entries = {
            apt / 'sources.list': '# deb https://deb.debian.org/debian trixie-backports main\n',
            source.parent / 'ignored.sources.bak': ('Types: deb\nURIs: https://deb.debian.org/debian\n'
                                                    'Suites: trixie-backports\nComponents: main\n'),
        }
        entries[source.parent / 'disabled.sources'] = entries[source.parent / 'ignored.sources.bak'] + 'Enabled: no\n'
        for path, text in entries.items():
            path.write_text(text)
        code, out = self.terminal('--fresh', '--yes', env=env, reply=['YES', 'n'])
        self.assertEqual(code, 0, out)
        self.assertIn('Type YES to enable Debian Backports', out)
        self.assertTrue(source.is_file(), out)
        for path, text in entries.items():
            self.assertEqual(path.read_text(), text)

    def test_debian_backports_refresh_failure_stops_install_and_reports_retained_source(self):
        env, source = self.backports_env()
        code, out = self.terminal('--fresh', '--yes', env=env | {'FAIL_REFRESH': '1'}, reply='YES')
        self.assertEqual(code, 1, out)
        self.assertIn('APT index refresh failed; package installation was not attempted', out)
        self.assertIn('The new source remains', out)
        self.assertIn('not ready to run', out)
        self.assertTrue(source.is_file(), out)
        self.assertIn('sudo apt-get update', self.log.read_text())
        self.assertNotIn('sudo apt-get install', self.log.read_text())
        self.assertFalse(Path(env['QS_INSTALLED']).exists(), out)

    def assert_refresh_failure_blocks_fallbacks(self, *, backports):
        env, _ = self.backports_env()
        if not backports:
            Path(env['REVENANT_OS_RELEASE']).write_text('ID=ubuntu\nVERSION_CODENAME=noble\n')
        shutil.rmtree(Path(env['REVENANT_SYSTEM_ROOT']) / 'usr/share/themes')
        # Missing source-built tools, a missing terminal and a candidate GTK
        # theme would otherwise be offered.
        (self.bin / 'xwallpaper').unlink()
        (self.config / 'i3').mkdir(parents=True)
        (self.config / 'i3/config').write_text('set $mod Mod4\nbindsym $mod+Return exec kitty\n')
        for name in ('bash', 'dirname', 'readlink', 'python3', 'sed', 'sort', 'grep',
                     'head', 'mktemp', 'chmod', 'ln', 'rm', 'touch'):
            path = shutil.which(name)
            assert path is not None
            (self.bin / name).symlink_to(path)
        env |= {'PATH': str(self.bin), 'FAIL_REFRESH': '1'}
        code, out = self.terminal('--fresh', '--yes', env=env,
                                  reply=['YES' if backports else 'y', 'y', 'y', 'y', 'y', 'y'])
        self.assertEqual(code, 1, out)
        self.assertIn('APT index refresh failed', out)
        self.assertIn('not ready to run', out)
        calls = self.log.read_text().splitlines()
        self.assertEqual(calls.count('sudo apt-get update'), 1, out)
        self.assertFalse(any('apt-get install' in call for call in calls), calls)
        self.assertNotIn('Build and install clipmenu', out)
        self.assertNotIn('Build and install xwallpaper', out)
        self.assertNotRegex('\n'.join(calls), r'git .*fetch|curl |install -DT')
        self.assertIn('APT index refresh failed; Kitty installation skipped', out)
        self.assertIn('APT index refresh failed; theme setup skipped', out)

    def test_backports_refresh_failure_blocks_kitty_and_gtk(self):
        self.assert_refresh_failure_blocks_fallbacks(backports=True)

    def test_configured_refresh_failure_blocks_kitty_and_gtk(self):
        self.assert_refresh_failure_blocks_fallbacks(backports=False)

    def test_debian_backports_contrib_mirror_still_requires_literal_yes(self):
        env, source = self.backports_env()
        text = 'deb https://example.invalid/debian trixie-backports contrib\n'
        existing = source.parent.parent / 'sources.list'
        existing.write_text(text)
        code, out = self.terminal('--fresh', '--yes', env=env, reply=['YES', 'n'])
        self.assertIn('Type YES to enable Debian Backports', out)
        self.assertEqual(code, 0, out)
        self.assertIn('Components: main\n', source.read_text())
        self.assertEqual(existing.read_text(), text)
        self.assertIn('install -y -q --no-remove quickshell/trixie-backports', self.log.read_text().splitlines())

    def test_debian_backports_does_not_add_a_potentially_conflicting_binary_source(self):
        env, source = self.backports_env()
        native = subprocess.check_output(['/usr/bin/dpkg', '--print-architecture'], text=True).strip()
        foreign = 'arm64' if native != 'arm64' else 'amd64'
        uri = 'https://deb.debian.org/debian/'
        suite = 'trixie-backports'
        key = 'signed-by=/usr/share/keyrings/custom.gpg'
        for text in (f'deb-src [{key}] {uri} {suite} main\n',
                     f'deb [{key}] {uri} {suite} contrib\n',
                     f'deb [arch={foreign}] {uri} {suite} main\n',
                     f'deb [{key}] {uri} stable-backports main\n'):
            with self.subTest(entry=text):
                existing = source.with_name('existing.list')
                existing.write_text(text)
                code, out = self.terminal('--fresh', '--yes', env=env, reply='n')
                self.assertIn(f'no verified trixie-backports main binary Packages index for {native}', out)
                self.assertEqual(code, 1, out)
                self.assertIn('configure Backports manually', out)
                self.assertNotIn('Type YES to enable', out)
                self.assertEqual(existing.read_text(), text)
                self.assertFalse(source.exists(), out)
                self.assertFalse(Path(env['REFRESHED']).exists(), out)
                self.assertNotIn('sudo apt-get ', self.log.read_text())
                self.assertIn('not ready to run', out)

    def test_debian_backports_never_follows_or_overwrites_a_competing_source_path(self):
        env, source = self.backports_env()
        target = self.root / 'absent'
        code, out = self.terminal('--fresh', '--yes', env=env | {'RACE_SOURCE': '1', 'RACE_TARGET': str(target)},
                                  reply='YES')
        self.assertEqual(code, 1, out)
        self.assertIn('Could not create', out)
        self.assertEqual(source.readlink(), target)
        self.assertFalse(target.exists(), out)
        self.assertEqual(list(source.parent.iterdir()), [source])
        self.assertNotIn('sudo apt-get update', self.log.read_text())
        self.assertNotIn('sudo apt-get install', self.log.read_text())

    def theme_fixture(self):
        env = self.package_env('ubuntu')
        shutil.rmtree(self.root / 'system/usr/share/themes')
        self.fake('dpkg-query', "printf installed")
        self.fake('apt-cache', "echo '  Candidate: (none)'")
        self.fake('git', '''if [ "$1" = clone ]; then
    [ "$*" = 'clone -q --depth 1 https://github.com/lassekongo83/adw-gtk3 adw-gtk3' ] || exit 91
    echo 'theme clone' >> "$LOG"; mkdir adw-gtk3
else exec /usr/bin/git "$@"; fi''')
        self.fake('sass', 'echo "unexpected sass invocation" >> "$LOG"; exit 91')
        self.fake('ninja', 'echo "unexpected ninja invocation" >> "$LOG"; exit 91')
        self.fake('meson', '''[ "$*" = --version ] || echo "meson $*" >> "$LOG"
case "$*" in
  --version) echo 1.7.0;;
  'setup build adw-gtk3 --prefix=/usr --datadir=share --wrap-mode=nodownload') [ -d adw-gtk3 ];;
  'install -C build --destdir '*'/stage')
    theme="$5/usr/share/themes/adw-gtk3-dark"
    if [ "${THEME_RACE:-0}" = 1 ]; then
        existing="$XDG_DATA_HOME/themes/adw-gtk3-dark"
        mkdir -p "$existing"; echo custom > "$existing/sentinel"
    fi
    mkdir -p "$theme/gtk-3.0"
    echo index > "$theme/index.theme"
    echo dark > "$theme/gtk-3.0/gtk.css"
    echo dark > "$theme/gtk-3.0/gtk-dark.css";;
  *) echo 'unexpected meson invocation' >> "$LOG"; exit 91;;
esac''')
        return env

    def test_fresh_apt_theme_source_build_stages_and_publishes_dark_variant(self):
        env = self.theme_fixture()
        code, out = self.terminal('--fresh', '--yes', env=env, reply=['n', 'y', 'n'])
        self.assertEqual(code, 0, out)
        self.assertIn('https://github.com/lassekongo83/adw-gtk3', out)
        self.assertIn('GTK3 palette switching: installed the user dark base theme', out)
        base = self.root / 'data/themes/adw-gtk3-dark'
        self.assertEqual((base / 'gtk-3.0/gtk-dark.css').read_text(), 'dark\n')
        self.assertFalse(list(self.root.glob('revenant-build.*')))
        effects = self.log.read_text()
        self.assertIn('theme clone', effects)
        self.assertNotIn('unexpected', effects)
        self.assertNotIn('sudo', effects)

    def test_fresh_apt_theme_candidate_is_preferred_to_source(self):
        env = self.theme_fixture()
        self.fake('apt-cache', "echo '  Candidate: 6.0-1'")
        self.fake('sudo', '''[ "$*" = 'apt-get install -y -q --no-remove adw-gtk3' ] || exit 91
echo 'install theme package' >> "$LOG"
theme="$REVENANT_SYSTEM_ROOT/usr/share/themes/adw-gtk3-dark/gtk-3.0"
mkdir -p "$theme"
for css in gtk.css gtk-dark.css; do echo packaged > "$theme/$css"; done''')
        code, out = self.terminal('--fresh', '--yes', env=env, reply=['n', 'y'])
        self.assertEqual(code, 0, out)
        self.assertIn('GTK3 palette switching: installed adw-gtk3', out)
        self.assertIn('install theme package', self.log.read_text())
        self.assertNotIn('theme clone', self.log.read_text())

    def test_fresh_apt_theme_provisions_missing_build_tools_after_opt_in(self):
        env = self.theme_fixture() | {'PATH': str(self.bin)}
        for name in ('bash', 'dirname', 'readlink', 'python3', 'sed', 'sort', 'grep', 'head',
                     'mktemp', 'rm', 'mkdir', 'tar', 'gzip'):
            path = shutil.which(name, path='/usr/bin:/bin')
            assert path is not None
            (self.bin / name).symlink_to(path)
        (self.bin / 'sass').unlink()
        (self.bin / 'ninja').unlink()
        self.fake('uname', 'echo x86_64')
        self.fake('kitty', 'echo unexpected >> "$LOG"; exit 91')
        archive = self.root / 'sass-fixture.tar.gz'
        sass = self.root / 'dart-sass/sass'
        sass.parent.mkdir()
        sass.write_text('#!/bin/sh\necho "scratch sass" >> "$LOG"\n')
        sass.chmod(0o755)
        subprocess.run(['tar', '-czf', str(archive), '-C', str(self.root), 'dart-sass'], check=True)
        self.fake('curl', '''for arg; do url=$arg; done
[ "$url" = 'https://github.com/sass/dart-sass/releases/download/1.97.3/dart-sass-1.97.3-linux-x64.tar.gz' ] || exit 91
echo 'download Dart Sass' >> "$LOG"
/bin/cp "$SASS_FIXTURE" dart-sass.tar.gz''')
        self.fake('sha256sum', '''[ "$*" = '--check --status' ] || exit 91
read -r expected file
[ "$expected" = 049bb0a0171a776b82cbd1b0a644e43fbeafe8a67e851c077e2f0d1da6f28a86 ] &&
[ "$file" = dart-sass.tar.gz ] && /usr/bin/cmp -s "$file" "$SASS_FIXTURE" &&
[ "${REJECT_CHECKSUM:-0}" = 0 ]''')
        self.fake('sudo', '''[ "$*" = 'apt-get install -y -q --no-remove ninja-build' ] || exit 91
echo 'install ninja-build' >> "$LOG"
/bin/cp /bin/true "${0%/*}/ninja"''')
        meson = self.bin / 'meson'
        meson.write_text(meson.read_text().replace('[ -d adw-gtk3 ];;',
                                                  '[ -d adw-gtk3 ] && sass;;'))
        env['SASS_FIXTURE'] = str(archive)

        code, out = self.terminal('--fresh', '--yes', env=env, reply=['n', 'n'])
        self.assertEqual(code, 0, out)
        self.assertNotRegex(self.log.read_text() if self.log.exists() else '',
                            r'install ninja-build|download Dart Sass|theme clone')
        code, out = self.terminal('--fresh', '--yes', env=env | {'REJECT_CHECKSUM': '1'}, reply=['n', 'y'])
        self.assertEqual(code, 1, out)
        self.assertIn('Dart Sass checksum verification failed', out)
        self.assertNotIn('theme clone', self.log.read_text())
        code, out = self.terminal('--fresh', '--yes', env=env, reply=['n', 'y'])
        self.assertEqual(code, 0, out)
        self.assertIn('GTK3 palette switching: installed the user dark base theme', out)
        effects = self.log.read_text()
        self.assertIn('install ninja-build', effects)
        self.assertIn('download Dart Sass', effects)
        self.assertIn('scratch sass', effects)
        self.assertFalse((self.bin / 'sass').exists())
        self.assertFalse(list(self.root.glob('revenant-build.*')))

    def test_fresh_apt_theme_source_does_not_replace_competing_path(self):
        env = self.theme_fixture() | {'THEME_RACE': '1'}
        code, out = self.terminal('--fresh', '--yes', env=env, reply=['n', 'y'])
        self.assertEqual(code, 1, out)
        self.assertIn('dark base theme needed (source install failed)', out)
        theme = self.root / 'data/themes/adw-gtk3-dark'
        self.assertEqual([p.name for p in theme.iterdir()], ['sentinel'])
        self.assertEqual((theme / 'sentinel').read_text(), 'custom\n')
        self.assertNotIn('sudo', self.log.read_text())
        self.assertFalse(list(self.root.glob('revenant-build.*')))

    def test_fresh_apt_theme_disabled_and_declined_do_not_download(self):
        env = self.theme_fixture()
        code, out = self.install('--fresh', '--yes', '--no-packages', env=env)
        self.assertEqual(code, 0, out)
        self.assertIn('dark base theme needed (packages and downloads disabled', out)
        code, out = self.terminal('--fresh', '--yes', env=env, reply=['n', 'n'])
        self.assertEqual(code, 0, out)
        self.assertIn('dark base theme needed (upstream build not approved)', out)
        self.assertFalse((self.root / 'data/themes').exists())
        self.assertNotRegex(self.log.read_text(), r'theme clone|meson|sudo|unexpected')

    def test_fresh_package_plans_include_kitty(self):
        for distro, command in (('debian', 'apt-get install'), ('ubuntu', 'apt-get install'),
                                ('arch', 'pacman -Syu'), ('fedora', 'dnf install')):
            with self.subTest(distro=distro):
                shutil.rmtree(self.root / 'system', ignore_errors=True)
                env = self.package_env(distro)
                code, out = self.install('--fresh', '--dry-run', env=env)
                self.assertEqual(code, 0, out)
                self.assertRegex(out, rf'(?m)^  would run: sudo {command} .*\bkitty\b')
                self.assertFalse(self.log.exists(), out)

    def test_fresh_x11_plan_probes_server_and_tty_launcher_independently(self):
        for distro, server, xinit in (('debian', 'xserver-xorg', 'xinit'),
                                      ('ubuntu', 'xserver-xorg', 'xinit'),
                                      ('arch', 'xorg-server', 'xorg-xinit'),
                                      ('fedora', 'xorg-x11-server-Xorg', 'xorg-x11-xinit')):
            for missing, wanted, unwanted in (('startx', xinit, server), ('Xorg', server, xinit)):
                with self.subTest(distro=distro, missing=missing):
                    shutil.rmtree(self.root / 'system', ignore_errors=True)
                    env = self.package_env(distro)
                    (Path(env['REVENANT_SYSTEM_ROOT']) / 'usr/bin' / missing).unlink()
                    code, out = self.install('--fresh', '--dry-run', env=env)
                    self.assertEqual(code, 0, out)
                    plan, = (line.split() for line in out.splitlines()
                             if re.match(r'^  would run: sudo (apt-get install|pacman -Syu|dnf install) ', line))
                    self.assertIn(wanted, plan, out)
                    self.assertNotIn(unwanted, plan, out)
                    self.assertIn('readiness checks deferred until apply', out)
                    self.assertFalse(self.config.exists(), out)
                    self.assertFalse(self.log.exists(), out)

    def test_tty_login_advice_checks_both_executables_even_without_packages(self):
        for missing, advice in ((('startx',), 'sudo apt install xinit'),
                                (('Xorg',), 'sudo apt install xserver-xorg'),
                                (('Xorg', 'startx'), 'sudo apt install xserver-xorg xinit'),
                                ((), 'configure ~/.xinitrc to run exec i3 and use startx')):
            with self.subTest(missing=missing):
                shutil.rmtree(self.root / 'system', ignore_errors=True)
                shutil.rmtree(self.config, ignore_errors=True)
                self.log.unlink(missing_ok=True)
                env = self.package_env('ubuntu')
                sysroot = Path(env['REVENANT_SYSTEM_ROOT'])
                (sysroot / 'etc/X11/default-display-manager').unlink()
                for name in missing:
                    (sysroot / 'usr/bin' / name).unlink()
                code, out = self.install('--fresh', '--no-packages', '--yes', env=env)
                self.assertEqual(code, 0, out)
                if missing:
                    self.assertIn(f'Before login: {advice}', out.splitlines())
                    self.assertIn(f"X11 login prerequisites not detected: {' '.join(missing)}.", out)
                    self.assertNotIn('and use startx', out)
                    self.assertNotIn('login was not tested', out)
                    self.assertNotIn('Use the new i3 config at your next login', out)
                else:
                    self.assertIn(advice, out)
                self.assertTrue((self.config / 'i3/config').is_file(), out)
                self.assertFalse(any('sudo ' in line for line in self.log.read_text().splitlines()))

    def test_configured_lightdm_keeps_graphical_advice_without_startx(self):
        env = self.package_env('debian')
        sysroot = Path(env['REVENANT_SYSTEM_ROOT'])
        (sysroot / 'usr/bin/startx').unlink()
        (sysroot / 'etc/X11/default-display-manager').write_text('/usr/sbin/lightdm\n')
        code, out = self.install('--fresh', '--no-packages', '--yes', env=env)
        self.assertEqual(code, 0, out)
        self.assertIn('At your next X11 login, select i3 if offered by your login manager.', out)
        self.assertNotIn('startx', out)

    def test_tty_login_advice_reprobes_after_package_transaction(self):
        env = self.package_env('ubuntu')
        sysroot = Path(env['REVENANT_SYSTEM_ROOT'])
        (sysroot / 'etc/X11/default-display-manager').unlink()
        (sysroot / 'usr/bin/startx').unlink()
        for outcome in ('declined', 'failed', 'installed'):
            with self.subTest(outcome=outcome):
                shutil.rmtree(self.config, ignore_errors=True)
                self.log.unlink(missing_ok=True)
                self.fake('sudo', '''echo "sudo $*" >> "$LOG"
case " $* " in
  ' apt-get install '*' xinit '*) ;;
  *) exit 91;;
esac
[ "$OUTCOME" = installed ] || exit 42
/bin/touch "$REVENANT_SYSTEM_ROOT/usr/bin/startx"
/bin/chmod +x "$REVENANT_SYSTEM_ROOT/usr/bin/startx"''')
                args = env | {'OUTCOME': outcome}
                if outcome == 'declined':
                    code, out = self.terminal('--fresh', env=args, reply=['y', 'n', 'n', 'n', 'y', 'y'])
                    self.assertIn('skip: package transaction not approved', out)
                    self.assertNotIn('sudo ', self.log.read_text())
                else:
                    code, out = self.install('--fresh', '--yes', env=args)
                    self.assertRegex(self.log.read_text(), r'(?m)^sudo apt-get install .*\bxinit\b')
                self.assertEqual(code, int(outcome == 'failed'), out)
                self.assertEqual('and use startx' in out, outcome == 'installed', out)
                self.assertEqual('Before login: sudo apt install xinit' in out.splitlines(),
                                 outcome != 'installed', out)

    def test_fresh_debian_preview_shows_commands_without_mutation(self):
        env = self.package_env('debian')
        code, out = self.install('--fresh', '-n', '-y', env=env)
        self.assertEqual(code, 0, out)
        self.assertIn('would run: sudo apt-get install', out)
        self.assertIn('would run: git -C clipmenu fetch', out)
        self.assertNotIn('would run: sudo apt-get update', out)
        self.assertNotIn('trixie-backports', out)
        self.assertNotIn('lightdm-gtk-greeter', out)
        self.assertFalse(self.config.exists())
        self.assertFalse(self.log.exists(), out)

    def test_fresh_with_unavailable_quickshell_is_not_ready(self):
        env = self.package_env('ubuntu')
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

    def lightdm_boot_fixture(self, distro='fedora'):
        env = self.package_env(distro)
        sysroot = Path(env['REVENANT_SYSTEM_ROOT'])
        (sysroot / 'etc/X11/default-display-manager').unlink()
        (sysroot / 'etc/systemd/system').mkdir(parents=True)
        (sysroot / 'usr/share/xsessions').mkdir(parents=True)
        (sysroot / 'usr/share/xsessions/i3.desktop').write_text('[Desktop Entry]\nExec=i3\n')
        self.fake('dnf', '''case "$*" in
  --version) echo 'libdnf5 version 5.4.0.0';;
  'copr --help') [ -f "$HOME/plugin" ];;
  '--cacheonly repolist --enabled') [ ! -f "$HOME/copr" ] ||
    echo 'copr:copr.fedorainfracloud.org:errornointernet:quickshell Quickshell';;
  *) exit 91;;
esac''')
        self.fake('qs', '''case "$*" in
  --version) if [ -f "$HOME/quickshell" ]; then echo 'Quickshell 0.3.0'; else echo 'Quickshell 0.2.0'; fi;;
  list*) echo '[]';;
  *) exit 91;;
esac''')
        self.fake('rpm', '''case "$*" in
  '-q quickshell') exit 0;;
  '-q lightdm lightdm-gtk'|'-q lightdm'|'-q lightdm-gtk') [ -f "$HOME/lightdm" ];;
  *) exit 1;;
esac''')
        self.fake('pacman', '''case "$*" in
  '-Si '*) exit 0;;
  '-Q lightdm'|'-Q lightdm-gtk-greeter'|'-Q lightdm lightdm-gtk-greeter') [ -f "$HOME/lightdm" ];;
  '-Q '*) exit 0;;
  *) exit 91;;
esac''')
        self.fake('dpkg-query', '''for arg; do pkg=$arg; done
case "$pkg" in lightdm|lightdm-gtk-greeter) [ -f "$HOME/lightdm" ] || exit 1;; esac
printf installed''')
        self.fake('systemctl', '''case "$*" in
  'is-enabled lightdm.service') [ -L "$REVENANT_SYSTEM_ROOT/etc/systemd/system/display-manager.service" ] && echo enabled;;
  get-default) if [ -f "$HOME/graphical" ]; then echo graphical.target; else echo multi-user.target; fi;;
  *) exit 91;;
esac''')
        self.fake('sudo', '''echo "sudo $*" >> "$LOG"
case "$*" in
  'dnf install -y --skip-unavailable '*) case " $* " in *' lightdm lightdm-gtk '*) touch "$HOME/lightdm";; esac;;
  'pacman -Syu --needed --noconfirm lightdm lightdm-gtk-greeter'|'apt-get install -y -q --no-remove lightdm lightdm-gtk-greeter') touch "$HOME/lightdm";;
  'dnf install -y dnf5-plugins') touch "$HOME/plugin";;
  'dnf -y copr enable errornointernet/quickshell') [ -f "$HOME/plugin" ] && touch "$HOME/copr";;
  'dnf upgrade -y quickshell') [ -f "$HOME/copr" ] && touch "$HOME/quickshell";;
  'systemctl enable lightdm.service') [ -f "$HOME/lightdm" ] &&
    ln -s /usr/lib/systemd/system/lightdm.service "$REVENANT_SYSTEM_ROOT/etc/systemd/system/display-manager.service";;
  'systemctl set-default graphical.target') touch "$HOME/graphical";;
  *) exit 91;;
esac''')
        return env

    def test_fedora_copr_and_lightdm_after_explicit_approval(self):
        env = self.lightdm_boot_fixture()
        (Path(env['REVENANT_SYSTEM_ROOT']) / 'usr/bin/startx').unlink()
        code, out = self.install('--fresh', '--dry-run', '-y', env=env)
        self.assertEqual(code, 0, out)
        self.assertIn('would offer https://copr.fedorainfracloud.org/coprs/errornointernet/quickshell/', out)
        self.assertFalse(self.log.exists(), out)
        code, out = self.terminal('--fresh', '-y', env=env, reply=['y', 'y', 'n'], width=160)
        self.assertEqual(code, 0, out)
        self.assertIn('Quickshell 0.3.0 is installed.', out)
        self.assertIn('LightDM: enabled for graphical boot; not started.', out)
        self.assertIn('At your next X11 login, select i3 if offered by your login manager.', out)
        self.assertNotIn('and use startx', out)
        calls = self.log.read_text().splitlines()
        self.assertIn(' lightdm lightdm-gtk', calls[0])
        self.assertEqual(calls[1:4], ['sudo dnf install -y dnf5-plugins',
                                     'sudo dnf -y copr enable errornointernet/quickshell',
                                     'sudo dnf upgrade -y quickshell'])
        self.assertTrue(calls[4].startswith('i3 -C '), calls)
        self.assertEqual(calls[5:], ['sudo systemctl enable lightdm.service',
                                     'sudo systemctl set-default graphical.target'])

    def test_fedora_yes_does_not_enable_copr_or_replace_display_manager(self):
        env = self.lightdm_boot_fixture()
        alias = Path(env['REVENANT_SYSTEM_ROOT']) / 'etc/systemd/system/display-manager.service'
        alias.symlink_to('/usr/lib/systemd/system/gdm.service')
        code, out = self.install('--fresh', '-y', env=env)
        self.assertEqual(code, 1, out)
        self.assertIn('Revenant is not ready to run.', out)
        self.assertEqual(str(alias.readlink()), '/usr/lib/systemd/system/gdm.service')
        self.assertNotRegex(self.log.read_text(), r'copr enable|dnf5-plugins|lightdm|systemctl')

    def test_lightdm_boot_parity_on_arch_debian_and_ubuntu(self):
        for distro in ('arch', 'debian', 'ubuntu'):
            with self.subTest(distro=distro):
                for path in (self.root / 'system', self.home, self.config):
                    shutil.rmtree(path, ignore_errors=True)
                self.home.mkdir()
                self.log.unlink(missing_ok=True)
                env = self.lightdm_boot_fixture(distro)
                (self.home / 'quickshell').touch()
                code, out = self.terminal('--fresh', '-y', env=env, reply=['y', 'n'], width=160)
                self.assertEqual(code, 0, out)
                self.assertIn('LightDM: enabled for graphical boot; not started.', out)
                calls = self.log.read_text().splitlines()
                expected = ('sudo pacman -Syu --needed --noconfirm' if distro == 'arch'
                            else 'sudo apt-get install -y -q --no-remove')
                self.assertEqual(calls[0], f'{expected} lightdm lightdm-gtk-greeter')
                self.assertTrue(calls[1].startswith('i3 -C '), calls)
                self.assertEqual(calls[2:], ['sudo systemctl enable lightdm.service',
                                             'sudo systemctl set-default graphical.target'])

    def test_arch_repair_enables_existing_lightdm_without_replacing_i3(self):
        env = self.lightdm_boot_fixture('arch')
        (self.home / 'quickshell').touch()
        (self.home / 'lightdm').touch()
        code, out = self.install('--fresh', '--no-packages', '-y', env=env)
        self.assertEqual(code, 0, out)
        self.assertNotIn('systemctl', self.log.read_text())
        main = self.config / 'i3/config'
        original = main.read_text() + '\n# Keep this customization\n'
        main.write_text(original)
        self.log.unlink()
        code, out = self.terminal('--fresh', '-y', env=env | {'REJECT_I3': '1'},
                                  reply=['y', 'n'], width=160)
        self.assertEqual(code, 1, out)
        self.assertIn('existing i3 config could not be validated', out)
        self.assertNotIn('sudo systemctl', self.log.read_text())
        self.log.unlink()
        code, out = self.terminal('--fresh', '-y', env=env, reply=['y', 'n'], width=160)
        self.assertEqual(code, 0, out)
        self.assertIn('LightDM: enabled for graphical boot; not started.', out)
        self.assertEqual(main.read_text(), original)
        calls = self.log.read_text().splitlines()
        self.assertTrue(calls[0].startswith('i3 -C '), calls)
        self.assertEqual(calls[1:], ['sudo systemctl enable lightdm.service',
                                     'sudo systemctl set-default graphical.target'])

    def test_fedora_wallpaper_bad_archive_is_not_extracted(self):
        env = self.terminal_fixture()
        (self.root / 'os-release').write_text('ID=fedora\nVERSION_ID=44\n')
        (self.bin / 'xwallpaper').unlink()
        (self.bin / 'kitty').symlink_to(env['KITTY_FIXTURE'])
        for name in ('mktemp', 'rm', 'sha256sum'):
            tool = shutil.which(name)
            assert tool is not None
            (self.bin / name).symlink_to(tool)
        self.fake('rpm', 'exit 0')
        self.fake('curl', '''for arg; do url=$arg; done
[ "$url" = 'https://github.com/stoeckmann/xwallpaper/releases/download/v0.7.6/xwallpaper-0.7.6.tar.xz' ] || exit 91
echo 'download wallpaper' >> "$LOG"
printf bad > release.tar.xz''')
        self.fake('tar', 'echo "unexpected extraction" >> "$LOG"; exit 91')
        code, out = self.terminal('--fresh', '-y', env=env, reply=['n', 'y'], width=160)
        self.assertEqual(code, 1, out)
        self.assertIn('xwallpaper release checksum verification failed', out)
        effects = self.log.read_text()
        self.assertIn('download wallpaper', effects)
        self.assertNotRegex(effects, r'unexpected|install xwallpaper')
        self.assertFalse(list(self.root.glob('revenant-build.*')))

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

    def test_clipmenu_revision_mismatch_never_runs_make(self):
        env = self.package_env('ubuntu')
        self.fake('sudo', 'echo "sudo $*" >> "$LOG"')
        self.fake('git', '''case " $* " in
*' init '*) mkdir -p clipmenu;;
*' fetch '*|*' checkout '*) :;;
*' rev-parse '*) printf '%040d\\n' 0;;
*' clone '*) mkdir clipmenu;;
*) exec /usr/bin/git "$@";;
esac''')
        self.fake('make', 'echo "make ran" >> "$LOG"')
        code, out = self.terminal('--fresh', '-y', env=env, reply='y', width=180)
        self.assertEqual(code, 1, out)
        self.assertIn('Clipmenu checkout revision mismatch', out)
        self.assertNotIn('make ran', self.log.read_text())
        self.assertNotIn('source install completed', out)

    def clip_stage_fixture(self):
        files = {f'bin/{name}': '0755' for name in
                 ('clipctl', 'clipdel', 'clipdelmenu', 'clipmenu', 'clipmenud', 'clipserve')}
        files.update({f'share/man/man1/{name}.1': '0644' for name in
                      ('clipctl', 'clipdel', 'clipdelmenu', 'clipmenu', 'clipmenud', 'clipserve')})
        files.update({'share/man/man5/clipmenu.conf.5': '0644',
                      'lib/systemd/user/clipmenud.service': '0644'})
        self.fake('git', '''case " $* " in
*' init '*) mkdir clipmenu;;
*' fetch '*) printf 'fetch cwd=%s\\n' "$PWD" >> "$LOG"
    [ "$7" = https://github.com/cdown/clipmenu.git ] || exit 91;;
*' checkout '*) :;;
*' rev-parse '*) echo 0216a931f3233588835408678505d44a6b12716a;;
*) exec /usr/bin/git "$@";;
esac''')
        self.fake('make', '''for arg; do case "$arg" in DESTDIR=*) stage=${arg#DESTDIR=};; esac; done
# Model make -C and the pinned install recipe's unquoted DESTDIR expansion.
cd clipmenu || exit 91
case "$stage" in ''|*[[:space:]]*) exit 91;; esac
base=$PWD/$stage/usr/local
case "$stage" in /*) base=$stage/usr/local;; esac
printf '%s\\n' "$base" > "$TMPDIR/stage-path"
for f in ''' + ' '.join(files) + '''; do
    mkdir -p "$base/${f%/*}"
    printf '%s' "$f" > "$base/$f"
done
case "${STAGE_CASE:-}" in
missing) rm "$base/bin/clipserve";;
unexpected) touch "$base/bin/extra";;
symlink) rm "$base/bin/clipserve"; ln -s clipctl "$base/bin/clipserve";;
hardlink) rm "$base/bin/clipserve"; ln "$base/bin/clipctl" "$base/bin/clipserve";;
parent) mv "$base/bin" "$base/bins"; ln -s bins "$base/bin";;
esac''')
        sudo = self.bin / 'sudo'
        sudo.write_text('''#!/usr/bin/python3 -I
import os
from pathlib import Path
import subprocess
import sys

args = sys.argv[1:]
with open(os.environ['LOG'], 'a') as log:
    if args[0] in ('apt-get', 'pacman', 'dnf'):
        print('sudo', *args, file=log)
        sys.exit(0)
    assert len(args) == 6 and args[:4] == ['/usr/bin/python3', '-I', '-S', '-c'], args[:4]
    assert args[-1] in ('clipmenu', 'xwallpaper') and Path.cwd() == Path('/')
    print('publication invoked', args[-1], file=log)

stage_case = os.environ.get('STAGE_CASE')
if stage_case in ('handoff', 'wallpaper-handoff'):
    base = Path(os.environ['TMPDIR'], 'stage-path').read_text().strip()
    base = Path(base).resolve(strict=True)
    if stage_case == 'handoff':
        (base / 'bin/clipserve').write_text('substituted')
    else:
        base.rename(base.with_name('local.original'))
        (base / 'bin').mkdir(parents=True)
        (base / 'bin/xwallpaper').write_text('substituted')

root = Path(os.environ['LOG']).parent / 'publication'
case = os.environ.get('DEST_CASE')
os.umask(0o022)
(root / 'usr').mkdir(parents=True, exist_ok=True)
code = args[4]
# Test-only root and UID substitutions. Run the rest of the exact inline code
# unprivileged, keeping all opens/mkdir/rename operations inside this fixture.
assert code.count("os.open('/', flags)") == code.count('info.st_uid != 0') == 1
owner = 'info.st_uid != os.getuid()'
if case == 'foreign-bin':
    owner = "(info.st_uid != os.getuid() or path == '/usr/local/bin')"
args[4] = code.replace("os.open('/', flags)", f'os.open({str(root)!r}, flags)').replace('info.st_uid != 0', owner)
result = subprocess.run(args)
if result.returncode == 0:
    files = ''' + repr(files) + ''' if args[-1] == 'clipmenu' else {'bin/xwallpaper': '0755'}
    with open(os.environ['LOG'], 'a') as log:
        for rel, mode in files.items():
            file = root / 'usr/local' / rel
            with file.open('rb') as artifact:
                sample = artifact.read(128).decode('utf-8', 'backslashreplace')
            print(f'published {file.stat().st_mode & 0o7777:04o} /usr/local/{rel} {sample}', file=log)
sys.exit(result.returncode)
''')
        return files

    def test_clipmenu_validates_whole_stage_and_publishes_snapshot(self):
        env = self.package_env('ubuntu')
        files = self.clip_stage_fixture()
        for case in ('missing', 'unexpected', 'symlink', 'hardlink', 'parent', 'handoff'):
            with self.subTest(case=case):
                self.log.unlink(missing_ok=True)
                code, out = self.terminal('--fresh', '-y', env=env | {'STAGE_CASE': case},
                                          reply='y', width=180)
                published = [line for line in self.log.read_text().splitlines()
                             if line.startswith('published ')]
                if case == 'handoff':
                    self.assertEqual(code, 0, out)
                    self.assertEqual(sorted(published), sorted(f'published {mode} /usr/local/{f} {f}'
                                                               for f, mode in files.items()))
                else:
                    self.assertEqual(code, 1, out)
                    self.assertEqual(published, [])
                    self.assertNotIn('publication invoked', self.log.read_text())
                    self.assertIn('invalid source stage', out)
                    self.assertNotIn('source install completed', out)

    def test_source_publication_destination_boundary(self):
        env = self.package_env('ubuntu')
        files = self.clip_stage_fixture()
        outside = self.root / 'sentinel-dir'
        # Keep the symlink targets trusted by the mode check even under umask 0002.
        outside.mkdir(mode=0o755)
        sentinel = outside / 'clipctl'
        man_sentinel = outside / 'man1/clipctl.1'
        man_sentinel.parent.mkdir(mode=0o755)
        for case in ('linked-bin', 'linked-man', 'writable-bin', 'shared-man', 'foreign-bin',
                     'final-link', 'missing-parents'):
            with self.subTest(case=case):
                self.log.unlink(missing_ok=True)
                for file in (sentinel, man_sentinel):
                    file.write_bytes(b'untouched\x00')
                dest = self.root / 'publication'
                shutil.rmtree(dest, ignore_errors=True)
                local = dest / 'usr/local'
                for directory in (dest, dest / 'usr', local):
                    directory.mkdir(mode=0o755)
                if case == 'linked-bin':
                    (local / 'bin').symlink_to(outside, target_is_directory=True)
                elif case == 'linked-man':
                    (local / 'share').mkdir(mode=0o755)
                    (local / 'share/man').symlink_to(outside, target_is_directory=True)
                elif case in ('writable-bin', 'shared-man', 'foreign-bin'):
                    directory = local / ('share/man' if case == 'shared-man' else 'bin')
                    if case == 'shared-man':
                        directory.parent.mkdir(mode=0o755)
                    directory.mkdir(mode=0o755)
                    if case != 'foreign-bin':
                        directory.chmod(0o775 if case == 'shared-man' else 0o777)
                elif case == 'final-link':
                    (local / 'bin').mkdir(mode=0o755)
                    (local / 'bin/clipctl').symlink_to(sentinel)
                code, out = self.terminal('--fresh', '-y', env=env | {'DEST_CASE': case},
                                          reply='y', width=180)
                for file in (sentinel, man_sentinel):
                    self.assertEqual(file.read_bytes(), b'untouched\x00', out)
                if case in ('final-link', 'missing-parents'):
                    self.assertEqual(code, 0, out)
                    for rel, mode in files.items():
                        file = local / rel
                        self.assertFalse(file.is_symlink(), rel)
                        self.assertEqual(file.read_bytes(), rel.encode(), rel)
                        self.assertEqual(file.stat().st_mode & 0o7777, int(mode, 8), rel)
                else:
                    self.assertEqual(code, 1, out)
                    self.assertIn('publication failed', out)
                    self.assertFalse((local / 'bin/clipmenu').exists(), out)

    def test_clipmenu_installs_under_spaced_tmpdir(self):
        env = self.package_env('ubuntu')
        self.clip_stage_fixture()
        spaced = self.root / 'tmp with spaces'
        spaced.mkdir()
        code, out = self.terminal('--fresh', '-y', env=env | {'TMPDIR': str(spaced)},
                                  reply='y', width=180)
        self.assertEqual(code, 0, out)
        self.assertIn('source install completed', out)
        self.assertIn('published 0755 /usr/local/bin/clipctl bin/clipctl', self.log.read_text())

    def test_source_build_transactions_have_separate_consent(self):
        apt = 'sudo apt-get install -y -q --no-remove '
        plans = {
            'debian': (apt, 'git build-essential libx11-dev libxfixes-dev',
                       'build-essential pkg-config tar xz-utils libpixman-1-dev libxcb-image0-dev libxcb-util-dev libxcb-randr0-dev libjpeg-dev libpng-dev libxpm-dev libseccomp-dev'),
            'ubuntu': (apt, 'git build-essential libx11-dev libxfixes-dev',
                       'build-essential pkg-config tar xz-utils libpixman-1-dev libxcb-image0-dev libxcb-util-dev libxcb-randr0-dev libjpeg-dev libpng-dev libxpm-dev libseccomp-dev'),
            'arch': ('sudo pacman -Syu --needed --noconfirm ', 'git gcc make libx11 libxfixes',
                     'gcc make pkgconf tar xz pixman libxcb xcb-util xcb-util-image libjpeg-turbo libpng libxpm libseccomp'),
            'fedora': ('sudo dnf install -y ', 'git gcc make libX11-devel libXfixes-devel',
                       'gcc make pkgconf-pkg-config tar xz pixman-devel libxcb-devel xcb-util-devel xcb-util-image-devel libjpeg-turbo-devel libpng-devel libXpm-devel libseccomp-devel'),
        }
        for distro, (manager, clip, wall) in plans.items():
            with self.subTest(distro=distro):
                shutil.rmtree(self.root / 'system', ignore_errors=True)
                env = self.package_env(distro)
                # Prevent a host xwallpaper on PATH from masking the missing-tool path.
                for name in ('bash', 'dirname', 'readlink', 'python3', 'sed', 'sort', 'grep', 'head',
                             'mktemp', 'rm', 'mkdir', 'mv', 'cat'):
                    path = self.bin / name
                    if not path.exists():
                        tool = shutil.which(name)
                        assert tool is not None, name
                        path.symlink_to(tool)
                (self.bin / 'xwallpaper').unlink()
                self.fake('kitty', 'exit 91')
                self.clip_stage_fixture()
                self.fake('curl', 'echo download-wallpaper >> "$LOG"; printf archive > release.tar.xz')
                self.fake('sha256sum', 'cat > /dev/null')  # Bad archive tested separately with real sha256sum.
                self.fake('tar', '''printf '%s\n' '#!/bin/sh' 'printf wallpaper-bytes > xwallpaper' \\
    'printf "%s\\n" "$PWD/stage/usr/local" > "$TMPDIR/stage-path"' > configure
/bin/chmod +x configure''')
                clip_make = (self.bin / 'make').read_text()
                (self.bin / 'make').write_text(clip_make.replace('#!/bin/sh\n', '#!/bin/sh\n[ "$*" != -s ] || exit 0\n', 1))
                env |= {'PATH': str(self.bin)}
                code, preview = self.install('--fresh', '-n', '-y', env=env)
                self.assertEqual(code, 0, preview)
                self.assertFalse(self.log.exists(), preview)
                ordinary = next(line for line in preview.splitlines() if 'would run: sudo ' in line)
                self.assertFalse(set(ordinary.split()) & set((clip + ' ' + wall).split()), ordinary)
                for args in (('--fresh', '-y'), ('--fresh', '--no-packages', '-y')):
                    code, out = self.install(*args, env=env)
                    self.assertEqual(code, 0, out)
                    effects = self.log.read_text() if self.log.exists() else ''
                    self.assertNotRegex(effects, r'fetch cwd=|download-wallpaper|published ')
                    self.log.unlink(missing_ok=True)
                for build, replies in (('clipmenu', ['y', 'n']), ('xwallpaper', ['n', 'y'])):
                    scenario = {'STAGE_CASE': 'wallpaper-handoff'} if build == 'xwallpaper' else {}
                    code, out = self.terminal('--fresh', '-y', env=env | scenario, reply=replies, width=240)
                    self.assertEqual(code, 0, out)
                    transaction = manager + (clip if build == 'clipmenu' else wall)
                    self.assertLess(out.index(transaction), out.index(f'Build and install {build}'))
                    if distro == 'arch':
                        self.assertIn('upgrades the entire system', out[:out.index(f'Build and install {build}')])
                    effects = self.log.read_text().splitlines()
                    self.assertIn(transaction, effects)
                    self.assertNotIn(manager + (wall if build == 'clipmenu' else clip), effects)
                    self.assertEqual(any(line.startswith('fetch cwd=') for line in effects), build == 'clipmenu')
                    self.assertEqual('download-wallpaper' in effects, build == 'xwallpaper')
                    if build == 'xwallpaper':
                        self.assertIn('published 0755 /usr/local/bin/xwallpaper wallpaper-bytes', effects)
                    else:
                        self.assertEqual(sum(line.startswith('published ') for line in effects), 14)
                    self.log.unlink()

    def test_fresh_ubuntu_skips_unavailable_package_and_uses_private_build(self):
        env = self.package_env('ubuntu')
        cache = self.root / 'cache/clipmenu'
        cache.mkdir(parents=True)
        marker = cache / 'keep'
        marker.write_text('keep\n')
        self.fake('apt-cache', '''for p do :; done
[ "$p" != quickshell ] || { echo '  Candidate: (none)'; exit 0; }
echo '  Candidate: 1.0' ''')
        self.clip_stage_fixture()
        code, out = self.terminal('--fresh', '-y', env=env, reply=['n', 'y'])
        self.assertEqual(code, 0, out)
        self.assertIn('not in local package metadata: quickshell', out)
        self.assertIn('applied: clipmenu source install completed', out)
        log = self.log.read_text().splitlines()
        self.assertNotIn('quickshell', next(line for line in log if 'sudo apt-get install' in line).split())
        self.assertFalse(any('apt-get update' in line or 'git pull' in line for line in log), log)
        self.assertNotIn('sudo make', '\n'.join(log))
        clone = Path(next(line.split('=', 1)[1] for line in log if line.startswith('fetch cwd=')))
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

    def check_required_xlib_package_planning(self, distro, manager, xlib):
        env = self.package_env(distro)
        code, out = self.install('--fresh', '--yes', '--dry-run', env=env)
        self.assertEqual(code, 0, out)
        planned = [line.strip() for line in out.splitlines()
                   if line.strip().startswith(f'would run: sudo {manager} ')]
        self.assertEqual(len(planned), 1, out)
        self.assertIn(xlib, planned[0].split())
        self.assertNotIn('picom', planned[0].split())
        self.assertFalse(self.log.exists(), out)
        self.assertFalse(self.target.exists(), out)

    def test_required_xlib_package_planning_debian(self):
        self.check_required_xlib_package_planning('debian', 'apt-get install', 'python3-xlib')

    def test_required_xlib_package_planning_ubuntu(self):
        self.check_required_xlib_package_planning('ubuntu', 'apt-get install', 'python3-xlib')

    def test_required_xlib_package_planning_arch(self):
        self.check_required_xlib_package_planning('arch', 'pacman -Syu', 'python-xlib')

    def test_required_xlib_package_planning_fedora(self):
        self.check_required_xlib_package_planning('fedora', 'dnf install', 'python3-xlib')

    def test_managed_update_drops_only_the_retired_kitty_and_rofi_hooks(self):
        retired = ('scripts/theming/hooks/20-rofi.sh', 'scripts/theming/hooks/30-kitty.sh')
        for rel in retired:
            self.put(rel, f'old {rel}\n').chmod(0o755)
        survivor = 'scripts/theming/hooks/50-qt.sh'
        self.put(survivor, '# fixture built-in\n').chmod(0o755)
        self.fresh()
        sentinels = {
            self.config / 'revenant/hooks/theme.d/kitty.sh': b'custom kitty\n',
            self.config / 'revenant/hooks/theme.d/rofi.sh': b'custom rofi\n',
            self.config / 'kitty/kitty.conf': b'include current-theme.conf\n',
            self.config / 'kitty/current-theme.conf': b'old colours\n',
            self.config / 'rofi/colors.rasi': b'old colours\n',
        }
        for path, data in sentinels.items():
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
        for rel in retired:
            (self.src / rel).unlink()
        code, out = self.install('--dry-run', '--yes', '--no-packages')
        self.assertEqual(code, 0, out)
        self.assertEqual({line.split('remove: ', 1)[1] for line in out.splitlines() if 'remove: ' in line}, set(retired), out)
        self.assertTrue(all((self.target / rel).is_file() for rel in retired))
        code, out = self.install('--yes', '--no-packages')
        self.assertEqual(code, 0, out)
        self.assertFalse(any((self.target / rel).exists() for rel in retired))
        self.assertEqual((self.target / survivor).read_bytes(), b'# fixture built-in\n')
        backup, = self.target.parent.glob('revenant.before-*')
        for rel in retired:
            self.assertEqual((backup / rel).read_text(), f'old {rel}\n')
        self.assertEqual({path: path.read_bytes() for path in sentinels}, sentinels)

    def test_managed_update_retires_only_bundled_kde_writer(self):
        retired = Path('scripts/theming/hooks/60-kde.sh')
        old_hook = b'#!/bin/sh\n# old bundled KDE writer\n'
        self.put(retired, old_hook.decode()).chmod(0o751)
        self.fresh()
        sentinels = {
            self.config / 'revenant/settings.json': b'{"theme":{"hooksDisabled":["kde","qt"]}}\n',
            self.config / 'revenant/hooks/theme.d/60-kde.sh': b'#!/bin/sh\n# custom KDE hook\n',
            self.config / 'kdeglobals': b'[General]\nColorScheme=X11ThemeA\n',
            self.root / 'data/color-schemes/X11ThemeA.colors': b'legacy KDE palette\n',
        }
        for path, data in sentinels.items():
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
            path.chmod(0o640)
        (self.src / retired).unlink()
        if (ROOT / retired).is_file():
            shutil.copy2(ROOT / retired, self.src / retired)
        code, out = self.install('--dry-run', '--yes', '--no-packages')
        self.assertEqual(code, 0, out)
        self.assertEqual([line.strip() for line in out.splitlines() if 'remove: ' in line],
                         [f'remove: {retired}'], out)
        self.assertEqual((self.target / retired).read_bytes(), old_hook)
        code, out = self.install('--yes', '--no-packages')
        self.assertEqual(code, 0, out)
        self.assertFalse((self.target / retired).exists())
        backup, = self.target.parent.glob('revenant.before-*')
        self.assertEqual((backup / retired).read_bytes(), old_hook)
        self.assertEqual((backup / retired).stat().st_mode & 0o777, 0o751)
        self.assertEqual({path: path.read_bytes() for path in sentinels}, sentinels)
        self.assertTrue(all(path.stat().st_mode & 0o777 == 0o640 for path in sentinels))
        self.assertFalse((self.config / 'revenant/integrations').exists())

    def test_managed_update_retires_only_bundled_qt_writer(self):
        hooks = Path('scripts/theming/hooks')
        retired = hooks / '50-qt.sh'
        self.put(retired, '# legacy Qt writer\n').chmod(0o751)
        self.fresh()
        sentinels = {
            self.config / 'revenant/settings.json': b'{"theme":{"hooksDisabled":["qt"]}}\n',
            self.config / 'revenant/hooks/theme.d/qt.sh': b'#!/bin/sh\nexit 0\n',
            self.config / 'qt5ct/qt5ct.conf': b'[Appearance]\nstyle=Fusion\n',
            self.config / 'qt6ct/qt6ct.conf': b'[Appearance]\nstyle=Fusion\n',
            self.config / 'qt5ct/colors/x11-theme.conf': b'legacy Qt5 colors\n',
            self.config / 'qt6ct/colors/x11-theme.conf': b'legacy Qt6 colors\n',
        }
        for path, data in sentinels.items():
            if not path.exists():
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(data)
        (self.config / 'revenant/hooks/theme.d/qt.sh').chmod(0o751)

        def snapshot(path):
            return path.read_bytes(), path.stat().st_mode

        before = {path: snapshot(path) for path in sentinels}
        old_hook = snapshot(self.target / retired)
        (self.src / retired).unlink()
        if (ROOT / retired).is_file():
            shutil.copy2(ROOT / retired, self.src / retired)
        code, out = self.install('--dry-run', '--yes', '--no-packages')
        self.assertEqual(code, 0, out)
        self.assertEqual([line.strip() for line in out.splitlines() if 'remove: ' in line],
                         [f'remove: {retired}'], out)
        self.assertEqual(snapshot(self.target / retired), old_hook)
        code, out = self.install('--yes', '--no-packages')
        self.assertEqual(code, 0, out)
        self.assertFalse((self.target / retired).exists())
        backup, = self.target.parent.glob('revenant.before-*')
        self.assertEqual(snapshot(backup / retired), old_hook)
        self.assertEqual({path: snapshot(path) for path in sentinels}, before)
        self.assertFalse((self.config / 'revenant/integrations').exists())

    def check_managed_gtk_hook_retirement(self, distro):
        env = self.package_env(distro)
        hooks = Path('scripts/theming/hooks')
        retired = hooks / '40-gtk.sh'
        self.put(retired, '# old bundled GTK hook\n').chmod(0o751)
        shutil.copy2(ROOT / 'scripts/theming/hook-lib.sh', self.src / 'scripts/theming/hook-lib.sh')
        args = ('--yes', '--no-packages')
        code, out = self.install('--fresh', *args, env=env)
        self.assertEqual(code, 0, out)
        commands = self.log.read_bytes() if self.log.exists() else b''

        def snapshot(paths):
            return {p: (p.stat().st_mode, p.read_bytes()) for p in paths}

        old_hook = snapshot([self.target / retired])[self.target / retired]
        manifest = (self.target / '.installed-from.json').read_bytes()
        survivors = snapshot([self.target / 'scripts/theming/hook-lib.sh'])
        policy = {'theme': {'hooksDisabled': ['gtk', 'rofi']},
                  'plugins': {'gtkTheme': {'enabled': True, 'token': 'b' * 64}}}
        custom_hook = self.config / 'revenant/hooks/theme.d/gtk.sh'
        sentinels = {
            self.config / 'revenant/settings.json': json.dumps(policy).encode(),
            custom_hook: b'#!/bin/sh\nexit 0\n',
            self.config / 'revenant/integrations/gtk/gtk4.css': b'/* managed palette */\n',
            self.config / 'gtk-3.0/gtk.css': b'/* GTK3 override */\n',
            self.config / 'gtk-4.0/gtk.css': b'/* GTK4 override */\n',
            self.config / 'gtk-4.0/gtk.css.nirbak': b'/* old GTK4 bytes */\n',
            self.config / 'gtk-3.0/settings.ini': b'[Settings]\ngtk-theme-name=X11ThemeA\n',
            self.config / 'gtk-4.0/settings.ini': b'[Settings]\ngtk-theme-name=X11ThemeB\n',
            self.config / 'xsettingsd/xsettingsd.conf': b'Net/ThemeName "X11ThemeA"\n',
            self.root / 'data/themes/X11ThemeA/gtk-3.0/gtk.css': b'/* slot A */\n',
            self.root / 'data/themes/X11ThemeB/gtk-3.0/gtk-dark.css': b'/* slot B */\n',
        }
        for path, data in sentinels.items():
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
        custom_hook.chmod(0o750)
        before = snapshot(sentinels)

        # Replace the fixture source at the same path with the current payload.
        (self.src / retired).unlink()
        if (ROOT / retired).is_file():
            shutil.copy2(ROOT / retired, self.src / retired)
        code, out = self.install('--dry-run', *args, env=env)
        self.assertEqual(code, 0, out)
        self.assertEqual([line.strip() for line in out.splitlines() if 'remove: ' in line],
                         [f'remove: {retired}'], out)
        self.assertEqual(snapshot([self.target / retired])[self.target / retired], old_hook)
        self.assertEqual((self.target / '.installed-from.json').read_bytes(), manifest)
        self.assertEqual(list(self.target.parent.glob('revenant.before-*')), [])
        self.assertEqual(snapshot(sentinels), before)

        code, out = self.install(*args, env=env)
        self.assertEqual(code, 0, out)
        self.assertFalse((self.target / retired).exists())
        self.assertEqual(snapshot(survivors), survivors)
        backup, = self.target.parent.glob('revenant.before-*')
        self.assertEqual(snapshot([backup / retired])[backup / retired], old_hook)
        self.assertEqual((backup / '.installed-from.json').read_bytes(), manifest)
        self.assertEqual(snapshot(sentinels), before)
        self.assertEqual(self.log.read_bytes() if self.log.exists() else b'', commands, out)

    def test_managed_gtk_hook_retirement_debian(self):
        self.check_managed_gtk_hook_retirement('debian')

    def test_managed_gtk_hook_retirement_ubuntu(self):
        self.check_managed_gtk_hook_retirement('ubuntu')

    def test_managed_gtk_hook_retirement_arch(self):
        self.check_managed_gtk_hook_retirement('arch')

    def test_managed_gtk_hook_retirement_fedora(self):
        self.check_managed_gtk_hook_retirement('fedora')

    def test_managed_update_keeps_plugin_root_and_backs_up_obsolete_files(self):
        obsolete = ('plugins/picom/PicomPlugin.qml', 'scripts/system/picom.py', 'scripts/system/i3-session.sh')
        for rel in obsolete:
            self.put(rel, f'old {rel}\n').chmod(0o755)
        self.fresh()

        def snapshot(root):
            return {path.relative_to(root): (path.stat().st_mode, path.read_bytes())
                    for path in root.rglob('*') if path.is_file()}

        before = snapshot(self.target)
        sentinels = {
            self.config / 'revenant/settings.json': b'{"plugins":{"picom":{"startAtLogin":true}}}\n',
            self.config / 'revenant/picom-enabled': b'true\n',
            self.config / 'revenant/picom-login': b'true\n',
            self.config / 'revenant/.picom-child.lock': b'',
            self.config / 'revenant/plugins/picom/picom.conf': b'backend = "glx";\n',
            self.config / 'revenant/plugins/picom/.picom.conf.recovery-test': b'prior bytes\x00',
            self.config / 'picom/picom.conf': b'external config\n',
            self.config / 'autostart/picom.desktop': b'[Desktop Entry]\nExec=picom\n',
            self.config / 'i3/config': b'# existing i3 config\n',
            self.home / '.xinitrc': b'exec i3\n',
            self.root / 'state/revenant/current': b'current theme\n',
        }
        for path, data in sentinels.items():
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
        for rel in obsolete:
            (self.src / rel).unlink()
        (self.src / 'plugins/picom').rmdir()
        readme = 'plugins/README.md'
        shutil.copy2(ROOT / readme, self.src / readme)
        plugin = 'plugins/i3settings'
        shutil.copytree(ROOT / plugin, self.src / plugin)

        code, out = self.install('--dry-run', '--yes', '--no-packages')
        self.assertEqual(code, 0, out)
        for rel in obsolete:
            self.assertIn(f'remove: {rel}', out)
        self.assertEqual(snapshot(self.target), before)
        self.assertEqual(list(self.target.parent.glob('revenant.before-*')), [])

        code, out = self.install('--yes', '--no-packages')
        self.assertEqual(code, 0, out)
        self.assertEqual(set((self.target / 'plugins').iterdir()), {self.target / readme, self.target / plugin})
        self.assertEqual((self.target / readme).read_bytes(), (ROOT / readme).read_bytes())
        self.assertEqual(snapshot(self.target / plugin), snapshot(ROOT / plugin))
        for rel in obsolete:
            self.assertFalse((self.target / rel).exists())
        backups = list(self.target.parent.glob('revenant.before-*'))
        self.assertEqual(len(backups), 1, out)
        self.assertEqual(snapshot(backups[0]), before)
        self.assertEqual({path: path.read_bytes() for path in sentinels}, sentinels)
        if self.log.exists():
            self.assertTrue(all(line.startswith('i3 -C ') for line in self.log.read_text().splitlines()),
                            self.log.read_text())

    def test_managed_preview_update_retains_rollback_and_noop_is_exact(self):
        self.fresh()
        (self.root / 'runtime/quickshell').mkdir(parents=True)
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

    def test_starter_custom_apps_module(self):
        starter = ROOT / 'i3/starter'
        code = '''import json, runpy, sys
from pathlib import Path
main = Path(sys.argv[1])
keys = main.parent / 'modules/keys.config'
editor = runpy.run_path(sys.argv[2])
print(json.dumps(editor['read_bindings'](main, keys, editor['read_modules'](keys))))'''
        out = subprocess.check_output(['python3', '-B', '-c', code, str(starter / 'config'),
                                       str(ROOT / 'scripts/i3/i3-key-editor.py')],
                                      env=self.env | {'PYTHONPATH': str(ROOT / 'scripts/i3')})
        state = json.loads(out)
        self.assertIn('Custom Apps', state['sections'])
        self.assertFalse(any(b['section'] == 'Custom Apps' for b in state['bindings']))

    def terminal_fixture(self):
        env = self.package_env('debian')
        shutil.copytree(ROOT / 'i3/starter', self.src / 'i3/starter', dirs_exist_ok=True)
        # Use a restricted PATH so a host terminal or alternatives link cannot satisfy the probe.
        for name in ('bash', 'dirname', 'readlink', 'python3', 'sed', 'sort', 'grep', 'head'):
            path = shutil.which(name)
            assert path is not None
            (self.bin / name).symlink_to(path)
        # Debian i3-wm 4.24-1's search loop; the fixture must never be executed.
        self.fake('i3-sensible-terminal', '''for terminal in "$TERMINAL" x-terminal-emulator mate-terminal gnome-terminal terminator xfce4-terminal urxvt rxvt termit Eterm aterm uxterm xterm roxterm termite lxterminal terminology st qterminal lilyterm tilix terminix konsole kitty guake tilda alacritty hyper wezterm rio; do
    if command -v "$terminal" > /dev/null 2>&1; then
        exec "$terminal" "$@"
    fi
done
echo 'unexpected wrapper invocation' >> "$LOG"; exit 91''')
        self.fake('sudo', '''[ "$*" = 'apt-get install -y -q --no-remove kitty' ] || {
    echo "unexpected sudo $*" >> "$LOG"; exit 91;
}
echo 'install kitty' >> "$LOG"
/bin/cp "$KITTY_FIXTURE" "${0%/*}/kitty"''')
        kitty = self.root / 'kitty'
        kitty.write_text('#!/bin/sh\necho "unexpected terminal invocation" >> "$LOG"\nexit 91\n')
        kitty.chmod(0o755)
        return env | {'PATH': str(self.bin), 'KITTY_FIXTURE': str(kitty)}

    def prepare_starter_terminal(self, *, legacy_wrapper=False):
        env = self.terminal_fixture()
        if legacy_wrapper:
            apps = self.src / 'i3/starter/modules/keys/10-apps.config'
            apps.write_text(apps.read_text().replace('exec --no-startup-id kitty',
                                                     'exec --no-startup-id i3-sensible-terminal'))
        code, out = self.install('--fresh', '--no-packages', '-y')
        self.assertEqual(code, 0, out)
        shutil.rmtree(self.config / 'i3')  # Exercise creation, not replacement.
        self.log.unlink()
        return env

    def use_real_i3_validation(self):
        real = shutil.which('i3')
        if real:
            self.fake('i3', f'[ "$1" = -C ] && exec {real} "$@"')

    def test_commented_starter_still_resolves_terminal(self):
        env = self.prepare_starter_terminal()
        self.use_real_i3_validation()
        (self.bin / 'kitty').symlink_to(env['KITTY_FIXTURE'])
        code, out = self.install('--i3-starter', '--no-packages', '-y', env=env)
        self.assertEqual(code, 0, out)
        main = self.config / 'i3/config'
        main.write_text('# personal comment\n' + main.read_text())
        checked = subprocess.run([str(self.bin / 'i3'), '-C', '-c', str(main)], cwd=main.parent,
                                 env=self.env | env, capture_output=True, text=True)
        self.assertEqual(checked.returncode, 0, checked.stderr)
        code, out = self.install('--fresh', '--no-packages', '-y', env=env)
        self.assertEqual(code, 0, out)
        self.assertIn('Open terminal: resolves to kitty', out)

    def test_guided_append_checks_global_terminal_outside_resize_mode(self):
        env = self.prepare_starter_terminal()
        self.use_real_i3_validation()
        self.fake('xterm', 'echo unexpected >> "$LOG"; exit 91')
        main = self.config / 'i3/config'
        main.parent.mkdir()
        main.write_text('set $mod Mod4\nbindsym $mod+Return exec xterm\n'
                        'mode "resize" {\n bindsym $mod+Return mode "default"\n}\n')
        code, out = self.terminal('--fresh', '--no-packages', '-y', env=env, reply=['y', 'n'])
        self.assertEqual(code, 0, out)
        self.assertIn('Open terminal: resolves to xterm', out)
        if self.log.exists():
            self.assertNotIn('unexpected', self.log.read_text())

    def test_starter_replacement_carries_working_terminal_into_stage(self):
        env = self.prepare_starter_terminal()
        self.use_real_i3_validation()
        self.fake('alacritty', 'echo unexpected >> "$LOG"; exit 91')
        action = f'exec {self.bin / "alacritty"} --hold'
        main = self.config / 'i3/config'
        main.parent.mkdir()
        original = f'set $mod Mod4\nbindsym $mod+Return {action}\n# keep in backup\n'
        main.write_text(original)
        code, out = self.terminal('--i3-starter', '-y', env=env, width=160, reply=['replace i3', 'n'])
        self.assertEqual(code, 0, out)
        self.assertIn(f'preserve Open terminal: {action}', out)
        self.assertIn(f'Open terminal: resolves to {self.bin / "alacritty"}', out)
        self.assertNotIn('Install Kitty for', out)
        self.assertIn(f'bindsym $mod+Return {action}', (main.parent / 'modules/keys/10-apps.config').read_text())
        self.assertEqual((self.config / 'i3.bak/config').read_text(), original)
        if self.log.exists():
            self.assertNotIn('unexpected', self.log.read_text())

    def test_starter_resolves_rebound_labelled_terminal_and_carries_selection(self):
        env = self.prepare_starter_terminal()
        self.use_real_i3_validation()
        self.fake('ghostty', 'echo unexpected >> "$LOG"; exit 91')
        code, out = self.install('--i3-starter', '--no-packages', '-y', env=env)
        self.assertEqual(code, 0, out)
        main = self.config / 'i3/config'
        apps = main.parent / 'modules/keys/10-apps.config'
        original = apps.read_text().replace(
            'bindsym $mod+Return exec --no-startup-id kitty',
            'bindsym $mod+F12 exec --no-startup-id ghostty')
        apps.write_text(original)
        checked = subprocess.run([str(self.bin / 'i3'), '-C', '-c', str(main)], cwd=main.parent,
                                 env=self.env | env, capture_output=True, text=True)
        self.assertEqual(checked.returncode, 0, checked.stderr)
        code, out = self.install('--fresh', '--no-packages', '-y', env=env)
        self.assertEqual(code, 0, out)
        self.assertIn('Open terminal: resolves to ghostty', out)
        self.assertEqual(apps.read_text(), original)
        code, out = self.terminal('--i3-starter', '-y', env=env, reply=['replace i3', 'n'])
        self.assertEqual(code, 0, out)
        self.assertIn('preserve Open terminal: exec --no-startup-id ghostty', out)
        self.assertIn('Open terminal: resolves to ghostty', out)
        self.assertNotIn('Install Kitty for', out)
        self.assertIn('bindsym $mod+Return exec --no-startup-id ghostty', apps.read_text())
        self.assertEqual((self.config / 'i3.bak/modules/keys/10-apps.config').read_text(), original)
        self.assertNotIn('unexpected', self.log.read_text() if self.log.exists() else '')

    def test_duplicate_labelled_terminals_are_unverified(self):
        env = self.prepare_starter_terminal()
        main = self.config / 'i3/config'
        main.parent.mkdir()
        original = ('set $mod Mod4\n# Action: Open terminal\nbindsym $mod+F11 exec kitty\n'
                    '# Action: Open terminal\nbindsym $mod+F12 exec ghostty\n')
        main.write_text(original)
        code, out = self.terminal('--i3-starter', '--no-packages', '-y', env=env, reply=['replace i3'])
        self.assertEqual(code, 3, out)
        self.assertIn('cannot safely determine the current Open terminal binding', out)
        self.assertEqual(main.read_text(), original)

    def test_terminal_check_does_not_treat_rofi_binding_as_terminal(self):
        env = self.prepare_starter_terminal()
        self.use_real_i3_validation()
        self.fake('rofi', 'echo unexpected >> "$LOG"; exit 91')
        main = self.config / 'i3/config'
        main.parent.mkdir()
        original = 'set $mod Mod4\nbindsym $mod+Return exec rofi -show drun\n# Keep my launcher\n'
        main.write_text(original)
        checked = subprocess.run([str(self.bin / 'i3'), '-C', '-c', str(main)], cwd=main.parent,
                                 env=self.env | env, capture_output=True, text=True)
        self.assertEqual(checked.returncode, 0, checked.stderr)
        for args, reply, expected_code in ((('--fresh',), ['n', 'n'], 0),
                                           (('--i3-starter',), ['replace i3', 'n'], 3)):
            with self.subTest(args=args):
                code, out = self.terminal(*args, '--no-packages', '-y', env=env, reply=reply)
                self.assertEqual(code, expected_code, out)
                self.assertIn('binding could not be determined' if expected_code == 0 else
                              'cannot safely determine the current Open terminal binding', out)
                self.assertNotIn('Open terminal: resolves', out)
                self.assertNotIn('preserve Open terminal:', out)
                self.assertNotIn('Install Kitty for', out)
                self.assertEqual(main.read_text(), original)
                self.assertFalse(main.parent.with_name('i3.bak').exists())
                self.assertFalse((main.parent / 'modules').exists())
                if self.log.exists():
                    self.assertNotIn('unexpected', self.log.read_text())

    def test_starter_replacement_rejects_uninterpreted_terminal_customizations(self):
        env = self.prepare_starter_terminal()
        main = self.config / 'i3/config'
        main.parent.mkdir()
        for customized in ('bindsym Mod4+Return exec sh -c "exec user-terminal"\n',
                           'include custom/*.config\n',
                           'bindsym Mod4+Return exec foo\nbindsym Mod1+Return exec bar\n'):
            with self.subTest(customized=customized):
                main.write_text(customized)
                code, out = self.terminal('--i3-starter', '-y', env=env, reply=['replace i3', 'n'])
                self.assertEqual(code, 3, out)
                self.assertIn('cannot safely determine the current Open terminal binding', out)
                self.assertNotIn('Install Kitty for', out)
                self.assertEqual(main.read_text(), customized)
                self.assertFalse(main.parent.with_name('i3.bak').exists())

    def test_guided_append_with_no_binding_installs_bundled_kitty_and_shows_binding(self):
        env = self.prepare_starter_terminal()
        self.use_real_i3_validation()
        main = self.config / 'i3/config'
        main.parent.mkdir()
        original = 'set $mod Mod4\n# personal config\n'
        main.write_text(original)
        self.fake('sudo', '''case " $* " in
  ' apt-get install -y -q --no-remove '*" kitty "*)
    echo 'install bundled kitty' >> "$LOG"
    /bin/cp "$KITTY_FIXTURE" "${0%/*}/kitty";;
  *) echo "unexpected sudo $*" >> "$LOG"; exit 91;;
esac''')
        code, out = self.terminal('--fresh', '-y', env=env, width=160, reply=['n', 'y', 'n'])
        self.assertEqual(code, 0, out)
        self.assertNotIn('Install Kitty for', out)
        self.assertIn('bindsym Mod4+Return exec --no-startup-id kitty', out)
        self.assertTrue(main.read_text().startswith(original))
        self.assertTrue(main.with_name('config.bak').exists(), out)
        self.assertNotIn('i3-colors.config', main.read_text())
        self.assertFalse((self.config / 'revenant/settings.json').exists())
        self.assertNotIn('exec --no-startup-id kitty', main.read_text())
        self.assertIn('install bundled kitty', self.log.read_text())

    def test_no_packages_summary_reports_missing_optional_features(self):
        env = self.terminal_fixture()
        (self.bin / 'clipmenud').unlink()
        (self.bin / 'xwallpaper').unlink()
        code, out = self.install('--fresh', '--no-packages', '-y', env=env)
        self.assertEqual(code, 0, out)
        summary = out.rsplit('Summary', 1)[-1]
        self.assertIn('Clipboard text history:', summary)
        self.assertIn('clipmenu 7', summary)
        self.assertIn('Wallpaper:', summary)
        self.assertIn('sudo apt install xwallpaper', summary)
        self.assertNotRegex(self.log.read_text(), r'(?m)^(sudo|curl|clone) ')

    def test_starter_missing_terminal_offers_separate_kitty_install(self):
        env = self.prepare_starter_terminal()
        code, out = self.terminal('--i3-starter', '-y', env=env, reply='y')
        self.assertEqual(code, 0, out)
        self.assertIn('Install Kitty', out)
        self.assertIn('Open terminal: resolves to kitty', out)
        binding = self.config / 'i3/modules/keys/10-apps.config'
        self.assertIn('bindsym $mod+Return exec --no-startup-id kitty\n', binding.read_text())
        self.assertEqual(self.log.read_text().count('install kitty'), 1)
        self.assertNotIn('unexpected', self.log.read_text())

    def test_starter_no_packages_and_declined_kitty_leave_shortcut_and_give_next_step(self):
        env = self.prepare_starter_terminal()
        for args, reply, reason in ((('--no-packages',), None, 'packages disabled'),
                                    ((), 'n', 'not approved')):
            with self.subTest(args=args):
                code, out = self.terminal('--i3-starter', '-y', *args, env=env, reply=reply)
                self.assertEqual(code, 0, out)
                self.assertIn(reason, out)
                self.assertIn('sudo apt install kitty', out)
                self.assertIn('The existing binding already selects Kitty.', out)
                self.assertEqual('Install Kitty for' in out, not args)
        self.assertNotIn('install kitty', self.log.read_text())
        self.assertNotIn('unexpected', self.log.read_text())
        binding = self.config / 'i3/modules/keys/10-apps.config'
        self.assertEqual(binding.read_bytes(), (ROOT / 'i3/starter/modules/keys/10-apps.config').read_bytes())

    def test_legacy_starter_alternatives_preserve_working_terminal_without_launch(self):
        env = self.prepare_starter_terminal(legacy_wrapper=True)
        (self.bin / 'x-terminal-emulator').symlink_to(env['KITTY_FIXTURE'])
        code, out = self.terminal('--i3-starter', '-y', env=env)
        self.assertEqual(code, 0, out)
        self.assertIn('Open terminal: resolves to x-terminal-emulator', out)
        self.assertNotIn('Install Kitty for', out)
        self.assertNotIn('unexpected', self.log.read_text())

    def test_starter_terminal_override_is_one_executable(self):
        env = self.prepare_starter_terminal(legacy_wrapper=True)
        selected = self.root / 'user terminal'
        selected.symlink_to(env['KITTY_FIXTURE'])
        (self.bin / 'x-terminal-emulator').symlink_to(env['KITTY_FIXTURE'])
        for override, expected in ((str(selected), f'resolves to {ascii(str(selected))}'),
                                   (f'{selected} --hold', 'resolves to x-terminal-emulator')):
            with self.subTest(override=override):
                code, out = self.install('--i3-starter', '--no-packages', '-y',
                                         env=env | {'TERMINAL': override})
                self.assertEqual(code, 0, out)
                self.assertIn(f'Open terminal: {expected}', out)
        self.assertNotIn('unexpected', self.log.read_text())

    def test_starter_does_not_verify_recursive_terminal_override(self):
        env = self.prepare_starter_terminal(legacy_wrapper=True)
        alias = self.bin / 'wrapper-alias'
        alias.symlink_to('i3-sensible-terminal')
        (self.bin / 'x-terminal-emulator').symlink_to(env['KITTY_FIXTURE'])
        code, out = self.install('--i3-starter', '--no-packages', '-y', env=env | {'TERMINAL': str(alias)})
        self.assertEqual(code, 0, out)
        self.assertIn('Open terminal: binding could not be determined', out)
        self.assertNotIn('unexpected', self.log.read_text())

    def test_older_starter_reports_manual_custom_apps_migration_without_replacing_bindings(self):
        env = self.prepare_starter_terminal()
        (self.bin / 'x-terminal-emulator').symlink_to(env['KITTY_FIXTURE'])
        code, out = self.install('--i3-starter', '--no-packages', '-y', env=env)
        self.assertEqual(code, 0, out)
        keys = self.config / 'i3/modules/keys'
        main = self.config / 'i3/config'
        self.assertNotIn('i3-colors.config', main.read_text())
        marker = b"# The shell's window rules, after appearance"
        color_path = str(self.config / 'revenant/i3-colors.config').replace(' ', '\\ ')
        legacy = ("# Window colours from the active theme (rewritten on every theme switch;\n"
                  "# until the first one, appearance.config's colours apply).\n"
                  f"include {color_path}\n").encode()
        old_main = main.read_bytes().replace(marker, legacy + marker, 1)
        main.write_bytes(old_main)
        (keys / '11-custom-apps.config').unlink()
        binding = keys / '10-apps.config'
        customized = binding.read_text().replace('$mod+e', '$mod+Shift+e')
        binding.write_text(customized)
        code, out = self.install('--fresh', '--no-packages', '-y', env=env)
        self.assertEqual(code, 0, out)
        self.assertIn('adding only the empty Custom Apps module', out)
        self.assertEqual(binding.read_text(), customized)
        self.assertEqual(main.read_bytes(), old_main)
        self.assertFalse((keys / '11-custom-apps.config').exists())
        self.assertFalse((self.config / 'i3.bak').exists())

    def test_guided_fresh_preserves_known_terminal_and_reports_unknown_complex_binding(self):
        env = self.prepare_starter_terminal()
        self.fake('xterm', 'echo unexpected >> "$LOG"; exit 91')
        main = self.config / 'i3/config'
        main.parent.mkdir()
        for binding, expected in (('xterm -hold', 'resolves to xterm'),
                                  ('sh -c "exec xterm"', 'could not be determined')):
            with self.subTest(binding=binding):
                text = f'set $mod Mod4\nbindsym $mod+Return exec {binding}\n'
                main.write_text(text)
                code, out = self.terminal('--fresh', '--no-packages', '-y', env=env, reply='n')
                self.assertEqual(code, 0, out)
                self.assertIn(expected, out)
                self.assertEqual(main.read_text(), text)
                self.assertNotIn('unexpected', self.log.read_text())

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

    def test_managed_update_copies_shared_integration_helper(self):
        self.fresh()
        rel = 'scripts/shared/integration_io.py'
        incoming = self.src / rel
        incoming.write_bytes(incoming.read_bytes() + b'\n# fixture update\n')

        code, out = self.install('--yes', '--no-packages')
        self.assertEqual(code, 0, out)
        installed = self.target / rel
        self.assertEqual(installed.read_bytes(), incoming.read_bytes())
        self.assertEqual(installed.stat().st_mode, incoming.stat().st_mode)
        marker = json.loads((self.target / '.installed-from.json').read_bytes())
        self.assertEqual(marker['files'][rel][2], hashlib.sha256(incoming.read_bytes()).hexdigest())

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
                    if data.endswith((b'[y/N] ', b'to replace the entire i3 directory: ',
                                      b'Type YES to enable Debian Backports: ')):
                        answer = next(replies, None)
                        if answer is not None:
                            os.write(master, answer.encode() + b'\n')
                return p.wait(timeout=2), data.decode().replace('\r\n', '\n')
            finally:
                if p.poll() is None:
                    os.killpg(p.pid, signal.SIGKILL)
                os.close(master)

    def test_terminal_banner_fits_width(self):
        for width in (0, 40, 80):
            with self.subTest(width=width):
                code, out = self.terminal('--fresh', '--no-packages', '--dry-run',
                                          width=width, env={'TERM': 'xterm', 'LC_ALL': 'C'})
                self.assertEqual(code, 0, out)
                plain = re.sub(r'\x1b\[[0-9;]*m', '', out)
                banner = plain.split('Distro:', 1)[0]
                lines = [line for line in banner.splitlines() if line]
                self.assertEqual(lines[-1], 'Revenant installer')
                self.assertEqual(len(lines) > 1, width == 80, banner)
                self.assertLessEqual(max(map(len, lines)), width or 40)
                self.assertIn('[ Plan ]', plain)
                self.assertIn('[ Summary ]\nno changes made (dry run)', plain)
                self.assertNotIn('[y/N]', plain)
                self.assertFalse(self.target.exists())

    def test_terminal_accent_does_not_style_action_output(self):
        unstyled = None
        for env in ({'TERM': 'xterm'}, {'TERM': 'xterm', 'NO_COLOR': '1'}, {'TERM': 'dumb'}):
            with self.subTest(env=env):
                code, out = self.terminal('--fresh', '--no-packages', '--dry-run', width=80, env=env)
                self.assertEqual(code, 0, out)
                if unstyled is None:
                    self.assertRegex(out, r'\x1b\[3[0-7]m\[ Plan \]\x1b\[0m')
                    unstyled = re.sub(r'\x1b\[[0-9;]*m', '', out)
                else:
                    self.assertNotIn('\x1b', out)
                    self.assertEqual(out, unstyled)
                details = 'Distro:' + out.split('Distro:', 1)[1]
                for line in details.splitlines():
                    if '\x1b' in line:
                        self.assertRegex(line, r'^\x1b\[3[0-7]m\[ [^\x1b]+ \]\x1b\[0m$')

    def test_redirected_output_keeps_plain_log_labels(self):
        code, out = self.install('--fresh', '--no-packages', '--dry-run', env={'TERM': 'xterm'})
        self.assertEqual(code, 0, out)
        self.assertNotIn('\x1b', out)
        self.assertNotIn('##', out)
        self.assertTrue(out.startswith('Revenant installer\nDistro: '), out)
        self.assertIn('\nPlan\n', out)
        self.assertIn('\nSummary: no changes made (dry run)\n', out)

    def test_terminal_help_groups_options_without_setup(self):
        code, out = self.terminal('--help', env={'TERM': 'xterm', 'NO_COLOR': '1'})
        self.assertEqual(code, 0, out)
        self.assertTrue(out.startswith('Revenant installer\n'), out)
        self.assertIn('[ Options ]\n--fresh', out)
        self.assertIn('[ Examples ]\n  ./install.sh --dry-run', out)
        self.assertNotIn('[ Plan ]', out)
        self.assertFalse(self.target.exists())
        self.assertFalse(self.log.exists())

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
