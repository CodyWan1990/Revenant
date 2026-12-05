# Bundled plugins

In **Settings → Shell → Plugins**, each plugin shows its status next to its switch.
When a result reports recovery paths, open **Details** on that plugin to
copy them. A path is a lead for inspection, not a guarantee that a backup
exists or that rollback succeeded.

## Use personal theme scripts

Open **Settings → Shell → Plugins → Personal** to find your existing theme
hooks. For example, turn off a custom `gtk` script here before opting in to
**GTK Theme**, so the two do not compete. Flipping a Personal switch only
saves a preference: it does not run the script or undo colours it wrote.

Personal lists executable scripts in `hooks/theme.d/` under Revenant’s config
folder (normally `~/.config/revenant/`). It uses the same
[hook runner](../scripts/theming/theme-hooks.py), filename IDs, run order and
`theme.hooksDisabled` preferences as the old Theme hooks page. No files or
settings need to move. These are your scripts, not bundled plugins, and
Personal does not introduce a new loader. If you add a script while the page
is open, choose **Look again** to refresh the list without running it.

**Re-apply current theme** runs only the enabled personal scripts for the
current theme. It does not commit a theme change or trigger bundled plugin
publication or retries. What gets written and how to undo it depend on the
scripts you installed. See [the hook-writing guide](../AGENTS.md).

## Use i3 Settings

**i3 Settings** is Revenant's first bundled plugin. In an i3 session, open
**Settings → Window manager → Keybinds** to edit shortcuts, or **Windows & gaps**
to edit window options. The plugin preference defaults to on, but the editors
appear only when the active backend advertises `i3Config` (currently i3).

The same switch controls theme integration. With an
[existing loaded include hub](../docs/installer.md#opt-in-i3-include-hub),
turn on **Settings → Shell → Plugins → i3 Settings**. If it is already on,
**Review i3 approval** appears when reload consent is missing or rejected,
not just because a write is busy or blocked by contention. Check the paths
and **Confirm** once to allow future theme applies to update managed colours
and, when needed, reload the entire i3 config. The switch's default-on state
is not consent. Without a loaded hub, approval is
blocked; this flow does not edit your i3 includes. See
[approval, compatibility and custom hook conflicts](../docs/installer.md#approve-theme-changes).

Turn the switch off to hide the editors and stop new colour updates and
reloads. The preference is saved as `plugins.i3Settings.enabled` in Revenant's
`settings.json`. Existing approvals and files are kept. If an editor loses
availability while open, Settings unloads it and opens the first available
page. Unsaved edits in that editor are discarded; restoring availability does
not reopen it.

### What stays available without i3 Settings

Turning the plugin off does not switch window managers, change i3's config,
undo saved changes, or disable the keybind cheat sheet. **Default apps** and
**Autostart** are shared pages. Turning the plugin off hides links to the
shortcut editor, including the one on Default apps, but leaves MIME associations
alone. In Autostart, only the missing-`dex` advice changes: it gives generic
window-manager instructions instead of i3-specific instructions. Existing login
items are untouched, and the i3 `exec` controls still follow the active backend.

## Use Kitty theme

**Kitty theme** is off by default. It publishes a palette to a Revenant-owned
file; Kitty reads it only if you add a native include. You need a running
Revenant with Python 3 and a filesystem that supports
user extended attributes and atomic rename operations for the managed output.

1. Open **Settings → Shell → Plugins → Kitty theme** and turn on the switch. There
   is no second confirmation. Once Revenant saves and reads back the setting
   (`plugins.kittyTheme` in `settings.json`), this Off → On action publishes
   the last palette actually committed in the running shell, if there is one.
2. If Plugins says it is ready for the next explicit theme apply, click a
   theme card in **Settings → Themes & wallpapers → Colours**. In the
   standalone picker, choose **Apply preview** (`Ctrl+Enter`) instead.
   Startup (even with the switch already on), previewing colours, and
   **Re-apply current theme** under **Plugins → Personal** do not publish to Kitty.
3. Wait for Plugins to report that colours were published or already match,
   so Kitty isn't asked to load a missing file. Open **Kitty setup**, back up
   the config your intended Kitty instance actually loads, and paste the
   exact include line shown there. At the default paths it looks like this:

   ```conf
   include /home/your-user/.config/revenant/integrations/kitty/revenant.conf
   ```

   Put it after base colours and before any colour overrides you want to keep.
   Remove or comment out a conflicting old `include current-theme.conf` yourself.
4. Reload that Kitty config or restart the intended Kitty instance to pick up
   the newly added include. For later updates, Kitty's native watcher can reload
   an existing include on compatible versions if enabled. If your version
   lacks that support, the
   watcher is disabled, or the window doesn't change, manually reload or restart.

**Published does not mean recoloured.** Revenant checks the file on disk, not
Kitty's windows. The [plugin](kittytheme/KittyThemePlugin.qml) and its
[publisher](../scripts/theming/kitty-integration.py) do not edit Kitty or Rofi
configs, signal Kitty, or migrate old includes. If a window stays unchanged,
check the config it loads, the order of the include and any later overrides.

### Conflicts and recovery

- If enabling or publishing reports a custom hook with the ID `kitty`, turn
  it off under **Settings → Shell → Plugins → Personal**. Let that setting save,
  then retry the switch if enabling was blocked, or apply the theme again
  if publication was blocked. Hooks with other IDs can also change Kitty;
  disable any competing writer yourself.
- Turning the plugin off stops future publication and leaves the generated
  file and your include in place. To undo the Kitty setup, also remove your
  new include, restore any old include you want back, and reload or restart
  Kitty. Keep the managed file intact rather than editing it in place.
- Every successful replacement retains the displaced file as a hidden
  `.revenant-recovery-*` sibling. It is the original file, not a frozen copy:
  an editor that still has it open can change it after publication. After a
  confirmed rollback of a replacement, the recovery file holds the rejected
  candidate instead. These files are kept, not pruned.
- If publication is blocked, read the reason in Plugins. For any reported
  recovery path, open **Details**. Before moving or deleting anything, turn
  off the plugin, wait for in-flight writes to finish, close editors of the
  affected files, and compare the reported path with the managed include.
  If rollback was not confirmed, don't assume the managed file still contains
  the old palette. To use recovered colours manually, copy the verified
  contents to your own Kitty include and point Kitty at that instead; copying
  a recovery file over the managed output does not restore its ownership record.

See [what the installer retires](../docs/installer.md#retired-kitty-and-rofi-hooks).

## Use GTK Theme

**GTK Theme** is off by default. [Set up the live GTK3 provider](gtktheme/README.md)
before opting in. The optional libadwaita import is manual and does not cover
plain GTK4.

## Use Qt Theme

**Qt Theme** is off by default. It needs a running Revenant with Python 3
and a filesystem that supports user extended attributes and atomic renames.
Use the provider your apps already use (`qt5ct` or `qt6ct`); you do not need both.

1. If a custom hook with ID `qt` is enabled in **Settings → Shell → Plugins → Personal**, turn it off and let Settings save. It blocks publication.
2. Turn on **Settings → Shell → Plugins → Qt Theme**, then click a theme card in
   **Settings → Themes & wallpapers → Colours**. This publishes the managed
   palette even if no provider is configured yet. Turning on the switch can
   also publish the last theme committed in this session. Startup, previews
   and **Re-apply current theme** under **Plugins → Personal** do not publish it.
3. For example, back up your `qt5ct.conf`, then choose **Fusion** and select
   the **custom palette** at the absolute path shown in Plugins. By default
   it is `~/.config/revenant/integrations/qt/palette.conf`. If the chooser only
   lists files in its `colors/` directory, add a link there (for example,
   `$XDG_CONFIG_HOME/qt5ct/colors/revenant.conf`) to the exact palette path
   without replacing an existing file. A copy would not follow updates.

When the palette changes, the [Qt worker](../scripts/theming/qt-integration.py)
requests refresh only for existing providers it can verify are configured
for Fusion and this custom palette. It changes their directory modification
times, not their settings. It does not create provider directories or chooser
links. **Qt refresh requested** does not guarantee repaint; reopen affected
apps if needed. An unchanged palette normally requests no refresh.

If Plugins says **Apply this theme again to retry only the missed refreshes**,
explicitly apply that same, unchanged theme again in the current Revenant
session. This rechecks only the verified providers still pending. It does
not rewrite the palette, refresh providers already notified, or pick up
new providers. There is no automatic retry; restarting Revenant clears the
pending retry. **Re-apply current theme** under **Plugins → Personal** is not a
retry.

When publication replaces a palette, the displaced file is kept as a hidden
`.qt-recovery-*` sibling. Open **Details** on **Qt Theme** to copy the path.
This is the original file, not a frozen copy; an editor that still has it
open can change it. If publication reports a problem after replacement,
inspect both files before moving or deleting anything.

A valid legacy On setting stays On. Turning the
switch off stops future updates without removing the palette or undoing
provider changes. To undo your setup, turn it off, restore your previous style
and palette in Qtct, and remove only any chooser link you added. See
[what the installer retires](../docs/installer.md#retired-qt-hook).

## Use KDE Theme

**KDE Theme** is off by default. It uses the existing `plasma-apply-colorscheme`
tool if available.

1. In **Settings → Shell → Plugins**, turn on **KDE Theme** and wait for the
   status to say it is on. This only saves `plugins.kdeTheme` in `settings.json`;
   there is no second confirmation or manual palette import.
2. Click a theme card in **Settings → Themes & wallpapers → Colours**, or
   choose **Apply preview** (`Ctrl+Enter`) in the standalone picker. The next
   committed Apply runs the integration. Startup, previews, and **Re-apply
   current theme** under **Plugins → Personal** do not run it.

The [KDE worker](../scripts/theming/kde-integration.py) writes the inactive
`RevenantA.colors` or `RevenantB.colors` slot under
`integrations/kde/color-schemes/` in Revenant's settings directory. It asks
Plasma to select that scheme and write KDE colours in `kdeglobals`. If the
active managed scheme already matches, it requests no change. **Selected**
means the scheme was read back from `kdeglobals`, not that apps repainted.

An enabled custom hook with ID `kde` blocks the plugin. If you want the
plugin to manage colours instead, turn that hook off in **Settings → Shell → Plugins → Personal**, let the change save, then apply again. Other
custom writers can still compete. Turning off KDE Theme stops future updates
but leaves the selected scheme and generated files in place. To go back,
select your previous scheme using your usual KDE settings. See
[what the installer retires](../docs/installer.md#retired-kde-hook).

## IPC and implementation

Existing `settingsPage` targets keep their names, including `plugins` for
**Shell → Plugins**:

| Target | Opens when available |
|---|---|
| `plugins` | Plugins page |
| `theme_hooks` (legacy alias) | Personal section of Plugins |
| `keybinds` | Keybinds editor |
| `i3_options` | Windows & gaps |
| `keybinds_default_apps` | Default Apps section of Keybinds |

If i3 Settings is off or the backend lacks `i3Config`, the three editor targets fall back
to the first available Settings page without jumping to a section. The old
`i3_integration` target opens Plugins instead. The separate
`keybinds` IPC call still opens the cheat sheet when the backend supports it.

[PluginCatalog.qml](../services/PluginCatalog.qml) gates the contributions
from [I3SettingsPlugin.qml](i3settings/I3SettingsPlugin.qml).
[SettingsTabs.qml](../services/SettingsTabs.qml) uses that gate for page
metadata and aliases. Bundled pages use the shared `SettingsPage` contract;
their sources resolve relative to the plugin directory. The [WM backend
contract](../services/wm/README.md) is separate.

Apart from listing existing theme hooks under **Personal**, this page manages
bundled plugins. It does not import or install local plugins or fetch a remote
catalog.