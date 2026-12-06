#!/usr/bin/env python3
"""Private filesystem and validation operations for install.sh (Linux only)."""

from contextlib import contextmanager
import errno
import fcntl
import hashlib
from importlib import import_module
from io import BytesIO
import json
import os
from pathlib import Path
import re
import runpy
import shlex
import shutil
import signal
import stat
import subprocess
import sys
import uuid


_rename_at = runpy.run_path(str(Path(__file__).resolve().parents[1] / 'shared/integration_io.py'))['rename']


MANIFEST = '.installed-from.json'
LEGACY = '.installed-from'
TOP = {'AGENTS.md', 'CLAUDE.md', 'LICENSE', 'NOTICE', 'README.md', 'install.sh', 'shell.qml'}
ROOTS = {'assets', 'components', 'docs', 'examples', 'i3', 'lib', 'panels', 'plugins',
         'scripts', 'services', 'tests', 'themes', 'widgets'}
PRIVATE = {MANIFEST, LEGACY, '__pycache__', 'weather.conf', 'settings.json',
           'session.env', 'AGENTS.local.md', 'i3-colors.config'}
REQUIRED = {'shell.qml', 'install.sh', 'i3/revenant.config', 'i3/revenant-keys.config'}
DIRECTORY = os.O_RDONLY | os.O_NOFOLLOW | os.O_DIRECTORY
BEGIN = '# >>> revenant (added by install.sh) >>>'


class Blocked(ValueError):
    pass


def display(path):
    text = str(path)
    return text if all(c.isprintable() and not c.isspace() for c in text) else ascii(text)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def encode(value):
    return json.dumps(value, sort_keys=True, ensure_ascii=True).encode()


def identity(st):
    return st.st_dev, st.st_ino


def mount_id(fd):
    with open(f'/proc/self/fdinfo/{fd}', encoding='ascii') as info:
        return next(line for line in info if line.startswith('mnt_id:'))


def absolute(value):
    if not value.startswith('/') or value.startswith('//') or '..' in value.split('/'):
        raise Blocked(f'expected an absolute path without traversal: {display(value)}')
    path = Path(value)
    if path == Path('/'):
        raise Blocked('the filesystem root is not an installer location')
    return path


def overlaps(a, b):
    return a == b or a in b.parents or b in a.parents


@contextmanager
def directories(path, create=False):
    """Open each component without following links; pin the final directory."""
    fd = os.open('/', DIRECTORY)
    chain = [(identity(os.fstat(fd)), mount_id(fd))]
    try:
        for part in path.parts[1:]:
            try:
                child = os.open(part, DIRECTORY, dir_fd=fd)
            except FileNotFoundError:
                if not create:
                    raise
                os.mkdir(part, 0o755, dir_fd=fd)
                child = os.open(part, DIRECTORY, dir_fd=fd)
            os.close(fd)
            fd = child
            chain.append((identity(os.fstat(fd)), mount_id(fd)))
        yield fd, chain
    finally:
        os.close(fd)


def lexical(path):
    st = None
    for item in [*reversed(path.parents), path]:
        try:
            st = item.lstat()
        except FileNotFoundError:
            return 'missing', None
        if stat.S_ISLNK(st.st_mode):
            return 'linked', item
        if item != path and not stat.S_ISDIR(st.st_mode):
            return 'foreign', item
    return 'present', st


def safe_rel(name):
    return (isinstance(name, str) and all(part not in ('', '.', '..') for part in name.split('/'))
            and all(c.isprintable() and c != '\\' for c in name))


def shipped(name):
    parts = name.split('/')
    return (safe_rel(name) and not any(p.startswith('.') or p in PRIVATE or
            p.endswith(('.pyc', '.pyo')) for p in parts)
            and (name in TOP or parts[0] in ROOTS))


def git(src, *args, input_data=None):
    env = {k: v for k, v in os.environ.items() if not k.startswith('GIT_')}
    env.update(GIT_OPTIONAL_LOCKS='0', GIT_NO_LAZY_FETCH='1', GIT_NO_REPLACE_OBJECTS='1',
               GIT_TERMINAL_PROMPT='0', GIT_ALLOW_PROTOCOL='')
    result = subprocess.run(['git', '-c', 'core.fsmonitor=false', '-c', 'core.untrackedCache=false',
                             '-C', str(src), *args], env=env, input=input_data, capture_output=True,
                            timeout=30)
    if result.returncode:
        raise Blocked(f'cannot read local Git {args[0]}: {display(os.fsdecode(result.stderr).strip())}')
    return result


def repo(src):
    if not any(os.path.lexists(p / '.git') for p in (src, *src.parents)):
        return False
    if not shutil.which('git'):
        raise Blocked('Git is needed to inventory this checkout')
    git(src, 'rev-parse', '--is-inside-work-tree')
    return True


def record(fd, name, mount, *, owned=False):
    st = os.stat(name, dir_fd=fd, follow_symlinks=False)
    kind = 'd' if stat.S_ISDIR(st.st_mode) else 'f'
    if kind == 'f' and (not stat.S_ISREG(st.st_mode) or st.st_nlink != 1):
        raise Blocked('not a standalone regular file or directory')
    mode = stat.S_IMODE(st.st_mode)
    if mode & 0o7000 or (kind == 'd' and mode & 0o700 != 0o700):
        raise Blocked('unsupported permissions')
    obj = os.open(name, DIRECTORY if kind == 'd' else
                  os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=fd)
    try:
        current = os.fstat(obj)
        if current != st or mount_id(obj) != mount:
            raise Blocked('changed during inspection or crosses a mount')
        if owned:
            if st.st_uid != os.getuid():
                raise Blocked(f'has foreign owner (UID {st.st_uid}; expected {os.getuid()})')
            # SELinux labels come from policy; never read or copy their values.
            attrs = set(os.listxattr(obj)) - {'security.selinux'}
            if attrs:
                raise Blocked('has unsupported extended attributes: ' + ', '.join(map(display, sorted(attrs))))
        data = b''
        if kind == 'f':
            with os.fdopen(os.dup(obj), 'rb') as stream:
                data = stream.read()
            if os.fstat(obj).st_ctime_ns != st.st_ctime_ns:
                raise Blocked('changed during inspection')
        return [kind, mode, digest(data)] if kind == 'f' else [kind, mode], data
    finally:
        os.close(obj)


def tree(path, *, selected=None, owned=False, skip=None, source=False, parent=None, expected=None):
    rows, data, issues = {}, {}, []

    def visit(fd, prefix, mount):
        for name in sorted(os.listdir(fd)):
            rel = prefix + name
            if rel == skip or (selected is not None and rel not in selected) or (source and not shipped(rel)):
                continue
            if expected is not None and rel not in expected:
                issues.append(f'extra: {display(rel)}')
                continue
            try:
                row, contents = record(fd, name, mount, owned=owned)
                rows[rel] = row
                if row[0] == 'd':
                    child = os.open(name, DIRECTORY, dir_fd=fd)
                    try:
                        if mount_id(child) != mount:
                            raise Blocked('crosses a mount')
                        visit(child, rel + '/', mount)
                    finally:
                        os.close(child)
                else:
                    data[rel] = contents
            except Blocked as exc:
                issues.append(f'{display(rel)}: {exc}')

    if parent is None:
        with directories(path) as (fd, _):
            visit(fd, '', mount_id(fd))
    else:
        fd = os.open(path, DIRECTORY, dir_fd=parent)
        try:
            mount = mount_id(parent)
            if mount_id(fd) != mount:
                raise Blocked('tree crosses a mount')
            visit(fd, '', mount)
        finally:
            os.close(fd)
    return rows, data, issues


def source_tree(src):
    selected = None
    if repo(src):
        names = git(src, 'ls-files', '-z', '--cached', '--others', '--exclude-standard', '--', '.').stdout
        paths = {os.fsdecode(p) for p in names.split(b'\0') if p and shipped(os.fsdecode(p))}
        selected = paths | {str(parent) for p in paths for parent in Path(p).parents}
    rows, data, issues = tree(src, selected=selected, source=True)
    if issues:
        raise Blocked('unsafe source: ' + '; '.join(issues))
    if not REQUIRED <= data.keys() or any(not data[p] for p in REQUIRED):
        raise Blocked('source is missing mandatory Revenant files')
    return rows, data


def unique(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f'duplicate key {display(key)}')
        result[key] = value
    return result


def manifest(src, raw):
    try:
        doc = json.loads(raw, object_pairs_hook=unique)
        if (not isinstance(doc, dict) or set(doc) != {'version', 'source', 'files'}
                or type(doc['version']) is not int or doc['version'] != 1
                or doc['source'] != str(src) or not isinstance(doc['files'], dict)):
            raise ValueError('wrong source, schema or version')
        files = doc['files']
        for name, row in files.items():
            if (not shipped(name) or not isinstance(row, list) or len(row) not in (2, 3)
                    or type(row[1]) is not int or not 0 <= row[1] <= 0o777
                    or not (row[0] == 'd' and len(row) == 2 or row[0] == 'f' and len(row) == 3
                            and isinstance(row[2], str) and re.fullmatch('[0-9a-f]{64}', row[2]))
                    or any(files.get(str(p), [None])[0] != 'd' for p in Path(name).parents if p != Path('.'))):
                raise ValueError(f'invalid manifest entry {display(name)}')
        if any(files.get(name, [None])[0] != 'f' for name in REQUIRED):
            raise ValueError('missing mandatory paths')
        return files
    except (ValueError, TypeError, IndexError, UnicodeError) as exc:
        raise Blocked(f'{MANIFEST}: {exc}') from None


def historical(src, raw):
    try:
        origin, ref, end = raw.decode('utf-8').split('\n')
        if origin != str(src) or end or not re.fullmatch('[0-9a-f]{4,64}', ref) or not repo(src):
            raise ValueError('expected this source and a local Git commit, not a date')
        matches = git(src, 'rev-parse', f'--disambiguate={ref}').stdout.splitlines()
        if len(matches) != 1:
            raise ValueError('recorded Git object is missing or ambiguous')
        commit = matches[0].decode('ascii')
        if git(src, 'cat-file', '-t', commit).stdout.strip() != b'commit':
            raise ValueError('recorded object is not a commit')
        prefix = git(src, 'rev-parse', '--show-prefix').stdout.rstrip(b'\n')
        refspec = commit + (':' + os.fsdecode(prefix.rstrip(b'/')) if prefix else '')
        rows = {}
        objects = {}
        for line in git(src, 'ls-tree', '--full-tree', '-r', '-t', '-z', refspec).stdout.split(b'\0'):
            if not line:
                continue
            details, name = line.split(b'\t', 1)
            mode, kind, obj = details.decode('ascii').split()
            name = os.fsdecode(name)
            if name == '.gitignore' and kind == 'blob':  # Old cp included the tracked ignore file.
                pass
            elif not shipped(name):
                raise ValueError(f'unsupported historical path {display(name)}')
            if kind == 'tree' and mode == '040000':
                rows[name] = ['d', 0o755]
            elif kind == 'blob' and mode in ('100644', '100755'):
                objects[name] = (obj, int(mode[-3:], 8))
            else:
                raise ValueError(f'unsupported historical entry {display(name)}')
        if not REQUIRED <= objects.keys():
            raise ValueError('historical tree is missing mandatory Revenant files')
        return rows, objects
    except (ValueError, UnicodeError) as exc:
        raise Blocked(f'{LEGACY}: {exc}; compare with a trusted old release or back up the whole copy before fresh setup') from None


def verify_legacy(src, raw, actual):
    dirs, objects = historical(src, raw)
    # Compare extant blob hashes without launching one Git process per file.
    input_data = ''.join(f'{obj}\n' for obj, _ in objects.values()).encode()
    result = git(src, 'cat-file', '--batch', input_data=input_data)
    payload = BytesIO(result.stdout)
    for name, (obj, mode) in objects.items():
        header = payload.readline().split()
        if len(header) != 3 or header[:2] != [obj.encode(), b'blob']:
            raise Blocked(f'{LEGACY}: could not read historical blob for {display(name)}')
        size = int(header[2])
        blob = payload.read(size)
        if len(blob) != size or payload.read(1) != b'\n':
            raise Blocked(f'{LEGACY}: incomplete historical blob for {display(name)}')
        dirs[name] = ['f', mode, digest(blob)]
    problems = differences(dirs, actual)
    if problems:
        raise Blocked('legacy baseline does not match: ' + '; '.join(problems) +
                      '; compare with a trusted old release or back up and move the whole copy manually')
    return {name: row for name, row in dirs.items() if shipped(name)}


def differences(expected, actual):
    labels = []
    for name in sorted(expected.keys() | actual.keys()):
        if expected.get(name) != actual.get(name):
            label = 'extra' if name not in expected else 'missing' if name not in actual else 'modified'
            labels.append(f'{label}: {display(name)}')
    return labels


def qs_processes():
    """Find same-user QS processes even when their runtime dir differs from ours."""
    for proc in Path('/proc').iterdir():
        if not proc.name.isdecimal():
            continue
        try:
            if proc.stat().st_uid != os.getuid():
                continue
            exe = os.readlink(proc / 'exe')
            if Path(exe.removesuffix(' (deleted)')).name not in ('qs', 'quickshell'):
                continue
            if exe.endswith(' (deleted)'):
                raise Blocked('cannot inspect a running Quickshell with a removed executable')
            env = dict(row.split(b'=', 1) for row in (proc / 'environ').read_bytes().split(b'\0') if b'=' in row)
            runtime = os.fsdecode(env.get(b'XDG_RUNTIME_DIR', b''))
            if not runtime:
                raise Blocked('cannot identify a running Quickshell runtime directory')
            yield int(proc.name), exe, absolute(runtime)
        except (FileNotFoundError, ProcessLookupError):
            continue
        except PermissionError:
            # If /proc forbids inspecting a same-user QS, absence is not proven.
            if (proc / 'comm').read_text().strip() in ('qs', 'quickshell'):
                raise Blocked('cannot inspect a running Quickshell process') from None


def inactive(target):
    registries = {}
    for pid, exe, runtime in qs_processes():
        registries.setdefault((exe, runtime), set()).add(pid)
    runtime = os.environ.get('XDG_RUNTIME_DIR')
    if runtime and (absolute(runtime) / 'quickshell').is_dir() and shutil.which('qs'):
        registries.setdefault((shutil.which('qs'), absolute(runtime)), set())
    for (exe, runtime), pids in registries.items():
        # qs list creates its registry if absent. Only query an existing registry.
        if lexical(runtime / 'quickshell')[0] != 'present' or not (runtime / 'quickshell').is_dir():
            raise Blocked('Quickshell registry missing or unsafe; cannot prove the copy is offline')
        try:
            result = subprocess.run([exe, 'list', '--all', '--json'], env=os.environ | {
                'XDG_RUNTIME_DIR': str(runtime), 'LC_ALL': 'C.UTF-8'}, capture_output=True, text=True, timeout=5)
            text = result.stdout.strip()
            if text == 'No running instances.' or (not text and result.stderr.strip() == 'No running instances.'):
                instances = []
            else:
                instances = json.loads(text)
            if result.returncode or not isinstance(instances, list):
                raise ValueError('unexpected list result')
            seen = set()
            for row in instances:
                config = absolute(row['config_path']).resolve()
                if overlaps(config, target):
                    raise Blocked('this copy is running in Quickshell; close it yourself before updating')
                if type(row.get('pid')) is not int:
                    raise ValueError('missing instance PID')
                seen.add(row['pid'])
            if not pids <= seen:
                raise ValueError('running processes not accounted for')
        except Blocked:
            raise
        except (KeyError, OSError, RuntimeError, TypeError, ValueError, subprocess.TimeoutExpired):
            raise Blocked('cannot prove the copy is offline: ambiguous Quickshell instance list') from None


def safe_target(path, st, is_dir):
    if st.st_uid != os.getuid():
        raise Blocked(f'{display(path)}: has foreign owner (UID {st.st_uid}; expected {os.getuid()})')
    if st.st_mode & 0o7000 or not st.st_mode & 0o200:
        raise Blocked(f'unsafe permissions: {display(path)}')
    with directories(path.parent) as (parent, _):
        try:
            row, contents = record(parent, path.name, mount_id(parent), owned=True)
        except Blocked as exc:
            raise Blocked(f'{display(path)}: {exc}') from None
    if (row[0] == 'd') != is_dir:
        raise Blocked(f'unexpected target type: {display(path)}')
    return row, contents


def state_path(home):
    return absolute(os.environ.get('XDG_STATE_HOME') or str(home / '.local/state')) / 'revenant'


def resolved_data_path(path):
    try:
        return path.resolve()
    except (OSError, RuntimeError):
        raise Blocked(f'cannot inspect settings/state alias: {display(path)}') from None


def roots(src, dest):
    home = absolute(os.environ.get('HOME', ''))
    config = absolute(os.environ.get('XDG_CONFIG_HOME') or str(home / '.config'))
    state = state_path(home)
    for path in (config, config / 'quickshell'):
        status, info = lexical(path)
        if status == 'present' and isinstance(info, os.stat_result) and stat.S_ISDIR(info.st_mode):
            with directories(path) as (_, chain):
                if chain[-1][1] != chain[-2][1]:
                    raise Blocked(f'configuration write path is a mount point: {display(path)}')
    if any(overlaps(a, b) for a, b in ((config / 'revenant', state), (dest, state),
                                      (dest, config / 'revenant'), (src, state),
                                      (src, config / 'revenant'), (src, config / 'i3'),
                                      (state, config / 'i3'))):
        raise Blocked('shell, settings, i3 and state paths must not overlap')
    # Do not dereference unsafe destination links for anything except classifying in-place.
    data_paths = [resolved_data_path(path) for path in (config / 'revenant', state)]
    for path, resolved in zip((config / 'revenant', state), data_paths):
        if overlaps(resolved, dest) or overlaps(resolved, src):
            raise Blocked(f'settings/state aliases shell files: {display(path)}')
    if overlaps(*data_paths):
        raise Blocked('settings and state paths alias')
    return home, config


def parent_chain(path):
    for p in [path, *path.parents]:
        try:
            with directories(p) as (_, chain):
                return chain
        except FileNotFoundError:
            continue
    raise Blocked('could not inspect parent path')


def shell_plan(src, target, mode):
    status, item = lexical(target)
    if status == 'linked':
        try:
            if target.samefile(src):
                status = 'in-place'
        except (FileNotFoundError, NotADirectoryError, OSError):
            pass
    elif status == 'present' and item is not None and stat.S_ISDIR(item.st_mode) and identity(item) == identity(src.stat()):
        status = 'in-place'
    if status == 'in-place':
        if mode == 'i3' and lexical(target)[0] == 'linked':
            raise Blocked('i3 setup needs an unlinked shell location; integrate this Stow/link setup manually')
        return 'keep', ['keep: in-place checkout (possibly Stow); manage it with its own workflow'], None
    if overlaps(src, target):
        raise Blocked('source and destination contain one another')
    if status == 'linked':
        try:
            deployed = target.resolve(strict=True)
        except (OSError, RuntimeError):
            message = f'linked path {display(item)}; shell target could not be resolved'
        else:
            message = f'linked path {display(item)}; the existing target resolves to {display(deployed)}'
        guidance = 'Manage this deployment through its checkout or dotfiles tool.'
        if mode == 'update':
            return 'stop', ['keep: ' + message, 'Next: ' + guidance], None
        raise Blocked(f'{message}. {guidance}')
    elif status == 'foreign' or status == 'present' and (item is None or not stat.S_ISDIR(item.st_mode)):
        message = 'foreign target or non-directory ancestor; manage it manually'
    else:
        message = None
    if message:
        if mode != 'update':
            raise Blocked(message)
        return 'stop', ['keep: ' + message], None
    root = None
    if status == 'present' and item is not None:
        root, _ = safe_target(target, item, True)
        with directories(target) as (fd, _):
            names = set(os.listdir(fd))
        if names and not names.intersection((MANIFEST, LEGACY)):
            if mode != 'update':
                raise Blocked('foreign directory: no installer ownership marker')
            return 'stop', ['keep: foreign directory; no installer ownership marker'], None
    else:
        names = set()
    if not names and mode != 'fresh':
        if mode == 'i3':
            raise Blocked('install a usable Revenant shell before setting up i3')
        return 'stop', ['skip: no installed copy', 'Next: ./install.sh --fresh --dry-run'], None
    if os.geteuid() == 0 and mode != 'update':
        raise Blocked('run setup as your regular user, not root')
    desired, contents = source_tree(src)
    actual = {}
    original = None
    if names:
        if MANIFEST in names and LEGACY in names:
            raise Blocked('both current and legacy ownership marks are present')
        mark = MANIFEST if MANIFEST in names else LEGACY
        try:
            with directories(target) as (fd, _):
                original = record(fd, mark, mount_id(fd), owned=True)
        except Blocked as exc:
            raise Blocked(f'unsafe ownership mark {mark}: {exc}') from None
        if original[0][0] != 'f' or not original[0][1] & 0o200:
            raise Blocked(f'unsafe or unwritable ownership mark: {mark}')
        if mark == MANIFEST:
            baseline = manifest(src, original[1])
            actual, _, issues = tree(target, owned=True, skip=mark, expected=baseline)
            problems = differences(baseline, actual) + issues
        else:
            actual, _, issues = tree(target, owned=True, skip=mark)
            if issues:
                raise Blocked('unsafe legacy tree: ' + '; '.join(issues))
            baseline = verify_legacy(src, original[1], actual)
            problems = []
        if problems and (baseline != desired or any(not msg.startswith('extra: ') for msg in problems)):
            raise Blocked('local differences; compare, back up and move local-only data manually: ' + '; '.join(problems))
        if mode == 'i3':
            if problems:
                raise Blocked('cannot prove the shell is usable: ' + '; '.join(problems))
            return 'keep', ['keep: verified shell (i3-only)'], None
        if baseline == desired:
            return 'keep', ['keep: shell files unchanged', *('  keep: ' + p for p in problems)], None
        if os.geteuid() == 0:
            raise Blocked('run the update as your regular user, not root')
        inactive(target)
    else:
        baseline = {}
    actions = [('add' if p not in baseline else 'remove' if p not in desired else 'update', p)
               for p in sorted(baseline.keys() | desired.keys()) if baseline.get(p) != desired.get(p)]
    lines = [f'shell: {len(actions)} path(s)', *(f'  {label}: {display(p)}' for label, p in actions)]
    if root is not None:
        lines.append('  backup: retain the current copy beside the target (revenant.before-*)')
    if LEGACY in names:
        lines.append('  update: verified historical ownership mark -> version 1')
    signature = [str(src), desired, actual, original[0] if original else None,
                 digest(original[1]) if original else None, root, identity(item) if root and item is not None else None]
    payload = (desired | {MANIFEST: ['f', 0o600, '']}, contents | {
        MANIFEST: encode({'version': 1, 'source': str(src), 'files': desired}) + b'\n'})
    token = digest(encode([signature, parent_chain(target.parent)]))
    return 'change', lines, (token, signature, root, payload)


def rename(fd, old, new, flags):
    try:
        _rename_at(old, new, fd, flags)
    except AttributeError as error:
        raise Blocked('atomic renameat2 is unavailable; no non-atomic fallback') from error
    except OSError as error:
        if error.errno in (errno.ENOSYS, errno.EINVAL, errno.EOPNOTSUPP, errno.EXDEV):
            raise Blocked('filesystem does not support this atomic publication; no fallback') from error
        raise


def write_tree(path, payload):
    rows, data = payload
    for name, row in sorted(rows.items()):
        out = path / name
        if row[0] == 'd':
            out.mkdir(mode=0o700)
        else:
            with out.open('xb') as fp:
                fp.write(data[name])
                os.fchmod(fp.fileno(), row[1])
                os.fsync(fp.fileno())
    for name, row in reversed(sorted(rows.items())):
        if row[0] == 'd':
            (path / name).chmod(row[1])


def verify_tree(name, parent, payload):
    rows, data, issues = tree(name, owned=True, parent=parent)
    if issues:
        raise OSError('staged tree verification failed: ' + '; '.join(issues))
    expected, contents = payload
    if (data != contents or rows != {name: row if row[0] == 'd' else
        ['f', row[1], digest(contents[name])] for name, row in expected.items()}):
        raise OSError('staged tree verification failed')


def publish(target, root, payload, backup, recheck, validate=None, *, file_mode=0o644, executable=False):
    """Stage relative to a pinned, locked parent. An exchange always preserves the old inode."""
    if os.geteuid() == 0:
        raise Blocked('run setup as your regular user, not root')
    with directories(target.parent, create=True) as (fd, chain):
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise Blocked('another installer is working in this directory') from None
        anchor = Path(f'/proc/self/fd/{fd}')
        name = f'.{target.name}.recovery-{uuid.uuid4().hex}'
        stage = anchor / name
        exchanged = False
        stage_inode = None
        is_dir = isinstance(payload, tuple)
        stage_mode = root[1] if root else (0o755 if is_dir else file_mode)
        if executable:
            stage_mode |= 0o100
        mount = mount_id(fd)

        def check_parent():
            with directories(target.parent) as (_, now):
                if now != chain:
                    raise Blocked('destination parent replaced during setup')

        def inspect(entry):
            try:
                return record(fd, entry, mount, owned=True)
            except Blocked as exc:
                raise Blocked(f'{display(target.with_name(entry))}: {exc}') from None

        def verify(staged):
            if identity(os.stat(staged, dir_fd=fd, follow_symlinks=False)) != stage_inode:
                raise Blocked('staged file was replaced during setup')
            row, contents = inspect(staged)
            if row[1] != stage_mode:
                raise OSError('staged mode verification failed')
            if is_dir:
                verify_tree(staged, fd, payload)
            elif contents != payload:
                raise OSError('staged file verification failed')

        def stamp_original(entry):
            st = os.stat(entry, dir_fd=fd, follow_symlinks=False)
            row, _ = inspect(entry)
            if row[0] == 'd':
                rows, _, issues = tree(entry, owned=True, parent=fd)
                if issues:
                    raise Blocked('original contains unsafe entries: ' + '; '.join(issues))
            else:
                rows = None
            return identity(st), row, rows

        try:
            check_parent()
            recheck(None)
            original = stamp_original(target.name) if root else None
            if backup is not None and os.path.lexists(anchor / backup):
                raise Blocked(f'backup path became occupied: {display(target.with_name(backup))}')
            if is_dir:
                stage.mkdir(mode=0o700)
                stage_inode = identity(stage.lstat())
                write_tree(stage, payload)
                stage.chmod(stage_mode)
            else:
                with stage.open('xb') as fp:
                    stage_inode = identity(os.fstat(fp.fileno()))
                    fp.write(payload)
                    os.fchmod(fp.fileno(), stage_mode)
                    os.fsync(fp.fileno())
            if validate:
                validate(stage)
            verify(name)
            check_parent()
            recheck(name)
            if root and stamp_original(target.name) != original:
                raise Blocked('original changed before publication; preview again')
            # Defer ordinary termination signals across the swap/backup bookkeeping.
            interrupts = {signal.SIGINT, signal.SIGTERM, signal.SIGHUP}
            mask = signal.pthread_sigmask(signal.SIG_BLOCK, interrupts)
            try:
                rename(fd, name, target.name, 2 if root else 1)
                exchanged = bool(root)
                try:
                    verify(target.name)
                    check_parent()
                    if root and stamp_original(name) != original:
                        raise Blocked('original changed during publication; preview again')
                    if signal.sigpending() & interrupts:
                        raise InterruptedError('installation interrupted')
                    if root:
                        rename(fd, name, backup, 1)
                        exchanged = False
                except Exception as exc:
                    try:
                        if root:
                            rename(fd, name, target.name, 2)
                        else:
                            rename(fd, target.name, name, 1)
                        exchanged = False
                    except (OSError, Blocked) as rollback:
                        recovery = target.with_name(name)
                        raise OSError(f'{exc}; rollback failed: {rollback}; inspect {display(target)} and {display(recovery)}') from None
                    raise
            finally:
                signal.pthread_sigmask(signal.SIG_SETMASK, mask)
        finally:
            if stage_inode is not None and not exchanged:
                try:
                    owned = identity(stage.lstat()) == stage_inode
                except FileNotFoundError:
                    owned = False
                if owned:
                    if is_dir:
                        shutil.rmtree(stage)
                    else:
                        os.unlink(name, dir_fd=fd)
        return target.with_name(backup) if backup else None


def shell_apply(src, target, mode, approved):
    kind, _, plan = shell_plan(src, target, mode)
    if kind != 'change' or plan[0] != approved:
        raise Blocked('the shell plan changed; preview it again')
    _, signature, root, payload = plan
    chain = parent_chain(target.parent)

    def recheck(_skip):
        kind, _, current = shell_plan(src, target, mode)
        if (kind != 'change' or current[1] != signature or
                parent_chain(target.parent)[:len(chain)] != chain):
            raise Blocked('source or installed shell changed; preview it again')

    backup = target.name + '.before-' + uuid.uuid4().hex if root else None
    return publish(target, root, payload, backup, recheck)


def bak(path):
    for number in range(10000):
        name = path.name + (f'.{number}' if number else '') + '.bak'
        if not os.path.lexists(path.with_name(name)):
            return name
    raise Blocked(f'no free backup name for {display(path)}')


def include_path(path):
    # i3 word-expands includes. Quotes do not work on all supported versions;
    # a backslash before a space does. Reject expansion/glob syntax outright.
    value = str(path)
    if not re.fullmatch(r'[a-zA-Z0-9/_.+@%:=, -]+', value):
        raise Blocked(f'path cannot be safely used in an i3 include: {display(path)}')
    return value.replace(' ', r'\ ')


def read_entry(path, kind):
    status, info = lexical(path)
    if status == 'missing':
        return None, None, b''
    if status != 'present' or info is None:
        raise Blocked(f'{status} path: {display(info)}; set it up manually')
    row, contents = safe_target(path, info, kind == 'd')
    return row, [identity(info), info.st_ctime_ns, row], contents


def starter_payload(source, shell):
    starter = source / 'i3/starter'
    if lexical(starter)[0] != 'present':
        raise Blocked('starter source is missing or linked')
    rows, contents, issues = tree(starter)
    if issues or 'config' not in contents:
        raise Blocked('unsafe or incomplete i3 starter: ' + '; '.join(issues))
    text = contents['config'].decode()
    text = text.replace('include ~/.config/quickshell/revenant/i3/revenant.config',
                        'include ' + include_path(shell / 'i3/revenant.config'))
    contents['config'] = text.encode()
    rows['config'][2] = digest(contents['config'])
    return rows, contents


def terminal_binding(src, shell, config, files):
    """Return a simple exec action, '' for no binding, or None if ambiguous."""
    if 'config' not in files:
        return None
    external = {
        include_path(shell / 'i3' / name): shell / 'i3' / name
        for name in ('revenant.config', 'revenant-keys.config')
    }
    colors = config / 'revenant/i3-colors.config'
    external[include_path(colors)] = colors
    seen = set()
    globals_ = []
    labelled = []

    def scan(name, data):
        if name in seen or b'\0' in data or re.search(rb'\\\s*\n', data):
            raise ValueError('duplicate include or continued line')
        seen.add(name)
        depth = 0
        lines = [raw.strip() for raw in data.decode().splitlines()]
        for index, line in enumerate(lines):
            if not depth and line == '# Action: Open terminal':
                binding = lines[index + 1] if index + 1 < len(lines) else ''
                if not binding.startswith('# Disabled shortcut: '):
                    labelled.append(binding)
            if not line or line.startswith('#'):
                continue
            if line == '}' and depth:
                depth -= 1
                continue
            if re.fullmatch(r'(?:mode\s+(?:--pango_markup\s+)?(?:"[^"\\]+"|[\w-]+)|bar|colors)\s*\{', line, re.I):
                depth += 1
                continue
            directive, *args = line.split(None, 1)
            directive = directive.lower()
            if directive == 'include':
                if depth or not args:
                    raise ValueError('unsupported include')
                path = args[0]
                if name == 'config' and path in ('modules/keys.config', 'modules/window-options.config',
                                                  'modules/appearance.config'):
                    scan(path, files.get(path, b''))
                elif name == 'modules/keys.config' and path == 'keys/*.config':
                    for key in sorted(files):
                        if re.fullmatch(r'modules/keys/[^/]+\.config', key) and not Path(key).name.startswith('.'):
                            scan(key, files[key])
                elif name == 'config' and path in external:
                    target = external[path]
                    if target != colors and shell.is_symlink():
                        if shell.resolve() != src:
                            raise ValueError('unknown shell include')
                        target = src / 'i3' / target.name
                    row, _, content = read_entry(target, 'f')
                    if row is None and target != colors:
                        raise ValueError('shell include missing')
                    scan(path, content)
                else:
                    raise ValueError('unrecognized include')
            elif directive in {'mode', 'bar', 'colors', '}'} and (directive != 'mode' or depth == 0):
                raise ValueError('unsupported block')
            elif not depth:
                globals_.append(line)
        if depth:
            raise ValueError('unclosed block')

    try:
        scan('config', files['config'])
    except (OSError, ValueError):
        return None
    def parse_bind(line):
        bind = re.fullmatch(r'bindsym\s+(?:--release\s+)?(\S+)\s+(.+)', line, re.I)
        if bind and not bind[1].startswith('--') and all('$' not in part or part == '$mod'
                                                         for part in bind[1].split('+')):
            return bind.groups()
        return None

    if labelled:
        # The editor retains the action comment when changing its shortcut.
        bind = parse_bind(labelled[0]) if len(labelled) == 1 else None
        if bind is None:
            return None
        key, action = bind
    else:
        binds = []
        for line in globals_:
            if re.match(r'bind(?:code)?\b', line, re.I):
                return None  # Mapping a keycode needs the user's X keyboard map.
            if not re.match(r'bindsym\b', line, re.I):
                continue
            bind = parse_bind(line)
            if bind is None:
                return None
            if re.fullmatch(r'(?:\$mod|Mod[1-5])\+(?:Return|Enter)', bind[0], re.I):
                binds.append(bind)
            elif re.search(r'(?:^|\+)(?:Return|Enter|KP_Enter)$', bind[0], re.I):
                return None  # A customized Return shortcut isn't confirmed absent.
        if not binds:
            return ''
        if len(binds) != 1:
            return None
        key, action = binds[0]
    if key.lower().startswith('$mod+'):
        values = [line for line in globals_ if re.match(r'set(?:_from_resource)?\s+\$mod\s', line, re.I)]
        if len(values) != 1 or not re.fullmatch(r'set\s+\$mod\s+Mod[1-5]', values[0], re.I):
            return None
    command = terminal_command(action)
    return action if command else None


def terminal_command(action):
    arg = re.fullmatch(r'exec\s+(?:--no-startup-id\s+)?([\w./+-]+)(?:\s+[-\w./ ]+)?', action)
    if not arg or (not arg[1].startswith('/') and '/' in arg[1]):
        return None
    return arg[1]


def terminal_status(src, shell, home, config):
    """Check recognized terminal actions without ever launching a binding."""
    folder = config / 'i3'
    if lexical(home / '.i3')[0] != 'missing' or lexical(folder)[0] != 'present':
        return 'unknown'
    _, files, issues = tree(folder, owned=True)
    return 'unknown' if issues else terminal_resolution(terminal_binding(src, shell, config, files))


def terminal_resolution(action):
    unknown = 'unknown'
    if action is None:
        return unknown
    if not action:
        return 'missing binding'
    command = terminal_command(action)
    if command is None:
        return unknown
    name = Path(command).name
    if name not in {'i3-sensible-terminal', 'x-terminal-emulator',
                    'alacritty', 'aterm', 'Eterm', 'ghostty', 'gnome-terminal', 'guake', 'hyper',
                    'kitty', 'konsole', 'lilyterm', 'lxterminal', 'mate-terminal', 'qterminal', 'rio',
                    'roxterm', 'rxvt', 'st', 'terminator', 'terminology', 'terminix', 'termit',
                    'termite', 'tilda', 'tilix', 'urxvt', 'uxterm', 'wezterm', 'xfce4-terminal', 'xterm'}:
        return unknown  # A key and an executable name alone don't identify a terminal.
    found = shutil.which(command)
    if name != 'i3-sensible-terminal':
        return f'resolves {command}' if found else f'missing {command}'
    if not found:
        return 'missing i3-sensible-terminal'
    # i3 4.24 (including Debian) uses a literal loop, with $TERMINAL as
    # one executable name, then x-terminal-emulator and named fallbacks.
    # Read the installed list rather than guessing which emulators its version accepts.
    try:
        with os.fdopen(os.open(found, os.O_RDONLY | os.O_NONBLOCK), 'rb') as wrapper:
            if not stat.S_ISREG(os.fstat(wrapper.fileno()).st_mode):
                return unknown
            text = wrapper.read(32768).decode('utf-8', errors='replace')
    except OSError:
        return unknown
    loop = re.search(r'(?m)^for terminal in "\$TERMINAL" ([\w. +\-]+); do\s*'
                     r'if command -v "\$terminal" >\s*/dev/null 2>&1; then\s*'
                     r'exec "\$terminal" "\$@"\s*fi\s*done\b', text)
    if not loop:
        return unknown
    fallbacks = loop[1].split()
    preferred = os.environ.get('TERMINAL', '')
    if preferred:
        if preferred.startswith('-') or ('/' in preferred and not preferred.startswith('/')):
            return unknown  # Can't model shell options or i3's working directory here.
        selected = shutil.which(preferred)
        if selected:
            try:
                if os.path.samefile(selected, found):
                    return unknown  # The override would re-enter this resolver.
            except OSError:
                return unknown
            return f'resolves {display(preferred)}'
    for candidate in fallbacks:
        if shutil.which(candidate):
            return f'resolves {candidate}'
    return 'missing wrapper-with-kitty' if 'kitty' in fallbacks else 'missing wrapper'


def validate_i3(shell, main, cwd):
    # Only the validation seam: no i3 IPC, discovery or reload.
    sys.path.insert(0, str(shell / 'scripts/i3'))
    try:
        import_module('i3_config').validate_config(main, cwd)
    finally:
        sys.path.pop(0)


def check_quickshell_lookup(shell):
    # Quickshell 0.3 consults a manifest before named dirs, and skips an XDG
    # root's named dirs when it contains a top-level shell.qml.
    for name in ('QS_CONFIG_PATH', 'QS_MANIFEST'):
        if os.environ.get(name):
            raise Blocked(f'{name} interferes with qs -c revenant; '
                          f'unset {name} in the installer and i3 session environments before retrying')
    for name, reason in (('manifest.conf', 'overrides named configuration lookup'),
                         ('shell.qml', 'hides named configurations in this XDG root')):
        path = shell.parent / name
        if path.is_file():
            raise Blocked(f'{display(path)} {reason}; leave it in place and integrate i3 '
                          f'manually using qs --path with {display(shell / "shell.qml")}')


def quickshell_startup(command, shell, installed):
    """Return a skip reason for a Revenant launch or an uncertain Quickshell command."""
    unclear = 'cannot rule out an existing Quickshell startup'
    existing = 'existing Revenant startup'
    hint = re.search(r'(?<![\w.-])(?:qs|quickshell)(?![\w.-])', command)
    try:
        words = shlex.split(command, comments=True)
    except ValueError:
        return unclear
    if words[:1] == ['--no-startup-id']:
        words = words[1:]
    if not words:
        return None
    if Path(words[0]).name not in ('qs', 'quickshell'):
        # Do not interpret shell wrappers, substitutions or compound commands.
        return unclear if hint or re.search(r'[$`*?\[~]', words[0]) else None
    if re.search(r'[$`;&|<>()\n]', command):
        return unclear

    selector = None
    args = iter(words[1:])
    for arg in args:
        if arg in ('ipc', 'msg', 'list', 'log', 'kill', '-h', '--help', '-V', '--version'):
            return None
        option, sep, value = arg.partition('=')
        if option in ('-c', '--config', '-p', '--path', '--log-rules', '--debug'):
            value = value if sep else next(args, '')
        elif re.fullmatch(r'-[cp].+', arg):
            option, value = arg[:2], arg[2:]
        elif (arg in ('--no-duplicate', '--daemonize', '--no-color', '--log-times',
                      '--verbose', '--waitfordebug') or re.fullmatch(r'-[dnv]+', arg)):
            continue
        else:
            return unclear
        if not value or value.startswith('-'):
            return unclear
        if option in ('--log-rules', '--debug'):
            continue
        if selector is not None or re.search(r'[*?\[~]', value):
            return unclear
        selector = (option, value)

    if selector is None:
        return unclear  # Default selection can depend on the session environment.
    option, value = selector
    if option in ('-c', '--config'):
        # Quickshell accepts trailing slashes on a named config directory.
        return existing if value.rstrip('/') == 'revenant' else None
    path = Path(value)
    if not path.is_absolute():
        return unclear  # i3's startup working directory need not be ours.
    try:
        path = path.resolve()
        if path in (shell, installed):
            return existing
        if path.is_dir():
            path = (path / 'shell.qml').resolve()
    except (OSError, RuntimeError):
        return unclear
    return existing if path in (shell / 'shell.qml', installed / 'shell.qml') else None


def i3_plan(src, shell, home, config, explicit, preview, skip=None, *, source_starter=False):
    folder = config / 'i3'
    for label, path in (('settings', config / 'revenant'), ('state', state_path(home))):
        resolved = resolved_data_path(path)
        if overlaps(folder, resolved):
            raise Blocked(f'i3 target {display(folder)} overlaps Revenant {label} '
                          f'{display(path)} (resolves to {display(resolved)}); '
                          'use separate locations for i3 and Revenant data before retrying')
    check_quickshell_lookup(shell)
    if lexical(home / '.i3')[0] != 'missing':
        raise Blocked(f'legacy or dual i3 paths ({display(home / ".i3")}); integrate manually')
    root, snapshot, _ = read_entry(folder, 'd')
    actual, original, issues = tree(folder, owned=True, skip=skip if skip and skip.startswith('.config.recovery-') else None) if root else ({}, {}, [])
    if issues:
        raise Blocked('unsafe i3 entries: ' + '; '.join(issues) + '; integrate manually')
    main = folder / 'config'
    shell_status, _ = lexical(shell)
    installed = shell.resolve() if shell_status in ('present', 'linked') else None
    if shell_status == 'linked' and installed != src:
        raise Blocked(f'linked shell location {display(shell)}; verify the target and integrate i3 manually')
    if installed is not None and lexical(installed / 'shell.qml')[0] == 'linked':
        raise Blocked(f'linked shell entrypoint {display(shell / "shell.qml")}; '
                      'verify the target and integrate i3 manually')
    if installed is None or not (installed / 'shell.qml').is_file():
        if not (preview or source_starter):
            raise Blocked('a usable installed shell is required before i3 setup')
        installed = src
    elif source_starter:
        installed = src
    for name in ('i3/revenant.config', 'i3/revenant-keys.config', 'scripts/i3/i3_config.py'):
        if lexical(installed / name)[0] != 'present' or not (installed / name).is_file():
            raise Blocked(f'shell file is missing or linked: {name}')
    payload = starter_payload(installed, shell)
    resolution = None
    if actual == payload[0]:
        return 'keep', ['keep: i3 starter unchanged'], None
    if actual and not explicit:
        custom = 'modules/keys/11-custom-apps.config'
        # Recognize the previous starter without rewriting its legacy include.
        legacy_block = ('# Window colours from the active theme (rewritten on every theme switch;\n'
                        '# until the first one, appearance.config\'s colours apply).\n'
                        'include ' + include_path(config / 'revenant/i3-colors.config') + '\n').encode()
        marker = b"# The shell's window rules, after appearance"
        old_starter = payload[1]['config'].replace(marker, legacy_block + marker, 1)
        if (custom in payload[1] and custom not in actual and
                original.get('config') in (payload[1]['config'], old_starter) and
                original.get('modules/keys.config') == payload[1].get('modules/keys.config') and
                not any(b'Custom Apps' in data for name, data in original.items()
                        if name.startswith('modules/keys/'))):
            return 'keep', ['keep: existing i3 starter and bindings',
                            '  Enable Open an app by adding only the empty Custom Apps module '
                            '(see docs/installer.md); do not replace the starter.'], None
        text = original.get('config', b'').decode('utf-8')
        if not text or re.search(r'(?im)^\s*(?:include\b|#.*(?:revenant|i3-config-wizard))|\\\s*\n', text):
            return 'keep', ['skip: existing i3 setup or unresolved includes; integrate manually'], None
        for match in re.finditer(r'(?im)^[ \t]*exec(?:_always)?[ \t]+([^\n]+)', text):
            reason = quickshell_startup(match[1], shell, installed)
            if reason:
                return 'keep', [f'skip: {reason}; integrate i3 manually'], None
        if not shutil.which('i3'):
            return 'keep', ['skip: cannot validate the existing i3 config (i3 is missing); integrate manually'], None
        if preview:
            # Dry run does not invoke i3; don't offer an append before validation.
            return 'keep', [f'would check: i3 -C -c {display(main)} (before offering any append)',
                            '  protected: an append would require separate [y/N] consent'], None
        if skip is None:
            try:
                validate_i3(installed, main, folder)
            except (ValueError, OSError, subprocess.TimeoutExpired) as exc:
                return 'keep', [f'skip: existing i3 validation failed: {display(exc)}; integrate manually'], None
        # After staged validation, only inspect the original again; the approved
        # snapshot proves it is still the baseline validated before staging.
        _, main_snapshot, current = read_entry(main, 'f')
        if current != original['config']:
            raise Blocked('i3 config changed during validation; preview again')
        target, root, kind = main, actual['config'], 'protected'
        block = '\n'.join(('', BEGIN,
                           'include ' + include_path(shell / 'i3/revenant.config'),
                           'include ' + include_path(shell / 'i3/revenant-keys.config'),
                           'exec --no-startup-id qs -c revenant',
                           "exec --no-startup-id sh -c 'pgrep -x xsettingsd >/dev/null || [ ! -f \"${XDG_CONFIG_HOME:-$HOME/.config}/xsettingsd/xsettingsd.conf\" ] || exec xsettingsd'",
                           '# <<< revenant <<<', ''))
        payload = current + (b'' if current.endswith(b'\n') else b'\n') + block.encode()
        lines = [f'append: Revenant block to {display(main)}',
                 *('  ' + line for line in block.strip().splitlines())]
        snapshot = [snapshot[0] if snapshot else None, main_snapshot]
    else:
        target, kind = folder, 'phrase' if actual else 'change'
        lines = [f'{"replace" if actual else "add"}: {display(shell / "i3/starter")} -> {display(folder)}']
        if 'config' in original:
            action = terminal_binding(src, shell, config, original)
            resolution = terminal_resolution(action)
            if resolution == 'unknown':
                raise Blocked('cannot safely determine the current Open terminal binding; '
                              'keep the existing config and integrate manually')
            if action and resolution.startswith('resolves '):
                rows, files = payload
                name = 'modules/keys/10-apps.config'
                data, count = re.subn(rb'(?m)^(bindsym \$mod\+Return )exec[^\r\n]*$',
                                      lambda match: match[1] + action.encode(), files.get(name, b''))
                if count != 1:
                    raise Blocked('cannot safely carry the terminal selection into the starter')
                files[name] = data
                rows[name][2] = digest(data)
                lines.append(f'  preserve Open terminal: {action} ({resolution} here)')
        if actual == payload[0]:
            return 'keep', ['keep: i3 starter unchanged'], None
    backup = bak(target) if root else None
    if backup:
        lines.append(f'  backup: {display(target.with_name(backup))} (retained)')
    lines.append('  validation: i3 -C against a private staged config; no reload')
    signature = [actual, snapshot, backup, digest(payload) if isinstance(payload, bytes) else payload[0], resolution]
    return kind, lines, (signature, target, root, payload, backup)


def bspwm_plan(src, shell, home, config, name, *, seed=False):
    folders = {'bspwmrc': 'bspwm', 'sxhkdrc': 'sxhkd'}
    target = config / folders[name] / 'bspwmrc'
    for other in (src, shell, config / 'revenant', state_path(home)):
        if overlaps(target.parent, resolved_data_path(other)):
            raise Blocked(f'configuration path overlaps Revenant files: {display(target)}')
    status, _ = lexical(target)
    if status != 'missing' and not seed:
        return 'keep', [f'keep: {display(target)}; see BSPWM integration in docs/installer.md'], None
    # Follow the same safe parent and no-replace checks as the shell publisher.
    parent_chain(target.parent)
    starter = src / 'scripts/install' / (name + '.in')
    _, _, data = read_entry(starter, 'f')
    if not data.strip():
        raise Blocked(f'missing or incomplete starter: {display(starter)}')
    root, snapshot, original = read_entry(target, 'f')
    if root and original == data and (name != 'bspwmrc' or root[1] & 0o100):
        return 'keep', [f'keep: {display(target)} (starter unchanged)'], None
    backup = bak(target) if root else None
    lines = [f'{"replace" if root else "add"}: {display(target)}']
    if backup:
        lines.append(f'  backup: {display(target.with_name(backup))} (retained)')
    return ('protected' if root else 'change'), lines, ([snapshot, digest(data), backup], target, root, data, backup)


def qt_login_plan(home, name):
    if name not in ('.profile', '.xprofile', '.xsessionrc'):
        raise ValueError('invalid X11 login profile')
    target = home / name
    root, signature, original = read_entry(target, 'f')
    legacy = b'''# >>> Revenant Qt >>>
if [ -n "${DISPLAY:-}" ] && [ -z "${QT_QPA_PLATFORMTHEME:-}" ]; then
    if command -v qt5ct >/dev/null 2>&1; then
        export QT_QPA_PLATFORMTHEME=qt5ct
    elif command -v qt6ct >/dev/null 2>&1; then
        export QT_QPA_PLATFORMTHEME=qt6ct
    fi
fi
# <<< Revenant Qt <<<
'''
    end = b'# <<< Revenant Qt <<<\n'
    block = legacy.removesuffix(end) + b'''if [ -n "${DISPLAY:-}" ] && command -v systemctl >/dev/null 2>&1; then
    case "${QT_QPA_PLATFORMTHEME:-}" in
        qt5ct|qt6ct) systemctl --user import-environment QT_QPA_PLATFORMTHEME >/dev/null 2>&1 || : ;;
    esac
fi
''' + end
    if original.count(legacy) == 1 and original.count(b'# >>> Revenant Qt >>>') == 1:
        data = original.replace(legacy, block)
        action = 'update'
    elif re.search(rb'(?m)^[ \t]*(?:export[ \t]+)?QT_QPA_PLATFORMTHEME[ \t]*=', original) or (
            b'# >>> Revenant Qt >>>' in original):
        return 'keep', [f'keep: existing Qt platform selection in {display(target)}'], None
    else:
        if b'\0' in original or re.search(rb'\\(?:\r?\n)?$', original):
            raise Blocked('cannot safely append the Qt export to this profile; set it manually')
        data = original + (b'\n' if original else b'') + block
        action = 'append' if root else 'add'
    backup = bak(target) if root else None
    lines = [f'{action}: {display(target)} (Qt platform theme at X11 login)']
    if backup:
        lines.append(f'  backup: {display(target.with_name(backup))} (retained)')
    return ('protected' if root else 'change'), lines, ([signature, digest(data), backup], target, root, data, backup)


def integration(src, shell, home, config, args):
    area, option, operation = args[:3]
    file_mode = 0o644
    executable = False

    def validate_sh(stage):
        subprocess.run(['sh', '-n', str(stage.resolve(strict=True))],
                       capture_output=True, check=True, timeout=10)

    if area == 'i3':
        def inspect(preview=False, skip=None):
            return i3_plan(src, shell, home, config, option == 'starter', preview, skip,
                           source_starter=operation == 'review-source')

        def validate(stage):
            path = stage.resolve(strict=True)
            validate_i3(shell, path / 'config' if path.is_dir() else path,
                        path if path.is_dir() else path.parent)
    elif area == 'bspwm':
        name = option.removeprefix('seed-')

        def inspect(_preview=False, _skip=None):
            return bspwm_plan(src, shell, home, config, name, seed=option != name)

        if name == 'bspwmrc':
            file_mode = 0o755
            executable = True
            validate = validate_sh
        else:
            validate = None
        if operation == 'apply' and lexical(shell / 'shell.qml')[0] != 'present':
            raise Blocked('a usable installed shell is required before BSPWM setup')
    elif area == 'qt-login':
        def inspect(_preview=False, _skip=None):
            return qt_login_plan(home, option)

        validate = validate_sh
    else:
        raise ValueError('unknown integration')

    kind, lines, result = inspect(operation == 'preview')
    if operation != 'apply':
        token = '-'
        if result:
            chain = parent_chain(result[1].parent)
            token = f'{len(chain)}:{digest(encode([result[0], chain]))}'
        print(kind, token)
        print('\n'.join(lines))
        return
    if result is None:
        raise Blocked('integration plan changed; preview again')
    signature, target, root, payload, backup = result
    chain = parent_chain(target.parent)
    # The approved shell copy can create a previously missing XDG parent.
    count_text, approved = args[3].split(':', 1)
    count = int(count_text)
    if count <= 0 or count > len(chain) or approved != digest(encode([signature, chain[:count]])):
        raise Blocked('integration plan changed; preview again')

    def recheck(skip):
        state = inspect(False, skip)[2]
        if state is None or state[0] != signature or parent_chain(target.parent)[:len(chain)] != chain:
            raise Blocked('integration files changed; preview again')

    kept = publish(target, root, payload, backup, recheck, validate, file_mode=file_mode, executable=executable)
    print(f'applied: {display(target)} (no session activation)')
    if kept:
        print(f'backup: {display(kept)}')


def interrupted(_signum, _frame):
    raise InterruptedError('installation interrupted')


def main():
    command, source, destination, mode, *args = sys.argv[1:]
    src = absolute(source).resolve(strict=True)
    target = absolute(destination)
    home, config = roots(src, target)
    if command == 'plan':
        kind, lines, plan = shell_plan(src, target, mode)
        print(kind, plan[0] if plan else '-')
        print('\n'.join(lines))
    elif command == 'apply':
        backup = shell_apply(src, target, mode, args[0])
        print('applied: shell copy')
        if backup:
            print(f'backup: {display(backup)}')
    elif command == 'terminal':
        print(terminal_status(src, target, home, config))
    else:
        integration(src, target, home, config, args)


if __name__ == '__main__':
    signal.signal(signal.SIGTERM, interrupted)
    signal.signal(signal.SIGHUP, interrupted)
    try:
        main()
    except Blocked as exc:
        print(f'blocked: {exc}', file=sys.stderr)
        sys.exit(3)
    except (KeyError, OSError, ValueError, subprocess.SubprocessError, KeyboardInterrupt) as exc:
        print(f'error: {display(exc)}', file=sys.stderr)
        sys.exit(1)
