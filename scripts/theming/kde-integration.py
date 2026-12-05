#!/usr/bin/env python3
"""Apply a committed palette through an isolated KDE scheme lookup."""
from contextlib import ExitStack
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import runpy
import shutil
import subprocess
import sys
import uuid

HERE = Path(__file__).resolve().parent
fs = runpy.run_path(str(HERE.parent / 'shared/integration_io.py'))
hooks = runpy.run_path(str(HERE / 'theme-hooks.py'))
SLOTS = ('RevenantA', 'RevenantB')
FOLDERS = ('integrations', 'kde', 'color-schemes')
SEAL = 'user.revenant.kde.v1'


def decode(text):
    def invalid(value):
        raise ValueError(f'Invalid JSON constant: {value}')
    return json.loads(text, object_pairs_hook=fs['unique_object'], parse_constant=invalid)


def stamp_at(fd, name):
    try:
        return fs['file_stamp'](os.stat(name, dir_fd=fd, follow_symlinks=False))
    except FileNotFoundError:
        return None


def fd_id(fd):
    return fs['identity'](fd), fs['mount'](fd)


def active_scheme(config):
    try:
        stamp, raw = fs['owned_file']('kdeglobals', config)
    except FileNotFoundError:
        stamp, raw = None, b''
    if stamp_at(config, 'kdeglobals') != stamp:
        raise ValueError('kdeglobals changed while reading the active scheme.')
    general = False
    selected = None
    for line in raw.decode('utf-8-sig').split('\n'):
        line = line.strip()
        if line.startswith('['):
            general = re.fullmatch(r'\[\s*General\s*\](?:\[\$i\])?', line) is not None
        elif general and line.partition('=')[0].strip().split('[')[0] == 'ColorScheme':
            match = re.fullmatch(r'ColorScheme\s*=\s*([\w .+@()-]+)', line)
            if selected is not None or not match:
                raise ValueError('Cannot verify the ColorScheme entry in kdeglobals.')
            selected = match[1]
    return stamp, selected


def render(slot, palette):
    args = [slot]
    for role in 'bg fg comment selection red green yellow blue mauve'.split():
        value = palette.get(role) if isinstance(palette, dict) else None
        if not isinstance(value, str) or not fs['HEX'].fullmatch(value):
            raise ValueError(f'Invalid committed KDE palette role: {role}.')
        args.append(value)
    return subprocess.check_output(['bash', str(HERE / 'kde-scheme.sh'), *args], timeout=5)


def seal(folder, fd, data):
    return hashlib.sha256(repr((fs['identity'](folder), fs['identity'](fd))).encode() + data).hexdigest().encode()


def owned_slot(folder, leaf):
    try:
        proof = fs['owned_file'](leaf, folder)
    except FileNotFoundError:
        return None
    with fs['opened'](leaf, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, folder) as fd:
        if (fs['file_stamp'](os.fstat(fd)) != proof[0] or SEAL not in os.listxattr(fd)
                or os.getxattr(fd, SEAL) != seal(folder, fd, proof[1])):
            raise ValueError(f'Refusing to replace an unverified KDE slot: {leaf}.')
    return proof


def apply(logical, live_off, palette, stack):
    logical = fs['path_arg'](logical)
    root = logical.resolve(strict=True)
    config_home = logical.parent
    data_home = fs['path_arg'](os.environ.get('XDG_DATA_HOME') or str(Path.home() / '.local/share'))
    if logical != hooks['CONFIG'] or any(root.is_relative_to(other) or other.is_relative_to(root)
            for other in (hooks['ROOT'], config_home.resolve() / 'kdeglobals', (data_home / 'color-schemes').resolve())):
        raise ValueError('Use the separate Revenant Settings directory.')
    if not isinstance(live_off, list) or any(not isinstance(key, str) for key in live_off):
        raise ValueError('Invalid live theme hook settings.')
    fd = stack.enter_context(fs['opened'](root, fs['DIR']))
    info = os.fstat(fd)
    if info.st_uid != os.getuid() or info.st_mode & 0o002:
        raise ValueError('Use a user-owned Settings directory.')
    fcntl.flock(fd, fcntl.LOCK_EX)
    config = stack.enter_context(fs['opened'](config_home, os.O_RDONLY | os.O_DIRECTORY))

    def check_path(path, pinned, flags, label):
        with fs['opened'](path, flags) as current:
            if fd_id(current) != fd_id(pinned):
                raise ValueError(f'The {label} directory changed.')

    def permission():
        check_path(logical, fd, os.O_RDONLY | os.O_DIRECTORY, 'Settings')
        check_path(root, fd, fs['DIR'], 'canonical Settings')
        check_path(config_home, config, os.O_RDONLY | os.O_DIRECTORY, 'KDE config')
        settings_stamp, data = fs['owned_file']('settings.json', fd)
        doc = decode(data.decode('utf-8'))
        if doc.get('plugins', {}).get('kdeTheme') is not True:
            raise ValueError('KDE Theme is not enabled on disk.')
        disk_off = doc.get('theme', {}).get('hooksDisabled', [])
        if not isinstance(disk_off, list) or any(not isinstance(key, str) for key in disk_off):
            raise ValueError('Invalid saved theme hook settings.')
        if not ('kde' in disk_off and 'kde' in live_off) and hooks['custom_hook_enabled'](logical, 'kde'):
            raise ValueError('Disable the custom KDE hook in Settings → Shell → Plugins → Personal before using KDE Theme.')
        if stamp_at(fd, 'settings.json') != settings_stamp:
            raise ValueError('Settings changed while checking KDE permission.')

    permission()
    tool = shutil.which('plasma-apply-colorscheme')
    if not tool:
        raise ValueError('plasma-apply-colorscheme is not available.')
    active = active_scheme(config)
    slot = SLOTS[1] if active[1] == SLOTS[0] else SLOTS[0]
    data = render(slot, palette)
    folder = fd
    pinned = []
    for name in FOLDERS:
        try:
            child = fs['owned_dir'](name, folder)
        except FileNotFoundError:
            os.mkdir(name, 0o700, dir_fd=folder)
            os.fsync(folder)
            child = fs['owned_dir'](name, folder)
        stack.callback(os.close, child)
        pinned.append(child)
        folder = child

    def check_dispatch_paths():
        with ExitStack() as checks:
            current = fd
            for name, expected in zip(FOLDERS, pinned):
                current = fs['owned_dir'](name, current)
                checks.callback(os.close, current)
                if fd_id(current) != fd_id(expected):
                    raise ValueError('The KDE scheme directory changed.')
        if active_scheme(config) != active:
            raise ValueError('The active KDE scheme changed before dispatch.')
        permission()

    if active[1] in SLOTS:
        current = owned_slot(folder, active[1] + '.colors')
        if current and current[1] == render(active[1], palette):
            check_dispatch_paths()
            return dict(status='unchanged', scheme=active[1])
    leaf = slot + '.colors'
    prior = owned_slot(folder, leaf)
    if prior is None or prior[1] != data:
        stage = '.kde-recovery-' + uuid.uuid4().hex
        stage_fd = os.open(stage, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=folder)
        stage_id = fs['identity'](stage_fd)
        exchanged = False
        try:
            with os.fdopen(stage_fd, 'wb') as stream:
                stream.write(data)
                stream.flush()
                os.setxattr(stream.fileno(), SEAL, seal(folder, stream.fileno(), data))
                os.fsync(stream.fileno())
            staged = owned_slot(folder, stage)
            if staged is None or staged[0][:2] != stage_id:
                raise ValueError('The staged KDE slot changed.')
            fs['live_permission']('kde-write')
            check_dispatch_paths()
            if stamp_at(folder, leaf) != (prior[0] if prior else None) or stamp_at(folder, stage) != staged[0]:
                raise ValueError('A KDE slot changed before publication.')
            fs['rename'](stage, leaf, folder, 2 if prior else 1)
            exchanged = prior is not None
            os.fsync(folder)
            published = owned_slot(folder, leaf)
            if published is None or (published[0][:-1], published[1]) != (staged[0][:-1], data):
                raise ValueError('Could not verify the published KDE slot.')
            if exchanged:
                previous = owned_slot(folder, stage)
                if previous is None or (previous[0][:-1], previous[1]) != (prior[0][:-1], prior[1]):
                    raise ValueError('The displaced KDE slot changed during publication.')
                os.unlink(stage, dir_fd=folder)
        except (OSError, ValueError) as error:
            if exchanged:
                retained = root.joinpath(*FOLDERS, stage)
                raise ValueError(f'{error} Previous slot retained at {retained}.') from error
            raise
        finally:
            leftover = stamp_at(folder, stage)
            if not exchanged and leftover is not None and leftover[:2] == stage_id:
                os.unlink(stage, dir_fd=folder)
    else:
        published = prior

    fs['live_permission']('kde-dispatch')
    if stamp_at(folder, leaf) != published[0]:
        raise ValueError('The published KDE slot changed before dispatch.')
    check_dispatch_paths()
    # Plasma 5 and 6 locate the scheme by basename in GenericDataLocation.
    # Only this child sees Revenant's root as its user data directory.
    env = dict(os.environ, XDG_DATA_HOME=str(root / 'integrations/kde'))
    result = subprocess.run([tool, slot], env=env, stdin=subprocess.DEVNULL,
                            capture_output=True, text=True, errors='replace', timeout=30)
    check_path(config_home, config, os.O_RDONLY | os.O_DIRECTORY, 'KDE config')
    if result.returncode:
        detail = (result.stderr.strip() or result.stdout.strip())[-500:]
        raise ValueError(f'plasma-apply-colorscheme failed ({result.returncode}): {detail}')
    if active_scheme(config)[1] != slot:
        raise ValueError(f'plasma-apply-colorscheme did not select {slot} in kdeglobals.')
    return dict(status='selected', scheme=slot)


if __name__ == '__main__':
    try:
        operation, config, live_off, palette = sys.argv[1:]
        if operation != 'apply':
            raise ValueError('Expected KDE apply arguments.')
        with ExitStack() as stack:
            result = apply(config, decode(live_off), decode(palette), stack)
    except (OSError, ValueError, RuntimeError, AttributeError, TypeError, subprocess.SubprocessError) as error:
        result = dict(error=str(error))
    print(json.dumps(result))
