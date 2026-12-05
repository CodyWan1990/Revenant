# Installer: setup, updates and recovery

The installer manages a **copy of the shell**, not your desktop session. Use the [README quick start](../README.md#fresh-install) for a new copy. Check the `Source`, `Target`, `Plan` and `Summary` from [`install.sh`](../install.sh) before proceeding. The [filesystem helper](../scripts/install/shell-copy.py) checks ownership and validates changes; don't run it directly.

## Modes, paths and approvals

| Mode | What it can change |
|---|---|
| Default (no mode flag) | Verified managed shell copy from this checkout only. |
| `--fresh` | Shell copy, distro dependencies and optional builds, guided i3 integration, and login defaults. |
| `--i3-starter` | Starter config and optional Kitty; requires a usable existing shell. No general package bundle, shell update, login-file edits or GTK3 install. Combine with `--fresh` to request the starter as part of fresh setup. |

Examples assume the default XDG paths. The installer targets `${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/revenant` for code and `${XDG_CONFIG_HOME:-$HOME/.config}/i3` for i3. It uses the invoked script's checkout, not the current directory, as the copy source. If you set custom XDG roots, use absolute paths, use the same config root in your actual X11 login, and confirm Quickshell and i3 use those locations. The installer renders absolute i3 includes for its target; it does not discover all possible custom i3 launch arguments. Linked or mounted write paths, unsafe entries, and overlapping shell, settings and state paths can block setup. Keep `${XDG_CONFIG_HOME:-$HOME/.config}/revenant` (personal settings) and `${XDG_STATE_HOME:-$HOME/.local/state}/revenant` (state) separate from the shell copy.

- `--dry-run` (`-n`) never writes or prompts, even with `--yes`. It does not stage changes, run i3 validation, refresh repositories or download anything. Some offers depend on what is installed at apply time.
- Prompts default to **no**. Without `--yes` (`-y`), eligible writes need approval with both stdin and stdout attached to a terminal. In a pipeline or redirected run without that, unapproved work is skipped; a successful exit can mean nothing changed.
- `--yes` approves eligible changes, including the main package transaction in `--fresh` mode (which includes Kitty). It does **not** approve adding the Debian Backports source, a standalone APT index refresh, LightDM inclusion, the standalone Kitty fallback, the separate GTK3 APT package offer, source builds, or appends to existing i3 or login files. Adding the source requires literal `YES`; the other offers need their own interactive `[y/N]`. Replacing a nonempty, different i3 tree needs the exact phrase `replace i3` in a terminal. Protected offers are skipped without a terminal, except explicit i3 replacement, which blocks.

## Exit statuses

| Status | Meaning |
|---|---|
| `0` | No error: approved changes succeeded, or nothing changed (for example, an unchanged copy, a successful dry run, or declined or skipped offers). `--help` also exits `0`. |
| `1` | An operational error or incomplete setup, such as a missing prerequisite, a failed package transaction, or failed config validation. |
| `2` | Usage error: an unrecognized option. |
| `3` | Safety block, such as an unsafe target, an update to a running copy, or explicit i3 replacement without an interactive terminal. |

A `0` does not mean every optional step ran. Some safety checks on optional integration steps lead to a manual setup note rather than a `3`. On a nonzero exit, check the action output and any `Summary`, `Retained` and `Next` lines before retrying: earlier steps may already have applied. See [updates and rollback](#updates-and-rollback) for backup locations and recovery.

## Packages and system changes

- Only `--fresh` enters the general package stage. `--no-packages` disables all package transactions (including Kitty in `--i3-starter` mode) and optional downloads/builds, but not eligible config writes or apply-time prerequisite checks. Supply the relevant [dependencies](../README.md#packages) yourself. Apt and pacman filter against local metadata; DNF skips unavailable packages. If APT metadata is missing candidates, the installer can offer to refresh the configured indexes and recompute the list.
- On Fedora, if the normal package stage leaves Quickshell below 0.3 or missing, the installer offers the third-party [`errornointernet/quickshell` COPR](https://copr.fedorainfracloud.org/coprs/errornointernet/quickshell/). Separate interactive approval is required even with `--yes`. If approved, setup installs the DNF COPR plugin if needed, enables the repository if necessary, then requests installation or upgrade of Quickshell. The repository remains enabled for updates. On Debian trixie, [Backports](#debian-13-backports) has its own approval flow.
- An Arch package transaction uses `pacman -Syu`, a repository sync and **full system upgrade**, not just a Revenant dependency install. If that's not what you want, decline or use `--no-packages` and provide the dependencies yourself.
- On Debian, Ubuntu, Arch and Fedora, fresh setup can offer to install LightDM and its distro's GTK greeter, or finish configuring an existing LightDM installation. This separate approval also authorizes enabling `lightdm.service` and setting `graphical.target` after i3 validation and runtime checks. The installer leaves other display managers alone and does not explicitly start LightDM or reboot; package scripts can make service changes. Select i3 at the next graphical login. Enable Bluetooth or NetworkManager manually only if wanted; don't enable a second network manager.

### Optional Clipmenu and xwallpaper builds

If `clipmenud` is missing or found as an older script, fresh setup can build Clipmenu 7 from upstream commit `0216a931f3233588835408678505d44a6b12716a` and checks the checked-out revision before building. If `xwallpaper` is missing after the package stage, setup can download upstream `0.7.6` and verifies its SHA-256 before unpacking. Both need network access. The installer previews the exact missing build-package transaction (or says none is needed) before asking for each build's separate approval, even with `--yes`. Build tools and development libraries are not bundled with the Fedora runtime packages. On Arch, an approved prerequisite transaction also syncs repositories and upgrades the entire system. Declining a build skips its prerequisite installation and download; if the prerequisite transaction fails, that build does not download its source.

The installer builds and stages both tools as the ordinary user in private scratch space. It verifies the complete stage against a fixed allowlist and snapshots the file bytes before any privileged copy. Only those bytes are passed to the privileged file copies; upstream build and install rules never run as root. The destinations under `/usr/local` are Clipmenu's six binaries (`clipctl`, `clipdel`, `clipdelmenu`, `clipmenu`, `clipmenud`, `clipserve`), their section 1 man pages, `share/man/man5/clipmenu.conf.5`, and `lib/systemd/user/clipmenud.service`; xwallpaper publishes only `bin/xwallpaper`. Before writing any artifact for a build, the publisher checks that every destination parent directory is root-owned, is not writable by group or others, and is not a symlink. It can create missing directories during these checks, so a failed check can leave directories behind without publishing any files. An existing symlink at the named file is replaced, not followed. Each file replacement is atomic, but publication is not a single transaction: if a later write fails, earlier files may already be in place. To undo, inspect those destinations, remove only files installed by this run, and restore any replaced files from your own backups. Review package changes separately in your package manager; restoring a Revenant backup undoes neither.

### GTK3 palette switching

The base-theme setup below does not enable **GTK Theme** or migrate existing
GTK settings. See [GTK Theme opt-in](../plugins/gtktheme/README.md) for the
explicit provider launch and manual links; the starter’s default-discovery
launch is not sufficient.

The installer checks for both GTK3 CSS files in `adw-gtk3-dark`, looking at the user theme before the system theme when the user theme has a `gtk-3.0` directory. It keeps an existing usable base and doesn't overwrite an incomplete or linked user theme. The Arch and Fedora fresh bundles can supply `adw-gtk-theme` and `adw-gtk3-theme`, respectively. In Debian/Ubuntu fresh setup, if the base is still missing, the installer checks configured APT repositories for `adw-gtk3` then `adw-gtk3-theme`. Installing the first candidate requires separate approval. Declining it, or failing to install it, does not switch to a source build.

If neither APT candidate exists, the installer names [upstream adw-gtk3](https://github.com/lassekongo83/adw-gtk3) and previews the missing tools before asking for separate approval. If approved, it installs the listed build packages from configured APT sources. On Linux x86-64 and ARM64, if `sass` is missing it downloads a pinned Dart Sass release, checks its SHA-256, and uses it only for this build. This requires network access, but no npm, permanent Sass installation, or new APT source. On other architectures, make Dart Sass available as `sass` on `PATH` before running setup.

The build and theme copy are unprivileged. They use private scratch space and publish only `adw-gtk3-dark` under `${XDG_DATA_HOME:-$HOME/.local/share}/themes`. To undo the source install, move aside just that theme directory; APT packages are managed separately.

If you skip the offer, the build fails, or downloads are disabled, install the missing base before opting in. The plugin requires a usable `adw-gtk3-dark` base and a reviewed, running `xsettingsd`; it does not substitute stock `Adwaita-dark`. Without managed GTK theming, Revenant leaves the existing GTK selection alone. The installer does not apply a palette. After completing the [GTK Theme opt-in](../plugins/gtktheme/README.md#opt-in), apply a theme from **Settings → Themes & wallpapers → Colours**; **Re-apply current theme** under **Plugins → Personal** does not publish the plugin palette.

### Debian 13 Backports

This best-effort option runs only in the `--fresh` package stage on Debian 13 (`trixie`). `--fresh --no-packages` and normal updates leave APT sources and packages alone. If `qs` is already 0.3 or later, the installer skips this step.

The installer reuses an existing source only if it provides a `main` binary package index for the system's native architecture from `trixie-backports`. A moving alias such as `stable-backports` or `oldstable-backports` qualifies only if the installer can verify that it resolves to `trixie-backports`. Reuse leaves the source unchanged; `--yes` can approve the refresh and install. If no source qualifies but the current APT candidate is already 0.3 or later, the installer uses the normal package plan instead.

A partial source (for example, `contrib` only) or an alias that can't be verified to resolve to `trixie-backports` does not qualify for reuse. On a different mirror, such an entry can still leave the installer needing to offer a new source, which requires literal `YES`. If adding the source could conflict with a detected entry at `deb.debian.org`, the installer directs you to configure Backports manually and leaves the existing source unchanged.

If a new source is needed, the installer previews the permanent file `/etc/apt/sources.list.d/revenant-trixie-backports.sources` and its contents: official Debian `trixie-backports`, component `main`, signed with the Debian archive keyring. Creating it requires typing exactly uppercase `YES` and pressing Enter in an interactive terminal, even with `--yes`. A dry run only shows the plan; it does not prompt, write, refresh indexes or install packages. The installer won't overwrite an occupied source path or add the file under a custom APT source directory.

After approval, the installer refreshes APT indexes (not a system upgrade) and explicitly requests only `quickshell/trixie-backports`. APT may also select necessary backported dependencies. For example, an isolated Debian 13 `amd64` APT index simulation selected backported `libcpptrace1` and kept `pipewire-pulse` on stable. The remaining package bundle uses normal APT policy and its usual approval; approving the new source does not approve that bundle.

- **Refresh succeeds, targeted install fails:** setup reports an error but still offers the separately approved normal bundle, without Quickshell or a Backports target suite in that request.
- **Refresh fails:** both the Backports refresh and the standalone refresh treat any APT index error as failure. No subsequent package installations are attempted in that run, including the normal bundle, build prerequisites, GTK3 packages and the Kitty fallback. Fix the refresh error before retrying. This does not undo earlier changes.

Quickshell readiness is checked separately with `qs --version`: a failed transaction does not make an already detected 0.3+ runtime unusable, and successful package actions alone do not establish readiness.

A source created by the installer stays enabled even if the refresh or install fails. To undo the opt-in, remove only that installer-created source with administrator privileges and refresh the configured APT indexes. This does not uninstall or downgrade anything; review APT's transaction history before undoing package changes separately. Restoring a Revenant backup does neither. See [Debian Backports instructions](https://backports.debian.org/Instructions/) for manual source management.

## i3 and login integration

With `--fresh`, a missing or empty i3 directory can get the [starter](../i3/starter/config). A simple existing config may instead get an append: window rules, default keys and autostart entries for Revenant, clipmenud and xsettingsd (the latter only when configured). Configs with existing includes, detected integration or the i3 wizard marker aren't automatically appended to. Legacy `~/.i3`, links and unsupported layouts need manual integration. Conflicting keys can fail validation; don't replace the entire tree just to fix a binding.

`./install.sh --i3-starter --dry-run` previews the starter and possible Kitty offer; `./install.sh --i3-starter` applies approved changes. Use the same source checkout and XDG paths, with a usable installed shell and `i3` available for validation. An existing nonempty, different i3 tree is replaced only with the typed confirmation; the whole previous tree is retained. With `--fresh --i3-starter`, that choice applies within the larger fresh workflow. The installer checks the staged config with `i3 -C` before publication and doesn't reload i3; use the next login. Restore the [retained backup](#updates-and-rollback) to undo.

Fresh setup can add only the missing `QS_ICON_THEME` and `QT_QPA_PLATFORMTHEME` defaults to a login file chosen by probing local session scripts (`~/.xsessionrc`, `~/.xprofile` or `~/.profile`). It checks all three for existing assignments, does not source them, and syntax-checks the staged result. Changes take effect at the next login if the session sources that file. Undo by removing just the marked block or restoring the backup if there are no later edits to keep.

The starter runs XDG login items after waiting briefly for the tray. It uses `dex` if available, otherwise `dex-autostart` (Fedora's package is `dex-autostart`), and skips the startup line if neither is found. **Settings → Autostart** detects either executable and uses the same preference for running a login item on demand. This fallback ships in the starter; it does not rewrite a startup line in an existing i3 config. If your existing line names an executable your distro doesn't provide, adapt that line using the [starter](../i3/starter/config) as a reference, validate the edit before login, and restore your original line to undo it.

### Terminal and first-login readiness

The starter binds `$mod+Return` directly to Kitty. When an explicit starter replacement examines an existing `config`, the plan shows any recognized, working **Open terminal** action it will carry over. It copies the command and arguments into the staged starter's `$mod+Return` binding, not the old key or modifier. If no binding is found or its command doesn't resolve, the replacement keeps the Kitty default. If the binding is ambiguous (for example, multiple candidates, an unrecognized include or a shell wrapper), replacement is blocked before approval; keep the existing config and integrate manually.

Kitty is in the normal fresh-install package bundle for Debian, Ubuntu, Arch and Fedora. Fresh and starter-only setup still check the resulting binding without launching it and leave working bindings alone. If Kitty is still missing (for example, in starter-only mode), setup can offer it separately when packages are enabled and the terminal command doesn't resolve or there is no global terminal binding. That fallback requires separate approval even with `--yes`. If the binding check is inconclusive, setup asks you to inspect the effective config instead of guessing. On Arch the package transaction syncs repositories and upgrades the full system. Undo package changes through the package manager, not by restoring i3 config.

The Kitty step never edits bindings. If no binding was found, the summary prints distro-specific install advice if needed and tells you to add `bindsym Mod4+Return exec --no-startup-id kitty` outside any mode block in the printed i3 `config`, using your modifier and installed terminal if different. If an existing binding still doesn't resolve, change only its command (in the starter, see [`modules/keys/10-apps.config`](../i3/starter/modules/keys/10-apps.config)). Back up the file first. With `i3` installed, validate the config without reloading before logging in; the summary prints the exact path for a missing binding. For the installer's default target, use:

```sh
i3 -C -c "${XDG_CONFIG_HOME:-$HOME/.config}/i3/config"
```

Validation makes no config changes. To undo your edit, remove the new line or restore the original binding from your backup.

Read the summary for i3, terminal and GTK3 results and next steps. It also flags missing optional tools:

- **Clipboard text history:** If `clipmenud` is missing or the one on `PATH` is a script, follow the [clipmenu v7 build instructions](https://github.com/cdown/clipmenu) and make sure its `clipmenud` starts at the next X11 login. The starter and guided append include an autostart entry; check your own config if neither was installed.
- **Wallpaper:** If `xwallpaper` is missing, setting and restoring wallpaper needs it. Use the printed distro package advice or the [upstream releases](https://github.com/stoeckmann/xwallpaper/releases); see [build prerequisites and rollback](#optional-clipmenu-and-xwallpaper-builds).

Fresh apply checks `qs --version` for 0.3 or later; it can still publish the shell copy if that check fails, but reports it as not ready to run. Fresh package planning checks for Xorg and `startx` independently and adds their distro packages separately if missing. For login readiness, Xorg is required either way; `startx` is required only for the TTY route, not when a graphical login manager is detected. If a required component is missing, the summary lists what to install (an Arch install also upgrades the system) rather than telling you to run `startx`. Once prerequisites are detected, follow the summary for graphical login or TTY setup. For a TTY login using `startx`, back up any existing `~/.xinitrc` before configuring it to end with `exec i3`; undo by restoring your original file or removing the file if you created it just for i3.

Preview defers validation; apply checks the config and detects prerequisites but does not log in, reload i3, or run theme hooks. Batch 2 verification used package-manager fixtures, restricted-`PATH` autostart tests with fake executables, real `i3 -C` validation, upstream builds in scratch, and an unprivileged copy check. It did not perform real package installs, privileged publication or a first login.

### Add Custom Apps to an existing starter

New starters include an empty [Custom Apps module](../i3/starter/modules/keys/11-custom-apps.config). On an older starter, use this one-file migration only if the active config already includes `modules/keys/*.config` (directly or through `modules/keys.config`) and none of the included files already has a **Custom Apps** section. Do not use `--i3-starter` for this migration.

Use Bash and have `i3` installed. Confirm the default path below is the directory of your active `config`; if i3 uses a legacy or custom path, set `i3_dir` to the actual absolute directory instead. For Stow, symlinked directories or config aliases, inspect the real source and add the module through its owner, ensuring the new file is included at the deployed path. Don't run the write through an unverified link. If the filename already exists, even as a dangling link, leave it in place and inspect the existing module instead of overwriting it or adding a duplicate section.

```bash
i3_dir="${XDG_CONFIG_HOME:-$HOME/.config}/i3"
module="$i3_dir/modules/keys/11-custom-apps.config"
if [[ -f "$i3_dir/config" && -d "$i3_dir/modules/keys" && ! -e "$module" && ! -L "$module" ]]; then
    (set -C; printf '%s\n' '## ───── Custom Apps ─────' > "$module") &&
        i3 -C -c "$i3_dir/config"
else
    printf '%s\n' 'Check the i3 config path and existing module; no file written.' >&2
fi
```

This creates only the comment-only module, without clobbering an existing file. If validation fails, inspect the error and remove only the file you just created to undo. After validation passes, in **Settings → Keybinds**, click **Reload from the i3 config**, then check **+ New shortcut → Open an app**. This reads the config back into the editor; it does not reload the running i3 session. To undo before adding shortcuts, remove only the new empty module and refresh the editor again. If you've added shortcuts, save them before removing the module.

## Updates and rollback

The default mode compares the installed inventory against the chosen source checkout's working tree, not a remote or just its last commit. Review local changes and nonignored additions in that checkout before installing from it. There is no `git pull`. An absent or empty target is not installed in default mode. The installer doesn't touch i3, login files, packages, themes, personal settings or state in this mode.

For a changed managed copy, [stop the instance using the printed target](#stop-or-restart-one-instance) before applying the update. The installer blocks if the copy is running or it can't prove it is offline. It does not stop anything and can't prevent an external relaunch. After a successful update, start Revenant yourself or log in to the configured i3 session.

### Retired GTK hook

An update of a verified managed copy lists the obsolete bundled
`scripts/theming/hooks/40-gtk.sh` as a removal if present. Applying the
update removes it from the active shell copy and keeps the prior shell tree
in the sibling `revenant.before-*` backup.

The update does not enable the GTK Theme plugin, change an existing grant or
the `theme.hooksDisabled` list, or modify custom scripts in `hooks/theme.d/`.
It leaves GTK3/GTK4 settings and CSS, `.nirbak` backups, `X11ThemeA/B` themes,
`xsettingsd` configuration and selection, and the plugin's existing outputs,
links and imports alone. An existing valid grant does not need review just
because the bundled hook was removed.

Without the plugin or an enabled custom writer, your existing GTK setup
stays in place but stops following Revenant's palette switches. There is no
automatic fallback to the old hook, stock `Adwaita-dark`, or a previous
stylesheet. To resume managed GTK3 updates, follow the
[GTK Theme opt-in](../plugins/gtktheme/README.md#opt-in). To switch back to a
prior GTK setup, follow [Restore or recover](../plugins/gtktheme/README.md#restore-or-recover).

### Retired Kitty and Rofi hooks

An update of a verified managed copy shows the obsolete bundled
`scripts/theming/hooks/30-kitty.sh` and `scripts/theming/hooks/20-rofi.sh`
as removals if present. Applying the update removes them from the active
shell copy and keeps the previous tree in the usual sibling backup. This is
not an app config cleanup: the update does not edit or remove `kitty.conf`,
an old `current-theme.conf`, Rofi's `colors.rasi`, or your custom scripts in
`hooks/theme.d/` under Revenant's settings directory. Custom hooks can still
run (an unnumbered `rofi` or `kitty` hook keeps slot `20` or `30` respectively).

Kitty package installation and the i3 starter's terminal binding are separate
from theming. To resume theme updates in Kitty, follow
[Kitty theme setup](../plugins/README.md#use-kitty-theme). The old direct
[`kitty-theme.sh`](../scripts/theming/kitty-theme.sh) entry point now refuses
with setup guidance and exit status `1`, without writing anything. The hook
runners still run the remaining built-ins and enabled custom hooks; they do
not publish the Kitty plugin palette. Revenant no longer ships a Rofi colour
writer; keep or manage your Rofi palette yourself.

### Retired Qt hook

An update of a verified managed copy lists `scripts/theming/hooks/50-qt.sh`
as a removal if present. Applying it removes the bundled writer from the
active shell copy and preserves the old tree in the sibling `revenant.before-*`
backup. The new runner skips that bundled filename even if it is left behind.
For Stow or another deployment owner, update through that owner instead.

The update does not enable **Qt Theme**, create a palette, change
`theme.hooksDisabled`, or touch existing `qt5ct`/`qt6ct` configs or their
legacy `colors/x11-theme.conf` palettes. Custom hooks in `hooks/theme.d/`
are kept: an unnumbered `qt` hook still runs in slot `50` when enabled, and a
numbered hook keeps its prefix order. Desktop Icons are unchanged.

Optional Qtct packages and the fresh installer's login defaults are separate
from the plugin switch. A valid legacy On setting stays On. Without the plugin
or a custom writer, old Qt colours stay in place but stop following Revenant
theme applies. There is no automatic migration of provider settings or fallback
writer. To resume managed updates, follow
[Qt Theme setup](../plugins/README.md#use-qt-theme).

### Retired KDE hook

An update of a verified managed copy lists the bundled
`scripts/theming/hooks/60-kde.sh` as a removal if present. Applying the update
removes it from the active shell copy and retains it in the sibling
`revenant.before-*` backup. The new hook runner skips that bundled filename
even if an older copy leaves it behind. For Stow or another deployment owner,
update through that owner.

The update does not enable **KDE Theme** or touch `kdeglobals`, old KDE
palettes, `theme.hooksDisabled`, or custom scripts in `hooks/theme.d/`.
An unnumbered custom `kde` hook keeps slot `60`; a numbered one keeps its
prefix order. To resume managed KDE updates, follow
[KDE Theme setup](../plugins/README.md#use-kde-theme).

### Stop or restart one instance

Work from the same X11 login, with Quickshell on `PATH` and the same runtime environment used to launch the shell. If Revenant is running in a terminal, stop it with Ctrl+C there. If a service supervises it, stop that specific service so it doesn't relaunch during the update. For a detached instance, list instances on this display:

```sh
qs list --all
```

The list does not stop anything or edit the shell config; Quickshell can initialize its runtime registry if absent. Find the instance whose config path resolves to your target. Use the full instance ID from that row with the `--id` option of `qs kill`. If you can't identify a unique target, stop here rather than guessing. List again to confirm it stopped. Do not stop unrelated instances.

To bring back a normally installed instance, run `qs -c revenant` in the X11 session, or start its original service if supervised. For a checkout launched with `-p`, use its original absolute config path instead; `-c revenant` might start a different copy. Starting runs normal session setup and brings back the bar, tray and notifications. To stop it again, use the same targeted procedure. Don't start a second copy.

### Backups and recovery

| Change | Retained original at default paths |
|---|---|
| Existing shell directory swapped, including a previously empty target in fresh mode | `~/.config/quickshell/revenant.before-<hex-id>` beside the target |
| Existing i3 config appended to | `~/.config/i3/config.bak`, then `config.1.bak`, `config.2.bak`, etc. |
| Existing i3 directory replaced | `~/.config/i3.bak`, then `i3.1.bak`, `i3.2.bak`, etc., beside the i3 directory |
| Existing login file appended to | The file's sibling, e.g. `~/.xprofile.bak`, then `~/.xprofile.1.bak`, etc. |

The numbered names use the first free slot; even a dangling symlink counts as occupied. A newly created path has no original to save. Unchanged copies aren't swapped or backed up. Backups are retained, not pruned. Publication of each path is atomic on a supported filesystem; fresh setup as a whole is not a transaction. If an error names a hidden sibling such as `.revenant.recovery-<hex-id>`, inspect both it and the target before moving or deleting anything: one can hold your original.

To roll back **offline**, check the exact retained path from the installer output. Move the current target to a separate unused sibling and restore the chosen backup to the **original path**. Don't nest the backup inside the current target or launch the backup under its backup name. For an i3 file append or login edit, prefer removing just the installer block if you have since made changes. For a starter replacement, keep the current i3 tree aside and restore the whole backup tree. Check the restored config before logging in again.

## Manual integration

- **In-place Git checkout or Stow:** update through the checkout or link owner. Do not replace the link or delete files through it. Explicit `--i3-starter` won't set up i3 for a linked shell target; edit your real i3 source instead.
- **Foreign or modified copy:** there is no force or adopt switch. Don't create or edit an ownership marker to bypass the check. A verified unchanged payload can leave reported extras alone; a changed copy blocks on local edits, missing managed files or extra content. Keep managing it manually, or compare against a trusted copy, back up your local changes and move the **whole** old directory to an unused path before previewing `--fresh` from your intended source. For a foreign or dangling link, resolve ownership first and use its deployment tool. Don't move or remove the linked-to directory just to clear the installer target.
- **Legacy `.installed-from`:** automatic migration requires the recorded canonical source and a commit available in its local Git history whose tracked tree matches the installed copy. An actual update writes `.installed-from.json`; an unchanged payload does not rewrite the marker. An unavailable commit, date marker, dirty copy or extra files needs manual recovery as above.

For manual i3 adoption, keep the directory name `revenant`. With Quickshell and the relevant [dependencies](../README.md#packages) installed, add the following to the real i3 config or its modules (defaults shown; adjust if you use custom XDG paths). Use the [starter](../i3/starter/config) as the reference for optional services and key bindings.

```i3
# After your appearance rules:
include ~/.config/quickshell/revenant/i3/revenant.config
# Optional; leave out if it conflicts with your keys:
include ~/.config/quickshell/revenant/i3/revenant-keys.config

exec --no-startup-id qs -c revenant
exec --no-startup-id sh -c 'pgrep -x clipmenud >/dev/null || exec clipmenud'
```

The `exec` lines start the shell and, if installed and not already running, clipmenud at i3 startup; they are not commands to run against your current session. Save your original config first, disable conflicting bars, notification daemons and bindings yourself, and validate your edited config with i3 before the next login. Remove the additions and restore your own startup entries to undo. For tray icons and Qt colours, set `QS_ICON_THEME` and `QT_QPA_PLATFORMTHEME` in the login file your session actually sources, if wanted; these are not required to run the shell.

If a Quickshell `manifest.conf` or top-level `quickshell/shell.qml` shadows `-c revenant`, leave it in place. Use the same absolute path to the intended Revenant `shell.qml` for **both** startup and IPC. Replace the startup line above, and in your own copy of [`revenant.config`](../i3/revenant.config) replace the existing `$rev` definition. Include that copy instead of the shipped rules, before [`revenant-keys.config`](../i3/revenant-keys.config), so its default IPC bindings use the new `$rev`. Update any custom bindings that call `qs -c revenant` directly as well. For example, if the exact installed path is `/home/alex/.config/quickshell/revenant/shell.qml`:

```i3
exec --no-startup-id qs --path "/home/alex/.config/quickshell/revenant/shell.qml"
set $rev qs ipc --path "/home/alex/.config/quickshell/revenant/shell.qml" call shell
```

Substitute your actual absolute path in both lines. Replace rather than add a second startup entry. Use the same selector for startup, bindings and any IPC calls you run by hand. Quickshell matches the path literally: if you launch through a symlinked shell directory, use that same alias rather than the resolved path.

When Revenant launches the [screenshot](../scripts/screenshot/screenshot-capture.sh) or [upgrade](../scripts/system/sys-updates.sh) helper from QML, it passes `Quickshell.processId`. The `screenshotSelect` and `updatesRefresh` callbacks use that PID to target the originating instance, even if it was started from an alternate QML entry file. An explicit PID never falls back to another selector. If the originating instance exits during an upgrade, the helper can report that it could not refresh it without changing the upgrade's exit status.

Without an explicit PID (for example, a Print binding that runs the screenshot helper directly), the helpers target the exact local `shell.qml` path, preserving any shell-directory symlink alias. They do not look up the shell by name or search parent directories.

The IPC bindings need the instance started from that file to be running. To undo, restore the original i3 lines and includes from your saved config; use named lookup again only if it resolves to the intended shell.

### Opt-in i3 include hub

**Settings → Shell → Plugins → i3 Settings** can update i3 window colours only if
an existing Revenant include hub is already loaded by the running i3 session.
Neither the installer nor this switch sets up the hub. Automatic include setup
and main-config editing for colour integration are not implemented; if the hub
is missing or not loaded, approval is blocked. The starter and guided append
use the normal shipped window rules, without the old colour include.

#### Load an existing hub manually

If you already have the generated `integrations/i3/revenant.config` and
`integrations/i3/colors.config` pair for this shell installation, back up the
actual i3 config or modules you will edit. For Stow, edit the owning source,
not the symlink. Replace the direct shipped-rules include with this line after
appearance and window options and before any optional `revenant-keys.config`:

```i3
include ~/.config/revenant/integrations/i3/revenant.config
```

Use the actual settings path if `$XDG_CONFIG_HOME` differs; escape spaces with
backslashes, not quotes. The hub already includes the shipped rules, then the
managed colours. Remove any duplicate direct rules include and the legacy
`i3-colors.config` include, including in modules or globs. Keep your own keys
and startup entries. The retired built-in `i3` theme hook no longer updates
that legacy file; nothing removes it for you. If you have no generated pair,
or use a customized rules copy, keep manual integration and your own colours.
Hand-written substitutes are not accepted as managed hub files.

Validate the edited config before loading it. To load it in the i3 session
that uses that config, run this from a terminal in that session:

```sh
i3-msg reload
```

This needs `i3-msg` and running i3. It tells i3 at the session's selected IPC
socket to reread its entire config; it writes no files. To undo, turn off
**i3 Settings**, let any in-flight work finish, restore the original includes,
validate the restored config and reload again. Leave the managed files in place.

#### Approve theme changes

Turn on **i3 Settings** to check the loaded hub. If the switch is already on,
choose **Review i3 approval** when reload consent is missing or rejected.
A busy or contended write does not by itself require new approval. Check
the loaded and resolved main config, the
resolved settings directory and the managed colours path. Choose **Confirm**
to approve both publication and live reload on future theme applies, or
**Cancel** to grant nothing. Wait for Settings to save the approval, then
use **Apply** on the theme you want i3 to load. Confirmation does not apply the current palette,
edit the main config or reload i3. Opening Settings, startup, previews,
wallpaper-only changes and **Re-apply current theme** under **Plugins → Personal** do not
trigger publication or reload.

Existing valid approvals are preserved. A valid publication-only approval
still writes colours to disk without reloading until you explicitly approve
reload; an existing valid publication-and-reload approval needs no new
confirmation. Changes to the main config, included files, or resolved settings
target can invalidate an approval. Review again once the intended hub is loaded.
Turning the switch off stops new work and hides the editors, but keeps saved
approvals, includes and files. A write or reload already authorized and in
flight may finish; wait before restoring files.

An enabled executable custom hook with ID `i3` blocks integrated publication
and approval. Disable that custom hook in **Settings → Shell → Plugins → Personal**
if you want the plugin to manage colours. Other custom hooks that write i3
colours or reload i3 are not identified by their effects; resolve those yourself.

With reload approval, **Apply** writes the managed palette if needed and
reloads i3 if its loaded colours differ. For example, if a previous apply
saved the colours but i3 didn't load them, apply the same theme again. This
can reload the entire i3 config without rewriting `colors.config` or creating
a new recovery file. If the requested, on-disk and loaded colours all match,
nothing is written or reloaded.

If reload is refused or unconfirmed, the palette stays on disk and any
recovery file from publication is retained. Check the plugin status and the
`i3 automatic reload` warning in the shell log. An unconfirmed reload may
already have run; Revenant does not retry or roll it back automatically.
Validate the intended config before reloading manually.

#### Recover a colours publication

When a result reports recovery, open **Details** on **i3 Settings** in **Settings → Shell → Plugins** for the exact hidden sibling `.colors-recovery-<id>` in the resolved `integrations/i3/` directory. On success it holds the previous `colors.config`; after a confirmed rollback it holds the rejected candidate. If rollback could not be confirmed, inspect both names before deciding which one holds your work. A recovery entry is the actual displaced file, not a frozen copy: an editor still holding it open can write to it even after Publish returns. Entries are not automatically pruned, and an unchanged publish creates none. Do not include these hidden files in i3.

Turn off **i3 Settings** and wait for any in-flight write to finish. Close any editors or other writers first. Compare the reported sibling with `colors.config`; do not assume either is unchanged. To restore a known generated version, move the active file to a different unused sibling, then move the chosen recovery file to the exact `colors.config` path in the same directory. Save any hand-edited content separately; the hub will refuse to overwrite it as generated data. Check the selected i3 config again before any manual reload. Delete a recovery file only after closing writers and checking that you no longer need its contents.

#### Linked settings roots and verifier limits

For a folded Stow settings directory, review shows the resolved destination,
which may be inside your checkout. Confirm only if you trust that destination.
The include uses the logical settings path. A retargeted link requires fresh
review; linked parents are unsupported. Do not hand-edit the managed pair.

The [worker](../scripts/i3/integration.py) needs i3 with include support and
`bwrap` (Bubblewrap) with working namespace and seccomp support on x86-64 or
AArch64 Linux. It checks the running i3 peer and loaded graph against a
sandboxed parse: the hub, shipped rules and managed colours must occur once
in that order, with no active legacy colours include. A conflicting `I3SOCK`,
an i3 version without the full ordered include graph, changed files or
unsupported include substitutions can block approval or reload. The parser
cannot connect to sockets even when visible in its read-only filesystem view.

When `$XDG_RUNTIME_DIR` is set and its `i3` subdirectory is missing, the verifier needs the `--overlay-src` and `--tmp-overlay` flags from Bubblewrap 0.11 or newer. The overlay keeps runtime-relative includes visible while letting i3 initialize its log without writing to the real runtime directory. Package metadata shows that stock Debian 12 and Ubuntu 22.04/24.04 Bubblewrap packages lack those flags; that is not a runtime test of those releases. Runtime verification was done only on Ubuntu 26.10 with i3 4.25.1 and Bubblewrap 0.12.0. If the verifier cannot run, leave the existing integration in place. Bubblewrap is not an installer dependency; there is no unsandboxed fallback. Do not weaken namespace or other security settings to make the verifier pass.

## Uninstall

There is no uninstall flag. Stop only the target Revenant instance, and remove its startup and i3 includes first. In a guided append, remove from `# >>> revenant (added by install.sh) >>>` through `# <<< revenant <<<`; for a starter install, restore the prior i3 tree or set up a replacement i3 config before removing the shell. Remove only your manual additions if you integrated it by hand. Remove the `revenant environment` block only if you no longer need those defaults. Prefer targeted edits to restoring backups over newer personal changes.

Move a verified standalone managed shell copy aside until you've checked the next login. For Stow or another owner, remove the deployment through that owner instead. **Do not remove the whole `quickshell` tree, unrelated links, the source checkout, retained backups, or Revenant's separate settings and state directories as part of uninstall.** Packages, source-built tools, system services, and app palettes written by theme hooks are separate; undo only the changes you've identified and no longer need.