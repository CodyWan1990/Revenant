#!/usr/bin/env python3
"""Publish opted-in app themes to fixed, Revenant-managed paths."""
from contextlib import ExitStack, contextmanager
import fcntl
import getopt
import hashlib
import json
import os
from pathlib import Path
import re
import runpy
import shutil
import signal
import socket
import stat
import subprocess
import sys
import time
import uuid

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / 'shared'))
sys.path.insert(0, str(HERE.parent / 'bspwm'))
import bspwm_config
from integration_io import DIR, HEX, file_stamp, identity, mount, opened, owned_dir, owned_file, rename

hooks = runpy.run_path(str(HERE / 'theme-hooks.py'))
ROLES = 'bg fg comment selection red green yellow blue mauve cyan'.split()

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


ACTIVE = 'fg selection fg comment bg comment fg fg fg bg bg black blue bg blue mauve selection bg selection fg comment blue'.split()
DISABLED = 'comment selection fg comment bg comment comment fg comment bg bg black selection comment blue mauve selection bg selection fg comment blue'.split()

GTK_SLOTS = ('RevenantGtkA', 'RevenantGtkB')
GTK_BASE_HINT = 'GTK3 needs the adw-gtk3 theme (adw-gtk3-theme on Fedora, adw-gtk-theme on Arch).'
THEME_NAME = re.compile(rb'(?m)^[^\S\r\n]*Net/ThemeName[ \t]+"([^"\\\r\n]+)"[ \t]*(?:#[^\r\n]*)?\r?$')

I3_COLOURS = {
    'focused': 'blue bg fg blue blue',
    'focused_inactive': 'selection bg fg selection selection',
    'unfocused': 'selection bg fg selection selection',
    'urgent': 'red bg fg red red',
    'placeholder': 'selection bg fg selection selection',
    'background': 'bg',
}


def kitty_palette(palette):
    directives = dict(background='bg', foreground='fg', selection_background='selection',
                      selection_foreground='bg', cursor='fg', url_color='cyan',
                      active_tab_foreground='bg', active_tab_background='fg',
                      inactive_tab_foreground='bg', inactive_tab_background='comment')
    normal = 'bg red green yellow blue mauve cyan fg'.split()
    bright = 'comment red green yellow blue mauve cyan fg'.split()
    directives.update((f'color{i}', role) for i, role in enumerate(normal + bright))
    return ('cursor_text_color background\n' + ''.join(
        f'{directive} {palette[role]}\n' for directive, role in directives.items())).encode('ascii')


def qt_palette(palette):
    palette = dict(palette, black='#000000')
    return ('[ColorScheme]\n' + ''.join(f'{group}_colors=' + ', '.join(palette[role] for role in roles) + '\n'
            for group, roles in (('active', ACTIVE), ('disabled', DISABLED), ('inactive', ACTIVE)))).encode('ascii')


def refresh_qtct(config_home):
    refreshed = False
    with opened(config_home.resolve(), DIR) as parent, ExitStack() as stack:
        for tool in ('qt5ct', 'qt6ct'):
            try:
                folder = owned_dir(tool, parent, mask=0o002)
                stack.callback(os.close, folder)
                # qtct watches its config directory for changes.
                os.utime(folder, ns=(os.fstat(folder).st_atime_ns, time.time_ns()))
                refreshed = True
            except (OSError, ValueError):
                continue
    return refreshed


def css_palette(palette, roles):
    return ''.join(f'@define-color {name} {palette[role]};\n'
                   for name, role in roles.items()).encode()


def active_scheme(config):
    try:
        stamp, raw = owned_file('kdeglobals', config)
    except FileNotFoundError:
        stamp, raw = None, b''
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
    try:
        found = file_stamp(os.stat('kdeglobals', dir_fd=config, follow_symlinks=False))
    except FileNotFoundError:
        found = None
    if found != stamp:
        raise ValueError('kdeglobals changed while reading the active scheme.')
    return stamp, selected


def checksum(data):
    return hashlib.sha256(data).hexdigest()


def marked(relative, data):
    marker = f'Revenant generated theme: {checksum(os.fsencode(relative) + bytes(1) + data)}'
    if relative.suffix == '.css':
        marker = f'/* {marker} */'
    else:
        marker = ('; ' if relative == Path('qt/palette.conf') else '# ') + marker
    return marker.encode() + b'\n' + data


def legacy_seal(app, root, logical, root_fd, relative, folder, fd, data):
    # Match the previous writers' seals so an edited or foreign file stays protected.
    leaf_id = identity(fd)
    if app == 'gtk':
        key = [(*identity(root_fd), mount(root_fd)), str(Path('integrations') / relative),
               (*leaf_id, mount(fd)), checksum(data)]
        return checksum(json.dumps(key).encode())
    if app == 'kde':
        return checksum(repr((identity(folder), leaf_id)).encode() + data)
    links = [[str(path), file_stamp(path.lstat()), os.readlink(path)]
             for path in (*reversed(logical.parents), logical) if path.is_symlink()]
    if app == 'kitty':
        pin = checksum(json.dumps([str(logical / 'integrations' / relative), str(root), links,
                                  identity(root_fd)], sort_keys=True).encode())
    else:
        pin = [str(logical), str(root), links, identity(root_fd)]
    return checksum(json.dumps([pin, identity(folder), leaf_id, checksum(data)], sort_keys=True).encode())


def is_managed(app, root, logical, root_fd, relative, folder, proof):
    stamp, data = proof
    _, _, body = data.partition(b'\n')
    if marked(relative, body) == data:
        return True
    if app == 'i3':
        path = root / 'integrations' / relative
        marker = f'# Revenant i3 integration v1: {checksum(os.fsencode(path) + bytes(1) + body)}\n'
        return data == marker.encode() + body
    with opened(relative.name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, folder) as fd:
        if file_stamp(os.fstat(fd)) != stamp:
            return False
        try:
            seal = os.getxattr(fd, f'user.revenant.{app}.v1')
        except OSError:
            return False
        return seal == legacy_seal(app, root, logical, root_fd, relative, folder, fd, data).encode()


def publish(root, logical, root_fd, relative, data):
    app = relative.parts[0]
    leaf = relative.name
    data = marked(relative, data)
    destination = root / 'integrations' / relative
    with ExitStack() as stack:
        folder = root_fd
        for part in ('integrations', *relative.parts[:-1]):
            try:
                os.mkdir(part, mode=0o700, dir_fd=folder)
            except FileExistsError:
                pass
            folder = owned_dir(part, folder)
            stack.callback(os.close, folder)
        try:
            prior = owned_file(leaf, folder)
        except FileNotFoundError:
            prior = None
        if prior:
            if not is_managed(app, root, logical, root_fd, relative, folder, prior):
                raise ValueError(f'Existing file is foreign or edited: {destination}')
            if data == prior[1]:
                return False
        if logical.resolve() != root or destination.parent.resolve() != destination.parent:
            raise ValueError(f'Managed theme directory changed: {destination.parent}')
        replace_file(destination, folder, prior, data)
        return True


def selinux_label(name, folder, prior):
    with opened(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, folder) as fd:
        if file_stamp(os.fstat(fd)) != prior[0]:
            raise ValueError(f'File changed before publication: {name}')
        attributes = set(os.listxattr(fd))
        if attributes - {'security.selinux'}:
            raise ValueError(f'The {name} file has extended attributes that would be lost.')
        return os.getxattr(fd, 'security.selinux') if attributes else None


def replace_file(destination, folder, prior, data, *, selinux_label=None, mask=0o022):
    leaf = destination.name
    stage = '.revenant-theme-' + uuid.uuid4().hex
    fd = os.open(stage, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600, dir_fd=folder)
    keep_stage = False
    try:
        with os.fdopen(fd, 'wb') as stream:
            if prior:
                os.fchmod(stream.fileno(), stat.S_IMODE(prior[0][2]) & 0o666)
            if selinux_label is not None and os.getxattr(fd, 'security.selinux') != selinux_label:
                raise ValueError(f'The replacement would change the SELinux label of {destination.name}.')
            stream.write(data)
            stream.flush()
            os.fsync(stream.fileno())
            staged_id = identity(stream.fileno())
        if not os.path.samestat(destination.parent.stat(), os.fstat(folder)) or destination.is_symlink():
            raise ValueError(f'Managed theme directory changed: {destination.parent}')
        if prior is None:
            rename(stage, leaf, folder, 1)  # No replace.
        else:
            if owned_file(leaf, folder, mask) != prior:
                raise ValueError(f'Managed theme changed while publishing: {destination}')
            rename(stage, leaf, folder, 2)  # Exchange keeps a concurrent replacement recoverable.
            keep_stage = True
            try:
                old_stamp, old_data = owned_file(stage, folder, mask)
                replaced_expected = (old_stamp[:-1], old_data) == (prior[0][:-1], prior[1])
            except (OSError, ValueError):
                replaced_expected = False
            if not replaced_expected:
                try:
                    stamp, current = owned_file(leaf, folder, mask)
                    if stamp[:2] == staged_id and current == data:
                        rename(stage, leaf, folder, 2)
                        keep_stage = False
                        os.fsync(folder)
                except (OSError, ValueError):
                    pass
                recovery = f' Previous entry retained at {destination.with_name(stage)}.' if keep_stage else ''
                raise ValueError(f'Managed theme changed during publication: {destination}.{recovery}')
            keep_stage = False
        os.fsync(folder)
    finally:
        if not keep_stage:
            try:
                os.unlink(stage, dir_fd=folder)
            except FileNotFoundError:
                pass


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
            legacy = home / '.xsettingsd'
            config = legacy if os.access(legacy, os.R_OK) else config_home / 'xsettingsd/xsettingsd.conf'
    except (error.XError, error.DisplayError, error.ConnectionClosedError, getopt.GetoptError) as exc:
        raise ValueError(f'Could not check the active XSETTINGS provider: {exc}') from exc

    def live_theme():
        try:
            if conn.get_selection_owner(atom) != owner:
                raise ValueError('The active XSETTINGS provider changed.')
        except (error.XError, error.DisplayError, error.ConnectionClosedError) as exc:
            raise ValueError(f'Could not check the active XSETTINGS provider: {exc}') from exc
        result = subprocess.check_output(['dump_xsettings', '-s', str(screen)], timeout=1,
                                         stderr=subprocess.DEVNULL)
        match = THEME_NAME.search(result)
        return match[1] if match else None

    return config, pidfd, live_theme


def gtk3_live(root, render_slot, put, provider):
    with ExitStack() as stack:
        config, pidfd, live_theme = provider
        path = config.resolve(strict=True)
        config_home = hooks['CONFIG'].parent
        if (not path.is_relative_to(Path.home().resolve()) and not path.is_relative_to(config_home.resolve())
                or path.is_relative_to(root)):
            raise ValueError('Use a separate user-owned xsettingsd config.')
        lock_dir = config_home / 'xsettingsd'
        lock_dir.mkdir(parents=True, exist_ok=True)
        lock = stack.enter_context((lock_dir / '.revenant-appearance.lock').open('a'))
        fcntl.flock(lock, fcntl.LOCK_EX)
        folder = stack.enter_context(opened(path.parent, DIR))
        prior = owned_file(path.name, folder)
        current = live_theme()
        matches = list(THEME_NAME.finditer(prior[1]))
        if len(matches) != 1 or matches[0][1] != current:
            raise ValueError('The xsettingsd config must contain one theme matching the live selection.')
        slot = GTK_SLOTS[1] if current == GTK_SLOTS[0].encode() else GTK_SLOTS[0]
        for leaf, css in render_slot(slot).items():
            put(leaf, css)
        if config.resolve() != path or live_theme() != current:
            raise ValueError('The xsettingsd config path or active theme changed before reload.')
        label = selinux_label(path.name, folder, prior)
        start, end = matches[0].span(1)
        contents = prior[1][:start] + slot.encode() + prior[1][end:]
        replace_file(path, folder, prior, contents, selinux_label=label)
        reload_xsettings(pidfd, live_theme, slot)
        return 'GTK3 theme switched live. Reopen libadwaita apps to refresh their palette.'


def reload_xsettings(pidfd, live_theme, slot):
    try:
        signal.pidfd_send_signal(pidfd, signal.SIGHUP)
        for _ in range(10):
            if live_theme() == slot.encode():
                return
            time.sleep(0.05)
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        raise ValueError(f'Theme selection saved, but xsettingsd reload could not be confirmed: {exc}') from exc
    raise ValueError('Theme selection saved, but xsettingsd did not report the new theme.')


def gtk_data_home():
    return Path(os.environ.get('XDG_DATA_HOME') or Path.home() / '.local/share')


def gtk_base():
    bases = (folder / 'adw-gtk3-dark/gtk-3.0' for folder in (gtk_data_home() / 'themes', Path('/usr/share/themes')))
    return next((path for path in bases if all((path / leaf).is_file() for leaf in ('gtk.css', 'gtk-dark.css'))), None)


def gtk_files(root, palette, put, *, live=True):
    shared = css_palette(palette, ADWAITA)
    put('gtk/gtk4.css', shared)
    leaves = ('gtk.css', 'gtk-dark.css')
    base = gtk_base()
    if base is None:
        return f'Libadwaita palette ready. {GTK_BASE_HINT}'
    base = base.absolute()

    def render_slot(slot):
        return {f'gtk/{slot}/gtk-3.0/{leaf}':
                f'@import url("{(base / leaf).as_uri()}");\n'.encode() + shared + css_palette(palette, GTK3)
                for leaf in leaves}

    themes = gtk_data_home() / 'themes'
    reason = 'Link both GTK3 themes for live reload.'
    if live and os.environ.get('DISPLAY') and all(
            (themes / slot).is_symlink()
            and (themes / slot).resolve() == root / 'integrations/gtk' / slot
            for slot in GTK_SLOTS):
        with ExitStack() as stack:
            try:
                provider = xsettingsd_provider(stack)
                if provider[2]() is None:
                    raise ValueError('xsettingsd has no active theme selection.')
            except (OSError, ValueError, subprocess.SubprocessError) as exc:
                reason = str(exc)
            else:
                return gtk3_live(root, render_slot, put, provider)

    for slot in GTK_SLOTS:
        for leaf, css in render_slot(slot).items():
            put(leaf, css)
    return f'GTK palettes ready. {reason} Reopen apps after selecting a theme.'


@contextmanager
def setup_folder(base, parts, *, create=False):
    if not base.is_absolute():
        raise ValueError(f'Theme setup needs an absolute directory: {base}')
    base = base.resolve()
    shell = HERE.parents[1]
    if base.is_relative_to(shell) or (base / Path(*parts)).is_relative_to(shell):
        raise ValueError('Theme setup needs a directory outside the shell.')
    if create:
        base.mkdir(parents=True, exist_ok=True)
    with ExitStack() as stack:
        folder = stack.enter_context(opened(base, DIR))
        info = os.fstat(folder)
        if info.st_uid != os.getuid() or info.st_mode & 0o002:
            raise ValueError(f'Refusing an unowned or shared directory: {base}')
        for part in parts:
            if create:
                try:
                    os.mkdir(part, mode=0o700, dir_fd=folder)
                except FileExistsError:
                    pass
            folder = owned_dir(part, folder, mask=0o002)
            stack.callback(os.close, folder)
        yield base / Path(*parts), folder


def edit_app_config(base, relative, update, *, write=True, create=True, create_only=False, mask=0o022):
    try:
        with setup_folder(base, relative.parts[:-1], create=write and create) as (directory, folder):
            path = directory / relative.name
            try:
                prior = owned_file(path.name, folder, mask)
            except FileNotFoundError:
                prior = None
            original = prior[1] if prior else b''
            contents = update(original)
            if create_only and prior is not None and original != contents:
                raise ValueError(f'Existing configuration kept: {path}')
            if not write:
                return prior is not None and original == contents
            if original == contents:
                return
            label = selinux_label(path.name, folder, prior) if prior else None
            if prior:
                backup = path.with_name(f'{path.name}.before-revenant-{uuid.uuid4().hex[:12]}')
                replace_file(backup, folder, None, original, selinux_label=label)
            replace_file(path, folder, prior, contents, selinux_label=label, mask=mask)
    except FileNotFoundError:
        if write and create:
            raise
        return False


def kitty_config(logical, enabled):
    if directory := os.environ.get('KITTY_CONFIG_DIRECTORY'):
        config = Path(directory).expanduser() / 'kitty.conf'
    else:
        config = logical.parent / 'kitty/kitty.conf'
        fallback = Path.home() / '.config/kitty/kitty.conf'
        if not os.path.lexists(config) and os.path.lexists(fallback):
            config = fallback
    if not config.is_absolute():
        raise ValueError('Kitty theme setup needs an absolute configuration directory.')
    palette = logical / 'integrations/kitty/revenant.conf'
    palette_target = palette.parent.resolve() / palette.name
    target = config.resolve(strict=os.path.lexists(config))
    if not (target.is_relative_to(Path.home().resolve()) or target.parent == config.parent.resolve()):
        raise ValueError('Kitty theme setup needs a user config linked within your home.')

    def update(original):
        if b'\0' in original:
            raise ValueError('The Kitty configuration is not a text file.')
        lines = original.splitlines(keepends=True)
        kept = []
        for index, line in enumerate(lines):
            option = line.strip().split(None, 1)
            continued = index + 1 < len(lines) and lines[index + 1].lstrip().startswith(b'\\')
            if len(option) == 2 and option[0] == b'include' and not continued:
                include = config.parent / Path(os.path.expanduser(os.path.expandvars(os.fsdecode(option[1]))))
                if include.parent.resolve() / include.name == palette_target:
                    continue
            kept.append(line)
        contents = b''.join(kept)
        if not enabled:
            if kept and kept[-1] != lines[-1] and not original.endswith(b'\n'):
                return contents.removesuffix(b'\r\n') if contents.endswith(b'\r\n') else contents.removesuffix(b'\n')
            return contents
        if len(kept) == len(lines) - 1 and kept == lines[:-1]:
            return original
        newline = b'\r\n' if b'\r\n' in original else b'\n'
        directive = b'include ' + os.fsencode(palette)
        if contents and not contents.endswith(b'\n'):
            return contents + newline + directive
        return contents + directive + newline

    # Stow and Git checkouts can have group-writable files under a user-owned directory.
    edit_app_config(target.parent, Path(target.name), update, create=enabled, mask=0o002)
    return {'message': 'Kitty palette include added.' if enabled else 'Kitty palette include removed.'}


def theme_link(base, relative, target, *, write=True):
    try:
        with setup_folder(base, relative.parts[:-1], create=write) as (directory, folder):
            name = relative.name
            try:
                link = Path(os.readlink(name, dir_fd=folder))
            except FileNotFoundError:
                if write:
                    # symlink() refuses an entry that appeared since readlink().
                    os.symlink(target, name, dir_fd=folder)
                return write
            except OSError:
                raise ValueError(f'Existing theme path is not a link: {directory / name}') from None
            if (directory / link).resolve() == target.resolve():
                return True
            raise ValueError(f'Existing theme link points somewhere else: {directory / name}')
    except FileNotFoundError:
        if write:
            raise
        return False


def qtct_settings(original, palette_link):
    if b'\0' in original or '\n' in str(palette_link) or '\r' in str(palette_link):
        raise ValueError('The Qt settings cannot be edited as INI text.')
    path = os.fsencode(palette_link)
    if re.search(rb'[\\",;#]', path):
        path = b'"' + path.replace(b'\\', b'\\\\').replace(b'"', b'\\"') + b'"'
    values = {b'style': b'Fusion', b'custom_palette': b'true', b'color_scheme_path': path}
    newline = b'\r\n' if b'\r\n' in original else b'\n'
    sections = list(re.finditer(rb'(?m)^[ \t]*\[([^\]\r\n]+)\][ \t]*(?:\r?\n|$)', original))
    appearances = [index for index, match in enumerate(sections) if match[1] == b'Appearance']
    if len(appearances) > 1:
        raise ValueError('The Qt settings contain more than one Appearance section.')
    if not appearances:
        return original.rstrip(b'\r\n') + (newline * 2 if original else b'') + b'[Appearance]' + newline + b''.join(
            key + b'=' + value + newline for key, value in values.items())
    index = appearances[0]
    start = sections[index].end()
    end = sections[index + 1].start() if index + 1 < len(sections) else len(original)
    body = original[start:end]
    for key, value in values.items():
        body, count = re.subn(rb'(?m)^([ \t]*' + key + rb'[ \t]*=[ \t]*)[^\r\n]*',
                              lambda match: match[1] + value, body)
        if count > 1:
            raise ValueError(f'The Qt Appearance section contains more than one {key.decode()} setting.')
        if not count:
            body = key + b'=' + value + newline + body
    prefix = original[:start]
    return prefix + (b'' if prefix.endswith(b'\n') else newline) + body + original[end:]


def setup_qt(logical, *, write, seed=False):
    tools = [name for name in ('qt5ct', 'qt6ct') if shutil.which(name)]
    if not tools:
        raise ValueError('Install qt5ct for Qt 5 apps or qt6ct for Qt 6 apps, then run setup again.')
    config = logical.parent
    ready = True
    for tool in tools:
        relative = Path(tool) / 'colors/revenant.conf'
        linked = theme_link(config, relative, logical / 'integrations/qt/palette.conf', write=write)
        selected = edit_app_config(config, Path(tool) / (tool + '.conf'),
                                   lambda original: qtct_settings(b'' if seed else original, config / relative),
                                   write=write, create_only=seed)
        if not write:
            ready = ready and linked and selected
    platform = (os.environ.get('QT_QPA_PLATFORMTHEME') or '').split(':')[0]
    if platform == 'qt6ct' and 'qt5ct' in tools:
        note = 'Reopen Qt 6 apps. Launch Qt 5 apps with QT_QPA_PLATFORMTHEME=qt5ct.'
    elif platform in tools:
        note = 'Reopen Qt apps to load the palette.'
    else:
        default = tools[0]
        note = f'Set QT_QPA_PLATFORMTHEME={default} in your X11 login profile, then log out and back in.'
    return {'ready': ready, 'message': f'Ready. {note}' if ready else ''}


def gtk4_settings(original, stylesheet):
    line = f'@import url("{stylesheet.as_uri()}");'.encode('ascii')
    css = re.sub(rb'/\*.*?\*/', b'', original, flags=re.S).removeprefix(b'\xef\xbb\xbf')
    if line in (value.strip() for value in css.splitlines()):
        return original
    if b'\0' in original:
        raise ValueError('The GTK4 stylesheet is not a text file.')
    header = re.match(rb'(?:\xef\xbb\xbf)?(?:@charset[ \t]+"[^"\r\n]+";[^\S\r\n]*\r?\n)?', original)
    index = header.end()
    return original[:index] + line + b'\n' + original[index:]


def xsettings_config(config_path, current, slot, *, running=False):
    def update(original):
        matches = list(THEME_NAME.finditer(original))
        if (len(matches) > 1
                or len(re.findall(rb'(?m)^[ \t]*Net/ThemeName\b', original)) != len(matches)
                or (running and (matches[0][1] if matches else None) != current)):
            raise ValueError('The xsettingsd configuration does not have a matching, unambiguous theme.')
        if matches:
            start, end = matches[0].span(1)
            return original[:start] + slot.encode() + original[end:]
        return original + (b'\n' if original and not original.endswith(b'\n') else b'') + (
            f'Net/ThemeName "{slot}"\n'.encode())

    edit_app_config(config_path.parent, Path(config_path.name), update)


def setup_xsettings(config, *, write):
    if not os.environ.get('DISPLAY'):
        raise ValueError('GTK3 live switching needs an X11 session.')
    if not all(shutil.which(tool) for tool in ('xsettingsd', 'dump_xsettings')):
        raise ValueError('Install xsettingsd for GTK3 live switching.')
    with ExitStack() as stack:
        try:
            config_path, pidfd, live_theme = xsettingsd_provider(stack)
        except NoXSettingsProvider as error:
            if not write:
                raise
            screen = str(error.screen)
        else:
            current = live_theme()
            if current not in tuple(slot.encode() for slot in GTK_SLOTS):
                if not write:
                    raise ValueError('Select a Revenant GTK3 theme through xsettingsd.')
                path = config_path.resolve(strict=True)
                if not (path.is_relative_to(Path.home().resolve()) or path.is_relative_to(config.resolve())):
                    raise ValueError('Use a separate user-owned xsettingsd config.')
                xsettings_config(path, current, GTK_SLOTS[0], running=True)
                reload_xsettings(pidfd, live_theme, GTK_SLOTS[0])
            return

    legacy = Path.home() / '.xsettingsd'
    path = legacy if os.access(legacy, os.R_OK) else config / 'xsettingsd/xsettingsd.conf'
    xsettings_config(path, None, GTK_SLOTS[0])
    with ExitStack() as stack:
        try:
            xsettingsd_provider(stack)
        except NoXSettingsProvider:
            subprocess.Popen(['xsettingsd', '-s', screen, '-c', str(path)], stdin=subprocess.DEVNULL,
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
        else:
            raise ValueError('An XSETTINGS provider started during setup. Run setup again.')
    for _ in range(10):
        with ExitStack() as stack:
            try:
                _, _, live_theme = xsettingsd_provider(stack)
            except NoXSettingsProvider:
                pass
            else:
                if live_theme() == GTK_SLOTS[0].encode():
                    return
        time.sleep(0.05)
    raise ValueError('xsettingsd did not report the new GTK3 theme.')


def setup_gtk(logical, *, write):
    gtk = logical / 'integrations/gtk'
    gtk4 = edit_app_config(logical.parent, Path('gtk-4.0/gtk.css'),
                           lambda original: gtk4_settings(original, gtk / 'gtk4.css'), write=write)
    try:
        if gtk_base() is None:
            raise ValueError(GTK_BASE_HINT)
        for slot in GTK_SLOTS:
            if not theme_link(gtk_data_home(), Path('themes') / slot, gtk / slot, write=write):
                return {'ready': False, 'message': 'GTK4 connected. Set up GTK3 for live switching.' if gtk4 else ''}
        setup_xsettings(logical.parent, write=write)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        return {'ready': False, 'message': f'GTK4 connected. {error}' if write or gtk4 else ''}
    return {'ready': bool(write or gtk4), 'message': 'Ready. Reopen libadwaita apps to load the palette.' if write or gtk4 else ''}


def kde_scheme(root, logical, palette, put):
    tool = shutil.which('plasma-apply-colorscheme')
    if not tool:
        raise ValueError('plasma-apply-colorscheme is not available.')
    with opened(logical.parent, os.O_RDONLY | os.O_DIRECTORY) as config:
        current = active_scheme(config)
        slot = 'RevenantB' if current[1] == 'RevenantA' else 'RevenantA'

        def render(name):
            roles = 'bg fg comment selection red green yellow blue mauve'.split()
            return subprocess.check_output(
                ['bash', str(HERE / 'kde-scheme.sh'), name, *(palette[role] for role in roles)], timeout=5)

        if current[1] in ('RevenantA', 'RevenantB'):
            relative = Path(f'kde/color-schemes/{current[1]}.colors')
            active = root / 'integrations' / relative
            try:
                with opened(active.parent, DIR) as folder:
                    _, contents = owned_file(active.name, folder)
            except FileNotFoundError:
                pass
            else:
                body = render(current[1])
                if contents in (body, marked(relative, body)):
                    return f'{current[1]} already selected with matching colours.'
        put(f'kde/color-schemes/{slot}.colors', render(slot))
        if (active_scheme(config) != current or logical.resolve() != root
                or not os.path.samestat(logical.parent.stat(), os.fstat(config))):
            raise ValueError('KDE settings changed before applying the scheme.')
        env = dict(os.environ, XDG_DATA_HOME=str(root / 'integrations/kde'))
        result = subprocess.run([tool, slot], env=env, stdin=subprocess.DEVNULL, capture_output=True,
                                text=True, errors='replace', timeout=30)
        if result.returncode:
            raise ValueError((result.stderr or result.stdout).strip()[-500:] or 'Plasma scheme selection failed.')
        if active_scheme(config)[1] != slot:
            raise ValueError(f'Plasma did not select {slot} in kdeglobals.')
        return f'Selected {slot} in KDE.'


def template_root(logical):
    if logical != hooks['CONFIG']:
        raise ValueError('Theme templates require this shell’s Settings directory.')
    root = logical.resolve()
    shell = HERE.parents[1]
    if root.is_relative_to(shell) or shell.is_relative_to(root):
        raise ValueError('Theme templates require a Settings directory separate from the shell.')
    return root


def setup_status(logical):
    template_root(logical)
    results = {}
    for app, status in (('qt', setup_qt), ('gtk', setup_gtk)):
        try:
            results[app] = status(logical, write=False)
        except (OSError, ValueError) as error:
            results[app] = {'ready': False, 'message': str(error)}
    return results


def apply(logical, ids, raw_palette, disabled, *, setup=False, seed_qt=False):
    root = template_root(logical)
    if not isinstance(raw_palette, dict) or any(
            not isinstance(raw_palette.get(role), str) or not HEX.fullmatch(raw_palette[role]) for role in ROLES):
        raise ValueError('Theme templates require a palette with six-digit RGB colours.')
    if not all(isinstance(values, list) and all(isinstance(item, str) for item in values)
               for values in (ids, disabled)):
        raise ValueError('Theme templates and disabled hooks must be lists of names.')
    if setup and (len(ids) != 1 or ids[0] not in ('kitty', 'qt', 'gtk')):
        raise ValueError('Choose Kitty, Qt or GTK for app theme setup.')
    palette = {role: raw_palette[role].lower() for role in ROLES}
    logical.mkdir(parents=True, exist_ok=True)
    with opened(root.parent, DIR) as parent, ExitStack() as stack:
        fd = owned_dir(root.name, parent, mask=0o002)
        stack.callback(os.close, fd)
        fcntl.flock(fd, fcntl.LOCK_EX)

        def put(relative, data):
            return publish(root, logical, fd, Path(relative), data)

        results = {}
        for app in dict.fromkeys(ids):
            try:
                if app not in ('kitty', 'qt', 'gtk', 'kde', 'i3', 'bspwm'):
                    continue
                if hooks['custom_hook_enabled'](logical, app) and (
                        app not in disabled or app not in hooks['saved_disabled_ids']()):
                    raise ValueError(f'Turn off the personal {app} hook before using this template.')
                if app == 'kitty':
                    if not re.fullmatch(r'[\w./ +@-]+', str(logical)) or any(p != p.strip() for p in logical.parts):
                        raise ValueError('The Settings path cannot be used in a literal Kitty include.')
                    put('kitty/revenant.conf', kitty_palette(palette))
                    if setup:
                        results[app] = kitty_config(logical, True)
                        continue
                    message = 'Kitty palette ready.'
                elif app == 'qt':
                    if seed_qt:
                        if os.path.lexists(logical / 'settings.json'):
                            results[app] = {'message': 'Existing Revenant settings kept. Use Qt Theme in Plugins.'}
                            continue
                        setup_qt(logical, write=False, seed=True)
                    message = 'Qt palette ready.'
                    changed = put('qt/palette.conf', qt_palette(palette))
                    if setup:
                        status = setup_qt(logical, write=True, seed=seed_qt)
                        if seed_qt:
                            edit_app_config(logical, Path('settings.json'),
                                            lambda _: b'{"theme":{"templates":["qt"]}}\n', create_only=True)
                            status['message'] = 'Fusion and the Revenant palette configured for installed Qt tools.'
                        results[app] = status
                        continue
                    if changed:
                        if refresh_qtct(logical.parent):
                            message += ' Live reload requested from qtct.'
                        else:
                            message += ' Reopen apps to use the new colours.'
                elif app == 'gtk':
                    message = gtk_files(root, palette, put, live=not setup)
                    if setup:
                        results[app] = setup_gtk(logical, write=True)
                        continue
                elif app == 'kde':
                    message = kde_scheme(root, logical, palette, put)
                elif app == 'bspwm':
                    body = bspwm_config.palette_body(palette)
                    put(bspwm_config.PALETTE_FILE, body)
                    if os.environ.get('REVENANT_WM_BACKEND') == 'bspwm':
                        bspwm_config.apply_palette(body)
                        message = 'BSPWM colours applied.'
                    else:
                        message = 'BSPWM palette ready for your next BSPWM session.'
                else:
                    put('i3/colors.config', ''.join(f'client.{name} ' + ' '.join(palette[role] for role in roles.split())
                                                    + '\n' for name, roles in I3_COLOURS.items()).encode())
                    message = 'i3 palette ready. Reload i3 to use the new colours.'
                results[app] = {'message': message}
            except (OSError, ValueError, subprocess.SubprocessError) as error:
                results[app] = {'error': str(error)}
        return results


if __name__ == '__main__':
    try:
        op, config, *args = sys.argv[1:]
        if op == 'seed-qt' and not args:
            raw = json.loads((HERE.parents[1] / 'themes/dracula.json').read_bytes())['palette']
            result = apply(Path(config), ['qt'], {role: '#' + raw[role] for role in ROLES}, [],
                           setup=True, seed_qt=True)['qt']
            if 'error' in result:
                raise ValueError(result['error'])
            print(result['message'])
            sys.exit(0)
        if op == 'status' and not args:
            results = setup_status(Path(config))
        elif op == 'disconnect-kitty' and not args:
            template_root(Path(config))
            results = {'kitty': kitty_config(Path(config), False)}
        elif op in ('apply', 'setup'):
            selected, colours, off = args
            results = apply(Path(config), json.loads(selected), json.loads(colours), json.loads(off),
                            setup=op == 'setup')
        else:
            raise ValueError('Expected a theme template action.')
        print(json.dumps({'templates': results}))
    except (OSError, ValueError, TypeError, RuntimeError, KeyError) as error:
        if sys.argv[1:2] == ['seed-qt']:
            sys.exit(str(error))
        print(json.dumps({'error': str(error)}))
