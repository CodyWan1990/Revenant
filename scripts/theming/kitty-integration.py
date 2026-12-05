#!/usr/bin/env python3
"""Publish an explicitly approved Kitty include; never open a Kitty config."""

from contextlib import ExitStack, contextmanager
import errno
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import runpy
import stat
import sys
import uuid

HERE = Path(__file__).resolve().parent
# Reuse the integration's checked Linux fd, mount and rename primitives.
fs = runpy.run_path(str(HERE.parent / 'shared/integration_io.py'))
hooks = runpy.run_path(str(HERE / 'theme-hooks.py'))
LEAF = 'revenant.conf'
SEAL = 'user.revenant.kitty.v1'
RECEIPT = 'user.revenant.kitty.current.v1'
KEYS = 'bg fg comment selection red green yellow blue mauve cyan'.split()


def render_palette(palette):
    values = {}
    for role in KEYS:
        value = palette.get(role) if isinstance(palette, dict) else None
        if not isinstance(value, str) or not re.fullmatch(r'#?[0-9a-fA-F]{6}', value):
            raise ValueError(f'Invalid committed Kitty palette role: {role}.')
        values[role] = '#' + value.lstrip('#').lower()
    directives = dict(background='bg', foreground='fg', selection_background='selection',
                      selection_foreground='bg', cursor='fg', url_color='cyan',
                      active_tab_foreground='bg', active_tab_background='fg',
                      inactive_tab_foreground='bg', inactive_tab_background='comment')
    normal = 'bg red green yellow blue mauve cyan fg'.split()
    bright = 'comment red green yellow blue mauve cyan fg'.split()
    directives.update((f'color{i}', role) for i, role in enumerate(normal + bright))
    return ('# Managed by Revenant. Do not edit.\ncursor_text_color background\n' + ''.join(
        f'{directive} {values[role]}\n' for directive, role in directives.items())).encode('ascii')


def digest(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True).encode()).hexdigest()


def disabled(value):
    if not isinstance(value, list) or any(not isinstance(key, str) for key in value):
        raise ValueError('Invalid theme hook policy; save valid Settings before enabling Kitty.')
    return 'kitty' in value


def invalid_constant(value):
    raise ValueError(f'Invalid JSON constant: {value}')


def identity(fd):
    return (*fs['identity'](fd), fs['mount'](fd))


def same_file(actual, expected):
    # Rename changes ctime. The contents, inode and other stat fields must match.
    return actual[0][:-1] == expected[0][:-1] and actual[1] == expected[1]


def displaced_entry(name, folder):
    try:
        return fs['owned_file'](name, folder)
    except (OSError, ValueError):
        # Exchange can displace a late foreign entry. Restore the directory
        # entry itself without following a link or reading foreign contents.
        info = os.stat(name, dir_fd=folder, follow_symlinks=False)
        link = os.readlink(name, dir_fd=folder) if stat.S_ISLNK(info.st_mode) else None
        return fs['file_stamp'](info), link


class Integration:
    def __init__(self, root, live_hooks, stack):
        self.root = fs['path_arg'](str(root))
        self.out = self.root / 'integrations/kitty' / LEAF
        if not re.fullmatch(r'[\w./ +@-]+', str(self.out)) or any(
                part != part.strip() for part in self.out.parts):
            raise ValueError('Cannot express the managed path as a literal Kitty include.')
        # Both legacy runner entry points must use the same hook directory and lock.
        if self.root != hooks['CONFIG']:
            raise ValueError('The Settings path does not match the theme hook runner.')
        self.canonical = self.root.resolve(strict=True)
        if (self.canonical.name != self.root.name or self.root.parent.resolve() != self.root.parent
                or self.canonical.is_relative_to(HERE.parents[1]) or HERE.parents[1].is_relative_to(self.canonical)):
            raise ValueError('Use an ordinary Settings path or a folded Settings directory, outside the shell source.')
        if any(self.canonical.is_relative_to((self.root.parent / app).resolve())
               or (self.root.parent / app).resolve().is_relative_to(self.canonical)
               for app in ('kitty', 'rofi', 'i3')):
            raise ValueError('The approved root must not overlap an application configuration.')
        self.live_off = disabled(live_hooks)
        # A folded Stow settings directory can have group write permission.
        with fs['opened'](self.canonical.parent, fs['DIR']) as parent:
            self.fd = fs['owned_dir'](self.canonical.name, parent, mask=0o002)
        stack.callback(os.close, self.fd)
        self.root_pin = self.pin()
        fcntl.flock(self.fd, fcntl.LOCK_EX)
        self.check_root()

    def pin(self):
        with fs['opened'](self.root.resolve(strict=True), fs['DIR']) as fd:
            # Mount IDs are for live fd checks, not durable consent after reboot.
            return digest([str(self.out), str(self.root.resolve(strict=True)),
                           fs['link_chain'](self.root), fs['identity'](fd)])

    def check_root(self):
        if self.pin() != self.root_pin or self.root.resolve(strict=True) != self.canonical:
            raise ValueError('The pinned Settings path moved.')
        with fs['opened'](self.canonical, fs['DIR']) as fd:
            if identity(fd) != identity(self.fd):
                raise ValueError('The pinned Settings directory was replaced.')

    def settings(self, *, allow_missing=False):
        try:
            observed, data = fs['owned_file']('settings.json', self.fd)
        except FileNotFoundError:
            if not allow_missing:
                raise
            observed, data = None, b'{}'
        doc = json.loads(data.decode('utf-8'), object_pairs_hook=fs['unique_object'], parse_constant=invalid_constant)
        if not isinstance(doc, dict) or any(not isinstance(doc.get(key, {}), dict) for key in ('plugins', 'theme')):
            raise ValueError('Invalid Settings structure.')
        candidates = hooks['kitty_hooks'](self.root)
        disk_off = disabled(doc.get('theme', {}).get('hooksDisabled', []))
        if any(entry[-1] for entry in candidates) and not (disk_off and self.live_off):
            raise ValueError('Disable the custom Kitty hook in Settings → Shell → Plugins → Personal before using Kitty theme.')
        try:
            current = fs['file_stamp'](os.stat('settings.json', dir_fd=self.fd, follow_symlinks=False))
        except FileNotFoundError:
            current = None
        if current != observed:
            raise ValueError('Settings changed while checking Kitty permission.')
        revision = digest([observed, hashlib.sha256(data).hexdigest(), candidates, disk_off, self.live_off])
        return doc, revision, observed is None

    @contextmanager
    def folder(self, name, parent):
        fd = None
        if parent is not None:
            try:
                fd = fs['owned_dir'](name, parent)
            except FileNotFoundError:
                pass
        try:
            yield fd
        finally:
            if fd is not None:
                os.close(fd)

    def seal(self, fd, parent, data):
        return digest([self.root_pin, fs['identity'](parent), fs['identity'](fd),
                       hashlib.sha256(data).hexdigest()]).encode('ascii')

    def output(self, name, parent):
        proof = fs['owned_file'](name, parent)
        with fs['opened'](name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, parent) as fd:
            if (fs['file_stamp'](os.fstat(fd)) != proof[0] or stat.S_IMODE(proof[0][2]) != 0o600
                    or os.getxattr(fd, SEAL) != self.seal(fd, parent, proof[1])):
                raise ValueError('The Kitty output is not the unchanged Revenant-owned file.')
        return proof

    # The leaf's seal alone cannot distinguish a stale but once-owned backup.
    # A missing/mismatched receipt after an interrupted exchange fails closed.
    def receipt(self, parent):
        if parent is not None:
            try:
                return os.getxattr(parent, RECEIPT)
            except OSError as error:
                if error.errno != errno.ENODATA:
                    raise
        return None

    def receipt_for(self, parent, folder, proof):
        return digest([self.root_pin, fs['identity'](parent), fs['identity'](folder), proof[0][:-1],
                       hashlib.sha256(proof[1]).hexdigest()]).encode('ascii')

    def current_output(self, parent, folder):
        observed = self.output(LEAF, folder) if folder is not None else None
        expected = self.receipt_for(parent, folder, observed) if observed is not None else None
        if self.receipt(parent) != expected:
            raise ValueError('The Kitty ownership receipt does not match the output. Inspect the managed and recovery files.')
        return observed

    def record(self, parent, old, new):
        current = self.receipt(parent)
        if current == new:
            return
        if current != old:
            raise ValueError('The Kitty ownership receipt changed during publication.')
        if new is None:
            os.removexattr(parent, RECEIPT)
        else:
            flags = os.XATTR_CREATE if old is None else os.XATTR_REPLACE
            os.setxattr(parent, RECEIPT, new, flags)
        os.fsync(parent)

    def inspect(self):
        self.check_root()
        _, settings, missing = self.settings(allow_missing=True)
        with self.folder('integrations', self.fd) as parent, self.folder('kitty', parent) as folder:
            proof = self.current_output(parent, folder)
            observed = proof[0] if proof is not None else None
            location = digest(fs['identity'](parent)) if parent is not None else ''
            token = digest([self.root_pin, settings, location, observed])
        self.check_root()
        return token, location, missing

    def permission(self, approval_id, parent):
        self.check_parent(parent)
        doc, _, _ = self.settings()
        policy = doc['plugins'].get('kittyTheme', {}) if 'plugins' in doc else {}
        grant = policy.get('approval', {}) if isinstance(policy, dict) else {}
        if (not isinstance(grant, dict) or policy.get('enabled') is not True
                or set(grant) != {'version', 'id', 'root', 'parent'} or type(grant['version']) is not int
                or grant['version'] != 1 or grant['id'] != approval_id or grant['root'] != self.root_pin
                or not isinstance(grant['parent'], str)):
            raise ValueError('Kitty is not enabled for this Settings root.')
        if grant['parent'] and (parent is None or grant['parent'] != digest(fs['identity'](parent))):
            raise ValueError('The pinned integrations directory was replaced.')

    def check_parent(self, parent):
        self.check_root()
        with self.folder('integrations', self.fd) as current:
            if (parent is None) != (current is None) or (parent is not None and identity(parent) != identity(current)):
                raise ValueError('The integrations directory moved during publication.')

    def stage(self, name, folder, data):
        fd = os.open(name, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=folder)
        with os.fdopen(fd, 'wb') as file:
            os.fchmod(file.fileno(), 0o600)
            file.write(data)
            file.flush()
            os.setxattr(file.fileno(), SEAL, self.seal(file.fileno(), folder, data))
            os.fsync(file.fileno())
        return self.output(name, folder)

    def publish(self, palette, approval_id):
        if not re.fullmatch(r'[0-9a-f]{32}', approval_id):
            raise ValueError('Invalid Kitty approval ID.')
        data = render_palette(palette)
        with self.folder('integrations', self.fd) as parent:
            self.permission(approval_id, parent)
            if parent is not None:
                return self.publish_in(parent, data, approval_id)
            fs['live_permission']('kitty-stage')
            self.permission(approval_id, None)
            os.mkdir('integrations', 0o700, dir_fd=self.fd)
            os.fsync(self.fd)
        with self.folder('integrations', self.fd) as parent:
            return self.publish_in(parent, data, approval_id)

    def publish_in(self, parent, data, approval_id):
        with self.folder('kitty', parent) as folder:
            prior = self.current_output(parent, folder)
            if prior is not None and prior[1] == data:
                fs['live_permission']('kitty-publish')
                self.permission(approval_id, parent)
                self.check_folder(parent, folder)
                if self.current_output(parent, folder) == prior:
                    return dict(status='unchanged')
                raise ValueError('The Kitty file changed while checking it.')
            fs['live_permission']('kitty-stage')
            self.permission(approval_id, parent)
            self.check_folder(parent, folder)
            if folder is None:
                return self.create(parent, data, approval_id)
            return self.update(parent, folder, prior, data, approval_id)

    def check_folder(self, parent, expected):
        with self.folder('kitty', parent) as current:
            if (expected is None) != (current is None) or (
                    expected is not None and identity(expected) != identity(current)):
                raise ValueError('The managed Kitty directory moved during publication.')

    def create(self, parent, data, approval_id):
        stage = '.kitty-recovery-' + uuid.uuid4().hex
        recovery = self.canonical / 'integrations' / stage
        os.mkdir(stage, 0o700, dir_fd=parent)
        installed = False
        with self.folder(stage, parent) as folder:
            try:
                staged = self.stage(LEAF, folder, data)
                receipt = self.receipt_for(parent, folder, staged)
                os.fsync(folder)
                fs['live_permission']('kitty-publish')
                self.permission(approval_id, parent)
                fs['rename'](stage, 'kitty', parent, 1)  # NOREPLACE
                installed = True
                try:
                    os.fsync(parent)
                    fs['live_permission']('kitty-publish')
                    self.permission(approval_id, parent)
                    self.check_folder(parent, folder)
                    if self.output(LEAF, folder) != staged:
                        raise ValueError('The new Kitty output changed during publication.')
                    self.record(parent, None, receipt)
                    self.permission(approval_id, parent)
                    self.check_folder(parent, folder)
                    if self.current_output(parent, folder) != staged:
                        raise ValueError('The new Kitty output changed during receipt readback.')
                except (OSError, ValueError) as error:
                    try:
                        self.check_folder(parent, folder)
                        fs['rename']('kitty', stage, parent, 1)
                        os.fsync(parent)
                        self.check_folder(parent, None)
                        with self.folder(stage, parent) as retained:
                            if retained is None or identity(retained) != identity(folder):
                                raise ValueError('The retained directory changed.')
                        self.record(parent, receipt, None)
                        self.check_parent(parent)
                        self.check_folder(parent, None)
                    except (OSError, ValueError) as rollback:
                        return self.blocked(error, recovery, rollback)
                    return self.blocked(error, recovery)
            finally:
                if not installed:
                    try:
                        os.unlink(LEAF, dir_fd=folder)
                    except FileNotFoundError:
                        pass
                    os.rmdir(stage, dir_fd=parent)
        return dict(status='created')

    def update(self, parent, folder, prior, data, approval_id):
        stage = '.revenant-recovery-' + uuid.uuid4().hex
        recovery = self.canonical / 'integrations/kitty' / stage
        exchanged = False
        try:
            staged = self.stage(stage, folder, data)
            previous_receipt = self.receipt_for(parent, folder, prior)
            next_receipt = self.receipt_for(parent, folder, staged)
            fs['live_permission']('kitty-publish')
            self.permission(approval_id, parent)
            self.check_folder(parent, folder)
            if self.current_output(parent, folder) != prior:
                raise ValueError('The Kitty output changed before publication.')
            fs['rename'](stage, LEAF, folder, 2)  # EXCHANGE, retain displaced inode
            exchanged = True
            try:
                os.fsync(folder)
                fs['live_permission']('kitty-publish')
                self.permission(approval_id, parent)
                self.check_folder(parent, folder)
                if not same_file(self.output(LEAF, folder), staged) or not same_file(
                        fs['owned_file'](stage, folder), prior):
                    raise ValueError('Kitty output or the displaced entry changed during publication.')
                self.record(parent, previous_receipt, next_receipt)
                self.permission(approval_id, parent)
                self.check_folder(parent, folder)
                if not same_file(self.current_output(parent, folder), staged) or not same_file(
                        fs['owned_file'](stage, folder), prior):
                    raise ValueError('Kitty output or the displaced entry changed during receipt readback.')
            except (OSError, ValueError) as error:
                try:
                    self.check_folder(parent, folder)
                    displaced = displaced_entry(stage, folder)
                    if not same_file(self.output(LEAF, folder), staged):
                        raise ValueError('The published path was edited or replaced.')
                    fs['rename'](stage, LEAF, folder, 2)
                    os.fsync(folder)
                    self.check_folder(parent, folder)
                    if not same_file(displaced_entry(LEAF, folder), displaced) or not same_file(
                            fs['owned_file'](stage, folder), staged):
                        raise ValueError('An entry changed during rollback.')
                    self.record(parent, next_receipt, previous_receipt)
                    self.check_parent(parent)
                    self.check_folder(parent, folder)
                    if not same_file(displaced_entry(LEAF, folder), displaced) or not same_file(
                            fs['owned_file'](stage, folder), staged):
                        raise ValueError('An entry changed during rollback receipt readback.')
                except (OSError, ValueError) as rollback:
                    return self.blocked(error, recovery, rollback)
                return self.blocked(error, recovery)
        finally:
            # An old editor FD may still write after we reply. Keep its inode.
            if not exchanged:
                try:
                    os.unlink(stage, dir_fd=folder)
                except FileNotFoundError:
                    pass
        return dict(status='updated', recovery=str(recovery))

    def blocked(self, error, recovery, rollback=None):
        reason = (f'{error} Rollback not confirmed: {rollback}. Inspect {self.out} and the recovery path.'
                  if rollback else f'{error} Prior path restored; recovery retained.')
        return dict(status='blocked', reason=reason, recovery=str(recovery))


@contextmanager
def enable_write(root, live_hooks, token, policy):
    """Keep the prepared state checked under the shared lock through the Settings write."""
    with ExitStack() as stack:
        integration = Integration(root, live_hooks, stack)
        grant = policy.get('approval', {})

        def check():
            observed, parent, missing = integration.inspect()
            if (observed != token or integration.root_pin != grant.get('root') or parent != grant.get('parent')):
                raise ValueError('Settings or the managed output changed; check them and enable Kitty again.')
            return missing

        check()
        yield check, integration.fd


def main(argv):
    try:
        operation, root, live_hooks, *args = argv
        with ExitStack() as stack:
            integration = Integration(Path(root), json.loads(live_hooks), stack)
            if operation == 'enable' and not args:
                token, parent, _ = integration.inspect()
                return dict(status='prepared', token=token, policy=dict(enabled=True, approval=dict(
                    version=1, id=uuid.uuid4().hex, root=integration.root_pin, parent=parent)))
            if operation == 'publish' and len(args) == 2:
                return integration.publish(json.loads(args[1]), args[0])
            raise ValueError('Expected enable or publish with the required arguments.')
    except (OSError, ValueError, RuntimeError) as error:
        return dict(status='blocked', reason=str(error))


if __name__ == '__main__':
    print(json.dumps(main(sys.argv[1:])))
