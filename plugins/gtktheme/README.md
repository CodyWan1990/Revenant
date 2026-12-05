# GTK theme template

## Opt in

Enable **GTK Theme** in **Settings → Shell → Plugins** and apply a theme.
Revenant publishes files under `integrations/gtk/` in its settings directory.

### GTK3

Install the [adw-gtk3-dark base](../../docs/installer.md#gtk3-palette-switching)
if needed. In your XDG data directory’s `themes/`, link `RevenantGtkA` and
`RevenantGtkB` to the corresponding directories under `integrations/gtk/`.
Existing links work as they are. The two names let GTK3 notice a theme change
even when you switch between dark palettes.

With both links in place and `xsettingsd` providing XSETTINGS on your display,
Apply updates the inactive theme, changes only `Net/ThemeName` in the daemon’s
config, and asks that process to reload. Live reload uses `python-xlib` and
`dump_xsettings` from the `xsettingsd` package. If you use a different provider,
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
