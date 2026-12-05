"""Pause real GTK applies before reload consent or with a staged recovery record."""
import json
from pathlib import Path
import runpy
import sys
import time

worker = runpy.run_path(sys.argv[1])
colour = json.loads(sys.argv[5])['bg']
home = Path.home()
with (home / 'gtk-attempts').open('a') as log:
    print(colour, file=log)
if colour == '#bb2211':
    original = worker['fs']['live_permission']

    def delay(action):
        if action == 'gtk-reload':
            (home / 'gtk-held').touch()
            deadline = time.monotonic() + 5
            while not (home / 'gtk-release').exists():
                if time.monotonic() >= deadline:
                    raise ValueError('fixture timed out holding GTK publication')
                time.sleep(.02)
        original(action)

    worker['fs']['live_permission'] = delay
if colour == '#446688':
    grant = json.loads(sys.argv[6])
    imported = Path(sys.argv[3]) / 'integrations/gtk/gtk4.css'
    (home / 'gtk-import-before-opt-out').write_bytes(imported.read_bytes())
    integration = worker['Integration']
    record_exchange = integration.record_exchange

    def hold_record(self, path, folder, stage, prior, staged):
        record_exchange(self, path, folder, stage, prior, staged)
        (home / 'gtk-record-held').write_text(str(path.parent / (stage + '.json')))
        deadline = time.monotonic() + 5
        while not (home / 'gtk-record-release').exists():
            if time.monotonic() >= deadline:
                raise ValueError('fixture timed out holding the GTK recovery record')
            time.sleep(.02)
        saved = json.loads((self.root / 'settings.json').read_text())['plugins']['gtkTheme']
        assert saved == grant and grant['enabled'] is True, (saved, grant)

    integration.record_exchange = hold_record
print(json.dumps(worker['main'](sys.argv[2:])))
