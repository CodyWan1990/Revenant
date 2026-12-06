"""Read settings and reload the xsettingsd instance on the current X11 display."""

import getopt
import os
from pathlib import Path
import re
import shutil
import signal
import socket
import struct
import time


def xsettings_config_path(home, config):
    legacy = home / '.xsettingsd'
    return legacy if os.access(legacy, os.R_OK) else config / 'xsettingsd/xsettingsd.conf'


def string_setting(data, key):
    """Return a named string from an XSETTINGS property, in either byte order."""
    if len(data) < 12 or data[0] not in (0, 1):
        raise ValueError('Invalid XSETTINGS property.')
    endian = '<' if data[0] == 0 else '>'
    count, = struct.unpack_from(endian + 'I', data, 8)
    offset = 12
    try:
        for _ in range(count):
            kind, length = struct.unpack_from(endian + 'BxH', data, offset)
            start = offset + 4
            name = data[start:start + length]
            offset = start + ((length + 3) & ~3) + 4  # name padding and change serial
            if kind == 1:
                length, = struct.unpack_from(endian + 'I', data, offset)
                start = offset + 4
                offset = start + ((length + 3) & ~3)
                if offset <= len(data) and name == key:
                    return bytes(data[start:start + length])
            elif kind in (0, 2):
                offset += 4 if kind == 0 else 8
            else:
                raise ValueError('Unknown XSETTINGS value type.')
            if offset > len(data):
                raise ValueError('Truncated XSETTINGS property.')
    except struct.error as exc:
        raise ValueError('Truncated XSETTINGS property.') from exc
    return None


class NoXSettingsProvider(ValueError):
    def __init__(self, screen):
        super().__init__('No active XSETTINGS provider.')
        self.screen = screen


def xsettingsd_provider(stack):
    try:
        from Xlib import display, error
        from Xlib.ext import res
    except ImportError as exc:
        raise ValueError('GTK3 live reload needs python-xlib.') from exc
    try:
        conn = display.Display()
        stack.callback(conn.close)
        if conn.display.socket.family != socket.AF_UNIX:
            raise ValueError('GTK3 live reload needs a local X11 display.')
        screen = conn.get_default_screen()
        atom = conn.intern_atom(f'_XSETTINGS_S{screen}', only_if_exists=True)
        owner = conn.get_selection_owner(atom) if atom else None
        if not owner:
            raise NoXSettingsProvider(screen)
        ids = conn.res_query_client_ids([{'client': owner.id, 'mask': res.LocalClientPIDMask}]).ids
        if len(ids) != 1 or len(ids[0].value) != 1 or ids[0].value[0] < 2:
            raise ValueError('Cannot identify the active XSETTINGS process.')
        pid = ids[0].value[0]
        pidfd = os.pidfd_open(pid)
        stack.callback(os.close, pidfd)
        proc = Path(f'/proc/{pid}')
        executable = shutil.which('xsettingsd')
        if (not executable or proc.stat().st_uid != os.getuid()
                or not (proc / 'exe').samefile(executable)):
            raise ValueError('The active XSETTINGS provider is not your xsettingsd process.')
        env = dict(item.split('=', 1) for item in os.fsdecode((proc / 'environ').read_bytes()).split('\0')
                   if '=' in item)
        display_number = re.compile(r'^(?:unix/)?:(\d+)(?:\.\d+)?$')
        current_display = display_number.fullmatch(os.environ.get('DISPLAY', ''))
        provider_display = display_number.fullmatch(env.get('DISPLAY', ''))
        if not current_display or not provider_display or current_display[1] != provider_display[1]:
            raise ValueError('The xsettingsd process belongs to a different display.')
        args = os.fsdecode((proc / 'cmdline').read_bytes()).rstrip('\0').split('\0')[1:]
        options, rest = getopt.gnu_getopt(args, 'c:s:', ['config=', 'screen='])
        configs = [Path(value) for key, value in options if key in ('-c', '--config')]
        if rest or len(configs) > 1:
            raise ValueError('Cannot determine the active xsettingsd config.')
        if configs:
            config = (proc / 'cwd').resolve() / configs[0]
        else:
            home = Path(env.get('HOME') or Path.home())
            config_home = Path(env.get('XDG_CONFIG_HOME') or home / '.config')
            config = xsettings_config_path(home, config_home)
    except (error.XError, error.DisplayError, error.ConnectionClosedError, getopt.GetoptError) as exc:
        raise ValueError(f'Could not check the active XSETTINGS provider: {exc}') from exc

    def read_setting(key=b"Net/ThemeName"):
        try:
            property_atom = conn.intern_atom('_XSETTINGS_SETTINGS')
            value = owner.get_property(property_atom, property_atom, 0, 262144)
            if conn.get_selection_owner(atom) != owner:
                raise ValueError('The active XSETTINGS provider changed.')
        except (error.XError, error.DisplayError, error.ConnectionClosedError) as exc:
            raise ValueError(f'Could not check the active XSETTINGS provider: {exc}') from exc
        if value is None:
            return None
        if value.format != 8 or value.bytes_after:
            raise ValueError('Invalid XSETTINGS property.')
        return string_setting(value.value, key)

    return config, pidfd, read_setting


def reload_xsettings(pidfd, read_setting, expected):
    try:
        signal.pidfd_send_signal(pidfd, signal.SIGHUP)
        for _ in range(10):
            if read_setting() == expected:
                return
            time.sleep(0.05)
    except (OSError, ValueError) as exc:
        raise ValueError(f'Setting saved, but xsettingsd reload could not be confirmed: {exc}') from exc
    raise ValueError('Setting saved, but xsettingsd did not report the new value.')
