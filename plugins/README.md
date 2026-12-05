# App theme templates

Open **Settings → Shell → Plugins** and turn on the templates you want. They
run when you apply a theme. Choose **Apply current theme to templates** to
generate the files for the theme already in use. Startup and previews leave
the generated files alone.

The templates use fixed paths under Revenant’s settings directory. They
replace their own unchanged output and leave edited or foreign files alone.
Disabling a template stops updates and leaves the last palette available to
apps that still use it. To return to the app’s previous colours, restore its
previous include or scheme in the app’s own settings.

The selection lives in `theme.templates` in `settings.json`. Existing valid
opt-ins carry over, and the next Settings save writes the new list. i3 uses
its normal reload controls. GTK3 can reload through `xsettingsd`.

## Use Kitty theme

Enable **Kitty Theme** and apply a theme. Copy the include line shown in
Plugins into the Kitty config your instance uses, after any base colour
includes. At the default settings path it points to
`~/.config/revenant/integrations/kitty/revenant.conf`. Reload Kitty’s config or
reopen it. Kitty’s native watcher can pick up later updates on compatible
versions.

## Use Qt theme

Enable **Qt Theme** and apply a theme. Qt apps need to start with the
qt5ct or qt6ct platform theme for their Qt version. For a session with both
plugins installed, set `QT_QPA_PLATFORMTHEME=qt5ct:qt6ct` in its login profile.
In each settings app, choose Fusion and select the custom palette shown in
Plugins. If the picker only lists its own `colors/` directory, add a symlink there to
`integrations/qt/palette.conf` in Revenant's settings directory.

When the palette changes, Revenant touches the existing qt5ct and qt6ct
config directories to trigger their file watchers. Apps that follow the
qtct palette can update after a few seconds. Reopen any apps that need to
reread it.

## Use GTK theme

Enable **GTK Theme** and see [GTK setup](gtktheme/README.md) for selecting the
generated GTK3 theme or importing the libadwaita palette.

## Use KDE theme

Enable **KDE Theme** and apply a theme. Revenant writes a generated scheme
under `integrations/kde/color-schemes/` and uses
`plasma-apply-colorscheme` to select it. That tool updates your KDE settings.
To restore an earlier scheme, select it in KDE’s settings.

## Use i3 theme

Enable **i3 Theme** and apply a theme. Add the include shown in Plugins to
your i3 config after window colour rules, then validate and reload it. An
existing Revenant include hub already points to the same generated file.
See [i3 configuration](../docs/installer.md#opt-in-i3-include-hub).

## Use i3 Settings

The **i3 Settings** switch controls the Keybinds and Windows & gaps editors
independently of the i3 theme template. It defaults to On and the editors
appear in an i3 session. Turning it off closes any open i3 editor and
discards its unsaved edits.

The Settings IPC targets `plugins`, `theme_hooks`, `i3_integration`,
`keybinds`, `i3_options` and `keybinds_default_apps` keep their names.
`theme_hooks` opens Personal, and `i3_integration` opens Plugins.

## Use personal theme scripts

Personal lists executable scripts under `hooks/theme.d/`. You can turn a
script off, rescan the directory, or choose **Re-apply current theme** to
run the enabled scripts by themselves. Turn off a competing personal hook
with the same ID before using its built-in template. Use the
[hook-writing guide](../AGENTS.md) to add a script.
