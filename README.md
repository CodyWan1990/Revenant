# REVENANT

```text
                  .-.
                 (o o)
                 | O |
                  \ /
        .----------+----------.
        | The One Who Returns |
        '---------------------'
```

I built Revenant because I wanted to keep my low-latency X11 gaming setup and still have a desktop that felt put together. The full-featured shells I kept finding were built for Wayland. So I made one for the setup I kept coming back to.

Revenant is a desktop shell for **X11**, built with Quickshell. It brings a bar, launcher, notifications, clipboard history, screenshot tools and themes to **i3** and **BSPWM**. It runs without a compositor.

![Revenant's app launcher and top bar in the Rose Pine theme](docs/screenshots/launcher.jpg)

[Install](#install) · [Manual setup](#manual-setup) · [Screenshots](#screenshots) · [Wiki](docs/wiki/Home.md)

> [!NOTE]
> **Built with AI.** Much of Revenant's code and documentation was written
> with AI coding assistants (Claude Code and Codex), directed, reviewed and tested by
> the author on real machines and fresh VMs. It's a personal project, offered
> as is: read what a script does before you run it, especially the installer,
> which uses `sudo`. Bug reports and fixes are welcome.

## Install

On **Debian, Ubuntu, Arch or Fedora**, start with Git, Bash and Python 3. Run these as your regular user.

```sh
git clone https://github.com/CodyWan1990/Revenant.git ~/Projects/revenant
cd ~/Projects/revenant
./install.sh --dry-run
```

When the preview looks right, run the wizard. It can install dependencies and help set up i3 or BSPWM. It also offers a shell-only setup if you already have a desktop.

```sh
./install.sh
```

Follow the final screen to start Revenant in your **X11 session**. With either starter config, **Super+D** opens the launcher and **Super+S** opens Settings.

## Manual setup

Install **Quickshell 0.3 or newer with X11 support**, Python 3 and the packages for the features you want. [Package lists by distro](docs/wiki/Installation.md#packages)

From the checkout above, link it into Quickshell's config directory. Use a free `revenant` path for this step. For an existing installation, see [updates and rollback](docs/installer.md#updates-and-rollback).

```sh
cd ~/Projects/revenant
config_root="${XDG_CONFIG_HOME:-$HOME/.config}"
mkdir -p "$config_root/quickshell"
ln -sT "$(pwd -P)" "$config_root/quickshell/revenant"
```

To try it, disable any existing bar and notification daemon, then run this in an X11 session with no Revenant instance running. Use **Ctrl+C** in the same terminal to stop it.

```sh
qs -c revenant
```

For **i3**, add these lines after your appearance rules. The second include adds shortcuts and expects your config to define `$mod` above it. Skip that include if you want to keep your own shortcuts. Adjust the paths if you set a custom `XDG_CONFIG_HOME`.

```i3
include ~/.config/quickshell/revenant/i3/revenant.config
include ~/.config/quickshell/revenant/i3/revenant-keys.config
exec --no-startup-id qs -c revenant
```

Check the config before your next login.

```sh
i3 -C -c "${XDG_CONFIG_HOME:-$HOME/.config}/i3/config"
```

For **BSPWM**, use the ready-to-paste startup and shortcut snippets in the [BSPWM guide](docs/installer.md#bspwm-integration). For custom i3 paths, Stow or path-based launches, see [manual integration](docs/installer.md#manual-integration).

## Screenshots

| Desktop and bar | Themes & wallpapers |
| --- | --- |
| [![X11 desktop with the Revenant bar](docs/screenshots/desktop.jpg)](docs/screenshots/desktop.jpg) | [![Theme gallery in Revenant Settings](docs/screenshots/settings.jpg)](docs/screenshots/settings.jpg) |

## Wiki

[Read the wiki on GitHub](https://github.com/CodyWan1990/Revenant/wiki).

- [Installation](docs/wiki/Installation.md) covers packages, updates and uninstall.
- [Using Revenant](docs/wiki/Using-Revenant.md) covers shortcuts, panels and Settings.
- [Configuration](docs/wiki/Configuration.md) covers themes, widgets and where settings are stored.
- [Development](docs/wiki/Development.md) covers the code layout, X11 behavior and local checks.

## Shoutouts

- [Noctalia](https://github.com/noctalia-dev/noctalia) for inspiring the look and feel of a cohesive desktop shell.
- [Quickshell](https://quickshell.org/) for the toolkit Revenant runs on.
- Dux Modular Shell (formerly DankMaterialShell) for the MIT-licensed code Revenant builds on. [NOTICE](NOTICE)

Revenant is released under the [MIT license](LICENSE).
