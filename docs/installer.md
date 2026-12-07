# Installer setup, updates and recovery

Run [`install.sh`](../install.sh) from a complete checkout as your regular user. The wizard shows the source and target paths first, then groups the review into desktop setup, shell files, system packages and desktop configuration as applicable. After applying changes, it reports the outcome, any retained backups and how to proceed.

In the terminal wizard, use the arrow keys to move, Enter to choose, and Page Up or Page Down to scroll a long review. Esc declines a confirmation or cancels desktop selection. Typed approvals and administrator authentication use the terminal's normal input. Use `--plain` for line-by-line prompts. The installer also uses those prompts on small terminals or when Python's curses module is unavailable.

## Modes, paths and approvals

| Mode | Work it can do |
|---|---|
| Default | Fresh setup when the shell target is absent. Otherwise, a managed shell-copy update and an optional review of starters for detected window managers. |
| `--fresh` | Shell copy, dependencies, and guided setup for the selected WM. |
| `--update` | Verified managed shell copy from this checkout only. |
| `--i3-starter` | Request the i3 starter for an existing shell. Also works with `--fresh`. |
| `--no-packages` | Skip system packages, repository changes and installer sudo calls. |

The code installs to `${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/revenant`. The installer uses the checkout containing the invoked script. Set absolute XDG paths and use the same config root in your X11 session. Keep the shell copy, personal settings and state in separate locations.

The wizard uses a single detected WM automatically. When both are installed it uses the confirmed active one or asks which to configure. When neither is installed on a supported distro, choose i3, BSPWM with sxhkd, or shell-only setup. The installation choices require package setup. Existing window managers are kept.

- `--dry-run` (`-n`) shows the available choices, package plan based on current metadata, and config changes it can determine without staging or validating files. It never prompts or writes. Fresh setup summarizes the shell copy by path count. Use `--update --dry-run` on a managed install for the full file list.
- `--yes` (`-y`) approves the reviewed setup and eligible starter files. An unresolved WM choice in a non-interactive run defaults to shell-only. Interactive runs still ask for an unresolved WM choice.
- Protected actions require their own approval during review, even with `--yes`. These include appending to an existing i3 config, enabling the Fedora COPR, a standalone APT refresh and creating the Debian Backports source. Explicit i3 starter replacement requires typing `replace i3` in a terminal.
- Fresh setup has a final review before package transactions and config writes. The managed updater asks separately for each optional starter. Package output goes to a private temporary log. A failed command prints an excerpt and the retained log path. Redirected output uses plain status lines.

## Exit statuses

| Status | Meaning |
|---|---|
| `0` | The approved work succeeded, or there were no changes to apply. |
| `1` | Setup failed or was incomplete. The summary identifies any successful steps. |
| `2` | Invalid arguments. |
| `3` | A safety check blocked setup, for example an active managed copy, an unsafe path, or a replacement without a terminal. |

## Packages and system changes

Fresh setup can use APT on Debian and Ubuntu, pacman on Arch, and DNF on Fedora. The wizard reviews missing shell packages, Xorg and, for a TTY login, `startx`. APT and pacman filter against local package metadata. DNF reports skipped packages after the transaction.

- **Arch:** `pacman -Syu` syncs repositories and upgrades the full system as part of an approved package transaction. See the [manual package list](wiki/Installation.md#packages) if you manage dependencies yourself.
- **Fedora:** If Quickshell 0.3+ is missing locally, the wizard can request approval for the [third-party Quickshell COPR](https://copr.fedorainfracloud.org/coprs/errornointernet/quickshell/). It applies the fallback only if Quickshell is still below 0.3 or missing after the normal package stage succeeds. If needed, it installs the DNF COPR plugin. The repository stays enabled for future updates.

`--fresh` detects an existing login manager from configured aliases and common installed services or executables. With a supported systemd setup, an available X11 session or a selected WM, and no login manager detected, Review offers LightDM and its GTK greeter. The offer requires explicit approval, including with `--yes`. Fedora uses `lightdm-gtk`, and Debian, Ubuntu and Arch use `lightdm-gtk-greeter`.

After packages and WM setup, the installer verifies the X11 session and greeter. It adds `/etc/lightdm/lightdm.conf.d/90-revenant-greeter.conf`, enables `lightdm.service`, and selects `graphical.target` for the next boot. Package scripts can start the service during installation. The setup verifies boot configuration without logging in or rebooting.

Fresh setup includes `feh` for wallpaper and `copyq` for clipboard text history, plus Firefox, Kitty, `qt5ct`, `qt6ct`, and Thunar with its packaged add-ons. The Thunar package plan covers archive and media tags, version control, Samba shares, Dropbox, removable media, and thumbnails where the distro provides the packages. Debian uses Firefox ESR. Ubuntu uses its Firefox Snap transition package.

### Qt theme setup

With i3 or BSPWM selected, fresh setup reviews an X11 Qt export in `~/.profile` on Fedora, `~/.xsessionrc` on Debian and Ubuntu, or `~/.xprofile` on Arch. Appending to a profile requires separate approval and creates a backup. The export keeps the platform theme already set by the session. Otherwise it uses `qt5ct` when available, or `qt6ct` if only that tool is installed. During X11 login, the managed block also imports the selected qtct setting into the systemd user manager for apps it starts.

On a new configuration the installer sets Fusion and the Revenant palette for both installed Qt tools, then enables Qt Theme. If you already have Revenant settings or custom qtct settings, use **Settings → Plugins → Qt Theme** to opt in. Log out and back in after setting the export. If a custom login or `startx` script bypasses your profile, put `export QT_QPA_PLATFORMTHEME=qt5ct` before it starts the window manager, or use `qt6ct` with a Qt 6-only setup.

Revenant starts a private CopyQ session for text history at shell startup. If an older WM setup starts `clipmenud`, remove that startup entry if you no longer use it. Log out and back in after upgrading if an older `xwallpaper --daemon` is still repainting the wallpaper.

### GTK3 palette switching

Fresh setup includes `xsettingsd` and installs the GTK3 base as `adw-gtk3-theme` on Fedora or `adw-gtk-theme` on Arch. On Debian or Ubuntu, use the [upstream adw-gtk3 release](https://github.com/lassekongo83/adw-gtk3/releases) and extract `adw-gtk3-dark` under `${XDG_DATA_HOME:-$HOME/.local/share}/themes`. Then follow [GTK Theme setup](../plugins/gtktheme/README.md) to generate and select the theme. The libadwaita palette can be generated independently of the GTK3 base.

### Debian 13 Backports

This best-effort option runs only in the `--fresh` package stage on Debian 13 (`trixie`). `--fresh --no-packages` and managed-copy updates leave APT sources and packages alone. If `qs` is already 0.3 or later, the installer skips this step.

The installer reuses an existing source only if it provides a `main` binary package index for the system's native architecture from `trixie-backports`. A moving alias such as `stable-backports` or `oldstable-backports` qualifies only if the installer can verify that it resolves to `trixie-backports`. Reuse leaves the source unchanged. The wizard lists the refresh and targeted install for approval. If no source qualifies but the current APT candidate is already 0.3 or later, the installer uses the normal package plan instead.

A partial source (for example, `contrib` only) or an alias that can't be verified to resolve to `trixie-backports` does not qualify for reuse. On a different mirror, such an entry can still leave the installer needing to offer a new source, which requires literal `YES`. If adding the source could conflict with a detected entry at `deb.debian.org`, the installer directs you to configure Backports manually and leaves the existing source unchanged.

If a new source is needed, the installer previews the permanent file `/etc/apt/sources.list.d/revenant-trixie-backports.sources` and its contents: official Debian `trixie-backports`, component `main`, signed with the Debian archive keyring. Creating it requires typing exactly uppercase `YES` and pressing Enter in an interactive terminal, even with `--yes`. A dry run only shows the plan; it does not prompt, write, refresh indexes or install packages. The installer won't overwrite an occupied source path or add the file under a custom APT source directory.

After approval, the installer refreshes APT indexes (not a system upgrade) and explicitly requests only `quickshell/trixie-backports`. APT may also select necessary backported dependencies. For example, an isolated Debian 13 `amd64` APT index simulation selected backported `libcpptrace1` and kept `pipewire-pulse` on stable. The remaining package bundle uses normal APT policy. Final approval applies the full reviewed plan, including any explicitly approved source change.

- **Refresh succeeds, targeted install fails:** setup reports an error and can still run the approved normal bundle, without Quickshell or a Backports target suite in that request.
- **Refresh fails:** both the Backports refresh and the standalone refresh treat any APT index error as failure. The installer skips the remaining package bundle for that run. Fix the refresh error before retrying. This does not undo earlier changes.

Quickshell readiness is checked separately with `qs --version`: a failed transaction does not make an already detected 0.3+ runtime unusable, and successful package actions alone do not establish readiness.

A source created by the installer stays enabled even if the refresh or install fails. To undo the opt-in, remove only that installer-created source with administrator privileges and refresh the configured APT indexes. This does not uninstall or downgrade anything; review APT's transaction history before undoing package changes separately. Restoring a Revenant backup does neither. See [Debian Backports instructions](https://backports.debian.org/Instructions/) for manual source management.

## i3 and BSPWM integration

For i3, fresh setup can create the [starter](../i3/starter/config) in a missing or empty config directory. It can offer a separately approved append to a simple existing config after validating it. Configs with unresolved includes, pre-existing Revenant startup, linked paths, or legacy layouts may need [manual integration](#manual-integration). Explicit `--i3-starter` can replace an existing tree with typed approval and a retained backup. The installer validates staged changes with `i3 -C` before publishing them.

On an existing managed install, the default wizard reviews each detected
WM's starter, including a WM installed after Revenant. Use
`./install.sh --dry-run` to preview the files and backup paths. In a terminal
the wizard asks before seeding a missing starter or replacing an existing
one, even with `--yes`. Identical starters are skipped. Replacing an i3 tree
requires typing `replace i3`. BSPWM's startup file and BSPWM-specific sxhkd
file each have their own confirmation and retained backup. Generic
`sxhkd/sxhkdrc` is left alone. The installer does not reload a running WM.
Use `--update` for a shell-copy-only update.

The i3 starter uses `i3-sensible-terminal` for Super+Return. Fresh setup installs Kitty, which the wrapper can find. If you bring an existing i3 config, keep your working binding or check it before login if the summary cannot resolve it. Validate manual edits with `i3 -C -c "${XDG_CONFIG_HOME:-$HOME/.config}/i3/config"`.

### BSPWM integration

For BSPWM, the wizard offers two missing files independently. The executable `bspwm/bspwmrc` sets up workspaces 1–9, window rules, and startup for sxhkd and Revenant. On two displays, workspaces 1–3 and 6–7 go on the primary display, and 4–5 and 8–9 go on the other display. The BSPWM-specific `sxhkd/bspwmrc` starter covers window, scratchpad, workspace and monitor controls, Revenant panels, audio, screenshots and session controls. Super+Return opens Kitty, Super+B Firefox and Super+E Thunar. Both files live under your XDG config root.

For an existing BSPWM setup, add the startup line to your effective `bspwmrc` and add shortcuts to your effective sxhkd configuration. If these files already start Revenant or sxhkd, keep one startup entry for each. For a default config root:

```sh
# In bspwmrc, before starting Revenant
"${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/revenant/scripts/bspwm/panel-rules.sh" --register

# In bspwmrc, inside the startup branch for a new WM session
sxhkd -c "${XDG_CONFIG_HOME:-$HOME/.config}/sxhkd/bspwmrc" &
qs -c revenant &
```

The launcher places its own X11 window. The helper floats the other transient panels, and Settings follows normal tiling. BSPWM 0.9.9 requires `xprop` and an external rule command for title matching. On Fedora, install `xprop` if it is missing. When upgrading an existing BSPWM 0.9.9 setup, remove the `*:*:revenant` and `*:*:revenant-shot` selectors from any old rule additions and removal loops in `bspwmrc`. Add the helper invocation, then log out and back in to clear the old rules. If you already use an external rule command, call the helper from that script with `"$@"` in place of `--register`.

```text
# In sxhkd/bspwmrc
# Action: Open app launcher
super + d
    qs -c revenant ipc call shell launcher
```

Use the same shell path for startup and IPC. An existing BSPWM session can use a custom config path. Check the config your session actually uses. If you start X11 from a TTY, add `exec bspwm` or `exec i3` to your own `~/.xinitrc` and use `startx`. For a graphical login, choose the relevant X11 session if it is offered.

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

Update mode compares the installed inventory against the source checkout's working tree. Review local changes and nonignored additions before applying an update. Use `--update` to request this mode explicitly and `--fresh` to set up an empty target.

If your installed shell lives under a dotfiles link, the preview shows its resolved location. To see the fresh-install wizard from that machine, give the dry run an empty temporary config root.

```sh
XDG_CONFIG_HOME="$(mktemp -d)" ./install.sh --fresh --dry-run
```

For a changed managed copy, [stop the instance using the printed target](#stop-or-restart-one-instance) before applying the update. The installer blocks if the copy is running or it can't prove it is offline. It does not stop anything and can't prevent an external relaunch. After a successful update, start Revenant yourself or log in to the configured i3 session.

### Theme integration updates

An update of a verified managed copy backs up the previous shell tree and
removes obsolete bundled theme workers or hooks from the active copy. It
leaves your app settings, generated palettes, includes and personal scripts
in place. Revenant reads valid older theme opt-ins into the template list.
See [app theme setup](../plugins/README.md). A connected i3 session reloads on palette changes. GTK3 uses
`xsettingsd` for live theme selection when both theme links are set up.
The old [Kitty helper](../scripts/theming/kitty-theme.sh) prints
setup guidance, and personal hook IDs and run order carry over.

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
| Existing BSPWM starter file replaced | `bspwm/bspwmrc.bak` or `sxhkd/bspwmrc.bak` under the XDG config directory, with numbered alternatives |
| Existing i3 directory replaced | `~/.config/i3.bak`, then `i3.1.bak`, `i3.2.bak`, etc., beside the i3 directory |

The numbered names use the first free slot; even a dangling symlink counts as occupied. A newly created path has no original to save. Unchanged copies aren't swapped or backed up. Backups are retained, not pruned. Publication of each path is atomic on a supported filesystem; fresh setup as a whole is not a transaction. If an error names a hidden sibling such as `.revenant.recovery-<hex-id>`, inspect both it and the target before moving or deleting anything: one can hold your original.

To roll back **offline**, check the exact retained path from the installer output. Move the current target to a separate unused sibling and restore the chosen backup to the **original path**. Don't nest the backup inside the current target or launch the backup under its backup name. For an i3 file append or login edit, prefer removing just the installer block if you have since made changes. For a starter replacement, keep the current i3 tree aside and restore the whole backup tree. Check the restored config before logging in again.

## Manual integration

- **In-place Git checkout or Stow:** update through the checkout or link owner. Do not replace the link or delete files through it. Explicit `--i3-starter` won't set up i3 for a linked shell target; edit your real i3 source instead.
- **Foreign or modified copy:** there is no force or adopt switch. Don't create or edit an ownership marker to bypass the check. A verified unchanged payload can leave reported extras alone; a changed copy blocks on local edits, missing managed files or extra content. Keep managing it manually, or compare against a trusted copy, back up your local changes and move the **whole** old directory to an unused path before previewing `--fresh` from your intended source. For a foreign or dangling link, resolve ownership first and use its deployment tool. Don't move or remove the linked-to directory just to clear the installer target.
- **Legacy `.installed-from`:** automatic migration requires the recorded canonical source and a commit available in its local Git history whose tracked tree matches the installed copy. An actual update writes `.installed-from.json`; an unchanged payload does not rewrite the marker. An unavailable commit, date marker, dirty copy or extra files needs manual recovery as above.

For manual i3 adoption, keep the directory name `revenant`. With Quickshell and the relevant [dependencies](wiki/Installation.md#packages) installed, add the following to the real i3 config or its modules (defaults shown; adjust if you use custom XDG paths). Use the [starter](../i3/starter/config) as the reference for optional services and key bindings.

```i3
# After your appearance rules:
include ~/.config/quickshell/revenant/i3/revenant.config
# Optional; leave out if it conflicts with your keys:
include ~/.config/quickshell/revenant/i3/revenant-keys.config

exec --no-startup-id qs -c revenant
```

The `exec` line starts the shell at i3 startup. Save your original config first, disable conflicting bars, notification daemons and bindings yourself, and validate your edited config with i3 before the next login. Remove the additions and restore your own startup entries to undo. For tray icons and Qt colours, set `QS_ICON_THEME` and `QT_QPA_PLATFORMTHEME` in the login file your session actually sources, if wanted; these are not required to run the shell.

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

In an i3 session, choose **Set up and enable** under **Settings → Shell →
Plugins → i3 Theme**. Revenant generates `integrations/i3/colors.config`,
adds its include after existing rules, validates with `i3 -C` and reloads
i3. When the active config already includes the palette, Revenant uses
that connection. To manage the include yourself, add the line shown on
the plugin card and validate and reload from i3 once.
To undo the setup, turn the template off, restore the previous include
layout and validate and reload it again. Older generated files and
recovery copies remain available for manual inspection.

## Uninstall

There is no uninstall flag. Stop only the target Revenant instance, and remove its startup and i3 includes first. In a guided append, remove from `# >>> revenant (added by install.sh) >>>` through `# <<< revenant <<<`; for a starter install, restore the prior i3 tree or set up a replacement i3 config before removing the shell. Remove only your manual additions if you integrated it by hand. For BSPWM, remove your Revenant startup line and IPC bindings before removing the shell copy. A login environment block from an earlier installer can be removed if you no longer need it. Prefer targeted edits to restoring backups over newer personal changes.

Move a verified standalone managed shell copy aside until you've checked the next login. For Stow or another owner, remove the deployment through that owner instead. **Do not remove the whole `quickshell` tree, unrelated links, the source checkout, retained backups, or Revenant's separate settings and state directories as part of uninstall.** Packages, source-built tools, system services, and app palettes written by theme hooks are separate; undo only the changes you've identified and no longer need.
