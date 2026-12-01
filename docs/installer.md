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
- If `xwallpaper` is missing after packages, the installer can build an approved, checksum-verified upstream release in scratch and install the compiled executable to `/usr/local/bin/xwallpaper`. Fedora's bundle includes its build tools and development libraries.
- The optional clipmenu 7 build (text history) needs Git, make and a C toolchain with X11 dependencies. Its install step runs upstream install rules with `sudo`. Neither source builds nor system package changes are rolled back by restoring a Revenant backup; undo them separately.

### GTK3 palette switching

The installer checks for both GTK3 CSS files in `adw-gtk3-dark`, looking at the user theme before the system theme when the user theme has a `gtk-3.0` directory. It keeps an existing usable base and doesn't overwrite an incomplete or linked user theme. The Arch and Fedora fresh bundles can supply `adw-gtk-theme` and `adw-gtk3-theme`, respectively. In Debian/Ubuntu fresh setup, if the base is still missing, the installer checks configured APT repositories for `adw-gtk3` then `adw-gtk3-theme`. Installing the first candidate requires separate approval. Declining it, or failing to install it, does not switch to a source build.

If neither APT candidate exists, the installer names [upstream adw-gtk3](https://github.com/lassekongo83/adw-gtk3) and previews the missing tools before asking for separate approval. If approved, it installs the listed build packages from configured APT sources. On Linux x86-64 and ARM64, if `sass` is missing it downloads a pinned Dart Sass release, checks its SHA-256, and uses it only for this build. This requires network access, but no npm, permanent Sass installation, or new APT source. On other architectures, make Dart Sass available as `sass` on `PATH` before running setup.

The build and theme copy are unprivileged. They use private scratch space and publish only `adw-gtk3-dark` under `${XDG_DATA_HOME:-$HOME/.local/share}/themes`. To undo the source install, move aside just that theme directory; APT packages are managed separately.

If you skip the offer, the build fails, or downloads are disabled, install the missing base yourself before expecting custom GTK3 colours. GTK3 can fall back to stock `Adwaita-dark` even if GTK4 colours change. Live X11 updates also need `xsettingsd` configured and running; detecting the executable is not a live recolour test. The installer does not run theme hooks. After login, apply or re-apply your theme from **Settings → Themes & wallpapers → Colours**; see [what the hooks write](../README.md#theming).

### Debian 13 Backports

This best-effort option runs only in the `--fresh` package stage on Debian 13 (`trixie`). `--fresh --no-packages` and normal updates leave APT sources and packages alone. If `qs` is already 0.3 or later, the installer skips this step.

The installer reuses an existing source only if it provides a `main` binary package index for the system's native architecture from `trixie-backports`. A moving alias such as `stable-backports` or `oldstable-backports` qualifies only if the installer can verify that it resolves to `trixie-backports`. Reuse leaves the source unchanged; `--yes` can approve the refresh and install. If no source qualifies but the current APT candidate is already 0.3 or later, the installer uses the normal package plan instead.

A partial source (for example, `contrib` only) or an alias that can't be verified to resolve to `trixie-backports` does not qualify for reuse. On a different mirror, such an entry can still leave the installer needing to offer a new source, which requires literal `YES`. If adding the source could conflict with a detected entry at `deb.debian.org`, the installer directs you to configure Backports manually and leaves the existing source unchanged.

If a new source is needed, the installer previews the permanent file `/etc/apt/sources.list.d/revenant-trixie-backports.sources` and its contents: official Debian `trixie-backports`, component `main`, signed with the Debian archive keyring. Creating it requires typing exactly uppercase `YES` and pressing Enter in an interactive terminal, even with `--yes`. A dry run only shows the plan; it does not prompt, write, refresh indexes or install packages. The installer won't overwrite an occupied source path or add the file under a custom APT source directory.

After approval, the installer refreshes APT indexes (not a system upgrade) and explicitly requests only `quickshell/trixie-backports`. APT may also select necessary backported dependencies. For example, an isolated Debian 13 `amd64` APT index simulation selected backported `libcpptrace1` and kept `pipewire-pulse` on stable. The remaining package bundle uses normal APT policy and its usual approval; approving the new source does not approve that bundle.

A source created by the installer stays enabled even if the refresh or install fails. To undo the opt-in, remove only that installer-created source with administrator privileges and refresh the configured APT indexes. This does not uninstall or downgrade anything; review APT's transaction history before undoing package changes separately. Restoring a Revenant backup does neither. See [Debian Backports instructions](https://backports.debian.org/Instructions/) for manual source management.

## i3 and login integration

With `--fresh`, a missing or empty i3 directory can get the [starter](../i3/starter/config). A simple existing config may instead get an append: window rules, default keys, the theme colour include and autostart entries for Revenant, clipmenud and xsettingsd (the latter only when configured). Configs with existing includes, detected integration or the i3 wizard marker aren't automatically appended to. Legacy `~/.i3`, links and unsupported layouts need manual integration. Conflicting keys can fail validation; don't replace the entire tree just to fix a binding.

`./install.sh --i3-starter --dry-run` previews the starter and possible Kitty offer; `./install.sh --i3-starter` applies approved changes. Use the same source checkout and XDG paths, with a usable installed shell and `i3` available for validation. An existing nonempty, different i3 tree is replaced only with the typed confirmation; the whole previous tree is retained. With `--fresh --i3-starter`, that choice applies within the larger fresh workflow. The installer checks the staged config with `i3 -C` before publication and doesn't reload i3; use the next login. Restore the [retained backup](#updates-and-rollback) to undo.

Fresh setup can add only the missing `QS_ICON_THEME` and `QT_QPA_PLATFORMTHEME` defaults to a login file chosen by probing local session scripts (`~/.xsessionrc`, `~/.xprofile` or `~/.profile`). It checks all three for existing assignments, does not source them, and syntax-checks the staged result. Changes take effect at the next login if the session sources that file. Undo by removing just the marked block or restoring the backup if there are no later edits to keep.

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
- **Wallpaper:** If `xwallpaper` is missing, setting and restoring wallpaper needs it. Use the printed distro package advice or the [upstream releases](https://github.com/stoeckmann/xwallpaper/releases); see [build prerequisites and rollback](#packages-and-system-changes).

Fresh apply checks `qs --version` for 0.3 or later; it can still publish the shell copy if that check fails, but reports it as not ready to run. Validation checks the i3 config, not whether Xorg or a login manager can start it, whether the login environment resolves the same terminal, or whether themes apply. Preview defers validation; apply does not log in, reload i3, or run theme hooks.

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

For a changed managed copy, stop the **specific** Quickshell instance whose config resolves into the printed target. If it runs in a terminal, stop it there; if a service supervises it, stop that specific service so it doesn't relaunch during the update. Check the config path and PID in the Quickshell instance list before stopping a detached process. Don't kill every `qs` process: unrelated shells may be active. The installer blocks if the copy is running or it can't prove it is offline; it does not stop anything and can't prevent an external relaunch. After a successful update, start Revenant yourself or log in to the configured i3 session. Don't start a second instance.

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
# Optional; generated when you apply a theme with the i3 hook enabled:
include ~/.config/revenant/i3-colors.config

exec --no-startup-id qs -c revenant
exec --no-startup-id sh -c 'pgrep -x clipmenud >/dev/null || exec clipmenud'
```

The `exec` lines start the shell and, if installed and not already running, clipmenud at i3 startup; they are not commands to run against your current session. Save your original config first, disable conflicting bars, notification daemons and bindings yourself, and validate your edited config with i3 before the next login. Remove the additions and restore your own startup entries to undo. For tray icons and Qt colours, set `QS_ICON_THEME` and `QT_QPA_PLATFORMTHEME` in the login file your session actually sources, if wanted; these are not required to run the shell.

If a Quickshell `manifest.conf` or top-level `quickshell/shell.qml` shadows `-c revenant`, leave it in place. Use the same absolute path to the intended Revenant `shell.qml` for **both** startup and IPC. Replace the startup line above, and in your own copy of [`revenant.config`](../i3/revenant.config) replace the existing `$rev` definition. Include that copy instead of the shipped rules, before [`revenant-keys.config`](../i3/revenant-keys.config), so its default IPC bindings use the new `$rev`. Update any custom bindings that call `qs -c revenant` directly as well. For example, if the exact installed path is `/home/alex/.config/quickshell/revenant/shell.qml`:

```i3
exec --no-startup-id qs --path "/home/alex/.config/quickshell/revenant/shell.qml"
set $rev qs ipc --path "/home/alex/.config/quickshell/revenant/shell.qml" call shell
```

Substitute your actual absolute path in both lines. Replace rather than add a second startup entry. The IPC bindings need the instance started from that file to be running. To undo, restore the original i3 lines and includes from your saved config; use named lookup again only if it resolves to the intended shell.

## Uninstall

There is no uninstall flag. Stop only the target Revenant instance, and remove its startup and i3 includes first. In a guided append, remove from `# >>> revenant (added by install.sh) >>>` through `# <<< revenant <<<`; for a starter install, restore the prior i3 tree or set up a replacement i3 config before removing the shell. Remove only your manual additions if you integrated it by hand. Remove the `revenant environment` block only if you no longer need those defaults. Prefer targeted edits to restoring backups over newer personal changes.

Move a verified standalone managed shell copy aside until you've checked the next login. For Stow or another owner, remove the deployment through that owner instead. **Do not remove the whole `quickshell` tree, unrelated links, the source checkout, retained backups, or Revenant's separate settings and state directories as part of uninstall.** Packages, source-built tools, system services, and app palettes written by theme hooks are separate; undo only the changes you've identified and no longer need.
