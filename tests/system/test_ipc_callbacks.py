"""Exercise update listings and callbacks with isolated command fixtures."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class IpcCallbacksTest(unittest.TestCase):
    def setUp(self):
        self.scratch = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.root = self.scratch / 'origin with spaces/revenant'
        self.runtime = self.scratch / 'runtime'
        self.runtime.mkdir(mode=0o700)
        self.bin = self.scratch / 'bin'
        self.bin.mkdir()
        self.root.mkdir(parents=True)
        self.shell = self.root / 'shell.qml'
        self.shell.touch()
        self.config = self.scratch / 'config'
        shadow = self.config / 'quickshell/revenant'
        shadow.mkdir(parents=True)
        (shadow / 'shell.qml').touch()
        self.linked = self.scratch / 'linked tree'
        self.linked.symlink_to(self.root.parent, target_is_directory=True)
        self.env = dict(HOME=str(self.scratch), XDG_RUNTIME_DIR=str(self.runtime),
                        XDG_CONFIG_HOME=str(self.config), PATH=str(self.bin),
                        USER='test', LOG=str(self.scratch), QS_STATUS='0', FLATPAK_STATUS='0')
        # Allowlist only the utilities these fixtures need. No host package or X11 commands.
        for tool in ('dirname', 'readlink', 'basename', 'env', 'find', 'flock', 'mktemp', 'rm', 'python3', 'awk', 'tr'):
            executable = shutil.which(tool)
            assert executable is not None, f'Missing fixture utility: {tool}'
            (self.bin / tool).symlink_to(executable)
        self.fake('qs', '''printf "%s\\0" "$@" >> "$LOG/qs"
[ -z "${QS_CONFIG_PATH+x}${QS_CONFIG_NAME+x}${QS_MANIFEST+x}" ] || : > "$LOG/conflicting-qs-env"
exit "$QS_STATUS"''')
        self.fake('flatpak', 'printf "%s\\0" "$@" >> "$LOG/flatpak"\nexit "$FLATPAK_STATUS"')
        self.fake('xdotool', 'exit 1')  # no visible selector
        self.fake('maim', 'printf "fake BMP" > "$4"')
        self.fake('notify-send', 'printf "%s\\0" "$@" >> "$LOG/notice"')
        self.fake('i3-msg', '''[ "$1" = -t ] || exit 2
case "$2" in
    get_version) exit 0 ;;
    get_tree) printf '%s\\n' '{"id":1,"nodes":[{"id":2,"name":"fixture","nodes":[{"id":3,"type":"con","focus":[4],"nodes":[{"id":4,"nodes":[{"id":5,"window":6,"focused":true,"rect":{"x":10,"y":20,"width":30,"height":40}}]}]}]}]}' ;;
    *) exit 2 ;;
esac''')

    def fake(self, name, body):
        path = self.bin / name
        path.write_text('#!/bin/sh\n' + body + '\n')
        path.chmod(0o700)

    def run_helper(self, relative, arg, *selector, linked=False, loose_link=False):
        file = self.root / relative
        file.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(ROOT / relative, file)
        self.target = self.shell
        if linked:
            file = self.linked / 'revenant' / relative
            self.target = self.linked / 'revenant/shell.qml'
        if loose_link:
            alias = self.scratch / file.name
            alias.symlink_to(file)
            file = alias
        return subprocess.run(['/bin/bash', str(file), arg, *selector],
                              cwd=self.scratch, env=self.env, input='\n',
                              capture_output=True, text=True, timeout=5)

    def args(self, command):
        return (self.scratch / command).read_bytes().decode().split('\0')[:-1]

    def assert_callback(self, method, *args):
        self.assertEqual(self.args('qs'), ['ipc', '--path', str(self.target), 'call', 'shell', method, *args])
        self.assertFalse((self.scratch / 'conflicting-qs-env').exists())

    def test_screenshot_hands_capture_to_exact_shell(self):
        self.env['QS_MANIFEST'] = str(self.config / 'quickshell/manifest.conf')
        result = self.run_helper('scripts/screenshot/screenshot-capture.sh', 'window', linked=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        image, = self.runtime.glob('revenant-shot-*.bmp')
        self.assertEqual(image.read_bytes(), b'fake BMP')
        self.assert_callback('screenshotSelect', str(image), '10,20,30,40', '10,20,30,40')

    def test_screenshot_failed_delivery_cleans_capture_without_fallback(self):
        self.env['QS_STATUS'] = '1'
        result = self.run_helper('scripts/screenshot/screenshot-capture.sh', 'region')
        self.assertEqual(result.returncode, 1, result.stderr)
        image = Path(self.args('qs')[-3])
        self.assertEqual(image.parent, self.runtime)
        self.assertFalse(list(self.runtime.glob('*.bmp')))
        self.assertTrue(self.args('notice')[-1].endswith("shell isn't running."))
        self.assert_callback('screenshotSelect', str(image), '10,20,30,40', '')

    def test_update_listings_without_jq(self):
        helper = 'scripts/system/sys-updates.sh'
        self.fake('flatpak', """printf '%s\n' '' 'Café "Tools"	org.example.Tools' 'No app ID'""")
        result = self.run_helper(helper, 'flatpak')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout), [
            {'name': 'Café "Tools"', 'id': 'org.example.Tools'},
            {'name': 'No app ID', 'id': ''},
        ])

        self.fake('apt-get', 'exit 0')
        self.fake('apt-mark', "printf '%s\n' held-app")
        self.fake('apt', """[ "$LC_ALL" = C ] || exit 7
        printf '%s\n' 'Listing...' \
            'held-app/stable 2.0 amd64 [upgradable from: 1.0]' \
            'example/stable 3.0 amd64 [upgradable from: 2.0]'""")
        result = self.run_helper(helper, 'check')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout), [{'name': 'example', 'current': '2.0', 'new': '3.0'}])

        self.fake('snap', """case "$1" in
            refresh) printf '%s\n' 'Name Version' 'example 3.0' ;;
            list) printf '%s\n' 'Name Version' ;;
        esac""")
        result = self.run_helper(helper, 'snap')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout), [{'name': 'example', 'current': '', 'new': '3.0'}])

    def test_update_listings_distinguish_normal_statuses_from_errors(self):
        helper = 'scripts/system/sys-updates.sh'
        self.fake('dnf', "printf '%s\n' 'sample.x86_64 2.0 updates'; exit 100")
        result = self.run_helper(helper, 'check')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout), [{'name': 'sample', 'current': '', 'new': '2.0'}])
        self.fake('dnf', 'exit 7')
        result = self.run_helper(helper, 'check')
        self.assertEqual(result.returncode, 7, result.stderr)

        self.fake('checkupdates', 'exit 2')
        result = self.run_helper(helper, 'check')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout), [])
        self.fake('checkupdates', "printf '%s\n' 'sample 1.0 -> 2.0'")
        result = self.run_helper(helper, 'check')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(result.stdout), [{'name': 'sample', 'current': '1.0', 'new': '2.0'}])

    def test_update_success_survives_failed_refresh_without_fallback(self):
        self.env['QS_STATUS'] = '1'
        result = self.run_helper('scripts/system/sys-updates.sh', 'flatpak-upgrade', loose_link=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('Update command completed.', result.stdout)
        self.assertEqual(self.args('flatpak'), ['update'])
        self.assert_callback('updatesRefresh')

    def test_update_failure_still_refreshes_exact_shell(self):
        self.env['FLATPAK_STATUS'] = '7'
        self.env['QS_CONFIG_NAME'] = 'revenant'
        result = self.run_helper('scripts/system/sys-updates.sh', 'flatpak-upgrade', linked=True)
        self.assertEqual(result.returncode, 7, result.stderr)
        self.assertIn('Update failed (exit status 7).', result.stderr)
        self.assertEqual(self.args('flatpak'), ['update'])
        self.assert_callback('updatesRefresh')

    def test_direct_helpers_do_not_search_ancestor_configs(self):
        self.shell.unlink()
        (self.root.parent / 'shell.qml').touch()
        result = self.run_helper('scripts/screenshot/screenshot-capture.sh', 'region')
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertFalse(list(self.runtime.glob('*.bmp')))
        result = self.run_helper('scripts/system/sys-updates.sh', 'flatpak-upgrade')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse((self.scratch / 'qs').exists())

    def assert_pid_callback(self, pid, method, *args):
        self.assertEqual(self.args('qs'), ['ipc', '--pid', pid, 'call', 'shell', method, *args])
        self.assertFalse((self.scratch / 'conflicting-qs-env').exists())

    def test_explicit_screenshot_without_shell_qml_cleans_failed_capture(self):
        self.shell.unlink()
        self.env.update(QS_STATUS='1', QS_CONFIG_PATH=str(self.shell),
                        QS_CONFIG_NAME='revenant', QS_MANIFEST='not-the-instance')
        pid = str(os.getpid())
        result = self.run_helper('scripts/screenshot/screenshot-capture.sh', 'region', pid, linked=True)
        self.assertEqual(result.returncode, 1, result.stderr)
        image = Path(self.args('qs')[-3])
        self.assertEqual(image.parent, self.runtime)
        self.assertFalse(image.exists())
        self.assert_pid_callback(pid, 'screenshotSelect', str(image), '10,20,30,40', '')

    def test_explicit_upgrade_without_shell_qml_preserves_exit(self):
        self.shell.unlink()
        self.env.update(QS_STATUS='1', FLATPAK_STATUS='7', QS_CONFIG_PATH=str(self.shell),
                        QS_CONFIG_NAME='revenant', QS_MANIFEST='not-the-instance')
        pid = str(os.getpid())
        result = self.run_helper('scripts/system/sys-updates.sh', 'flatpak-upgrade', pid)
        self.assertEqual(result.returncode, 7, result.stderr)
        self.assertEqual(self.args('flatpak'), ['update'])
        self.assert_pid_callback(pid, 'updatesRefresh')

    def test_upgrade_skips_refresh_if_origin_exits_during_upgrade(self):
        # The supervisor reaps the origin before the fake upgrade returns.
        with subprocess.Popen(['/bin/bash', '-c', '/bin/sleep 5 & echo "$!"; wait'],
                              stdout=subprocess.PIPE, text=True) as supervisor:
            assert supervisor.stdout is not None
            pid = supervisor.stdout.readline().strip()
            self.assertTrue(pid.isdecimal())
            self.env['ORIGIN_PID'] = pid
            self.fake('flatpak', '''kill -TERM "$ORIGIN_PID" || exit 9
while [ -e "/proc/$ORIGIN_PID/stat" ]; do /bin/sleep .01; done
exit 7''')
            result = self.run_helper('scripts/system/sys-updates.sh', 'flatpak-upgrade', pid)
        self.assertEqual(result.returncode, 7, result.stderr)
        self.assertIn('Could not refresh the originating shell.', result.stderr)
        self.assertFalse((self.scratch / 'qs').exists())

    def test_empty_and_invalid_explicit_selectors_never_fall_back(self):
        for pid in ('', '-1', '00', 'not-a-pid'):
            with self.subTest(pid=pid):
                result = self.run_helper('scripts/screenshot/screenshot-capture.sh', 'region', pid)
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse(list(self.runtime.glob('*.bmp')))
                result = self.run_helper('scripts/system/sys-updates.sh', 'flatpak-upgrade', pid)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertFalse((self.scratch / 'qs').exists())
