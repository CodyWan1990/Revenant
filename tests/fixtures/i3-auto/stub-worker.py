"""Exercise the QML request/response flow without touching i3."""
import hashlib
import json
import os
from pathlib import Path
import runpy
import shutil
import sys
import time

home = Path.home()
operation, config, main, pin, palette, token, *extra = sys.argv[1:]
if operation in ('auto-publish', 'reload'):
    with (home / 'i3-jobs').open('a') as log:
        print(operation, file=log)
if operation in ('review-hub', 'confirm-hub'):
    settings_file = Path(config) / 'settings.json'
    settings = settings_file.read_bytes()
    policy = json.loads(settings).get('plugins', {}).get('i3Settings', {}).get('integration', {})
    digest = hashlib.sha256(settings).hexdigest()
    main = str(home / 'i3-fake/config')
    with (home / 'reviews').open('a') as log:
        log.write(operation + '\n')
    if (home / 'review-blocked').exists():
        print(json.dumps({'error': 'No loaded Revenant include hub.'}))
        sys.exit(1)
    if policy.get('reload') is True:
        print(json.dumps({'status': 'active'}))
    elif operation == 'review-hub':
        print(json.dumps(dict(status='hub-reviewed', token=digest, config=main, loaded=main,
                              root=config, colors=str(Path(config) / 'integrations/i3/colors.config'))))
    elif token != digest:
        print(json.dumps({'error': 'The i3 approval plan changed; review again.'}))
        sys.exit(1)
    else:
        approval = policy.get('approval', dict(version=1, main=main, pin='', id='a' * 32, fingerprint='b' * 64))
        reload = dict(version=1, id='c' * 32, publishId=approval['id'], fingerprint=approval['fingerprint'])
        info = settings_file.stat()
        print(json.dumps(dict(status='hub-confirmed', settingsDigest=f'{info.st_dev}:{info.st_ino}:{digest}',
                              integration=dict(publish=True, approval=approval, reload=True, reloadApproval=reload))))
elif operation != 'auto-publish':
    sys.exit(f'Unexpected operation: {operation}')


def reload_fixture(reload_id):
    reload = runpy.run_path(Path(__file__).with_name('real-integration.py'))['Integration'].reload
    before = main, [], ['old']
    graph_checks = 0

    def sandbox_check(*args, **kwargs):
        nonlocal graph_checks
        graph_checks += 1
        if graph_checks == 2:
            with (home / 'reload-final-graph').open('a') as log:
                log.write(palette + '\n')
            while (home / 'reload-control').read_text().strip() == 'hold':
                time.sleep(0.02)
        return []

    class SessionFixture:
        # Run the production reload sequence against a private stand-in for i3.
        graph = []
        graph_stamps = [(main, (None, 'new'))]

        def check_approval(self, reload_id):
            settings = json.loads((Path(config) / 'settings.json').read_text())
            if settings['plugins']['i3Settings']['integration']['reload'] is not True:
                raise ValueError('Fixture: durable reload permission is off')


        def recheck(self):
            pass

        def loaded(self, conn, *, exact_colors):
            return (main, [], ['new']) if exact_colors else before

    def ipc(conn, kind, payload):
        assert (kind, payload) == (0, b'reload')
        with (home / 'reload-dispatch').open('a') as log:
            log.write(palette + '\n')
        return [{'success': True}]

    reload.__globals__.update(display_socket=lambda: 'endpoint', sandbox_check=sandbox_check,
                              ipc=ipc, reload_target=lambda *args: {})
    fixture = SessionFixture()
    fixture.main = Path(main)
    return reload(fixture, (None, 'endpoint', (0, 'fixture')), before, {}, reload_id)


if operation == 'auto-publish':
    with (home / 'attempts').open('a') as log:
        log.write(palette + '\n')
    control = home / 'publish-control'
    while control.read_text().strip() == 'hold':
        time.sleep(0.02)
    if control.read_text().strip() == 'stale-pin':
        root = Path(config)
        retarget = home / 'other-stow/.config' / root.name
        shutil.copytree(root.resolve(), retarget)
        link = root.with_name('cfg-replacement')
        link.symlink_to(retarget)
        link.replace(root)
        os.execv(sys.executable, [sys.executable, '-B', str(Path(__file__).with_name('real-integration.py')),
                                  *sys.argv[1:]])
    settings = json.loads((Path(config) / 'settings.json').read_text())
    plugin = settings.get('plugins', {}).get('i3Settings', {})
    if not plugin.get('integration', {}).get('publish') or plugin.get('enabled', True) is not True:
        print(json.dumps({'error': 'Fixture: opt-in not saved'}))
        sys.exit(1)
    print('REVENANT_PUBLISH_READY', file=sys.stderr, flush=True)
    if sys.stdin.readline() != 'publish\n':
        print(json.dumps({'error': 'Fixture: live publish permission withdrawn'}))
        sys.exit(1)
    if control.read_text().strip() == 'contended':
        print(json.dumps({'error': 'Another i3 integration write is in progress.'}))
        sys.exit(1)
    if control.read_text().strip() == 'rolled-back':
        recovery = home / 'retained palette #2'
        recovery.write_text(palette)
        print(json.dumps({'error': 'Publication refused and the displaced entry restored: fixture sync failed.',
                          'recovery': str(recovery)}))
        sys.exit(1)
    if control.read_text().strip() == 'wrong-result':
        print(json.dumps({'status': 'verified', 'action': ''}))
    elif control.read_text().strip() == 'noop':
        print(json.dumps({'status': 'unchanged', 'action': ''}))
    else:
        saved = home / 'saved-palette'
        recovery = home / 'previous-colours'
        if saved.exists():
            recovery.write_bytes(saved.read_bytes())
        saved.write_text(palette)
        result = {'status': 'published', 'action': '', 'recovery': str(recovery)}
        if extra:
            try:
                result['reloaded'] = reload_fixture(extra[0])
            except ValueError as error:
                result['reloadError'] = str(error)
        print(json.dumps(result))
