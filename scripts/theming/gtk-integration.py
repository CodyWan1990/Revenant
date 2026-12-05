#!/usr/bin/env python3
"""Publish a committed palette to user-bridged GTK slots and one reviewed XSETTINGS provider."""
from contextlib import ExitStack, contextmanager
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import runpy
import select
import signal
import socket
import stat
import struct
import sys
import time
import uuid

HERE = Path(__file__).resolve().parent
fs = runpy.run_path(str(HERE.parent / 'shared/integration_io.py'))
hooks = runpy.run_path(str(HERE / 'theme-hooks.py'))
SLOTS = ('RevenantGtkA', 'RevenantGtkB')
LEAVES = ('gtk.css', 'gtk-dark.css')
THEME = b'Net/ThemeName'
SEAL = 'user.revenant.gtk.v1'
ERRORS = (OSError, ValueError, RuntimeError, TypeError, KeyError, struct.error)
LINE = re.compile(rb'[ \t]*([A-Za-z0-9_]+(?:/[A-Za-z_][A-Za-z0-9_]*)*)[ \t]+'
                  rb'("(?:[^"\\\r\n\0]|\\[^\r\n\0])*"|-?[0-9]+|\([0-9, \t]+\))[ \t]*(?:#[^\r\n]*)?\r?')
ADWAITA = {
    'accent_color': 'blue', 'accent_bg_color': 'blue', 'accent_fg_color': 'bg',
    'window_bg_color': 'bg', 'window_fg_color': 'fg', 'view_bg_color': 'bg', 'view_fg_color': 'fg',
    'headerbar_bg_color': 'selection', 'headerbar_fg_color': 'fg', 'headerbar_border_color': 'selection',
    'headerbar_backdrop_color': 'bg', 'card_bg_color': 'selection', 'card_fg_color': 'fg',
    'popover_bg_color': 'selection', 'popover_fg_color': 'fg', 'dialog_bg_color': 'bg', 'dialog_fg_color': 'fg',
    'sidebar_bg_color': 'bg', 'sidebar_fg_color': 'fg', 'destructive_bg_color': 'red',
    'destructive_fg_color': 'bg', 'destructive_color': 'red', 'success_color': 'green',
    'success_bg_color': 'green', 'warning_color': 'yellow', 'warning_bg_color': 'yellow',
    'error_color': 'red', 'error_bg_color': 'red',
}
GTK3 = dict(theme_bg_color='bg', theme_fg_color='fg', theme_base_color='bg', theme_text_color='fg',
            theme_selected_bg_color='blue', theme_selected_fg_color='bg', insensitive_bg_color='bg',
            insensitive_fg_color='comment', insensitive_base_color='selection', borders='selection',
            unfocused_borders='selection')


def invalid_constant(value):
    raise ValueError(f'Invalid JSON constant: {value}')


def pairs(items):
    result = {}
    for key, value in items:
        if key in result:
            raise ValueError(f'Duplicate settings key: {key}')
        result[key] = value
    return result


def decode(data):
    return json.loads(data, object_pairs_hook=pairs, parse_constant=invalid_constant)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def identity(fd):
    return (*fs['identity'](fd), fs['mount'](fd))


def require(condition, message):
    if not condition:
        raise ValueError(message)


def same_file(actual, expected):
    # Exchange changes ctime, but must preserve bytes, inode and the remaining metadata.
    return actual[0][:-1] == expected[0][:-1] and actual[1] == expected[1]


def read_optional(name, folder):
    try:
        return fs['owned_file'](name, folder)
    except FileNotFoundError:
        return None


def render(palette, variants):
    colours = {}
    for role in set(ADWAITA.values()) | set(GTK3.values()):
        value = palette.get(role) if isinstance(palette, dict) else None
        require(isinstance(value, str) and re.fullmatch(r'#?[0-9a-fA-F]{6}', value),
                f'Invalid committed GTK palette role: {role}.')
        colours[role] = '#' + value.lstrip('#').lower()

    def definitions(mapping):
        return ''.join(f'@define-color {name} {colours[role]};\n' for name, role in mapping.items())

    shared = definitions(ADWAITA)
    return {**{leaf: (f'@import url("{path.as_uri()}");\n' + shared + definitions(GTK3)).encode()
               for leaf, path in variants.items()}, 'gtk4.css': shared.encode()}


def config_values(data):
    """Accept xsettingsd's line syntax without normalizing any bytes on edit."""
    result, span, offset = {}, None, 0
    require(b'\0' not in data, 'NUL in xsettingsd configuration.')
    for line in data.split(b'\n'):
        if line.lstrip(b' \t\r') and not line.lstrip(b' \t').startswith(b'#'):
            entry = LINE.fullmatch(line)
            require(entry is not None, 'Unrecognized xsettingsd configuration syntax.')
            name, field = entry.groups()
            require(name not in result, 'Duplicate xsettingsd setting.')
            if field.startswith(b'"'):
                value = re.sub(rb'\\(.)', lambda m: {b'n': b'\n', b't': b'\t'}.get(m[1], m[1]), field[1:-1])
            elif field.startswith(b'('):
                components = tuple(int(n) for n in field[1:-1].split(b','))
                require(len(components) in (3, 4) and max(components) <= 65535, 'Invalid xsettingsd colour.')
                red, green, blue, *alpha = components
                value = (red, blue, green, alpha[0] if alpha else 65535)
            else:
                value = int(field)
                require(-2**31 <= value < 2**31, 'xsettingsd integer overflow.')
            result[name] = value
            if name == THEME:
                span = (offset + entry.start(2) + 1, offset + entry.end(2) - 1)
        offset += len(line) + 1
    active = result.get(THEME)
    require(isinstance(active, bytes) and re.fullmatch(rb'[A-Za-z0-9_.+-]+', active),
            'Expected exactly one literal, unescaped Net/ThemeName.')
    start, end = span
    require(data[start:end] == active, 'Expected a literal, unescaped Net/ThemeName.')
    return result, span


def live_values(blob):
    require(blob[:1] in (b'\0', b'\1'), 'Invalid XSETTINGS byte order.')
    endian = '<' if blob[0] == 0 else '>'
    serial, count = struct.unpack_from(endian + 'II', blob, 4)
    require(count <= len(blob) // 12, 'Invalid XSETTINGS count.')
    offset, values = 12, {}
    for _ in range(count):
        kind, size = struct.unpack_from(endian + 'BxH', blob, offset)
        offset += 4
        name = blob[offset:offset + size]
        offset += (size + 3) // 4 * 4 + 4  # padding and per-setting serial
        if kind == 0:
            value, = struct.unpack_from(endian + 'i', blob, offset)
            offset += 4
        elif kind == 1:
            size, = struct.unpack_from(endian + 'I', blob, offset)
            offset += 4
            value = blob[offset:offset + size]
            offset += (size + 3) // 4 * 4
        elif kind == 2:
            value = struct.unpack_from(endian + 'HHHH', blob, offset)
            offset += 8
        else:
            raise ValueError('Unknown XSETTINGS value type.')
        require(name and name not in values, 'Invalid XSETTINGS name.')
        values[name] = value
    require(offset == len(blob), 'Truncated or malformed XSETTINGS data.')
    return serial, values


def local_display(value):
    match = re.fullmatch(r'(?:unix/)?:(0|[1-9][0-9]*)(?:\.0)?', value)
    require(match is not None, 'GTK live publication needs a local Unix X11 display on screen 0.')
    return ':' + match[1]


def proc_field(pid, name):
    for line in Path(f'/proc/{pid}/status').read_text().splitlines():
        if line.startswith(name + ':'):
            return line.split()[1:]
    raise ValueError(f'Cannot verify {name} for /proc/{pid}.')


class Provider:
    def __init__(self, stack):
        try:
            from Xlib import display, error
            from Xlib.ext import res
        except ImportError as exc:
            raise ValueError('Live GTK3 needs python-xlib with XRes support in the shell Python.') from exc
        self.failure = (error.XError, error.DisplayError, error.ConnectionClosedError)
        self.res = res
        self.display = local_display(os.environ.get('DISPLAY', ''))
        try:
            self.conn = display.Display(self.display)
            stack.callback(self.conn.close)
            transport = self.conn.display.socket
            require(transport.family == socket.AF_UNIX, 'The X11 connection is not a Unix socket.')
            peer, _, _ = struct.unpack('3i', transport.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, 12))
            # NSpid lists IDs from this procfs mount down. Unlike ns/pid it
            # remains readable when the local Xorg is owned by root.
            require(peer > 1 and proc_field('self', 'NSpid') == [str(os.getpid())]
                    and proc_field(peer, 'NSpid') == [str(peer)],
                    'Cannot verify that the X server is local to this PID namespace.')
            require(self.conn.screen_count() == 1 and self.conn.has_extension('X-Resource'),
                    'Live GTK3 needs one X screen and the XRes extension.')
            version = self.conn.res_query_version()
            require((version.server_major, version.server_minor) >= (1, 2), 'Live GTK3 needs XRes 1.2.')
            self.selection = self.conn.intern_atom('_XSETTINGS_S0', only_if_exists=True)
            self.property = self.conn.intern_atom('_XSETTINGS_SETTINGS', only_if_exists=True)
            self.owner, self.pid = self.selected()
        except self.failure as exc:
            raise ValueError(f'Cannot verify the local XSETTINGS owner: {exc}') from exc
        require(hasattr(os, 'pidfd_open') and hasattr(signal, 'pidfd_send_signal'), 'Live GTK3 requires Linux pidfds.')
        self.pidfd = os.pidfd_open(self.pid)
        stack.callback(os.close, self.pidfd)
        self.path, self.start = self.process()
        self.check_owner()

    def selected(self):
        require(self.selection and self.property, 'No active XSETTINGS provider on this display.')
        owner = self.conn.get_selection_owner(self.selection)
        require(owner, 'No active XSETTINGS provider on this display.')
        reply = self.conn.res_query_client_ids([{'client': owner.id, 'mask': self.res.LocalClientPIDMask}])
        require(len(reply.ids) == 1 and len(reply.ids[0].value) == 1 and reply.ids[0].value[0] > 1,
                'XRes cannot prove the selection owner is a local process.')
        return owner.id, reply.ids[0].value[0]

    def process(self):
        require(not select.select([self.pidfd], [], [], 0)[0], 'The approved xsettingsd exited.')
        proc = Path(f'/proc/{self.pid}')
        require(all(os.path.samefile(proc / 'ns' / ns, Path('/proc/self/ns') / ns)
                    for ns in ('pid', 'mnt', 'net', 'user')), 'The active provider is not in this session namespace.')
        require(proc_field(self.pid, 'Uid') == [str(os.getuid())] * 4,
                'The active XSETTINGS provider has a different user.')
        exe = (proc / 'exe').resolve(strict=True)
        require(exe.name == 'xsettingsd' and exe.parent in (Path('/usr/bin'), Path('/usr/local/bin'))
                and exe.stat().st_uid == Path('/usr/bin').stat().st_uid
                and exe.stat().st_uid != os.getuid() and not exe.stat().st_mode & 0o022,
                'The active XSETTINGS provider is not a trusted system xsettingsd.')
        args = os.fsdecode((proc / 'cmdline').read_bytes()).rstrip('\0').split('\0')[1:]
        if args[:2] == ['-s', '0']:
            args = args[2:]
        elif args[-2:] == ['-s', '0']:
            args = args[:-2]
        require(len(args) == 2 and args[0] == '-c' and args[1].startswith('/'),
                'Start xsettingsd yourself with one explicit absolute -c path; default discovery is not supported.')
        path = fs['path_arg'](args[1])
        require(str(path) == args[1] and path.resolve(strict=True) == path,
                'The xsettingsd -c argument must name a canonical regular file (no links).')
        env = (proc / 'environ').read_bytes().split(b'\0')
        displays = [os.fsdecode(item[8:]) for item in env if item.startswith(b'DISPLAY=')]
        require(len(displays) == 1 and local_display(displays[0]) == self.display,
                'The active provider does not identify this local display.')
        start = (proc / 'stat').read_text().rsplit(')', 1)[1].split()[19]
        return path, start

    def check_owner(self):
        try:
            require(self.selected() == (self.owner, self.pid) and self.process() == (self.path, self.start),
                    'The reviewed XSETTINGS owner or its command changed.')
        except self.failure as exc:
            raise ValueError(f'Cannot recheck the local XSETTINGS owner: {exc}') from exc

    def values(self):
        self.check_owner()
        try:
            win = self.conn.create_resource_object('window', self.owner)
            prop = win.get_property(self.property, self.property, 0, 262144)
            require(prop and prop.format == 8 and not prop.bytes_after, 'Cannot read the active XSETTINGS map.')
            return live_values(bytes(prop.value))
        except self.failure as exc:
            raise ValueError(f'Cannot read the active XSETTINGS map: {exc}') from exc

    @contextmanager
    def isolated_selection(self):
        # Do not let another X client replace the selection between the final
        # ownership check and the signal. Never wait for a reply from QML here.
        try:
            self.conn.grab_server()
            try:
                self.check_owner()
                yield
            finally:
                self.conn.ungrab_server()
                self.conn.sync()
        except self.failure as exc:
            raise ValueError(f'XSETTINGS owner could not be isolated: {exc}') from exc

    def wait(self, old_serial, expected):
        deadline = time.monotonic() + 2
        while time.monotonic() < deadline:
            serial, values = self.values()
            if serial != old_serial and values == expected:
                return
            time.sleep(.035)
        raise ValueError('The same XSETTINGS owner did not publish the expected complete map.')


class Integration:
    def __init__(self, config, live_hooks, stack, write=False, locked=None, already_locked=False):
        self.stack = stack
        self.logical = fs['path_arg'](str(config))
        self.root = self.logical.resolve(strict=True)
        self.config_home = self.logical.parent
        self.home = Path.home().resolve(strict=True)
        self.out = self.root / 'integrations/gtk'
        self.themes = fs['path_arg'](os.environ.get('XDG_DATA_HOME') or str(self.home / '.local/share')) / 'themes'
        external = [self.themes, *(self.config_home / name for name in ('gtk-3.0', 'gtk-4.0', 'xsettingsd', 'i3', 'kitty'))]
        require(self.logical == hooks['CONFIG'] and self.root.name == self.logical.name
                and not self.root.is_relative_to(HERE.parents[1]) and not HERE.parents[1].is_relative_to(self.root)
                and self.config_home.resolve(strict=True) == self.config_home
                and all(not self.root.is_relative_to(path) and not path.is_relative_to(self.root)
                        for path in (item.resolve() for item in external)),
                'Use the shell Settings directory (or its folded link), separate from GTK configuration and theme paths.')
        if locked is None:
            self.fd = self.directory(self.root, mask=0o002)
            if not already_locked:
                fcntl.flock(self.fd, fcntl.LOCK_EX if write else fcntl.LOCK_SH)
        else:
            require(self.root == locked.root, 'The reviewed Settings directory moved.')
            self.fd = locked.fd
        self.live_hooks = live_hooks
        self.saved = self.policy()
        self.provider = Provider(stack)
        self.config = self.provider.path
        require((self.config.is_relative_to(self.home) or self.config.is_relative_to(self.config_home))
                and not self.config.is_relative_to(self.root) and not self.config.is_relative_to(HERE.parents[1])
                and self.config != self.logical / 'settings.json',
                'xsettingsd must use a separate user-owned configuration file.')
        self.provider_dir = self.directory(self.config.parent)
        self.initial = self.provider_file()
        self.values, self.span = config_values(self.initial[1])
        self.serial, active = self.provider.values()
        require(self.values == active, 'The configured and active XSETTINGS maps differ; nothing was changed. '
                f'Check .revenant-gtk-recovery-*.json next to {self.config} after an interrupted exchange.')
        self.active = active[THEME].decode('ascii')
        self.variants, self.base = self.base_theme()
        self.links = self.bridges()
        self.recovery = []
        self.changed = []
        self.dirs = {}

    def directory(self, path, mask=0o022):
        with fs['opened'](path.parent, fs['DIR']) as parent:
            fd = fs['owned_dir'](path.name, parent, mask=mask)
        self.stack.callback(os.close, fd)
        return fd

    def check_dir(self, path, fd):
        require(path.resolve(strict=True) == path, f'Directory was redirected: {path}')
        with fs['opened'](path, fs['DIR']) as now:
            require(identity(now) == identity(fd), f'Directory was replaced: {path}')

    def policy(self):
        self.check_dir(self.root, self.fd)
        require(self.logical.resolve(strict=True) == self.root, 'The Settings link changed.')
        require(isinstance(self.live_hooks, list) and all(isinstance(key, str) for key in self.live_hooks),
                'Invalid live theme hook settings.')
        try:
            data = decode(fs['owned_file']('settings.json', self.fd)[1].decode('utf-8'))
        except FileNotFoundError:
            data = {}
        require(isinstance(data, dict) and all(isinstance(data.get(key, {}), dict) for key in ('theme', 'plugins')),
                'Invalid Settings structure.')
        off = data.get('theme', {}).get('hooksDisabled', [])
        saved = data.get('plugins', {}).get('gtkTheme', {'enabled': False})
        require(isinstance(off, list) and all(isinstance(key, str) for key in off), 'Invalid saved theme hook settings.')
        require(('gtk' in self.live_hooks and 'gtk' in off) or not hooks['custom_hook_enabled'](self.root, 'gtk'),
                'Disable the custom GTK hook in Settings → Shell → Plugins → Personal and let Settings save before using GTK Theme.')
        require(isinstance(saved, dict) and type(saved.get('enabled', False)) is bool,
                'Invalid saved GTK policy; turn the switch off and review again.')
        return saved

    def provider_file(self):
        self.check_dir(self.config.parent, self.provider_dir)
        with fs['opened'](self.config.name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, self.provider_dir) as fd:
            info = os.fstat(fd)
            require(stat.S_ISREG(info.st_mode) and not (stat.S_IMODE(info.st_mode) & 0o7000)
                    and not os.listxattr(fd), 'Use an ordinary xsettingsd config without ACLs, xattrs or special modes.')
            result = fs['owned_file'](self.config.name, self.provider_dir)
            require(result[0] == fs['file_stamp'](os.fstat(fd)), 'The xsettingsd config changed while reading it.')
            return result

    def base_theme(self):
        for folder in (self.themes, Path('/usr/share/themes')):
            base = folder / 'adw-gtk3-dark/gtk-3.0'
            if not base.exists():
                continue
            variants = {leaf: base / leaf for leaf in LEAVES}
            pins = []
            for path in variants.values():
                resolved = path.resolve(strict=True)
                require(not resolved.is_relative_to(self.out), f'The base theme cannot import an owned GTK slot: {path}')
                stamp, checksum = fs['snapshot'](resolved)
                require(stamp[3], f'Empty adw-gtk3-dark base variant: {path}')
                pins.append((str(resolved), stamp, checksum))
            return variants, pins
        raise ValueError('Install a readable adw-gtk3-dark base with gtk.css and gtk-dark.css; no fallback is selected.')

    def bridges(self):
        pins = []
        for name in SLOTS:
            link = self.themes / name
            target = self.out / name
            require(link.is_symlink() and link.resolve() == target,
                    f'Create your own GTK3 theme link {link} → {target}. Both links are required; they may start dangling.')
            info = link.lstat()
            require(info.st_uid == os.getuid(), f'The GTK3 theme link is not owned by you: {link}')
            pins.append((fs['file_stamp'](info), os.readlink(link)))
        return pins

    def folder(self, relative, create=False):
        path, fd = self.root, self.fd
        for name in relative.parts:
            path = path / name
            if path not in self.dirs:
                try:
                    current = fs['owned_dir'](name, fd)
                except FileNotFoundError:
                    if not create:
                        return None
                    os.mkdir(name, 0o700, dir_fd=fd)
                    os.fsync(fd)
                    current = fs['owned_dir'](name, fd)
                self.stack.callback(os.close, current)
                self.dirs[path] = current
            fd = self.dirs[path]
            self.check_dir(path, fd)
        return fd

    def asset(self, relative, fd):
        if fd is None or (snapshot := read_optional(relative.name, fd)) is None:
            return None
        with fs['opened'](relative.name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, fd) as file:
            require(snapshot[0] == fs['file_stamp'](os.fstat(file)) and os.listxattr(file) == [SEAL]
                    and os.getxattr(file, SEAL) == self.seal(relative, snapshot[1], file)
                    and stat.S_IMODE(snapshot[0][2]) == 0o644,
                    f'Unowned or changed GTK output: {self.root / relative}')
        return snapshot

    def seal(self, relative, data, fd):
        return digest(json.dumps([identity(self.fd), str(relative), identity(fd), digest(data)]).encode()).encode()

    def assets(self):
        for name in SLOTS:
            directory = self.folder(Path('integrations/gtk') / name)
            if directory is not None:
                require(set(os.listdir(directory)) <= {'gtk-3.0'},
                        f'Unexpected files or version-specific GTK3 theme in slot {name}.')
        paths = [Path('integrations/gtk') / name / 'gtk-3.0' / leaf for name in SLOTS for leaf in LEAVES]
        paths.append(Path('integrations/gtk/gtk4.css'))
        snapshots = {path: self.asset(path, self.folder(path.parent)) for path in paths}
        if self.active in SLOTS:
            require(all(snapshots[path] is not None for path in paths if self.active in path.parts),
                    'The active GTK3 slot is missing owned files. Restore the reviewed selection manually.')
        return snapshots

    def grant(self, original):
        start, end = self.span
        snapshot = self.initial
        # Pin the exact config syntax and all other values, not the inode or the
        # slot value replaced by our own writes. A changed provider needs review.
        pin = [str(self.root), identity(self.fd), str(self.config), identity(self.provider_dir), snapshot[0][2],
               digest(snapshot[1][:start] + b'REVENANT_SLOT' + snapshot[1][end:]),
               self.provider.display, self.provider.pid, self.provider.start, self.provider.owner,
               self.base, self.links, original]
        return {'enabled': True, 'token': digest(json.dumps(pin).encode()), 'original': original}

    def review(self):
        assets = self.assets()
        saved_original = self.saved.get('original')
        original = saved_original if self.active in SLOTS and isinstance(saved_original, str) else self.active
        policy = self.grant(original)
        token = digest(json.dumps([policy, self.initial[0], [(str(path), snap[0] if snap else None)
                                                            for path, snap in assets.items()]]).encode())
        css4 = self.config_home / 'gtk-4.0/gtk.css'
        return dict(status='reviewed', token=token, policy=policy, root=str(self.root), config=str(self.config),
                    display=self.provider.display, pid=self.provider.pid, owner=hex(self.provider.owner),
                    active=self.active, outputs=[str(self.root / path) for path in assets],
                    bridges=[str(self.themes / name) for name in SLOTS], base=[str(path) for path in self.variants.values()],
                    css4=str(css4), importLine=f'@import url("{(self.out / "gtk4.css").as_uri()}");')

    def check(self, grant):
        require(self.policy() == grant, 'Saved GTK consent changed or is off.')
        require(self.bridges() == self.links and self.base_theme() == (self.variants, self.base),
                'GTK3 bridges or base theme changed; review again.')
        self.provider.check_owner()

    def record_exchange(self, path, folder, stage, prior, staged):
        # Persist which file is which before exchange. The recovery entry holds
        # the proposed inode before exchange and the displaced inode after it.
        def describe(snapshot):
            device, inode, mode, *_ = snapshot[0]
            return {'device': device, 'inode': inode, 'mode': stat.S_IMODE(mode), 'sha256': digest(snapshot[1])}

        record = {'target': str(path), 'recovery': str(path.parent / stage),
                  'before': describe(prior), 'after': describe(staged)}
        name = stage + '.json'
        fd = os.open(name, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=folder)
        with os.fdopen(fd, 'w', encoding='utf-8') as stream:
            json.dump(record, stream)
            stream.write('\n')
            stream.flush()
            os.fsync(fd)
        os.fsync(folder)
        self.recovery.extend((record['recovery'], str(path.parent / name)))

    @contextmanager
    def stage_file(self, path, folder, prior, data, relative=None):
        stage = '.revenant-gtk-recovery-' + uuid.uuid4().hex
        fd = os.open(stage, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=folder)
        retain = False
        try:
            with os.fdopen(fd, 'wb') as stream:
                if relative is not None:
                    os.setxattr(fd, SEAL, self.seal(relative, data, fd))
                    os.fchmod(fd, 0o644)
                else:
                    old = os.stat(path.name, dir_fd=folder, follow_symlinks=False)
                    if os.fstat(fd).st_gid != old.st_gid:
                        os.fchown(fd, -1, old.st_gid)
                    os.fchmod(fd, stat.S_IMODE(prior[0][2]))
                    require(not os.listxattr(fd), 'The staged provider config acquired unexpected ACLs or xattrs.')
                stream.write(data)
                stream.flush()
                os.fsync(fd)
            staged = fs['owned_file'](stage, folder)
            if relative is None:
                self.record_exchange(path, folder, stage, prior, staged)
                # A failed or interrupted exchange must not unlink either side.
                retain = True
            item = (path, folder, prior, staged, stage)
            yield item
        finally:
            if not retain and not any(item[-1] == stage for item in self.changed):
                os.unlink(stage, dir_fd=folder)

    def check_staged(self, item):
        path, folder, prior, staged, stage = item
        self.check_dir(path.parent, folder)
        require(read_optional(path.name, folder) == prior, f'Target changed before publication: {path}')
        require(fs['owned_file'](stage, folder) == staged, f'Stage changed before publication: {path}')

    def exchange(self, item):
        path, folder, prior, _, stage = item
        fs['rename'](stage, path.name, folder, 2 if prior else 1)
        self.changed.append(item)
        if prior and path != self.config:
            self.recovery.append(str(path.parent / stage))
        os.fsync(folder)
        self.verify_change(item)

    def verify_change(self, item):
        path, folder, prior, staged, stage = item
        self.check_dir(path.parent, folder)
        require(same_file(fs['owned_file'](path.name, folder), staged)
                and (prior is None or same_file(fs['owned_file'](stage, folder), prior)),
                f'Target or displaced entry changed during publication: {path}')

    def rollback(self, items):
        problems = []
        for item in reversed(items):
            path, folder, prior, staged, stage = item
            try:
                self.verify_change(item)
                if prior:
                    fs['rename'](stage, path.name, folder, 2)
                else:
                    fs['rename'](path.name, stage, folder, 1)
                    self.recovery.append(str(path.parent / stage))
                os.fsync(folder)
                self.check_dir(path.parent, folder)
                restored = read_optional(path.name, folder)
                require((same_file(restored, prior) if restored and prior else restored is prior)
                        and same_file(fs['owned_file'](stage, folder), staged), f'Rollback readback failed: {path}')
            except ERRORS as exc:
                problems.append(str(exc))
        return problems

    def apply(self, palette, grant):
        require(isinstance(grant, dict) and grant.get('enabled') is True and isinstance(grant.get('original'), str)
                and grant == self.grant(grant['original']) and (self.active in SLOTS or self.active == grant['original']),
                'GTK approval is missing or the reviewed provider, root, bridges or base changed. Review again.')
        self.check(grant)
        css = render(palette, self.variants)
        assets = self.assets()
        current = {path.name: snap[1] for path, snap in assets.items() if snap and
                   (self.active in path.parts or path.name == 'gtk4.css')}
        if self.active in SLOTS and current == css:
            return dict(status='unchanged')
        name = SLOTS[1] if self.active == SLOTS[0] else SLOTS[0]
        dest = {path: css[path.name] for path in assets if name in path.parts or path.name == 'gtk4.css'}
        start, end = self.span
        next_data = self.initial[1][:start] + name.encode() + self.initial[1][end:]
        next_values, _ = config_values(next_data)
        try:
            fs['live_permission']('gtk-stage')
            self.check(grant)
            require(self.provider_file() == self.initial and self.provider.values() == (self.serial, self.values)
                    and self.assets() == assets, 'GTK targets or the active settings changed before staging.')
            with ExitStack() as staging:
                imported_css = None
                for path, data in dest.items():
                    if assets[path] and assets[path][1] == data:
                        continue
                    folder = self.folder(path.parent, create=True)
                    stage = self.stage_file(self.root / path, folder, assets[path], data, path)
                    if path.name == 'gtk4.css':
                        # A fresh app can read the import without any provider reload.
                        imported_css = staging.enter_context(stage)
                    else:
                        require(self.provider.values() == (self.serial, self.values),
                                'Active XSETTINGS changed before an inactive slot write.')
                        with stage as item:
                            self.check_staged(item)
                            self.exchange(item)
                fs['live_permission']('gtk-reload')
                provider_config = staging.enter_context(
                    self.stage_file(self.config, self.provider_dir, self.initial, next_data))
                self.check(grant)
                for path, data in dest.items():
                    if path.name == 'gtk4.css' and imported_css is not None:
                        self.check_staged(imported_css)
                    else:
                        entry = self.asset(path, self.folder(path.parent))
                        require(entry and entry[1] == data, f'Staged GTK output changed: {path}')
                require(self.provider_file() == self.initial and self.provider.values() == (self.serial, self.values),
                        'xsettingsd config or active map changed before activation.')
                self.check_staged(provider_config)
                # A native reload can see the exchange immediately. Ask only
                # after the recovery record and all preflight checks are done.
                fs['live_permission']('gtk-signal')
                self.check(grant)
                # An editor can replace either entry while consent is pending.
                self.check_staged(provider_config)
                self.exchange(provider_config)
                if imported_css is not None:
                    self.check_staged(imported_css)
                    self.exchange(imported_css)
            self.check(grant)
            for item in self.changed:
                self.verify_change(item)
            for path, data in dest.items():
                entry = self.asset(path, self.folder(path.parent))
                require(entry and entry[1] == data, f'GTK output changed before signalling: {path}')
            with self.provider.isolated_selection():
                require(self.policy() == grant and self.provider_file()[1] == next_data
                        and self.provider.values() == (self.serial, self.values),
                        'xsettingsd config or active map changed at activation.')
                signal.pidfd_send_signal(self.provider.pidfd, signal.SIGHUP)
            self.provider.wait(self.serial, next_values)
            self.check(grant)
            for item in self.changed:
                self.verify_change(item)
            return dict(status='published', active=name, recovery=self.recovery)
        except ERRORS as exc:
            provider_changes = [item for item in self.changed if item[0] == self.config]
            problems = self.rollback(provider_changes)
            if provider_changes and not problems:
                # A native reload could have consumed the replacement even if
                # this worker never reached its signal.
                try:
                    with self.provider.isolated_selection():
                        serial, values = self.provider.values()
                        require(self.provider_file()[1] == self.initial[1] and values in (self.values, next_values),
                                'Refusing to resignal after provider/config drift.')
                        signal.pidfd_send_signal(self.provider.pidfd, signal.SIGHUP)
                    self.provider.wait(serial, self.values)
                except ERRORS as rollback_error:
                    problems.append(str(rollback_error))
            # Do not withdraw assets the provider may still be selecting.
            if not problems:
                problems = self.rollback([item for item in self.changed if item[0] != self.config])
            return dict(status='partial' if problems else 'blocked', reason=str(exc),
                        rollback=problems, recovery=self.recovery)


def inspect(config, live_hooks):
    with ExitStack() as stack:
        return Integration(config, live_hooks, stack).review()


def publish(config, palette, expected_policy, live_hooks):
    with ExitStack() as stack:
        return Integration(config, live_hooks, stack, write=True).apply(palette, expected_policy)


@contextmanager
def approval_write(config, live_hooks, token, policy, already_locked=False):
    with ExitStack() as stack:
        integration = Integration(config, live_hooks, stack, write=True, already_locked=already_locked)

        def check():
            # Reopen and reverify inputs after the caller's live consent check.
            with ExitStack() as current:
                plan = Integration(config, live_hooks, current, write=True, locked=integration).review()
                require(plan['token'] == token and plan['policy'] == policy, 'GTK review changed; review again.')

        plan = integration.review()
        require(plan['token'] == token and plan['policy'] == policy, 'GTK review changed; review again.')
        yield check


def main(args):
    try:
        op, config, live_hooks, *rest = args
        live_hooks = decode(live_hooks)
        if op == 'publish' and len(rest) == 2:
            return publish(config, decode(rest[0]), decode(rest[1]), live_hooks)
        if op == 'inspect' and not rest:
            return inspect(config, live_hooks)
        raise ValueError('Unknown GTK integration action or arguments.')
    except ERRORS as exc:
        return dict(status='blocked', reason=str(exc))


if __name__ == '__main__':
    print(json.dumps(main(sys.argv[1:])))
