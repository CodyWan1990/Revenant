#!/usr/bin/env python3
"""Read and apply the BSPWM options exposed by Revenant."""
from collections import Counter
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import runpy
import subprocess
import sys


OPTIONS = {
    'window_gap': int,
    'border_width': int,
    'automatic_scheme': str,
    'initial_polarity': str,
    'split_ratio': float,
    'single_monocle': bool,
    'gapless_monocle': bool,
    'borderless_monocle': bool,
    'focus_follows_pointer': bool,
}
COLOURS = {
    'normal_border_color': 'selection',
    'active_border_color': 'comment',
    'focused_border_color': 'blue',
    'presel_feedback_color': 'blue',
}
PALETTE_FILE = 'bspwm/colors.conf'


def bspc(*args):
    result = subprocess.run(['bspc', *args], capture_output=True, text=True, timeout=3)
    if result.returncode:
        raise ValueError(result.stderr.strip() or f'BSPWM did not accept the {args[0]} request.')
    return result.stdout.strip()


def config(key, value=None):
    if value is None:
        return bspc('config', key)
    return bspc('config', key, str(value).lower() if isinstance(value, bool) else str(value))


def read_options():
    values = {}
    for key, kind in OPTIONS.items():
        value = config(key)
        values[key] = value == 'true' if kind is bool else kind(value)
    return values


def validate_options(changes):
    if not isinstance(changes, dict) or changes.keys() - OPTIONS.keys():
        raise ValueError('Unknown BSPWM option.')
    for key, value in changes.items():
        kind = OPTIONS[key]
        valid = type(value) is kind
        if key == 'window_gap':
            valid = valid and -1000 <= value <= 1000
        elif key == 'border_width':
            valid = valid and 0 <= value <= 1000
        elif key == 'split_ratio':
            valid = type(value) in (int, float) and 0 < value < 1
        elif key == 'automatic_scheme':
            valid = value in ('longest_side', 'alternate', 'spiral')
        elif key == 'initial_polarity':
            valid = value in ('first_child', 'second_child')
        if not valid:
            raise ValueError(f'Invalid value for {key}.')


def apply_options(changes):
    validate_options(changes)
    values = read_options()
    applied, errors = {}, []
    for key, value in changes.items():
        try:
            if values[key] != value:
                config(key, value)
            values[key] = applied[key] = value
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            errors.append(str(error))
    return {'values': values, 'applied': applied, 'warning': '\n'.join(errors)}


def plan_placement(locations, targets):
    current = locations.copy()
    if set(current.values()) != set((current | targets).values()):
        raise ValueError('Keep at least one workspace on each monitor.')
    commands = []
    while (pending := {desk: target for desk, target in targets.items() if current[desk] != target}):
        counts = Counter(current.values())
        desk = next((desk for desk in pending if counts[current[desk]] > 1), None)
        if desk is not None:
            commands.append(('desktop', hex(desk), '--to-monitor', hex(pending[desk]), '--follow'))
        else:
            # Every remaining source has one desktop, so the remaining moves form cycles.
            desk = next(iter(pending))
            other = next(other for other in pending if current[other] == pending[desk])
            commands.append(('desktop', hex(desk), '--swap', hex(other), '--follow'))
            current[other] = current[desk]
        current[desk] = pending[desk]
    return commands


def read_monitors():
    return json.loads(bspc('wm', '-d'))['monitors']


def placement_state():
    monitors = read_monitors()
    outputs = {monitor['name']: monitor['id'] for monitor in monitors}
    names = Counter(desk['name'] for monitor in monitors for desk in monitor['desktops'])
    desks = {desk['name']: desk['id'] if names[desk['name']] == 1 else None
             for monitor in monitors for desk in monitor['desktops']}
    locations = {desk['id']: monitor['id'] for monitor in monitors for desk in monitor['desktops']}
    return outputs, desks, locations


def validate_placement(changes):
    if not isinstance(changes, list) or any(
            not isinstance(row, dict) or row.keys() - {'workspace', 'output', 'created', 'renamedFrom'}
            or not all(isinstance(row.get(key), str) and row[key] for key in ('workspace', 'output'))
            or ('renamedFrom' in row and not isinstance(row['renamedFrom'], str))
            or type(row.get('created', False)) is not bool for row in changes):
        raise ValueError('Invalid BSPWM workspace placement.')
    if len({row['workspace'] for row in changes}) != len(changes):
        raise ValueError('Each workspace can be assigned only once.')


def validate_workspace_name(name):
    if not name.strip():
        raise ValueError('Enter a workspace name or number.')
    # BSPWM stores names in a 32-byte buffer and includes them verbatim in its JSON state.
    if len(name.encode('utf-8')) > 31:
        raise ValueError('Workspace names can use up to 31 UTF-8 bytes.')
    if '..' in name or re.search(r'[\x00-\x1f\x7f"\\#:]', name):
        raise ValueError('Use a name without control characters, quotes, backslashes, #, : or two consecutive dots.')


def create_workspace(name, monitor):
    validate_workspace_name(name)
    bspc('monitor', hex(monitor), '--add-desktops', name)


def confirm_placement(changes, outputs, desks, locations):
    return [row for row in changes if row['output'] in outputs
            and locations.get(desks.get(row['workspace'])) == outputs[row['output']]]


def add_workspace(row):
    validate_placement([row])
    outputs, desks, _ = placement_state()
    name, output = row['workspace'], row['output']
    if name in desks:
        raise ValueError(f'Workspace {name} already exists.')
    if output not in outputs:
        raise ValueError(f'Monitor {output} is unavailable.')
    create_workspace(name, outputs[output])
    applied = confirm_placement([dict(row, created=True)], *placement_state())
    if not applied:
        raise ValueError('BSPWM did not report the new workspace on the selected monitor.')
    return {'applied': applied, 'warning': ''}


def edit_workspace(edit):
    if (not isinstance(edit, dict) or edit.keys() - {'id', 'workspace', 'name'}
            or type(edit.get('id')) is not int or not isinstance(edit.get('workspace'), str)
            or ('name' in edit and not isinstance(edit['name'], str))):
        raise ValueError('Invalid BSPWM workspace edit.')
    desk_id, old = edit['id'], edit['workspace']
    name = edit.get('name')
    monitors = read_monitors()
    monitor = next((monitor for monitor in monitors if any(
        desk['id'] == desk_id and desk['name'] == old for desk in monitor['desktops'])), None)
    if monitor is None:
        raise ValueError('The workspace has changed. Select it again.')
    if name is None:
        if len(monitor['desktops']) <= 1:
            raise ValueError('Keep at least one workspace on each monitor.')
        bspc('desktop', hex(desk_id), '--remove')
    else:
        validate_workspace_name(name)
        if any(desk['name'] == name for monitor in monitors for desk in monitor['desktops']):
            raise ValueError(f'Workspace {name} already exists.')
        bspc('desktop', hex(desk_id), '--rename', name)
    outputs, desks, locations = placement_state()
    if (desk_id in locations if name is None else desks.get(name) != desk_id):
        raise ValueError('BSPWM did not confirm the workspace change.')
    return {'workspace': old, 'name': name, 'lastWithName': old not in desks,
            'output': next((output for output, ident in outputs.items() if ident == locations.get(desk_id)),
                           monitor['name'])}


def apply_placement(changes, *, restoring=False, removed=()):
    validate_placement(changes)
    if not isinstance(removed, (list, tuple)) or any(not isinstance(name, str) for name in removed):
        raise ValueError('Invalid list of removed BSPWM workspaces.')
    outputs, desks, locations = placement_state()
    warnings = []
    kept_names = {row['workspace'] for row in changes}
    if restoring:
        missing = [row for row in changes if row.get('created')
                   and row['workspace'] not in desks and row['output'] in outputs]
        for row in missing:
            try:
                name, origin = row['workspace'], row.get('renamedFrom')
                if origin in removed and origin not in kept_names and desks.get(origin) is not None:
                    validate_workspace_name(name)
                    bspc('desktop', hex(desks[origin]), '--rename', name)
                    desks.pop(origin)
                else:
                    create_workspace(name, outputs[row['output']])
            except (OSError, ValueError, subprocess.SubprocessError) as error:
                warnings.append(str(error))
        if missing:
            outputs, desks, locations = placement_state()
    targets = {}
    for row in changes:
        workspace, output = row['workspace'], row['output']
        if desks.get(workspace) is not None and output in outputs:
            targets[desks[workspace]] = outputs[output]
        elif not restoring:
            raise ValueError(f'Workspace {workspace} is missing or ambiguous, or monitor {output} is unavailable.')
    commands = plan_placement(locations, targets)
    try:
        for command in commands:
            bspc(*command)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        warnings.append(str(error))
    if commands:
        outputs, desks, locations = placement_state()
    applied = confirm_placement(changes, outputs, desks, locations)
    if restoring:
        kept_names.update(row['renamedFrom'] for row in changes
                          if row.get('renamedFrom') and row not in applied)
        counts = Counter(locations.values())
        for name in dict.fromkeys(removed):
            desk = desks.get(name)
            if name in kept_names or desk is None or counts[locations[desk]] < 2:
                continue
            try:
                bspc('desktop', hex(desk), '--remove')
                counts[locations[desk]] -= 1
            except (OSError, ValueError, subprocess.SubprocessError) as error:
                warnings.append(str(error))
    if not restoring and len(applied) != len(changes) and not warnings:
        warnings.append('BSPWM did not report all requested workspace moves.')
    return {'applied': applied, 'warning': '\n'.join(warnings)}


def palette_body(palette):
    return ''.join(f'{key} {palette[role]}\n' for key, role in COLOURS.items()).encode()


def apply_palette(body):
    values = dict(line.split() for line in body.decode().splitlines())
    if values.keys() != COLOURS.keys() or any(not re.fullmatch(r'#[0-9a-fA-F]{6}', v) for v in values.values()):
        raise ValueError('Invalid BSPWM palette.')
    previous = {key: config(key) for key in values}
    changed = []
    try:
        for key, value in values.items():
            if previous[key] != value:
                config(key, value)
                changed.append(key)
    except (OSError, ValueError, subprocess.SubprocessError):
        for key in reversed(changed):
            config(key, previous[key])
        raise


def restore_palette(directory):
    path = directory / 'integrations' / PALETTE_FILE
    try:
        marker, _, body = path.read_bytes().partition(b'\n')
    except FileNotFoundError:
        return
    digest = hashlib.sha256(os.fsencode(PALETTE_FILE) + b'\0' + body).hexdigest()
    if marker != f'# Revenant generated theme: {digest}'.encode():
        raise ValueError('The saved BSPWM palette was edited. Apply the current theme to restore the integration.')
    hooks = runpy.run_path(str(Path(__file__).resolve().parents[1] / 'theming/theme-hooks.py'))
    if not hooks['custom_hook_enabled'](directory, 'bspwm') or 'bspwm' in hooks['saved_disabled_ids']():
        apply_palette(body)


def main(args):
    operation, directory, *values = args
    directory = Path(directory)
    if operation == 'list' and not values:
        return {'values': read_options()}
    valid = {'apply': (1,), 'place': (1,), 'add': (1,), 'edit': (1,), 'restore': (2, 3, 4)}
    if len(values) not in valid.get(operation, ()):
        raise ValueError('Expected a BSPWM configuration action.')
    directory.mkdir(parents=True, exist_ok=True)
    fd = os.open(directory, os.O_RDONLY | os.O_DIRECTORY)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
        if operation != 'restore':
            changes = json.loads(values[0])
            if operation == 'place':
                return apply_placement(changes)
            if operation == 'add':
                return add_workspace(changes)
            if operation == 'edit':
                return edit_workspace(changes)
            return apply_options(changes)

        result = {}
        try:
            changes = json.loads(values[0])
            if changes != {}:
                result = apply_options(changes)
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            result['warning'] = str(error)
        if values[1] == 'theme':
            try:
                restore_palette(directory)
            except (OSError, ValueError, subprocess.SubprocessError) as error:
                result['warning'] = '\n'.join(filter(None, (result.get('warning'), str(error))))
        if len(values) >= 3:
            try:
                placement = json.loads(values[2])
                removed = json.loads(values[3]) if len(values) == 4 else []
                warning = apply_placement(placement, restoring=True, removed=removed)['warning'] if placement or removed else ''
            except (OSError, ValueError, subprocess.SubprocessError) as error:
                warning = str(error)
            result['warning'] = '\n'.join(filter(None, (result.get('warning'), warning)))
        return result
    finally:
        os.close(fd)


if __name__ == '__main__':
    try:
        print(json.dumps(main(sys.argv[1:])))
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(json.dumps({'error': str(error)}))
