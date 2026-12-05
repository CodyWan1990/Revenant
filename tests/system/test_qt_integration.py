"""Exercise the real Qt worker and hook runner in a private config tree."""
import json
import os
from pathlib import Path
import select
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
THEMING = ROOT / 'scripts/theming'
WORKER = THEMING / 'qt-integration.py'
PALETTE = dict(bg='#263746', fg='#eeeeee', comment='#888888', selection='#555555',
               blue='#3377aa', mauve='#885599')
CHANGED = PALETTE | {'bg': '#217859'}


class QtIntegrationTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.config = self.home / 'config'
        self.root = self.config / ROOT.name
        self.root.mkdir(parents=True)
        self.settings = self.root / 'settings.json'
        self.output = self.root / 'integrations/qt/palette.conf'
        self.env = dict(PATH=os.defpath, HOME=temp.name, XDG_CONFIG_HOME=str(self.config))
        self.policy(True)
        self.providers = [self.config / app for app in ('qt5ct', 'qt6ct')]
        for folder in self.providers:
            folder.mkdir()
            (folder / f'{folder.name}.conf').write_text(
                f'[Appearance]\nstyle=Fusion\ncustom_palette=true\ncolor_scheme_path={self.output}\n')

    def policy(self, enabled, off=('kde',)):
        self.settings.write_text(json.dumps({'theme': {'hooksDisabled': list(off)},
                                             'plugins': {'qtTheme': enabled}}))
        self.settings.chmod(0o600)

    def argv(self, palette, off=('kde',), retry=None):
        args = [sys.executable, '-B', str(WORKER), 'publish' if retry is None else 'retry',
                str(self.root), json.dumps(off), json.dumps(palette)]
        return args if retry is None else args + [json.dumps(retry)]

    def publish(self, palette, at_refresh=None, at_write=None, off=('kde',), retry=None):
        with subprocess.Popen(self.argv(palette, off, retry), env=self.env, stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True) as process:
            for line in process.stderr:
                if line == 'REVENANT_QT-WRITE_READY\n':
                    process.stdin.write((at_write() if at_write else 'qt-write') + '\n')
                    process.stdin.flush()
                elif line == 'REVENANT_QT-REFRESH_READY\n':
                    process.stdin.write((at_refresh() if at_refresh else 'qt-refresh') + '\n')
                    process.stdin.flush()
            out, _ = process.communicate(timeout=8)
            self.assertEqual(process.returncode, 0)
            return json.loads(out)

    def provider_state(self):
        result = []
        for folder in self.providers:
            info = folder.stat()
            conf = folder / f'{folder.name}.conf'
            info_file = conf.stat()
            result.append(((info.st_ino, sorted(os.listdir(folder))),
                           (conf.read_bytes(), info_file.st_ino, info_file.st_mode,
                            info_file.st_mtime_ns, info_file.st_ctime_ns), info.st_mtime_ns))
        return result

    def test_switch_publishes_with_only_the_compatible_provider(self):
        bad, good = self.providers
        alias = good / 'managed.conf'
        alias.symlink_to(self.output)
        good_config = good / 'qt6ct.conf'
        good_config.write_text(good_config.read_text().replace(str(self.output), str(alias)))
        bad.joinpath('qt5ct.conf').write_text('[Appearance]\nstyle=Fusion\nstyle=Breeze\n')
        before = self.provider_state()
        self.assertEqual(self.publish(PALETTE), dict(status='requested', directories=[str(good)]))
        after = self.provider_state()
        self.assertEqual(before[0], after[0])
        self.assertEqual(before[1][:2], after[1][:2])
        self.assertNotEqual(before[1][2], after[1][2])
        self.assertIn('#263746', self.output.read_text())

        elsewhere = self.home / 'other.conf'
        elsewhere.write_text('unrelated\n')
        alias.unlink()
        alias.symlink_to(elsewhere)
        before = self.provider_state()
        result = self.publish(CHANGED)
        self.assertEqual((result['status'], result['directories']), ('published', []))
        self.assertEqual(self.provider_state(), before)
        self.assertEqual(elsewhere.read_text(), 'unrelated\n')
        self.assertIn('#217859', self.output.read_text())

    def test_success_retains_displaced_inode_across_later_writes(self):
        self.assertEqual(self.publish(PALETTE)['status'], 'requested')
        original = self.output.read_bytes()
        with self.output.open('ab') as editor:
            before = os.fstat(editor.fileno())
            answer = self.publish(CHANGED)
            self.assertEqual(answer['status'], 'requested')
            self.assertIn('recovery', answer, answer)
            (recovery,) = map(Path, answer['recovery'])
            self.assertEqual((recovery.stat().st_dev, recovery.stat().st_ino), (before.st_dev, before.st_ino))
            editor.write(b'; later edit\n')
            editor.flush()
            os.fsync(editor.fileno())
        self.assertEqual(self.publish(PALETTE)['status'], 'requested')
        self.assertEqual(recovery.read_bytes(), original + b'; later edit\n')
        self.assertEqual(self.output.read_bytes(), original)

    def test_partial_retry_only_notifies_missed_verified_provider_without_writing(self):
        before = self.provider_state()
        replies = iter(('qt-refresh', 'cancel'))
        partial = self.publish(PALETTE, lambda: next(replies))
        self.assertEqual(partial['status'], 'partial')
        self.assertEqual(partial['directories'], [str(self.providers[0])])
        self.assertIn('retry', partial, partial)
        after = self.provider_state()
        self.assertNotEqual(before[0][2], after[0][2])
        self.assertEqual(before[1], after[1])
        output = (self.output.read_bytes(), self.output.stat())
        self.assertEqual(self.publish(PALETTE), dict(status='unchanged'))
        self.assertEqual(self.provider_state(), after)

        self.policy(True, off=('other',))
        self.assertIn('error', self.publish(PALETTE, retry=partial['retry'], off=('other',)))
        self.assertEqual(self.provider_state(), after)
        self.policy(True)
        result = self.publish(PALETTE, retry=partial['retry'], at_write=lambda: self.fail('retry attempted a write'))
        self.assertEqual(result, dict(status='requested', directories=[str(self.providers[1])]))
        final = self.provider_state()
        self.assertEqual(final[0], after[0])
        self.assertEqual(final[1][:2], after[1][:2])
        self.assertNotEqual(final[1][2], after[1][2])
        self.assertEqual((self.output.read_bytes(), self.output.stat()), output)

        self.assertEqual(self.publish(CHANGED)['status'], 'requested')
        final = self.provider_state()
        self.assertIn('error', self.publish(PALETTE, retry=partial['retry']))
        self.assertEqual(self.provider_state(), final)

    def test_retry_skips_replaced_provider_even_with_identical_config(self):
        replies = iter(('qt-refresh', 'cancel'))
        partial = self.publish(PALETTE, lambda: next(replies))
        old = self.providers[1] / 'qt6ct.conf'
        new = old.with_suffix('.new')
        new.write_bytes(old.read_bytes())
        new.replace(old)
        before = self.provider_state()
        result = self.publish(PALETTE, retry=partial['retry'], at_refresh=lambda: self.fail('retried replacement'))
        self.assertIn('retry expired', result['reason'], result)
        self.assertNotIn('retry', result)
        self.assertEqual(result['directories'], [])
        self.assertEqual(self.provider_state(), before)

    def test_only_valid_saved_consent_publishes(self):
        initial = self.provider_state()
        for invalid in (False, 'true', 1, None, {'enabled': True}, {'enabled': True, 'token': 'x' * 64},
                        {'enabled': True, 'token': 'a' * 64, 'extra': True}):
            with self.subTest(invalid=invalid):
                self.policy(invalid)
                self.assertIn('error', self.publish(PALETTE))
                self.assertFalse(self.output.parent.exists())
        self.assertEqual(self.provider_state(), initial)
        self.policy({'enabled': True, 'token': 'a' * 64})
        saved = self.settings.read_bytes()
        result = self.publish(PALETTE)
        self.assertEqual(result, dict(status='requested', directories=list(map(str, self.providers))))
        self.assertEqual(self.settings.read_bytes(), saved)
        changed = self.provider_state()
        for old, new in zip(initial, changed):
            self.assertEqual(old[:2], new[:2])
            self.assertNotEqual(old[2], new[2])
        output_state = self.output.stat()
        self.assertEqual(self.publish(PALETTE), dict(status='unchanged'))
        self.assertEqual(self.output.stat(), output_state)
        self.assertEqual(self.provider_state(), changed)

    def test_saved_opt_out_while_write_is_held_leaves_prior_palette(self):
        self.assertEqual(self.publish(PALETTE)['status'], 'requested')
        initial = self.provider_state()
        output = (self.output.read_bytes(), self.output.stat())

        def revoke():
            self.policy(False)
            return 'qt-write'  # Stale live yes must not override disk.

        answer = self.publish(CHANGED, at_write=revoke)
        self.assertIn('consent changed', answer.get('error', ''))
        self.assertEqual((self.output.read_bytes(), self.output.stat()), output)
        self.assertEqual(list(self.output.parent.iterdir()), [self.output])
        self.assertEqual(self.provider_state(), initial)

    def test_opt_out_between_providers_reports_only_first_notification(self):
        for on_disk, palette in ((False, PALETTE), (True, CHANGED)):
            with self.subTest(on_disk=on_disk):
                self.policy(True)
                saved = self.settings.read_bytes()
                initial = self.provider_state()
                replies = iter(('qt-refresh', 'cancel'))

                def permit():
                    answer = next(replies)
                    if answer == 'cancel' and on_disk:
                        self.policy(False)
                        return 'qt-refresh'
                    return answer

                answer = self.publish(palette, permit)
                self.assertEqual(answer.get('status'), 'partial', answer)
                self.assertEqual(answer['directories'], [str(self.providers[0])])
                final = self.provider_state()
                self.assertEqual(initial[0][:2], final[0][:2])
                self.assertNotEqual(initial[0][2], final[0][2])
                self.assertEqual(initial[1], final[1])
                self.assertEqual(self.settings.read_bytes() == saved, not on_disk)
                self.assertIn(palette['bg'], self.output.read_text())
                self.policy(True)
                self.assertEqual(self.publish(palette), dict(status='unchanged'))
                self.assertEqual(self.provider_state(), final)

    def test_separate_callers_serialize_changed_palettes(self):
        options = dict(stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=self.env)

        def reply(proc, marker, answer):
            self.assertTrue(select.select([proc.stderr], [], [], 4)[0], marker)
            self.assertEqual(proc.stderr.readline().strip(), marker)
            proc.stdin.write(answer + '\n')
            proc.stdin.flush()

        with subprocess.Popen(self.argv(PALETTE), **options) as first:
            reply(first, 'REVENANT_QT-WRITE_READY', 'qt-write')
            self.assertTrue(select.select([first.stderr], [], [], 4)[0])
            self.assertEqual(first.stderr.readline().strip(), 'REVENANT_QT-REFRESH_READY')
            with subprocess.Popen(self.argv(CHANGED), **options) as second:
                self.assertFalse(select.select([second.stderr], [], [], 0.15)[0])
                self.assertIn('#263746', self.output.read_text())
                first.stdin.write('qt-refresh\n')
                first.stdin.flush()
                reply(first, 'REVENANT_QT-REFRESH_READY', 'qt-refresh')
                out, _ = first.communicate(timeout=4)
                self.assertEqual(json.loads(out)['status'], 'requested')
                reply(second, 'REVENANT_QT-WRITE_READY', 'qt-write')
                reply(second, 'REVENANT_QT-REFRESH_READY', 'qt-refresh')
                reply(second, 'REVENANT_QT-REFRESH_READY', 'qt-refresh')
                out, _ = second.communicate(timeout=4)
                self.assertEqual(json.loads(out)['status'], 'requested')
        self.assertIn('#217859', self.output.read_text())

    def add_custom_qt_hook(self):
        hooks = self.root / 'hooks/theme.d'
        hooks.mkdir(parents=True)
        script = hooks / 'qt.sh'
        script.write_text('#!/bin/sh\nexit 0\n')
        script.chmod(0o755)

    def test_custom_hook_added_while_waiting_to_replace_palette(self):
        self.assertEqual(self.publish(PALETTE)['status'], 'requested')
        before = self.provider_state()
        output = (self.output.read_bytes(), self.output.stat())
        saved = self.settings.read_bytes()

        def permit():
            self.add_custom_qt_hook()
            return 'qt-write'

        answer = self.publish(CHANGED, at_write=permit)
        self.assertEqual(self.output.read_bytes(), output[0], answer)
        self.assertEqual(self.output.stat(), output[1])
        self.assertEqual(list(self.output.parent.iterdir()), [self.output])
        self.assertEqual(self.provider_state(), before)
        self.assertEqual(self.settings.read_bytes(), saved)
        self.assertIn('custom Qt hook', answer.get('error', ''), answer)

    def test_custom_hook_added_while_waiting_to_notify_second_provider(self):
        before = self.provider_state()
        saved = self.settings.read_bytes()
        replies = iter((False, True))

        def permit():
            if next(replies):
                self.add_custom_qt_hook()
            return 'qt-refresh'

        answer = self.publish(PALETTE, at_refresh=permit)
        final = self.provider_state()
        self.assertEqual(final[1], before[1], answer)
        self.assertEqual(final[0][:2], before[0][:2])
        self.assertNotEqual(final[0][2], before[0][2])
        self.assertIn(PALETTE['bg'], self.output.read_text())
        self.assertEqual(self.settings.read_bytes(), saved)
        self.assertEqual(answer.get('status'), 'partial', answer)
        self.assertEqual(answer['directories'], [str(self.providers[0])])
        self.assertIn('custom Qt hook', answer['reason'])
        self.assertEqual(set(answer['retry']['providers']), {'qt6ct'})

    def test_custom_hook_conflict_requires_live_and_saved_disable(self):
        self.add_custom_qt_hook()
        out = subprocess.check_output([sys.executable, '-B', THEMING / 'theme-hooks.py', 'list'], env=self.env)
        entries = {entry['id']: entry for entry in json.loads(out)['hooks']}
        self.assertEqual(entries['qt']['order'], 50)
        self.assertFalse(entries['qt']['builtin'])
        off = ('qt', 'kde')
        self.assertIn('custom Qt hook', self.publish(PALETTE, off=off)['error'])
        self.policy(True, off=off)
        self.assertIn('custom Qt hook', self.publish(PALETTE)['error'])
        self.assertFalse(self.output.exists())
        self.assertEqual(self.publish(PALETTE, off=off)['status'], 'requested')
