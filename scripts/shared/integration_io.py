"""Filesystem checks shared by theme publishing and i3 config editing."""
from contextlib import contextmanager
import ctypes
import os
from pathlib import Path
import re
import stat


HEX = re.compile(r'#[0-9a-fA-F]{6}')
DIR = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
LIMIT = 1024 * 1024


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


def owned_file(name, parent, mask=0o022):
    with opened(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, parent) as fd:
        info = os.fstat(fd)
        if (not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or info.st_uid != os.getuid()
                or info.st_mode & mask or mount(fd) != mount(parent)):
            raise ValueError(f'Refusing linked, foreign or mounted file: {name}')
        with os.fdopen(os.dup(fd), 'rb') as stream:
            data = stream.read(LIMIT + 1)
        if len(data) > LIMIT or file_stamp(info) != file_stamp(os.fstat(fd)):
            raise ValueError(f'Cannot read a stable managed file: {name}')
        return file_stamp(info), data


def file_stamp(info):
    return (info.st_dev, info.st_ino, info.st_mode, info.st_size, info.st_mtime_ns, info.st_ctime_ns)


def rename(old, new, parent, flags):
    # NOREPLACE for initial installation; EXCHANGE keeps the previous inode
    # until replacement has been checked and synced.
    call = ctypes.CDLL(None, use_errno=True).renameat2
    call.argtypes = (ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint)
    if call(parent, os.fsencode(old), parent, os.fsencode(new), flags) != 0:
        errno = ctypes.get_errno()
        raise OSError(errno, os.strerror(errno), new)
