"""Run with system Python/Xlib, Xvfb, xsettingsd and GTK/GI on a private X server."""
import hashlib
import json
import os
from pathlib import Path
import select
import shutil
import signal
import subprocess as sp
import sys
import tempfile
import time

from Xlib import X, Xatom, display

ROOT = Path(__file__).resolve().parents[1]
WORKER = ROOT / 'scripts/theming/gtk-integration.py'
SLOTS = ('RevenantGtkA', 'RevenantGtkB')
APP = '''
import gi, sys
kind, title = sys.argv[1:]
gi.require_version('Gtk', '3.0' if kind == 'gtk3' else '4.0')
from gi.repository import GLib, Gtk
if kind == 'gtk3':
    win = Gtk.Window(title=title, default_width=240, default_height=160)
    win.show_all()
    Gtk.main()
else:
    if kind == 'adw':
        gi.require_version('Adw', '1')
        from gi.repository import Adw
        Adw.init()
        cls = Adw.Window
    else:
        Gtk.init()
        cls = Gtk.Window
    win = cls(title=title, default_width=240, default_height=160)
    win.present()
    GLib.MainLoop().run()
'''


def wait(check):
    deadline = time.monotonic() + 5
    while time.monotonic() < deadline:
        if result := check():
            return result
        time.sleep(.03)
    raise AssertionError('private X readback timed out')


def exercise(box):
    home, cfg, data = [box / name for name in ('home', 'config', 'data')]
    root, canonical = cfg / 'revenant', box / 'owned/revenant'
    themes = data / 'themes'
    base = themes / 'adw-gtk3-dark/gtk-3.0'
    for folder in (home, cfg / 'xsettingsd', cfg / 'gtk-4.0', base, canonical, box / 'runtime'):
        folder.mkdir(parents=True, mode=0o700)
    root.symlink_to(canonical)
    out = canonical / 'integrations/gtk'
    for name in SLOTS:
        (themes / name).symlink_to(out / name)
    for leaf in ('gtk.css', 'gtk-dark.css'):
        (base / leaf).write_text('window { background-color: @theme_bg_color; }\n')
    if os.environ.get('GTK_TEST_REAL_BASE'):
        shutil.copytree(os.environ['GTK_TEST_REAL_BASE'], base.parent, dirs_exist_ok=True)
    css4 = cfg / 'gtk-4.0/gtk.css'
    css4.write_text(f'@import url("{(out / "gtk4.css").as_uri()}");\n/* local CSS */\n')
    original_css4 = css4.read_bytes()
    xs = cfg / 'xsettingsd/fixture.conf'
    original = (b'# preserve\n\tNet/ThemeName  "Adwaita" # selected\nNet/IconThemeName "Adwaita"\n'
                b'Gtk/FontName "Sans 11"\nGtk/CursorThemeSize 33\nXft/Hinting 1\n')
    xs.write_bytes(original)
    xs.chmod(0o640)
    sentinel = cfg / 'settings.ini'
    sentinel.write_bytes(b'untouched\n')
    env = dict(HOME=str(home), XDG_CONFIG_HOME=str(cfg), XDG_DATA_HOME=str(data), PATH='/usr/bin:/bin',
               XDG_RUNTIME_DIR=str(box / 'runtime'), XAUTHORITY=str(box / 'no-auth'), GDK_BACKEND='x11',
               GSK_RENDERER='cairo', GTK_A11Y='none', NO_AT_BRIDGE='1', GIO_USE_VFS='local',
               DBUS_SESSION_BUS_ADDRESS='unix:path=/nonexistent', DBUS_SYSTEM_BUS_ADDRESS='unix:path=/nonexistent',
               GI_TYPELIB_PATH=os.environ.get('GI_TYPELIB_PATH', ''))
    children = []

    def launch(*args, environ=None, **options):
        child = sp.Popen(args, env=environ or env, **options)
        children.append(child)
        return child

    def start_command(op, *args, environ=None, inject=None, live_hooks=('qt', 'kde')):
        entry = ['-c', inject, str(WORKER)] if inject else [str(WORKER)]
        cmd = [sys.executable, '-B', *entry, op, str(root), json.dumps(live_hooks), *map(json.dumps, args)]
        proc = sp.Popen(cmd, env=environ or env, text=True, stdin=sp.PIPE, stdout=sp.PIPE, stderr=sp.PIPE)
        children.append(proc)
        return proc

    def reply(proc, action):
        marker = proc.stderr.readline()
        if not marker.startswith('REVENANT_GTK-'):
            return False
        proc.stdin.write(action + '\n')
        proc.stdin.flush()
        return True

    def finish(proc, answers=()):
        with proc:
            for action in answers:
                if not reply(proc, action):
                    break
            stdout, stderr = proc.communicate(timeout=10)
        assert proc.returncode == 0 and stdout, (proc.args, stderr)
        return json.loads(stdout)

    def command(op, *args, answer='gtk-stage\ngtk-reload\ngtk-signal\n', **options):
        return finish(start_command(op, *args, **options), answer.splitlines())

    settings = root / 'settings.json'

    def save(policy, hooks=('qt', 'kde')):
        settings.write_text(json.dumps({'theme': {'hooksDisabled': list(hooks)}, 'plugins': {'gtkTheme': policy}}))
        settings.chmod(0o600)

    def palette(bg):
        return dict.fromkeys('bg fg comment selection red green yellow blue mauve cyan'.split(), bg)

    def find(title):
        for window in connection.screen().root.query_tree().children:
            if window.get_wm_name() == title and window.get_attributes().map_state == X.IsViewable:
                return window
        return None

    def pixel(title, color=None, xid=None):
        def sample():
            if window := find(title):
                assert xid is None or xid == window.id
                window.configure(stack_mode=X.Above)
                connection.sync()
                rgb = '#' + window.get_image(120, 100, 1, 1, X.ZPixmap, 0xffffff).data[:3][::-1].hex()
                return rgb if color is None or rgb == color else None
        return wait(sample)

    try:
        rd, wr = os.pipe()
        launch(os.environ.get('GTK_TEST_XVFB', 'Xvfb'), '-displayfd', str(wr), '-nolisten', 'tcp',
               '-screen', '0', '640x480x24', '-noreset', pass_fds=(wr,))
        os.close(wr)
        with os.fdopen(rd) as pipe:
            assert select.select([pipe], [], [], 5)[0]
            env['DISPLAY'] = ':' + pipe.readline().strip()
        assert env['DISPLAY'][1:].isdigit()
        connection = display.Display(env['DISPLAY'])
        atom = connection.intern_atom('_XSETTINGS_S0')
        settings_atom = connection.intern_atom('_XSETTINGS_SETTINGS')
        save({'enabled': False})
        assert command('inspect', answer='')['status'] == 'blocked'
        default_conf = cfg / 'xsettingsd/xsettingsd.conf'
        default_conf.write_bytes(original)
        discovery = launch('/usr/bin/xsettingsd')
        wait(lambda: connection.get_selection_owner(atom))
        result = command('inspect', answer='')
        assert result['status'] == 'blocked' and 'absolute -c' in result['reason'], result
        discovery.terminate()
        discovery.wait(timeout=5)
        daemon = launch('/usr/bin/xsettingsd', '-c', str(xs))
        owner = wait(lambda: connection.get_selection_owner(atom)).id

        def blob():
            return bytes(connection.create_resource_object('window', owner).get_full_property(settings_atom, settings_atom).value)

        original_blob = blob()
        settings.unlink()
        assert command('inspect', answer='')['status'] == 'reviewed' and not settings.exists()
        save({'enabled': False})
        assert command('inspect', environ=dict(env, DISPLAY=f'unix/{env["DISPLAY"]}.0'), answer='')['status'] == 'reviewed'
        result = command('inspect', environ=dict(env, DISPLAY=f'localhost{env["DISPLAY"]}'), answer='')
        assert result['status'] == 'blocked' and 'local Unix' in result['reason'], result
        link = themes / SLOTS[1]
        link.unlink()
        link.symlink_to(box / 'wrong-slot')
        result = command('inspect', answer='')
        assert result['status'] == 'blocked' and str(link) in result['reason'] and not out.exists(), result
        link.unlink()
        link.symlink_to(out / SLOTS[1])
        dark = base / 'gtk-dark.css'
        contents = dark.read_bytes()
        dark.unlink()
        assert command('inspect', answer='')['status'] == 'blocked' and not out.exists()
        dark.write_bytes(contents)
        xs.write_bytes(original.replace(b'Sans 11', b'Sans 16'))
        result = command('inspect', answer='')
        assert result['status'] == 'blocked' and 'maps differ' in result['reason'] and blob() == original_blob, result
        xs.write_bytes(original)
        plan = command('inspect', answer='')
        assert plan['status'] == 'reviewed', plan
        assert not out.exists() and xs.read_bytes() == original
        assert command('publish', palette('#244362'), {'enabled': True}, answer='')['status'] == 'blocked'
        policy = plan['policy']
        collision_hook = root / 'hooks/theme.d/80-gtk.sh'
        collision_hook.parent.mkdir(parents=True)
        collision_hook.write_text('#!/bin/sh\nexit 0\n')
        collision_hook.chmod(0o700)
        save(policy)
        for result in (command('inspect', answer=''), command('publish', palette('#244362'), policy, answer=''),
                       command('inspect', live_hooks=('gtk',), answer='')):
            assert result['status'] == 'blocked' and 'custom GTK hook' in result['reason'], result
        save(policy, ('gtk', 'qt', 'kde'))
        result = command('inspect', answer='')
        assert result['status'] == 'blocked' and 'custom GTK hook' in result['reason'], result
        assert command('inspect', live_hooks=('gtk',), answer='')['status'] == 'reviewed'
        assert not out.exists() and xs.read_bytes() == original and blob() == original_blob
        collision_hook.unlink()
        save(policy)
        held = start_command('publish', palette('#244362'), policy)
        assert held.stderr.readline().strip() == 'REVENANT_GTK-STAGE_READY'
        collision_hook.write_text('#!/bin/sh\nexit 0\n')
        collision_hook.chmod(0o700)
        stdout, _ = held.communicate('gtk-stage\n', timeout=5)
        result = json.loads(stdout)
        assert result['status'] == 'blocked' and 'custom GTK hook' in result['reason'], result
        assert not out.exists() and xs.read_bytes() == original and blob() == original_blob
        collision_hook.unlink()
        print('GTK review without a synthetic disable; actual gtk hook blocked with either policy enabled and at staging.')
        settings.write_text(settings.read_text().replace('"gtkTheme":', '"gtkTheme": {"enabled": false}, "gtkTheme":'))
        assert command('publish', palette('#244362'), policy, answer='')['status'] == 'blocked' and not out.exists()
        save(dict(policy, enabled=1))
        result = command('publish', palette('#244362'), policy)
        assert result['status'] == 'blocked' and 'Invalid saved GTK policy' in result['reason'] and not out.exists(), result
        save(policy)
        collision = out / SLOTS[1] / 'gtk-3.0/gtk.css'
        collision.parent.mkdir(mode=0o700, parents=True)
        collision.write_bytes(b'foreign CSS')
        result = command('publish', palette('#244362'), policy, answer='')
        assert result['status'] == 'blocked' and collision.read_bytes() == b'foreign CSS' and xs.read_bytes() == original, result
        shutil.rmtree(out.parent)

        injection = '''
import json, os, runpy, stat, sys
true_fsync = os.fsync
def fail_second_slot_file(fd):
    path = os.readlink(f'/proc/self/fd/{fd}')
    if stat.S_ISDIR(os.fstat(fd).st_mode) and path.endswith('RevenantGtkA/gtk-3.0') \\
            and os.path.exists(path + '/gtk-dark.css') and not getattr(fail_second_slot_file, 'failed', False):
        fail_second_slot_file.failed = True
        raise OSError('injected second-slot directory fsync failure')
    return true_fsync(fd)
os.fsync = fail_second_slot_file
worker = runpy.run_path(sys.argv[1])
print(json.dumps(worker['main'](sys.argv[2:])))
'''
        result = command('publish', palette('#244362'), policy, answer='gtk-stage', inject=injection)
        assert result['status'] == 'blocked' and 'injected' in result['reason'] and not result['rollback'], result
        assert len(result['recovery']) == 2 and all(Path(p).is_file() for p in result['recovery'])
        assert not list(out.glob('**/gtk*.css')) and xs.read_bytes() == original and blob() == original_blob

        first = command('publish', palette('#244362'), policy)
        assert first['status'] == 'published', first
        launch(sys.executable, '-c', APP, 'gtk3', 'same-gtk3')
        xid = wait(lambda: find('same-gtk3')).id
        assert pixel('same-gtk3', '#244362', xid)
        launch(sys.executable, '-c', APP, 'adw', 'old-adw')
        launch(sys.executable, '-c', APP, 'gtk4', 'old-gtk4')
        assert pixel('old-adw', '#244362')
        plain = pixel('old-gtk4')
        assert plain != '#244362'
        first_config = xs.read_bytes()
        first_blob = blob()
        imported = out / 'gtk4.css'
        first_import = imported.read_bytes()
        # Stop the worker at final consent, then exercise xsettingsd's own reload.
        records = set(xs.parent.glob('.revenant-gtk-recovery-*.json'))
        held = start_command('publish', palette('#355d29'), policy)
        assert reply(held, 'gtk-stage') and reply(held, 'gtk-reload')
        assert held.stderr.readline().strip() == 'REVENANT_GTK-SIGNAL_READY'
        held.terminate()
        stdout, _ = held.communicate(timeout=5)
        assert held.returncode == -signal.SIGTERM and not stdout
        daemon.send_signal(signal.SIGHUP)
        assert wait(lambda: blob()[:8] != first_blob[:8])
        # On an unchanged reload only the global serial advances.
        actual = (xs.read_bytes(), connection.get_selection_owner(atom).id, blob()[8:])
        assert actual == (first_config, owner, first_blob[8:]), (xs.read_bytes(), blob())
        assert pixel('same-gtk3', '#244362', xid)
        launch(sys.executable, '-c', APP, 'adw', 'interrupted-adw')
        import_unchanged = imported.read_bytes() == first_import
        fresh = pixel('interrupted-adw', '#244362' if import_unchanged else '#355d29')
        assert (import_unchanged, fresh) == (True, '#244362'), (import_unchanged, fresh)
        assert css4.read_bytes() == original_css4
        (record_path,) = set(xs.parent.glob('.revenant-gtk-recovery-*.json')) - records
        record = json.loads(record_path.read_text())
        proposed = Path(record['recovery'])
        assert proposed.read_bytes() == first_config.replace(b'"RevenantGtkA"', b'"RevenantGtkB"')
        assert record['before']['inode'] == xs.stat().st_ino and record['after']['inode'] == proposed.stat().st_ino
        print(f'Pre-approval interruption preserved exact imported bytes; fresh libadwaita: {fresh}.')
        first_blob = blob()

        # Hold a writer before final consent, while a second caller queues.
        held = start_command('publish', palette('#355d29'), policy)
        assert reply(held, 'gtk-stage') and reply(held, 'gtk-reload')
        assert held.stderr.readline().strip() == 'REVENANT_GTK-SIGNAL_READY'
        assert xs.read_bytes() == first_config and blob() == first_blob
        waiting = start_command('publish', palette('#613524'), policy)
        assert not select.select([waiting.stderr, waiting.stdout], [], [], .2)[0]
        save({'enabled': False})
        held.stdin.write('cancel\n')
        held.stdin.flush()
        result = finish(held)
        assert result['status'] == 'blocked' and 'permission was withdrawn' in result['reason'] and not result['rollback'], result
        assert finish(waiting)['status'] == 'blocked'
        assert xs.read_bytes() == first_config and blob() == first_blob and pixel('same-gtk3', '#244362', xid)
        assert all(Path(path).is_file() for path in result['recovery'])
        save(policy)

        # An editor need not honor Revenant's lock. Replace either exchange
        # operand after READY, including a byte-identical replacement stage.
        import_inode = imported.stat().st_ino
        for operand in ('target', 'stage'):
            records = set(xs.parent.glob('.revenant-gtk-recovery-*.json'))
            held = start_command('publish', palette('#355d29'), policy)
            assert reply(held, 'gtk-stage') and reply(held, 'gtk-reload')
            assert held.stderr.readline().strip() == 'REVENANT_GTK-SIGNAL_READY'
            (record_path,) = set(xs.parent.glob('.revenant-gtk-recovery-*.json')) - records
            record = json.loads(record_path.read_text())
            proposed = Path(record['recovery'])
            before = (xs.read_bytes(), xs.stat().st_ino)
            after = (proposed.read_bytes(), proposed.stat().st_ino)
            assert before == (first_config, record['before']['inode'])
            assert after == (first_config.replace(b'"RevenantGtkA"', b'"RevenantGtkB"'), record['after']['inode'])
            edited = xs if operand == 'target' else proposed
            editor = xs.with_suffix('.editor')
            editor_bytes = first_config + b'# saved by editor\n' if operand == 'target' else after[0]
            editor.write_bytes(editor_bytes)
            editor.chmod(0o640)
            replacement = (editor_bytes, editor.stat().st_ino)
            editor.replace(edited)
            held.stdin.write('gtk-signal\n')
            held.stdin.flush()
            result = finish(held)
            expected = (replacement, after) if operand == 'target' else (before, replacement)
            actual = ((xs.read_bytes(), xs.stat().st_ino), (proposed.read_bytes(), proposed.stat().st_ino))
            assert actual == expected, (operand, result, expected, actual)
            assert result['status'] == 'blocked' and not result['rollback'], result
            assert f'{operand.capitalize()} changed before publication' in result['reason'], result
            assert (imported.read_bytes(), imported.stat().st_ino) == (first_import, import_inode)
            assert blob() == first_blob and css4.read_bytes() == original_css4
            if operand == 'target':
                xs.write_bytes(first_config)  # restore only the fixture for the next publication
        print('READY-boundary target and stage replacements blocked; exact bytes and inodes preserved.')

        # Die immediately after the real exchange, before Python records it in
        # memory or can send a signal or stdout reply.
        interrupt_exchange = '''
import os, runpy, sys
worker = runpy.run_path(sys.argv[1])
rename = worker['fs']['rename']
def stop_after_exchange(old, new, parent, flags):
    rename(old, new, parent, flags)
    if new == 'fixture.conf' and flags == 2:
        os._exit(91)
worker['fs']['rename'] = stop_after_exchange
worker['main'](sys.argv[2:])
'''
        records = set(xs.parent.glob('.revenant-gtk-recovery-*.json'))
        with start_command('publish', palette('#355d29'), policy, inject=interrupt_exchange) as held:
            assert reply(held, 'gtk-stage') and reply(held, 'gtk-reload') and reply(held, 'gtk-signal')
            stdout, _ = held.communicate(timeout=5)
            assert held.returncode == 91 and not stdout
        (record_path,) = set(xs.parent.glob('.revenant-gtk-recovery-*.json')) - records
        record = json.loads(record_path.read_text())
        backup = Path(record['recovery'])
        assert record['target'] == str(xs) and backup == record_path.with_suffix('')
        after = first_config.replace(b'"RevenantGtkA"', b'"RevenantGtkB"')
        for side, path, expected in [('before', backup, first_config), ('after', xs, after)]:
            info = path.stat()
            assert path.read_bytes() == expected and info.st_mode & 0o777 == 0o640
            assert record[side] == {'sha256': hashlib.sha256(expected).hexdigest(), 'inode': info.st_ino,
                                    'device': info.st_dev, 'mode': 0o640}
        assert blob() == first_blob and pixel('same-gtk3', '#244362', xid) and imported.read_bytes() == first_import
        result = command('inspect', answer='')
        assert result['status'] == 'blocked' and 'maps differ' in result['reason'], result
        restored = xs.with_suffix('.restored')
        shutil.copy2(backup, restored)
        restored.replace(xs)
        daemon.send_signal(signal.SIGHUP)
        wait(lambda: blob()[:8] != first_blob[:8])
        assert xs.read_bytes() == first_config and blob()[8:] == first_blob[8:]
        assert connection.get_selection_owner(atom).id == owner and pixel('same-gtk3', '#244362', xid)
        assert command('inspect', answer='')['status'] == 'reviewed'
        print('Final-consent SIGTERM left config/selection unchanged; post-exchange death was recoverable without stdout.')

        native_during_exchange = '''
import json, os, runpy, signal, sys
worker = runpy.run_path(sys.argv[1])
integration = worker['Integration']
exchange = integration.exchange
def reload_before_worker_signal(self, item):
    exchange(self, item)
    if item[0] == self.config:
        os.kill(self.provider.pid, signal.SIGHUP)
        self.provider.wait(self.serial, worker['config_values'](self.config.read_bytes())[0])
integration.exchange = reload_before_worker_signal
print(json.dumps(worker['main'](sys.argv[2:])))
'''
        result = command('publish', palette('#355d29'), policy, inject=native_during_exchange)
        assert result['status'] == 'blocked' and 'active map changed at activation' in result['reason'], result
        assert not result['rollback'] and xs.read_bytes() == first_config
        assert imported.read_bytes() == first_import
        assert connection.get_selection_owner(atom).id == owner and pixel('same-gtk3', '#244362', xid)
        assert command('inspect', answer='')['status'] == 'reviewed'

        readback_failure = '''
import json, runpy, sys
worker = runpy.run_path(sys.argv[1])
provider = worker['Provider']
real_wait = provider.wait
def fail_activation(self, serial, expected):
    real_wait(self, serial, expected)
    if not getattr(self, 'failed', False):
        self.failed = True
        raise ValueError('injected failed provider readback')
provider.wait = fail_activation
print(json.dumps(worker['main'](sys.argv[2:])))
'''
        result = command('publish', palette('#355d29'), policy, inject=readback_failure)
        assert result['status'] == 'blocked' and 'injected failed provider' in result['reason'] and not result['rollback'], result
        assert xs.read_bytes() == first_config and pixel('same-gtk3', '#244362', xid)
        assert imported.read_bytes() == first_import
        assert connection.get_selection_owner(atom).id == owner
        second = command('publish', palette('#613524'), policy)
        assert second['status'] == 'published', second
        assert pixel('same-gtk3', '#613524', xid)
        assert pixel('old-adw') == '#244362'
        assert connection.get_selection_owner(atom).id == owner and daemon.poll() is None
        assert xs.read_bytes() == original.replace(b'"Adwaita" # selected', b'"RevenantGtkB" # selected')
        assert xs.stat().st_mode & 0o777 == 0o640
        assert css4.read_bytes() == original_css4 and sentinel.read_bytes() == b'untouched\n'
        launch(sys.executable, '-c', APP, 'adw', 'new-adw')
        launch(sys.executable, '-c', APP, 'gtk4', 'new-gtk4')
        assert pixel('new-adw', '#613524') and pixel('new-gtk4') == plain
        assert command('publish', palette('#613524'), policy, answer='')['status'] == 'unchanged'
        # A late user CSS definition keeps precedence over either GTK3 slot.
        user3 = cfg / 'gtk-3.0/gtk.css'
        user3.parent.mkdir()
        user3.write_text('@define-color theme_bg_color #9c2353;\n@define-color window_bg_color #9c2353;\n')
        launch(sys.executable, '-c', APP, 'gtk3', 'override')
        assert pixel('override', '#9c2353')
        assert command('publish', palette('#355d29'), policy)['status'] == 'published'
        assert pixel('override', '#9c2353') and pixel('same-gtk3', '#355d29', xid)

        active_config, active_blob = xs.read_bytes(), blob()
        kept_edit = active_config + b'# a late edit through the displaced descriptor\n'
        late_edit = '''
import json, os, runpy, sys
worker = runpy.run_path(sys.argv[1])
rename = worker['fs']['rename']
def edit_displaced(old, new, parent, flags):
    if new != 'fixture.conf' or flags != 2:
        return rename(old, new, parent, flags)
    fd = os.open(new, os.O_WRONLY | os.O_APPEND, dir_fd=parent)
    try:
        rename(old, new, parent, flags)
        os.write(fd, b'# a late edit through the displaced descriptor\\n')
        os.fsync(fd)
    finally:
        os.close(fd)
worker['fs']['rename'] = edit_displaced
print(json.dumps(worker['main'](sys.argv[2:])))
'''
        result = command('publish', palette('#885566'), policy, inject=late_edit)
        assert result['status'] == 'partial' and result['rollback'], result
        (record_path,) = [Path(path) for path in result['recovery'] if path.endswith('.json')]
        record = json.loads(record_path.read_text())
        assert record['target'] == str(xs) and record['recovery'] in result['recovery']
        assert Path(record['recovery']).read_bytes() == kept_edit
        assert xs.read_bytes() == active_config.replace(b'"RevenantGtkA"', b'"RevenantGtkB"')
        assert blob() == active_blob and pixel('same-gtk3', '#355d29', xid)
        xs.write_bytes(active_config)  # repair only this disposable fixture before checking the Loader

        # Check both external runner entry points with a same-ID override,
        # without invoking any original desktop hook.
        hooks = root / 'hooks/theme.d'
        hooks.mkdir(parents=True, exist_ok=True)
        legacy_log, other_log = home / 'legacy.log', home / 'other.log'
        for script, log in [('80-gtk.sh', legacy_log), ('90-control.sh', other_log)]:
            path = hooks / script
            path.write_text(f'#!/bin/sh\nprintf x >> "{log}"\n')
            path.chmod(0o700)
        user_themes = root / 'themes'
        user_themes.mkdir()
        for slug, bg in [('gtk-before-save', '#112233'), ('gtk-superseded', '#bb2211'), ('gtk-queued', '#cc00ee'),
                         ('gtk-approved', '#665544'), ('gtk-record-held', '#446688'), ('gtk-after-off', '#2200ee')]:
            (user_themes / f'{slug}.json').write_text(json.dumps({'meta': {'name': slug}, 'palette': palette(bg[1:])}))
        scripts = ROOT / 'scripts/theming'
        args = ['Fixture', *(['aabbcc'] * 10)]
        off = ('qt', 'kde')
        save({'enabled': False}, off)
        sp.run([str(scripts / 'apply-theme.sh'), *args], env=env, check=True)
        assert legacy_log.read_bytes() == other_log.read_bytes() == b'x'
        save(policy, off)
        sp.run([str(scripts / 'apply-theme.sh'), *args], env=env, check=True)
        assert legacy_log.read_bytes() == b'x' and other_log.read_bytes() == b'xx'
        save({'enabled': False}, ('gtk', *off))
        stale = dict(env, REVENANT_HOOKS_DISABLED=json.dumps(off))
        sp.run([str(scripts / 'apply-theme-externals.sh'), 'gtk-approved'], env=stale, check=True)
        assert legacy_log.read_bytes() == b'x' and other_log.read_bytes() == b'xxx'
        (hooks / '80-gtk.sh').unlink()

        if os.environ.get('GTK_TEST_QS'):
            save({'enabled': False}, off)
            shell = box / 'fixture/revenant'
            shell.mkdir(parents=True)
            for name in ('assets', 'components', 'lib', 'panels', 'plugins', 'scripts', 'services', 'widgets'):
                shutil.copytree(ROOT / name, shell / name)
            shutil.copy(ROOT / 'tests/fixtures/gtk-theme/approval.qml', shell / 'shell.qml')
            state = box / 'state/revenant'
            state.mkdir(parents=True)
            (state / 'current').write_text('gtk-before-save')
            bin_dir = box / 'bin'
            bin_dir.mkdir()
            wrapper = bin_dir / 'python3'
            delay = ROOT / 'tests/fixtures/gtk-theme/delay.py'
            wrapper.write_text(f'''#!/bin/sh
if [ "${{1-}}" = -B ] && [ "${{3-}}" = publish ]; then
    case "$2" in */gtk-integration.py) shift; exec "{sys.executable}" -B "{delay}" "$@";; esac
fi
exec "{sys.executable}" "$@"
''')
            wrapper.chmod(0o700)
            # Quickshell's IPC socket must fit sockaddr_un. This test runs in
            # the caller's private /tmp mount, not the host runtime directory.
            with tempfile.TemporaryDirectory(prefix='rvgtk-', dir='/tmp') as runtime:
                fixture_env = dict(env, I3SHELL_TEST='1', XDG_RUNTIME_DIR=runtime, QT_QPA_PLATFORM='offscreen',
                                   QT_QUICK_BACKEND='software', XDG_STATE_HOME=str(state.parent),
                                   DBUS_SESSION_BUS_ADDRESS='', PATH=f'{bin_dir}:/usr/bin:/bin')
                proc = launch('dbus-run-session', '--', 'qs', '-p', str(shell), stdout=sp.PIPE,
                              stderr=sp.STDOUT, text=True, start_new_session=True, environ=fixture_env)
                lines = []
                try:
                    while True:
                        line = proc.stdout.readline()
                        lines.append(line)
                        if not line or 'RESULT:' in line:
                            break
                    assert 'RESULT: all GTK Settings approval tests passed' in ''.join(lines), ''.join(lines)
                finally:
                    os.killpg(proc.pid, 15)
                    proc.wait(timeout=5)
            saved = json.loads(settings.read_text())
            assert saved['plugins']['gtkTheme'] == {'enabled': False}
            assert saved['theme']['hooksDisabled'] == list(off)
            assert pixel('same-gtk3', '#665544', xid) and css4.read_bytes() == original_css4
            launch(sys.executable, '-c', APP, 'adw', 'opted-out-adw')
            assert pixel('opted-out-adw', '#665544')
            assert legacy_log.read_bytes() == b'x'
            assert (home / 'gtk-attempts').read_text().splitlines() == ['#bb2211', '#665544', '#446688']
            assert imported.read_bytes() == (home / 'gtk-import-before-opt-out').read_bytes()
            record = json.loads(Path((home / 'gtk-record-held').read_text()).read_text())
            proposed = Path(record['recovery'])
            assert record['before']['inode'] == xs.stat().st_ino
            assert record['after']['inode'] == proposed.stat().st_ino
            assert record['before']['sha256'] == hashlib.sha256(xs.read_bytes()).hexdigest()
            assert record['after']['sha256'] == hashlib.sha256(proposed.read_bytes()).hexdigest()
            print(next(line.strip() for line in lines if 'GTK fixture: Blocked:' in line))
            print('Real Settings Loader: saved opt-in at release, then persisted opt-out; provider and import preserved.')

        # Copying _NET_WM_PID isn't enough to authorize a foreign X client.
        daemon.terminate()
        daemon.wait(timeout=5)
        decoy = connection.screen().root.create_window(0, 0, 1, 1, 0, X.CopyFromParent)
        decoy.change_property(connection.intern_atom('_NET_WM_PID'), Xatom.CARDINAL, 32, [daemon.pid])
        decoy.set_selection_owner(atom, X.CurrentTime)
        connection.sync()
        result = command('inspect', answer='')
        assert result['status'] == 'blocked' and 'not a trusted system xsettingsd' in result['reason'], result
        print(f'GTK3 same XID {xid:#x}: #244362 → #613524; libadwaita old/new differ; GTK4 unchanged: {plain}')
        print('Verified provider/path boundaries, sealed-output collision, rollback, retained late edit, competing caller and revocation.')
    finally:
        for proc in reversed(children):
            if proc.poll() is None:
                proc.terminate()
            proc.wait(timeout=5)


if __name__ == '__main__':
    with tempfile.TemporaryDirectory(prefix='gtk-publication-') as directory:
        exercise(Path(directory))
