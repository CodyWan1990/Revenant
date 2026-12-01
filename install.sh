#!/usr/bin/env bash
# Guided setup and offline, managed-copy updates for the current user.
set -euo pipefail

usage() {
    printf '%s\n' \
        'Usage: ./install.sh [--fresh] [--i3-starter] [--no-packages] [-n] [-y]' \
        '       ./install.sh -h | --help' \
        '' \
        'Default: preview an update for a managed copy of this checkout.' \
        '--fresh       Guide first-time setup without resetting existing files.' \
        '--i3-starter  Set up i3 only (or choose the starter during --fresh).' \
        '--no-packages Skip system packages and downloads during --fresh.' \
        '-n, --dry-run Plan only; never write or prompt.' \
        '-y, --yes     Approve eligible actions; protected edits still ask.' \
        '' \
        'Examples:' \
        '  ./install.sh --dry-run' \
        '  ./install.sh --fresh --no-packages --dry-run' \
        '  ./install.sh --i3-starter'
}

yes=0 dry=0 packages=1 i3starter=0 fresh=0 help=0
for arg in "$@"; do
    case "$arg" in
        -y|--yes) yes=1 ;;
        -n|--dry-run) dry=1 ;;
        --no-packages) packages=0 ;;
        --i3-starter) i3starter=1 ;;
        --fresh) fresh=1 ;;
        -h|--help) help=1 ;;
        *) printf 'error: unknown option %q (see --help)\n' "$arg" >&2; exit 2 ;;
    esac
done
if (( help )); then usage; exit 0; fi

name=revenant
config="${XDG_CONFIG_HOME:-${HOME:-}/.config}"
dest="$config/quickshell/$name"
src="$(dirname -- "$(readlink -f -- "$0")")"
mode=update title=Update scope='shell files only; no system or session changes'
if (( fresh )); then
    mode=fresh title='Fresh setup' scope='guided setup; no i3 or Quickshell restart'
elif (( i3starter )); then
    mode=i3 title='i3 starter' scope='i3 config only; no reload'
fi
if (( dry )); then title+=' (dry run)'; fi
bold='' off=''
if [[ -t 1 && -z ${NO_COLOR:-} && -n ${TERM:-} && $TERM != dumb ]]; then
    bold=$'\e[1m' off=$'\e[0m'
fi
printf '%sRevenant installer%s\nMode: %s\nSource: %q\nTarget: %q\nScope: %s\n\n%sPlan%s\n' \
    "$bold" "$off" "$title" "$src" "$dest" "$scope" "$bold" "$off"

partial=0 changes=0 backups=() next='' quickshell_unverified=0
summary() {
    local code=$1 message=${2:-} kept
    if [[ -z $message ]]; then
        if (( code && changes )); then message='partial setup; see the applied and failed actions above'
        elif (( code == 3 )); then message='blocked; no approved changes applied'
        elif (( code )); then message='failed; see the action above'
        elif (( dry )); then message='no changes made (dry run)'
        elif (( changes )); then message='approved changes applied'
        else message='no changes made'; fi
    fi
    printf '\n%sSummary:%s %s\n' "$bold" "$off" "$message"
    for kept in "${backups[@]}"; do printf 'Retained %s\n' "$kept"; done
    if (( quickshell_unverified )); then
        printf 'Readiness: Revenant is not ready to run.\n'
        next='Install Quickshell 0.3 or later and confirm with qs --version before starting Revenant.'
    fi
    if [[ -n $next ]]; then printf 'Next: %s\n' "$next"; fi
    exit "$code"
}
step() { printf '\n%s%s%s\n' "$bold" "$1" "$off"; }
say() { printf '  %s\n' "$*"; }
ok() { say "$*"; }
warn() { say "note: $*"; }
fail() { say "error: $*"; partial=1; }
quote() { sed 's/^/    /'; }

ask() {
    local prompt=$1 policy=${2:-auto} reply=''
    (( ! dry )) || return 1
    if [[ $policy == auto ]] && (( yes )); then
        say 'Apply: approved by --yes'
        return 0
    fi
    if [[ ! -t 0 || ! -t 1 ]]; then
        if [[ $policy == auto ]]; then say 'skip: no interactive terminal. Use --yes to apply.'
        else say 'skip: separate interactive approval required'; fi
        return 1
    fi
    printf '  %s [y/N] ' "$prompt"
    IFS= read -r reply || return 1
    [[ $reply =~ ^([yY]|[yY][eE][sS])$ ]]
}
run() {
    local command
    printf -v command '%q ' "$@"
    if (( dry )); then say "would run: ${command% }"; return 0; fi
    say "run: ${command% }"
    if "$@" 2>&1 | quote; then
        changes=1
    else
        partial=1
        return 1
    fi
}
helper() { python3 -B "$src/scripts/install/shell-copy.py" "$1" "$src" "$dest" "$mode" "${@:2}"; }
plan_output() {
    local first=${1%%$'\n'*} line
    kind=${first%% *} token=${first#* }
    while IFS= read -r line; do
        case $line in
            'Next: '*) next=${line#Next: } ;;
            *) say "$line" ;;
        esac
    done <<< "${1#*$'\n'}"
}
apply_output() {
    local line
    while IFS= read -r line; do
        say "$line"
        if [[ $line == 'backup: '* ]]; then backups+=("$line"); fi
    done <<< "$1"
    changes=1
}

if [[ $mode != fresh ]]; then
    say 'skip: packages (not part of this mode)'
elif (( EUID == 0 )); then
    say 'blocked: run fresh setup as your regular user'
    summary 3
fi
if [[ ! -f $src/shell.qml || ! -f $src/scripts/install/shell-copy.py ]]; then
    say 'error: run install.sh from a complete Revenant checkout'
    summary 1
fi
# Python is a manual prerequisite: without it we cannot prove target safety.
if ! command -v python3 >/dev/null; then
    say 'error: install Python 3 manually, then preview again; no target verification or package actions ran'
    say 'manual: Debian/Ubuntu: sudo apt-get install python3; Fedora: sudo dnf install python3; Arch: sudo pacman -Syu python'
    summary 1
fi
if plan=$(helper plan); then
    plan_output "$plan"
else
    summary "$?"
fi
shell_kind=$kind shell_token=$token shell_approved=0
if [[ $shell_kind == stop ]]; then summary 0; fi
if [[ $shell_kind == change ]] && (( ! dry )); then
    if [[ $mode == fresh && ! -f $dest/shell.qml ]]; then
        question='Install this shell copy?'
    else
        question='Apply this shell update?'
    fi
    if ask "$question"; then shell_approved=1
    elif [[ ! -f $dest/shell.qml ]]; then summary 0; fi
fi

supported_quickshell() {
    qs_version=$(qs --version 2>/dev/null | sed -nE '1s/^[Qq]uickshell v?([0-9]+(\.[0-9]+)+).*/\1/p') &&
        [[ -n $qs_version && $(sort -V <<<"0.3"$'\n'"$qs_version" | sed -n 1p) == 0.3 ]]
}

backports_targets() {
    # Unlike the default output, this includes configured but unfetched indexes.
    # shellcheck disable=SC2016
    LC_ALL=C apt-get indextargets --no-release-info -o Dir::Cache::pkgcache= -o Dir::Cache::srcpkgcache= \
        --format '$(RELEASE) $(IDENTIFIER) $(TARGET_OF) $(COMPONENT) $(ARCHITECTURE) $(REPO_URI)'
}

setup_trixie_quickshell() {
    local targets cached_targets rechecked arch parts candidate file=/etc/apt/sources.list.d/revenant-trixie-backports.sources
    local alias_suite='(stable|oldstable)-backports'
    local suite='(trixie|stable|oldstable)-backports'
    local source='Types: deb
URIs: https://deb.debian.org/debian
Suites: trixie-backports
Components: main
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg'
    local refresh=(sudo apt-get update -q -o APT::Update::Error-Mode=any)
    local install_qs=("${mgr[@]}" quickshell/trixie-backports)
    local create=0 reuse=0

    if supported_quickshell; then
        skip_apt_quickshell=1
        return 0
    fi
    skip_apt_quickshell=1
    if [[ -n ${APT_CONFIG:-} ]] || ! arch=$(dpkg --print-architecture) ||
        [[ ! $arch =~ ^[a-z0-9][a-z0-9-]*$ ]] || ! targets=$(backports_targets); then
        fail 'Cannot verify APT sources for Debian Backports; no repository or package changes were attempted'
        return 1
    fi
    if grep -qE "^trixie-backports Packages deb main $arch " <<<"$targets"; then
        reuse=1
    elif grep -qE "^$alias_suite Packages deb main $arch " <<<"$targets"; then
        # A configured suite alias is not evidence of the codename it serves.
        # shellcheck disable=SC2016
        if ! cached_targets=$(LC_ALL=C apt-get indextargets --release-info \
            -o Dir::Cache::pkgcache= -o Dir::Cache::srcpkgcache= \
            --format '$(RELEASE) $(CODENAME)' \
            'Identifier: Packages' 'Target-Of: deb' 'Component: main' "Architecture: $arch"); then
            fail 'Cannot read cached APT release metadata for Debian Backports; no repository changes were attempted'
            return 1
        fi
        if grep -qxE "$alias_suite trixie-backports" <<<"$cached_targets"; then
            reuse=1
        fi
    fi
    if (( reuse )); then
        say 'keep: existing Debian Backports source for trixie-backports'
    else
        if ! candidate=$(LC_ALL=C apt-cache -o Dir::Cache::pkgcache= -o Dir::Cache::srcpkgcache= policy quickshell |
            sed -nE 's/^[[:space:]]*Candidate: ([^[:space:](]+)$/\1/p'); then
            fail 'Cannot read APT package policy for Quickshell; no repository changes were attempted'
            return 1
        fi
        if [[ -n $candidate ]] && dpkg --compare-versions "$candidate" ge 0.3; then
            skip_apt_quickshell=0
            say 'keep: configured APT sources already offer Quickshell 0.3 or later'
            return 0
        fi
        # A second stanza for this mirror may conflict on Signed-By or duplicate targets.
        if grep -qE "^$suite .* https?://deb\.debian\.org/debian/$" <<<"$targets"; then
            fail "Existing Debian Backports at deb.debian.org has no verified trixie-backports main binary Packages index for $arch; configure Backports manually to avoid conflicting sources"
            return 1
        fi
        if ! parts=$(apt-config shell parts Dir::Etc::sourceparts/d) ||
            [[ $parts != "parts='/etc/apt/sources.list.d/'" || -e $file || -L $file ]]; then
            fail "Cannot safely create $file (custom APT source directory or existing path); configure Backports manually"
            return 1
        fi
        create=1
        say 'warning: Debian 13 (trixie) detected. Revenant needs Quickshell 0.3 or later.'
        say "This adds a permanent APT source at $file; Debian Backports is supported on a best-effort basis."
        quote <<<"$source"
    fi
    say "plan: ${refresh[*]} (refresh indexes; does not upgrade installed packages)"
    say "plan: ${install_qs[*]} (only Quickshell is explicitly requested from Backports; APT may need backported dependencies)"
    if (( dry )); then
        if (( create )); then say 'protected: creating the source requires typing YES in an interactive terminal'; fi
        return 0
    fi
    if (( create )); then
        if [[ ! -t 0 || ! -t 1 ]]; then
            say 'skip: enabling Debian Backports requires an interactive terminal and literal YES (even with --yes)'
            return 0
        fi
        printf '  Type YES to enable Debian Backports: '
        # Read the exact terminal line; Bash read discards NUL bytes.
        if ! python3 -I -c 'import os, sys; sys.exit(os.read(0, 4096) != b"YES\n")'; then
            say 'skip: Debian Backports was not confirmed'
            return 0
        fi
        if ! rechecked=$(backports_targets) || [[ $rechecked != "$targets" ]]; then
            fail 'APT index targets changed or could not be rechecked after approval; retry fresh setup'
            return 1
        fi
        # Publish a complete file atomically; ln -T never follows or replaces an existing target.
        if ! run sudo /bin/sh -c '
            set -eu
            stage=$(mktemp -- "${1%/*}/.revenant-backports.XXXXXXXX")
            trap '\''rm -f -- "$stage"'\'' EXIT
            printf "%s\n" "$2" > "$stage"
            chmod 0644 "$stage"
            ln -T -- "$stage" "$1"
        ' revenant-backports "$file" "$source"; then
            fail "Could not create $file; APT refresh and Quickshell install were not attempted"
            return 1
        fi
        say "applied: created $file"
    elif ! ask 'Refresh APT indexes and install Quickshell from the configured Backports source?'; then
        say 'skip: Backports Quickshell transaction not approved'
        return 0
    fi
    if ! run "${refresh[@]}"; then
        fail 'APT index refresh failed; package installation was not attempted'
        if (( create )); then say "The new source remains at $file for inspection or retry."; fi
        return 1
    fi
    apt_refreshed=1
    if ! run "${install_qs[@]}"; then
        fail 'Backports Quickshell install failed; check the APT output and your configured sources'
        return 1
    fi
}

# The package implementation is deliberately reachable only from --fresh.
setup_packages=0
quickshell_hint='See https://quickshell.org for manual installation.'
if (( fresh && ! packages )); then
    say 'skip: packages (--no-packages)'
elif (( fresh )); then
    if (( ! dry )) && [[ ! -t 0 || ! -t 1 ]] && (( ! yes )); then
        say 'skip: packages need approval. Use --yes to apply.'
    else
        setup_packages=1
    fi
fi
if (( setup_packages )); then
    if recheck=$(helper plan); then
        if [[ ${recheck%%$'\n'*} != "$shell_kind $shell_token" ]]; then
            say 'blocked: shell plan changed before package setup; preview again'
            summary 3
        fi
    else
        summary "$?"
    fi
    # Read known os-release fields, never execute a fixture or login file.
    ID='' ID_LIKE='' VERSION_CODENAME=''
    os_release=${REVENANT_OS_RELEASE:-/etc/os-release}
    if [[ ! -f $os_release || ! -r $os_release ]]; then
        fail "Cannot read OS release data: $os_release"
        summary 1
    fi
    while IFS='=' read -r key value; do
        value=${value#\"}; value=${value%\"}
        if [[ $value =~ ^[a-zA-Z0-9._\ -]*$ ]]; then
            case $key in ID|ID_LIKE|VERSION_CODENAME) printf -v "$key" '%s' "$value" ;; esac
        fi
    done < "$os_release"
    step 'Packages'
    ids=" $ID $ID_LIKE "
    # Per distro: the install command, package list and bare-system options.
    # Package names a release lacks are filtered against local
    # metadata (apt, pacman) or reported by the transaction (dnf).
    # i3 (Debian/Fedora `i3`, Arch `i3-wm`) is the default window manager and
    # stays in every list, but the shell no longer needs it: without i3 it runs
    # on its 'none' backend (xrandr, loginctl from systemd) and hides i3-only UI.
    fam="" pkgs=() mgr=() xorg_pkgs=() dm_pkgs=() missing=()
    case "$ids" in
        *" debian "*|*" ubuntu "*)
            fam=apt
            mgr=(sudo apt-get install -y -q --no-remove)
            pkgs=(
                # the shell, and the programs it runs
                quickshell i3 xclip xdotool maim imagemagick xwallpaper jq x11-xserver-utils
                xinput libnotify-bin xdg-utils curl python3 python3-xlib python3-gi
                qml6-module-qt-labs-folderlistmodel qml6-module-qtquick-effects
                # network, sound, Bluetooth, power, sensors, autostart
                network-manager pipewire pipewire-pulse wireplumber pulseaudio-utils bluez rfkill
                upower brightnessctl lm-sensors cava dex
                # fonts and icons: Cascadia Code NF is the bar's default font
                fonts-cascadia-code fonts-noto-color-emoji papirus-icon-theme fontconfig
                # what the theme hooks recolour, and the tools they use
                kitty qt5ct qt6ct xsettingsd libglib2.0-bin libgtk-3-bin
                # for the optional clipmenu source build
                git build-essential libx11-dev libxfixes-dev xz-utils
            )
            # power-profiles-daemon conflicts with tlp: apt would remove it.
            dpkg -s tlp >/dev/null 2>&1 || pkgs+=(power-profiles-daemon)
            xorg_pkgs=(xserver-xorg xinit) dm_pkgs=(lightdm lightdm-gtk-greeter)
            quickshell_hint="If your release has no Quickshell 0.3, see https://quickshell.org for manual installation."
            if [[ $ID == debian && $VERSION_CODENAME == trixie ]]; then
                quickshell_hint='Debian trixie ships Quickshell 0.3 in Backports. See https://backports.debian.org/Instructions/; after opting in, run sudo apt-get update and sudo apt-get install quickshell/trixie-backports.'
            fi ;;
        *" arch "*)
            fam=pacman
            # Arch does not support partial upgrades. Install in the same transaction.
            mgr=(sudo pacman -Syu --needed --noconfirm)
            pkgs=(
                quickshell i3-wm xclip xdotool maim imagemagick xwallpaper jq xorg-xset xorg-xrandr
                xorg-xinput libnotify xdg-utils curl python python-xlib python-gobject qt6-declarative
                networkmanager pipewire pipewire-pulse wireplumber libpulse bluez bluez-utils upower
                brightnessctl lm_sensors cava dex
                ttf-cascadia-code-nerd noto-fonts-emoji papirus-icon-theme fontconfig
                kitty qt5ct qt6ct xsettingsd glib2 gtk3 adw-gtk-theme
                # Arch's clipmenu is 6.x; version 7 is built below
                git base-devel libx11 libxfixes xz
            )
            pacman -Q tlp >/dev/null 2>&1 || pkgs+=(power-profiles-daemon)
            xorg_pkgs=(xorg-server xorg-xinit) dm_pkgs=(lightdm lightdm-gtk-greeter)
            quickshell_hint="Quickshell is in Arch's extra repository: 'sudo pacman -Syu quickshell'." ;;
        *" fedora "*)
            fam=dnf
            # --skip-unavailable: a release without one of these still gets the rest.
            mgr=(sudo dnf install -y --skip-unavailable)
            pkgs=(
                quickshell i3 xclip xdotool maim ImageMagick jq xset xrandr xinput libnotify xdg-utils
                curl python3 python3-xlib python3-gobject qt6-qtdeclarative
                NetworkManager pipewire pipewire-pulseaudio wireplumber pulseaudio-utils bluez upower
                brightnessctl lm_sensors cava dex-autostart
                cascadia-code-nf-fonts google-noto-color-emoji-fonts papirus-icon-theme fontconfig
                kitty qt5ct qt6ct xsettingsd glib2 gtk3 adw-gtk3-theme
                # to build clipmenu and xwallpaper (below): Fedora packages neither
                git gcc make xz libX11-devel libXfixes-devel pixman-devel libxcb-devel xcb-util-devel
                xcb-util-image-devel libpng-devel libjpeg-turbo-devel libXpm-devel
            )
            # Fedora's power profiles come from tuned-ppd; it conflicts with tlp
            # and power-profiles-daemon, so leave either of those alone.
            rpm -q tlp >/dev/null 2>&1 || rpm -q power-profiles-daemon >/dev/null 2>&1 || pkgs+=(tuned-ppd)
            xorg_pkgs=(xorg-x11-server-Xorg xorg-x11-xinit) dm_pkgs=(lightdm lightdm-gtk)
            quickshell_hint="If Fedora's package is too old, review the optional COPR at https://copr.fedorainfracloud.org/coprs/errornointernet/quickshell/. On DNF5, install its plugin with sudo dnf install dnf5-plugins if needed. To opt in: sudo dnf copr enable errornointernet/quickshell; then sudo dnf install quickshell (or sudo dnf upgrade quickshell if already installed)." ;;
    esac

    # These are read-only probes. Never write via the fixture root.
    system_root=${REVENANT_SYSTEM_ROOT:-}
    add_dm=0
    if [[ -n $fam ]]; then
        [[ -x $system_root/usr/lib/xorg/Xorg || -x $system_root/usr/bin/Xorg || -x $system_root/usr/libexec/Xorg ]] || pkgs+=("${xorg_pkgs[@]}")
        if [[ ! -e $system_root/etc/systemd/system/display-manager.service &&
              ! -L $system_root/etc/systemd/system/display-manager.service &&
              ! -e $system_root/etc/X11/default-display-manager &&
              ! -L $system_root/etc/X11/default-display-manager ]]; then
            add_dm=1
        fi
    fi

    # Don't install a display manager by default. On some distributions its
    # maintainer scripts can switch the default or start it immediately.
    dm_approved=0
    if (( add_dm )); then
        say "optional: ${dm_pkgs[*]} (package scripts may enable or start LightDM)"
        if (( ! dry )) && ask 'Include LightDM in the package transaction?' protected; then
            pkgs+=("${dm_pkgs[@]}")
            dm_approved=1
        fi
    fi

    package_plan() {
        pending=() missing=()
        local p candidate status
        for p in "${pkgs[@]}"; do
            if (( skip_apt_quickshell )) && [[ $p == quickshell ]]; then continue; fi
            case $fam in
                apt)
                    status=$(dpkg-query -W -f='${db:Status-Status}' "$p" 2>/dev/null) || status=''
                    [[ $status == installed ]] && continue
                    candidate=$(LC_ALL=C apt-cache -o Dir::Cache::pkgcache= -o Dir::Cache::srcpkgcache= policy "$p" 2>/dev/null) || candidate=''
                    if ! grep -Eq '^[[:space:]]*Candidate: [^[:space:](]' <<<"$candidate"; then
                        missing+=("$p"); continue
                    fi ;;
                pacman)
                    pacman -Q "$p" >/dev/null 2>&1 && continue
                    if ! pacman -Si "$p" >/dev/null 2>&1; then missing+=("$p"); continue; fi ;;
                dnf) rpm -q "$p" >/dev/null 2>&1 && continue ;;
            esac
            pending+=("$p")
        done
    }
    tx_failed=0 tx_done=0 skip_apt_quickshell=0 apt_refreshed=0
    if [[ -z $fam ]]; then
        warn "Unsupported distro ($ID): install dependencies manually (see README)."
    else
        if [[ $fam == apt && $ID == debian && $VERSION_CODENAME == trixie ]]; then
            setup_trixie_quickshell || tx_failed=1
        else
            say 'keep: repository configuration; no repositories are enabled by this installer on this release'
        fi
        package_plan
        if (( ! tx_failed && ${#missing[@]} )); then
            say "not in local package metadata: ${missing[*]}"
            if [[ $fam == apt && $apt_refreshed == 0 ]]; then
                say 'optional: refresh the configured APT indexes, then recompute the install list'
                if (( dry )); then
                    say 'protected: refresh needs separate approval; install preview below uses current indexes'
                    run sudo apt-get update -q -o APT::Update::Error-Mode=any
                elif ask 'Refresh the configured APT indexes?' protected; then
                    if run sudo apt-get update -q -o APT::Update::Error-Mode=any; then
                        package_plan
                        if (( ${#missing[@]} )); then say "still unavailable: ${missing[*]}"; fi
                    else
                        fail 'APT index refresh failed; package installation was not attempted'
                        tx_failed=1
                    fi
                fi
            elif [[ $fam == pacman ]]; then
                say 'note: filtered against current sync data; if stale, run sudo pacman -Syu yourself, then preview again'
            fi
        fi
        if (( ! tx_failed && ${#pending[@]} )); then
            prompt='Install the listed packages?'
            if [[ $fam == pacman ]]; then
                say 'scope: Arch synchronizes repositories and upgrades the entire system in this transaction'
                prompt='Sync repositories, upgrade the system, and install these packages?'
            elif [[ $fam == dnf ]]; then
                say 'scope: DNF uses configured repositories and skips unavailable packages'
            fi
            if (( dry )); then
                run "${mgr[@]}" "${pending[@]}"
            else
                printf -v command '%q ' "${mgr[@]}" "${pending[@]}"
                say "plan: ${command% }"
                if ask "$prompt"; then
                    if run "${mgr[@]}" "${pending[@]}"; then
                        tx_done=1
                        say 'applied: package transaction completed'
                        if [[ $fam == dnf ]]; then
                            skipped=()
                            for p in "${pending[@]}"; do rpm -q "$p" >/dev/null 2>&1 || skipped+=("$p"); done
                            if (( ${#skipped[@]} )); then say "not installed after DNF transaction: ${skipped[*]}"; fi
                        fi
                    else
                        fail 'package transaction failed; check the package manager output for effects; shell setup can continue'
                        tx_failed=1
                    fi
                else
                    say 'skip: package transaction not approved'
                fi
            fi
        elif (( ! tx_failed )); then
            say 'skip: no installable missing packages in the current plan'
        fi
    fi

    if (( dm_approved && tx_done )); then
        say 'manual: if LightDM was installed and is your intended login screen, check its status before changing the boot target'
        say 'manual: sudo systemctl enable lightdm.service; sudo systemctl set-default graphical.target'
    fi
    say 'skip: installer does not explicitly enable or start system services (package scripts may do so)'
    say 'manual: enable Bluetooth or NetworkManager only if intended; do not enable a second network manager'

    # Each build owns only its private scratch directory. Never update or remove
    # a user's old build cache.
    build_private() (
        local build
        build=$(mktemp -d "${TMPDIR:-/tmp}/revenant-build.XXXXXXXX") || exit
        trap 'rm -rf -- "$build"' EXIT
        cd "$build" || exit
        "$@"
    )
    # Invoked indirectly by build_private.
    # shellcheck disable=SC2329
    build_clipmenu() {
        run git clone -q --depth 1 https://github.com/cdown/clipmenu clipmenu &&
            run make -s -C clipmenu && run sudo make -s -C clipmenu install
    }
    # shellcheck disable=SC2329
    build_xwallpaper() {
        run curl -fsSL -o release.tar.xz "$url" &&
            run tar -xJf release.tar.xz --strip-components=1 --no-same-owner --no-same-permissions &&
            run ./configure -q && run make -s && run sudo make -s install
    }

    # clipmenu 7 (text clipboard history): no distro packages it (Arch's is the
    # older 6.x shell script), so build it. Version 7 is a compiled program.
    clipmenud_path="$(command -v clipmenud || true)"
    clip_old=0
    [[ -n $clipmenud_path && $(head -c2 "$clipmenud_path" 2>/dev/null) == '#!' ]] && clip_old=1
    if (( tx_failed )); then
        say 'skip: source builds after a package-stage failure'
    elif [[ -n $fam ]] && { [[ -z $clipmenud_path ]] || (( clip_old )); }; then
        if (( clip_old )); then
            say "$clipmenud_path is clipmenu 6 (a shell script); the clipboard panel needs clipmenu 7."
        else
            say "clipmenu 7 (clipboard history) isn't packaged here: it is built from github.com/cdown/clipmenu."
        fi
        say 'scope: private scratch checkout; sudo make install executes upstream install rules under /usr/local'
        if (( dry )); then
            say 'protected: separate approval required; build tools are checked at apply time'
            build_clipmenu
        elif ask "Build and install clipmenu into /usr/local?" protected; then
            if ! command -v make >/dev/null || ! command -v git >/dev/null; then
                fail "Building clipmenu needs git and make: install them, then run this again."
            else
                if build_private build_clipmenu; then
                    changes=1
                    ok 'applied: clipmenu source install completed'
                else
                    fail "Building clipmenu failed (see above): the clipboard's text history needs it."
                fi
            fi
        fi
    fi

    # xwallpaper (sets the wallpaper): Fedora doesn't package it, so build the
    # release, which ships a ready configure script.
    if (( ! tx_failed )) && [[ -n $fam ]] && ! command -v xwallpaper >/dev/null; then
        release_api=https://api.github.com/repos/stoeckmann/xwallpaper/releases/latest
        say 'optional: build xwallpaper if still missing after packages (curl, jq, tar with xz, compiler and make needed)'
        say 'scope: private scratch directory; sudo make install executes upstream install rules under /usr/local'
        if (( dry )); then
            say 'protected: separate approval required; resolve the asset at apply time'
            run curl -fsSL "$release_api"
            say 'would select: the first .tar.xz asset URL with jq and validate it against the upstream release path'
            url='<upstream release URL>'
            build_xwallpaper
        elif ask "Build and install xwallpaper into /usr/local?" protected; then
            url="$(curl -fsSL "$release_api" 2>/dev/null \
                   | jq -r 'first(.assets[] | select(.name | endswith(".tar.xz")) | .browser_download_url) // empty' 2>/dev/null || true)"
            if [[ $url =~ ^https://github\.com/stoeckmann/xwallpaper/releases/download/[a-zA-Z0-9._-]+/xwallpaper-[a-zA-Z0-9._-]+\.tar\.xz$ ]] && build_private build_xwallpaper; then
                changes=1
                ok "xwallpaper installed in /usr/local/bin (${url##*/})."
            else
                fail "Building xwallpaper failed (see above): the shell can't set a wallpaper without it."
            fi
        fi
    fi

    # Never unpack a standalone archive into a personal themes directory.
    say 'skip: standalone adw-gtk3 downloads; if the distro package is unavailable, see https://github.com/lassekongo83/adw-gtk3'

    # Captured, not piped into grep -q: grep quitting early kills fc-list, and
    # pipefail would read that as "no match". "NF" is how Cascadia names its
    # Nerd Font build (the same test the shell's Settings uses).
    fonts=""
    if (( ! dry )); then fonts="$(fc-list : family 2>/dev/null || true)"; fi
    if [[ ${fonts,,} == *nerd* || $fonts =~ (^|[^[:alpha:]])NF[MP]?([^[:alpha:]]|$) ]]; then
        ok "A Nerd Font is installed (the bar's icons)."
    elif (( dry )); then
        say 'deferred: check for a Nerd Font with fc-list : family after package setup'
    else
        warn "No Nerd Font found: the bar's icons need one (e.g. Cascadia Code NF, or one from https://www.nerdfonts.com)."
    fi
fi

if (( fresh )); then
    step 'Runtime prerequisite'
    if (( dry )); then
        say 'deferred: check qs --version when applying fresh setup (requires 0.3 or later)'
    else
        if supported_quickshell; then
            ok "Quickshell $qs_version is installed."
        else
            quickshell_unverified=1
            fail "Quickshell 0.3 or later not verified (found: ${qs_version:-none}). $quickshell_hint"
        fi
    fi
fi

if (( shell_approved )); then
    if result=$(helper apply "$shell_token"); then
        apply_output "$result"
        next='Start Revenant manually when ready; no session was restarted.'
    else
        summary "$?"
    fi
fi
if [[ $mode == update ]]; then
    if (( dry )) && [[ $shell_kind == change ]]; then next='Rerun without --dry-run to review and apply.'; fi
    summary 0
fi

setup_integration() {
    local area=$1 option=$2 question=$3 output rc reply action=plan
    if (( dry )); then action=preview; fi
    if output=$(helper integration "$area" "$option" "$action"); then
        plan_output "$output"
    else
        rc=$?
        if [[ $area == i3 ]]; then
            next='See the i3 setup diagnostic above before starting Revenant from i3.'
            if (( i3starter )); then return "$rc"; fi
        fi
        if (( rc != 3 )); then partial=1; fi
        say "skip: $area setup; integrate manually"
        return 0
    fi
    if (( dry )); then
        case $kind in
            change) say 'would apply after approval' ;;
            protected) say 'protected: separate [y/N] approval required' ;;
            phrase) say 'protected: type "replace i3" in an interactive terminal to apply' ;;
        esac
        return 0
    fi
    case $kind in
        keep) return 0 ;;
        phrase)
            if [[ ! -t 0 || ! -t 1 ]]; then
                say 'blocked: replacing an existing i3 config requires an interactive terminal'
                return 3
            fi
            printf '  Type "replace i3" to replace the entire i3 directory: '
            IFS= read -r reply || reply=''
            if [[ $reply != 'replace i3' ]]; then
                say 'skip: replacement not confirmed'
                return 0
            fi ;;
        protected) ask "$question" protected || return 0 ;;
        change) ask "$question" || return 0 ;;
    esac
    if output=$(helper integration "$area" "$option" apply "$token"); then
        apply_output "$output"
        if [[ $area == i3 ]]; then next='Use the new i3 config at your next login; no reload was run.'
        elif [[ -z $next ]]; then next='Login defaults take effect at your next login.'; fi
    else
        rc=$?
        if [[ $area == i3 ]]; then
            next='See the i3 setup diagnostic above before starting Revenant from i3.'
            if (( i3starter )); then return "$rc"; fi
        fi
        partial=1
    fi
}

step 'i3 configuration'
if (( i3starter )); then i3_choice=starter; else i3_choice=guided; fi
setup_integration i3 "$i3_choice" 'Apply this i3 configuration change?' || summary "$?"
if (( fresh )); then
    step 'Login environment'
    session_scripts=(/etc/lightdm/Xsession /usr/bin/lightdm-session /usr/sbin/lightdm-session
                     /etc/X11/xinit/Xsession /etc/X11/xinit/xinitrc-common /etc/X11/Xsession)
    if compgen -G '/etc/X11/Xsession.d/*xsessionrc' >/dev/null; then
        login=.xsessionrc
    elif grep -qs 'HOME/\.xprofile' "${session_scripts[@]}"; then
        login=.xprofile
    elif grep -qs 'HOME/\.profile' "${session_scripts[@]}"; then
        login=.profile
    else
        login=.xprofile
    fi
    setup_integration login "$login" 'Append the missing login defaults?' || summary "$?"
    step 'Theme'
    # The existing runner can reload programs and start xsettingsd. It is not
    # an offline initializer; leave personal themes and the session untouched.
    say 'skip: theme hooks can affect running apps; apply a theme from Settings after login'
fi
if (( dry )) && [[ -z $next ]]; then next='Rerun without --dry-run to review and apply eligible actions.'; fi
summary "$partial"