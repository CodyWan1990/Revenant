# GTK theme template

## Opt in

In **Settings → Shell → Plugins → GTK Theme**, choose **Set up and enable**
to import the libadwaita palette and link the GTK3 themes. Setup starts
`xsettingsd` if the current X11 screen has no XSETTINGS provider. If another
provider is active, select a generated GTK3 theme in that desktop's settings.
To start `xsettingsd` again at login, add it to your session startup. The
Revenant i3 starter already does this.

## Manual setup

Enable **GTK Theme** in **Settings → Shell → Plugins** and apply a theme.
Revenant publishes files under `integrations/gtk/` in its settings directory.

### GTK3

Install the [adw-gtk3-dark base](../../docs/installer.md#gtk3-palette-switching)
if needed. In your XDG data directory’s `themes/`, link `RevenantGtkA` and
`RevenantGtkB` to the corresponding directories under `integrations/gtk/`.
Existing links work as they are. The two names let GTK3 notice a theme change
even when you switch between dark palettes.

For the default Revenant config name, create the links after applying the
template:

```sh
themes=${XDG_DATA_HOME:-$HOME/.local/share}/themes
generated=${XDG_CONFIG_HOME:-$HOME/.config}/revenant/integrations/gtk
mkdir -p "$themes"
ln -sT "$generated/RevenantGtkA" "$themes/RevenantGtkA"
ln -sT "$generated/RevenantGtkB" "$themes/RevenantGtkB"
```

With both links in place and `xsettingsd` providing XSETTINGS on your display,
Apply updates the inactive theme, changes only `Net/ThemeName` in the daemon’s
config, and asks that process to reload. Live reload uses `python-xlib` and
`dump_xsettings` from the `xsettingsd` package. On a fresh i3 session without
an XSETTINGS provider, create `${XDG_CONFIG_HOME:-$HOME/.config}/xsettingsd/xsettingsd.conf`
with `Net/ThemeName "RevenantGtkA"`. The Revenant i3 starter starts `xsettingsd`
at the next login when that file exists. If you use a different provider,
select a generated theme through your desktop’s controls and reopen apps.

### Libadwaita

Add an import for the generated stylesheet near the top of
`$XDG_CONFIG_HOME/gtk-4.0/gtk.css` (normally `~/.config/gtk-4.0/gtk.css`).
Use the full path for your setup. For example

```css
@import url("file:///home/your-user/.config/revenant/integrations/gtk/gtk4.css");
```

Reopen compatible libadwaita apps to pick up the palette. The import is
designed for libadwaita’s named colours.

## Restore or recover

Turn off the template to stop updates. Select your previous GTK3 theme and
remove the libadwaita import if you added it. Leave an older backup in place
until you have checked which file it contains. Keep a custom copy of any
stylesheet you want to edit yourself.
