from concurrent.futures import ThreadPoolExecutor
import fcntl
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
from threading import Event, Thread
import time
import unittest


ROOT = Path(__file__).resolve().parents[2]
SCRIPTS = ROOT / 'scripts/theming'
PALETTE = {key: '123456' for key in 'bg fg comment selection red green yellow blue mauve cyan'.split()}


class KittyIntegrationTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name)
        self.config = self.home / 'config space'
        self.root = self.config / ROOT.name
        self.root.mkdir(parents=True)
        self.env = dict(os.environ, HOME=str(self.home), XDG_CONFIG_HOME=str(self.config),
                        REVENANT_HOOKS_DISABLED='["i3","gtk","qt","kde"]')
        for key in ('DISPLAY', 'WAYLAND_DISPLAY', 'I3SOCK', 'DBUS_SESSION_BUS_ADDRESS'):
            self.env.pop(key, None)
        bin_dir = self.home / "bin"
        bin_dir.mkdir()
        for name in ("find", "kitty", "kitten", "pkill", "killall"):
            fake = bin_dir / name
            fake.write_text('#!/bin/sh\nprintf "%s\\n" "$0" >> "$HOME/forbidden-calls"\nexit 99\n')
            fake.chmod(0o755)
        self.env["PATH"] = str(bin_dir) + os.pathsep + self.env["PATH"]
        self.settings = self.root / 'settings.json'
        self.settings.write_text('{}')
        self.settings.chmod(0o600)
        self.leaf = self.root / 'integrations/kitty/revenant.conf'

    def run_script(self, script, *args, stdin=''):
        return subprocess.run([str(SCRIPTS / script), *args], env=self.env,
                              input=stdin, text=True, capture_output=True, timeout=10)

    def worker(self, operation, *args, stdin='', harness=None):
        script = SCRIPTS / 'kitty-integration.py'
        entry = [str(script)] if harness is None else ['-c', harness, str(script)]
        command = [sys.executable, '-B', *entry, operation, str(self.root), *args]
        errors = []
        with subprocess.Popen(command, env=self.env, text=True, stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE) as proc:
            def respond():
                for line in proc.stderr:
                    if line.startswith('REVENANT_KITTY-'):
                        action = line.split('_')[1].lower() + '\n'
                        response = stdin(action) if callable(stdin) else action if stdin == 'allow' else stdin
                        proc.stdin.write(response)
                        proc.stdin.flush()
                    else:
                        errors.append(line)
            reader = Thread(target=respond)
            reader.start()
            try:
                proc.wait(timeout=10)
                result = proc.stdout.read()
            finally:
                if proc.poll() is None:
                    proc.kill()
                reader.join(timeout=2)
            self.assertTrue(result, f'No worker result: {errors}')
            return json.loads(result)

    def approve(self):
        prepared = self.worker('enable', '[]')
        self.assertEqual(prepared['status'], 'prepared', prepared)
        self.assertFalse(self.leaf.parent.exists())
        self.settings.write_text(json.dumps({'plugins': {'kittyTheme': prepared['policy']}}))
        return prepared['policy']['approval']['id']

    def publish(self, grant, palette=PALETTE, stdin='allow'):
        return self.worker('publish', '[]', grant, json.dumps(palette), stdin=stdin)

    def test_first_enable_preserves_a_concurrent_initial_settings_save(self):
        self.settings.unlink()
        prepared = self.worker('enable', '[]')
        self.assertEqual(prepared['status'], 'prepared', prepared)
        writer = (ROOT / 'services/Settings.qml').read_text().split(
            'property Process writer: Process {', 1)[1].split('`', 2)[1].replace(r'\\', '\\')
        edit = {'token': prepared['token'], 'hooks': []}
        payload = {'plugins': {'i3Settings': {}, 'kittyTheme': prepared['policy']}}
        competing = self.root / 'ordinary-settings-save'
        contents = b'{"launcher":{"resultsLayout":"list"}}\n'
        competing.write_bytes(contents)
        inode = competing.stat().st_ino
        # Let an independent, ordinary save publish at the final filesystem
        # call; stopping at the permission prompt only tests the earlier check.
        harness = """
import os, sys
from pathlib import Path
from unittest.mock import patch

writer, competing = sys.argv[1:3]
sys.argv = sys.argv[3:]
replace = os.replace

def during_save(publish):
    def save(src, dst, **kwargs):
        if Path(dst).name == 'settings.json':
            replace(competing, sys.argv[1])
        return publish(src, dst, **kwargs)
    return save

with patch('os.replace', during_save(replace)), patch('os.link', during_save(os.link)):
    exec(compile(writer, 'Settings.qml writer', 'exec'))
"""
        result = subprocess.run(
            [sys.executable, '-B', '-c', harness, writer, str(competing), 'settings-writer',
             str(self.settings), json.dumps([False, '', edit, None, False, False]), str(SCRIPTS / 'kitty-integration.py')],
            env=self.env, input=json.dumps(payload) + '\nsave\n', capture_output=True, text=True, timeout=10)
        self.assertEqual(self.settings.read_bytes(), contents, result.stderr)
        self.assertEqual(self.settings.stat().st_ino, inode)
        self.assertNotEqual(result.returncode, 0, result.stderr)
        self.assertIn('Settings appeared', result.stderr)
        self.assertIn('REVENANT_KITTY_ENABLE_READY', result.stderr)
        self.assertEqual(list(self.root.iterdir()), [self.settings])

    def test_owned_publication_requires_live_and_persisted_consent(self):
        grant = self.approve()
        self.assertEqual(self.publish(grant, stdin='cancel\n')['status'], 'blocked')
        self.assertFalse(self.leaf.exists())
        self.assertEqual(self.publish(grant)['status'], 'created')
        self.assertIn('background #123456\n', self.leaf.read_text())
        before = self.leaf.stat()
        self.assertEqual(self.publish(grant)['status'], 'unchanged')
        self.assertEqual(before.st_mtime_ns, self.leaf.stat().st_mtime_ns)
        self.settings.write_text('{}')
        self.assertEqual(self.publish(grant)['status'], 'blocked')
        self.assertEqual(before.st_ino, self.leaf.stat().st_ino)

    def test_malformed_or_duplicate_settings_cannot_authorize_publication(self):
        grant = self.approve()
        valid = self.settings.read_text()
        for data in (b'{', valid.encode() + b'\xff', ('{"plugins":{},' + valid[1:]).encode()):
            with self.subTest(data=data):
                self.settings.write_bytes(data)
                self.assertEqual(self.worker('enable', '[]')['status'], 'blocked')
                self.assertEqual(self.publish(grant)['status'], 'blocked')
                self.assertEqual(self.settings.read_bytes(), data)
                self.assertFalse(self.leaf.exists())

    def test_folded_root_permission_does_not_follow_a_retarget(self):
        folded = self.home / 'stow/.config' / self.root.name
        folded.parent.mkdir(parents=True)
        self.root.rename(folded)
        self.root.symlink_to(folded)
        grant = self.approve()
        self.assertEqual(self.publish(grant)['status'], 'created')
        target = folded / 'integrations/kitty/revenant.conf'
        expected = target.read_bytes()
        self.assertEqual(self.leaf.stat().st_ino, target.stat().st_ino)
        another = self.home / 'other/.config' / self.root.name
        another.mkdir(parents=True)
        (another / 'settings.json').write_bytes(self.settings.read_bytes())
        (another / 'settings.json').chmod(0o600)
        self.root.unlink()
        self.root.symlink_to(another)
        self.assertEqual(self.publish(grant)['status'], 'blocked')
        self.assertFalse(self.leaf.exists())
        self.assertEqual(target.read_bytes(), expected)

    def test_competing_hook_appearing_at_publish_prompt_blocks_the_held_update(self):
        grant = self.approve()
        self.assertEqual(self.publish(grant)['status'], 'created')
        inode, before = self.leaf.stat().st_ino, self.leaf.read_bytes()
        hook = self.root / 'hooks/theme.d/30-kitty.sh'
        hook.parent.mkdir(parents=True)

        def add_hook(action):
            if action == 'kitty-publish\n':
                hook.write_text('#!/bin/sh\nexit 0\n')
                hook.chmod(0o700)
            return action

        result = self.publish(grant, dict(PALETTE, bg='2468ac'), stdin=add_hook)
        self.assertEqual(result['status'], 'blocked', result)
        self.assertIn('custom Kitty hook', result['reason'])
        self.assertEqual((self.leaf.stat().st_ino, self.leaf.read_bytes()), (inode, before))
        self.assertEqual(hook.read_text(), '#!/bin/sh\nexit 0\n')

    def test_unexpected_output_is_not_adopted_even_with_a_saved_grant(self):
        grant = self.approve()
        self.leaf.parent.mkdir(parents=True, mode=0o700)
        self.leaf.parent.parent.chmod(0o700)
        target = self.home / 'foreign.txt'
        target.write_text('foreign')
        for kind in ('symlink', 'dangling', 'hardlink', 'forged marker'):
            with self.subTest(kind=kind):
                if kind == 'symlink':
                    self.leaf.symlink_to(target)
                elif kind == 'dangling':
                    self.leaf.symlink_to(target.with_name('missing'))
                elif kind == 'hardlink':
                    os.link(target, self.leaf)
                else:
                    self.leaf.write_text('# Managed by Revenant. Do not edit.\n')
                    self.leaf.chmod(0o600)
                inode = self.leaf.lstat().st_ino
                before = self.leaf.read_bytes() if kind in ('hardlink', 'forged marker') else os.readlink(self.leaf)
                self.assertEqual(self.worker('enable', '[]')['status'], 'blocked')
                self.assertEqual(self.publish(grant)['status'], 'blocked')
                after = self.leaf.read_bytes() if kind in ('hardlink', 'forged marker') else os.readlink(self.leaf)
                self.assertEqual(after, before)
                self.assertEqual(self.leaf.lstat().st_ino, inode)
                self.assertEqual(target.read_text(), 'foreign')
                self.leaf.unlink()

    def test_rollback_keeps_old_inode_and_new_candidate(self):
        grant = self.approve()
        self.assertEqual(self.publish(grant)['status'], 'created')
        inode, before = self.leaf.stat().st_ino, self.leaf.read_bytes()
        ready = 0

        def revoke(action):
            nonlocal ready
            if action == 'kitty-publish\n':
                ready += 1
            return 'cancel\n' if ready == 2 else action

        palette = dict(PALETTE, bg='13579b')
        failed = self.publish(grant, palette, stdin=revoke)
        self.assertEqual(failed['status'], 'blocked', failed)
        self.assertIn('Prior path restored', failed['reason'])
        self.assertEqual(self.leaf.stat().st_ino, inode)
        self.assertEqual(self.leaf.read_bytes(), before)
        self.assertIn('background #13579b', Path(failed['recovery']).read_text())
        with self.leaf.open('r+b') as old_fd:
            updated = self.publish(grant, palette)
            self.assertEqual(updated['status'], 'updated', updated)
            retained = Path(updated['recovery'])
            self.assertEqual(retained.read_bytes(), before)
            old_fd.seek(0)
            old_fd.write(b'# late edit')
            old_fd.flush()
            self.assertTrue(retained.read_bytes().startswith(b'# late edit'))
            self.assertEqual(retained.stat().st_ino, inode)
        self.assertIn('background #13579b', self.leaf.read_text())
        self.leaf.rename(self.leaf.with_name('moved.conf'))
        self.assertEqual(self.publish(grant)['status'], 'blocked')
        self.assertFalse(self.leaf.exists())

    def test_update_restores_an_unexpected_symlink_displaced_at_exchange(self):
        grant = self.approve()
        self.assertEqual(self.publish(grant)['status'], 'created')
        outside = self.home / 'outside'
        outside.write_text('outside sentinel')
        injected = '''
import json, os, runpy, sys
from pathlib import Path
worker = runpy.run_path(sys.argv[1])
rename = worker['fs']['rename']
def collide(old, new, parent, flags):
    if new == worker['LEAF'] and flags == 2:
        worker['fs']['rename'] = rename
        os.rename(new, 'late-prior.conf', src_dir_fd=parent, dst_dir_fd=parent)
        os.symlink(Path.home() / 'outside', new, dir_fd=parent)
    rename(old, new, parent, flags)
worker['fs']['rename'] = collide
print(json.dumps(worker['main'](sys.argv[2:])))
'''
        result = self.worker('publish', '[]', grant, json.dumps(dict(PALETTE, bg='8f1a2e')),
                             stdin='allow', harness=injected)
        self.assertEqual(result['status'], 'blocked')
        self.assertEqual(outside.read_text(), 'outside sentinel')
        self.assertEqual(self.leaf.readlink(), outside, result)
        self.assertIn('Prior path restored', result['reason'])
        self.assertIn('background #8f1a2e', Path(result['recovery']).read_text())
        self.assertIn('background #123456', self.leaf.with_name('late-prior.conf').read_text())

    def test_directory_sync_failure_restores_the_published_inode(self):
        grant = self.approve()
        self.assertEqual(self.publish(grant)['status'], 'created')
        inode, before = self.leaf.stat().st_ino, self.leaf.read_bytes()
        injected = '''
import json, os, runpy, stat, sys
worker = runpy.run_path(sys.argv[1])
fsync = os.fsync
def fail_directory_sync(fd):
    if stat.S_ISDIR(os.fstat(fd).st_mode):
        os.fsync = fsync
        raise OSError('fixture directory sync failure')
    fsync(fd)
os.fsync = fail_directory_sync
print(json.dumps(worker['main'](sys.argv[2:])))
'''
        result = self.worker('publish', '[]', grant, json.dumps(dict(PALETTE, bg='913b27')),
                             stdin='allow', harness=injected)
        self.assertEqual(result['status'], 'blocked', result)
        self.assertIn('Prior path restored', result['reason'])
        self.assertEqual((self.leaf.stat().st_ino, self.leaf.read_bytes()), (inode, before))
        self.assertIn('background #913b27', Path(result['recovery']).read_text())
        self.assertEqual(self.publish(grant)['status'], 'unchanged')

    def test_custom_hook_retains_order_and_serializes_with_worker(self):
        grant = self.approve()
        folder = self.root / 'hooks/theme.d'
        folder.mkdir(parents=True)
        kitty = folder / 'kitty.sh'
        kitty.write_text('''#!/bin/sh
printf '%s|%s|%s|%s\\n' "$1" "$2" "$THEME_FG" "$REVENANT_CONFIG" >> "$HOME/hook-log"
while [ ! -f "$HOME/release" ]; do sleep 0.025; done
''')
        kitty.chmod(0o700)
        rofi = folder / 'rofi.sh'
        rofi.write_text('#!/bin/sh\nprintf "rofi\\n" >> "$HOME/hook-log"\n')
        rofi.chmod(0o700)
        listed = json.loads(self.run_script('theme-hooks.py', 'list').stdout)['hooks']
        self.assertEqual([(h['id'], h['order']) for h in listed if not h['builtin']], [('rofi', 20), ('kitty', 30)])
        self.assertIn('custom Kitty hook', self.publish(grant)['reason'])
        args = ['Fixture'] + list(PALETTE.values())
        log = self.home / 'hook-log'
        with subprocess.Popen([str(SCRIPTS / 'apply-theme.sh'), *args], env=self.env) as runner:
            try:
                for _ in range(100):
                    if log.exists() and 'Fixture' in log.read_text():
                        break
                    time.sleep(.02)
                self.assertEqual(log.read_text().splitlines(), ['rofi', f'Fixture|123456|123456|{self.root}'])
                data = json.loads(self.settings.read_text())
                data['theme'] = {'hooksDisabled': ['kitty', 'rofi']}
                self.settings.write_text(json.dumps(data))
                cmd = [sys.executable, '-B', str(SCRIPTS / 'kitty-integration.py'), 'publish', str(self.root),
                       '["kitty"]', grant, json.dumps(PALETTE)]
                with subprocess.Popen(cmd, env=self.env, stdin=subprocess.DEVNULL,
                                      stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True) as worker:
                    with self.assertRaises(subprocess.TimeoutExpired):
                        worker.communicate(timeout=.15)
                    self.assertFalse(self.leaf.exists())
                    (self.home / 'release').touch()
                    reply, stderr = worker.communicate(timeout=4)
                    self.assertIn('permission was withdrawn', json.loads(reply)['reason'], stderr)
            finally:
                (self.home / 'release').touch()
                self.assertEqual(runner.wait(timeout=4), 0)
        self.env['REVENANT_HOOKS_DISABLED'] = '["i3","gtk","qt","kde","rofi","kitty"]'
        self.assertEqual(self.run_script('apply-theme-externals.sh', 'nord').returncode, 0)
        self.assertEqual(log.read_text().splitlines(), ['rofi', f'Fixture|123456|123456|{self.root}'])

    def test_delayed_custom_hook_honors_saved_disable_on_both_entry_points(self):
        folder = self.root / 'hooks/theme.d'
        folder.mkdir(parents=True)
        for name, marker in (('05-early', 'early'), ('kitty', 'kitty-ran'), ('95-late', 'late')):
            script = folder / name
            script.write_text(f'#!/bin/sh\ntouch "$HOME/{marker}"\n')
            script.chmod(0o700)
        alias = self.home / 'root-alias'
        alias.symlink_to(self.root, target_is_directory=True)
        for entry, args in (('apply-theme.sh', ['Fixture', *PALETTE.values()]),
                            ('apply-theme-externals.sh', ['nord'])):
            with self.subTest(entry=entry):
                early, kitty, late = (self.home / name for name in ('early', 'kitty-ran', 'late'))
                for marker in (early, kitty, late):
                    marker.unlink(missing_ok=True)
                self.settings.write_text('{}')
                fd = os.open(alias, os.O_RDONLY | os.O_DIRECTORY)
                try:
                    fcntl.flock(fd, fcntl.LOCK_EX)
                    with subprocess.Popen([str(SCRIPTS / entry), *args], env=self.env) as runner:
                        try:
                            deadline = time.monotonic() + 4
                            while not early.exists() and runner.poll() is None and time.monotonic() < deadline:
                                time.sleep(.02)
                            self.assertTrue(early.exists(), 'the runner did not reach its initial enabled list')
                            self.assertIsNone(runner.poll())
                            self.assertFalse(kitty.exists())
                            new = self.settings.with_suffix('.new')
                            new.write_text('{"theme":{"hooksDisabled":["kitty"]}}')
                            new.replace(self.settings)
                        finally:
                            fcntl.flock(fd, fcntl.LOCK_UN)
                        self.assertEqual(runner.wait(timeout=4), 0)
                finally:
                    os.close(fd)
                self.assertTrue(late.exists(), 'unrelated hooks must continue')
                self.assertFalse(kitty.exists(), 'the stale enabled snapshot dispatched a disabled Kitty hook')

    def test_conflicting_publishers_report_in_lock_order(self):
        grant = self.approve()
        self.assertEqual(self.publish(grant)['status'], 'created')
        blocked, release = Event(), Event()

        def delay(action):
            if action == 'kitty-publish\n' and not blocked.is_set():
                blocked.set()
                if not release.wait(timeout=2):
                    return 'cancel\n'
            return action

        with ThreadPoolExecutor(max_workers=2) as workers:
            first = workers.submit(self.publish, grant, dict(PALETTE, bg='2468ac'), delay)
            try:
                self.assertTrue(blocked.wait(timeout=2))
                second = workers.submit(self.publish, grant, dict(PALETTE, bg='ab1357'))
                time.sleep(.15)
                self.assertFalse(second.done())
                self.assertIn('background #123456', self.leaf.read_text())
            finally:
                release.set()
            early, late = first.result(), second.result()
        self.assertEqual((early['status'], late['status']), ('updated', 'updated'))
        self.assertIn('background #123456', Path(early['recovery']).read_text())
        self.assertIn('background #2468ac', Path(late['recovery']).read_text())
        self.assertIn('background #ab1357', self.leaf.read_text())

    def test_retired_cli_and_both_runner_entries_leave_foreign_files_intact(self):
        kitty = self.config / 'kitty'
        kitty.mkdir()
        main, old = kitty / 'kitty.conf', kitty / 'current-theme.conf'
        main.write_text('# kitty sentinel\n')
        old.write_text('# previous colours\n')
        rofi = self.config / 'rofi'
        rofi.mkdir()
        target = rofi / 'target'
        target.write_text("/* generated by the shell's theme switch */\n")
        colors = rofi / 'colors.rasi'
        colors.symlink_to(target)
        args = ['Fixture'] + list(PALETTE.values())
        reply = self.run_script('kitty-theme.sh', *args)
        self.assertNotEqual(reply.returncode, 0, reply)
        self.assertEqual(self.run_script('apply-theme.sh', *args).returncode, 0)
        self.assertEqual(self.run_script('apply-theme-externals.sh', 'nord').returncode, 0)
        self.assertEqual(main.read_text(), '# kitty sentinel\n')
        self.assertEqual(old.read_text(), '# previous colours\n')
        self.assertEqual(colors.readlink(), target)
        self.assertEqual(target.read_text(), "/* generated by the shell's theme switch */\n")
        self.assertFalse((self.home / "forbidden-calls").exists())
        listed = self.run_script('theme-hooks.py', 'list')
        self.assertFalse({'kitty', 'rofi'} & {h['id'] for h in json.loads(listed.stdout)['hooks']})
