# Configuration

[Wiki home](Home.md) · [Revenant](../../README.md)

Find your settings, see what they write and make Revenant your own.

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
| Shell → Plugins → KDE Theme | Managed `.colors` files under `integrations/kde/color-schemes/` and KDE settings through `plasma-apply-colorscheme` | [KDE setup](../../plugins/README.md#use-kde-theme) |
| Shell → Plugins → Qt Theme | `integrations/qt/palette.conf` in the Revenant settings directory | [Qt setup](../../plugins/README.md#use-qt-theme) |
| Shell → Plugins → GTK Theme | GTK3 theme and libadwaita palette under `integrations/gtk/`, plus `Net/ThemeName` in the active `xsettingsd` config when live reload is set up | [GTK setup](../../plugins/gtktheme/README.md) |
| Shell → Plugins → Kitty Theme | `integrations/kitty/revenant.conf` in the Revenant settings directory | [Kitty setup](../../plugins/README.md#use-kitty-theme) |
| Shell → Plugins → i3 Theme | `integrations/i3/colors.config` in the Revenant settings directory | [i3 setup](../../plugins/README.md#use-i3-theme) |
| Keybinds | i3 `modules/keys/*.config` | `scripts/i3/i3-key-editor.py` |
| Windows & gaps | i3 `modules/window-options.config` | `scripts/i3/i3-window-options.py` |
| Monitors | xrandr now; `monitors.json` in the state dir for later sessions | `scripts/system/monitor-layout.py` |
| Default apps | your XDG MIME associations | `scripts/system/default-apps.py` |
| [Touchpad](../touchpad.md) | applies libinput properties in X11 and saves confirmed overrides to `touchpad.json` | `scripts/system/touchpad.py` |
| Network → Saved networks & VPNs | NetworkManager profiles (connect, auto-connect, delete; may ask via polkit) | `scripts/system/network.py` (nmcli) |
| Autostart | `~/.config/autostart/*.desktop` (the [starter](../../i3/starter/config) runs these via `dex` or `dex-autostart`, in that order; Settings uses the same preference for on-demand runs); `exec` lines in the i3 config (checked with `i3 -C`, no reload); `systemctl --user` enable/disable/start/stop | `scripts/system/autostart.py` |
| Services | user units in `~/.config/systemd/user/` or system units in `/etc/systemd/system/`; user config respects `$XDG_CONFIG_HOME` | [`scripts/system/services.py`](../../scripts/system/services.py) |
| Keyboard, Screen & power ▸ Display idle, Autostart ▸ At login | live X11 keyboard/display settings and login volume; preferences in `session.env` | `scripts/system/session.py` (`xset` for keyboard and display; login volume once per session) |
| [Screen & power](../screen-power.md) ▸ Machine power profile / System sleep | daemon-owned machine profile; temporary sleep overrides, with sleep choices in `settings.json` | `powerprofilesctl` for profiles; logind for sleep overrides in an active local X11 session |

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
options. The [autostart helper](../../scripts/system/autostart.py) won't overwrite
an existing personal `.desktop` entry or a symlink in
`~/.config/autostart/` (under `$XDG_CONFIG_HOME` if set). If the entry is a
link, change it at its source, such as your dotfiles repository.

### Monitors: check the rollback result

In **Settings → Devices → Monitors**, press **Apply**, then **Yes, keep it**
if the layout looks right. This keeps it for this session; **Use this layout
at every login** saves it for later sessions. **No, go back** or letting the
15-second countdown expire asks the [monitor helper](../../scripts/system/monitor-layout.py)
to restore the previous layout on connected outputs. A detached watchdog
attempts rollback even if you close Settings during the countdown. If none of the
previously active outputs is still connected with its previous mode and refresh
rate available, it tries to keep or enable a usable connected monitor and
reports the fallback, not a restore.

If Apply cannot verify the new layout, choose **Revert now**.
If rollback fails, reconnect a monitor if needed and choose **Retry rollback**.
If the page says no layout is waiting for confirmation, it is showing the
current layout, not confirming that the old one was restored.

## Your own widgets

Widgets that aren't part of the shell live in `~/.config/revenant/widgets/<id>/`:
a `widget.json` (name, icon, description, option rows in the catalog's schema)
and a `Widget.qml` that imports the shell as `qs.services`, `qs.components.bar`,
`qs.lib` — the same live objects, so it themes like a built-in. They join the
catalog as type `user:<id>` (`scripts/system/user-widgets.py` lists them;
`services/WidgetCatalog.qml` merges them), show up in Settings → Bar → Widgets
marked "yours", and reload on save; a `user:*` entry on the bar that the catalog hasn't seen yet makes it look again. See the [manifest and preview guide](../widget-options.md#declaring-options-for-your-own-widget)
and the [widget check](Development.md#develop). The [hello example](../../examples/widgets/hello/)
is a template.

## Theming

Themes are JSON files in [`themes/`](../../themes/); build your own in the theme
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

Manage those scripts in [Settings → Shell → Plugins → Personal](../../plugins/README.md#use-personal-theme-scripts).
The switch only changes `theme.hooksDisabled`; **Re-apply current theme**
runs the enabled personal scripts. Other switchers
(such as Awesome’s) use the same hooks through `apply-theme.sh`. See
[the hook-writing guide](../../AGENTS.md) for the script interface.

Use [Settings → Shell → Plugins](../../plugins/README.md) to opt in to the
built-in Kitty, Qt, GTK, KDE, i3 and BSPWM theme templates. They run on Apply and
have a separate **Apply current theme to templates** button. Follow each
app’s setup guide to connect it to the generated palette.

After 30 seconds, the [hook runner](../../scripts/theming/theme-hooks.py) kills
the timed-out hook's process group (including children still in that group),
logs the timeout and moves on to the next hook. It does not undo writes the
hook already made.

Picking colours leaves the wallpaper alone; to keep a theme and wallpapers
together, save them as a preset (below). Older per-theme wallpapers
(`theme.wallpapers`) are turned into presets once, named after their theme.
Wallpapers are set by
`scripts/theming/wallpaper.sh --set` (feh; `--restore` at login).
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
The **Quick theme** widget previews your current desktop and has tabs for
Looks, Colours and Wallpapers. Its wallpaper gallery shows the shared folder
and sets the selected image on every monitor. Each tab links to its Settings
page. The widget options control which tabs appear, the dropdown size and
the number of wallpapers per row.

## More guides

- [Personal configuration, widgets and hooks](../../AGENTS.md)
- [Widget options](../widget-options.md)
- [Bundled plugins and app themes](../../plugins/README.md)
