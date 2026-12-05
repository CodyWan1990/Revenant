"""Stage real worker approvals; substitute only the live i3 session in QML."""
from contextlib import contextmanager
import fcntl
import json
import os
from pathlib import Path
import runpy
import sys
import time


home = Path.home()
path, action, *args = sys.argv[1:]
worker = runpy.run_path(path)


def wait_until(predicate):
    deadline = time.monotonic() + 8
    while not predicate():
        if time.monotonic() >= deadline:
            raise RuntimeError('Publication fixture synchronization timed out')
        time.sleep(.02)


def stage(root, main):
    args = (root, '', '', 'null')
    plan = worker['run']('plan', *args, '')
    worker['run']('create', *args, plan['token'])
    Path(main).write_text('font pango:monospace 8\n' + plan['include'] + '\n')
    palette = dict.fromkeys(('bg', 'fg', 'selection', 'blue', 'red'), '#abcdef')
    approval = worker['run']('plan', root, main, '', json.dumps(palette), '')['approval']
    settings = Path(root) / 'settings.json'
    record = dict(theme=dict(hooksDisabled=['gtk', 'qt', 'kde']),
                  plugins=dict(i3Settings=dict(enabled=True, integration=dict(publish=True, approval=approval))))
    settings.write_text(json.dumps(record))
    settings.chmod(0o600)
    kitty = runpy.run_path(str(Path(path).parents[1] / 'theming/kitty-integration.py'))
    prepared = kitty['main'](['enable', root, '[]'])
    assert prepared['status'] == 'prepared', prepared
    record['plugins']['kittyTheme'] = prepared['policy']
    settings.write_text(json.dumps(record))


if action == 'stage':
    stage(*args)
elif Path(path).name == 'kitty-integration.py':
    mode = (home / 'publication-mode').read_text().strip()
    if mode == 'projection':
        wait_until((home / 'i3-done').exists)
    else:
        flock = fcntl.flock

        def hold(fd, flags):
            flock(fd, flags)
            (home / f'{mode}-kitty-locked').touch()
            wait_until(lambda: (home / 'publication-mode').read_text().strip() != mode)

        fcntl.flock = hold
    print(json.dumps(worker['main']([action, *args])))
else:
    if action == 'reload':
        (home / 'unexpected-reload').write_text('ready')
        raise SystemExit('This fixture granted only publication')
    mode = (home / 'publication-mode').read_text().strip()
    if mode != 'projection':
        wait_until((home / f'{mode}-kitty-locked').exists)
        flock = fcntl.flock

        def mark(fd, flags):
            (home / f'{mode}-i3-at-lock').write_text('ready')
            return flock(fd, flags)

        fcntl.flock = mark
    with (home / 'i3-payloads').open('a') as log:
        print(args[3], file=log)

    @contextmanager
    def session():
        yield None, 'fixture-endpoint', (0,)

    cls = worker['Integration']
    cls.session = staticmethod(session)
    cls.loaded = lambda *args, **kwargs: 'unchanged fixture session'
    worker['run'].__globals__.update(display_socket=lambda: 'fixture-endpoint', peer_environment=lambda pid: {})
    try:
        print(json.dumps(worker['run'](action, *args)))
    except (OSError, ValueError, RuntimeError) as error:
        print(json.dumps({'error': str(error)}))
        raise SystemExit(1)
    finally:
        (home / 'i3-done').touch()
