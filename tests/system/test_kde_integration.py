from concurrent.futures import ThreadPoolExecutor
import fcntl
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from threading import Event
import unittest


ROOT = Path(__file__).resolve().parents[2]
SCRIPTS = ROOT / 'scripts/theming'
PALETTE = dict.fromkeys('bg fg comment selection red green yellow blue mauve cyan'.split(), '#123456')


class KdeIntegrationTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.config = self.home / 'config'
        self.root = self.config / ROOT.name
        self.root.mkdir(parents=True)
        self.slots = self.root / 'integrations/kde/color-schemes'
        self.data = self.home / 'data'
        self.env = dict(HOME=str(self.home), XDG_CONFIG_HOME=str(self.config),
                        XDG_DATA_HOME=str(self.data), PATH=f'{self.home}:/usr/bin:/bin')
        self.log = self.home / 'calls'
        self.globals = self.config / 'kdeglobals'
        self.settings()
        self.tool = self.home / 'plasma-apply-colorscheme'
        self.tool.write_text('''#!/bin/sh
set -eu
umask 077
printf '%s|%s\\n' "$XDG_DATA_HOME" "$1" >> "$HOME/calls"
test -s "$XDG_DATA_HOME/color-schemes/$1.colors"
case ${FIXTURE_MODE:-ok} in
    fail) printf 'fixture failure\\n' >&2; exit 23;;
    noop) exit 0;;
esac
printf '[General]\\nColorScheme=%s\\n' "$1" > "$XDG_CONFIG_HOME/kdeglobals"
''')
        self.tool.chmod(0o755)

    def settings(self, enabled=True, off=()):
        settings = self.root / 'settings.json'
        settings.write_text(json.dumps({'plugins': {'kdeTheme': enabled}, 'theme': {'hooksDisabled': off}}))
        settings.chmod(0o600)

    def apply(self, palette=PALETTE, hooks=(), reply=lambda action: action, **env):
        command = [sys.executable, '-B', str(SCRIPTS / 'kde-integration.py'), 'apply', str(self.root),
                   json.dumps(hooks), json.dumps(palette)]
        with subprocess.Popen(command, env=self.env | env, text=True, stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE) as proc:
            for line in proc.stderr:
                if line.startswith('REVENANT_KDE-'):
                    proc.stdin.write(reply(line.split('_')[1].lower()) + '\n')
                    proc.stdin.flush()
            result = proc.stdout.read()
            self.assertEqual(proc.wait(timeout=5), 0, result)
        return json.loads(result)

    def test_alternates_only_owned_slots_and_skips_unchanged_active(self):
        legacy = self.data / 'color-schemes/X11ThemeA.colors'
        legacy.parent.mkdir(parents=True)
        legacy.write_bytes(b'legacy bytes')
        a = self.apply()
        self.assertEqual(a['status'], 'selected', a)
        b = self.apply(PALETTE | {'bg': '#abcdef'})
        self.assertEqual(b['status'], 'selected', b)
        self.assertNotEqual(a['scheme'], b['scheme'])
        self.assertEqual(self.apply(PALETTE | {'bg': '#abcdef'})['status'], 'unchanged')
        self.assertEqual(self.log.read_text().splitlines(), [f'{self.slots.parent}|{r["scheme"]}' for r in (a, b)])
        self.assertIn(b'BackgroundNormal=18,52,86', (self.slots / (a['scheme'] + '.colors')).read_bytes())
        self.assertIn(b'BackgroundNormal=171,205,239', (self.slots / (b['scheme'] + '.colors')).read_bytes())
        self.assertEqual(legacy.read_bytes(), b'legacy bytes')
        self.assertEqual(list(legacy.parent.iterdir()), [legacy])

    def test_late_live_or_saved_off_does_not_dispatch(self):
        self.assertIn('withdrawn', self.apply(reply=lambda action: 'cancel')['error'])
        self.assertFalse(self.log.exists())
        self.assertEqual(list(self.slots.glob('*.colors')), [])

        def revoke(action):
            if action == 'kde-dispatch':
                self.settings(False)
            return action

        self.assertIn('not enabled', self.apply(reply=revoke)['error'])
        self.assertFalse(self.log.exists())
        self.assertFalse(self.globals.exists())

    def test_zero_exit_without_selection_and_nonzero_exit_are_visible(self):
        noop = self.apply(FIXTURE_MODE='noop')
        self.assertIn('did not select', noop['error'])
        bad = self.apply(FIXTURE_MODE='fail')
        self.assertIn('fixture failure', bad['error'])
        self.assertFalse(self.globals.exists())

    def test_missing_tool_leaves_config_and_slots_absent(self):
        self.tool.unlink()
        self.assertIn('not available', self.apply(PATH=str(self.home))['error'])
        self.assertFalse(self.slots.exists() or self.globals.exists())

    def test_two_callers_serialize_selection_and_readback(self):
        held, release = Event(), Event()

        def first_reply(action):
            if action == 'kde-dispatch':
                held.set()
                if not release.wait(2):
                    return 'cancel'
            return action

        with ThreadPoolExecutor(max_workers=2) as callers:
            first = callers.submit(self.apply, reply=first_reply)
            try:
                self.assertTrue(held.wait(2))
                fd = os.open(self.root, os.O_RDONLY | os.O_DIRECTORY)
                try:
                    with self.assertRaises(BlockingIOError):
                        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                finally:
                    os.close(fd)
                second = callers.submit(self.apply, PALETTE | {'bg': '#abcdef'})
                self.assertFalse(self.log.exists())
                self.assertFalse(second.done())
            finally:
                release.set()
            self.assertEqual(first.result()['scheme'], 'RevenantA')
            self.assertEqual(second.result()['scheme'], 'RevenantB')
        self.assertTrue(self.globals.read_text().endswith('ColorScheme=RevenantB\n'))

    def test_actual_executable_custom_hook_requires_both_disable_lists(self):
        hook = self.root / 'hooks/theme.d/kde.sh'
        hook.parent.mkdir(parents=True)
        hook.write_text('#!/bin/sh\nexit 0\n')
        hook.chmod(0o750)
        self.assertIn('custom KDE hook', self.apply(hooks=['kde'])['error'])
        self.settings(off=['kde'])
        self.assertIn('custom KDE hook', self.apply()['error'])
        self.assertFalse(self.log.exists())
        self.assertEqual(self.apply(hooks=['kde'])['status'], 'selected')

    def test_hook_appearing_after_slot_publication_prevents_dispatch(self):
        hook = self.root / 'hooks/theme.d/60-kde.sh'

        def add_hook(action):
            if action == 'kde-dispatch':
                hook.parent.mkdir(parents=True)
                hook.write_text('#!/bin/sh\nexit 0\n')
                hook.chmod(0o750)
            return action

        self.assertIn('custom KDE hook', self.apply(reply=add_hook)['error'])
        self.assertEqual(len(list(self.slots.glob('*.colors'))), 1)
        self.assertFalse(self.log.exists() or self.globals.exists())

    def test_legacy_wrappers_run_only_personal_hooks_and_preserve_slot_60(self):
        shell = self.home / ROOT.name
        scripts = shell / 'scripts/theming'
        stale = scripts / 'hooks/60-kde.sh'
        stale.parent.mkdir(parents=True)
        (shell / 'shell.qml').touch()
        for name in ('apply-theme.sh', 'apply-theme-externals.sh', 'theme-hooks.py'):
            shutil.copy2(SCRIPTS / name, scripts)
        stale.write_text('#!/bin/sh\necho stale >> "$HOME/dispatch"\n')
        stale.chmod(0o750)
        (shell / 'themes').mkdir()
        (shell / 'themes/fixture.json').write_text(json.dumps({'palette': {'fg': 'abcdef'}}))
        custom = self.root / 'hooks/theme.d/kde.sh'
        custom.parent.mkdir(parents=True)
        custom.write_text('#!/bin/sh\necho personal >> "$HOME/dispatch"\n')
        custom.chmod(0o750)
        wrappers = ([scripts / 'apply-theme.sh', 'Fixture', *(['abcdef'] * 10)],
                    [scripts / 'apply-theme-externals.sh', 'fixture'])
        for command in wrappers:
            subprocess.run(command, check=True, env=self.env, timeout=5)
        listed = subprocess.check_output([sys.executable, '-B', scripts / 'theme-hooks.py', 'list'], env=self.env)
        hooks = json.loads(listed)['hooks']
        self.assertEqual([(hook['order'], hook['builtin'], hook['path']) for hook in hooks],
                         [(60, False, str(custom))])
        self.settings(off=['kde'])
        for command in wrappers:
            subprocess.run(command, check=True, env=self.env | {'REVENANT_HOOKS_DISABLED': '[]'}, timeout=5)
        self.assertEqual((self.home / 'dispatch').read_text().splitlines(), ['personal', 'personal'])
        self.assertFalse(self.log.exists() or self.slots.exists())

    def test_folded_root_works_but_linked_slot_and_retargeted_root_refuse(self):
        real = self.home / 'folded'
        self.root.rename(real)
        self.root.symlink_to(real, target_is_directory=True)
        first = self.apply()
        self.assertEqual(first['status'], 'selected', first)
        self.assertEqual(self.log.read_text().split('|')[0], str(real / 'integrations/kde'))
        other = self.home / 'unrelated'
        other.mkdir()
        sentinel = other / 'sentinel.colors'
        sentinel.write_bytes(b'keep me')
        next_slot = 'RevenantB' if first['scheme'] == 'RevenantA' else 'RevenantA'
        linked = self.slots / (next_slot + '.colors')
        linked.symlink_to(sentinel)
        self.assertIn('error', self.apply(PALETTE | {'bg': '#abcdef'}))
        self.assertEqual(sentinel.read_bytes(), b'keep me')
        linked.unlink()

        def retarget(action):
            if action == 'kde-dispatch':
                self.root.unlink()
                self.root.symlink_to(other, target_is_directory=True)
            return action

        self.assertIn('Settings directory changed', self.apply(PALETTE | {'bg': '#abcdef'}, reply=retarget)['error'])
        self.assertEqual(list(other.iterdir()), [sentinel])
        self.assertEqual(len(self.log.read_text().splitlines()), 1)
