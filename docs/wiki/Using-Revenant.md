# Using Revenant

[Wiki home](Home.md) · [Revenant](../../README.md)

Find your way around the shell and look up the default shortcuts.

## What comes with it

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
- a clipboard panel: text (CopyQ), copied images and emoji, one popup
- Flameshot-style screenshots: freeze the screen, pick a window, monitor or
  area, draw arrows and boxes, then copy or save
- an app launcher, Alt+Tab window switcher, power menu, Task Manager,
  keybind cheat sheet and notepad
- a Settings window that also edits your i3 keybinds and window options
  (checked with `i3 -C`), X11 monitor layout, autostart, default apps,
  Wi-Fi, Bluetooth, polkit prompts, and KDE theming, with opt-in theme
  integration for i3, Kitty, GTK3 and Qt

## Keybinds

Use `qs -c revenant ipc call shell <name>` to toggle a panel.
In i3, the [window rules](../../i3/revenant.config) define the shorter
`$rev <name>` command. The table shows the
[optional i3 shortcuts](../../i3/revenant-keys.config).

| Key | IPC |
|---|---|
| Mod+D | `launcher` |
| Mod+S | `settings` |
| Mod+V | `clipboard` (Text section) |
| Mod+Shift+V | `clipimages` (Images section) |
| Mod+E | `emoji` (Emoji section) |
| Mod+/ | `keybinds` |
| Ctrl+Shift+Escape | `processes` (Task Manager) |
| Alt+Tab | `windowswitcher` |
| Mod+Shift+E | `powermenu` |
| Print / Shift+Print / Mod+Print / Mod+Shift+Print | `scripts/screenshot/screenshot-capture.sh region / window / screen / menu` |

The i3 starter uses **Mod+Shift+N** for emoji and adds **Mod+N** for the
notepad, **Mod+T** for themes and **Mod+Ctrl+W** for wallpapers.
See the [starter key modules](../../i3/starter/modules/keys/).

The `weather`, `notepad` and `screenshot` (region capture) calls are also
available over IPC. See [all IPC calls](../../AGENTS.md#driving-the-shell-ipc).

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
showing; Tab / Shift+Tab and Ctrl+1–3 switch inside. CopyQ keeps the text history in a private runtime directory. The image history uses the shell's own watcher. Both stores are separate from personal configuration and are normally cleared at logout by the system runtime directory.

Screenshots: Print freezes every monitor as a BMP in `$XDG_RUNTIME_DIR` and
opens `panels/ScreenshotSelector.qml` across all outputs. On i3 the shipped
rule uses `fullscreen enable global`. On BSPWM the selector positions itself
at the root origin. Click a window or monitor, or drag an area. Drag the
handles to adjust, or draw with
pen / arrow / rectangle / highlighter (V P A R M, colours 1–5, Ctrl+Z). Enter or
Ctrl+C copies, Ctrl+S saves (folder, date-time name format and an optional
name prompt in Settings → Screenshots), Shift+Enter does both,
Ctrl+O saves and opens; Esc cancels, right-click reselects. Only the
selection is exported (`grabToImage`), and the PNG encode runs afterwards in
`screenshot-deliver.sh`, detached.
The theme picker and builder open from Settings → Themes & wallpapers → Colours.

## The bar

Widgets are configured from **Settings → Bar → Widgets**: drag to reorder
within and between left/center/right, and open a widget's **Options** to edit
that instance. See the [widget options guide](../widget-options.md) for
previews, appearance and resets.
**Bar → Appearance** picks the widget style (`polybar` | `pills` | `segments`
| `flat`, applied in `components/bar/BarSection.qml` with the rules in
`lib/BarStyle.js`). With the layout mode set to separate, each monitor
gets its own profile (`bar.monitorProfiles`); layouts can be saved as presets.

## Settings window

Settings stays open when focus moves to another app or Revenant panel. Close
it with Escape (after dismissing a search or detail), your normal i3 close
binding, or the Settings toggle. No additional i3 rules are needed with the
shipped config.

`panels/SettingsWindow.qml`, with the sidebar defined as data in
`services/SettingsTabs.qml`. Core pages live in `panels/settings/pages/`; the
i3 Settings editors live in [`plugins/i3settings/`](../../plugins/i3settings/).
In BSPWM, the [sxhkd Settings plugin](../../plugins/README.md#use-sxhkd-settings) adds a
separate keybind editor for sxhkd sessions.
The sidebar groups the pages: Appearance, Bar, Shell (launcher, notifications,
OSD, screenshots, weather, Plugins), Network, Devices (Bluetooth, monitors, keyboard),
Window manager (Keybinds and Windows & gaps, when i3 Settings is available),
System (screen & power, systemd, autostart, default apps, updates, admin prompts),
then About.
Every page is a `SettingsUi.SettingsPage`, which gives it the keyboard row
cursor (`check-architecture.sh` enforces this). Bar → Widgets is
[`BarWidgetsPage.qml`](../../panels/settings/pages/BarWidgetsPage.qml), which drives
`KeyNavCursor` itself and opens
[`WidgetEditor.qml`](../../components/widgeteditor/WidgetEditor.qml) for instance options.

When i3 Settings is available, **Default apps → Keyboard shortcuts for these apps** opens the
**Default Apps** section of Keybinds and clears the current Settings filter.
This link does not change a binding or a MIME association.

## Weather

Forecasts come from [Open-Meteo](https://open-meteo.com/), which needs no API
key. Set the city (and optionally a country name or 2-letter code) in
**Settings → Weather**.

## More guides

- [IPC calls and examples](../../AGENTS.md#driving-the-shell-ipc)
- [Vim mode](../vim-mode.md)
- [Touchpad](../touchpad.md)
- [Screen & power](../screen-power.md)
