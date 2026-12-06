# Development

[Wiki home](Home.md) · [Revenant](../../README.md)

Revenant uses QML on Quickshell for X11. Start with [the code layout](#layout) and [the development gate](#develop).

## Window managers

Revenant does not require or manage a compositor. **Settings → Shell → Plugins**
controls app theme templates and the window-manager editor preferences.
The i3 and BSPWM editors are available by default in their respective sessions.
See [App theme templates](../../plugins/README.md) for setup and IPC targets.
The window-manager seam is `Services.Wm` (`services/Wm.qml`), which forwards
to one backend in `services/wm/`: `i3` (a long-lived `i3-msg -t subscribe`
in, `i3-msg` commands out), `bspwm` (workspaces, windows, and focus), or `none`
(no supported WM). The `wm.backend`
setting picks it (`auto`, `i3`, `bspwm`, `none`; `auto` retries detection after
1 s, 3 s and 10 s, then stays `none` until the setting changes or the shell
restarts). Workspaces, Running apps, Window title and the window switcher
support i3 and BSPWM. BSPWM reads titles through X11 using python-xlib.
Keybinds, Windows & gaps, and Autostart's i3 `exec` lines are specific to i3.
See the [backend contract](../../services/wm/README.md) to add a window manager.

## X11 rules

- **Window types.** Only the bar is a `PanelWindow` (i3 docks it). Dropdowns
  and toasts are `PopupWindow`s (override-redirect, mouse-only). Keyboard
  panels are `FloatingWindow`s; Quickshell sets no WM_CLASS, so
  `i3/revenant.config` matches `revenant` for transient panels and
  `revenant-shot` for the screenshot selector. Settings (`revenant-settings`)
  is a regular i3 tile.
- **Without a compositor**, windows are opaque and square. Fades, item
  opacity and rounded shapes *inside* a window still work: Qt blends those
  itself.
- **Panels fit their content through i3.** A keyboard panel is sized from its
  `OverlaySurface`, but i3 keeps a floating window's size once mapped and
  ignores the window's own resizes, so `OverlayPanel` sends i3
  `resize set W H, move position center` when the content changes while open
  (batched over 30 ms). Don't animate a surface's size: that is an i3 command
  per frame.
- **Closing.** i3 runs `focus_follows_mouse no`: a panel closes when it loses
  focus (you clicked elsewhere). Dropdowns can't get focus, and
  `PopupWindow.grabFocus` only grabs on Wayland, so while one is open
  `scripts/system/click-watch.py` reports every button press (XInput2 raw events,
  which don't consume the click) and a press outside the popup closes it.

## Bundled widgets

Adding a widget type is two edits:

1. `widgets/<Name>.qml`, usually a `BarUi.BarWidget` from `components/bar/`. Read per-instance
   options as `instance.<key> ?? fallback`, with the same fallback as its
   option row.
2. `services/WidgetCatalog.qml`: one entry with its type, name, icon, file and
   options. TopBar loads the file, Settings → Bar lists and edits it, and
   `Settings.normalizeWidget()` keeps shared appearance keys as well as
   declared option keys, even if their rows are hidden.
   `check-architecture.sh` fails if an entry's file is missing or a widget
   file has no entry.

## Develop

```sh
./scripts/dev/check.sh                  # gate for this checkout — run before committing
./scripts/dev/run-qs-tests.sh navcursor  # one or more QML tests by name
./scripts/dev/screenshots.sh rose-pine   # retake the README screenshots in a nested desktop
./scripts/dev/export-repo.sh --url URL DIR  # the shell as its own repo: one fresh commit, checked
```

`export-repo.sh` is for when the shell lives inside a bigger repository: it
exports what is committed (never local edits), fills in the README's clone
URL, refuses if your home path, user name, git e-mail or host name appear in
any file, runs `check.sh` in the copy, commits once and sets `origin`. It
never pushes.

Run the gate from the Revenant checkout you want to check. It needs Bash,
Python 3, Perl, `qmllint` with Quickshell's QML modules, and, for runtime
coverage, `qs`, `jq` and `setsid`. Install `dbus-run-session` for a private
D-Bus session per QML test or widget check. The gate uses fixtures and
temporary paths; it does not install the shell, packages or services. The
QML runners stop their own test groups and remove their temporary directories
on exit; there is no deployment to undo.

[`check.sh`](../../scripts/dev/check.sh) lints the shell's `.qml` files except
`tests/` and `examples/`; warnings fail the gate. It then checks architecture
rules, Bash syntax and Python compilation, runs both Python unittest suites
([installer](../../tests/install/) and [system helpers](../../tests/system/)), runs the
QML suite, and checks each example widget. If `qs` is absent, the QML runner
exits successfully without running tests and the widget checker validates
only the manifest. Some Python tests also skip when their tools are missing.
Read the skip messages before treating a passing gate as runtime coverage.

Dev/test tools (not needed to run the shell):

| | Packages |
|---|---|
| Debian / Ubuntu | `qt6-declarative-dev-tools` (qmllint), `qml6-module-qttest` (QtTest, for `tests/vimkeys.qml`'s real key presses), `perl` (`check-architecture.sh`) |
| Arch | `qt6-declarative` (qmllint and QtTest), `perl` |
| Fedora | `qt6-qtdeclarative-devel` (qmllint), `qt6-qtdeclarative` (QtTest), `perl` |

Without QtTest, `tests/vimkeys.qml` skips its real-key checks and prints a
`skip:` line; the rest still runs.

Selected checks (the gate runs all discovered suites, not just this list):

| Check | Enforces |
|---|---|
| `check-architecture.sh` | shared-component ownership, `SettingsPage` pages, the widget catalog matches `widgets/`, no dead file in `components/`, no Niri/Wayland API or Wayland CLI tool |
| `tests/navcursor.qml` | `KeyNavCursor` + `SettingsPage` keyboard navigation |
| `tests/themepage.qml` | Themes & wallpapers loads; `presets`/`colours`/`wallpapers` open their tab; the tab is remembered; tab strip and grid are cursor stops |
| `tests/barreorder.qml` | bar widget drag-reorder |
| `tests/barstyle.qml` | bar widget styles |
| `tests/taskmanager.qml` | Task Manager: finds a process, two-press end really ends it (the test's own `sleep`), refuses others' processes |
| `tests/network.qml` | Connection details hides private values until Show all (reset on close); Saved & VPN parsing, auto-connect, two-click delete |
| `tests/polkitpanel.qml` | the admin prompt with a fake request: submit, retry, finish, cancel on close |
| `tests/session.qml` | key repeat / blanking / DPMS: batched saves, DPMS order, keep-awake |
| `tests/autostart.qml` | Autostart manager: custom commands (quoting, delay), off/on, system overrides, Run in i3 + reset, add app, remove, filter and search (systemd only read) |
| `tests/apps.qml` | apps whose `TryExec` program is missing are hidden, including ones installed while running |
| `tests/barprofiles.qml` | monitor profiles and presets normalized on load; layout-mode switch keeps the legacy secondary layout |
| `tests/queuedprocess.qml` | `QueuedProcess`: requests made mid-run aren't dropped (latest wins / keep all, in order) |
| `tests/settingsreload.qml` | a key deleted from settings.json goes back to its default (bound defaults re-bound); keys the file never had are left alone |
| `tests/notifhistory.qml` | notification history and toast selection |
| `tests/i3backend.qml` | the i3 backend's reducer (`services/wm/I3Backend.qml`): workspaces, tree walk, MRU, outputs |
| `tests/wm.qml` | `services/Wm.qml`: the backend contract (feature keys), forwarding, the deprecated `Services.I3`, `requires:` on Settings pages |
| `tests/themepublication.qml` | opt-in migration, linked Settings, committed palette output and per-template opt-out |
| `tests/plugins.qml` | bundled i3 Settings: capability gate, stable targets and fallback, toggle persistence across restart, and no changes to fixture i3 config |
| `tests/userwidgets.qml` | user widgets: catalog merge, option keys kept before the scan, broken folders reported, reload on save |
| `check-widget.sh examples/widgets/*` | the example user widgets load in a sandbox (and so the `qs.*` imports work) |

[`run-qs-tests.sh`](../../scripts/dev/run-qs-tests.sh) stages each test as
`shell.qml` beside copies of this checkout's shell directories. Each runs
in parallel with temporary HOME/XDG directories, offscreen rendering, and
stand-ins from `tests/bin` (including `xset`, `pactl`, `nmcli` and `i3-msg`).
It gives each run a private D-Bus session only when `dbus-run-session` is
available; otherwise it inherits the bus environment. Use the private bus
when running alongside a desktop session. Each test stops at its `RESULT:`
line. A new test is a `tests/<name>.qml` that prints
`  ok: …` per assertion and ends with `RESULT: all … passed` (or any other
`RESULT:` line on failure — catch exceptions so a crash still prints one);
`TEST_TIMEOUT` (default 60 s) bounds a hang.
`scripts/dev/qs-sandbox.sh` (sourced by `run-qs-tests.sh` and
`check-widget.sh`, not run directly) holds the shared watch/stop helpers: wait
for a `RESULT:` line, the process exiting or the timeout, then TERM the
sandboxed `qs` process group and KILL it 3 s later.

To check a widget without adding it to your bar, run this from the Revenant
checkout:

```sh
./scripts/dev/check-widget.sh examples/widgets/hello
```

[`check-widget.sh`](../../scripts/dev/check-widget.sh) uses the same runtime tools
and temporary setup. It validates the selected manifest and, with `qs`,
loads the widget offscreen using fallback values. `shows "…"`, when present,
is a snapshot after the settle delay (`CHECK_SETTLE`, default 2 s), not proof
that a poll succeeded. It does not test real bar layout or click the widget.
Test only QML you trust: it can still execute commands, and cleanup does not
undo arbitrary widget side effects.

Built-in widget components and extra imports in user widget folders may
need a restart; user `Widget.qml` and `widget.json` changes are watched.
See [how to stop and restart only the targeted instance](../installer.md#stop-or-restart-one-instance).

## Layout

```
shell.qml            entry point: bars, panels, IPC
services/            singletons: state and system access (Settings, Wm, Theme, …)
  wm/                window-manager backends (i3, bspwm, none)
lib/                 non-visual helpers (JsonScript, PolledProcess, QueuedProcess) and JS libraries
components/          shared building blocks (text, buttons, cards, popups, …)
  bar/  controlcenter/  clipboard/  settings/  screenshot/  appearance/
  widgeteditor/      manifest-driven widget options forms
panels/              windows and dropdowns (TopBar, ControlCenter, ClipboardPanel, …)
  settings/pages/    core Settings pages
plugins/             i3, BSPWM and sxhkd editor pages, plus app theme setup guides
widgets/             bar widgets; file = catalog type (services/WidgetCatalog.qml)
scripts/             clipboard/  screenshot/  theming/  i3/  bspwm/  sxhkd/
                     shared/  system/  install/  dev/
i3/                  revenant.config (rules) and revenant-keys.config (default binds)
themes/  assets/  tests/
```

A `Process` that may be asked to run again while it is still running must be
a `lib/QueuedProcess` (a plain one silently drops the request).

Text sizes come from `services/Ui.qml` (`textCaption` … `textHeading`, or
`Ui.px(n)`), scaled by Settings → Fonts → **Panel text size**; the bar's text
follows the bar text size instead. `check-architecture.sh` rejects literal
`pixelSize` values (anything but `Ui.px(…)`, nested parentheses included).
Settings controls, fonts and spacing: [docs/settings-ui.md](../settings-ui.md).

## Helper scripts

| Script | Used by | Notes |
|---|---|---|
| `theming/apply-theme-externals.sh` | Theme | loads the palette, runs the hooks |
| `theming/theme-hooks.py`, `theming/hook-lib.sh` | the above, Settings → Shell → Plugins → Personal | the hook runner (`run`, `list`) and helpers for custom hooks |
| `theming/apply-theme.sh` | other switchers | the hooks for a bare palette; does not run bundled theme plugins |
| `theming/theme-templates.py` | Theme | publishes palettes for the selected app templates |
| `theming/kitty-theme.sh` | legacy callers | retired entry point; prints setup guidance and exits with status `1` without writing |
| `theming/wallpaper.sh`, `apply-wallpaper.sh` | Wallpapers / Theme, login | feh (reapplied on monitor changes) |
| `screenshot/screenshot-capture.sh` | Print binds, IPC `screenshot` | maim (BMP) + window rects → IPC `screenshotSelect`; rects from the i3 tree, or from `ewmh-windows.py` when `i3-msg -t get_version` fails |
| `screenshot/ewmh-windows.py` | `screenshot-capture.sh` (no i3) | needs python3-xlib; prints the focused window rect, then all shown window rects, topmost first; both empty when the WM keeps no EWMH client list |
| `screenshot/screenshot-deliver.sh` | screenshot selector | PNG encode, xclip, save, notification |
| `clipboard/text-history.sh` | clipboard panel, Text | private CopyQ session and history operations |
| `clipboard/clip-image-watch.py` | `services/ClipImages.qml` | saves copied images (XFixes owner-change events), newest 40 |
| `i3/i3-key-editor.py`, `i3/keybinds.py` | Settings → Keybinds, cheat sheet | `keybinds.py` parses; the editor writes |
| `i3/i3-window-options.py`, `i3/i3_config.py` | Settings → Windows & gaps | `i3_config.py` is shared by every i3 writer |
| `system/monitor-layout.py` | Settings → Monitors, startup | xrandr; keep/revert watchdog |
| `system/session.py` | Keyboard, Screen & power, login | xset / login volume from `session.env` |
| `system/polkit-agent.sh` | Password prompts | start/stop the system's polkit agent |
| `system/sys-updates.sh` | Updates | apt / pacman / dnf, Flatpak and Snap checks + upgrades |
| `system/autostart.py`, `desktop_entries.py` | Settings → Autostart | follows dex's rules; custom commands stored base64. Like dex (one `--environment`), only the first entry of `XDG_CURRENT_DESKTOP` counts: under `ubuntu:GNOME`, `OnlyShowIn=GNOME` entries show as not for this desktop |
| `system/default-apps.py` | Default apps, Keybinds | Gio MIME associations |
| `system/network.py` | Settings → Network | nmcli: addresses, DNS, saved profiles, VPNs |
| `system/missing-tryexec.py` | `services/Apps.qml` | desktop entries whose `TryExec` isn't installed |
| `system/cpu-stats.sh`, `temps.sh` | system widgets | JSON |
| `system/color-pick.py`, `rfkill.py`, `click-watch.py` | colour picker, Bluetooth, dropdowns | python3-xlib / rfkill |
| `system/user-widgets.py` | `services/WidgetCatalog.qml` | your widgets folder as JSON; `check <folder>` |
| `system/agents-doc.sh` | `shell.qml`, at start | copies AGENTS.md to the config dir |
| [`install/shell-copy.py`](../../scripts/install/shell-copy.py) | `install.sh` | plans and publishes managed copies and guided i3/login edits |
| `dev/check.sh`, `check-architecture.sh`, `run-qs-tests.sh`, `check-widget.sh` | you, before committing | see *Develop* |
