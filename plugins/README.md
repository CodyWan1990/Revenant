# Plugins

## App theme templates

Open **Settings → Shell → Plugins** and turn on the templates you want. They
apply the current theme when enabled and update on future theme changes.
Use **Apply to enabled integrations** to retry enabled templates. Open a
card’s **Details** for status messages, instructions and paths. Startup and
previews leave the generated files alone.

On the Qt and GTK rows, **Set up and enable** connects the current palette
and turns on the template in one step. The row reports what is ready, any
missing requirements, and when to reopen apps or sign back in. The setup
button disappears once the connection is ready. Setup keeps unrelated settings
and backs up changed configuration files beside their originals as
`*.before-revenant-*`.

The templates use fixed paths under Revenant’s settings directory. They
replace their own unchanged output and leave edited or foreign files alone.
Disabling a template stops updates and leaves the last palette available to
apps that still use it. To return to the app’s previous colours, restore its
previous include or scheme in the app’s own settings.

The selection lives in `theme.templates` in `settings.json`. Existing valid
opt-ins carry over, and the next Settings save writes the new list. Connected
i3 sessions reload on palette changes. GTK3 can reload through `xsettingsd`.

## Use Kitty theme

Turn on **Kitty Theme** to publish the current palette and append its
include to your Kitty configuration after your existing settings. Turning
it off removes that palette include. The previous configuration is backed up
beside `kitty.conf` when it changes, and the generated palette remains available.

Setup uses your per-user Kitty configuration path, including
`KITTY_CONFIG_DIRECTORY` when set in the shell’s environment. For Kitty
launched with a separate `--config` file, use the include shown in Plugins
in that file. If the include goes missing while the template is enabled,
choose **Connect palette**. Kitty reloads palette changes automatically
when its config watcher is enabled. Use Kitty’s config reload shortcut
when watching is off.

## Use Qt theme

Choose **Set up and enable** to select Fusion and the custom palette in each
installed Qt configuration tool. Start apps with their Qt platform theme
(`QT_QPA_PLATFORMTHEME=qt5ct` for Qt 5 or `qt6ct` for Qt 6). Some Qt 6 builds,
including Fedora 45’s `qt6ct` package, also accept `qt5ct`, so both versions can
use that session default. Plugins shows which tools are configured, plus any
login or per-app launch action for the current session. [Fresh setup](../docs/installer.md#qt-theme-setup)
can seed the palette and X11 login export. Log out and back in after changing
the export. Set a different value for an individual app at launch if its Qt
platform theme requires it.

To configure Qt manually, enable **Qt Theme** and apply a theme. In the
corresponding settings app, choose Fusion and select the custom
palette shown in Plugins. If the picker only lists its own `colors/` directory,
link the palette into that directory. For Qt 6 with the default Revenant path:

```sh
config=${XDG_CONFIG_HOME:-$HOME/.config}
mkdir -p "$config/qt6ct/colors"
ln -sT "$config/revenant/integrations/qt/palette.conf" "$config/qt6ct/colors/revenant.conf"
QT_QPA_PLATFORMTHEME=qt6ct qt6ct
```

Choose **Custom → revenant** under the palette controls. For Qt 5, use
`qt5ct` in place of `qt6ct` in the commands.

When the palette changes, Revenant touches the existing qt5ct and qt6ct
config directories to trigger their file watchers. Apps that follow the
qtct palette can update after a few seconds. Reopen any apps that need to
reread it.

## Use GTK theme

Choose **Set up and enable** or follow the [manual GTK setup](gtktheme/README.md).

## Use KDE theme

Enable **KDE Theme** and apply a theme. Revenant writes a generated scheme
under `integrations/kde/color-schemes/` and uses
`plasma-apply-colorscheme` to select it. That tool updates your KDE settings.
To restore an earlier scheme, select it in KDE’s settings.

## Use i3 theme

In an i3 session, choose **Set up and enable** on **i3 Theme**. Revenant
adds the palette include after your existing rules, validates the config and
reloads i3. A config that already loads the managed palette needs no new
include. Future palette changes validate and reload the active config.
See [i3 configuration](../docs/installer.md#opt-in-i3-include-hub).

## Use i3 Settings

The **i3 Settings** switch controls the Keybinds and Windows & gaps editors
independently of the i3 theme template. It defaults to On and the editors
appear in an i3 session. Turning it off closes any open i3 editor and
discards its unsaved edits.

The Settings IPC targets `plugins`, `theme_hooks`, `i3_integration`,
`keybinds`, `i3_options` and `keybinds_default_apps` keep their names.
`theme_hooks` opens Personal, and `i3_integration` opens Plugins.

## Use BSPWM Theme

Enable **BSPWM Theme** and choose **Apply to enabled integrations**. The
template uses the theme’s selection, comment and blue colours for unfocused,
active and focused borders, and blue for split preselection feedback. It
applies them immediately in BSPWM and restores the last published palette
when BSPWM connects again. In-place restart detection uses python-xlib.
Turn off any competing personal `bspwm` theme hook before enabling the template.

## Use BSPWM Settings

The bundled **BSPWM Settings** card is under **Settings → Shell → Plugins → Window managers**.

Open **Settings → Window manager → Workspaces** (`settingsPage bspwm_workspaces`)
to choose a monitor for each existing workspace. **Apply placement** moves
the workspaces with their windows and saves the displayed assignments.
**Save current placement** remembers the split you already have, and **Forget
saved placement** returns control to `bspwmrc` at the next login. Each monitor
keeps at least one workspace. Saved assignments use unique workspace names
and monitor names, and restoration skips missing workspaces or monitors.

Use **Add workspace** below the list to create a new workspace by name or
number and choose its monitor. Revenant recreates these workspaces at login
when their monitors are available. **Forget saved placement** keeps the
workspaces you added and their selected monitors.

Use **Edit** beside any workspace to rename or remove it. Removing a workspace
moves its windows to a neighboring workspace on the same monitor. Each
monitor needs one workspace. Renames and removals persist, including for
workspaces from `bspwmrc`. Shortcuts that refer to a workspace by name need
to use its current name.

In a BSPWM session, open **Settings → Window manager → Windows & gaps**
(`settingsPage bspwm_options`). The page reads the running window manager.
Choose **Apply changes** to set your edits and remember the successfully
applied values for future BSPWM sessions. Gap and border changes apply
globally, including to existing desktops and windows.

The **BSPWM Settings** switch controls whether these pages are shown. Saved
values live under `plugins.bspwmSettings.options` in `settings.json`. Remove
an option there to let `bspwmrc` set it again on the next BSPWM restart.

## Use sxhkd Settings

In a BSPWM session, enable **sxhkd Settings** under **Settings → Shell → Plugins**, then open
**Window manager → sxhkd Keybinds** (`settingsPage sxhkd_keybinds`). It edits
the main config of your sxhkd daemon on this X display, including a custom
file selected with `-c`. With no daemon running, it opens the default
`${XDG_CONFIG_HOME:-$HOME/.config}/sxhkd/sxhkdrc`.

Choose a shortcut to edit its hotkey, command or section. Enter a new section
name to write a `## Heading` in the file. The editor also recognizes standalone
`# Heading` comments at the start of a block. Unheaded shortcuts are listed
under General. Existing entries stay in file order within their sections.

**What it does** offers searchable BSPWM actions for windows, workspaces,
monitors and sessions. Choose **Open an app** to search installed apps or
**Custom command** to enter a command yourself. The list shows readable
names for recognized commands and installed apps. A name you enter is saved
above the binding as `# Action: Name`.

Choose **Record keys** and press a key combination. Escape cancels. The
recorder keeps release and replay flags when replacing a single chord. You
can type chains, brace expansions, and other sxhkd syntax in **Hotkey**.

Brace groups show individual shortcuts by default. Adding a group or editing
or removing one of its shortcuts writes separate entries in the config.
Four-way window focus, move, and swap have **Arrow keys** and **Vim keys**
layouts. Use **Split into 4 shortcuts** to customize those directions
individually. Cyclic hotkeys and advanced groups that require their original
syntax stay grouped.

**Reload sxhkd** asks the running daemon to read the saved file. Use
**Refresh from disk** to pick up external edits. The editor checks for
complete binding entries and duplicate hotkey expressions. sxhkd handles
full hotkey syntax and expansion when it reloads.

## Use personal theme scripts

Personal lists executable scripts under `hooks/theme.d/`. You can turn a
script off, rescan the directory, or choose **Re-apply current theme** to
run the enabled scripts by themselves. Turn off a competing personal hook
with the same ID before using its built-in template. Use the
[hook-writing guide](../AGENTS.md#personal-theme-hooks-hooksthemed) to add a script.

## Author a bundled Settings plugin

Start with the [BSPWM options page](bspwmsettings/BspwmOptionsPage.qml) for
a settings form or the [sxhkd editor](sxhkdsettings/SxhkdKeybindsPage.qml)
for a shortcut editor.

- Put the page in `plugins/<id>/` and base it on `SettingsUi.SettingsPage`.
  Register it in [SettingsTabs.qml](../services/SettingsTabs.qml) with its
  enabled preference and any backend capability it needs. Add the preference
  and schema path in [Settings.qml](../services/Settings.qml).
- Use [PluginsPage.qml](../panels/settings/pages/PluginsPage.qml) and
  [PluginCard.qml](../components/settings/PluginCard.qml) for discovery,
  the enable switch and status. Within the page, reuse the
  [shared Settings controls and tokens](../docs/settings-ui.md). Keep labels
  in the interface font and commands, paths and shortcuts in mono.
- Use [Wm](../services/Wm.qml) for window-manager state and
  [JsonScript](../lib/JsonScript.qml) for JSON helpers under `scripts/`.
  Keep drafts and apply behavior in the editor and validation and writes in
  the existing helpers. Ongoing scans follow `pageShown`.
- Run `scripts/dev/run-qs-tests.sh` with `plugins` and the relevant editor
  suite (`keyeditor`, `bspwmoptions` or `sxhkdsettings`). Verify larger panel
  text and a narrow Settings window.

## Author a bundled theme template

Use a [personal hook](#use-personal-theme-scripts) for app colouring that
belongs to a single setup. To ship a template with Revenant, use the
[theme template publisher](../scripts/theming/theme-templates.py) and
the opt-in card in [PluginsPage.qml](../panels/settings/pages/PluginsPage.qml).
`Theme.qml` hands the publisher the committed palette and the selected
`theme.templates` IDs.

Map named palette roles to the app's colour slots. Publish generated files
under `integrations/<id>/` using the existing managed publisher, and reuse
its setup and status paths for app configuration. Preserve its conflict
check for personal hooks with the same ID. Validate light and dark palettes,
repeated applies, and edited or foreign output in
[`test_theme_templates.py`](../tests/system/test_theme_templates.py).
