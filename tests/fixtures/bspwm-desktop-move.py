"""Apply test-only desktop changes and notify the fake BSPWM subscriber."""
import json
from pathlib import Path
import sys


directory, operation, desktop, argument = sys.argv[1:]
folder = Path(directory)
path = folder / 'state.json'
state = json.loads(path.read_text())
if operation in ('add', 'move'):
    target = next(monitor for monitor in state['monitors'] if monitor['id'] == int(argument, 16))
if operation == 'add':
    desk_id = max(desk['id'] for monitor in state['monitors'] for desk in monitor['desktops']) + 1
    desk = {'id': desk_id, 'name': desktop, 'root': None}
else:
    desk_id = int(desktop, 16)
    source, desk = next((monitor, desk) for monitor in state['monitors']
                        for desk in monitor['desktops'] if desk['id'] == desk_id)
    if operation == 'rename':
        desk['name'] = argument
    else:
        assert len(source['desktops']) > 1
        source['desktops'].remove(desk)
        if source['focusedDesktopId'] == desk_id:
            source['focusedDesktopId'] = source['desktops'][0]['id']
if operation in ('add', 'move'):
    target['desktops'].append(desk)
temporary = path.with_suffix('.tmp')
temporary.write_text(json.dumps(state))
temporary.replace(path)
with (folder / 'events').open('a') as events:
    events.write('WMright:F1:f3:LT\n')
