# Revenant

If `AGENTS.local.md` exists in the personal Revenant settings directory,
read it too. It holds the person's own notes on their setup: what they changed and
how they like it. Revenant never writes or replaces it, so put lasting notes
about this machine there.

Revenant is a desktop shell for **X11**, made for **i3** (the default
window manager; others run with fewer features, see *Window managers*), written in QML on
[Quickshell](https://quickshell.org) 0.3+ (Qt 6). It provides the bar, app
launcher, notifications, Control Center, clipboard history, Alt+Tab, power
menu, screenshots, the Settings window and the theme switcher. When someone
asks for something like "a bar widget for my VPN", "recolour Discord when I
switch theme", "open the clipboard with Super+V" or "move the clock to the
right", you do it by editing the files below. Most requests need **no change
to the shell's code**.

## Two places

| | Where | What |
|---|---|---|
| **The person's config** | `${XDG_CONFIG_HOME:-$HOME/.config}/<shell name>/` | `settings.json`, their themes, theme hooks, **their own widgets**, this file's copy. Work here first. |
| **The shell** | `${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/revenant/` for a standard install | The shareable code. Edit it only to change Revenant itself, for everyone. It never writes into its own folder. |

The shell name comes from the directory holding `shell.qml`, normally `revenant`.
The `~/.config/revenant/` examples below use the default config root and shell name.
At startup the shell updates `AGENTS.md` in the person's config when its contents differ,
with a "written by the shell" first line. Edits to that copy are
overwritten: change the shell's `AGENTS.md` instead. All relative links in
this guide start from the shell folder, even when you read the copy.

## What you can and can't do

You can:
- add bar widgets (your own QML, or a shell command in the Custom widget)
- rearrange and restyle the bar
- recolour any app on every theme switch (theme hooks) and add themes
- change any setting (`settings.json`)
- open supported panels and available Settings pages from a key or a script (IPC)
- send notifications
- edit i3's keybinds and options through the shell's i3 writers (i3 only;
  hidden on other window managers)

You can't:
- use transparency or rounded *windows*: there is no compositor, so every
  window is opaque and square (rounded shapes *inside* a window are fine)
- use Wayland-only APIs (layer shell, `grabFocus`)
- type into a dropdown: popups are override-redirect and take the mouse
  only. The launcher uses an unmanaged Qt window and takes X11 focus
  explicitly. Other keyboard panels use `FloatingWindow`
- run a second shell: each one owns the bar, the tray and the notification
  server

## What it's written in

QML (declarative UI with JavaScript expressions) on Quickshell. The comment
at the top of each file in the shell's `services/` is the reference for what
it offers. Read the file rather than guessing:

| Service | For |
|---|---|
| `Colors` | the live theme: `background`, `foreground`, `accent`, `red` `orange` `yellow` `green`, `color0`…`color15`, `surfaceContainer*`, `outline*`; `byKey(key, fallback)` turns a palette key (`paletteKeys`) into a colour |
| `Ui` | text sizes (`textCaption`, `textSmall`, `textBody`, `textBodyLarge`, `textSubtitle`, `textTitle`, `textHeading`, or `Ui.px(n)`), radii, field colours |
| `Icons` | glyphs by key (`cpu`, `memory`, `net`, `music`, `help`, `lock`, …): `markup(key, set, colour)`, `prefix(…)`, `esc(text)` for untrusted text |
| `Settings` | every setting, saved to `settings.json` |
| `Actions` | open things: `launcher()`, `clipboard()`, `settings()`, `powermenu()`, `notepad()`, `processes()`, `themePicker()`, … |
| `Theme` | the themes and `apply(slug)` |
| `Paths` | every path the shell uses (`configDir`, `stateDir`, `script(name)`) |
| `Wm` | workspaces, windows, outputs, `backend`, `has(feature)` (the one window-manager seam; `I3` is a deprecated alias) |
| `NotifManager`, `Audio`, `Media`, `SystemStats`, `Weather`, `Wifi`, … | what their names say |

## Changing things safely

- **settings.json applies live**: the shell watches it and reloads.
  - Write valid JSON, and preferably write a new file and rename it into place.
  - A key you delete goes back to its default.
  - Invalid JSON is logged (`Settings: failed to parse JSON`) and the shell keeps its current values. The next change made from Settings then writes the whole file back from memory, so fix a broken file before touching the UI.
  - The shell saves 500 ms after a change made in Settings.
- **Logs**: Find the running instance with `qs list --all`, then follow it with
  `qs log --id <instance-id> --follow`.
- **Restart**: follow [Stop or restart one instance](docs/installer.md#stop-or-restart-one-instance). Restart only the identified instance; do not start a second copy.
- **Escape hatch**: if a setting leaves the shell unusable, move `settings.json` aside (`mv settings.json settings.json.bak`) and restart. The defaults come back, and the file holds what to restore.
- Edit the source of generated files. The shell copies this guide, publishes bundled palettes under `integrations/`, and runs personal theme hooks.

## Seeing it

- **Screenshots**: `maim` takes the whole screen. For a panel, use
  `xdotool search --onlyvisible --name '^revenant$'` to find visible transient panels.
  Use `^revenant-launcher$` for the launcher, `^revenant-settings$` for Settings,
  or `^revenant-shot$` for the screenshot selector.
  Verify the intended window ID before passing it to `maim -i`. For the bar, use `maim -g <geometry>`.
- **Synthetic input** (`xdotool key …`): use `xdotool getwindowfocus getwindowname`
  to check that the active window is the intended Revenant panel. Check again before
  *every* action because focus can move to another app.

## The files

| File | What it decides | Applied |
|---|---|---|
| `settings.json` | shell preferences such as bar layouts and widgets per monitor, style, fonts, launcher and notifications | live |
| `widgets/<id>/` | your own bar widgets: `widget.json` + `Widget.qml` | live (on save) |
| `hooks/theme.d/*` | your personal theme hooks | on theme apply or **Re-apply current theme** in Plugins → Personal |
| `themes/<slug>.json` | themes made in the theme builder, or by you | on theme list refresh |
| `session.env` | key repeat (Devices → Keyboard), display idle and DPMS (System → Screen & power), login volume (System → Autostart → Sound at login) | Settings applies key repeat and display idle immediately. The shell also applies them at startup and sets login volume once per session. |
| `touchpad.json` | explicit X11 libinput overrides by exact device name; back it up with personal settings | Settings switches apply immediately, then save after confirmation; manual file edits take effect at next startup (not watched) |
| `AGENTS.md` | this file | written by the shell |
| `AGENTS.local.md` | the person's notes for agents | never written by the shell |
| `CLAUDE.md` | makes Claude Code read this file and `AGENTS.local.md` (`@AGENTS.md`, `@AGENTS.local.md`) | created once by the shell if missing, then the person's |

State lives in `${XDG_STATE_HOME:-$HOME/.local/state}/<shell name>/` and includes
the active theme (`current`), wallpaper, notepad and monitor layout.
Screenshots in progress, copied images and the private CopyQ text history use
`$XDG_RUNTIME_DIR` with shell-name prefixes. Without a runtime directory, they
use a per-user directory under `/tmp`.

## Driving the shell: IPC

`qs -c revenant ipc show` lists the calls on a normally installed instance.
Use `qs -c revenant ipc call shell <name> [args]`. For a path-based launch,
use `qs ipc --path <absolute-path-to-shell.qml> call shell <name> [args]` with
the same path used to start it. See [manual integration](docs/installer.md#manual-integration).

| Call | Opens / does |
|---|---|
| `launcher`, `windowswitcher`, `powermenu`, `processes`, `keybinds`, `notepad` | toggle the corresponding panel when available |
| `clipboard`, `clipimages`, `emoji` | open the Text, Images or Emoji section of the clipboard panel. Calling the current section again closes it. |
| `themes`, `wallpaper` | open Settings at Themes & wallpapers or its Wallpapers tab |
| `weather` | toggle the forecast from a Weather widget on the focused output, with a primary-bar fallback if the focused layout has no Weather widget |
| `settings` | toggle the Settings window |
| `settingsPage <id>` | open Settings at an available page such as `theme`, `theme_hooks`, `bar_widgets`, `bar_appearance`, `launcher`, `notifications`, `keybinds`, `monitors` or `autostart`. `services/SettingsTabs.qml` lists the page IDs and aliases. `presets`, `colours` and `wallpapers` open the Looks, Colours and Wallpapers tabs. `desktop_appearance` opens Desktop icons & cursor in Fonts & icons. `network_overview`, `wifi`, `network_details` and `connections` open Status, Wi-Fi, Troubleshooting and Saved networks & VPNs in Network, expanding the target section if needed. |
| `themePreset <id or name>` | apply a saved preset (colours, each monitor's wallpaper, and its bar layout if it has one); prints `ok` or `no such preset` |
| `screenshot` | the region/window/screen selector |
| `updatesRefresh` | re-check for updates |
| `reloadWidgets` | read `widgets/` again |

The i3 starter, the optional `i3/revenant-keys.config` and the BSPWM starter
already bind Super+V to clipboard history. Check the active config for the
binding before adding one. With i3 Settings enabled, use **Settings → Window
manager → Keybinds** to edit shortcuts in the active `modules/keys/*.config` files.

In i3, put the command on the `bindsym` line.

```i3
bindsym $mod+v exec --no-startup-id qs -c revenant ipc call shell clipboard
```

In sxhkd, put the command on the next indented line.

```text
super + v
    qs -c revenant ipc call shell clipboard
```

## Authoring widgets and plugins

| What you're building | Framework and starting point |
|---|---|
| A personal bar widget | Start with [hello](examples/widgets/hello/). Declare options in `widget.json` and use the [widget options guide](docs/widget-options.md#declaring-options-for-your-own-widget). |
| A bundled bar widget | Use the same bar components in `widgets/` and declare its options in [WidgetCatalog.qml](services/WidgetCatalog.qml). |
| A Settings editor plugin | Follow [Author a bundled Settings plugin](plugins/README.md#author-a-bundled-settings-plugin) and the [shared Settings controls](docs/settings-ui.md). |
| A theme integration | Start with a [personal theme hook](#personal-theme-hooks-hooksthemed). Bundled app integrations use the [theme template publisher](plugins/README.md#author-a-bundled-theme-template). |

Use `Services.Colors` for semantic colours, `Services.Ui` for spacing, sizes,
radii and motion, and `Services.Icons` for glyphs. Use `Ui.uiFont` for labels
and prose and `Ui.monoFont` for data and Nerd Font glyphs. The bar itself
follows the bar font settings.

For a widget dropdown, use [WidgetPopup](components/WidgetPopup.qml) with
`bar`, `parentWidget` and `title`. It supplies the Shell Style frame,
monitor bounds, scrolling and outside-click dismissal. Use its
`widgetAccent` and `widgetIconSet` for the widget's highlights and glyphs.
Build the contents from shared controls such as `SettingsToggle`,
`PopupSlider` and `SelectableListItem`. Bind controls to the same services
that Settings uses so both views show the current value. See the
[Audio widget](widgets/Audio.qml) for an example.

## Bar widgets

Every widget on the bar is an entry in `settings.json` with an `id`, a
`type`, the shared keys (`style`, `color`, `iconSet`, `surface`) and its own
options. The person adds, moves and configures widgets in
**Settings → Bar → Widgets**, which you can open with
`qs -c revenant ipc call shell settingsPage bar_widgets`. Prefer that to
editing the bar arrays in `settings.json` by hand: with separate monitors,
the layout lives per output under `bar.monitorProfiles`.

### Your own widgets: `widgets/<id>/`

```
~/.config/revenant/widgets/<id>/      id: letters, digits, - and _
  widget.json   its name, icon, one-line description and options
  Widget.qml    the widget
```

It shows up in Settings → Bar → Widgets → Add, marked "yours", as type
`user:<id>`.
- **Saving either file updates it on the bar.** The shell watches the widgets
  directory once it exists. Open **Settings → Bar → Widgets** or call
  `reloadWidgets` to rescan after creating it for the first time. Adding a new
  `user:<id>` to the bar also triggers a rescan.
- A folder that can't be used shows its error on that page and in the log.

Start with the [hello example](examples/widgets/hello/), checked by the
[development gate](docs/wiki/Development.md#develop). Use its two files as a template. Personal widgets import `qs.services`,
`qs.components.bar` and `qs.lib` as needed. Import `qs.components` for shared
popup and form controls.

- `icon` is an `Icons` key, or `""` for none.
- See the shell's [widget options guide](docs/widget-options.md#declaring-options-for-your-own-widget) for supported rows, including `format`, `parts`, `threshold` and `action`, plus grouping, defaults and conditional visibility. Older shells may reject the rich types.
- User widget previews are drawn by default. `"preview": "live"` and `"preview": "sample"` both load your QML; neither is a sandbox. See [Wiring gestures and previews](docs/widget-options.md#wiring-gestures-and-previews) before opting in.
- Don't reuse the shared keys (`id`, `type`, `style`, `color`, `iconSet`, `surface`): every widget already has them, and **Colour** is already on its options page.

**Window-manager calls in a widget:** use `Services.Wm` (not `Services.I3`,
which is only kept for old widgets). Before running a WM-specific tool
(`i3-msg`, …), check `Services.Wm.backend === "i3"` or
`Services.Wm.has("<feature>")`; on other WMs the lists are empty.

**`BarUi.BarWidget`**, the base most widgets use:
- **What the bar sets:** `bar`, and `instance` (this widget's entry, with your option keys).
- **What you set:**
  - `icon`: an `Icons` key.
  - `defaultAccent`: used while the person's Colour is "auto".
  - `text`: rich text after the icon.
  - `clickable` and the `clicked()` signal.
- **What it gives you:** the bar's font, the widget style (underline, pill, …) and the click area.

Children you declare (popups, `MouseArea`s for scroll or right-click,
`Timer`s) sit alongside its label.

If the widget isn't a single label, make the root an `Item` with
`property var bar`, `property var instance: ({})`, `Layout.fillHeight: true`
and an `implicitWidth`, and draw it yourself, e.g. with `BarUi.BarText`
pieces. `widgets/Custom.qml` in the shell is a small example.

Running things:
- **A poll:** `Lib.PolledProcess` (`command`, `interval`, `output(text)`; it times out hung commands and never runs two at once).
- **On demand:** `Process` from `Quickshell.Io`. If it might be started again while still running, use `Lib.QueuedProcess`, because a plain `Process` drops that second request.
- **Fire and forget:** `Quickshell.execDetached([...])`.
- **A file:** `FileView { path: …; watchChanges: true }`, not `cat` in a loop.

Rules:
- Text sizes come from `Services.Ui.text*`, never a literal `pixelSize`; the bar label follows the bar's font size by itself.
- Colours come from `Services.Colors`, not hex, so themes apply.
- Never name a property `on…`: QML takes it for a signal handler.
- Poll gently. Every widget on every monitor runs its own copy.

**More files in the folder** (a `logic.js`, a `Popup.qml`) can be imported
relatively (`import "logic.js" as Logic`). Only `Widget.qml` and
`widget.json` reload on save, though: Qt caches every other file it has
loaded, so restart the shell after editing one. Keeping logic in a `.js`
file has an upside: you can test it on its own with a scratch `qs -p` shell.

### The Custom widget: no QML

For a shell command's output on the bar, add **Custom** in Settings → Bar →
Widgets.
- `command`: run with `sh -c`; its first line is shown.
- `intervalMs`: how often it runs.
- `label`: fallback text while output is empty. `icon`: an optional symbol or emoji shown first.
- **Click & scroll** configures left, middle and right clicks and scrolling.
  The legacy `onClick` command is the left-click fallback when `onLeftClick` is unset.

### Built-in widgets (changing the shell)

A widget that should ship with Revenant goes in the shell instead:
- `widgets/<Name>.qml`, using the relative imports (`"../services"`).
- One entry in `services/WidgetCatalog.qml`'s `entries`: its type, name, icon, file and options.
- A sentence in its `blurbs`.

`scripts/dev/check-architecture.sh` fails if a catalog entry's file is missing
or a widget file has no entry. Built-in widgets load through the shell
configuration. Check the log after changing them and use the
[targeted restart procedure](docs/installer.md#stop-or-restart-one-instance)
if the running shell still has the old code.

## Personal theme hooks (`hooks/theme.d/`)

Applying a theme runs the enabled personal hooks and publishes the selected
bundled templates. Each personal hook recolours one app.
- **Built-in integrations:** use [Settings → Shell → Plugins](plugins/README.md).
  **Apply to enabled integrations** retries bundled templates. Open a card's
  **Details** for paths and diagnostics.
  For i3 window colours, choose **Set up and enable** in [i3 Theme](plugins/README.md#use-i3-theme) from an i3 session.
  KDE Theme opts in to applying a KDE scheme on committed theme changes.
  **Set up and enable** connects the Qt or GTK palette. Follow **Login instructions**
  or **Launch instructions** on the Qt card when it offers either action.
- **Yours:** put user-created theme integrations in `~/.config/revenant/hooks/theme.d/` as executable scripts. They appear under **Settings → Shell → Plugins → Personal**, not Bundled.
- **On/off:** each script has one switch in Personal (stored as `theme.hooksDisabled`). Toggling doesn't run the script or undo earlier changes.

A hook is called as:

```
hook NAME BG FG COMMENT SELECTION RED GREEN YELLOW BLUE MAUVE CYAN    # hex, no '#'
```

Its environment also carries:
- `THEME_BG`, `THEME_FG`, … for all 14 palette keys, including `THEME_ORANGE`, `THEME_TEAL`, `THEME_MAROON` and `THEME_LAVENDER`
- `THEME_NAME` and `THEME_SLUG`
- `REVENANT_CONFIG`, the config folder

```sh
#!/bin/sh
# theme-hook: Alacritty
# The Alacritty terminal's colours.
# Writes ~/.config/alacritty/colors.toml; import it from alacritty.toml.
out="$HOME/.config/alacritty/colors.toml"
[ -d "${out%/*}" ] || exit 0                      # not installed: nothing to do
new=$(printf '[colors.primary]\nbackground = "#%s"\nforeground = "#%s"\n' "$THEME_BG" "$THEME_FG")
[ -f "$out" ] && [ "$(cat "$out")" = "$new" ] && exit 0   # unchanged: don't touch it
printf '%s\n' "$new" > "$out"
```

How hooks are named and ordered:
- The `# theme-hook: Name` line and the comment lines under it are what the Settings page shows: the first comment line is the hook's one-line summary, any further lines go under its Details (with the script's path).
- The **id** is the file name without a leading number and the extension. Disable an enabled custom `kde` hook before using KDE Theme; it conflicts rather than replacing the plugin.
- Hooks run in number order. Unnumbered hooks with retired built-in IDs (`i3`, `rofi`, `kitty`, `gtk`, `qt`, `kde`) retain their old slots, including `kde` at 60; other unnumbered hooks run at 90.

The quick picker previews shell colours as you navigate. In Settings → Colours,
navigation moves the selection. Applying a theme schedules the enabled hooks
and templates, and rapid applies can supersede pending work.

How a hook should behave:
- Only rewrite a file and reload the app when its content changes.
- Exit 0 when the app isn't installed.
- A failing hook is logged and the others still run; after 30 s a hook is stopped.

Try it:

```sh
python3 ~/.config/quickshell/revenant/scripts/theming/theme-hooks.py list   # what will run, in order
qs -c revenant ipc call shell settingsPage theme_hooks                       # opens Personal; "Re-apply current theme" runs enabled personal scripts only
```

### Themes

A theme is `themes/<slug>.json`, either in the config folder (yours; it wins
over a shipped one with the same slug) or in the shell's `themes/`:

```json
{ "meta": { "name": "My Theme", "slug": "my-theme", "dark": true },
  "palette": { "bg": "1e1e2e", "fg": "cdd6f4", "comment": "6c7086", "selection": "313244",
               "red": "f38ba8", "orange": "fab387", "yellow": "f9e2af", "green": "a6e3a1",
               "blue": "89b4fa", "mauve": "cba6f7", "cyan": "94e2d5", "teal": "94e2d5",
               "maroon": "eba0ac", "lavender": "b4befe" } }
```

Use hex without `#`. Personal hooks use `fg` as the fallback for omitted palette
keys. Shell colours have their own defaults, including a red and yellow blend
for a missing `orange`. Include all the palette keys above. The Colours grid
requires eight swatches to apply a card. After adding a file by hand, reopen
Settings → Themes & wallpapers or the quick picker to refresh the theme list.
The builder writes the same JSON format.

## Integrations

- **Notifications:** the shell *is* the notification server (no dunst), so `notify-send "Title" "Body"` from anything shows a toast and lands in the history. Don't start another notification daemon.
- **Status from any program:** the Custom widget, or your own widget with `Lib.PolledProcess`, or `FileView` on a file the program writes.
- **Recolouring another app:** a built-in integration or a script under Plugins → Personal.
- **Opening shell UI from elsewhere** (i3 binds, scripts, other apps): IPC.
- **Session settings:** key repeat, blanking and DPMS live in `session.env`, written by Settings and applied by the shell itself whenever it starts (`scripts/system/session.py start`; the login volume once per session). No login-file line is needed.
- **i3 config changes** (i3 only: the pages and writers are hidden on other window managers): go through the shell's i3 writers. They share `scripts/i3/i3_config.py`: lock, check with `i3 -C`, write atomically, and put the old file back if the reload fails. Don't hand-edit what Settings → Keybinds / Windows & gaps manage (`modules/keys/*.config`, `modules/window-options.config`).
- **sxhkd shortcuts** (BSPWM): enable [sxhkd Settings](plugins/README.md#use-sxhkd-settings) in Plugins, then open `settingsPage sxhkd_keybinds`. It edits the main `sxhkdrc` or the running daemon's `-c` file, keeps binds under section comments, and has a separate Reload sxhkd button.

## Window managers

The [installer wizard](docs/installer.md#i3-and-bspwm-integration) can
offer to seed a detected WM during a managed update, including a WM installed
after Revenant. Starter changes require separate approval, and replaced
configurations are backed up. Use `./install.sh --update` to update the shell
copy only. The **Window manager** section of Settings shows editor pages for
the active backend and enabled plugins.

`Services.Wm` picks a backend: `i3`, `bspwm` (workspaces, windows, and focus), or `none` (empty
workspace/window lists, monitors from `xrandr`, log out via `loginctl`).
The `wm.backend` key in `settings.json` sets it to `"auto"` (default),
`"i3"`, `"bspwm"` or `"none"` and applies live. Auto uses `I3SOCK` or
`BSPWM_SOCKET` when inherited. Otherwise it probes for the running WM and
retries after 1 s, 3 s and 10 s.

On BSPWM, Workspaces and Running apps use desktop and window state from
`bspc`, and window titles come from X11 through python-xlib.
**Settings → Window manager → Workspaces** (`settingsPage bspwm_workspaces`)
moves workspaces between monitors and can add, rename or remove them. Placement
and edits can persist across logins. Both this page and **Windows & gaps**
require the **BSPWM Settings** switch under **Settings → Shell → Plugins**.
**Settings → Window manager → Windows & gaps** (`settingsPage bspwm_options`)
applies global BSPWM options and remembers the changes for future sessions.
**Settings → Shell → Plugins → BSPWM Theme** enables themed borders and split
preselection feedback. See [the plugin guide](plugins/README.md#use-bspwm-theme).

With the `none` backend, the Workspaces and Running apps widgets hide,
`windowswitcher` reports that it is unavailable, and the launcher opens new
windows. Outside i3:

- The Keybinds widget hides, and the `keybinds` IPC call reports that the panel is unavailable.
- The i3 Keybinds and Windows & gaps pages are hidden, and Autostart's i3 `exec` lines are off.
- Log out uses `bspc quit` on BSPWM or `loginctl terminate-session` on `none`.

The i3 editor pages also require the **i3 Settings** switch. Screenshot window
snapping uses the i3 tree when `i3-msg -t get_version` succeeds and otherwise
uses EWMH (`scripts/screenshot/ewmh-windows.py`, python3-xlib).

Adding a backend: the shell's `services/wm/README.md`.

## Changing the shell itself

When the change is for everyone (a new built-in widget, a Settings page, a
panel), edit the shell. See the [project layout](docs/wiki/Development.md#layout).

- `widgets/` owns the bar widgets. `components/bar/` renders them, and
  `components/widgeteditor/` builds their Settings forms from option specs.
  [WidgetCatalog.qml](services/WidgetCatalog.qml) discovers personal widgets.
  The shell and `check-widget.sh` share the
  [QML manifest reader](lib/UserWidgetManifest.qml) and
  [validator](lib/UserWidgetSpec.js). The checker needs `qs` for validation and loading.
- `components/` holds shared UI, including popup frames and controls.
  `components/settings/` holds cards, forms and keyboard navigation.
  `panels/settings/pages/` holds the core Settings pages.
- `plugins/` holds bundled editor pages and integration guides.
  `scripts/i3/`, `scripts/bspwm/` and `scripts/sxhkd/` contain their command
  and config helpers. `scripts/theming/` owns palette publication and hooks.
- `services/wm/` is the i3, BSPWM and fallback backend layer behind `Wm`.

Development rules:

- **Paths:** every path comes from `services/Paths.qml`. No user names or machine paths in the code: the shell is meant to be shared.
- **Text sizes:** from `Services.Ui`, never a literal `pixelSize` (`check-architecture.sh` rejects one).
- **Settings pages:** core pages go in `panels/settings/pages/`. Bundled editor pages go in `plugins/<id>/`.
  - Each page is a `SettingsUi.SettingsPage` (that gives it the keyboard cursor).
  - Register it in `services/SettingsTabs.qml` (optional `keywords: [...]` on the page, or on an alias for one part, are extra search words).
  - Ongoing scans and polls follow the page’s `pageShown`. Keep one-shot reads and explicit writes in the page’s existing helpers.
  - Build it from the shared controls (`Card`, `OptionRow`, `StyledSlider`, `StatusLine`, `ConfirmButton` for anything destructive, `LinkButton` to another page, `PresetChoice`, `TryButton`, `PrimarySwitch`) and the `Ui` tokens (`uiFont` for words, `monoFont` for data, `space*`, `proseWidth`, `labelWidth`, `pillRadius()`, `enabledOpacity()`); they already work with the keyboard cursor. Which goes where: [docs/settings-ui.md](docs/settings-ui.md).
  - Scripts that answer with one JSON object run through `lib/JsonScript.qml`.
  - The sidebar shows a page's `material` icon when the person picked Material icons, and its `nerd` glyph otherwise. The bundled Material font only has the names in `lib/MaterialCodepoints.js`, so choose one of those (`check-architecture.sh` checks).
- **Processes:** a `Process` that can be asked to run again while running must be a `lib/QueuedProcess`.
- **Window types** (X11, no compositor):
  - Only the bar is a `PanelWindow`.
  - Dropdowns and toasts are mouse-only `PopupWindow`s. Dropdowns use
    `scripts/system/click-watch.py` to close on outside clicks. Notification
    toasts follow their own expiry and dismissal rules.
  - The launcher places its own X11 window on the focused output, using the
    pointer output if no client has focus. Other keyboard panels use
    `FloatingWindow`. The i3 and BSPWM rules match
    `revenant` for transient panels and `revenant-shot` for the screenshot
    selector. Settings uses `revenant-settings` and follows normal tiling.
    For BSPWM, use the [panel rule setup](docs/installer.md#bspwm-integration),
    including the external rule helper on BSPWM 0.9.9.
  - Don't animate a window's size: i3 gets a resize command per frame.
- **Vim mode:** a new keyboard panel opts in (`keyModel`, `Keys.forwardTo: panel.vimForward`, the `vim*` members, `vimSearch()` → false without a search); see [docs/vim-mode.md](docs/vim-mode.md).
- **New settings:** add a property *and* its key path in `services/Settings.qml`'s schema. An array or object property also goes in `objectProps`.
- **QML naming:** don't name properties `on…`.
- **Before you're done:** run the checkout's gate as described in [Develop](docs/wiki/Development.md#develop): lint, architecture, Bash syntax, Python compilation, Python installer and system suites, QML tests and example widget checks. A pass can include skips; without `qs` there is no QML suite or widget load, and private D-Bus sessions require `dbus-run-session`. Add a `tests/<name>.qml` for new QML logic.

## Check before you finish

| You changed | Run |
|---|---|
| your widget | Follow the [widget check in Develop](docs/wiki/Development.md#develop), substituting the widget's actual folder for the example. `shows "…"` is a settle-time snapshot, not proof of a successful poll. Check any external command's prerequisites and side effects before running it, then inspect the widget on the real bar. |
| a theme hook | `theme-hooks.py list` (is it there, in order, enabled?), then switch theme (or Re-apply) and check the app and the log |
| a bundled plugin | Run the relevant QML and script tests listed in the [plugin guide](plugins/README.md#author-a-bundled-settings-plugin), then check the page or generated palette with a light and a dark theme |
| a theme | pick it in Settings → Themes & wallpapers → Colours |
| a look (theme preset: theme + wallpapers) | `theme.presets` in `settings.json`, or Settings → Themes & wallpapers → Looks; apply with `ipc call shell themePreset <name>` |
| `settings.json` | the log shows no parse error; the change is visible |
| the shell | Follow [Develop](docs/wiki/Development.md#develop), then use the [targeted restart procedure](docs/installer.md#stop-or-restart-one-instance) if a live check is approved. |

`check-widget.sh` doesn't lay the widget out on a real bar or click it, and
a hook's success is the app changing colour. Always look at the result
(*Seeing it*). When you report back, give only values you actually saw in a
command's output; if you didn't run it, say so.

## Keep in mind

- One widget or one hook per idea. Don't change another widget, hook or theme unless the request needs it.
- Prefer the config folder to the shell. A change in the shell is a change for everyone who uses it.
- Don't edit this file's copy in `~/.config/revenant/`; put notes for later in `AGENTS.local.md`.
