# Installation

[Wiki home](Home.md) · [Revenant](../../README.md)

Start with the [quick install](../../README.md#install). This page covers setup choices and manual dependencies.

## Fresh install

From your checkout, run the installer as your ordinary user. Fresh setup can install packages on Debian, Ubuntu, Arch and Fedora using `sudo`.

```sh
./install.sh --dry-run
./install.sh
```

When the shell target is absent, the wizard detects i3 and BSPWM and offers a window manager to install only if neither is available. You can also install the shell alone. Review the selected packages and config changes before applying them. Use `--no-packages` if you provide dependencies yourself.

An existing target opens the managed-copy update workflow. Use `--fresh` to reopen setup, or `--update` for explicitly copy-only updates. Keep the original checkout for managed updates. If your installed copy is managed through Git or Stow, use that workflow.

Read the summary for launch steps or missing prerequisites. In the generated i3 or BSPWM starter, Super+D opens the launcher and Super+S opens Settings. See the [installer guide](../installer.md) for repository opt-ins, existing configurations, and rollback.

## Existing window manager setup

For BSPWM, follow the [BSPWM integration guide](../installer.md#bspwm-integration).

For a first install alongside your existing i3 config, use the fresh workflow
above, usually with `--no-packages`. A safe, simple i3 config can get a marked
append with separate consent. If you already use includes, a legacy i3 path,
Stow links, or custom integration, follow the [manual integration
steps](../installer.md#manual-integration). The installer doesn't remove
other bars, notification daemons or keybindings for you. Don't use
`--i3-starter` to add a few bindings: it explicitly offers to replace the
entire i3 directory if it has files.

If **Open an app** is disabled in an older starter, [add only the missing
Custom Apps module](../installer.md#add-custom-apps-to-an-existing-starter)
and keep your bindings. Do not rerun starter setup for this migration.

## Update or uninstall

From the **same source checkout** used to install the copy, after putting the
version you want in that checkout:

```sh
./install.sh --update --dry-run
./install.sh --update
```

For an actual copy change, close only the Quickshell instance using the target
copy, then preview again. Unchanged, in-place and Stow installs aren't
rewritten. See [updates and rollback](../installer.md#updates-and-rollback)
and [safe uninstall](../installer.md#uninstall).

## Packages

Use these packages for manual setup and see the [installer guide](../installer.md#packages-and-system-changes) for automated dependency installation.

- **Quickshell ≥ 0.3** (with X11 support), Python 3
- **i3 ≥ 4.20**: the default and recommended window manager, but optional.
  BSPWM supports desktops, window switching, and its theme and options plugins. With other
  window managers the `none` backend uses `xrandr` for outputs and
  `loginctl` for logout. Screenshot window snapping outside i3 uses
  EWMH through python-xlib. Package `i3`
  (Debian, Ubuntu, Fedora) / `i3-wm` (Arch)
- **NetworkManager** (Wi-Fi, connections) and **PipeWire** (volume, OSD,
  visualiser), **BlueZ** for Bluetooth
- `copyq` for text clipboard history and `feh`, `xrandr` and `xdpyinfo` for wallpaper
- `xclip`, `xdotool`, `maim`, ImageMagick, `jq`, `xset`, `notify-send` and `xdg-open`
- Python modules: python-xlib, PyGObject (`gi`)
- a **Nerd Font** (bar icons) and **Noto Color Emoji**; an icon theme for
  tray icons

| | Packages |
|---|---|
| Debian / Ubuntu | `quickshell` (Debian 13: [`quickshell/trixie-backports` if needed](../installer.md#debian-13-backports)), `xclip xdotool maim imagemagick feh copyq jq x11-xserver-utils x11-utils libnotify-bin xdg-utils network-manager pipewire-pulse python3-xlib python3-gi fonts-noto-color-emoji qml6-module-qt-labs-folderlistmodel qml6-module-qtquick-effects` |
| Arch | `quickshell xclip xdotool maim imagemagick feh copyq jq xorg-xset xorg-xrandr xorg-xdpyinfo libnotify xdg-utils networkmanager pipewire-pulse python-xlib python-gobject noto-fonts-emoji` |
| Fedora | `quickshell` (if your Fedora package is below 0.3, see [repository options](../installer.md#packages-and-system-changes)), `xclip xdotool maim ImageMagick feh copyq jq xset xrandr xdpyinfo libnotify xdg-utils NetworkManager pipewire-pulseaudio python3-xlib python3-gobject google-noto-color-emoji-fonts` |

For WM setup, install `i3` (`i3-wm` on Arch) or `bspwm` with `sxhkd`. For Touchpad, see the [X11 driver and manual package requirements](../touchpad.md#requirements-and-device-status).

Optional; each feature hides or says what's missing without them:
`cava` (audio visualiser), `brightnessctl`, `power-profiles-daemon`,
`headsetcontrol`, `dex` (`dex-autostart` package on Fedora, for XDG autostart), `flatpak` / `snap` (update counts),
a polkit agent such as polkit-gnome or lxpolkit (when the shell isn't the
agent), and `kitty` (see [Kitty theme setup](../../plugins/README.md#use-kitty-theme)).
