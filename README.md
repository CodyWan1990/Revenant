# Revenant

A [Quickshell](https://quickshell.outfoxxed.me/) (QML) desktop shell for **i3
on X11**, for people going back to X11 and i3 (other window managers work
with fewer features). It replaces polybar, dunst and
rofi:

- a bar per monitor (per-monitor layouts and presets, four widget styles,
  ~35 widgets)
- a Control Center: Wi-Fi, Bluetooth, Do Not Disturb and mute toggles,
  volume, media, and Network (with a traffic graph) / Bluetooth /
  Notifications / Updates sections
- notifications with history, and an on-screen display for volume
- a clipboard panel: text (clipmenu), copied images and emoji, one popup
- Flameshot-style screenshots: freeze the screen, pick a window, monitor or
  area, draw arrows and boxes, then copy or save
- an app launcher, Alt+Tab window switcher, power menu, Task Manager,
  keybind cheat sheet and notepad
- a Settings window that also edits your i3 keybinds and window options
  (checked with `i3 -C`), X11 monitor layout, autostart, default apps,
  Wi-Fi, Bluetooth, polkit prompts, and KDE theming, with opt-in theme
  integration for i3, Kitty, GTK3 and Qt

> [!NOTE]
> **Built with AI.** Much of Revenant's code and documentation was written
> with AI coding assistants (Claude Code and Codex), directed, reviewed and tested by
> the author on real machines and fresh VMs. It's a personal project, offered
> as is: read what a script does before you run it, especially the installer,
> which uses `sudo`. Bug reports and fixes are welcome.

![Settings → Themes & wallpapers: the current look, and every colour theme as a preview card](docs/screenshots/settings.jpg)

| | |
|---|---|
| ![The bar on a fresh install (Tokyo Night)](docs/screenshots/desktop.jpg) | ![The app launcher](docs/screenshots/launcher.jpg) |

<sub>Screenshots come from `scripts/dev/screenshots.sh [theme]`, which runs the
shell in a throwaway nested desktop.</sub>

**Coding agents:** read [AGENTS.md](AGENTS.md) — how to change the bar, write
widgets and theme hooks, and drive the shell over IPC. The shell copies it to
`~/.config/revenant/AGENTS.md` at start, so agents working there find it too.
Claude Code reads `CLAUDE.md` rather than `AGENTS.md`: the shell's `CLAUDE.md`
imports it, and so does the one created in `~/.config/revenant/`.

Revenant does not require or manage a compositor. **Settings → Shell → Plugins**
controls bundled contributions. **i3 Settings** is on by default and contributes
only on a backend with `i3Config`. Turning it off hides its editors without
changing i3 or its config. See [Bundled plugins](plugins/README.md) for the scope,
IPC targets, and what stays available.
The window-manager seam is `Services.Wm` (`services/Wm.qml`), which forwards
to one backend in `services/wm/`: `i3` (a long-lived `i3-msg -t subscribe`
in, `i3-msg` commands out) or `none` (no supported WM). The `wm.backend`
setting picks it (`auto`, `i3`, `none`; `auto` retries the i3 probe after
1 s, 3 s and 10 s, then stays `none` until the setting changes or the shell
restarts). Without i3: the Workspaces, Running apps and Keybinds widgets hide
(and the bar editor doesn't offer them); Alt+Tab and the `windowswitcher`
/ `keybinds` IPC calls show a "Not available" notification; the launcher
starts a new window instead of focusing an open one; the Keybinds and
Windows & gaps pages and Autostart's i3 `exec` lines are off. The contract and how
to add a backend: [`services/wm/README.md`](services/wm/README.md).

## Install

Use `--fresh` for first-time setup. Without it, the installer only offers to
update a verified copy from the checkout you run it from. If you already
manage Revenant with Git or Stow at its installed location, keep using that
workflow instead.

### Fresh install

On Linux, install Bash, Python 3 and Git first. Python is needed even for
the preview: without it the installer stops before any package actions.
Run as your ordinary user, not root. The optional package stage supports
Debian/Ubuntu, Arch and Fedora families and needs network access and `sudo`
for system changes.

```sh
git clone @REPO_URL@ ~/Projects/revenant
cd ~/Projects/revenant
./install.sh --fresh --dry-run
./install.sh --fresh
```

The clone creates `~/Projects/revenant`; you can move it aside if you haven't
installed from it. After installation, keep the checkout at the same path
for future managed updates. The preview does not write or prompt. The last
command offers to copy the shell to `~/.config/quickshell/revenant` and set
up packages, i3 and login defaults. Add `--no-packages` to **both** installer
commands if you manage [dependencies](#packages) yourself: it skips package
transactions, optional downloads/builds and all installer `sudo` calls.
Provide Quickshell 0.3+ and the dependencies for the features you want
yourself. Kitty is included in the fresh-install package bundle on every
supported distro. Installing it does not switch an existing working i3
terminal shortcut. See [terminal checks and first-login recovery](docs/installer.md#terminal-and-first-login-readiness).
The GTK3 dark base
also has a [separate approval and prerequisites](docs/installer.md#gtk3-palette-switching).
The optional [Clipmenu 7 and xwallpaper builds](docs/installer.md#optional-clipmenu-and-xwallpaper-builds)
each preview their build prerequisites and require separate approval, even
with `--yes`. The builds run as your user; only verified staged files are
copied into `/usr/local` with administrator privileges.

On Debian 13 (`trixie`), fresh package setup can offer to add the official
Backports source if needed for Quickshell 0.3+. The preview shows the permanent
APT source before any change. Adding it requires typing exact uppercase `YES`
in a terminal, even with `--yes`. See [Debian 13 Backports](docs/installer.md#debian-13-backports)
for source reuse and removal. If the index refresh succeeds but the targeted
Quickshell install fails, the normal bundle can still run with its own
approval, without Quickshell or a Backports target suite in that request. A
failed index refresh blocks later package installs in that run.

Review the [installer guide](docs/installer.md) for approvals, backup paths
and recovery. Read the summary before logging in: config validation and
dependency detection aren't a login test. The installer doesn't restart i3
or Quickshell, explicitly start services, or apply a theme. Xorg is needed for either login route; `startx` is
needed only for login from a TTY, not with a configured graphical login
manager. Resolve any missing prerequisites before logging into i3. With the
starter config, Super+S opens Settings, Super+D
opens the launcher and Super+/ lists shortcuts. Apply your theme from
**Settings → Themes & wallpapers → Colours**.

### Existing i3 setup

For a first install alongside your existing i3 config, use the fresh workflow
above, usually with `--no-packages`. A safe, simple i3 config can get a marked
append with separate consent. If you already use includes, a legacy i3 path,
Stow links, or custom integration, follow the [manual integration
steps](docs/installer.md#manual-integration). The installer doesn't remove
other bars, notification daemons or keybindings for you. Don't use
`--i3-starter` to add a few bindings: it explicitly offers to replace the
entire i3 directory if it has files.

If **Open an app** is disabled in an older starter, [add only the missing
Custom Apps module](docs/installer.md#add-custom-apps-to-an-existing-starter)
and keep your bindings. Do not rerun starter setup for this migration.

### Update or uninstall

From the **same source checkout** used to install the copy, after putting the
version you want in that checkout:

```sh
./install.sh --dry-run
./install.sh
```

No implicit `git pull`, packages, i3 edits, theme hooks or session restart.
For an actual copy change, close only the Quickshell instance using the target
copy, then preview again. Unchanged, in-place and Stow installs aren't
rewritten. See [updates and rollback](docs/installer.md#updates-and-rollback)
and [safe uninstall](docs/installer.md#uninstall).

### Packages

What the shell needs, for installing by hand. The fresh installer can offer
these and more (sound, fonts, icons, qt5ct/qt6ct, xsettingsd), subject to
package availability and separate approvals for optional steps.

- **Quickshell ≥ 0.3** (with X11 support), Python 3
- **i3 ≥ 4.20**: the default and recommended window manager, but optional.
  Without i3 the shell uses its `none` backend (`wm.backend`): monitors from
  `xrandr`, log out through `loginctl` (systemd-logind), screenshot window
  snapping through EWMH (python3-xlib); the Workspaces and Running apps
  widgets, Alt+Tab, the launcher's focus-existing-window, the Keybinds editor,
  Windows & gaps, the keybind cheat sheet and i3 autostart lines are
  unavailable (see the window-manager paragraph near the top, or *Window
  managers* in `AGENTS.md`). Package `i3`
  (Debian, Fedora) / `i3-wm` (Arch); the tables below include it
- **NetworkManager** (Wi-Fi, connections) and **PipeWire** (volume, OSD,
  visualiser), **BlueZ** for Bluetooth
- **clipmenu 7** (`clipmenud`) for text history: not in the normal bundle
  (Arch's package is 6.x); see the [optional build](docs/installer.md#optional-clipmenu-and-xwallpaper-builds)
- `xclip`, `xdotool`, `maim`, ImageMagick, `xwallpaper`, `jq`,
  `xset` / `xrandr`, `notify-send`, `xdg-open`
- Python modules: python-xlib, PyGObject (`gi`)
- a **Nerd Font** (bar icons) and **Noto Color Emoji**; an icon theme for
  tray icons

| | Packages |
|---|---|
| Debian / Ubuntu | `quickshell` (Debian 13: [`quickshell/trixie-backports` if needed](docs/installer.md#debian-13-backports)), `i3 xclip xdotool maim imagemagick xwallpaper jq x11-xserver-utils libnotify-bin xdg-utils network-manager pipewire-pulse python3-xlib python3-gi fonts-noto-color-emoji qml6-module-qt-labs-folderlistmodel qml6-module-qtquick-effects` |
| Arch | `quickshell i3-wm xclip xdotool maim imagemagick xwallpaper jq xorg-xset xorg-xrandr libnotify xdg-utils networkmanager pipewire-pulse python-xlib python-gobject noto-fonts-emoji` |
| Fedora | `quickshell` (if your Fedora package is below 0.3, see [repository options](docs/installer.md#packages-and-system-changes)), `i3 xclip xdotool maim ImageMagick jq xset xrandr libnotify xdg-utils NetworkManager pipewire-pulseaudio python3-xlib python3-gobject google-noto-color-emoji-fonts`; `xwallpaper` is an [optional source build](docs/installer.md#optional-clipmenu-and-xwallpaper-builds), not part of the runtime bundle |

For Touchpad, see the [X11 driver and manual package requirements](docs/touchpad.md#requirements-and-device-status).

Optional; each feature hides or says what's missing without them:
`cava` (audio visualiser), `brightnessctl`, `power-profiles-daemon`,
`headsetcontrol`, `dex` (`dex-autostart` package on Fedora, for XDG autostart), `flatpak` / `snap` (update counts),
a polkit agent such as polkit-gnome or lxpolkit (when the shell isn't the
agent), and `kitty` (see [Kitty theme setup](plugins/README.md#use-kitty-theme)).

## Files

| Where | What |
|---|---|
| `~/.config/quickshell/revenant/` | the shell; it never writes here |
| `~/.config/revenant/` | your settings: `settings.json`, `session.env`, `touchpad.json` (saved touchpad overrides), themes made in the builder (`themes/`), theme hooks (`hooks/theme.d/`), your widgets (`widgets/`), the generated `i3-colors.config` and a copy of `AGENTS.md` (your notes for agents: `AGENTS.local.md`; a `CLAUDE.md` importing both is created once for Claude Code) |
| `~/.local/state/revenant/` | the active theme, wallpaper, notepad, saved monitor layout |
| `$XDG_RUNTIME_DIR/revenant-*` | screenshots in progress, copied-image history (in RAM, gone at logout) |

`XDG_CONFIG_HOME` and `XDG_STATE_HOME` are honoured.

Settings changes can appear live before they reach `settings.json`. If a
save fails, Revenant logs `Settings: save failed` and does not count the
change as saved; a visible change alone does not mean it will survive a restart.

## What it writes outside its own directory

| Settings page | Writes | How |
|---|---|---|
| Themes & wallpapers | What your enabled hooks write | `scripts/theming/apply-theme-externals.sh` (see *Theming*) |
| Shell → Plugins → KDE Theme | Managed `.colors` files under `integrations/kde/color-schemes/`; KDE settings in `kdeglobals` via `plasma-apply-colorscheme` | [One-switch KDE setup](plugins/README.md#use-kde-theme) |
| Shell → Plugins → Qt Theme | `integrations/qt/palette.conf` in the Revenant settings directory; modification times of compatible Qtct directories, not their config files | [Opt-in and manual Fusion setup](plugins/README.md#use-qt-theme) |
| Shell → Plugins → GTK Theme | Inactive GTK3 slot and libadwaita palette under `integrations/gtk/`; live `Net/ThemeName` via the reviewed `xsettingsd` | [explicit opt-in and manual bridges](plugins/gtktheme/README.md) |
| Shell → Plugins → Kitty theme | `integrations/kitty/revenant.conf` in the Revenant settings directory; no Kitty config edits | [Off by default; one switch and a native Kitty include](plugins/README.md#use-kitty-theme) |
| Shell → Plugins → i3 Settings | `integrations/i3/revenant.config` and `integrations/i3/colors.config` in the Revenant settings directory | [approval for future theme changes](docs/installer.md#approve-theme-changes); requires an existing loaded hub |
| Keybinds | i3 `modules/keys/*.config` | `scripts/i3/i3-key-editor.py` |
| Windows & gaps | i3 `modules/window-options.config` | `scripts/i3/i3-window-options.py` |
| Monitors | xrandr now; `monitors.json` in the state dir for later sessions | `scripts/system/monitor-layout.py` |
| Default apps | your XDG MIME associations | `scripts/system/default-apps.py` |
| [Touchpad](docs/touchpad.md) | applies libinput properties in X11 and saves confirmed overrides to `touchpad.json` | `scripts/system/touchpad.py` |
| Network → Saved networks & VPNs | NetworkManager profiles (connect, auto-connect, delete; may ask via polkit) | `scripts/system/network.py` (nmcli) |
| Autostart | `~/.config/autostart/*.desktop` (the [starter](i3/starter/config) runs these via `dex` or `dex-autostart`, in that order; Settings uses the same preference for on-demand runs); `exec` lines in the i3 config (checked with `i3 -C`, no reload); `systemctl --user` enable/disable/start/stop | `scripts/system/autostart.py` |
| Services | user units in `~/.config/systemd/user/` or system units in `/etc/systemd/system/`; user config respects `$XDG_CONFIG_HOME` | [`scripts/system/services.py`](scripts/system/services.py) |
| Keyboard, Screen & power ▸ Display idle, Autostart ▸ At login | live X11 keyboard/display settings and login volume; preferences in `session.env` | `scripts/system/session.py` (`xset` for keyboard and display; login volume once per session) |
| [Screen & power](docs/screen-power.md) ▸ Machine power profile / System sleep | daemon-owned machine profile; temporary sleep overrides, with sleep choices in `settings.json` | `powerprofilesctl` for profiles; logind for sleep overrides in an active local X11 session |

Settings → Password prompts makes the shell the session's polkit agent
(`services/Polkit.qml` + `panels/PolkitPanel.qml`). `scripts/system/polkit-agent.sh`
stops the system's own agent first (polkit-gnome, lxpolkit, …) and starts it
again when you switch back.

The i3 editors share `scripts/i3/i3_config.py`: they find their module among
the files the running i3 includes, take a lock, check the staged result with
`i3 -C`, write atomically, and put the original back if `i3-msg reload`
fails.

### Services: choose the scope before creating a unit

In **Settings → System → Services**, use user scope for a program on
your `PATH`. **Create** enables the new unit; **Start it now** also starts
it immediately. System scope requires administrator authentication and only
accepts executables from `/usr/bin`, `/usr/sbin`, `/bin` or `/sbin`. The
resolved executable must be in one of those directories, and it and its
parent directories must be root-owned and not writable by group or others.
A native executable alias keeps its invocation name; the preview shows the
selected command and the resolved executable if they differ. System scope
rejects aliases to scripts because the script would see the resolved name.
A program that works in your terminal may therefore be unavailable in system
scope. Use user scope if it only needs to run as you.

If a system unit or alias already uses the name, manage the existing unit
instead; **Create** won't replace it. If the error says the unit was created
but reload, enable or start failed, check the list before retrying. You can
remove units created here from the Services page.

### Autostart: turn an existing entry back on

In **Settings → System → Autostart**, turn on the app's existing disabled
entry rather than using **+ Add app**. This preserves its custom command and
options. The [autostart helper](scripts/system/autostart.py) won't overwrite
an existing personal `.desktop` entry or a symlink in
`~/.config/autostart/` (under `$XDG_CONFIG_HOME` if set). If the entry is a
link, change it at its source, such as your dotfiles repository.

### Monitors: check the rollback result

In **Settings → Devices → Monitors**, press **Apply**, then **Yes, keep it**
if the layout looks right. This keeps it for this session; **Use this layout
at every login** saves it for later sessions. **No, go back** or letting the
15-second countdown expire asks the [monitor helper](scripts/system/monitor-layout.py)
to restore the previous layout on connected outputs. A detached watchdog
attempts rollback even if you close Settings during the countdown. If none of the
previously active outputs is still connected with its previous mode and refresh
rate available, it tries to keep or enable a usable connected monitor and
reports the fallback, not a restore.

If Apply cannot verify the new layout, choose **Revert now**.
If rollback fails, reconnect a monitor if needed and choose **Retry rollback**.
If the page says no layout is waiting for confirmation, it is showing the
current layout, not confirming that the old one was restored.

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

## Keybinds

Panels are toggled over IPC: `qs -c revenant ipc call shell <name>` (`$rev <name>`
from `i3/revenant.config`; the defaults are in `i3/revenant-keys.config`, and
Settings → Keybinds edits your own).

| Key | IPC |
|---|---|
| Mod+D | `launcher` |
| Mod+S | `settings` |
| Mod+Shift+T | `themes` (Settings → Themes & wallpapers) |
| Mod+Ctrl+W | `wallpaper` (Settings → Themes & wallpapers → Wallpapers) |
| Mod+Shift+W | `weather` (dropdown on the focused screen) |
| Mod+V | `clipboard` (Text section) |
| Mod+Shift+V | `clipimages` (Images section) |
| Mod+E | `emoji` (Emoji section) |
| Mod+/ | `keybinds` |
| Ctrl+Shift+Escape | `processes` (Task Manager) |
| Alt+Tab | `windowswitcher` |
| Ctrl+Mod+BackSpace | `powermenu` |
| Print / Shift+Print / Mod+Print / Mod+Shift+Print | `scripts/screenshot/screenshot-capture.sh region / window / screen / menu` |

`notepad` and `screenshot` (a region capture) are also available over IPC.

Control Center (`panels/ControlCenter.qml`, one per bar): Wi-Fi, Bluetooth,
Do Not Disturb and Mute tiles (the Wi-Fi and Bluetooth tiles' › open their
section), volume, media, and Network · Bluetooth · Notifications · Updates
sections. The `controlCenter` bar widget shows the indicators its options
pick and opens it (`openOn`: last section or a fixed one); right-click
toggles Do Not Disturb. It replaced the separate Wi-Fi, Bluetooth and Updates
widgets; the section bodies are `components/NetworkSection`,
`BluetoothSection`, `UpdatesSection` and `NotificationsSection`. The
`notifications` widget keeps a notifications-only dropdown (same list, plus
Do Not Disturb and Clear all).

Clipboard: one panel (`panels/ClipboardPanel.qml`) with Text, Images and
Emoji sections under one search field. Each bind opens its own section,
switches to it if the panel is up on another, or closes it if it is already
showing; Tab / Shift+Tab and Ctrl+1–3 switch inside. clipmenu 7 keeps text
only, so `scripts/clipboard/clip-image-watch.py` (started by `services/ClipImages.qml`)
keeps the images; a re-copied image moves to the front instead of being
stored twice. Text entries that aren't valid UTF-8 are hidden: those are
images clipmenud stored as text (xclip answers its text request with the
image bytes).

Screenshots: Print freezes every monitor as a BMP in `$XDG_RUNTIME_DIR` and
opens `panels/ScreenshotSelector.qml`, one window spanning all outputs
(`fullscreen enable global`, rule in `i3/revenant.config`). Click a
window or monitor, or drag an area; drag the handles to adjust; draw with
pen / arrow / rectangle / highlighter (V P A R M, colours 1–5, Ctrl+Z). Enter or
Ctrl+C copies, Ctrl+S saves (folder, date-time name format and an optional
name prompt in Settings → Screenshots), Shift+Enter does both,
Ctrl+O saves and opens; Esc cancels, right-click reselects. Only the
selection is exported (`grabToImage`), and the PNG encode runs afterwards in
`screenshot-deliver.sh`, detached.
The theme picker and builder opens from Settings → Themes & wallpapers → Colours.

## The bar

Widgets are configured from **Settings → Bar → Widgets**: drag to reorder
within and between left/center/right, and open a widget's **Options** to edit
that instance. See the [widget options guide](docs/widget-options.md) for
previews, appearance and resets.
**Bar → Appearance** picks the widget style (`polybar` | `pills` | `segments`
| `flat`, applied in `components/bar/BarSection.qml` with the rules in
`lib/BarStyle.js`). With the layout mode set to separate, each monitor
gets its own profile (`bar.monitorProfiles`); layouts can be saved as presets.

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

### Your own widgets

Widgets that aren't part of the shell live in `~/.config/revenant/widgets/<id>/`:
a `widget.json` (name, icon, description, option rows in the catalog's schema)
and a `Widget.qml` that imports the shell as `qs.services`, `qs.components.bar`,
`qs.lib` — the same live objects, so it themes like a built-in. They join the
catalog as type `user:<id>` (`scripts/system/user-widgets.py` lists them;
`services/WidgetCatalog.qml` merges them), show up in Settings → Bar → Widgets
marked "yours", and reload on save; a `user:*` entry on the bar that the catalog hasn't seen yet makes it look again. See the [manifest and preview guide](docs/widget-options.md#declaring-options-for-your-own-widget)
and the [widget check](#develop). The [hello example](examples/widgets/hello/)
is a template.

## Settings window

Settings stays open when focus moves to another app or Revenant panel. Close
it with Escape (after dismissing a search or detail), your normal i3 close
binding, or the Settings toggle. No additional i3 rules are needed with the
shipped config.

`panels/SettingsWindow.qml`, with the sidebar defined as data in
`services/SettingsTabs.qml`. Core pages live in `panels/settings/pages/`; the
i3 Settings editors live in [`plugins/i3settings/`](plugins/i3settings/).
The sidebar groups the pages: Appearance, Bar, Shell (launcher, notifications,
OSD, screenshots, weather, Plugins), Network, Devices (Bluetooth, monitors, keyboard),
Window manager (Keybinds and Windows & gaps, when i3 Settings is available),
System (screen & power, systemd, autostart, default apps, updates, admin prompts),
then About.
Every page is a `SettingsUi.SettingsPage`, which gives it the keyboard row
cursor (`check-architecture.sh` enforces this). Bar → Widgets is
[`BarWidgetsPage.qml`](panels/settings/pages/BarWidgetsPage.qml), which drives
`KeyNavCursor` itself and opens
[`WidgetEditor.qml`](components/widgeteditor/WidgetEditor.qml) for instance options.

When i3 Settings is available, **Default apps → Keyboard shortcuts for these apps** opens the
**Default Apps** section of Keybinds and clears the current Settings filter.
This link does not change a binding or a MIME association.

## Theming

Themes are JSON files in [`themes/`](themes/); build your own in the theme
picker (**+ New theme**), which saves to `~/.config/revenant/themes/` (a
name that matches a shipped theme gets a suffix, so shipped files are never
overwritten). The active slug is in the state dir's `current`;
`services/Colors.qml` watches it and recolours the shell live.

On every apply, `scripts/theming/apply-theme-externals.sh <slug>` loads the
palette and runs enabled executables in `~/.config/revenant/hooks/theme.d/`
through `scripts/theming/theme-hooks.py`. Hooks receive
`NAME BG FG COMMENT SELECTION RED GREEN YELLOW BLUE MAUVE CYAN` (hex, no
`#`) and `THEME_*` variables for all 14 palette keys. `NN-` in front sets the
order.

Manage those scripts in [Settings → Shell → Plugins → Personal](plugins/README.md#use-personal-theme-scripts).
The switch only changes `theme.hooksDisabled`; **Re-apply current theme**
runs enabled personal scripts, not bundled integrations. Other switchers
(such as Awesome’s) use the same hooks through `apply-theme.sh`. See
[the hook-writing guide](AGENTS.md) for the script interface.

For i3 window colours, use [Settings → Shell → Plugins → i3 Settings](plugins/README.md#use-i3-settings).
The built-in `i3` theme hook was removed. The plugin can publish palettes
and reload i3 when needed on **Apply**, after approval and only with an
[existing loaded include hub](docs/installer.md#opt-in-i3-include-hub).
It does not add or migrate includes.

For Kitty colours, use [Settings → Shell → Plugins → Kitty theme](plugins/README.md#use-kitty-theme).
The bundled Kitty and Rofi hooks were retired; this does not remove custom
hooks or old app configs. See [what changes on update](docs/installer.md#retired-kitty-and-rofi-hooks).

The bundled `40-gtk` hook was retired.
Your custom scripts keep their IDs and order: an unnumbered `gtk.sh` keeps
slot `40`, while a numbered hook uses its prefix. See
[what changes on update](docs/installer.md#retired-gtk-hook).

For GTK colours on theme changes, use the opt-in
[GTK Theme plugin](plugins/gtktheme/README.md). If a custom `gtk` hook is enabled,
turn it off in **Settings → Shell → Plugins → Personal** before review. If
there is no such hook, skip that step. The plugin uses a reviewed live
GTK3 provider and a manual import for compatible libadwaita apps, not
generic GTK4 styling.

For Qtct colours, use the opt-in [Qt Theme plugin](plugins/README.md#use-qt-theme).
Turn it on and apply a theme to publish the palette, then select Fusion
and the managed palette yourself in Qtct. The [bundled `50-qt` hook was retired](docs/installer.md#retired-qt-hook);
custom hooks and old palettes stay in place.

For KDE colours, turn on [Settings → Shell → Plugins → KDE Theme](plugins/README.md#use-kde-theme),
wait for the setting to save, then apply a theme. The plugin is off by default;
it verifies scheme selection, not app repaint. The [bundled `60-kde` hook was retired](docs/installer.md#retired-kde-hook).

After 30 seconds, the [hook runner](scripts/theming/theme-hooks.py) kills
the timed-out hook's process group (including children still in that group),
logs the timeout and moves on to the next hook. It does not undo writes the
hook already made.

Picking colours leaves the wallpaper alone; to keep a theme and wallpapers
together, save them as a preset (below). Older per-theme wallpapers
(`theme.wallpapers`) are turned into presets once, named after their theme.
Wallpapers are set by
`scripts/theming/wallpaper.sh --set` (xwallpaper; `--restore` at login).
With more than one monitor, **Settings → Themes & wallpapers → Wallpapers → Set it on** picks one
monitor or all of them; a monitor with no picture of its own (or one plugged in
later) shows the all-monitors one. With a monitor picked, its **Folder** can
be its own (`general.wallpaperDirs` in `settings.json`; "Use the shared folder"
drops it). From a script: `wallpaper.sh --set PATH`
(every monitor) or `--set DisplayPort-0=PATH` (one), `--state` prints the
choice. A theme binding remembers the whole set.

**Looks** (theme presets; Settings → Themes & wallpapers → Looks) save the colour theme
and the wallpaper on each monitor under a name (`theme.presets` in
`settings.json`); one click, the **Quick theme** bar widget or
`qs -c revenant ipc call shell themePreset <name>` brings the whole look back.
A preset can also bring a **bar layout**: pick one of your saved bar presets
(Settings → Bar → Widgets) under it, and with a bar per monitor, which monitor
gets it (or every one).
The Quick theme widget's dropdown lists presets, a colour-theme dropdown and
the wallpapers in the shared folder (a click puts one on every monitor); each
part can be hidden, and its width, height and pictures per row set, in its options.

## Weather

Forecasts come from [Open-Meteo](https://open-meteo.com/), which needs no API
key. Set the city (and optionally a country name or 2-letter code) in
**Settings → Weather**.

## Develop

```sh
./scripts/dev/check.sh                  # gate for this checkout — run before committing
./scripts/dev/run-qs-tests.sh navcursor  # one or more QML tests by name
./scripts/dev/screenshots.sh nord         # retake docs/screenshots in a throwaway nested desktop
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

[`check.sh`](scripts/dev/check.sh) lints the shell's `.qml` files except
`tests/` and `examples/`; warnings fail the gate. It then checks architecture
rules, Bash syntax and Python compilation, runs both Python unittest suites
([installer](tests/install/) and [system helpers](tests/system/)), runs the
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
| `tests/plugins.qml` | bundled i3 Settings: capability gate, stable targets and fallback, toggle persistence across restart, and no changes to fixture i3 config |
| `tests/userwidgets.qml` | user widgets: catalog merge, option keys kept before the scan, broken folders reported, reload on save |
| `check-widget.sh examples/widgets/*` | the example user widgets load in a sandbox (and so the `qs.*` imports work) |

[`run-qs-tests.sh`](scripts/dev/run-qs-tests.sh) stages each test as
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

[`check-widget.sh`](scripts/dev/check-widget.sh) uses the same runtime tools
and temporary setup. It validates the selected manifest and, with `qs`,
loads the widget offscreen using fallback values. `shows "…"`, when present,
is a snapshot after the settle delay (`CHECK_SETTLE`, default 2 s), not proof
that a poll succeeded. It does not test real bar layout or click the widget.
Test only QML you trust: it can still execute commands, and cleanup does not
undo arbitrary widget side effects.

Built-in widget components and extra imports in user widget folders may
need a restart; user `Widget.qml` and `widget.json` changes are watched.
See [how to stop and restart only the targeted instance](docs/installer.md#stop-or-restart-one-instance).

## Layout

```
shell.qml            entry point: bars, panels, IPC
services/            singletons: state and system access (Settings, Wm, Theme, …)
  wm/                window-manager backends (i3, none)
lib/                 non-visual helpers (JsonScript, PolledProcess, QueuedProcess) and JS libraries
components/          shared building blocks (text, buttons, cards, popups, …)
  bar/  controlcenter/  clipboard/  settings/  screenshot/   pieces used by one area
panels/              windows and dropdowns (TopBar, ControlCenter, ClipboardPanel, …)
  settings/pages/    core Settings pages
plugins/             bundled Settings contributions (i3settings/)
widgets/             bar widgets; file = catalog type (services/WidgetCatalog.qml)
scripts/             clipboard/  screenshot/  theming/  i3/  system/  install/  dev/
i3/                  revenant.config (rules) and revenant-keys.config (default binds)
themes/  assets/  tests/
```

A `Process` that may be asked to run again while it is still running must be
a `lib/QueuedProcess` (a plain one silently drops the request).

Text sizes come from `services/Ui.qml` (`textCaption` … `textHeading`, or
`Ui.px(n)`), scaled by Settings → Fonts → **Panel text size**; the bar's text
follows the bar text size instead. `check-architecture.sh` rejects literal
`pixelSize` values (anything but `Ui.px(…)`, nested parentheses included).
Settings controls, fonts and spacing: [docs/settings-ui.md](docs/settings-ui.md).

## Helper scripts

| Script | Used by | Notes |
|---|---|---|
| `theming/apply-theme-externals.sh` | Theme | loads the palette, runs the hooks |
| `theming/theme-hooks.py`, `hooks/*`, `hook-lib.sh` | the above, Settings → Shell → Plugins → Personal | the hook runner (`run`, `list`) for custom hooks |
| `theming/apply-theme.sh` | other switchers | the hooks for a bare palette; does not run bundled theme plugins |
| [`theming/kde-integration.py`](scripts/theming/kde-integration.py) | KDE Theme plugin | publishes the inactive managed scheme and verifies selection after calling the Plasma tool |
| [`theming/qt-integration.py`](scripts/theming/qt-integration.py) | Qt Theme plugin | publishes committed palettes and requests refresh by changing compatible Qtct directory timestamps |
| `theming/kitty-integration.py` | Kitty theme plugin | checks the managed path when enabling and publishes the managed Kitty include |
| `theming/kitty-theme.sh` | legacy callers | retired entry point; prints setup guidance and exits with status `1` without writing |
| `theming/wallpaper.sh`, `apply-wallpaper.sh` | Wallpapers / Theme, login | xwallpaper `--daemon` (follows monitor changes) |
| `screenshot/screenshot-capture.sh` | Print binds, IPC `screenshot` | maim (BMP) + window rects → IPC `screenshotSelect`; rects from the i3 tree, or from `ewmh-windows.py` when `i3-msg -t get_version` fails |
| `screenshot/ewmh-windows.py` | `screenshot-capture.sh` (no i3) | needs python3-xlib; prints the focused window rect, then all shown window rects, topmost first; both empty when the WM keeps no EWMH client list |
| `screenshot/screenshot-deliver.sh` | screenshot selector | PNG encode, xclip, save, notification |
| `clipboard/clip-*.sh` | clipboard panel, Text | clipmenu 7 via a stub `CM_LAUNCHER` |
| `clipboard/clip-entries.py` | clipboard panel, Text | the entries as JSON, each with its full text from clipmenu's store |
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
| [`install/shell-copy.py`](scripts/install/shell-copy.py) | `install.sh` | plans and publishes managed copies and guided i3/login edits |
| `dev/check.sh`, `check-architecture.sh`, `run-qs-tests.sh`, `check-widget.sh` | you, before committing | see *Develop* |

## License

MIT — see [LICENSE](LICENSE). Parts were ported from Dux Modular Shell
(formerly DankMaterialShell, MIT); see [NOTICE](NOTICE).