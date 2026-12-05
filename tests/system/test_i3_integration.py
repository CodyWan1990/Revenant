from contextlib import contextmanager
from concurrent.futures import ThreadPoolExecutor
import fcntl
import json
import os
from pathlib import Path
import runpy
import select
import shutil
import socket
import subprocess
import sys
import tempfile
from threading import Event
import time
import unittest
from unittest.mock import patch


SHELL = Path(__file__).resolve().parents[2]
WORKER = SHELL / 'scripts/i3/integration.py'
PALETTE = {'bg': '#142536', 'fg': '#eeeeee', 'selection': '#345678',
           'blue': '#4477ee', 'red': '#b91111'}


@unittest.skipUnless(shutil.which('i3') and shutil.which('bwrap'), 'needs offline i3 and bubblewrap')
class Integration(unittest.TestCase):
    def setUp(self):
        probe = subprocess.run(['bwrap', '--unshare-all', '--ro-bind', '/', '/', '--', 'true'],
                               capture_output=True)
        if probe.returncode:
            self.skipTest(probe.stderr.decode())
        tmp = tempfile.TemporaryDirectory(prefix='i3 integration ')
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.xdg = self.home / 'xdg config'
        self.root = self.xdg / SHELL.name
        self.root.mkdir(mode=0o700, parents=True)
        self.main = self.xdg / 'i3' / 'config'
        self.main.parent.mkdir()
        self.main.write_text('font pango:monospace 8\nset $mod Mod4\n')
        self.owned = self.root / 'integrations' / 'i3'
        self.env = dict(os.environ, HOME=str(self.home), XDG_CONFIG_HOME=str(self.xdg))
        for key in ('DISPLAY', 'I3SOCK', 'XDG_RUNTIME_DIR', 'XAUTHORITY'):
            self.env.pop(key, None)

    def call(self, action, *, main='', pin='', palette=PALETTE, token='', fails=False, reload_id='', permit=''):
        argv = ['python3', '-B', str(WORKER), action, str(self.root), main, pin, json.dumps(palette), token]
        if reload_id:
            argv.append(reload_id)
        result = subprocess.run(argv, env=self.env, input=permit, capture_output=True, text=True, timeout=20)
        self.assertTrue(result.stdout, result.stderr)
        message = json.loads(result.stdout)
        self.assertEqual(result.returncode, int(fails), message)
        return message

    def draft(self, pin=''):
        plan = self.call('plan', pin=pin)
        self.assertFalse((self.root / 'integrations').exists())
        self.assertEqual(plan['action'], 'create')
        result = self.call('create', pin=pin, token=plan['token'])
        self.assertEqual(result['status'], 'draft')
        return plan['include']

    def adopt(self, line):
        with self.main.open('a') as stream:
            stream.write(line + '\n')

    def approve(self, plan):
        approval = plan['approval']
        record = {'plugins': {'i3Settings': {'integration': {'publish': True, 'approval': approval}}},
                  'theme': {'hooksDisabled': ['i3']}}
        settings = self.root / 'settings.json'
        settings.write_text(json.dumps(record))
        settings.chmod(0o600)
        return record

    def test_retired_builtin_and_custom_hook_conflict(self):
        self.adopt(self.draft())
        main = str(self.main)
        plan = self.call('plan', main=main)
        record = self.approve(plan)
        record['theme']['hooksDisabled'] = ['gtk', 'qt', 'kde']
        (self.root / 'settings.json').write_text(json.dumps(record))
        runner = SHELL / 'scripts/theming/theme-hooks.py'

        def hooks(*argv):
            return subprocess.check_output([sys.executable, '-B', str(runner), *argv], env=self.env, text=True)

        self.assertNotIn('i3', [hook['id'] for hook in json.loads(hooks('list'))['hooks']])
        custom = self.root / 'hooks/theme.d/i3.sh'
        custom.parent.mkdir(parents=True)
        custom.write_text('#!/bin/sh\nprintf custom > "$HOME/i3-hook-ran"\n'
                          'while [ -e "$HOME/hold-i3-hook" ]; do sleep 0.02; done\n')
        custom.chmod(0o700)
        unrelated = custom.with_name('20-unrelated.sh')
        unrelated.write_text('#!/bin/sh\nprintf other > "$HOME/other-hook-ran"\n')
        unrelated.chmod(0o700)
        found = [hook for hook in json.loads(hooks('list'))['hooks'] if hook['id'] == 'i3']
        self.assertEqual([(hook['builtin'], hook['order'], hook['enabled']) for hook in found], [(False, 10, True)])
        colors = self.owned / 'colors.config'
        before = colors.read_bytes()
        grant = plan['approval']['id']
        failure = self.call('auto-publish', main=main, token=grant, fails=True)
        self.assertIn('custom i3 theme hook', failure['error'])
        self.assertEqual(colors.read_bytes(), before)
        hooks('run', 'test', *(['123456'] * 10))
        self.assertEqual((self.home / 'i3-hook-ran').read_text(), 'custom')
        self.assertEqual((self.home / 'other-hook-ran').read_text(), 'other')
        self.assertTrue(custom.is_file())
        marker = self.home / 'i3-hook-ran'
        marker.unlink()
        hold = self.home / 'hold-i3-hook'
        hold.touch()
        argv = [sys.executable, '-B', str(runner), 'run', 'test', *(['123456'] * 10)]
        with subprocess.Popen(argv, env=self.env) as running:
            try:
                deadline = time.monotonic() + 5
                while not marker.exists() and running.poll() is None and time.monotonic() < deadline:
                    time.sleep(.02)
                self.assertTrue(marker.exists())
                record['theme']['hooksDisabled'].append('i3')
                (self.root / 'settings.json').write_text(json.dumps(record))
                publish = [sys.executable, '-B', str(WORKER), 'auto-publish', str(self.root),
                           main, '', json.dumps(PALETTE), grant]
                with subprocess.Popen(publish, env=self.env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                      stderr=subprocess.PIPE, text=True) as pending:
                    try:
                        with self.assertRaises(subprocess.TimeoutExpired):
                            pending.communicate(timeout=.15)
                        self.assertEqual(colors.read_bytes(), before)
                    finally:
                        hold.unlink()
                    out, err = pending.communicate(timeout=10)
                    self.assertEqual(pending.returncode, 0, out + err)
                    self.assertEqual(json.loads(out)['status'], 'published')
            finally:
                hold.unlink(missing_ok=True)
            self.assertEqual(running.wait(timeout=5), 0)
        record['theme']['hooksDisabled'].remove('i3')
        custom.chmod(0o600)
        (self.root / 'settings.json').write_text(json.dumps(record))
        self.assertEqual(self.call('auto-publish', main=main, token=grant)['status'], 'unchanged')

    def test_reload_requires_a_display_but_publish_only_is_offline(self):
        self.adopt(self.draft())
        main = str(self.main)
        plan = self.call('plan', main=main)
        self.approve(plan)
        grant = plan['approval']['id']

        self.env['REVENANT_I3_LIVE'] = '1'
        unavailable = self.call('auto-publish', main=main, token=grant, fails=True)
        self.assertIn('X11 display', unavailable['error'])
        self.assertNotIn('requiresReview', unavailable)
        self.env.pop('REVENANT_I3_LIVE')
        result = self.call('auto-publish', main=main, token=grant)
        self.assertEqual(result['status'], 'published')
        self.assertNotIn('reloaded', result)

    def test_one_worker_waits_and_reloads_under_both_locks(self):
        hub = self.draft()
        parts = self.main.parent / 'parts'
        parts.mkdir()
        existing = parts / '10.conf'
        existing.write_text('# existing include\n')
        self.adopt('include parts/*.conf')
        self.adopt(hub)
        main = str(self.main)
        plan = self.call('plan', main=main)
        record = self.approve(plan)
        approval = plan['approval']
        reload_id = 'c' * 32
        record['plugins']['i3Settings']['integration'].update(reload=True, reloadApproval=dict(
            version=1, id=reload_id, publishId=approval['id'], fingerprint=approval['fingerprint']))
        (self.root / 'settings.json').write_text(json.dumps(record))
        paths = [main] + plan['includes']
        colors = Path(paths[-1])
        original = colors.read_bytes()
        worker = runpy.run_path(str(WORKER))
        run = worker['run']
        requests = []
        loaded = [Path(path).read_text() for path in paths]
        endpoint = 'fixture endpoint'
        wrong_readback = False
        reload_permission = True
        reload_prompt = Event()
        release_permission = Event()
        hold_reload = False

        @contextmanager
        def session():
            yield None, endpoint, (0, 'fixture peer')

        def assert_locked():
            with self.assertRaises(BlockingIOError):
                with worker['config_lock'](self.main, True):
                    pass
            fd = os.open(self.root, os.O_RDONLY | os.O_DIRECTORY)
            try:
                with self.assertRaises(BlockingIOError):
                    fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            finally:
                os.close(fd)

        def permission(action, suffix=''):
            assert_locked()
            if action == 'reload' and not reload_permission:
                raise ValueError('Live reload permission was withdrawn')
            if action == 'reload' and hold_reload:
                reload_prompt.set()
                self.assertTrue(release_permission.wait(5))

        def ipc(conn, kind, payload=b''):
            if kind == 7:
                return {'loaded_config_file_name': main}
            if kind == 9:
                if requests:
                    assert_locked()
                return {'included_configs': [dict(path=path, raw_contents=raw) for path, raw in zip(paths, loaded)]}
            self.assertEqual((kind, payload), (0, b'reload'))
            assert_locked()
            requests.append(payload)
            if not wrong_readback:
                loaded[:] = [Path(path).read_text() for path in paths]
            return [{'success': True}]

        def apply(palette=PALETTE):
            return run('auto-publish', str(self.root), main, '', json.dumps(palette), approval['id'], reload_id)

        waiting = Event()
        config_lock = worker['config_lock']

        @contextmanager
        def observe_lock(*args):
            waiting.set()
            with config_lock(*args):
                yield

        with (patch.dict(os.environ, dict(self.env, REVENANT_I3_LIVE='1'), clear=True),
              patch.object(worker['Integration'], 'session', staticmethod(session)),
              patch.dict(run.__globals__, ipc=ipc, display_socket=lambda: endpoint, peer_environment=lambda pid: {},
                         reload_target=lambda *args: {}, live_permission=permission, config_lock=observe_lock)):
            with ThreadPoolExecutor(max_workers=1) as executor:
                main_alias = self.home / 'main alias'
                main_alias.symlink_to(self.main)
                with config_lock(main_alias, True):
                    pending = executor.submit(apply)
                    self.assertTrue(waiting.wait(3))
                    self.assertFalse(pending.done())
                    fd = os.open(self.root, os.O_RDONLY | os.O_DIRECTORY)
                    try:
                        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                        self.assertEqual(colors.read_bytes(), original)
                    finally:
                        os.close(fd)
                first = pending.result(timeout=15)
            self.assertIs(first.get('reloaded'), True, first)
            self.assertEqual(requests, [b'reload'])
            self.assertEqual(Path(first['recovery']).read_bytes(), original)
            self.assertEqual(loaded[-1].encode(), colors.read_bytes())

            before = colors.read_bytes(), colors.stat().st_ino, sorted(self.owned.glob('.colors-recovery-*'))
            self.assertEqual(apply()['status'], 'unchanged')
            self.assertEqual(requests, [b'reload'])
            loaded[-1] = original.decode()
            reload_permission = False
            self.assertIn('permission was withdrawn', apply()['reloadError'])
            self.assertEqual(requests, [b'reload'])
            reload_permission = True

            self.assertIs(apply().get('reloaded'), True)
            self.assertEqual(requests, [b'reload'] * 2)
            self.assertEqual((colors.read_bytes(), colors.stat().st_ino,
                              sorted(self.owned.glob('.colors-recovery-*'))), before)

            loaded[0] += '# unrelated loaded drift\n'
            with self.assertRaisesRegex(ValueError, 'not using the verified bytes'):
                apply()
            loaded[0] = self.main.read_text()
            loaded.pop()
            with self.assertRaisesRegex(ValueError, 'did not report the full ordered config graph'):
                apply()
            loaded.append(before[0].decode())
            self.assertEqual(requests, [b'reload'] * 2)
            self.assertEqual((colors.read_bytes(), colors.stat().st_ino,
                              sorted(self.owned.glob('.colors-recovery-*'))), before)

            wrong_readback = True
            failed = apply(dict(PALETTE, bg='#123456'))
            self.assertIn('Reload was not confirmed', failed['reloadError'])
            self.assertNotIn('reloaded', failed)
            self.assertEqual(requests, [b'reload'] * 3)
            self.assertIn(b'#123456', colors.read_bytes())
            self.assertEqual(Path(failed['recovery']).read_bytes(), before[0])

            # An ordinary editor can save during the prompt despite both locks.
            # A new glob member leaves all previously checked files unchanged.
            hold_reload = True
            published = colors.read_bytes(), colors.stat().st_ino
            recoveries = sorted(self.owned.glob('.colors-recovery-*'))
            extra = parts / '20.conf'
            comment = b'# saved during the reload prompt\n'
            for path, edit, error in ((extra, comment, 'include graph changed'),
                                      (self.main, self.main.read_bytes() + comment, 'includes changed')):
                with self.subTest(saved=path.name):
                    request_count = len(requests)
                    reload_prompt.clear()
                    release_permission.clear()
                    with ThreadPoolExecutor(max_workers=1) as executor:
                        pending = executor.submit(apply, dict(PALETTE, bg='#123456'))
                        try:
                            self.assertTrue(reload_prompt.wait(5))
                            path.write_bytes(edit)
                        finally:
                            release_permission.set()
                        refused = pending.result(timeout=10)
                    self.assertEqual(len(requests), request_count, refused)
                    self.assertEqual(refused['status'], 'unchanged')
                    self.assertIn(error, refused['reloadError'])
                    self.assertNotIn('reloaded', refused)
                    self.assertEqual(path.read_bytes(), edit)
                    self.assertEqual(existing.read_text(), '# existing include\n')
                    self.assertEqual(loaded[-1].encode(), before[0])
                    self.assertEqual((colors.read_bytes(), colors.stat().st_ino), published)
                    self.assertEqual(sorted(self.owned.glob('.colors-recovery-*')), recoveries)
                    self.assertEqual(Path(failed['recovery']).read_bytes(), before[0])
                extra.unlink(missing_ok=True)

    def test_live_publish_requires_review_when_i3_switches_main(self):
        self.adopt(self.draft())
        alias = self.home / 'active config'
        alias.symlink_to(self.main)
        other = self.main.with_name('other config')
        other.write_bytes(self.main.read_bytes())
        plan = self.call('plan', main=str(self.main))
        record = self.approve(plan)
        approval = plan['approval']
        reload_id = 'c' * 32
        record['plugins']['i3Settings']['integration'].update(reload=True, reloadApproval=dict(
            version=1, id=reload_id, publishId=approval['id'], fingerprint=approval['fingerprint']))
        settings = self.root / 'settings.json'
        settings.write_text(json.dumps(record))
        colors = self.owned / 'colors.config'
        before = [(path.read_bytes(), path.stat().st_ino) for path in (colors, self.main, other, settings)]

        worker = runpy.run_path(str(WORKER))
        integration = worker['Integration']
        run = worker['run']
        requests = []

        @contextmanager
        def session():
            yield None, 'fixture endpoint', (0, 'fixture peer')

        def ipc(conn, kind):
            requests.append(kind)
            if kind == 7:
                return {'loaded_config_file_name': str(alias)}
            self.assertEqual(kind, 9)
            raise OSError('fixture: get_config unavailable')

        args = ('auto-publish', str(self.root), str(self.main), '', json.dumps(PALETTE), approval['id'], reload_id)
        with (patch.dict(os.environ, dict(self.env, REVENANT_I3_LIVE='1'), clear=True),
              patch.object(integration, 'session', staticmethod(session)), patch.dict(run.__globals__, ipc=ipc)):
            # A spelling that resolves to the same target gets past the main check.
            with self.assertRaisesRegex(OSError, 'get_config unavailable'):
                run(*args)
            self.assertEqual(requests, [7, 9])
            alias.unlink()
            alias.symlink_to(other)
            requests.clear()
            with self.assertRaisesRegex(ValueError, 'different main config') as failure:
                run(*args)
        self.assertEqual(requests, [7])
        self.assertEqual([(path.read_bytes(), path.stat().st_ino) for path in (colors, self.main, other, settings)], before)
        self.assertFalse(list(self.owned.glob('.colors-recovery-*')))
        self.assertIsInstance(failure.exception, worker['ApprovalRequired'])

    def test_witness_main_mismatch_requires_review_before_publish(self):
        self.adopt(self.draft())
        alias = self.home / 'active config'
        alias.symlink_to(self.main)
        other = self.main.with_name('other config')
        other.write_text('font pango:monospace 10\n')
        main = str(self.main)
        plan = self.call('plan', main=main)
        record = self.approve(plan)
        approval = plan['approval']
        reload_id = 'c' * 32
        record['plugins']['i3Settings']['integration'].update(reload=True, reloadApproval=dict(
            version=1, id=reload_id, publishId=approval['id'], fingerprint=approval['fingerprint']))
        settings = self.root / 'settings.json'
        settings.write_text(json.dumps(record))
        colors = self.owned / 'colors.config'
        paths = (colors, self.main, other, settings)
        before = [(path.read_bytes(), path.stat().st_ino) for path in paths]

        worker = runpy.run_path(str(WORKER))
        run = worker['run']
        entries = [{'path': path, 'raw_contents': Path(path).read_bytes().decode()}
                   for path in [main] + plan['includes']]
        reported = iter((alias, alias, other))
        requests = []
        permissions = []
        endpoint = 'fixture endpoint'

        @contextmanager
        def session():
            yield None, endpoint, (0, 'fixture peer')

        def ipc(conn, kind, payload=b''):
            requests.append(kind)
            if kind == 7:
                # Initial live checks agree; only the witness sees the other main.
                return {'loaded_config_file_name': str(next(reported, alias))}
            self.assertEqual(kind, 9)
            return {'included_configs': entries}

        with (patch.dict(os.environ, dict(self.env, REVENANT_I3_LIVE='1'), clear=True),
              patch.object(worker['Integration'], 'session', staticmethod(session)),
              patch.dict(run.__globals__, ipc=ipc, display_socket=lambda: endpoint,
                         peer_environment=lambda pid: {}, live_permission=lambda *args: permissions.append(args))):
            with self.subTest('Review result'):
                with self.assertRaisesRegex(worker['ApprovalRequired'], 'different main config'):
                    result = run('auto-publish', str(self.root), main, '', json.dumps(PALETTE),
                                 approval['id'], reload_id)
                    self.fail(f"Unexpected result: {result['status']}, {result.get('reloadError')}")
        with self.subTest('no writes or reload'):
            self.assertEqual([(path.read_bytes(), path.stat().st_ino) for path in paths], before)
            self.assertFalse(list(self.owned.glob('.colors-recovery-*')))
            self.assertEqual(permissions, [])
            self.assertEqual(requests, [7, 9, 7, 9, 7])

    @unittest.skipUnless(all(shutil.which(tool) for tool in ('Xvfb', 'i3-msg', 'stow')), 'needs private Xvfb, i3-msg and Stow')
    def test_private_i3_reload_reads_back_canonical_order_and_exact_bytes(self):
        repo = self.home / 'stow repo'
        package_xdg = repo / 'package' / self.xdg.name
        package_xdg.mkdir(parents=True)
        for path in (self.root, self.main.parent):
            path.rename(package_xdg / path.name)
        subprocess.run(['stow', '--dir', str(repo), '--target', str(self.home), 'package'],
                       cwd=self.home, env=self.env, capture_output=True, check=True)
        self.assertTrue(self.root.is_symlink())
        self.assertTrue(self.main.parent.is_symlink())
        folded = (self.root, self.main.parent)
        links_before = [(path.lstat().st_ino, path.readlink()) for path in folded]
        pin = str(self.root.resolve())
        self.draft(pin)
        runtime = tempfile.TemporaryDirectory(prefix='r')
        self.addCleanup(runtime.cleanup)
        self.env['XDG_RUNTIME_DIR'] = runtime.name
        # Give i3 a short spelling while still using a scratch-owned socket.
        fd = os.open(runtime.name, os.O_RDONLY | os.O_DIRECTORY)
        self.addCleanup(os.close, fd)
        ipc_path = f'/proc/{os.getpid()}/fd/{fd}/ipc'
        self.adopt(f'ipc-socket {ipc_path}')
        parts = self.main.parent / 'parts'
        parts.mkdir()
        (parts / '20.conf').write_text('# later\n')
        (parts / '10.conf').write_bytes('# earlier café\r\n'.encode())
        self.adopt('include parts/*.conf')
        self.adopt('include ' + str(self.owned / 'revenant.config').replace(' ', '\\ '))
        alias = self.home / 'alias'
        alias.symlink_to(self.main)
        args = {'main': str(alias), 'pin': pin}
        plan = self.call('plan', **args)
        record = self.approve(plan)
        grant = plan['approval']['id']
        colors = self.owned / 'colors.config'
        original = colors.read_bytes()
        main_before = self.main.read_bytes()
        main_metadata = self.main.stat()

        def stop(proc):
            if proc.poll() is None:
                proc.terminate()
                proc.wait(timeout=5)

        with (self.home / 'private-i3.log').open('wb') as log:
            xvfb = subprocess.Popen(['bwrap', '--ro-bind', '/', '/', '--tmpfs', '/tmp', '--',
                                     shutil.which('Xvfb'), '-displayfd', '1', '-nolisten', 'tcp', '-screen', '0', '800x600x24'],
                                    env=self.env, stdout=subprocess.PIPE, stderr=log)
            self.addCleanup(stop, xvfb)
            self.addCleanup(xvfb.stdout.close)
            self.assertTrue(select.select([xvfb.stdout], [], [], 5)[0], 'private Xvfb did not start')
            display = xvfb.stdout.readline().strip().decode()
            self.assertTrue(display.isdecimal(), (self.home / 'private-i3.log').read_text())
            self.env['DISPLAY'] = ':' + display
            i3 = subprocess.Popen(['i3', '-a', '-c', str(alias)], env=self.env, stdout=log, stderr=log)
            self.addCleanup(stop, i3)
            deadline = time.monotonic() + 5
            while not Path(ipc_path).is_socket() and i3.poll() is None and time.monotonic() < deadline:
                time.sleep(.02)
            self.assertTrue(Path(ipc_path).is_socket(), (self.home / 'private-i3.log').read_text())
        self.env['I3SOCK'] = str(Path(ipc_path).resolve(strict=True))

        def loaded():
            answer = subprocess.check_output(['i3-msg', '-r', '-s', ipc_path, '-t', 'get_config'], env=self.env,
                                             timeout=3, text=True)
            return [(row['path'], row['raw_contents'].encode()) for row in json.loads(answer)['included_configs']]

        socket_path = self.env['I3SOCK']
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as decoy_socket:
            self.env['I3SOCK'] = ipc_path + '-decoy'
            decoy_socket.bind(self.env['I3SOCK'])
            self.assertIn('I3SOCK disagrees', self.call('review-hub', fails=True, **args)['error'])
        self.env['I3SOCK'] = socket_path
        settings_file = self.root / 'settings.json'
        saved_before = settings_file.read_bytes()
        loaded_before = loaded()
        review = self.call('review-hub', **args)
        self.assertEqual(review['status'], 'hub-reviewed')
        self.assertEqual(review['config'], str(self.main.resolve()))
        self.assertEqual(review['root'], pin)
        self.assertEqual(review['colors'], str(colors.resolve()))
        self.assertEqual(settings_file.read_bytes(), saved_before)
        settings_file.write_bytes(saved_before + b' ')
        self.assertIn('changed', self.call('confirm-hub', token=review['token'], fails=True, **args)['error'])
        settings_file.write_bytes(saved_before)
        review = self.call('review-hub', **args)
        confirmed = self.call('confirm-hub', token=review['token'], **args)
        self.assertEqual(confirmed['integration']['approval'], plan['approval'])
        self.assertNotEqual(confirmed['integration']['reloadApproval']['id'], grant)
        self.assertEqual(settings_file.read_bytes(), saved_before)
        self.assertEqual(loaded(), loaded_before)
        self.assertEqual(colors.read_bytes(), original)
        self.assertFalse(list(self.owned.glob('.colors-recovery-*')))
        settings_file.write_text(json.dumps({'plugins': {'i3Settings': {'enabled': True}}}))
        new_review = self.call('review-hub', **args)
        new_grant = self.call('confirm-hub', token=new_review['token'], **args)['integration']
        self.assertNotEqual(new_grant['approval']['id'], grant)
        self.assertFalse(json.loads(settings_file.read_bytes())['plugins']['i3Settings'].get('integration'))
        self.assertEqual(loaded(), loaded_before)
        settings_file.write_bytes(saved_before)
        first = self.call('auto-publish', token=grant, **args)
        self.assertNotIn('reloaded', first)
        self.assertEqual(loaded(), loaded_before)
        self.assertEqual(Path(first['recovery']).read_bytes(), original)

        policy = record['plugins']['i3Settings']['integration']
        reviewed = confirmed['integration']['reloadApproval']
        policy.update(reload=True, reloadApproval=reviewed)
        settings_file.write_text(json.dumps(record))
        full_policy = settings_file.read_bytes()
        self.assertEqual(self.call('review-hub', **args), {'status': 'active'})
        self.assertEqual(settings_file.read_bytes(), full_policy)
        reload_args = dict(args, token=grant, reload_id=reviewed['id'])
        disk_before = colors.read_bytes(), colors.stat().st_ino
        argv = [sys.executable, '-B', str(WORKER), 'auto-publish', str(self.root), str(alias), pin,
                json.dumps(PALETTE), grant, reviewed['id']]
        with subprocess.Popen(argv, env=self.env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE, text=True) as pending:
            try:
                for _ in range(2):
                    self.assertTrue(select.select([pending.stderr], [], [], 10)[0])
                    self.assertEqual(pending.stderr.readline(), 'REVENANT_RELOAD_READY\n')
                    pending.stdin.write('reload\n')
                    pending.stdin.flush()
                out, err = pending.communicate(timeout=10)
            finally:
                if pending.poll() is None:
                    pending.kill()
            self.assertEqual(pending.returncode, 0, out + err)
        repaired = json.loads(out)
        self.assertEqual(repaired['status'], 'unchanged')
        self.assertIs(repaired['reloaded'], True)
        self.assertNotIn('recovery', repaired)
        expected = [self.main.resolve(), *(Path(path) for path in plan['includes'])]
        self.assertEqual(loaded(), [(str(path), path.read_bytes()) for path in expected])
        matched = self.call('auto-publish', **reload_args)
        self.assertEqual(matched['status'], 'unchanged')
        self.assertNotIn('reloaded', matched)
        self.assertEqual((colors.read_bytes(), colors.stat().st_ino), disk_before)
        recovery, = self.owned.glob('.colors-recovery-*')
        self.assertEqual(recovery.resolve(strict=True), Path(first['recovery']))

        edited = dict(PALETTE, bg='#123456')
        cancelled_before = colors.read_bytes(), colors.stat().st_ino, loaded()
        argv = [sys.executable, '-B', str(WORKER), 'auto-publish', str(self.root), str(alias), pin,
                json.dumps(edited), grant, reviewed['id']]

        def exchange(after_exchange):
            with subprocess.Popen(argv, env=self.env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE, text=True) as worker:
                try:
                    self.assertTrue(select.select([worker.stderr], [], [], 10)[0])
                    self.assertEqual(worker.stderr.readline(), 'REVENANT_PUBLISH_READY\n')
                    worker.stdin.write('publish\n')
                    worker.stdin.flush()
                    self.assertTrue(select.select([worker.stderr], [], [], 10)[0])
                    self.assertEqual(worker.stderr.readline(), 'REVENANT_PUBLISH_READY\n')
                    self.assertNotEqual(colors.read_bytes(), cancelled_before[0])
                    self.assertEqual(loaded(), cancelled_before[2])
                    if after_exchange == 'publish':
                        worker.stdin.write('publish\n')
                        worker.stdin.flush()
                        self.assertTrue(select.select([worker.stderr], [], [], 10)[0])
                        self.assertEqual(worker.stderr.readline(), 'REVENANT_RELOAD_READY\n')
                    out, err = worker.communicate('cancel\n', timeout=10)
                finally:
                    if worker.poll() is None:
                        worker.kill()
                self.assertEqual(worker.returncode, int(after_exchange == 'cancel'), out + err)
                return json.loads(out)

        self.env['REVENANT_I3_LIVE'] = '1'
        try:
            blocked = self.call('auto-publish', palette=edited, permit='cancel\n', fails=True, **reload_args)
            self.assertIn('no colours written', blocked['error'])
            failure = exchange('cancel')
            self.assertIn('displaced entry restored', failure['error'])
            self.assertIn('Live publish permission was withdrawn', failure['error'])
            self.assertEqual((colors.read_bytes(), colors.stat().st_ino, loaded()), cancelled_before)
            published = exchange('publish')
            self.assertEqual(published['status'], 'published')
            self.assertIn('Live reload permission was withdrawn', published['reloadError'])
        finally:
            del self.env['REVENANT_I3_LIVE']
        self.assertIn(b'#123456', colors.read_bytes())
        self.assertEqual(Path(published['recovery']).read_bytes(), cancelled_before[0])
        self.assertEqual(loaded(), cancelled_before[2])
        self.assertEqual(self.main.read_bytes(), main_before)
        self.assertEqual(len(list(self.owned.glob('.colors-recovery-*'))), 3)
        self.assertEqual(self.main.stat(), main_metadata)
        self.assertEqual([(path.lstat().st_ino, path.readlink()) for path in folded], links_before)

    def test_auto_publish_requires_separate_durable_approval(self):
        self.adopt(self.draft())
        main = str(self.main)
        color = self.owned / 'colors.config'
        before = color.read_bytes()
        manual = self.call('plan', main=main)
        self.call('auto-publish', main=main, token=manual['token'], fails=True)
        self.assertEqual(color.read_bytes(), before)

        approval = manual['approval']
        settings = self.root / 'settings.json'
        self.call('auto-publish', main=main, token=approval['id'], fails=True)
        record = self.approve(manual)
        self.call('auto-publish', main=main, token=manual['token'], fails=True)
        result = self.call('auto-publish', main=main, token=approval['id'])
        self.assertEqual(result['status'], 'published')
        self.assertEqual(Path(result['recovery']).read_bytes(), before)
        published = color.read_bytes()
        self.assertIn(b'client.focused #4477ee #142536', published)
        self.assertEqual(self.call('auto-publish', main=main, token=approval['id'])['status'], 'unchanged')
        self.assertEqual(len(list(self.owned.glob('.colors-recovery-*'))), 1)

        settings.write_text('{"theme":{},' + json.dumps(record)[1:])
        answer = self.call('auto-publish', main=main, token=approval['id'], fails=True)
        self.assertIn('Duplicate key', answer['error'])
        record['theme']['hooksDisabled'] = []
        settings.write_text(json.dumps(record))
        self.assertEqual(self.call('auto-publish', main=main, token=approval['id'])['status'], 'unchanged')
        self.assertEqual(color.read_bytes(), published)

    def test_approved_alias_and_glob_stay_bound_to_the_reviewed_graph(self):
        self.draft()
        alias = self.home / 'main-alias'
        alias.symlink_to(self.main)
        folder = self.main.parent / 'parts'
        folder.mkdir()
        hub_alias = folder / '20.conf'
        hub_alias.symlink_to(self.owned / 'revenant.config')
        unrelated = folder / '10.txt'
        unrelated.write_text('# unrelated\n')
        self.adopt('include parts/*.conf')
        args = {'main': str(alias)}
        plan = self.call('plan', **args)
        self.approve(plan)
        grant = plan['approval']['id']
        before = self.main.read_bytes()
        self.call('auto-publish', main=str(self.main), token=grant, fails=True)
        self.assertEqual(self.call('auto-publish', token=grant, **args)['status'], 'published')
        colors = self.owned / 'colors.config'
        published = colors.read_bytes()
        extra = folder / '15.conf'
        extra.write_text('# newly matched include\n')
        self.call('auto-publish', token=grant, fails=True, **args)
        extra.unlink()
        replacement = self.main.parent / 'other'
        replacement.write_bytes(before)
        alias.unlink()
        alias.symlink_to(replacement)
        self.call('auto-publish', token=grant, fails=True, **args)
        self.assertEqual(colors.read_bytes(), published)
        self.assertEqual(len(list(self.owned.glob('.colors-recovery-*'))), 1)
        self.assertEqual(self.main.read_bytes(), before)
        self.assertEqual(unrelated.read_text(), '# unrelated\n')

    def test_read_only_plan_manual_cutover_and_explicit_publish(self):
        original = self.main.read_bytes()
        legacy = self.root / 'i3-colors.config'
        legacy.write_bytes(b'# preserved legacy colours\n')
        include = self.draft()
        self.assertIn('xdg\\ config', include)
        self.assertEqual(original, self.main.read_bytes())
        color = self.owned / 'colors.config'
        self.assertNotIn(b'client.', color.read_bytes())
        self.adopt(include)
        original = self.main.read_bytes()
        plan = self.call('plan', main=str(self.main))
        self.assertEqual(plan['action'], 'publish')
        result = self.call('publish', main=str(self.main), token=plan['token'])
        self.assertEqual(result['status'], 'published')
        self.assertIn(b'client.focused #4477ee #142536 #eeeeee #4477ee #4477ee', color.read_bytes())
        last = color.stat().st_ino
        result = self.call('publish', main=str(self.main), token=self.call('plan', main=str(self.main))['token'])
        self.assertEqual(result['status'], 'unchanged')
        self.assertEqual(color.stat().st_ino, last)
        self.assertEqual(original, self.main.read_bytes())
        self.assertEqual(legacy.read_bytes(), b'# preserved legacy colours\n')

    def test_runtime_overlay_keeps_includes_visible_without_making_i3_log_files(self):
        runtime_dir = tempfile.TemporaryDirectory(prefix='i3-runtime-')
        self.addCleanup(runtime_dir.cleanup)
        runtime = Path(runtime_dir.name)
        self.env['XDG_RUNTIME_DIR'] = str(runtime)
        include = self.draft()
        nested = runtime / 'nested.conf'
        nested.write_text(include + '\n')
        self.adopt('include ${XDG_RUNTIME_DIR}/nested.conf')
        answer = self.call('plan', main=str(self.main))
        self.assertEqual(answer['includes'][0], str(nested))
        self.assertEqual(list(runtime.iterdir()), [nested])

    def test_nested_glob_follows_exact_alias_not_same_named_decoy(self):
        self.draft()
        nested = self.main.parent / 'nested'
        nested.mkdir()
        entry = nested / 'entry.conf'
        entry.write_text('include revenant.config\n')
        alias = nested / 'revenant.config'
        alias.symlink_to(self.owned / 'revenant.config')
        self.adopt('include nested/*.conf')
        alternate_main = self.home / 'custom config'
        alternate_main.symlink_to(self.main)
        plan = self.call('plan', main=str(alternate_main))
        self.assertEqual(plan['includes'], [str(entry), str(self.owned / 'revenant.config'),
                                            str(SHELL / 'i3/revenant.config'), str(self.owned / 'colors.config')])
        alias.unlink()
        alias.write_text('# decoy with the same basename\n')
        last_good = (self.owned / 'colors.config').read_bytes()
        self.call('publish', main=str(alternate_main), token=plan['token'], fails=True)
        self.assertEqual((self.owned / 'colors.config').read_bytes(), last_good)
        self.assertEqual(alias.read_text(), '# decoy with the same basename\n')

    def test_zero_exit_without_order_or_with_active_legacy_will_not_publish(self):
        include = self.draft()
        base = self.main.read_text()
        escaped = lambda path: str(path).replace(' ', '\\ ')
        legacy = self.root / 'i3-colors.config'
        legacy.write_text('# existing legacy colours\n')
        cases = [
            'include "' + str(self.owned / 'revenant.config') + '"',
            'include ' + escaped(SHELL / 'i3/revenant.config') + '\n' + include,
            include + '\ninclude ' + escaped(legacy),
            '# ' + include,
            'include ' + escaped(self.owned / 'colors.config') + '\n' + include,
        ]
        last_good = (self.owned / 'colors.config').read_bytes()
        for lines in cases:
            with self.subTest(lines=lines):
                self.main.write_text(base + lines + '\n')
                raw = subprocess.run(['i3', '-V', '-C', '-c', str(self.main)], env=self.env,
                                     capture_output=True, timeout=10)
                self.assertEqual(raw.returncode, 0, raw.stderr)
                self.call('plan', main=str(self.main), fails=True)
                self.assertEqual((self.owned / 'colors.config').read_bytes(), last_good)

    @unittest.skipUnless(shutil.which('stow'), 'needs GNU Stow to create a folded root')
    def test_stow_pin_required_and_retargeting_cannot_reuse_plan(self):
        repo = self.home / 'stow repo'
        target = repo / 'package' / self.xdg.name / self.root.name
        target.parent.mkdir(parents=True)
        self.root.rename(target)
        target.chmod(0o775)
        subprocess.run(['stow', '--dir', str(repo), '--target', str(self.home), 'package'],
                       cwd=self.home, env=self.env, capture_output=True, check=True)
        self.assertTrue(self.root.is_symlink())
        self.assertEqual(self.root.resolve(), target)
        error = self.call('plan', fails=True)['error']
        self.assertIn(str(target), error)
        self.call('plan', pin=str(self.root), fails=True)
        self.adopt(self.draft(str(target)))
        plan = self.call('plan', main=str(self.main), pin=str(target))
        self.assertEqual(plan['includes'][0], str(target / 'integrations/i3/revenant.config'))
        self.approve(plan)
        grant = plan['approval']['id']
        self.assertEqual(self.call('auto-publish', main=str(self.main), pin=str(target), token=grant)['status'], 'published')
        previous_link = self.root.readlink()
        self.root.unlink()
        self.root.symlink_to(previous_link, target_is_directory=True)
        error = self.call('auto-publish', main=str(self.main), pin=str(target), token=grant, fails=True)
        self.assertIn('not authorized on disk', error['error'])
        self.assertIs(error['requiresReview'], True)
        last_good = (self.owned / 'colors.config').read_bytes()
        other = self.home / 'elsewhere' / self.root.name
        other.mkdir(parents=True)
        self.root.unlink()
        self.root.symlink_to(other, target_is_directory=True)
        self.call('publish', main=str(self.main), pin=str(target), token=plan['token'], fails=True)
        error = self.call('auto-publish', main=str(self.main), pin=str(target), token=grant, fails=True)
        self.assertEqual(error['error'], 'The pinned settings path does not match the linked root.')
        self.assertIs(error['requiresReview'], True)
        self.assertFalse((other / 'integrations').exists())
        self.assertEqual((target / 'integrations/i3/colors.config').read_bytes(), last_good)
        self.assertEqual(self.root.readlink(), other)

    def test_edited_marker_hardlink_symlink_and_linked_directory_are_refused(self):
        self.adopt(self.draft())
        colors = self.owned / 'colors.config'
        last_good = colors.read_bytes()
        outside = self.home / 'foreign'
        outside.write_bytes(last_good)
        for kind in ('hardlink', 'symlink', 'edited'):
            with self.subTest(kind=kind):
                colors.unlink()
                if kind == 'hardlink':
                    colors.hardlink_to(outside)
                elif kind == 'symlink':
                    colors.symlink_to(outside)
                else:
                    colors.write_bytes(last_good + b'# a foreign edit\n')
                self.call('plan', main=str(self.main), fails=True)
                self.assertEqual(outside.read_bytes(), last_good)
                self.assertEqual(colors.read_bytes(), last_good + (b'# a foreign edit\n' if kind == 'edited' else b''))
        original = self.home / 'original'
        self.owned.rename(original)
        self.owned.symlink_to(original, target_is_directory=True)
        self.call('plan', main=str(self.main), fails=True)
        self.assertTrue(self.owned.is_symlink())

    def test_stale_or_conflicting_publish_leaves_the_last_good_output(self):
        self.adopt(self.draft())
        args = {'main': str(self.main)}
        initial = self.call('plan', **args)
        self.call('publish', token=initial['token'], **args)
        colors = self.owned / 'colors.config'
        before = colors.read_bytes()
        changed = dict(PALETTE, blue='#123456')
        first = self.call('plan', palette=changed, **args)
        fd = os.open(self.root, os.O_RDONLY | os.O_DIRECTORY)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX)
            blocked = self.call('publish', palette=changed, token=first['token'], fails=True, **args)
            self.assertIn('in progress', blocked['error'])
            self.assertNotIn('requiresReview', blocked)
            self.assertEqual(colors.read_bytes(), before)
        finally:
            os.close(fd)
        self.call('publish', palette=changed, token=first['token'], **args)
        self.call('publish', token=initial['token'], fails=True, **args)
        self.assertIn(b'#123456', colors.read_bytes())
        last_good = colors.read_bytes()
        self.adopt('not-a-valid-i3-directive')
        self.call('plan', **args, fails=True)
        self.assertEqual(colors.read_bytes(), last_good)

    def test_offline_check_does_not_execute_include_substitutions(self):
        self.adopt(self.draft())
        sentinel = self.home / 'unexpected'
        self.adopt('include $(touch "$HOME/unexpected")')
        self.call('plan', main=str(self.main), fails=True)
        self.assertFalse(sentinel.exists())

    def test_offline_parser_cannot_connect_to_a_pathname_socket(self):
        sandbox_check = runpy.run_path(str(WORKER))['sandbox_check']
        parser = self.home / 'parser'
        with socket.socket(socket.AF_UNIX) as listener:
            # Linux's sockaddr_un is shorter than a typical fixture path.
            listener.bind(str(self.home / 's'))
            listener.listen(1)
            parser.write_text(f'''#!{sys.executable}
import errno
import socket
import sys
try:
    with socket.socket(socket.AF_UNIX) as client:
        client.connect({listener.getsockname()!r})
except OSError as error:
    if error.errno != errno.EPERM:
        raise
else:
    sys.exit('scratch socket accepted a connection')
print('fixture - Parsing configfile ' + sys.argv[-1])
''')
            parser.chmod(0o700)
            bwrap = shutil.which('bwrap')
            with patch('shutil.which', side_effect={'i3': str(parser), 'bwrap': bwrap}.get):
                self.assertEqual(sandbox_check(self.main, draft=True), [])

    def test_rejected_seccomp_policy_cannot_create_a_draft(self):
        run = runpy.run_path(str(WORKER))['run']
        plan = self.call('plan')
        # Let real Bubblewrap/the kernel reject the invalid filter program.
        with (patch.dict(os.environ, self.env, clear=True),
              patch.dict(run.__globals__, socket_filter=lambda: bytes(8))):
            with self.assertRaisesRegex(ValueError, r'(?i)seccomp'):
                run('create', str(self.root), '', '', json.dumps(PALETTE), plan['token'])
        self.assertFalse((self.root / 'integrations').exists())

    def publish_with_sync_fault(self, changes, fault_body, *, automatic=False, stage=False):
        plan = self.call('plan', palette=changes, main=str(self.main))
        # Inject around the real atomic exchange via the chosen fsync boundary.
        fault = f'''
import errno
import os
import runpy
import stat
import sys

real_sync = os.fsync
failed = False
def sync(fd):
    global failed
    if stat.S_ISDIR(os.fstat(fd).st_mode) != {stage!r} and not failed:
        failed = True
        {fault_body}
    real_sync(fd)
os.fsync = sync
sys.argv = sys.argv[1:]
runpy.run_path(sys.argv[0], run_name='__main__')
'''
        if automatic:
            self.approve(plan)
        operation = 'auto-publish' if automatic else 'publish'
        token = plan['approval']['id'] if automatic else plan['token']
        result = subprocess.run(['python3', '-B', '-c', fault, str(WORKER), operation, str(self.root),
                                 str(self.main), '', json.dumps(changes), token], env=self.env,
                                capture_output=True, text=True, timeout=15)
        self.assertEqual(result.returncode, 1, result.stderr)
        return json.loads(result.stdout)

    def test_directory_sync_failure_restores_previous_colours(self):
        self.adopt(self.draft())
        initial = self.call('plan', main=str(self.main))
        self.call('publish', main=str(self.main), token=initial['token'])
        colors = self.owned / 'colors.config'
        before = colors.read_bytes()
        previous_recovery = set(self.owned.glob('.colors-recovery-*'))
        error = self.publish_with_sync_fault(dict(PALETTE, blue='#123456'),
                                             "raise OSError(errno.EIO, 'fixture: directory sync failed')")
        self.assertIn('displaced entry restored', error['error'])
        self.assertEqual(colors.read_bytes(), before)
        (recovery,) = set(self.owned.glob('.colors-recovery-*')) - previous_recovery
        self.assertIn(b'#123456', recovery.read_bytes())
        self.assertEqual(error['recovery'], str(recovery))
        self.assertNotIn(str(recovery), error['error'])

    def test_unconfirmed_rollback_reports_the_recovery_path(self):
        self.adopt(self.draft())
        colors = self.owned / 'colors.config'
        before = colors.read_bytes(), colors.stat().st_ino
        editor_bytes = b'# fixture editor saved again\n'
        error = self.publish_with_sync_fault(PALETTE, f'open({str(colors)!r}, "wb").write({editor_bytes!r})')
        self.assertIn('Rollback not confirmed', error['error'])
        self.assertEqual(colors.read_bytes(), editor_bytes)
        (recovery,) = self.owned.glob('.colors-recovery-*')
        self.assertEqual((recovery.read_bytes(), recovery.stat().st_ino), before)
        self.assertEqual(error['recovery'], str(recovery))
        self.assertNotIn(str(recovery), error['error'])

    def test_old_fd_write_after_success_is_recoverable_even_after_another_publish(self):
        self.adopt(self.draft())
        args = {'main': str(self.main)}
        original_main = self.main.read_bytes()
        colors = self.owned / 'colors.config'
        with colors.open('r+b') as editor:
            old_inode = os.fstat(editor.fileno()).st_ino
            initial = self.call('plan', **args)
            result = self.call('publish', token=initial['token'], **args)
            self.assertEqual(result['status'], 'published')
            self.assertIn(b'#4477ee', colors.read_bytes())
            editor.write(b'# late editor write\n')
            editor.truncate()
            editor.flush()
            os.fsync(editor.fileno())
            self.assertGreater(os.fstat(editor.fileno()).st_nlink, 0, result)
        recovery = Path(result['recovery'])
        self.assertEqual(recovery.parent, self.owned)
        self.assertEqual(recovery.stat().st_ino, old_inode)
        updated = dict(PALETTE, blue='#123456')
        plan = self.call('plan', palette=updated, **args)
        second = self.call('publish', palette=updated, token=plan['token'], **args)
        self.assertNotEqual(second['recovery'], str(recovery))
        self.assertEqual(recovery.read_bytes(), b'# late editor write\n')
        self.assertIn(b'#123456', colors.read_bytes())
        self.assertEqual(self.main.read_bytes(), original_main)

    def test_include_retargeted_at_publication_restores_previous_colours(self):
        self.draft()
        alias = self.main.parent / 'hub.conf'
        alias.symlink_to(self.owned / 'revenant.config')
        self.adopt('include hub.conf')
        decoy = self.main.parent / 'unrelated.conf'
        decoy.write_text('# unrelated\n')
        next_link = self.main.parent / 'next.conf'
        next_link.symlink_to(decoy)
        colors = self.owned / 'colors.config'
        before = colors.read_bytes()
        error = self.publish_with_sync_fault(PALETTE, f'os.replace({str(next_link)!r}, {str(alias)!r})')
        self.assertIn('include graph changed', error['error'])
        self.assertIn('displaced entry restored', error['error'])
        self.assertEqual(colors.read_bytes(), before)
        self.assertEqual(alias.resolve(), decoy)
        self.assertEqual(decoy.read_text(), '# unrelated\n')

    def test_auto_rechecks_glob_before_exchange(self):
        self.draft()
        folder = self.main.parent / 'parts'
        folder.mkdir()
        (folder / '20.conf').symlink_to(self.owned / 'revenant.config')
        self.adopt('include parts/*.conf')
        colors = self.owned / 'colors.config'
        before = colors.read_bytes()
        extra = folder / '10.conf'
        error = self.publish_with_sync_fault(PALETTE, f'open({str(extra)!r}, "w").write("# appeared\\n")',
                                             automatic=True, stage=True)
        self.assertIn('graph changed before publication', error['error'])
        self.assertNotIn('recovery', error)
        self.assertEqual(colors.read_bytes(), before)
        self.assertEqual(list(self.owned.glob('.colors-recovery-*')), [])
        self.assertEqual(extra.read_text(), '# appeared\n')

    def test_auto_revocation_after_exchange_restores_exact_entry(self):
        self.adopt(self.draft())
        colors = self.owned / 'colors.config'
        before = colors.read_bytes(), colors.stat().st_ino
        settings = self.root / 'settings.json'
        error = self.publish_with_sync_fault(PALETTE, f'open({str(settings)!r}, "w").write("{{}}")', automatic=True)
        self.assertIn('not authorized on disk', error['error'])
        self.assertIn('displaced entry restored', error['error'])
        self.assertEqual((colors.read_bytes(), colors.stat().st_ino), before)
        (recovery,) = self.owned.glob('.colors-recovery-*')
        self.assertEqual(error['recovery'], str(recovery))
        self.assertNotIn(str(recovery), error['error'])
        self.assertIn(b'client.focused #4477ee', recovery.read_bytes())
        self.assertEqual(settings.read_text(), '{}')

    def test_manual_cli_cannot_write_while_auto_holds_root_lock(self):
        self.adopt(self.draft())
        main = str(self.main)
        first = self.call('plan', main=main)
        self.approve(first)
        second_palette = dict(PALETTE, blue='#aaffee')
        second = self.call('plan', main=main, palette=second_palette)
        competing = ['python3', '-B', str(WORKER), 'publish', str(self.root), main, '',
                     json.dumps(second_palette), second['token']]
        reply = self.home / 'manual-reply'
        # Start the second caller while A owns the lock and has staged its palette.
        probe = f'''
import os, runpy, subprocess, sys
from pathlib import Path
real_sync = os.fsync
def sync(fd):
    os.fsync = real_sync
    other = subprocess.run({competing!r}, capture_output=True, timeout=10)
    Path({str(reply)!r}).write_bytes(other.stdout)
    if other.returncode != 1:
        raise RuntimeError('the competing caller did not refuse the write')
    real_sync(fd)
os.fsync = sync
sys.argv = sys.argv[1:]
runpy.run_path(sys.argv[0], run_name='__main__')
'''
        result = subprocess.run(['python3', '-B', '-c', probe, str(WORKER), 'auto-publish', str(self.root),
                                 main, '', json.dumps(PALETTE), first['approval']['id']], env=self.env,
                                capture_output=True, text=True, timeout=15)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(json.loads(result.stdout)['status'], 'published')
        self.assertIn('Another i3 integration write', json.loads(reply.read_text())['error'])
        colors = self.owned / 'colors.config'
        self.assertIn(b'client.focused #4477ee', colors.read_bytes())
        self.assertNotIn(b'#aaffee', colors.read_bytes())
        self.assertEqual(len(list(self.owned.glob('.colors-recovery-*'))), 1)