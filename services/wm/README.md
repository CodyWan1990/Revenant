# services/wm/: window-manager backends

`services/Wm.qml` (the `Services.Wm` singleton) is the shell's one
window-manager seam. It holds one instance of every backend here, picks one
(`backend`), sets its `active`, and forwards the public interface to it.
`services/I3.qml` is a deprecated forwarder to Wm, kept so users' own widgets
that say `Services.I3` keep working.

| File | What |
|---|---|
| `WmBackend.qml` | the contract: every property, signal and function a backend provides, with no-op defaults, and the `features` keys |
| `I3Backend.qml` | i3: `i3-msg -t subscribe` stream in, `get_workspaces` / `get_tree` / `get_outputs` to refresh, `i3-msg` commands out |
| `BspwmBackend.qml` | BSPWM: `bspc subscribe report` stream in, `bspc wm -d` snapshots, X11 title events, desktop and window focus commands |
| `NoneBackend.qml` | no supported WM running: empty lists, every feature off |

## The interface (`Services.Wm`)

| Member | |
|---|---|
| `backend` | id of the selected backend: `"i3"` \| `"bspwm"` \| `"none"`; `""` until Settings has loaded |
| `ready` | the selected backend has its first full state (false while `backend` is `""`) |
| `features` | `{ workspaces, windows, focusWindow, resizeFloating, i3Config, keybindList }`, all bools (see `WmBackend.qml`) |
| `has(feature)` | `features[feature] === true`; `""` / undefined is true (no requirement) |
| `workspaces`, `windows`, `focusedWindowId`, `focusedWindowTitle`, `primaryOutput`, `focusedScreen` | current desktops, windows, focus, and outputs |
| `focusMoved()` | signal |
| `focusWorkspace(idx)`, `focusWindow(id)`, `quit()`, `resizeFloating(title, w, h)` | |
| `keybindScript` | the backend's keybind cheat-sheet script, relative to `scripts/` (`"i3/keybinds.py"`), or `""` for none; read by `KeybindsPanel.qml` |
| `backends` | `{ id: backend instance }` for every backend; `impl`, `isAuto()` and the `wm.backend` values all come from it |
| `impl` | the selected backend (the inactive `none` one while `backend` is `""`) |

Selection: the `wm.backend` setting (`Settings.wmBackend`): `"auto"` (default),
`"i3"`, `"bspwm"` or `"none"`. `auto` runs the detection rules in `Wm.qml`, first match wins,
else `none`.

## Adding a backend (bspwm, awesome, …)

Every place a backend touches:

1. **The backend:** `services/wm/<Name>Backend.qml`, a `WmBackend { … }`.
   Set `features` to what it really supports, bind the state properties,
   override the functions it supports, and set `keybindScript` if it has a
   keybind cheat-sheet script. Nothing may run while `active` is false.
2. **`services/Wm.qml`:** its instance
   (`active: root.backend === "<id>"`), its entry in the `backends` map, and
   one detection rule in `internal.detect()`. `isAuto()` and `impl` read the
   map, so `wm.backend: "<id>"` works from then on (add a Settings choice
   for it, if there is one).
3. **Autostart:** nothing. `scripts/system/autostart.py` writes i3 `exec`
   lines only for `REVENANT_WM_BACKEND=i3`; any other backend means none.
4. **Architecture check:** if it runs an IPC tool not yet listed, add it to
   the tool regex in `scripts/dev/check-architecture.sh`, so only this folder
   may name it.
5. **A test:** `tests/<id>backend.qml` feeding canned WM output to its
   reducer, like `tests/i3backend.qml`.

Only the files in this folder may run a WM's IPC tool from QML, with one
exception: `services/Wm.qml`'s detection probe, which
picks the backend. `scripts/` are exempt; `scripts/dev/check-architecture.sh`
enforces it.
UI that only makes sense for one WM declares the feature it needs
(`requires:` in `services/SettingsTabs.qml`, or `Services.Wm.features.<key>`).
