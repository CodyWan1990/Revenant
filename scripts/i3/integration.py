#!/usr/bin/env python3
"""Verify and publish owned include files; optionally reload the verified i3 session."""
from contextlib import ExitStack, contextmanager
import errno
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import runpy
import shutil
import socket
import stat
import struct
import subprocess
import sys
import time
import uuid


SHELL_PATH = Path(os.path.abspath(__file__)).parents[2]
SHELL = SHELL_PATH.resolve()
config_lock = runpy.run_path(str(SHELL / 'scripts/i3/i3_config.py'))['config_lock']
_io = runpy.run_path(str(SHELL / 'scripts/shared/integration_io.py'))
HEX = _io['HEX']
DIR = _io['DIR']
LIMIT = _io['LIMIT']
file_stamp = _io['file_stamp']
identity = _io['identity']
link_chain = _io['link_chain']
live_permission = _io['live_permission']
mount = _io['mount']
opened = _io['opened']
owned_dir = _io['owned_dir']
owned_file = _io['owned_file']
path_arg = _io['path_arg']
rename = _io['rename']
snapshot = _io['snapshot']
unique_object = _io['unique_object']
RULES = SHELL / 'i3/revenant.config'
HUB = 'revenant.config'
COLORS = 'colors.config'
PLACEHOLDER = b'# No colours published yet. Your existing i3 colours are unchanged.\n'
CLASSES = {
    'focused': 'blue bg fg blue blue',
    'focused_inactive': 'selection bg fg selection selection',
    'unfocused': 'selection bg fg selection selection',
    'urgent': 'red bg fg red red',
    'placeholder': 'selection bg fg selection selection',
    'background': 'bg',
}
IPC_HEADER = struct.Struct('=6sII')
RELOAD_ERRORS = (OSError, ValueError, RuntimeError, subprocess.SubprocessError)


def include(path):
    # i3 wordexp does not preserve quoted spaces; backslash-space does.
    text = str(path)
    if not re.fullmatch(r'[\w./ +-]+', text):
        raise ValueError(f'Cannot safely generate an i3 include for {text!r}.')
    return 'include ' + text.replace(' ', '\\ ')


def render(palette):
    keys = set('bg fg selection blue red'.split())
    if not isinstance(palette, dict) or set(palette) != keys or any(
            not isinstance(value, str) or not HEX.fullmatch(value) for value in palette.values()):
        raise ValueError('The active palette does not contain five opaque RGB colours.')
    return ''.join(f'client.{name} ' + ' '.join(palette[key].lower() for key in fields.split()) + '\n'
                   for name, fields in CLASSES.items()).encode()


def load_palette(path):
    with opened(path_arg(path), os.O_RDONLY | os.O_NONBLOCK) as fd:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_size > LIMIT:
            raise ValueError('The active theme is not a readable theme file.')
        with os.fdopen(os.dup(fd), 'rb') as stream:
            data = stream.read(LIMIT + 1)
        if len(data) > LIMIT or file_stamp(info) != file_stamp(os.fstat(fd)):
            raise ValueError('The active theme changed while reading it.')
    theme = json.loads(data)
    if not isinstance(theme, dict) or not isinstance(theme.get('palette'), dict):
        raise ValueError('The active theme has no palette.')
    palette = theme['palette']
    fg = palette.get('fg')
    result = {}
    for key in ('bg', 'fg', 'selection', 'blue', 'red'):
        value = palette.get(key, fg)
        result[key] = '#' + value.removeprefix('#') if isinstance(value, str) else value
    return result


def marked(path, body):
    digest = hashlib.sha256(os.fsencode(path) + b'\0' + body).hexdigest()
    return f'# Revenant i3 integration v1: {digest}\n'.encode() + body


def validate_owned_colors(path, contents):
    _, _, body = contents.partition(b'\n')
    if body == PLACEHOLDER and marked(path, body) == contents:
        return
    try:
        focused, inactive, _, urgent, _, _ = body.decode('ascii').splitlines()
        _, blue, bg, fg, _, _ = focused.split()
        selection = inactive.split()[1]
        red = urgent.split()[1]
        palette = dict(bg=bg, fg=fg, selection=selection, blue=blue, red=red)
        if marked(path, render(palette)) == contents:
            return
    except (ValueError, IndexError):
        pass
    raise ValueError(f'Colours are foreign or have been edited; left untouched: {path}')


def socket_filter():
    # Linux audit architecture and native syscall numbers (socket, socketpair).
    abi = {'x86_64': (0xc000003e, 41, 53), 'aarch64': (0xc00000b7, 198, 199)}
    machine = os.uname().machine
    if machine not in abi:
        raise ValueError(f'Offline verification has no socket isolation policy for {machine}.')
    arch, socket, socketpair = abi[machine]
    load_word, jump_eq, jump_ge, ret = 0x20, 0x15, 0x35, 0x06
    kill, allow, deny = 0x80000000, 0x7fff0000, 0x00050000 | errno.EPERM
    code = [(load_word, 0, 0, 4),  # seccomp_data.arch
            (jump_eq, 1, 0, arch), (ret, 0, 0, kill),
            (load_word, 0, 0, 0)]  # seccomp_data.nr
    if machine == 'x86_64':
        # Reject x32, including the bare 512+ syscall numbers on older kernels.
        code += [(jump_ge, 0, 1, 512), (ret, 0, 0, kill)]
    # Close alternate routes to socket FDs: io_uring_setup and pidfd_getfd.
    for syscall in (socket, socketpair, 425, 438):
        code += [(jump_eq, 0, 1, syscall), (ret, 0, 0, deny)]
    code.append((ret, 0, 0, allow))
    return b''.join(struct.pack('=HBBI', *instruction) for instruction in code)


def sandbox_check(main, overlays=(), draft=False, session_env=None):
    i3 = shutil.which('i3')
    bwrap = shutil.which('bwrap')
    if not i3 or not bwrap:
        raise ValueError('Offline verification requires i3 with include support and bubblewrap; nothing was published.')
    # i3 uses wordexp on include patterns, which can start /bin/sh even in
    # check mode. Mask that interpreter. A read-only bind still exposes pathname
    # sockets, so require a seccomp policy before starting the parser.
    command = [bwrap, '--unshare-all', '--new-session', '--die-with-parent',
               '--ro-bind', '/', '/', '--dev', '/dev', '--proc', '/proc',
               '--ro-bind', '/dev/null', str(Path('/bin/sh').resolve(strict=True))]
    env = dict(os.environ)
    for key in ('DISPLAY', 'WAYLAND_DISPLAY', 'XAUTHORITY', 'I3SOCK',
                'DBUS_SESSION_BUS_ADDRESS', 'DBUS_SYSTEM_BUS_ADDRESS'):
        env.pop(key, None)
    with ExitStack() as stack:
        policy = os.memfd_create('revenant-i3-seccomp')
        stack.callback(os.close, policy)
        program = socket_filter()
        if os.write(policy, program) != len(program):
            raise OSError('Could not stage the offline socket isolation policy.')
        os.lseek(policy, 0, os.SEEK_SET)
        command += ['--seccomp', str(policy)]
        fds = [policy]
        parser_env = env if session_env is None else session_env
        if session_env is not None:
            # Apply peer variables inside the sandbox, not to bwrap's loader
            # and not in the public command line (environment can hold secrets).
            options = os.memfd_create('revenant-i3-environment')
            stack.callback(os.close, options)
            with os.fdopen(os.dup(options), 'wb') as stream:
                stream.write(b'--clearenv\0')
                for key, value in session_env.items():
                    stream.write(b'--setenv\0' + os.fsencode(key) + b'\0' + os.fsencode(value) + b'\0')
            os.lseek(options, 0, os.SEEK_SET)
            command += ['--args', str(options)]
            fds.append(options)
        if draft:
            command += ['--tmpfs', '/run']
            env['XDG_RUNTIME_DIR'] = '/run'
        elif parser_env.get('XDG_RUNTIME_DIR'):
            runtime = path_arg(parser_env['XDG_RUNTIME_DIR']).resolve(strict=True)
            if not (runtime / 'i3').is_dir():
                # Preserve include expansions and existing entries, but let
                # i3 initialize its log only in a disposable upper layer.
                command += ['--overlay-src', str(runtime), '--tmp-overlay', str(runtime)]
        for path, data in overlays:
            fd = os.memfd_create('revenant-i3')
            stack.callback(os.close, fd)
            with os.fdopen(os.dup(fd), 'wb') as stream:
                stream.write(data)
            os.lseek(fd, 0, os.SEEK_SET)
            fds.append(fd)
            command += ['--file' if draft else '--ro-bind-data', str(fd), str(path)]
        result = subprocess.run(command + ['--', i3, '-V', '-C', '-c', str(main)], env=env,
                                stdin=subprocess.DEVNULL, pass_fds=fds, capture_output=True, timeout=10)
    stdout = result.stdout.decode('utf-8')
    stderr = result.stderr.decode('utf-8', errors='replace')
    # Older/current i3 may try to initialize an errorlog even in check mode.
    if stderr == 'mkdtemp(): Read-only file system\nCould not initialize errorlog\n':
        stderr = ''
    stderr = '\n'.join(line for line in stderr.splitlines()
                       if not re.fullmatch(r'Could not initialize errorlog on .*: Read-only file system', line))
    if result.returncode or stderr:
        detail = (stderr or stdout)[-550:].strip() or f'no diagnostic (exit {result.returncode})'
        raise ValueError(f'i3 offline verification failed: {detail}')
    graph = []
    parsed = False
    for line in stdout.splitlines():
        prefix, separator, text = line.partition(' - ')
        if not separator or not prefix or prefix[0].isspace():
            continue
        if text == f'Parsing configfile {main}':
            parsed = True
        if text.startswith('Including config file '):
            path = path_arg(text.removeprefix('Including config file '))
            graph.append(path)
        elif text.startswith(('Skipping ', 'ERROR:', 'Could not ', 'wordexp')):
            raise ValueError(f'i3 did not verify the include graph: {text}')
    if not parsed:
        raise ValueError('Cannot recognize the i3 verbose config output; verify manually.')
    return graph


def check_order(graph, expected):
    # i3's include log is already realpath(3) canonical. Do not match basenames,
    # resolve a nonexistent log entry speculatively, or search raw config text.
    if not any(graph[i:i + len(expected)] == expected for i in range(len(graph))):
        raise ValueError('The selected config did not parse the exact hub, shipped rules, and colours in order.')
    if any(graph.count(path) != 1 for path in expected):
        raise ValueError('The selected config includes duplicate integration files.')


def write_stage(parent, name, data):
    fd = os.open(name, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=parent)
    with os.fdopen(fd, 'wb') as stream:
        stream.write(data)
        stream.flush()
        os.fsync(stream.fileno())


def display_socket():
    if not os.environ.get('DISPLAY'):
        raise ValueError('An active X11 display is required to verify the i3 session.')
    env = dict(os.environ)
    inherited = env.pop('I3SOCK', '')
    i3 = shutil.which('i3')
    if not i3:
        raise ValueError('i3 is unavailable for display socket discovery.')
    result = subprocess.run([i3, '--get-socketpath'], env=env, capture_output=True, timeout=3, check=True)
    path = path_arg(result.stdout.decode('utf-8').removesuffix('\n')).resolve(strict=True)
    if inherited and path_arg(inherited).resolve(strict=True) != path:
        raise ValueError('I3SOCK disagrees with the active display; no reload sent.')
    info = path.stat()
    if not stat.S_ISSOCK(info.st_mode) or info.st_uid != os.getuid():
        raise ValueError('The display did not identify a user-owned i3 socket.')
    return i3, path, file_stamp(info)


def ipc(conn, kind, payload=b''):
    deadline = time.monotonic() + 3

    def read(size):
        data = bytearray()
        while len(data) < size:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise TimeoutError('Timed out waiting for i3 IPC.')
            conn.settimeout(remaining)
            chunk = conn.recv(size - len(data))
            if not chunk:
                raise ValueError('i3 closed the IPC connection before its full reply.')
            data.extend(chunk)
        return data

    conn.settimeout(3)
    conn.sendall(IPC_HEADER.pack(b'i3-ipc', len(payload), kind) + payload)
    magic, size, reply_kind = IPC_HEADER.unpack(read(IPC_HEADER.size))
    if magic != b'i3-ipc' or reply_kind != kind or size > 8 * LIMIT:
        raise ValueError('The i3 IPC reply could not be verified.')
    return json.loads(read(size).decode('utf-8'), object_pairs_hook=unique_object)


def peer_environment(pid):
    items = Path(f'/proc/{pid}/environ').read_bytes().split(b'\0')
    return dict(os.fsdecode(item).split('=', 1) for item in items if b'=' in item)


def reload_target(pid, reported):
    # i3 remembers an explicit -c, but otherwise repeats its config search
    # on reload. A newly present higher-priority file can shadow a fallback.
    peer = Path(f'/proc/{pid}')
    argv = (peer / 'cmdline').read_bytes().rstrip(b'\0').split(b'\0')[1:]
    env = peer_environment(pid)
    if b'-c' in argv:
        pos = argv.index(b'-c')
        selected = path_arg(os.fsdecode(argv[pos + 1])) if pos + 1 < len(argv) else None
    else:
        # Support only the first default candidate; do not guess the
        # running binary's build-time system paths or legacy fallbacks.
        home = path_arg(env['HOME']) if env.get('HOME') else None
        config_home = path_arg(env['XDG_CONFIG_HOME']) if env.get('XDG_CONFIG_HOME') else (home / '.config' if home else None)
        selected = config_home / 'i3/config' if config_home else None
    if selected != reported:
        raise ValueError('Cannot verify which main config i3 will select on reload; reload manually.')
    return env


class ApprovalRequired(ValueError):
    pass


class ActiveMainMismatch(ApprovalRequired):
    pass


class PublicationError(ValueError):
    def __init__(self, message, recovery):
        super().__init__(message)
        self.recovery = str(recovery)


class Integration:
    def __init__(self, root, main, pin, palette, stack):
        self.stack = stack
        self.root = path_arg(root)
        config_home = os.environ.get('XDG_CONFIG_HOME') or str(Path.home() / '.config')
        if self.root != path_arg(config_home) / SHELL_PATH.name:
            raise ValueError('The settings path does not match this Revenant instance.')
        self.real = self.root.resolve(strict=True)
        if self.root.parent.resolve(strict=True) != self.root.parent:
            raise ValueError('Linked parents of the Revenant config directory are not supported.')
        if self.root.is_symlink():
            if not pin:
                raise ApprovalRequired(f'Linked settings root. Inspect and explicitly enter this resolved path: {self.real}')
            if path_arg(pin) != self.real or self.real.name != self.root.name:
                raise ApprovalRequired('The pinned settings path does not match the linked root.')
        elif pin and path_arg(pin) != self.real:
            raise ApprovalRequired('The pinned settings path does not match the current root.')
        self.link = self.link_stamp()
        if self.real.is_relative_to(SHELL) or SHELL.is_relative_to(self.real):
            raise ValueError('The settings root overlaps the shell code.')
        if (self.root.parent / 'i3').resolve().is_relative_to(self.real) or self.real.is_relative_to(
                (self.root.parent / 'i3').resolve()):
            raise ValueError('The settings root overlaps i3 configuration.')
        with opened(self.real.parent, DIR) as parent:
            # Paths' normal mkdir and Stow's package directories may be 0775.
            # Only this outer, pinned directory may be group-writable; the
            # managed tree below is private and checked independently.
            self.root_fd = owned_dir(self.real.name, parent, mask=0o002)
        stack.callback(os.close, self.root_fd)
        self.logical_hub = self.root / 'integrations/i3' / HUB
        self.folder = self.real / 'integrations/i3'
        self.hub = self.folder / HUB
        self.colors = self.folder / COLORS
        self.main_arg = path_arg(main) if main else None
        self.pin = pin
        self.grant = ''
        self.palette = palette
        self.hub_data = marked(self.hub, (include(RULES) + '\ninclude colors.config\n').encode())
        self.placeholder = marked(self.colors, PLACEHOLDER)
        self.root_check()

    def link_stamp(self):
        return file_stamp(self.root.lstat()), os.readlink(self.root) if self.root.is_symlink() else ''

    def root_check(self):
        with opened(self.real, DIR) as current:
            if (self.root.resolve(strict=True) != self.real or identity(current) != identity(self.root_fd)
                    or mount(current) != mount(self.root_fd)):
                raise ValueError('Settings root changed; review the resolved path and plan again.')
        # Directory timestamps change when we create integrations; the link's
        # identity and bytes must not change, even if it still resolves here.
        if self.link[1] and self.link_stamp() != self.link:
            raise ValueError('Settings link changed; inspect and plan again.')

    def open_dir(self, name, parent):
        try:
            fd = owned_dir(name, parent)
        except FileNotFoundError:
            return None
        self.stack.callback(os.close, fd)
        return fd

    def inspect(self, *, review=False):
        self.root_check()
        self.integration_fd = self.open_dir('integrations', self.root_fd)
        self.folder_fd = None if self.integration_fd is None else self.open_dir('i3', self.integration_fd)
        self.files = None
        if self.folder_fd is not None:
            self.files = tuple(owned_file(name, self.folder_fd) for name in (HUB, COLORS))
            if self.files[0][1] != self.hub_data:
                raise ValueError(f'Hub is foreign, edited, or points to different shell code: {self.hub}')
            validate_owned_colors(self.colors, self.files[1][1])
        self.rule_stamp = snapshot(RULES)
        result = dict(include=include(self.logical_hub), root=str(self.real), hub=str(self.hub),
                      colors=str(self.colors), rules=str(RULES), status='manual', action='')
        self.graph_stamps = []
        self.graph = []
        self.main = None
        self.candidate = self.placeholder
        if self.files is None:
            result.update(status='draft', action='create')
        elif self.main_arg is not None:
            self.main_links = link_chain(self.main_arg)
            self.main = self.main_arg.resolve(strict=True)
            if self.main.is_relative_to(self.real) or self.main.is_relative_to(SHELL):
                raise ValueError('Select your actual external i3 configuration, not an integration file.')
            if review:
                self.candidate = self.files[1][1]
            else:
                palette = load_palette(self.palette) if isinstance(self.palette, str) else self.palette
                self.candidate = marked(self.colors, render(palette))
            expected = [self.hub, RULES, self.colors]
            main_stamp = snapshot(self.main)
            graph = sandbox_check(self.main)
            check_order(graph, expected)
            legacy = (self.root / 'i3-colors.config').resolve()
            if legacy in graph:
                raise ValueError(f'The legacy colours are still included: {legacy}. Replace only that include manually.')
            self.graph_stamps = [(path, snapshot(path)) for path in [self.main] + graph]
            if self.graph_stamps[0][1] != main_stamp:
                raise ValueError('The selected i3 config changed during verification.')
            proposed = sandbox_check(self.main, [(self.colors, self.candidate)])
            check_order(proposed, expected)
            if proposed != graph:
                raise ValueError('The candidate changed the i3 include graph; nothing was published.')
            self.graph = graph
            result.update(status='verified', action='publish', config=str(self.main),
                          includes=[str(path) for path in graph], preview=self.candidate.decode())
        stamp = (self.link if self.link[1] else None, identity(self.root_fd), mount(self.root_fd),
                 None if self.integration_fd is None else identity(self.integration_fd),
                 self.files, self.rule_stamp, self.graph_stamps, self.candidate, result)
        result['token'] = hashlib.sha256(repr(stamp).encode()).hexdigest()
        self.recheck()
        return result

    def approval(self):
        # Do not include our replaceable output or directory ctimes. Creation,
        # adoption and manual publish tokens never constitute durable consent.
        graph = [(str(path), stamp) for path, stamp in self.graph_stamps if path != self.colors]
        dirs = [identity(fd) for fd in (self.root_fd, self.integration_fd, self.folder_fd)]
        stamp = (str(self.root), str(self.real), self.pin, self.link if self.link[1] else None,
                 dirs, str(self.main_arg), str(self.main), self.main_links, graph)
        fingerprint = hashlib.sha256(json.dumps(stamp, separators=(',', ':')).encode()).hexdigest()
        return dict(version=1, main=str(self.main_arg), pin=self.pin, fingerprint=fingerprint)

    def policy(self):
        stamp, data = owned_file('settings.json', self.root_fd)
        settings = json.loads(data.decode('utf-8'), object_pairs_hook=unique_object)
        plugin = settings.get('plugins', {}).get('i3Settings', {})
        disabled = settings.get('theme', {}).get('hooksDisabled', [])
        backend = settings.get('wm', {}).get('backend', 'auto')
        if (plugin.get('enabled', True) is not True or backend not in ('auto', 'i3')
                or not isinstance(disabled, list) or not all(isinstance(i, str) for i in disabled)):
            raise ValueError('i3 Settings is off or its saved policy is invalid.')
        # Match the hook runner's ID, precedence and executable checks.
        custom_hook_enabled = runpy.run_path(str(SHELL / 'scripts/theming/theme-hooks.py'))['custom_hook_enabled']
        live = json.loads(os.environ.get('REVENANT_I3_HOOKS_DISABLED', 'null'))
        if custom_hook_enabled(self.real, 'i3') and ('i3' not in disabled or (live is not None and 'i3' not in live)):
            raise ValueError('An enabled custom i3 theme hook competes with i3 Settings. Disable it in Settings → Shell → Plugins → Personal.')
        if file_stamp(os.stat('settings.json', dir_fd=self.root_fd, follow_symlinks=False)) != stamp:
            raise ValueError('Settings changed during verification.')
        integration = plugin.get('integration', {'publish': False})
        if not isinstance(integration, dict):
            raise ValueError('The saved i3 integration policy is invalid.')
        return integration, hashlib.sha256(data).hexdigest(), stamp

    def check_approval(self, reload_id=''):
        try:
            integration, _, _ = self.policy()
            approval = integration['approval']
            if (integration['publish'] is not True or type(approval['version']) is not int
                    or approval != dict(self.approval(), id=self.grant)):
                raise ApprovalRequired('The reviewed approval is missing or changed.')
            if reload_id:
                reload = integration.get('reloadApproval')
                if (not re.fullmatch('[0-9a-f]{32}', reload_id) or reload_id == self.grant
                        or integration.get('reload') is not True or not isinstance(reload, dict)
                        or type(reload.get('version')) is not int
                        or reload != dict(version=1, id=reload_id, publishId=self.grant,
                                          fingerprint=approval['fingerprint'])):
                    raise ApprovalRequired('The separate saved reload approval is missing or changed.')
        except (OSError, ValueError, KeyError, TypeError, AttributeError) as exc:
            action = 'reload' if reload_id else 'publication'
            failure = ApprovalRequired if isinstance(exc, ApprovalRequired) else ValueError
            raise failure(f'Automatic {action} is not authorized on disk; review again: {exc}') from exc

    @staticmethod
    @contextmanager
    def session():
        endpoint = display_socket()
        i3, path, _ = endpoint
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as conn:
            conn.settimeout(3)
            conn.connect(str(path))
            pid, uid, _ = struct.unpack('=iII', conn.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, 12))
            peer = Path(f'/proc/{pid}')
            if (uid != os.getuid() or not os.path.samefile(peer / 'exe', i3)
                    or not os.path.samefile(peer / 'ns/mnt', '/proc/self/ns/mnt') or display_socket() != endpoint):
                raise ValueError('Cannot verify the active i3 IPC peer.')
            start = (peer / 'stat').read_text().rsplit(')', 1)[1].split()[19]
            yield conn, endpoint, (pid, start)

    def loaded(self, conn, *, exact_colors):
        version = ipc(conn, 7)
        name = version.get('loaded_config_file_name') if isinstance(version, dict) else None
        if not isinstance(name, str):
            raise ValueError('The active i3 peer did not report its main config.')
        if path_arg(name).resolve(strict=True) != self.main:
            raise ActiveMainMismatch('The running i3 session uses a different main config.')
        config = ipc(conn, 9)
        entries = config.get('included_configs') if isinstance(config, dict) else None
        if not isinstance(entries, list) or len(entries) != len(self.graph_stamps):
            raise ValueError('i3 did not report the full ordered config graph; reload manually.')
        digests = []
        for entry, (path, (_, expected)) in zip(entries, self.graph_stamps):
            raw = entry.get('raw_contents') if isinstance(entry, dict) else None
            if not isinstance(raw, str) or entry.get('path') != str(path):
                raise ValueError('The running i3 session has a different ordered config graph.')
            data = raw.encode('utf-8')
            digest = hashlib.sha256(data).hexdigest()
            if path == self.colors and not exact_colors:
                validate_owned_colors(path, data)
            elif digest != expected:
                raise ValueError(f'i3 is not using the verified bytes for {path}.')
            digests.append(digest)
        return name, link_chain(path_arg(name)), digests

    def witness(self, conn, endpoint, peer):
        loaded = self.loaded(conn, exact_colors=False)
        env = reload_target(peer[0], path_arg(loaded[0]))
        return hashlib.sha256(repr((endpoint, peer, loaded, env)).encode()).hexdigest(), env

    def reload(self, session, before, env, reload_id):
        conn, endpoint, peer = session
        if sandbox_check(self.main, session_env=env) != self.graph:
            raise ValueError('The resolved i3 include graph changed; no reload sent.')
        if (display_socket() != endpoint or self.loaded(conn, exact_colors=False) != before
                or reload_target(peer[0], path_arg(before[0])) != env):
            raise ValueError('The active i3 session or its loaded config changed; no reload sent.')
        self.recheck()
        self.check_approval(reload_id)
        if before[2] == [digest for _, (_, digest) in self.graph_stamps]:
            return False
        # Ask after the sandbox check, but the prompt itself can outlast
        # the reviewed files, saved approval, or active session.
        live_permission('reload', '; no reload sent')
        if sandbox_check(self.main, session_env=env) != self.graph:
            raise ValueError('The resolved i3 include graph changed; no reload sent.')
        if (display_socket() != endpoint or self.loaded(conn, exact_colors=False) != before
                or reload_target(peer[0], path_arg(before[0])) != env):
            raise ValueError('The active i3 session or its loaded config changed; no reload sent.')
        self.recheck()
        self.check_approval(reload_id)
        # The final graph check can outlast the first live authorization.
        live_permission('reload', '; no reload sent')
        try:
            reply = ipc(conn, 0, b'reload')
            if (not isinstance(reply, list) or len(reply) != 1 or not isinstance(reply[0], dict)
                    or reply[0].get('success') is not True):
                raise ValueError('i3 did not positively acknowledge reload.')
            if display_socket() != endpoint:
                raise ValueError('The active i3 endpoint changed after the command.')
            after = self.loaded(conn, exact_colors=True)
            if after[:2] != before[:2] or reload_target(peer[0], path_arg(after[0])) != env:
                raise ValueError('The loaded i3 config path or launch context changed.')
        except RELOAD_ERRORS as exc:
            # i3 has no compare-and-reload IPC. Never retry or undo publication
            # once a reload may have been dispatched.
            failure = ApprovalRequired if isinstance(exc, ApprovalRequired) else ValueError
            raise failure(f'Reload was not confirmed; it may have run: {exc}') from exc
        return True

    def check_dir(self, name, current, parent):
        try:
            with opened(name, DIR, parent) as fd:
                if current is not None and identity(fd) == identity(current) and mount(fd) == mount(current):
                    return
        except FileNotFoundError:
            if current is None:
                return
        raise ValueError(f'Integration destination changed: {name}; plan again.')

    def recheck(self, files=True):
        self.root_check()
        self.check_dir('integrations', self.integration_fd, self.root_fd)
        if self.integration_fd is not None:
            self.check_dir('i3', self.folder_fd, self.integration_fd)
        if self.files is not None:
            if (owned_file(HUB, self.folder_fd) != self.files[0]
                    or (files and owned_file(COLORS, self.folder_fd) != self.files[1])):
                raise ValueError('Managed files changed during planning; plan again.')
        if snapshot(RULES) != self.rule_stamp:
            raise ValueError('The shipped i3 rules changed during verification.')
        if self.main is not None and (self.main_arg.resolve(strict=True) != self.main
                                      or link_chain(self.main_arg) != self.main_links):
            raise ValueError('The selected i3 config link changed during verification.')
        if any(snapshot(path) != stamp for path, stamp in self.graph_stamps if files or path != self.colors):
            raise ValueError('The selected i3 config or its includes changed during verification.')

    def create(self):
        draft = Path('/run/revenant-i3-draft')
        main = draft / 'config'
        hub = draft / HUB
        graph = sandbox_check(main, [(main, ('font pango:monospace 8\n' + include(hub) + '\n').encode()),
                                     (hub, self.hub_data), (draft / COLORS, self.placeholder)], draft=True)
        check_order(graph, [hub, RULES, draft / COLORS])
        self.recheck()
        if self.integration_fd is None:
            os.mkdir('integrations', 0o700, dir_fd=self.root_fd)
            self.integration_fd = owned_dir('integrations', self.root_fd)
            self.stack.callback(os.close, self.integration_fd)
            os.fsync(self.root_fd)
        parent = self.integration_fd
        stage = '.i3-draft-' + uuid.uuid4().hex
        os.mkdir(stage, 0o700, dir_fd=parent)
        installed = False
        try:
            with opened(stage, DIR, parent) as fd:
                write_stage(fd, COLORS, self.placeholder)
                write_stage(fd, HUB, self.hub_data)
                os.fsync(fd)
                self.recheck()
                rename(stage, 'i3', parent, 1)
                installed = True
                os.fsync(parent)
                self.check_dir('integrations', parent, self.root_fd)
                self.check_dir('i3', fd, parent)
                self.root_check()
                if owned_file(HUB, fd)[1] != self.hub_data or owned_file(COLORS, fd)[1] != self.placeholder:
                    raise ValueError('The draft files changed during creation.')
        except (OSError, ValueError) as exc:
            if installed:
                raise ValueError(f'Hub creation could not be confirmed; inspect {self.folder}: {exc}') from exc
            raise
        finally:
            if not installed:
                with opened(stage, DIR, parent) as fd:
                    for name in (HUB, COLORS):
                        try:
                            os.unlink(name, dir_fd=fd)
                        except FileNotFoundError:
                            pass
                os.rmdir(stage, dir_fd=parent)

    def publish(self, live_check=None):
        if self.grant:
            self.check_approval()
        if self.files[1][1] == self.candidate:
            return dict(status='unchanged')
        fd = self.folder_fd
        stage = '.colors-recovery-' + uuid.uuid4().hex
        recovery = self.folder / stage
        exchanged = False
        try:
            write_stage(fd, stage, self.candidate)
            staged = owned_file(stage, fd)
            if self.grant and sandbox_check(self.main) != self.graph:
                raise ValueError('The i3 include graph changed before publication; review again.')
            self.recheck()
            if self.grant:
                self.check_approval()
            if live_check is not None:
                live_check()
                live_permission('publish', '; no colours written')
            rename(stage, COLORS, fd, 2)
            exchanged = True
            try:
                os.fsync(fd)
                if sandbox_check(self.main) != self.graph:
                    # A glob or external include alias can change without
                    # altering a single file in the verified graph.
                    raise ValueError('The selected i3 include graph changed during publication.')
                self.recheck(files=False)
                # rename affects ctime. For the staged overlay the only graph
                # entry allowed to change is the already checked colours file.
                published = owned_file(COLORS, fd)
                if (not same_file(owned_file(stage, fd), self.files[1])
                        or not same_file(published, staged)):
                    raise ValueError('Colours changed during publication.')
                if self.grant:
                    self.check_approval()
                if live_check is not None:
                    live_check()
                    live_permission('publish')
            except (OSError, ValueError, subprocess.SubprocessError) as exc:
                try:
                    displaced = owned_file(stage, fd)
                    if not same_file(owned_file(COLORS, fd), staged):
                        raise ValueError('The published file already changed.')
                    rename(stage, COLORS, fd, 2)
                    os.fsync(fd)
                    self.root_check()
                    self.check_dir('integrations', self.integration_fd, self.root_fd)
                    self.check_dir('i3', fd, self.integration_fd)
                    if (not same_file(owned_file(COLORS, fd), displaced)
                            or not same_file(owned_file(stage, fd), staged)):
                        raise ValueError('Colours changed during rollback.')
                except (OSError, ValueError) as rollback_error:
                    raise PublicationError(f'Publication uncertain: {exc}. Rollback not confirmed: {rollback_error}.',
                                           recovery) from exc
                raise PublicationError(f'Publication refused and the displaced entry restored: {exc}.', recovery) from exc
        finally:
            # An editor may still hold either exchanged inode open, including
            # after our last check. Never unlink a displaced inode here.
            if not exchanged:
                try:
                    os.unlink(stage, dir_fd=fd)
                except FileNotFoundError:
                    pass
        self.files = self.files[0], published
        output_stamp = published[0], hashlib.sha256(published[1]).hexdigest()
        self.graph_stamps = [(path, output_stamp if path == self.colors else stamp)
                             for path, stamp in self.graph_stamps]
        return dict(status='published', recovery=str(recovery))

    def auto_lock(self, main):
        # Take the editor lock first; don't hold the settings root while waiting.
        deadline = time.monotonic() + 15
        while True:
            try:
                self.stack.enter_context(config_lock(main, True))
                break
            except BlockingIOError:
                if time.monotonic() >= deadline:
                    raise ValueError('The i3 config editor is still busy; no colours were applied.')
                time.sleep(.05)
        fcntl.flock(self.root_fd, fcntl.LOCK_EX)

    def auto_apply(self, reload_id, live):
        session = loaded = live_check = None
        result = {}

        def reload_failed(error):
            result['reloadError'] = str(error)
            if isinstance(error, ApprovalRequired):
                result['reloadRequiresReview'] = True

        if live:
            session = self.stack.enter_context(self.session())
            conn, endpoint, peer = session
            loaded = self.loaded(conn, exact_colors=False)
            env = peer_environment(peer[0])

            def live_check():
                if (display_socket() != endpoint or self.loaded(conn, exact_colors=False) != loaded
                        or peer_environment(peer[0]) != env
                        or sandbox_check(self.main, session_env=env) != self.graph):
                    raise ValueError('The active i3 session or its include graph changed during publication.')

            live_check()
        if reload_id:
            try:
                self.check_approval(reload_id)
                if session is None:
                    session = self.stack.enter_context(self.session())
                    conn, endpoint, peer = session
                    loaded = self.loaded(conn, exact_colors=False)
                elif self.loaded(conn, exact_colors=False) != loaded:
                    raise ValueError('The loaded i3 config changed before publication.')
                reload_env = reload_target(peer[0], path_arg(loaded[0]))
            except ActiveMainMismatch:
                raise
            except RELOAD_ERRORS as exc:
                reload_failed(exc)
        result.update(self.publish(live_check))
        if reload_id and 'reloadError' not in result:
            try:
                if self.reload(session, loaded, reload_env, reload_id):
                    result['reloaded'] = True
            except RELOAD_ERRORS as exc:
                reload_failed(exc)
        return result


def same_file(actual, expected):
    return actual[0][:-1] == expected[0][:-1] and actual[1] == expected[1]


def review_hub(operation, root, token, stack):
    # Discover from the authenticated peer, never the editor's fallback path.
    with Integration.session() as (conn, endpoint, peer):
        version = ipc(conn, 7)
        main = version.get('loaded_config_file_name') if isinstance(version, dict) else None
        if not isinstance(main, str):
            raise ValueError('The active i3 peer did not report its main config.')
        logical = path_arg(root)
        pin = str(logical.resolve(strict=True)) if logical.is_symlink() else ''
        integration = Integration(root, main, pin, None, stack)
        try:
            fcntl.flock(integration.root_fd, fcntl.LOCK_SH | fcntl.LOCK_NB)
        except BlockingIOError as exc:
            raise ValueError('An i3 hook or integration write is still running; review again after it finishes.') from exc
        policy, digest, settings_stamp = integration.policy()
        saved = policy.get('approval')
        if policy.get('publish') is True and isinstance(saved, dict):
            # Preserve a valid v1 grant's exact alias, pin and ID.
            saved_main, saved_pin = saved.get('main'), saved.get('pin')
            try:
                if (isinstance(saved_main, str) and isinstance(saved_pin, str)
                        and saved_pin in ({pin} if pin else {'', str(integration.real)})
                        and path_arg(saved_main).resolve(strict=True) == integration.main_arg.resolve(strict=True)):
                    integration.main_arg = path_arg(saved_main)
                    integration.pin = saved_pin
            except (OSError, ValueError):
                pass
        result = integration.inspect(review=True)
        if result['status'] != 'verified':
            raise ValueError('No loaded Revenant include hub. Automatic include setup is unavailable.')
        witness, env = integration.witness(conn, endpoint, peer)
        if sandbox_check(integration.main, session_env=env) != integration.graph:
            raise ValueError('The active i3 session resolves a different include graph.')
        integration.recheck()
        if (display_socket() != endpoint or integration.witness(conn, endpoint, peer)[0] != witness
                or integration.policy()[1:] != (digest, settings_stamp)):
            raise ValueError('The active i3 config or Settings changed during verification; review again.')
        proposal = hashlib.sha256(repr((result['token'], witness, digest, settings_stamp)).encode()).hexdigest()
        if operation == 'confirm-hub' and token != proposal:
            raise ValueError('The i3 approval plan changed; review again.')
        approval = integration.approval()
        if (policy.get('publish') is True and isinstance(saved, dict) and isinstance(saved.get('id'), str)
                and re.fullmatch('[0-9a-f]{32}', saved['id']) and type(saved.get('version')) is int
                and saved == dict(approval, id=saved['id'])):
            approval = saved
            reload = policy.get('reloadApproval')
            reload_id = reload.get('id') if isinstance(reload, dict) else None
            if isinstance(reload_id, str) and reload_id:
                integration.grant = saved['id']
                try:
                    integration.check_approval(reload_id)
                except ValueError:
                    pass
                else:
                    return dict(status='active')
        if operation == 'review-hub':
            return dict(status='hub-reviewed', token=proposal, config=str(integration.main),
                        loaded=main, root=str(integration.real), colors=str(integration.colors))
        if 'id' not in approval:
            approval['id'] = uuid.uuid4().hex
        reload = dict(version=1, id=uuid.uuid4().hex, publishId=approval['id'], fingerprint=approval['fingerprint'])
        settings_token = f'{settings_stamp[0]}:{settings_stamp[1]}:{digest}'
        return dict(status='hub-confirmed', settingsDigest=settings_token,
                    integration=dict(publish=True, approval=approval, reload=True, reloadApproval=reload))


def run(operation, root, main, pin, palette, token, reload_id=''):
    with ExitStack() as stack:
        if operation in ('review-hub', 'confirm-hub'):
            return review_hub(operation, root, token, stack)
        integration = Integration(root, main, pin, json.loads(palette), stack)
        locked_main = None
        if operation == 'auto-publish':
            if integration.main_arg is None:
                raise ValueError('Automatic i3 integration requires a selected main config.')
            locked_main = integration.main_arg.resolve(strict=True)
            integration.auto_lock(locked_main)
        elif operation != 'plan':
            try:
                if operation == 'publish' and integration.main_arg is not None:
                    locked_main = integration.main_arg.resolve(strict=True)
                    stack.enter_context(config_lock(locked_main, True))
                fcntl.flock(integration.root_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError as exc:
                raise ValueError('Another i3 integration write is in progress; plan again after it finishes.') from exc
        result = integration.inspect()
        if locked_main is not None and integration.main != locked_main and result['status'] == 'verified':
            raise ValueError('The selected i3 main changed while acquiring its lock.')
        if operation == 'plan':
            if result['status'] == 'verified':
                result['approval'] = dict(integration.approval(), id=uuid.uuid4().hex)
            return result
        if operation == 'auto-publish':
            if (result['status'] != 'verified' or not isinstance(token, str) or not re.fullmatch('[0-9a-f]{32}', token)
                    or not isinstance(integration.palette, dict)):
                raise ValueError('Automatic i3 integration requires a verified hub, approval and committed palette; review again.')
            integration.grant = token
            integration.check_approval()
            result.update(integration.auto_apply(reload_id, os.environ.get('REVENANT_I3_LIVE') == '1'))
        elif result['action'] != operation or result['token'] != token:
            raise ValueError('The action or its inputs changed; review a new plan.')
        if operation == 'create':
            integration.create()
        elif operation == 'publish':
            result.update(integration.publish())
        result['action'] = ''
        result.pop('token')
        return result


if __name__ == '__main__':
    try:
        if len(sys.argv) not in (7, 8) or (len(sys.argv) == 8 and sys.argv[1] != 'auto-publish') or sys.argv[1] not in (
                'plan', 'create', 'publish', 'auto-publish', 'review-hub', 'confirm-hub'):
            raise ValueError('Expected operation, settings root, selected config, pinned root, palette JSON, and plan token.')
        print(json.dumps(run(*sys.argv[1:])))
    except (OSError, ValueError, RuntimeError, AttributeError, subprocess.SubprocessError) as error:
        failure = {'error': str(error)}
        approval_error = error
        if isinstance(error, PublicationError):
            failure['recovery'] = error.recovery
            approval_error = error.__cause__
        if isinstance(approval_error, ApprovalRequired):
            failure['requiresReview'] = True
        print(json.dumps(failure))
        sys.exit(1)