#!/usr/bin/env python3
"""Publish a Qt palette and notify compatible qtct directories."""
from contextlib import ExitStack, contextmanager
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import runpy
import stat
import sys
import time
import uuid

HERE = Path(__file__).resolve().parent
fs = runpy.run_path(str(HERE.parent / 'shared/integration_io.py'))
hooks = runpy.run_path(str(HERE / 'theme-hooks.py'))
LEAF = 'palette.conf'
SEAL = 'user.revenant.qt.v1'
PROVIDERS = ('qt5ct', 'qt6ct')
ACTIVE = 'fg selection fg comment bg comment fg fg fg bg bg black blue bg blue mauve selection bg selection fg comment blue'.split()
DISABLED = 'comment selection fg comment bg comment comment fg comment bg bg black selection comment blue mauve selection bg selection fg comment blue'.split()


def enabled(value):
    return value is True or (isinstance(value, dict) and value.keys() == {'enabled', 'token'}
                             and value['enabled'] is True and isinstance(value['token'], str)
                             and re.fullmatch(r'[a-f0-9]{64}', value['token']) is not None)


def digest(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True).encode()).hexdigest()


def decode(data):
    def invalid(value):
        raise ValueError(f'Invalid JSON constant: {value}')
    return json.loads(data, object_pairs_hook=fs['unique_object'], parse_constant=invalid)


def render_palette(palette):
    values = {'black': '#000000'}
    for role in set(ACTIVE + DISABLED) - values.keys():
        value = palette.get(role) if isinstance(palette, dict) else None
        if not isinstance(value, str) or not re.fullmatch(r'#?[0-9a-fA-F]{6}', value):
            raise ValueError(f'Invalid committed Qt palette role: {role}.')
        values[role] = '#' + value.lstrip('#').lower()
    return ('[ColorScheme]\n' + ''.join(f'{group}_colors=' + ', '.join(values[role] for role in roles) + '\n'
            for group, roles in (('active', ACTIVE), ('disabled', DISABLED), ('inactive', ACTIVE)))).encode('ascii')


def appearance(data):
    # Read only literal QSettings INI keys and values. Reject spellings that
    # require QSettings decoding (e.g. percent-encoded or escaped keys).
    groups = {}
    current = groups.setdefault('General', {})
    for line in data.decode('utf-8-sig').split('\n'):
        if '\r' in line.removesuffix('\r') or '\x00' in line:
            raise ValueError('Unsupported Qt provider config line ending.')
        line = line.strip(' \t\r')
        if not line or line.startswith(';'):
            continue
        # QSettings can continue lines inside quotes or after a backslash.
        # Do not mistake embedded text for an effective section or setting.
        unescaped = re.sub(r'\\.', '', line)
        if unescaped.count('"') % 2 or unescaped.endswith('\\'):
            raise ValueError('Unsupported multiline Qt provider setting.')
        if line.startswith('#'):
            continue
        if match := re.fullmatch(r'\[([A-Za-z0-9_ -]+)\]', line):
            current = groups.setdefault(match[1].strip(), {})
            continue
        key, sep, value = line.partition('=')
        key = key.strip(' \t')
        if not sep or not re.fullmatch(r'[A-Za-z0-9_. -]+', key) or key in current:
            raise ValueError('Unsupported or duplicate Qt provider config key.')
        current[key] = value.strip(' \t')
    return groups.get('Appearance', {})


def off_list(value):
    if not isinstance(value, list) or any(not isinstance(key, str) for key in value):
        raise ValueError('Invalid theme hook settings.')
    return value


def fd_id(fd):
    return (*fs['identity'](fd), fs['mount'](fd))


class Integration:
    def __init__(self, root, live_hooks, stack):
        self.root = fs['path_arg'](str(root))
        self.canonical = self.root.resolve(strict=True)
        self.output = self.root / 'integrations/qt' / LEAF
        if self.root != hooks['CONFIG']:
            raise ValueError('The Settings path does not match the theme hook runner.')
        if not re.fullmatch(r'[\w./ +@-]+', str(self.output), re.ASCII):
            raise ValueError('The palette path cannot be expressed as a literal Qt config value.')
        for other in (hooks['ROOT'], *(self.root.parent / name for name in PROVIDERS)):
            other = other.resolve()
            if self.canonical.is_relative_to(other) or other.is_relative_to(self.canonical):
                raise ValueError('Settings must not overlap the shell or a Qt provider directory.')
        self.live_hooks = off_list(live_hooks)
        self.fd = stack.enter_context(fs['opened'](self.canonical, fs['DIR']))
        info = os.fstat(self.fd)
        if info.st_uid != os.getuid() or info.st_mode & 0o002:
            raise ValueError('Use a user-owned Settings directory.')
        fcntl.flock(self.fd, fcntl.LOCK_EX)
        self.check_root()
        self.pin = [str(self.root), str(self.canonical), fs['link_chain'](self.root), fs['identity'](self.fd)]
        self.recovery = []

    def check_root(self):
        with fs['opened'](self.root, os.O_RDONLY | os.O_DIRECTORY) as current:
            if self.root.resolve(strict=True) != self.canonical or fd_id(current) != fd_id(self.fd):
                raise ValueError('The Settings directory changed.')

    def check_custom_hook(self, disk_off):
        if not ('qt' in self.live_hooks and 'qt' in disk_off) and hooks['custom_hook_enabled'](self.root, 'qt'):
            raise ValueError('Disable the custom Qt hook in Settings → Shell → Plugins → Personal before using Qt Theme.')

    def settings(self):
        self.check_root()
        try:
            stamp, data = fs['owned_file']('settings.json', self.fd)
            doc = decode(data.decode('utf-8'))
        except FileNotFoundError:
            stamp, doc = None, {}
        if not isinstance(doc, dict) or any(not isinstance(doc.get(key, {}), dict) for key in ('theme', 'plugins')):
            raise ValueError('Invalid Settings structure.')
        disk_off = off_list(doc.get('theme', {}).get('hooksDisabled', []))
        self.check_custom_hook(disk_off)
        try:
            current = fs['file_stamp'](os.stat('settings.json', dir_fd=self.fd, follow_symlinks=False))
        except FileNotFoundError:
            current = None
        if current != stamp:
            raise ValueError('Settings changed while checking Qt permission.')
        policy = doc.get('plugins', {}).get('qtTheme')
        if not enabled(policy):
            raise ValueError('Qt Theme is not enabled on disk.')
        return stamp, digest([self.pin, fd_id(self.fd), self.live_hooks, disk_off, policy]), disk_off

    def provider(self, name, parent, stack, published):
        fd = fs['owned_dir'](name, parent, mask=0o002)
        stack.callback(os.close, fd)
        conf = name + '.conf'
        with fs['opened'](conf, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_NOATIME, fd) as conf_fd:
            info = os.fstat(conf_fd)
            if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid()
                    or info.st_nlink != 1 or info.st_mode & 0o002 or fs['mount'](conf_fd) != fs['mount'](fd)):
                return None
            with os.fdopen(os.dup(conf_fd), 'rb') as stream:
                raw = stream.read(fs['LIMIT'] + 1)
            stamp = fs['file_stamp'](info)
            if (len(raw) > fs['LIMIT'] or stamp != fs['file_stamp'](os.fstat(conf_fd))
                    or stamp != self.stamp_at(fd, conf)):
                return None
        selected = appearance(raw)
        if selected.get('style', '').lower() not in ('fusion', '"fusion"') or selected.get('custom_palette') not in ('true', '"true"'):
            return None
        pointer = selected.get('color_scheme_path', '')
        if pointer.startswith('"') and pointer.endswith('"'):
            pointer = pointer[1:-1]
        if not re.fullmatch(r'/[A-Za-z0-9_./ +@-]+', pointer):
            return None
        pointer = fs['path_arg'](pointer)
        if (pointer.resolve(strict=True) != self.canonical / 'integrations/qt' / LEAF
                or fs['file_stamp'](pointer.stat()) != published):
            return None
        return fd, stamp, pointer

    def read_output(self, folder, name=LEAF):
        try:
            proof = fs['owned_file'](name, folder)
        except FileNotFoundError:
            return None
        with fs['opened'](name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, folder) as fd:
            if fs['file_stamp'](os.fstat(fd)) != proof[0] or os.getxattr(fd, SEAL) != self.seal(fd, folder, proof[1]):
                raise ValueError('The Qt output is not an unchanged Revenant-owned palette.')
        return proof

    def seal(self, fd, folder, data):
        return digest([self.pin, fs['identity'](folder), fs['identity'](fd), hashlib.sha256(data).hexdigest()]).encode()

    @contextmanager
    def output_folder(self, create=False):
        with ExitStack() as stack:
            fd = self.fd
            for name in ('integrations', 'qt'):
                try:
                    child = fs['owned_dir'](name, fd)
                except FileNotFoundError:
                    if not create:
                        yield None
                        return
                    os.mkdir(name, mode=0o700, dir_fd=fd)
                    os.fsync(fd)
                    child = fs['owned_dir'](name, fd)
                stack.callback(os.close, child)
                fd = child
            yield fd

    def stamp_at(self, folder, name):
        try:
            return fs['file_stamp'](os.stat(name, dir_fd=folder, follow_symlinks=False))
        except FileNotFoundError:
            return None

    def output_matches(self, folder, stamp):
        with self.output_folder() as current:
            if current is None or fd_id(current) != fd_id(folder) or self.stamp_at(folder, LEAF) != stamp:
                raise ValueError('The Qt output changed before the requested action.')

    def write(self, folder, prior, data, scope):
        stage = '.qt-recovery-' + uuid.uuid4().hex
        staged = False
        exchanged = False
        try:
            fd = os.open(stage, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=folder)
            staged = True
            with os.fdopen(fd, 'wb') as stream:
                stream.write(data)
                stream.flush()
                os.setxattr(fd, SEAL, self.seal(fd, folder, data))
                os.fsync(fd)
            new = self.read_output(folder, stage)
            settings_stamp, current_scope, disk_off = self.settings()
            if current_scope != scope:
                raise ValueError('The Qt scope changed before publication.')
            fs['live_permission']('qt-write')
            self.output_matches(folder, None if prior is None else prior[0])
            if new is None or self.stamp_at(folder, stage) != new[0]:
                raise ValueError('The staged Qt palette changed before publication.')
            self.check_boundary(settings_stamp, disk_off)
            fs['rename'](stage, LEAF, folder, 1 if prior is None else 2)
            exchanged = prior is not None
            if exchanged:
                # A writer with the old inode open can still save after our reply.
                self.recovery.append(str(self.canonical / "integrations/qt" / stage))
            else:
                staged = False
            os.fsync(folder)
            published = self.read_output(folder)
            if not published or (published[0][:-1], published[1]) != (new[0][:-1], new[1]):
                raise ValueError('Could not verify the published Qt palette.')
            if exchanged:
                old = self.read_output(folder, stage)
                if not old or (old[0][:-1], old[1]) != (prior[0][:-1], prior[1]):
                    raise ValueError('The displaced Qt palette changed during publication.')
            return published
        except (OSError, ValueError) as error:
            if exchanged:
                raise ValueError(f'{error} Inspect the published palette and retained {self.recovery[-1]}.') from error
            raise
        finally:
            if staged and not exchanged:
                os.unlink(stage, dir_fd=folder)

    def check_boundary(self, settings_stamp, disk_off):
        # The live reply covers this effect, not another parse or staging step.
        self.check_root()
        self.check_custom_hook(disk_off)
        if self.stamp_at(self.fd, 'settings.json') != settings_stamp:
            raise ValueError('The Qt consent changed on disk.')

    def publish(self, palette, retry=None):
        data = render_palette(palette)
        _, scope, _ = self.settings()
        with self.output_folder() as folder:
            prior = None if folder is None else self.read_output(folder)
            if retry is not None:
                if (prior is None or prior[1] != data
                        or retry.get('publication') != self.publication(folder, prior, scope)):
                    raise ValueError('The published Qt palette or scope changed; refresh retry expired.')
                missed = retry.get('providers')
                if (not isinstance(missed, dict) or not missed or set(missed) - set(PROVIDERS)
                        or any(not isinstance(pin, str) or not re.fullmatch(r'[a-f0-9]{64}', pin) for pin in missed.values())):
                    raise ValueError('Invalid Qt refresh retry record.')
                return self.refresh(folder, prior, scope, missed)
        if prior is not None and data == prior[1]:
            return dict(status='unchanged')
        with self.output_folder(create=True) as target:
            published = self.write(target, prior, data, scope)
            return self.refresh(target, published, scope)

    def publication(self, folder, published, scope):
        return digest([scope, fd_id(folder), published[0], hashlib.sha256(published[1]).hexdigest()])

    def provider_pin(self, fd, stamp, pointer):
        return digest([fd_id(fd), stamp, str(pointer), fs['link_chain'](pointer)])

    def refresh(self, target, published, scope, retry=None):
        requested = []
        failures = []
        remaining = {}
        try:
            with ExitStack() as stack:
                parent = stack.enter_context(fs['opened'](self.root.parent, os.O_RDONLY | os.O_DIRECTORY))
                candidates = {}
                # Establish who could be notified before the first request can fail.
                for name in PROVIDERS if retry is None else retry:
                    try:
                        candidate = self.provider(name, parent, stack, published[0])
                        if candidate is None:
                            raise ValueError('Incompatible provider.')
                        fd, stamp, pointer = candidate
                        pin = self.provider_pin(fd, stamp, pointer)
                        if retry is not None and retry[name] != pin:
                            raise ValueError('Provider changed.')
                    except (OSError, ValueError, RuntimeError):
                        if retry is not None:
                            failures.append(f'{name}: verified provider changed or is unavailable; retry expired.')
                        continue
                    candidates[name] = pointer
                    remaining[name] = pin
                for name, pointer in candidates.items():
                    directory = self.root.parent / name
                    if self.read_output(target) != published:
                        raise ValueError('The published Qt palette changed before notification.')
                    settings_stamp, current_scope, disk_off = self.settings()
                    if current_scope != scope:
                        raise ValueError('The Qt scope changed before notification.')
                    fs['live_permission']('qt-refresh')
                    self.output_matches(target, published[0])
                    try:
                        with fs['opened'](directory, fs['DIR']) as current:
                            info = os.fstat(current)
                            conf = self.stamp_at(current, name + '.conf')
                            if (info.st_uid != os.getuid() or info.st_mode & 0o002
                                    or self.provider_pin(current, conf, pointer) != remaining[name]
                                    or pointer.resolve(strict=True) != self.canonical / 'integrations/qt' / LEAF
                                    or fs['file_stamp'](pointer.stat()) != published[0]):
                                raise ValueError('Provider setup changed before notification.')
                            self.check_boundary(settings_stamp, disk_off)
                            os.utime(current, ns=(info.st_atime_ns, max(time.time_ns(), info.st_mtime_ns + 1)))
                            if os.fstat(current).st_mtime_ns == info.st_mtime_ns:
                                raise ValueError('Could not verify a changed directory timestamp.')
                    except (OSError, ValueError, RuntimeError) as error:
                        failures.append(f'{directory}: {error}')
                        continue
                    del remaining[name]
                    requested.append(str(directory))
        except (OSError, ValueError, RuntimeError) as error:
            failures.append(str(error))
        if failures:
            result = dict(status='partial', directories=requested, reason='; '.join(failures))
            if remaining:
                result['retry'] = dict(publication=self.publication(target, published, scope), providers=remaining)
            return result
        return dict(status='requested' if requested else 'published', directories=requested)


def main(argv):
    integration = None
    try:
        operation, root, live_hooks, *args = argv
        with ExitStack() as stack:
            integration = Integration(root, decode(live_hooks), stack)
            if operation == 'publish' and len(args) == 1:
                result = integration.publish(decode(args[0]))
            elif operation == 'retry' and len(args) == 2 and isinstance(retry := decode(args[1]), dict):
                result = integration.publish(decode(args[0]), retry)
            else:
                raise ValueError('Expected Qt publish or refresh retry arguments.')
    except (OSError, ValueError, RuntimeError, AttributeError) as error:
        result = dict(error=str(error))
    if integration is not None and integration.recovery:
        result['recovery'] = integration.recovery
    return result


if __name__ == '__main__':
    print(json.dumps(main(sys.argv[1:])))
