"""Filesystem and live-consent primitives shared by integration workers."""
from contextlib import contextmanager
import ctypes
import hashlib
import os
from pathlib import Path
import re
import select
import stat
import sys


HEX = re.compile(r'#[0-9a-fA-F]{6}')
DIR = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
LIMIT = 1024 * 1024


def live_permission(action, suffix=''):
    print(f'REVENANT_{action.upper()}_READY', file=sys.stderr, flush=True)
    if not select.select([sys.stdin], [], [], 3)[0] or os.read(sys.stdin.fileno(), 16) != (action + '\n').encode():
        raise ValueError(f'Live {action} permission was withdrawn or unavailable{suffix}.')


def path_arg(value):
    path = Path(value)
    if not path.is_absolute() or '..' in path.parts or any(not c.isprintable() for c in value):
        raise ValueError(f'Use an absolute path without parent traversal or control characters: {value!r}')
    return path


def identity(fd):
    info = os.fstat(fd)
    return (info.st_dev, info.st_ino)


def mount(fd):
    for line in Path(f'/proc/self/fdinfo/{fd}').read_text().splitlines():
        if line.startswith('mnt_id:'):
            return line.split()[1]
    raise ValueError('Cannot verify the mount identity of the integration path.')


@contextmanager
def opened(name, flags, parent=None):
    fd = os.open(name, flags, dir_fd=parent)
    try:
        yield fd
    finally:
        os.close(fd)


def owned_dir(name, parent, mask=0o022):
    fd = os.open(name, DIR, dir_fd=parent)
    try:
        info = os.fstat(fd)
        if info.st_uid != os.getuid() or info.st_mode & mask or mount(fd) != mount(parent):
            raise ValueError(f'Refusing unowned, shared or mounted directory: {name}')
        return fd
    except BaseException:
        os.close(fd)
        raise


def owned_file(name, parent):
    with opened(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, parent) as fd:
        info = os.fstat(fd)
        if (not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or info.st_uid != os.getuid()
                or info.st_mode & 0o022 or mount(fd) != mount(parent)):
            raise ValueError(f'Refusing linked, foreign or mounted file: {name}')
        with os.fdopen(os.dup(fd), 'rb') as stream:
            data = stream.read(LIMIT + 1)
        if len(data) > LIMIT or file_stamp(info) != file_stamp(os.fstat(fd)):
            raise ValueError(f'Cannot read a stable managed file: {name}')
        return file_stamp(info), data


def file_stamp(info):
    return (info.st_dev, info.st_ino, info.st_mode, info.st_size, info.st_mtime_ns, info.st_ctime_ns)


def snapshot(path):
    # Nonblocking even if an include was replaced by a FIFO after i3 read it.
    with opened(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK) as fd:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_size > LIMIT:
            raise ValueError(f'Cannot verify included configuration: {path}')
        with os.fdopen(os.dup(fd), 'rb') as stream:
            data = stream.read(LIMIT + 1)
        stamp = file_stamp(info)
        if len(data) > LIMIT or stamp != file_stamp(os.fstat(fd)) or stamp != file_stamp(path.stat()):
            raise ValueError(f'Configuration changed while reading: {path}')
        return stamp, hashlib.sha256(data).hexdigest()


def link_chain(path):
    links = []
    for entry in (*reversed(path.parents), path):
        info = entry.lstat()
        if stat.S_ISLNK(info.st_mode):
            links.append((str(entry), file_stamp(info), os.readlink(entry)))
    return links


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError('Duplicate key in settings.json.')
        result[key] = value
    return result


def rename(old, new, parent, flags):
    # NOREPLACE for initial installation; EXCHANGE keeps the previous inode
    # until replacement has been checked and synced.
    call = ctypes.CDLL(None, use_errno=True).renameat2
    call.argtypes = (ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint)
    if call(parent, os.fsencode(old), parent, os.fsencode(new), flags) != 0:
        errno = ctypes.get_errno()
        raise OSError(errno, os.strerror(errno), new)
