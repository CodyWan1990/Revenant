# GTK Theme

**GTK Theme** is off by default. Opt in to switch the live X11 GTK3 theme through one reviewed `xsettingsd`. Compatible libadwaita apps can read a separate palette after you add an import and reopen them. Plain GTK4 is not covered.

## Opt in

1. If a custom hook with ID `gtk` is enabled, turn it off in **Settings → Shell → Plugins → Personal**, let Settings save, and wait for any running hook to finish. If there is no such hook, skip that step. Stop other GTK writers, including other-ID hooks, directly launched scripts, older shell copies and other shells. Back up the actual provider config and record `Net/ThemeName` before changing anything.
2. Prepare the [provider](#use-an-explicit-provider-config) and [both GTK3 discovery links](#add-gtk3-discovery-links) before review. Keep your current theme selection. Install a readable, nonempty `adw-gtk3-dark/gtk-3.0/gtk.css` and `gtk-dark.css` if missing. The worker checks `${XDG_DATA_HOME:-$HOME/.local/share}/themes` before `/usr/share/themes`; an incomplete user base does not fall back. The plugin does not install a base.
3. In **Settings → Shell → Plugins → GTK Theme**, select **Review GTK Theme setup**. Once Revenant shows the verified provider, check the display, owner and PID, provider config and current selection, resolved Settings root, assets, base and links. Save the exact import line if you want libadwaita colours. Select **Enable GTK Theme** to save permission in `settings.json` (`plugins.gtkTheme`). This does not publish or reload anything.
4. In **Settings → Themes & wallpapers → Colours**, click a theme card to apply it. In the standalone picker, use **Apply preview** (`Ctrl+Enter`). Launch, preview alone, **Re-apply current theme** under **Plugins → Personal**, and the external `apply-theme.sh` wrapper do not publish through this plugin. Check Plugins for the result.

### Use an explicit provider config

The provider must already own XSETTINGS on the same local, single-screen X11 display. This Linux path needs Python 3 with `python-xlib` and XRes support, XRes 1.2 or later, and pidfds. It accepts a trusted system `xsettingsd` under `/usr/bin` or `/usr/local/bin`, running as your user in the same namespaces. The config must match the complete live settings map and contain one quoted `Net/ThemeName`.

For example, after stopping **only** the old provider through its usual session mechanism, launch the replacement in a graphical X11 terminal:

```sh
xsettingsd -c "$HOME/.config/xsettingsd/xsettingsd.conf"
```

Use this example only if it expands to the canonical path of your actual config. It starts an XSETTINGS owner for the terminal’s `DISPLAY` and loads the whole file without rewriting it or installing a service. Stop it with `Ctrl+C` in that terminal and resume the prior startup to undo the launch. For persistent use, change the actual session launcher to pass the same absolute `-c` path; do not run a second provider. If the daemon restarts, turn the plugin off and review again: approval pins the running provider identity.

Use a separate user-owned, single-link regular file inside your home or XDG config directory, outside the shell and its Settings root. The file and its user-owned parent directory must not be group- or world-writable (for example, `0600` and `0700`). No config path symlinks, file ACLs, extended attributes or special modes. The shipped i3 starter uses default discovery, which is not accepted even when it loads the right file. On the development host the daemon was observed running as bare `xsettingsd`, with its config directory at `0775` and file at `0664`: both the launch arguments and group-writable modes block review. No host migration was performed.

### Add GTK3 discovery links

In `${XDG_DATA_HOME:-$HOME/.local/share}/themes`, create these two symlinks as your user. Targets are relative to the **resolved** `${XDG_CONFIG_HOME:-$HOME/.config}/revenant` directory (follow any folded Stow link first). Create the themes directory if missing; do not replace existing entries at these names. Both links are required before review and may initially dangle. Do not create placeholder CSS or select an empty slot yourself.

| Link | Target relative to the resolved Settings root |
|---|---|
| `RevenantGtkA` | `integrations/gtk/RevenantGtkA` |
| `RevenantGtkB` | `integrations/gtk/RevenantGtkB` |

The [publisher](../../scripts/theming/gtk-integration.py) writes `gtk-3.0/gtk.css` and `gtk-3.0/gtk-dark.css` in the inactive slot, plus `integrations/gtk/gtk4.css` in the Settings root. It needs atomic renames and user extended attributes. It changes only `Net/ThemeName`, sends `SIGHUP` to the verified owner, and checks the complete live map. A matching active palette is a no-op. Verified selection does not prove an app recoloured: user CSS and app-specific overrides can win. The plugin does not edit GTK INIs, GSettings, application CSS, links or session startup.

### Import the optional libadwaita palette

After a successful Apply, back up the `gtk-4.0/gtk.css` actually read by the apps (normally under `${XDG_CONFIG_HOME:-$HOME/.config}`). Paste the exact absolute `file:` import from review before other rules. Keep unrelated CSS and reconcile old definitions that override the import. Reopen compatible libadwaita apps; sandboxed apps must be able to read the imported path. No automatic import, live libadwaita reload or generic GTK4 recolouring is provided.

## Restore or recover

- Turn **GTK Theme** off and wait for in-flight work to settle. Disabling clears the grant, not the active selection, links, import or generated files. Restore your prior `Net/ThemeName` in the actual provider config (or use the verified backup if no other settings changed), then reload just that provider through its session mechanism or restart the session. Verify neither managed slot is selected before removing the two links.
- Remove the optional import or restore your backed-up stylesheet without discarding unrelated changes, then reopen affected apps. The plugin does not migrate or remove `X11ThemeA/B`, legacy INIs, CSS, `.nirbak` files or hooks. There is no bundled GTK hook to fall back to. If you want to use your own `gtk` hook, wait for the plugin's off state to save, then explicitly re-enable that hook **after** restoring the prior setup. The runner skips the `gtk` ID while saved or live managed policy blocks it.
- If Plugins reports **Blocked**, read the reason. Open **Details** on **GTK Theme** when available to copy recovery paths. If recovery was not confirmed, compare the actual provider file, active selection and reported `.revenant-gtk-recovery-*` paths against your backup before removing anything. Replaced bytes can be retained after success too. Do not hand-edit managed output or overwrite it with a recovery file: the ownership seal will not match. If the provider, base or links change, fix the setup, switch off and review again before applying.

See [Bundled plugins](../README.md) and [GTK3 installation prerequisites](../../docs/installer.md#gtk3-palette-switching).
