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
    @classmethod
    def setUpClass(cls):
        common = tempfile.TemporaryDirectory(prefix='revenant-installer-commands-')
        cls.addClassCleanup(common.cleanup)
        cls.common_bin = Path(common.name)
        for name in ('bash', 'cat', 'chmod', 'cp', 'cut', 'dirname', 'env', 'git', 'grep', 'head',
                     'id', 'ln', 'mkdir', 'mktemp', 'mv', 'python3', 'readlink', 'rm', 'sed', 'sh',
                     'sleep', 'sort', 'stat', 'stty', 'tail', 'timeout', 'touch', 'uname', 'awk'):
            cls.common_bin.joinpath(name).symlink_to(shutil.which(name, path='/usr/bin:/bin'))

    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix='revenant-install-')
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        subprocess.run(['/usr/bin/git', 'init', '-q', self.root], check=True)
        self.src = self.root / 'source'
        self.src.mkdir()
        self.home = self.root / 'home'
        self.home.mkdir()
        self.config = self.root / 'custom config'
        self.target = self.config / 'quickshell/revenant'
        self.bin = self.root / 'bin'
        self.bin.mkdir()
        self.log = self.root / 'commands'
        self.env = dict(PATH=f'{self.bin}:{self.common_bin}', HOME=str(self.home),
                        XDG_CONFIG_HOME=str(self.config), XDG_STATE_HOME=str(self.root / 'state'),
                        XDG_CACHE_HOME=str(self.root / 'cache'), XDG_DATA_HOME=str(self.root / 'data'),
                        XDG_RUNTIME_DIR=str(self.root / 'runtime'), LOG=str(self.log),
                        TERM='dumb', LC_ALL='C.UTF-8')
        self.put('shell.qml', '// first version\n')
        self.put('i3/revenant.config', '# rules\n')
        self.put('i3/revenant-keys.config', '# keys\n')
        self.put('i3/starter/config', 'include ~/.config/quickshell/revenant/i3/revenant.config\n')
        for rel in ('install.sh', 'scripts/install/shell-copy.py', 'scripts/install/terminal-ui.py', 'scripts/i3/i3_config.py',
                    'scripts/shared/integration_io.py', 'scripts/install/bspwmrc.in', 'scripts/bspwm/panel-rules.sh',
                    'scripts/install/sxhkdrc.in'):
            if (ROOT / rel).exists():
                (self.src / rel).parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(ROOT / rel, self.src / rel)
        for name in ('sudo', 'apt-get', 'apt-cache', 'dpkg', 'pacman', 'dnf', 'i3-msg', 'curl', 'systemctl', 'make', 'fc-list'):
            self.fake(name, 'echo "unexpected: $0 $*" >> "$LOG"; exit 91')
        self.fake('i3', '[ "$1" != --get-socketpath ] || exit 1; echo "i3 $*" >> "$LOG"; [ "$1" = -C ] && [ "${REJECT_I3:-0}" = 0 ]')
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
        if name == 'sudo':
            body = 'case "$1" in -v) exit 0;; -n) shift;; esac\n' + body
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
        self.fake('apt-cache', 'echo "  Candidate: 1.0"')
        self.fake('pacman', '[ "$1" = -Si ]')
        self.fake('rpm', 'exit 1')
        self.fake('dpkg-query', 'exit 1')
        self.fake('dpkg', 'exit 1')
        self.fake('feh', 'exit 0')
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
        self.assertNotIn('i3', ordinary.split())
        self.assertNotIn('trixie-backports', ordinary)
        self.assertNotIn('quickshell', ordinary)
        self.assertIn('Quickshell: 0.3.0 detected.', out)

    def test_backports_approval_does_not_bypass_final_review(self):
        env, source = self.backports_env()
        code, out = self.terminal('--fresh', env=env, reply=['YES', 'n'])
        self.assertEqual(code, 0, out)
        self.assertIn('setup cancelled', out)
        self.assertFalse(source.exists())
        self.assertFalse(self.log.exists())
        self.assertFalse(self.config.exists())

    def test_backports_install_failure_allows_approved_bundle(self):
        env, source = self.backports_env()
        code, out = self.terminal('--fresh', env=env | {'FAIL_INSTALL': '1'}, reply=['YES', 'y'])
        self.assertEqual(code, 1, out)
        self.assertTrue(source.is_file(), out)
        self.assertTrue(Path(env['REFRESHED']).is_file(), out)
        self.assertFalse(Path(env['QS_INSTALLED']).exists(), out)
        self.assertIn('Backports Quickshell install failed', out)
        self.assertIn('not ready to run', out)
        targeted, ordinary = [line for line in self.log.read_text().splitlines() if line.startswith('install ')]
        self.assertEqual(targeted, 'install -y -q --no-remove quickshell/trixie-backports')
        self.assertIn('python3-xlib', ordinary.split())
        self.assertNotRegex(ordinary, r'quickshell|backports| -t |--target-release|Default-Release')
        self.assertIn('dependency transaction completed', out)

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
        for args in (('--update', '--yes'), ('--fresh', '--no-packages', '--yes')):
            with self.subTest(args=args):
                _, out = self.install(*args, env=env)
                self.assertNotIn('Packages\n', out)
                self.assertNotIn(source.name, out)
        self.assertFalse(list(source.parent.iterdir()))
        self.assertFalse(self.log.exists() and 'sudo ' in self.log.read_text())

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
                self.assertIn('Quickshell: 0.3.0 detected.', out)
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

    def test_configured_refresh_failure_blocks_general_packages(self):
        env, _ = self.backports_env()
        Path(env['REVENANT_OS_RELEASE']).write_text('ID=ubuntu\nVERSION_CODENAME=noble\n')
        code, out = self.terminal('--fresh', '--yes', env=env | {'FAIL_REFRESH': '1'}, reply='y')
        self.assertEqual(code, 1, out)
        self.assertIn('APT index refresh failed', out)
        self.assertIn('not ready to run', out)
        self.assertIn('transaction skipped after an earlier package error', out)
        self.assertNotIn('sudo apt-get install', self.log.read_text())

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
                self.assertNotIn('sudo apt-get update', self.log.read_text())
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

    def test_fresh_preview_reviews_only_the_requested_desktop_apps(self):
        env = self.package_env('ubuntu')
        code, out = self.install('--fresh', '--dry-run', env=env)
        self.assertEqual(code, 0, out)
        package_line, = [line for line in out.splitlines() if 'plan: sudo apt-get install' in line]
        for package in ('feh', 'copyq', 'thunar', 'thunar-archive-plugin', 'thunar-media-tags-plugin',
                        'thunar-vcs-plugin', 'thunar-shares-plugin', 'thunar-dropbox-plugin',
                        'thunar-volman', 'tumbler-plugins-extra', 'firefox', 'kitty', 'qt5ct', 'qt6ct',
                        'python3-xlib', 'xsettingsd'):
            self.assertIn(package, package_line.split())
        for package in ('lightdm', 'adw-gtk3', 'i3', 'bspwm', 'sxhkd', 'xwallpaper', 'clipmenu'):
            self.assertNotIn(package, package_line.split())
        self.assertFalse(self.config.exists())
        self.assertFalse(self.log.exists())

    def test_fresh_desktop_package_names(self):
        for distro, browser, file_manager, gtk_theme in (('debian', 'firefox-esr', 'thunar', None),
                                                        ('fedora', 'firefox', 'Thunar', 'adw-gtk3-theme'),
                                                        ('arch', 'firefox', 'thunar', 'adw-gtk-theme')):
            with self.subTest(distro=distro):
                env = self.package_env(distro)
                code, out = self.install('--fresh', '--dry-run', env=env)
                self.assertEqual(code, 0, out)
                package_line, = [line for line in out.splitlines() if 'plan: sudo ' in line]
                for package in (browser, file_manager, 'feh', 'copyq', 'kitty', 'qt5ct', 'qt6ct', 'xsettingsd'):
                    self.assertIn(package, package_line.split())
                self.assertNotIn('jq', package_line.split())
                self.assertEqual({pkg for pkg in package_line.split() if pkg.startswith('adw-gtk')},
                                 {gtk_theme} if gtk_theme else set())
                shutil.rmtree(env['REVENANT_SYSTEM_ROOT'])
                self.assertFalse(self.log.exists())

    def test_fedora_seeds_qt_palette_and_reviewed_login_profile(self):
        env = self.package_env('fedora')
        for rel in ('scripts/theming/theme-templates.py', 'scripts/theming/theme-hooks.py',
                    'scripts/theming/xsettings.py',
                    'scripts/bspwm/bspwm_config.py', 'themes/dracula.json'):
            (self.src / rel).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(ROOT / rel, self.src / rel)
        for tool in ('qt5ct', 'qt6ct'):
            self.fake(tool, 'exit 91')
        profile = self.home / '.profile'
        profile.write_text('# personal configuration\n')
        code, out = self.install('--fresh', '--no-packages', '--dry-run', env=env)
        self.assertEqual(code, 0, out)
        self.assertIn('Qt platform theme at X11 login', out)
        self.assertFalse(self.config.exists())
        self.assertEqual(profile.read_text(), '# personal configuration\n')

        code, out = self.terminal('--fresh', '--no-packages', '--yes', env=env, reply='y')
        self.assertEqual(code, 0, out)
        self.assertIn('Fusion and the Revenant palette configured', out)
        self.assertEqual((self.home / '.profile.bak').read_text(), '# personal configuration\n')
        settings = self.config / 'revenant/settings.json'
        self.assertEqual(json.loads(settings.read_text()), {'theme': {'templates': ['qt']}})
        for tool in ('qt5ct', 'qt6ct'):
            ini = self.config / tool / (tool + '.conf')
            link = self.config / tool / 'colors/revenant.conf'
            self.assertIn(f'style=Fusion\ncustom_palette=true\ncolor_scheme_path={link}', ini.read_text())
            self.assertEqual(link.resolve(), self.config / 'revenant/integrations/qt/palette.conf')
            self.assertIn('#282a36', link.read_text())

        self.fake('systemctl', 'printf "%s\n" "$*:$QT_QPA_PLATFORMTHEME" >> "$HOME/qt-imports"')
        imports = self.home / 'qt-imports'
        for display, before, expected in ((':42', '', 'qt5ct'), (':42', 'gtk3', 'gtk3'),
                                          (':42', 'qt6ct', 'qt6ct'), ('', 'qt5ct', 'qt5ct')):
            probe = subprocess.run(['/bin/sh', '-c', '. "$HOME/.profile"; printf "%s" "$QT_QPA_PLATFORMTHEME"'],
                                   env=self.env | {'DISPLAY': display, 'QT_QPA_PLATFORMTHEME': before},
                                   text=True, capture_output=True, check=True)
            self.assertEqual(probe.stdout, expected)
        self.assertEqual(imports.read_text().splitlines(), [
            '--user import-environment QT_QPA_PLATFORMTHEME:qt5ct',
            '--user import-environment QT_QPA_PLATFORMTHEME:qt6ct',
        ])

        modern = profile.read_text()
        start = modern.index('if [ -n "${DISPLAY:-}" ] && command -v systemctl')
        end = modern.index('# <<< Revenant Qt <<<', start)
        legacy = modern[:start] + modern[end:] + '# personal footer\n'
        profile.write_text(legacy)
        code, out = self.terminal('--fresh', '--no-packages', '--yes', env=env, reply='y')
        self.assertEqual(code, 0, out)
        self.assertEqual(profile.read_text(), modern + '# personal footer\n')
        self.assertEqual((self.home / '.profile.1.bak').read_text(), legacy)
        self.assertEqual(self.install('--fresh', '--no-packages', '--yes', env=env)[0], 0)
        self.assertEqual(profile.read_text().count('# >>> Revenant Qt >>>'), 1)
        self.assertFalse((self.home / '.profile.2.bak').exists())

    def test_missing_quickshell_is_reported_without_publishing_wm_config(self):
        self.fake('qs', 'exit 1')
        code, out = self.install('--no-packages', '--yes')
        self.assertEqual(code, 1, out)
        self.assertIn('not ready to run', out)
        self.assertIn('Config: skipped until Quickshell 0.3+ is available.', out)
        self.assertTrue((self.target / '.installed-from.json').is_file())
        self.assertFalse((self.config / 'i3').exists())

    def test_fresh_arch_reviews_full_upgrade(self):
        env = self.package_env('arch')
        code, out = self.install('--dry-run', env=env)
        self.assertEqual(code, 0, out)
        self.assertIn('plan: sudo pacman -Syu', out)
        self.assertIn('upgrade the full system', out)
        self.assertFalse(self.log.exists())

    def test_xorg_and_startx_are_reviewed_for_tty_login(self):
        env = self.package_env('ubuntu')
        sysroot = Path(env['REVENANT_SYSTEM_ROOT'])
        (sysroot / 'usr/bin/Xorg').unlink()
        (sysroot / 'usr/bin/startx').unlink()
        (sysroot / 'etc/X11/default-display-manager').unlink()
        code, out = self.install('--dry-run', env=env)
        self.assertEqual(code, 0, out)
        self.assertRegex(out, r'(?m)plan: sudo apt-get install .* xserver-xorg xinit$')
        (sysroot / 'etc/X11/default-display-manager').write_text('existing\n')
        code, out = self.install('--dry-run', env=env)
        self.assertEqual(code, 0, out)
        self.assertRegex(out, r'(?m)plan: sudo apt-get install .* xserver-xorg$')

    def lightdm_env(self, distro='fedora'):
        env = self.package_env(distro)
        system = Path(env['REVENANT_SYSTEM_ROOT'])
        (system / 'etc/X11/default-display-manager').unlink()
        (system / 'run/systemd/system').mkdir(parents=True)
        (system / 'etc/systemd/system').mkdir(parents=True)
        self.fake('systemctl', '''case "$*" in
  'get-default') if [ -f "$HOME/boot-target" ]; then cat "$HOME/boot-target"; else echo multi-user.target; fi;;
  'is-enabled lightdm.service') [ -L "$REVENANT_SYSTEM_ROOT/etc/systemd/system/display-manager.service" ] &&
      echo enabled;;
  *) echo "unexpected systemctl $*" >> "$LOG"; exit 91;;
esac''')
        self.fake('sudo', '''echo "sudo $1 $2 ${3:-}" >> "$LOG"
case "$*" in
  'dnf install -y --skip-unavailable '*)
    case " $* " in *' lightdm lightdm-gtk '*) ;; *) exit 91;; esac
    umask 022
    mkdir -p "$REVENANT_SYSTEM_ROOT/etc/lightdm" "$REVENANT_SYSTEM_ROOT/usr/share/xgreeters" "$REVENANT_SYSTEM_ROOT/usr/share/xsessions"
    printf '[Desktop Entry]\n' > "$REVENANT_SYSTEM_ROOT/usr/share/xgreeters/lightdm-gtk-greeter.desktop"
    printf '[Desktop Entry]\n' > "$REVENANT_SYSTEM_ROOT/usr/share/xsessions/${TEST_WM:-i3}.desktop"
    if [ "${TEST_LOGIN_RACE:-0}" = 1 ]; then
        ln -s /usr/lib/systemd/system/gdm.service "$REVENANT_SYSTEM_ROOT/etc/systemd/system/display-manager.service"
    fi;;
  '/bin/sh -c '*)
    [ "$4" = revenant-lightdm ] && [ "$5" = /etc/lightdm/lightdm.conf.d/90-revenant-greeter.conf ] || exit 91
    /bin/sh -c "$3" "$4" "$REVENANT_SYSTEM_ROOT$5" "$6";;
  'systemctl enable lightdm.service')
    ln -s /usr/lib/systemd/system/lightdm.service "$REVENANT_SYSTEM_ROOT/etc/systemd/system/display-manager.service";;
  'systemctl set-default graphical.target') printf 'graphical.target\n' > "$HOME/boot-target";;
  *) exit 91;;
esac''')
        return env, system

    def test_lightdm_preview_shows_distro_greeter_without_mutation(self):
        for distro, greeter in (('fedora', 'lightdm-gtk'), ('ubuntu', 'lightdm-gtk-greeter'),
                                ('arch', 'lightdm-gtk-greeter')):
            with self.subTest(distro=distro):
                env, system = self.lightdm_env(distro)
                code, out = self.terminal('--dry-run', '--yes', env=env)
                self.assertEqual(code, 0, out)
                self.assertIn('No login manager detected.', out)
                self.assertIn(f'Optional graphical login: lightdm {greeter}.', out)
                self.assertNotIn('[y/N]', out)
                self.assertFalse(self.log.exists())
                self.assertFalse(self.config.exists())
                shutil.rmtree(system)

    def test_lightdm_is_not_offered_for_an_installed_or_configured_manager(self):
        env, system = self.lightdm_env()
        unit = system / 'usr/lib/systemd/system/gdm.service'
        unit.parent.mkdir(parents=True)
        unit.touch()
        for mode in ('installed', 'configured'):
            with self.subTest(mode=mode):
                if mode == 'configured':
                    unit.unlink()
                    # Even a broken alias may represent a deliberate selection.
                    (system / 'etc/systemd/system/display-manager.service').symlink_to('/missing/custom.service')
                code, out = self.terminal('--dry-run', env=env)
                self.assertEqual(code, 0, out)
                self.assertIn('Login manager detected.', out)
                self.assertNotIn('Optional graphical login', out)
                self.assertFalse(self.log.exists())

    def test_lightdm_requires_opt_in_and_final_approval(self):
        env, system = self.lightdm_env()
        for args, reply in (((), ['y', 'n']), (('--yes',), 'n')):
            with self.subTest(args=args):
                (self.bin / 'sudo').write_text(
                    '#!/bin/sh\ncase "$1" in -v) exit 0;; -n) shift;; esac\n'
                    'echo "sudo $*" >> "$LOG"\n')
                code, out = self.terminal(*args, env=env, reply=reply)
                self.assertEqual(code, 0, out)
                self.assertIn('Set up LightDM for graphical login?', out)
                if args:
                    self.assertNotIn(' lightdm ', self.log.read_text() + ' ')
                    self.assertTrue(self.target.exists())
                else:
                    self.assertFalse(self.log.exists())
                    self.assertFalse(self.target.exists())
                self.assertFalse((system / 'etc/lightdm').exists())
                self.assertFalse((self.home / 'boot-target').exists())

    def test_lightdm_setup_follows_bspwm_config_and_uses_fedora_greeter(self):
        env, system = self.lightdm_env()
        self.fake('bspwm', 'exit 0')
        self.fake('sxhkd', 'exit 0')
        (self.bin / 'i3').unlink()
        code, out = self.terminal('--yes', env=env | {'TEST_WM': 'bspwm'}, reply='y')
        self.assertEqual(code, 0, out)
        self.assertIn('applied for the next login', out)
        self.assertIn('LightDM: enabled for graphical login on the next boot.', out)
        self.assertTrue((self.config / 'bspwm/bspwmrc').stat().st_mode & 0o100)
        self.assertEqual((system / 'etc/lightdm/lightdm.conf.d/90-revenant-greeter.conf').read_text(),
                         '[Seat:*]\ngreeter-session=lightdm-gtk-greeter\nuser-session=bspwm\n')
        self.assertEqual((self.home / 'boot-target').read_text(), 'graphical.target\n')
        self.assertIn('sudo systemctl enable lightdm.service', self.log.read_text())
        self.assertNotRegex(self.log.read_text(), r'systemctl (?:start|restart|isolate)|--now')

    def test_lightdm_does_not_override_a_login_manager_added_during_install(self):
        env, system = self.lightdm_env()
        code, out = self.terminal('--yes', env=env | {'TEST_LOGIN_RACE': '1'}, reply='y')
        self.assertEqual(code, 1, out)
        self.assertIn('Login manager configuration changed during setup.', out)
        self.assertEqual(os.readlink(system / 'etc/systemd/system/display-manager.service'),
                         '/usr/lib/systemd/system/gdm.service')
        self.assertFalse((system / 'etc/lightdm/lightdm.conf.d').exists())
        self.assertNotIn('sudo systemctl', self.log.read_text())

    def test_fedora_copr_is_approved_before_apply(self):
        env = self.package_env('fedora')
        self.fake('dnf', '''case "$*" in
  --version) echo 'libdnf5 version 5.4.0.0';;
  'copr --help') [ -f "$HOME/plugin" ];;
  '--cacheonly repolist --enabled') exit 0;;
  *) exit 91;;
esac''')
        self.fake('qs', '''case "$*" in
  --version) if [ -f "$HOME/quickshell" ]; then echo 'Quickshell 0.3.0'; else echo 'Quickshell 0.2.0'; fi;;
  list*) echo '[]';;
esac''')
        self.fake('sudo', '''echo "$*" >> "$LOG"
case "$*" in
  'dnf install -y dnf5-plugins') touch "$HOME/plugin";;
  'dnf -y copr enable errornointernet/quickshell') touch "$HOME/copr";;
  'dnf install -y quickshell') [ -f "$HOME/copr" ] && touch "$HOME/quickshell";;
  'dnf install -y --skip-unavailable '*) :;;
  *) exit 91;;
esac''')
        code, out = self.terminal(env=env, reply=['y', 'n'])
        self.assertEqual(code, 0, out)
        self.assertFalse(self.log.exists())
        self.assertFalse(self.target.exists())
        code, out = self.terminal('--yes', env=env, reply='y')
        self.assertEqual(code, 0, out)
        self.assertIn('Quickshell COPR transaction completed', out)
        normal, *fallback = self.log.read_text().splitlines()[:4]
        self.assertTrue(normal.startswith('dnf install -y --skip-unavailable '), normal)
        self.assertEqual(fallback, [
            'dnf install -y dnf5-plugins',
            'dnf -y copr enable errornointernet/quickshell',
            'dnf install -y quickshell',
        ])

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
        for args in (('--update', '-y'), ('--fresh', '--no-packages', '-n', '-y')):
            with self.subTest(args=args):
                code, out = self.install(*args, env=env)
                self.assertEqual(code, 0, out)
                self.assertNotIn('plan: sudo', out)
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

    def test_default_starts_fresh_and_explicit_update_does_not(self):
        code, out = self.install('--update', '--yes')
        self.assertEqual(code, 0, out)
        self.assertIn('./install.sh --fresh --dry-run', out)
        self.assertFalse(self.target.exists())
        code, out = self.install('--yes', '--no-packages')
        self.assertEqual(code, 0, out)
        self.assertIn('Mode: Fresh setup', out)
        self.assertTrue((self.target / 'shell.qml').exists())
        code, out = self.install('--yes')
        self.assertEqual(code, 0, out)
        self.assertIn('Mode: Update', out)
        self.assertIn('shell files unchanged', out)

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
                   if line.strip().startswith(f'plan: sudo {manager} ')]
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
        self.assertEqual([line.strip() for line in out.splitlines() if 'remove: ' in line and line.endswith('.sh')],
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
        self.assertEqual([line.strip() for line in out.splitlines() if 'remove: ' in line and line.endswith('.sh')],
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
        self.assertEqual([line.strip() for line in out.splitlines() if 'remove: ' in line and line.endswith('.sh')],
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
        code, out = self.install('-y')
        self.assertEqual(code, 0, out)
        self.assertIn('shell target could not be resolved', out)
        code, out = self.install('--fresh', '-y', '--no-packages')
        self.assertEqual(code, 3, out)
        self.assertIn('link', out)
        self.assertTrue(self.target.is_symlink())
        self.assertEqual(self.install('-n', env={'XDG_CONFIG_HOME': '../unsafe'})[0], 3)
        self.assertFalse(self.log.exists())

    def test_update_preview_points_to_existing_deployment_under_linked_parent(self):
        deployed = self.root / 'dotfiles/quickshell/revenant'
        deployed.mkdir(parents=True)
        (deployed / 'shell.qml').write_text('// dotfiles deployment\n')
        self.config.mkdir()
        self.target.parent.symlink_to(deployed.parent)
        code, out = self.install('--dry-run')
        self.assertEqual(code, 0, out)
        self.assertIn('Mode: Update (dry run)', out)
        self.assertIn(f'the existing target resolves to {deployed}', out)
        self.assertIn('Next step\n  Manage this deployment through its checkout or dotfiles tool.', out)
        self.assertTrue(self.target.parent.is_symlink())
        self.assertEqual((deployed / 'shell.qml').read_text(), '// dotfiles deployment\n')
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
        # Debian i3-wm 4.24-1's search loop; the fixture must never be executed.
        self.fake('i3-sensible-terminal', '''for terminal in "$TERMINAL" x-terminal-emulator mate-terminal gnome-terminal terminator xfce4-terminal urxvt rxvt termit Eterm aterm uxterm xterm roxterm termite lxterminal terminology st qterminal lilyterm tilix terminix konsole kitty guake tilda alacritty hyper wezterm rio; do
    if command -v "$terminal" > /dev/null 2>&1; then
        exec "$terminal" "$@"
    fi
done
echo 'unexpected wrapper invocation' >> "$LOG"; exit 91''')
        kitty = self.root / 'kitty'
        kitty.write_text('#!/bin/sh\necho "unexpected terminal invocation" >> "$LOG"\nexit 91\n')
        kitty.chmod(0o755)
        return env | {'KITTY_FIXTURE': str(kitty)}

    def prepare_starter_terminal(self):
        env = self.terminal_fixture()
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
            'bindsym $mod+Return exec --no-startup-id i3-sensible-terminal',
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

    def test_starter_resolves_terminal_alternatives_without_launch(self):
        env = self.prepare_starter_terminal()
        (self.bin / 'x-terminal-emulator').symlink_to(env['KITTY_FIXTURE'])
        code, out = self.terminal('--i3-starter', '-y', env=env)
        self.assertEqual(code, 0, out)
        self.assertIn('Open terminal: resolves to x-terminal-emulator', out)
        self.assertNotIn('Install Kitty for', out)
        self.assertNotIn('unexpected', self.log.read_text())

    def test_starter_terminal_override_is_one_executable(self):
        env = self.prepare_starter_terminal()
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
        env = self.prepare_starter_terminal()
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
                                  ('sh -c "exec xterm"', 'binding could not be determined')):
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
        self.assertRegex(out, r'shell: \d+ path\(s\)')
        self.assertNotRegex(out, r'(?m)^    (add|update|remove):')
        self.assertIn('i3 -C', out)
        self.assertIn('Would apply', out)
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

    def terminal(self, *args, reply=None, width=40, env=None, screens=()):
        replies = iter([reply] if isinstance(reply, str) else (reply or []))
        screens = iter(screens)
        expected = next(screens, None)
        master, slave = pty.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack('HHHH', 24, width, 0, 0))
        with subprocess.Popen(['bash', str(self.src / 'install.sh'), *args], cwd=self.home,
                              env=self.env | (env or {}), stdin=slave, stdout=slave, stderr=slave,
                              start_new_session=True) as p:
            os.close(slave)
            try:
                data = bytearray()
                screen_start = 0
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
                    if expected and data.find(expected[0], screen_start) >= 0:
                        os.write(master, expected[1])
                        screen_start = len(data)
                        expected = next(screens, None)
                    if data.endswith((b'[y/N] ', b'to replace the entire i3 directory: ',
                                      b'Type YES to enable Debian Backports: ',
                                      b'Choose [1/2/0, Enter for shell only] ')):
                        answer = next(replies, '')
                        os.write(master, answer.encode() + b'\n')
                self.assertIsNone(expected, data)
                return p.wait(timeout=2), data.decode().replace('\r\n', '\n')
            finally:
                if p.poll() is None:
                    os.killpg(p.pid, signal.SIGKILL)
                os.close(master)

    def test_wm_picker_and_final_review_are_read_only(self):
        env = self.package_env('ubuntu')
        (self.bin / 'i3').unlink()
        code, out = self.install('--dry-run', '--yes', env=env)
        self.assertEqual(code, 0, out)
        self.assertIn('1  Install i3 (i3)', out)
        self.assertIn('2  Install BSPWM (bspwm and sxhkd)', out)
        self.assertNotIn('Choose [1/2/0', out)
        self.assertFalse(self.target.exists())
        self.assertFalse(self.log.exists())
        code, out = self.terminal(env=env, reply=['invalid', '2', 'y', 'y', 'n'])
        self.assertEqual(code, 0, out)
        self.assertIn('Enter 1, 2, or 0.', out)
        self.assertIn('setup cancelled', out)
        self.assertFalse(self.config.exists())
        self.assertFalse(self.log.exists())

    def test_bspwm_install_reports_transaction_without_package_output(self):
        env = self.package_env('ubuntu')
        (self.bin / 'i3').unlink()
        self.fake('sudo', '''echo "$*" >> "$LOG"
case " $* " in
    *' bspwm sxhkd '*) cp /bin/true "${0%/*}/bspwm"; cp /bin/true "${0%/*}/sxhkd";;
    *) exit 91;;
esac
echo "Download progress that should be hidden"''')
        code, out = self.terminal('--yes', env=env | {'TERM': 'xterm', 'NO_COLOR': '1'}, reply='2')
        self.assertEqual(code, 0, out)
        (transaction,) = self.log.read_text().splitlines()
        self.assertIn('bspwm sxhkd', transaction)
        self.assertNotIn('i3', transaction.split())
        self.assertIn('\n  apt-get install\n', out)
        self.assertNotIn('Download progress that should be hidden', out)
        self.assertNotIn('\x1b[35m', out)
        rc = self.config / 'bspwm/bspwmrc'
        shortcuts = self.config / 'sxhkd/bspwmrc'
        self.assertTrue(rc.stat().st_mode & 0o100)
        self.assertIn('qs -c revenant &', rc.read_text())
        self.assertIn('sxhkd -c "$XDG_CONFIG_HOME/sxhkd/bspwmrc" &', rc.read_text())
        hotkeys = shortcuts.read_text()
        self.assertIn('# Action: Open app launcher\nsuper + d\n    qs -c revenant ipc call shell launcher', hotkeys)
        self.assertIn('# Action: Open clipboard history\nsuper + v\n    qs -c revenant ipc call shell clipboard', hotkeys)
        self.assertIn('super + @Return\n    gtk-launch kitty', hotkeys)
        self.assertIn('super + @e\n    thunar', hotkeys)
        self.assertIn('# Action: Open Firefox\nsuper + @b\n    firefox\n', hotkeys)
        self.assertIn('super + @{q,BackSpace}', hotkeys)
        self.assertIn('super + {1-9}', hotkeys)
        self.assertIn('Print\n    "$XDG_CONFIG_HOME/quickshell/revenant/scripts/screenshot/screenshot-capture.sh" region', hotkeys)
        self.assertIn('bracketright\n    "$XDG_CONFIG_HOME/bspwm/bspwmrc" 1; kill -USR1 "$PPID"', hotkeys)
        self.assertNotIn('brave-origin', hotkeys)
        self.assertNotIn('flatpak run', hotkeys)
        self.assertFalse((self.config / 'sxhkd/sxhkdrc').exists())
        self.assertFalse((self.config / 'i3').exists())
        self.assertEqual(list(self.root.glob('revenant-install.*.log')), [])

        self.fake('bspc', '''printf '%s\n' "$*" >> "$LOG"
case "$*" in
    'query -M -m HDMI-1') printf '0x2\n';;
    'query -M') printf '0x1\n0x2\n0x3\n';;
    'config external_rules_command') printf '%s\n' "$EXTERNAL_RULES";;
esac''')
        self.fake('bspwm', 'echo 0.9.12')
        self.log.write_text('')
        subprocess.run([rc, '1'], env=self.env, check=True, timeout=5)
        commands = self.log.read_text().splitlines()
        self.assertIn('rule -a *:*:revenant state=floating center=on border=off focus=on', commands)
        self.assertIn('rule -a *:*:revenant-shot state=floating layer=above border=off focus=on', commands)
        self.assertIn('rule -a weatherpop state=floating center=on rectangle=640x1000+0+0', commands)
        self.assertFalse(any('revenant-settings' in command for command in commands))
        self.assertTrue(all(command.startswith(('config ', 'rule ')) for command in commands))

        rules = self.target / 'scripts/bspwm/panel-rules.sh'
        self.fake('bspwm', 'echo 0.9.9')
        self.log.write_text('')
        subprocess.run([rc, '1'], env=self.env, check=True, timeout=5)
        commands = self.log.read_text().splitlines()
        self.assertIn(f'config external_rules_command {rules}', commands)
        self.assertFalse(any('*:*:' in command for command in commands))
        self.log.write_text('')
        subprocess.run([rules, '--register'], env=self.env | {'EXTERNAL_RULES': '/user/rules'},
                       capture_output=True, check=True, timeout=5)
        self.assertEqual(self.log.read_text().splitlines(), ['config external_rules_command'])

        self.fake('xrandr', 'echo "HDMI-1 connected primary"')
        self.fake('qs', 'exit 0')
        self.fake('sxhkd', 'printf "sxhkd %s\\n" "$*" >> "$LOG"')
        self.log.write_text('')
        subprocess.run([rc], env=self.env, capture_output=True, check=True, timeout=5)
        commands = self.log.read_text().splitlines()
        self.assertIn(f'sxhkd -c {shortcuts}', commands)
        monitors = [command for command in commands if command.startswith('monitor ')]
        self.assertEqual(monitors, ['monitor 0x2 -d 1 2 3 6 7', 'monitor 0x1 -d 4 5 8 9',
                                   'monitor 0x3 -d 10', 'monitor -f 0x2'])

    def test_arch_installs_only_the_selected_i3_wm(self):
        env = self.package_env('arch')
        (self.bin / 'i3').unlink()
        self.fake('sudo', '''echo "$*" >> "$LOG"
cat > "${0%/*}/i3" <<'I3'
#!/bin/sh
[ "$1" = -C ]
I3
chmod +x "${0%/*}/i3"''')
        code, out = self.terminal('--yes', env=env, reply='1')
        self.assertEqual(code, 0, out)
        (transaction,) = self.log.read_text().splitlines()
        self.assertTrue(transaction.startswith('pacman -Syu '), out)
        self.assertIn('i3-wm', transaction.split())
        self.assertNotIn('bspwm', transaction.split())
        self.assertNotIn('sxhkd', transaction.split())
        self.assertTrue((self.config / 'i3/config').exists())

    def test_both_wms_offer_configuration_only_and_preserve_bspwm_files(self):
        self.fake('bspwm', 'exit 91')
        self.fake('sxhkd', 'exit 91')
        original = self.config / 'bspwm/bspwmrc'
        original.parent.mkdir(parents=True)
        original.write_text('# existing BSPWM startup\n')
        shared = self.config / 'sxhkd/sxhkdrc'
        shared.parent.mkdir(parents=True)
        shared.write_text('# shared shortcuts\n')
        code, out = self.terminal('--no-packages', '--yes', reply='2')
        self.assertEqual(code, 0, out)
        self.assertIn('1  Configure i3', out)
        self.assertIn('2  Configure BSPWM', out)
        self.assertNotIn('Install BSPWM', out)
        self.assertIn('BSPWM integration in docs/installer.md', out)
        self.assertEqual(original.read_text(), '# existing BSPWM startup\n')
        self.assertTrue((self.config / 'sxhkd/bspwmrc').exists())
        self.assertEqual(shared.read_text(), '# shared shortcuts\n')
        self.assertFalse((self.config / 'i3').exists())
        self.assertFalse(self.log.exists())

    def test_both_wms_prefer_confirmed_active_bspwm(self):
        self.fake('bspwm', 'exit 91')
        self.fake('bspc', '[ "$*" = "query -M" ]')
        self.fake('sxhkd', 'exit 91')
        code, out = self.install('--no-packages', '--yes')
        self.assertEqual(code, 0, out)
        self.assertIn('Setup choice: bspwm.', out)
        self.assertNotIn('Configure i3', out)
        self.assertTrue((self.config / 'bspwm/bspwmrc').exists())
        self.assertFalse((self.config / 'i3').exists())

    def test_managed_wizard_offers_new_bspwm_with_backup_and_separate_consent(self):
        self.fresh()
        self.fake('bspwm', 'exit 0')
        self.fake('sxhkd', 'exit 0')
        rc = self.config / 'bspwm/bspwmrc'
        rc.parent.mkdir()
        rc.write_text('# personal startup\n')
        rc.chmod(0o644)
        shortcuts = self.config / 'sxhkd/bspwmrc'
        shortcuts.parent.mkdir()
        shared = shortcuts.with_name('sxhkdrc')
        shared.write_text('# shared shortcuts\n')
        backup = rc.with_name('bspwmrc.bak')
        backup.write_text('# earlier backup\n')
        next_backup = rc.with_name('bspwmrc.1.bak')

        code, out = self.install('--dry-run', '--yes')
        self.assertEqual(code, 0, out)
        self.assertIn(str(next_backup), out)
        self.assertNotIn('[y/N]', out)
        self.assertFalse(next_backup.exists())
        code, out = self.terminal('--update', '--yes')
        self.assertEqual(code, 0, out)
        self.assertNotIn('Window manager starters', out)
        code, out = self.install('--yes')
        self.assertEqual(code, 0, out)
        self.assertFalse(shortcuts.exists())
        self.assertEqual(rc.read_text(), '# personal startup\n')

        code, out = self.terminal('--yes', reply=['n', 'n'])
        self.assertEqual(code, 0, out)
        self.assertIn('Back up the existing bspwmrc', out)
        self.assertIn('Seed the missing BSPWM shortcuts starter?', out)
        self.assertFalse(next_backup.exists())
        self.assertFalse(shortcuts.exists())

        code, out = self.terminal('--yes', reply=['y', 'y'])
        self.assertEqual(code, 0, out)
        self.assertEqual(next_backup.read_text(), '# personal startup\n')
        self.assertEqual(next_backup.stat().st_mode & 0o777, 0o644)
        self.assertEqual(backup.read_text(), '# earlier backup\n')
        self.assertEqual(rc.read_bytes(), (self.src / 'scripts/install/bspwmrc.in').read_bytes())
        self.assertTrue(rc.stat().st_mode & 0o100)
        self.assertTrue(shortcuts.is_file())
        self.assertEqual(shared.read_text(), '# shared shortcuts\n')
        code, out = self.terminal('--yes')
        self.assertEqual(code, 0, out)
        self.assertNotIn('[y/N]', out)
        self.assertFalse(rc.with_name('bspwmrc.2.bak').exists())

    def test_managed_bspwm_seed_rejects_edits_after_review(self):
        self.fresh()
        target = self.config / 'bspwm/bspwmrc'
        target.parent.mkdir()
        target.write_text('# reviewed startup\n')
        cmd = ['python3', '-B', str(self.src / 'scripts/install/shell-copy.py'),
               'integration', str(self.src), str(self.target), 'update', 'bspwm', 'seed-bspwmrc']
        review = subprocess.run([*cmd, 'review'], env=self.env, capture_output=True, text=True, check=True)
        kind, token = review.stdout.splitlines()[0].split()
        self.assertEqual(kind, 'protected')
        target.write_text('# edit after review\n')
        apply = subprocess.run([*cmd, 'apply', token], env=self.env, capture_output=True, text=True)
        self.assertEqual(apply.returncode, 3, apply.stderr)
        self.assertIn('integration plan changed', apply.stderr)
        self.assertEqual(target.read_text(), '# edit after review\n')
        self.assertFalse(target.with_name('bspwmrc.bak').exists())

    def test_managed_wizard_uses_typed_i3_replacement_approval(self):
        self.fresh()
        folder = self.config / 'i3'
        main = folder / 'config'
        main.write_text('# existing i3 setup\n')
        code, out = self.terminal('--yes', reply='n')
        self.assertEqual(code, 0, out)
        self.assertIn('Type "replace i3"', out)
        self.assertEqual(main.read_text(), '# existing i3 setup\n')
        code, out = self.terminal('--yes', reply='replace i3')
        self.assertEqual(code, 0, out)
        self.assertEqual((folder.with_name('i3.bak') / 'config').read_text(), '# existing i3 setup\n')
        self.assertIn('applied for the next login', out)

    def test_bspwm_apply_preserves_a_config_created_after_review(self):
        env = self.package_env('ubuntu')
        self.fake('bspwm', 'exit 91')
        self.fake('sxhkd', 'exit 91')
        (self.bin / 'i3').unlink()
        self.config.mkdir()
        self.fake('sudo', '''mkdir -p "$XDG_CONFIG_HOME/bspwm"
printf '# concurrent edit\n' > "$XDG_CONFIG_HOME/bspwm/bspwmrc"''')
        code, out = self.install('--yes', env=env)
        self.assertEqual(code, 1, out)
        self.assertIn('integration plan changed', out)
        self.assertEqual((self.config / 'bspwm/bspwmrc').read_text(), '# concurrent edit\n')
        self.assertTrue((self.config / 'sxhkd/bspwmrc').exists())

    def test_failed_package_transaction_keeps_private_log_and_short_excerpt(self):
        env = self.package_env('fedora')
        self.fake('sudo', '''echo "$*" >> "$LOG"
echo 'early output'
for line in 1 2 3 4 5 6 7 8 9 10 11 12; do echo "package output $line"; done
echo 'transaction diagnostic'
exit 42''')
        code, out = self.install('--yes', env=env | {'TERM': 'xterm'})
        self.assertEqual(code, 1, out)
        self.assertIn('Partial setup', out)
        self.assertIn('transaction diagnostic', out)
        self.assertNotIn('early output', out)
        self.assertNotIn('\x1b', out)
        (install_log,) = self.root.glob('revenant-install.*.log')
        self.assertIn(str(install_log), out)
        self.assertEqual(install_log.stat().st_mode & 0o777, 0o600)
        self.assertIn('early output', install_log.read_text())
        self.assertTrue((self.target / 'shell.qml').exists())
        self.assertNotIn('copr enable', self.log.read_text())

    def test_terminal_headings_fit_and_follow_setup_order(self):
        for width in (0, 40, 80):
            with self.subTest(width=width):
                code, out = self.terminal('--fresh', '--no-packages', '--dry-run',
                                          width=width, env={'TERM': 'xterm', 'LC_ALL': 'C'})
                self.assertEqual(code, 0, out)
                plain = re.sub(r'\x1b\[[0-9;]*m', '', out)
                title = plain.splitlines()[0]
                self.assertEqual(title, 'Revenant installer')
                self.assertLessEqual(len(title), width or 40)
                headings = [line for line in plain.splitlines() if line and not line.startswith(' ')]
                self.assertEqual(headings, [
                    'Revenant installer', 'Desktop setup', 'Shell copy', 'System packages',
                    'Desktop configuration', 'Summary',
                ])
                self.assertIn('Summary\n  no changes made (dry run)', plain)
                self.assertNotIn('[y/N]', plain)
                self.assertFalse(self.target.exists())

    def test_terminal_accent_does_not_style_action_output(self):
        unstyled = None
        for env in ({'TERM': 'xterm'}, {'TERM': 'xterm', 'NO_COLOR': '1'}, {'TERM': 'dumb'}):
            with self.subTest(env=env):
                code, out = self.terminal('--fresh', '--no-packages', '--dry-run', width=80, env=env)
                self.assertEqual(code, 0, out)
                if unstyled is None:
                    self.assertIn('\x1b[35mShell copy\x1b[0m', out)
                    unstyled = re.sub(r'\x1b\[[0-9;]*m', '', out)
                else:
                    self.assertNotIn('\x1b', out)
                    self.assertEqual(out, unstyled)
                for line in out.splitlines():
                    if '\x1b' in line:
                        self.assertRegex(line, r'^\x1b\[35m[^ \x1b][^\x1b]*\x1b\[0m$')

    def test_redirected_output_keeps_plain_log_labels(self):
        code, out = self.install('--fresh', '--no-packages', '--dry-run', env={'TERM': 'xterm'})
        self.assertEqual(code, 0, out)
        self.assertNotIn('\x1b', out)
        self.assertNotIn('##', out)
        self.assertTrue(out.startswith('Revenant installer\n  Mode: '), out)
        self.assertIn('\nShell copy\n', out)
        self.assertIn('\nSummary\n  no changes made (dry run)\n', out)

    def test_terminal_help_groups_options_without_setup(self):
        code, out = self.terminal('--help', env={'TERM': 'xterm', 'NO_COLOR': '1'})
        self.assertEqual(code, 0, out)
        self.assertTrue(out.startswith('Revenant installer\n'), out)
        self.assertIn('Options\n  -n, --dry-run', out)
        self.assertIn('Examples\n  ./install.sh --dry-run', out)
        self.assertNotIn('Shell copy', out)
        self.assertFalse(self.target.exists())
        self.assertFalse(self.log.exists())

    def test_terminal_dry_run_no_prompt_and_blank_declines(self):
        self.fresh()
        self.put('shell.qml', '// second version\n')
        code, out = self.terminal('-n', '-y')
        self.assertEqual(code, 0, out)
        self.assertNotIn('[y/N]', out)
        self.assertNotIn('\x1b', out)
        code, out = self.terminal('--plain', reply='', width=80, env={'TERM': 'xterm', 'NO_COLOR': '1'})
        self.assertEqual(code, 0, out)
        self.assertIn('Apply this shell update? [y/N]', out)
        self.assertNotIn('\x1b', out)
        self.assertEqual((self.target / 'shell.qml').read_text(), '// first version\n')

    def test_terminal_ui_defaults_to_no_and_applies_only_after_selection(self):
        try:
            import curses
        except ImportError:
            self.skipTest('curses required')
        try:
            curses.setupterm('xterm')
        except curses.error:
            self.skipTest('xterm terminfo required')
        self.fake('bspwm', 'exit 1')
        for keys, installed in ((b'\r', False), (b'\x1bOB\r', True)):
            with self.subTest(installed=installed):
                code, out = self.terminal('--no-packages', width=80, env={'TERM': 'xterm'}, screens=(
                    (b'Choose a desktop setup', b'\r'),
                    (b'Apply the reviewed setup?', keys),
                    (b'Close installer', b'\r'),
                ))
                self.assertEqual(code, 0, out)
                self.assertIn('REVENANT  /  INSTALLER', out)
                self.assertEqual((self.target / 'shell.qml').is_file(), installed)
        self.assertFalse(self.log.exists())


if __name__ == '__main__':
    unittest.main()
