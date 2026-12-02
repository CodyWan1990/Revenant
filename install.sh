#!/usr/bin/env bash
# Guided setup and offline, managed-copy updates for the current user.
set -euo pipefail

accent='' off=''
if [[ -t 1 && -z ${NO_COLOR:-} && -n ${TERM:-} && $TERM != dumb ]]; then
    accent=$'\e[36m' off=$'\e[0m'
fi

banner() {
    local size cols
    if [[ -t 1 ]]; then
        # Read the stdout terminal, not stdin (which may be redirected).
        { size=$(stty size <&3 2>/dev/null) || size=''; } 3<&1
        cols=${size#* }
        if [[ $cols =~ ^[0-9]{1,5}$ ]] && (( 10#$cols >= 58 )); then
            printf '\n%s%s%s\n\n' "$accent" '  ####   #####  #   #  #####  #   #   ###   #   #  #####
  #   #  #      #   #  #      ##  #  #   #  ##  #    #
  ####   ####   #   #  ####   # # #  #####  # # #    #
  #  #   #       # #   #      #  ##  #   #  #  ##    #
  #   #  #####    #    #####  #   #  #   #  #   #    #' "$off"
            printf 'Revenant installer\n\n'
            return
        fi
        printf '%sRevenant installer%s\n\n' "$accent" "$off"
    else
        printf 'Revenant installer\n'
    fi
}

step() {
    if [[ -t 1 ]]; then printf '\n%s[ %s ]%s\n' "$accent" "$1" "$off"
    else printf '\n%s\n' "$1"; fi
}

usage() {
    if [[ -t 1 ]]; then banner; fi
    printf '%s\n' \
        'Usage: ./install.sh [--fresh] [--i3-starter] [--no-packages] [-n] [-y]' \
        '       ./install.sh -h | --help' \
        '' \
        'Default: preview an update for a managed copy of this checkout.'
    if [[ -t 1 ]]; then step 'Options'; fi
    printf '%s\n' \
        '--fresh       Guide first-time setup without resetting existing files.' \
        '--i3-starter  Set up the i3 starter and offer Kitty if needed (also works with --fresh).' \
        '--no-packages Skip system packages and downloads.' \
        '-n, --dry-run Plan only; never write or prompt.' \
        '-y, --yes     Approve eligible actions; protected edits still ask.'
    if [[ -t 1 ]]; then step 'Examples'; else printf '\nExamples:\n'; fi
    printf '%s\n' \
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
    mode=i3 title='i3 starter' scope='i3 config and optional Kitty; no reload'
fi
if (( dry )); then title+=' (dry run)'; fi
ID='' ID_LIKE='' VERSION_ID='' VERSION_CODENAME=''
os_release=${REVENANT_OS_RELEASE:-/etc/os-release}
if [[ -f $os_release && -r $os_release ]]; then
    while IFS='=' read -r key value; do
        value=${value#\"}; value=${value%\"}
        if [[ $value =~ ^[a-zA-Z0-9._\ -]*$ ]]; then
            case $key in ID|ID_LIKE|VERSION_ID|VERSION_CODENAME) printf -v "$key" '%s' "$value" ;; esac
        fi
    done < "$os_release"
fi
ids=" $ID $ID_LIKE "
system_root=${REVENANT_SYSTEM_ROOT:-}
i3_existing='no user i3 config detected'
for path in "$config/i3" "$HOME/.i3"; do
    if [[ -e $path || -L $path ]]; then
        printf -v i3_existing 'existing user path %q (not necessarily the active config)' "$path"
        break
    fi
done
banner
printf 'Distro: %s %s%s\nMode: %s\nSource: %q\nTarget: %q\nScope: %s\ni3: %s\n' \
    "${ID:-unknown}" "$VERSION_ID" "${VERSION_CODENAME:+ ($VERSION_CODENAME)}" \
    "$title" "$src" "$dest" "$scope" "$i3_existing"
step 'Plan'

partial=0 changes=0 backups=() next='' quickshell_unverified=0
i3_result='' i3_next='' terminal_result='' terminal_next='' gtk_result='' gtk_next=''
optional_results=()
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
    if [[ -t 1 ]]; then
        step 'Summary'
        printf '%s\n' "$message"
    else
        printf '\nSummary: %s\n' "$message"
    fi
    for kept in "${backups[@]}"; do printf 'Retained %s\n' "$kept"; done
    for kept in "$i3_result" "$i3_next" "$terminal_result" "$terminal_next" "$gtk_result" "$gtk_next" "${optional_results[@]}"; do
        if [[ -n $kept ]]; then printf '%s\n' "$kept"; fi
    done
    if (( quickshell_unverified )); then
        printf 'Readiness: Revenant is not ready to run.\n'
        next='Install Quickshell 0.3 or later and confirm with qs --version before starting Revenant.'
    fi
    if [[ -n $next ]]; then printf 'Next: %s\n' "$next"; fi
    exit "$code"
}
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

if [[ $mode == update ]]; then
    say 'skip: packages (not part of this mode)'
elif (( EUID == 0 )); then
    say 'blocked: run setup as your regular user'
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

# A failed refresh can leave mixed/stale indexes. Keep this run-wide latch
# available to separately offered APT installs, not just the ordinary bundle.
apt_refresh_failed=0
apt_refresh=(sudo apt-get update -q -o APT::Update::Error-Mode=any)
refresh_apt_indexes() {
    if run "${apt_refresh[@]}"; then
        return 0
    fi
    apt_refresh_failed=1
    fail 'APT index refresh failed; package installation was not attempted'
    return 1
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
    say "plan: ${apt_refresh[*]} (refresh indexes; does not upgrade installed packages)"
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
    if ! refresh_apt_indexes; then
        if (( create )); then say "The new source remains at $file for inspection or retry."; fi
        return 1
    fi
    apt_refreshed=1
    if ! run "${install_qs[@]}"; then
        # Keep the partial result, but the refreshed indexes are usable for a
        # separately approved ordinary bundle (still excluding Quickshell).
        fail 'Backports Quickshell install failed; check the APT output and your configured sources'
    fi
}

# The package implementation is deliberately reachable only from --fresh.
setup_packages=0
configure_lightdm=0
lightdm_boot_ready=0
dm_alias=$system_root/etc/systemd/system/display-manager.service
dm_default=$system_root/etc/X11/default-display-manager

xorg_available() {
    [[ -x $system_root/usr/lib/xorg/Xorg || -x $system_root/usr/bin/Xorg || -x $system_root/usr/libexec/Xorg ]]
}

startx_available() {
    if [[ -n $system_root ]]; then
        [[ -x $system_root/usr/bin/startx ]]
    else
        type -P startx >/dev/null
    fi
}

# The same distro mapping serves the fresh plan and manual login guidance.
xorg_pkgs=() x11_install=()
case $ids in
    *' debian '*|*' ubuntu '*) xorg_pkgs=(xserver-xorg xinit) x11_install=(sudo apt install) ;;
    *' arch '*) xorg_pkgs=(xorg-server xorg-xinit) x11_install=(sudo pacman -Syu) ;;
    *' fedora '*) xorg_pkgs=(xorg-x11-server-Xorg xorg-x11-xinit) x11_install=(sudo dnf install) ;;
esac

lightdm_is_default() {
    local unit
    unit=$(readlink -- "$dm_alias") && [[ ${unit##*/} == lightdm.service ]]
}

lightdm_allowed() {
    local chosen
    if [[ -e $dm_alias || -L $dm_alias ]]; then lightdm_is_default || return 1; fi
    if [[ -e $dm_default || -L $dm_default ]]; then
        [[ -f $dm_default ]] && chosen=$(<"$dm_default") && [[ ${chosen##*/} == lightdm ]] || return 1
    fi
}

lightdm_packages_installed() {
    local pkg
    case $fam in
        apt)
            for pkg in "${dm_pkgs[@]}"; do
                [[ $(dpkg-query -W -f='${db:Status-Status}' "$pkg" 2>/dev/null) == installed ]] || return 1
            done ;;
        pacman) pacman -Q "${dm_pkgs[@]}" >/dev/null 2>&1 ;;
        dnf) rpm -q "${dm_pkgs[@]}" >/dev/null 2>&1 ;;
        *) return 1 ;;
    esac
}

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
    step 'Packages'
    # Per distro: the install command, package list and bare-system options.
    # Package names a release lacks are filtered against local
    # metadata (apt, pacman) or reported by the transaction (dnf).
    # i3 (Debian/Fedora `i3`, Arch `i3-wm`) is the default window manager and
    # stays in every list, but the shell no longer needs it: without i3 it runs
    # on its 'none' backend (xrandr, loginctl from systemd) and hides i3-only UI.
    fam="" pkgs=() mgr=() dm_pkgs=() missing=()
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
            )
            clip_deps=(git build-essential libx11-dev libxfixes-dev)
            wall_deps=(build-essential pkg-config tar xz-utils libpixman-1-dev libxcb-image0-dev
                       libxcb-util-dev libxcb-randr0-dev libjpeg-dev libpng-dev libxpm-dev libseccomp-dev)
            # power-profiles-daemon conflicts with tlp: apt would remove it.
            dpkg -s tlp >/dev/null 2>&1 || pkgs+=(power-profiles-daemon)
            dm_pkgs=(lightdm lightdm-gtk-greeter)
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
            )
            clip_deps=(git gcc make libx11 libxfixes)
            wall_deps=(gcc make pkgconf tar xz pixman libxcb xcb-util xcb-util-image
                       libjpeg-turbo libpng libxpm libseccomp)
            pacman -Q tlp >/dev/null 2>&1 || pkgs+=(power-profiles-daemon)
            dm_pkgs=(lightdm lightdm-gtk-greeter)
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
            )
            clip_deps=(git gcc make libX11-devel libXfixes-devel)
            wall_deps=(gcc make pkgconf-pkg-config tar xz pixman-devel libxcb-devel xcb-util-devel
                       xcb-util-image-devel libjpeg-turbo-devel libpng-devel libXpm-devel libseccomp-devel)
            # Fedora's power profiles come from tuned-ppd; it conflicts with tlp
            # and power-profiles-daemon, so leave either of those alone.
            rpm -q tlp >/dev/null 2>&1 || rpm -q power-profiles-daemon >/dev/null 2>&1 || pkgs+=(tuned-ppd)
            dm_pkgs=(lightdm lightdm-gtk)
            quickshell_hint="If Fedora's package is too old, review the optional COPR at https://copr.fedorainfracloud.org/coprs/errornointernet/quickshell/. On DNF5, install its plugin with sudo dnf install dnf5-plugins if needed. To opt in: sudo dnf copr enable errornointernet/quickshell; then sudo dnf install quickshell (or sudo dnf upgrade quickshell if already installed)." ;;
    esac

    # These are read-only probes. Never write via the fixture root.
    add_dm=0
    if [[ -n $fam ]]; then
        xorg_available || pkgs+=("${xorg_pkgs[0]}")
        startx_available || pkgs+=("${xorg_pkgs[1]}")
        if lightdm_allowed; then
            add_dm=1
        else
            say 'keep: existing display manager; LightDM setup not offered'
        fi
    fi

    # Don't install a display manager by default. On some distributions its
    # maintainer scripts can switch the default or start it immediately.
    dm_approved=0
    if (( add_dm )); then
        say "optional: ${dm_pkgs[*]} (package scripts may enable or start LightDM)"
        say 'scope: after i3 validation, enable lightdm.service and set graphical.target; no explicit start or reboot'
        if (( ! dry )) && ask 'Install and configure LightDM for graphical login on next boot?' protected; then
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
    tx_failed=0 skip_apt_quickshell=0 apt_refreshed=0
    if [[ -z $fam ]]; then
        warn "Unsupported distro ($ID): install dependencies manually (see README)."
    else
        if [[ $fam == apt && $ID == debian && $VERSION_CODENAME == trixie ]]; then
            setup_trixie_quickshell || tx_failed=1
        elif [[ $fam != dnf ]]; then
            say 'keep: repository configuration; no repositories are enabled by this installer on this release'
        fi
        package_plan
        if (( ! tx_failed && ${#missing[@]} )); then
            say "not in local package metadata: ${missing[*]}"
            if [[ $fam == apt && $apt_refreshed == 0 ]]; then
                say 'optional: refresh the configured APT indexes, then recompute the install list'
                if (( dry )); then
                    say 'protected: refresh needs separate approval; install preview below uses current indexes'
                    run "${apt_refresh[@]}"
                elif ask 'Refresh the configured APT indexes?' protected; then
                    if refresh_apt_indexes; then
                        package_plan
                        if (( ${#missing[@]} )); then say "still unavailable: ${missing[*]}"; fi
                    else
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

    if [[ $fam == dnf ]]; then
        copr_project=errornointernet/quickshell
        copr_id=copr:copr.fedorainfracloud.org:errornointernet:quickshell
        if (( dry )); then
            say "would offer https://copr.fedorainfracloud.org/coprs/$copr_project/ if Quickshell 0.3+ is still missing after the normal package transaction"
        elif (( ! tx_failed )) && ! supported_quickshell; then
            say "Quickshell 0.3+ is unavailable locally; fallback: https://copr.fedorainfracloud.org/coprs/$copr_project/ (third-party repository)"
            say 'scope: enable the COPR if needed (install dnf5-plugins or dnf-plugins-core from configured repos if necessary), then install or upgrade only Quickshell'
            if ask 'Use the Quickshell COPR?' protected; then
                copr_failed=0
                if ! LC_ALL=C dnf --cacheonly repolist --enabled 2>/dev/null | awk -v id="$copr_id" '$1 == id { found=1 } END {exit !found}'; then
                    if ! dnf copr --help >/dev/null 2>&1; then
                        copr_plugin=dnf-plugins-core
                        if LC_ALL=C dnf --version 2>/dev/null | grep '^libdnf5 version' >/dev/null; then copr_plugin=dnf5-plugins; fi
                        run sudo dnf install -y "$copr_plugin" || copr_failed=1
                    fi
                    if (( ! copr_failed )); then
                        run sudo dnf -y copr enable "$copr_project" || copr_failed=1
                    fi
                fi
                if (( ! copr_failed )); then
                    qs_action=install
                    if rpm -q quickshell >/dev/null 2>&1; then qs_action=upgrade; fi
                    run sudo dnf "$qs_action" -y quickshell || copr_failed=1
                fi
                if (( copr_failed )); then fail 'Quickshell COPR setup failed; check the DNF output above'; fi
            fi
        fi
    fi

    if (( dm_approved && ! tx_failed )); then
        configure_lightdm=1
    elif (( add_dm && ! dry )); then
        optional_results+=('LightDM: setup not approved or the package stage failed. Rerun ./install.sh --fresh to configure it, or use an existing X11 login method.')
    fi
    say 'skip: no services will be started explicitly (package scripts may do so)'
    say 'manual: enable Bluetooth or NetworkManager only if intended; do not enable a second network manager'

    approve_source_build() {
        local build=$1 command pkgs pending missing manager=("${mgr[@]}")
        shift
        pkgs=("$@")
        # Do not let this scoped plan alter the ordinary bundle's arrays.
        if [[ $fam == apt ]] && (( apt_refresh_failed )); then return 1; fi
        package_plan
        [[ $fam != dnf ]] || manager=(sudo dnf install -y)
        if (( ${#missing[@]} )); then
            say "skip: $build build prerequisites unavailable in local metadata: ${missing[*]}"
            return 1
        fi
        if (( ${#pending[@]} )); then
            [[ $fam != pacman ]] || say 'scope: Arch synchronizes repositories and upgrades the entire system in this transaction'
            printf -v command '%q ' "${manager[@]}" "${pending[@]}"
            say "plan ($build prerequisites): ${command% }"
        else
            say "plan ($build prerequisites): no package transaction needed"
        fi
        if (( dry )); then
            say 'protected: separate approval required'
            return 0
        fi
        ask "Build and install $build into /usr/local?" protected || return 1
        if (( ${#pending[@]} )) && ! run "${manager[@]}" "${pending[@]}"; then
            fail "$build prerequisite transaction failed; source was not downloaded"
            return 1
        fi
    }

    # Each build owns only its private scratch directory. Never update or remove
    # a user's old build cache.
    build_private() (
        local build
        build=$(mktemp -d "${TMPDIR:-/tmp}/revenant-build.XXXXXXXX") || exit
        trap 'rm -rf -- "$build"' EXIT
        cd "$build" || exit
        "$@"
    )
    # Upstream develop snapshot, CLIPMENU_VERSION=7 (no upstream v7 tag).
    clip_revision=0216a931f3233588835408678505d44a6b12716a
    publish_source_stage() {
        # No root shell or root access to the checkout/stage. Read all files
        # into memory before the first privileged copy. Only immutable bytes
        # cross via stdin, even if a stage path changes while sudo prompts.
        python3 -I -S - "$1" <<'PY'
import os
from pathlib import PurePosixPath
import stat
import subprocess
import sys

# One static layout for both processes; no destination or mode comes from stdin.
layout = '''
LIMIT = 8 * 1024 * 1024


def source_outputs(build):
    if build == 'clipmenu':
        bins = ('clipctl', 'clipdel', 'clipdelmenu', 'clipmenu', 'clipmenud', 'clipserve')
        outputs = {f'bin/{name}': 0o755 for name in bins}
        outputs.update({f'share/man/man1/{name}.1': 0o644 for name in bins})
        outputs.update({'share/man/man5/clipmenu.conf.5': 0o644,
                        'lib/systemd/user/clipmenud.service': 0o644})
    elif build == 'xwallpaper':
        outputs = {'bin/xwallpaper': 0o755}
    else:
        raise ValueError('unknown source build')
    return {'usr/local/' + path: mode for path, mode in outputs.items()}
'''
exec(layout)
outputs = source_outputs(sys.argv[1])
parents = {str(parent) for path in outputs for parent in PurePosixPath(path).parents}
snapshot = {}


def raise_walk_error(error):
    raise error


try:
    root_fd = os.open('stage', os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        for folder, dirs, files, fd in os.fwalk('.', dir_fd=root_fd, onerror=raise_walk_error):
            for name in dirs:
                path = str(PurePosixPath(folder, name))
                if path not in parents or not stat.S_ISDIR(os.lstat(name, dir_fd=fd).st_mode):
                    raise ValueError(f'unexpected or linked directory: {path}')
            for name in files:
                path = str(PurePosixPath(folder, name))
                if path not in outputs:
                    raise ValueError(f'unexpected artifact: {path}')
                handle = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=fd)
                with os.fdopen(handle, 'rb') as artifact:
                    before = os.fstat(handle)
                    if not stat.S_ISREG(before.st_mode) or before.st_nlink != 1 or not 0 < before.st_size <= LIMIT:
                        raise ValueError(f'not a nonempty, single-link regular artifact: {path}')
                    data = artifact.read(LIMIT + 1)
                    after = os.fstat(handle)
                    if (len(data) != before.st_size or before.st_ctime_ns != after.st_ctime_ns
                            or before.st_mtime_ns != after.st_mtime_ns or after.st_nlink != 1):
                        raise ValueError(f'artifact changed while reading: {path}')
                    snapshot[path] = data
    finally:
        os.close(root_fd)
    if outputs.keys() != snapshot.keys():
        raise ValueError(f'missing artifacts: {", ".join(sorted(outputs.keys() - snapshot.keys()))}')
except (OSError, ValueError) as error:
    sys.exit(f'error: invalid source stage: {error}')

# Pass only this fixed code as an argument to the system interpreter. The
# length-prefixed bytes arrive on stdin, never as files, paths or Python code.
publisher = layout + '''
from contextlib import ExitStack
import os
import secrets
import sys

outputs = source_outputs(sys.argv[1])
flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW


def trusted(fd, path):
    info = os.fstat(fd)
    if info.st_uid != 0 or info.st_mode & 0o022:
        raise ValueError(f'untrusted destination directory: {path}')


def publish():
    data = {}
    for path in outputs:
        size = int.from_bytes(sys.stdin.buffer.read(4), 'big')
        if not 0 < size <= LIMIT:
            raise ValueError(f'invalid artifact size: {path}')
        data[path] = sys.stdin.buffer.read(size)
        if len(data[path]) != size:
            raise ValueError(f'truncated artifact: {path}')
    if sys.stdin.buffer.read(1):
        raise ValueError('unexpected trailing artifact bytes')

    with ExitStack() as stack:
        root = os.open('/', flags)
        stack.callback(os.close, root)
        trusted(root, '/')
        dirs = {(): root}
        os.umask(0o022)
        # Resolve and retain every parent before publishing any file. Even
        # root-owned symlinks are rejected; nothing is reopened by full path.
        for path in outputs:
            parts = tuple(path.split('/')[:-1])
            for depth, name in enumerate(parts, 1):
                key = parts[:depth]
                if key in dirs:
                    continue
                parent = dirs[key[:-1]]
                try:
                    fd = os.open(name, flags, dir_fd=parent)
                except FileNotFoundError:
                    if depth == 1:  # Do not create /usr itself.
                        raise
                    os.mkdir(name, 0o755, dir_fd=parent)
                    fd = os.open(name, flags, dir_fd=parent)
                stack.callback(os.close, fd)
                trusted(fd, '/' + '/'.join(key))
                dirs[key] = fd

        for path, mode in outputs.items():
            *parts, name = path.split('/')
            parent = dirs[tuple(parts)]
            temp = '.revenant-' + secrets.token_hex(16)
            fd = os.open(temp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW,
                         0o600, dir_fd=parent)
            try:
                with os.fdopen(fd, 'wb') as artifact:
                    artifact.write(data[path])
                    artifact.flush()
                    os.fchmod(fd, mode)
                # Replace the directory entry, never follow a final link.
                os.replace(temp, name, src_dir_fd=parent, dst_dir_fd=parent)
            finally:
                try:
                    os.unlink(temp, dir_fd=parent)
                except FileNotFoundError:
                    pass


try:
    publish()
except (OSError, ValueError) as error:
    sys.exit(f'error: {error}')
'''
payload = b''.join(len(snapshot[path]).to_bytes(4, 'big') + snapshot[path] for path in outputs)
try:
    status = subprocess.run(['sudo', '/usr/bin/python3', '-I', '-S', '-c', publisher, sys.argv[1]],
                            input=payload, cwd='/').returncode
    if status:
        raise OSError(f'publisher exited with status {status}')
except OSError as error:
    sys.exit(f'error: publication failed for {sys.argv[1]}; earlier files may have been copied: {error}')
PY
    }
    # Invoked indirectly by build_private.
    # shellcheck disable=SC2329
    build_clipmenu() {
        run git init -q clipmenu &&
            run git -C clipmenu fetch -q --depth 1 https://github.com/cdown/clipmenu.git "$clip_revision" &&
            run git -C clipmenu checkout -q --detach FETCH_HEAD || return 1
        if (( ! dry )) && [[ $(git -C clipmenu rev-parse --verify HEAD) != "$clip_revision" ]]; then
            say 'error: Clipmenu checkout revision mismatch'
            return 1
        fi
        # The pinned Makefile expands DESTDIR unquoted in its install recipe.
        run make -s -C clipmenu PREFIX=/usr/local DESTDIR=../stage install || return 1
        if (( ! dry )); then publish_source_stage clipmenu; fi
    }
    # shellcheck disable=SC2329
    build_xwallpaper() {
        run curl -q -fsSL --proto '=https' --proto-redir '=https' --max-time 120 -o release.tar.xz "$url" || return 1
        if (( ! dry )) && ! sha256sum --check --status <<< 'bd1bae9d5d3a06b0ae9b7581f37acb18adb72d7a26ed0566c565b3ef2a9fb1d8  release.tar.xz'; then
            say 'error: xwallpaper release checksum verification failed'
            return 1
        fi
        run tar -xJf release.tar.xz --strip-components=1 --no-same-owner --no-same-permissions &&
            run ./configure --prefix=/usr/local && run make -s &&
            run mkdir -p stage/usr/local/bin && run mv -T -- xwallpaper stage/usr/local/bin/xwallpaper || return 1
        if (( ! dry )); then publish_source_stage xwallpaper; fi
    }

    # clipmenu 7 (text clipboard history): no distro packages it (Arch's is the
    # older 6.x shell script), so build it. Version 7 is a compiled program.
    clipmenud_path="$(command -v clipmenud || true)"
    clip_old=0
    [[ -n $clipmenud_path && $(head -c2 "$clipmenud_path" 2>/dev/null) == '#!' ]] && clip_old=1
    if (( tx_failed || apt_refresh_failed )); then
        say 'skip: source builds after a package-stage failure'
    elif [[ -n $fam ]] && { [[ -z $clipmenud_path ]] || (( clip_old )); }; then
        if (( clip_old )); then
            say "$clipmenud_path is clipmenu 6 (a shell script); the clipboard panel needs clipmenu 7."
        else
            say "clipmenu 7 (clipboard history) isn't packaged here: it is built from github.com/cdown/clipmenu."
        fi
        say "scope: unprivileged private checkout and staged install at Clipmenu revision $clip_revision; copy only the reviewed binaries, man pages and user unit into /usr/local"
        if approve_source_build clipmenu "${clip_deps[@]}"; then
            if (( dry )); then
                build_clipmenu
            elif build_private build_clipmenu; then
                changes=1
                ok 'applied: clipmenu source install completed'
            else
                fail "Building clipmenu failed (see above): the clipboard's text history needs it."
            fi
        fi
    fi

    # xwallpaper (sets the wallpaper): Fedora doesn't package it, so build the
    # release, which ships a ready configure script.
    if (( ! tx_failed && ! apt_refresh_failed )) && [[ -n $fam ]] && ! command -v xwallpaper >/dev/null; then
        url=https://github.com/stoeckmann/xwallpaper/releases/download/v0.7.6/xwallpaper-0.7.6.tar.xz
        say "optional: build missing xwallpaper from $url"
        say 'scope: verify SHA-256 and build in private scratch; copy the built binary to /usr/local/bin with sudo'
        command -v curl >/dev/null || wall_deps+=(curl)
        if approve_source_build xwallpaper "${wall_deps[@]}"; then
            if (( dry )); then
                build_xwallpaper
            elif build_private build_xwallpaper; then
                changes=1
                ok "xwallpaper installed in /usr/local/bin (${url##*/})."
            else
                fail "Building xwallpaper failed (see above): the shell can't set a wallpaper without it."
            fi
        fi
    fi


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

check_optional_features() {
    local clip wallpaper_next scope=''
    if (( ! packages )); then
        scope='; package installs and downloads disabled (--no-packages)'
        optional_results+=('Other optional session dependencies were not installed or audited; see the Packages section of README.md for your distro before enabling the corresponding features.')
    elif (( ! setup_packages )); then
        scope='; general package setup skipped'
    elif (( tx_failed )); then
        scope='; package stage failed'
    fi
    clip=$(command -v clipmenud || true)
    if [[ -z $clip || $(head -c2 "$clip" 2>/dev/null) == '#!' ]]; then
        optional_results+=("Clipboard text history: clipmenu 7 not detected$scope. Follow https://github.com/cdown/clipmenu to build and install v7, then start its clipmenud at the next X11 login.")
    fi
    if ! command -v xwallpaper >/dev/null; then
        case $ids in
            *' debian '*|*' ubuntu '*) wallpaper_next='sudo apt install xwallpaper' ;;
            *' arch '*) wallpaper_next='sudo pacman -Syu xwallpaper' ;;
            *) wallpaper_next='Build and install from https://github.com/stoeckmann/xwallpaper/releases' ;;
        esac
        optional_results+=("Wallpaper: setting and restoring wallpapers needs xwallpaper$scope. $wallpaper_next")
    fi
}

theme_url=https://github.com/lassekongo83/adw-gtk3
sass_release=https://github.com/sass/dart-sass/releases/download/1.97.3

gtk_build_packages() {
    local version
    build_pkgs=()
    command -v git >/dev/null || build_pkgs+=(git)
    if ! version=$(meson --version 2>/dev/null) ||
        [[ ! $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || $(printf '%s\n' 1.3.2 "$version" | sort -V | sed -n 1p) != 1.3.2 ]]; then
        build_pkgs+=(meson)
    fi
    command -v ninja >/dev/null || build_pkgs+=(ninja-build)
    if ! command -v sass >/dev/null; then
        command -v curl >/dev/null || build_pkgs+=(curl)
        command -v tar >/dev/null || build_pkgs+=(tar)
    fi
}

# Invoked only after separate approval and inside the private build directory.
# shellcheck disable=SC2329
build_adw_gtk3() {
    if [[ -n $sass_archive ]]; then
        run curl -q --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
            --max-time 120 --output dart-sass.tar.gz "$sass_archive" || return 1
        if ! sha256sum --check --status <<<"$sass_digest  dart-sass.tar.gz"; then
            say 'error: Dart Sass checksum verification failed; archive was not extracted'
            return 1
        fi
        run tar -xzf dart-sass.tar.gz --no-same-owner --no-same-permissions || return 1
        [[ -x $PWD/dart-sass/sass ]] || return 1
        export PATH="$PWD/dart-sass:$PATH"
    fi
    run git clone -q --depth 1 "$theme_url" adw-gtk3 &&
    run meson setup build adw-gtk3 --prefix=/usr --datadir=share --wrap-mode=nodownload &&
    run meson install -C build --destdir "$PWD/stage" &&
    helper theme "$PWD/stage/usr/share/themes/adw-gtk3-dark"
}

check_gtk3() {
    local themes="${XDG_DATA_HOME:-$HOME/.local/share}/themes" theme system base pkg policy
    local sass_arch='' sass_archive='' sass_digest='' build_pkgs=()
    local reason='' next_theme="Install adw-gtk3-dark from your distro or follow $theme_url; then re-apply your theme in Settings → Themes & wallpapers → Colours."
    theme=$themes/adw-gtk3-dark
    system=$system_root/usr/share/themes/adw-gtk3-dark
    base=$system
    # Match the hook's user-before-system lookup, but verify both CSS inputs.
    if [[ -d $theme/gtk-3.0 ]]; then base=$theme; fi
    if [[ -s $base/gtk-3.0/gtk.css && -s $base/gtk-3.0/gtk-dark.css ]]; then
        gtk_result="GTK3 palette switching: found and kept the dark base theme at $base."
    elif (( dry )); then
        gtk_result='GTK3 palette switching: dark base theme not detected; readiness deferred.'
        if (( setup_packages )) && [[ $fam == apt ]]; then
            say "would check configured APT repositories first, then offer $theme_url and any missing build tools if no candidate exists (separate approval)"
        fi
    elif (( ! packages )); then reason='packages and downloads disabled (--no-packages)'
    elif (( ! fresh )); then reason='theme installation is not part of i3-only setup'
    elif [[ -e $theme || -L $theme ]]; then
        reason="preserved existing path $theme; its GTK3 CSS is incomplete or missing"
        next_theme="Inspect $theme and move it aside only if you want to replace it; then rerun fresh setup or install the base theme manually."
    elif (( ! setup_packages )); then reason='package setup not approved'
    elif [[ $fam != apt ]]; then reason='dark base theme not detected after package setup'
    elif (( apt_refresh_failed )); then reason='APT index refresh failed; theme setup skipped'
    elif (( tx_failed )); then reason='package stage failed; theme setup skipped'
    else
        for pkg in adw-gtk3 adw-gtk3-theme; do
            if ! policy=$(LC_ALL=C apt-cache -o Dir::Cache::pkgcache= -o Dir::Cache::srcpkgcache= policy "$pkg"); then
                reason='could not read APT candidate metadata; source setup skipped'
                break
            fi
            if grep -Eq '^[[:space:]]*Candidate: [^[:space:](]' <<<"$policy"; then
                say "GTK3 palette base: $pkg from configured APT repositories."
                next_theme="Run sudo apt install $pkg, then re-apply your Revenant theme in Settings."
                if ask "Install $pkg for GTK3 palette switching?" protected; then
                    if run "${mgr[@]}" "$pkg"; then
                        if [[ -s $system/gtk-3.0/gtk.css && -s $system/gtk-3.0/gtk-dark.css ]]; then
                            gtk_result="GTK3 palette switching: installed $pkg; dark base found at $system."
                        else
                            reason="$pkg transaction completed but the system dark base CSS was not found"
                            next_theme="Check dpkg -L $pkg for adw-gtk3-dark/gtk-3.0; if missing, install the dark base theme manually from $theme_url."
                        fi
                    else reason="$pkg installation failed"; fi
                else reason="$pkg installation not approved"; fi
                break
            fi
        done
        if [[ -z $reason && -z $gtk_result ]]; then
            say "APT has no candidate for the dark base; source: $theme_url"
            say "Build in private scratch and install only adw-gtk3-dark to $themes (no new APT source)."
            next_theme='Install Git, Meson 1.3.2+ and Ninja (Debian/Ubuntu: sudo apt install git meson ninja-build), put Dart Sass on PATH as sass (https://sass-lang.com/install/), then rerun ./install.sh --fresh.'
            if ! command -v sass >/dev/null; then
                case $(uname -m) in
                    x86_64) sass_arch=x64; sass_digest=049bb0a0171a776b82cbd1b0a644e43fbeafe8a67e851c077e2f0d1da6f28a86 ;;
                    aarch64) sass_arch=arm64; sass_digest=bcf342ebf1fcaa7e2132b9494724074217bc34eda83cd541d6bdab973c36285d ;;
                    *) reason='no bundled Dart Sass download for this architecture' ;;
                esac
                if [[ -n $sass_arch ]]; then
                    sass_archive="$sass_release/dart-sass-1.97.3-linux-$sass_arch.tar.gz"
                    say "Dart Sass not found: download $sass_archive, verify its SHA-256, and use it only in scratch."
                fi
            fi
            if [[ -z $reason ]]; then
                gtk_build_packages
                if (( ${#build_pkgs[@]} )); then
                    say "Missing build tools from configured APT repositories: ${mgr[*]} ${build_pkgs[*]}"
                fi
            fi
            if [[ -n $reason ]]; then
                say "skip: $reason"
            elif ask 'Provision any listed build tools and install the user base theme for GTK3 palette switching?' protected; then
                if (( ${#build_pkgs[@]} )) && ! run "${mgr[@]}" "${build_pkgs[@]}"; then
                    reason='APT could not install the build tools'
                fi
                gtk_build_packages
                if [[ -n $reason || ${#build_pkgs[@]} != 0 ]]; then
                    reason=${reason:-"build prerequisites still unavailable: ${build_pkgs[*]} (Meson must be at least 1.3.2)"}
                    fail "$reason; GTK3 theme build was not attempted"
                elif build_private build_adw_gtk3; then
                    changes=1
                    gtk_result="GTK3 palette switching: installed the user dark base theme at $theme."
                else
                    fail 'Building or publishing the dark base theme failed; see the build output.'
                    reason='source install failed'
                fi
            else
                reason='upstream build not approved'
                next_theme='Rerun ./install.sh --fresh and approve the GTK3 base theme step, or install the base theme manually.'
            fi
        fi
    fi
    if [[ -n $reason ]]; then
        gtk_result="GTK3 palette switching: dark base theme needed ($reason)."
        gtk_next="GTK3 next: $next_theme"
    fi
    if (( ! dry )) && ! command -v xsettingsd >/dev/null; then
        gtk_result+=' xsettingsd not detected; live X11 theme updates are not verified.'
        case $ids in
            *' debian '*|*' ubuntu '*) gtk_next+=" Install the X11 settings daemon with: sudo apt install xsettingsd." ;;
            *' arch '*) gtk_next+=" Install the X11 settings daemon with: sudo pacman -Syu xsettingsd." ;;
            *' fedora '*) gtk_next+=" Install the X11 settings daemon with: sudo dnf install xsettingsd." ;;
        esac
    fi
}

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
        keep)
            if [[ $area == i3 && ( $output == *'keep: i3 starter unchanged'* ||
                                  $output == *'keep: existing i3 starter and bindings'* ) ]]; then
                i3_result='i3: existing starter preserved'
            fi
            return 0 ;;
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
        if [[ $area == i3 ]]; then
            i3_result='i3: config installed and validated with i3 -C; not activated'
            next='Use the new i3 config at your next login; no reload was run.'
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

check_terminal() {
    local status reason manual binding_absent=0 installed_kitty=0
    local manager=()
    case $ids in
        *' debian '*|*' ubuntu '*) manual='sudo apt install kitty'; manager=(sudo apt-get install -y -q --no-remove kitty) ;;
        *' arch '*) manual='sudo pacman -Syu kitty'; manager=(sudo pacman -Syu --needed --noconfirm kitty) ;;
        *' fedora '*) manual='sudo dnf install kitty'; manager=(sudo dnf install -y kitty) ;;
        *) manual='Install Kitty using your distro package manager' ;;
    esac
    if (( dry )); then
        terminal_result='Open terminal: will check the resulting i3 binding on apply.'
        if (( packages && ${#manager[@]} )); then
            say "would offer Kitty from configured repositories if needed ($manual; separate approval)"
        fi
        return
    fi
    status=$(helper terminal 2>/dev/null) || status=unknown
    case $status in
        'resolves '*) terminal_result="Open terminal: resolves to ${status#resolves } in the installer environment; binding preserved."; return ;;
        'missing binding') binding_absent=1 ;;
        'missing '*) ;;
        *)
            terminal_result='Open terminal: binding could not be determined; no changes made to select a terminal.'
            terminal_next='Before login, check the effective i3 config and select a terminal for its Open terminal binding.'
            return ;;
    esac
    reason='not approved'
    if (( ! packages )); then reason='packages disabled (--no-packages)'
    elif (( ! ${#manager[@]} )); then reason='no supported package manager'
    elif (( apt_refresh_failed )) && [[ ${manager[1]} == apt-get ]]; then reason='APT index refresh failed; Kitty installation skipped'
    elif command -v kitty >/dev/null; then reason='Kitty is already installed but the current binding does not resolve to it'
    else
        say "Optional Kitty from configured distro repositories: $manual"
        if [[ $manual == 'sudo pacman -Syu kitty' ]]; then
            say 'scope: Arch synchronizes repositories and upgrades the entire system in this transaction'
        fi
        if (( binding_absent )); then
            say 'No global Open terminal binding was found; add a binding before login.'
        elif [[ $status == 'missing kitty' ]]; then
            say 'The current shortcut already selects Kitty; installing it does not require editing the binding.'
        elif [[ $status == 'missing wrapper-with-kitty' ]]; then
            say 'No terminal emulator was found by i3-sensible-terminal.'
        else
            say 'The current shortcut does not resolve; selecting Kitty will also require editing the binding.'
        fi
        if ask 'Install Kitty for the i3 Open terminal shortcut?' protected; then
            if run "${manager[@]}"; then
                installed_kitty=1
                status=$(helper terminal 2>/dev/null) || status=unknown
                if [[ $status == 'resolves '* ]]; then
                    terminal_result="Open terminal: resolves to ${status#resolves } in the installer environment; Kitty installed, binding preserved."
                    return
                fi
                if [[ $status == unknown || ( $binding_absent == 1 && $status != 'missing binding' ) ]]; then
                    terminal_result='Open terminal: Kitty package transaction completed, but the binding could not be confirmed on recheck.'
                    terminal_next='Before login, check the effective i3 config and select a terminal for its Open terminal binding.'
                    return
                fi
                reason='package transaction completed but the binding still does not resolve'
            else
                reason='Kitty installation failed'
            fi
        fi
    fi
    terminal_result="Open terminal: not verified ($reason)."
    if (( binding_absent )); then
        terminal_result='Open terminal: no global Open terminal binding found.'
        if (( installed_kitty )); then terminal_result+=' Kitty package transaction completed.'
        else terminal_result+=" Kitty: $reason."; fi
        terminal_next="Before login: $manual if needed. Add 'bindsym Mod4+Return exec --no-startup-id kitty' outside any mode block in $config/i3/config (use your modifier and installed terminal if different), then validate with: i3 -C -c $(printf '%q' "$config/i3/config")"
    elif [[ $status == 'missing kitty' ]]; then
        terminal_next="Before login: $manual. The existing binding already selects Kitty."
    else
        terminal_next="Before login: $manual if needed, then use 'exec --no-startup-id kitty' in your existing terminal binding, or substitute your installed terminal. In the starter, edit modules/keys/10-apps.config under the i3 config directory."
    fi
}

step 'i3 configuration'
if (( i3starter )); then i3_choice=starter; else i3_choice=guided; fi
setup_integration i3 "$i3_choice" 'Set up the shown i3 config for the next login?' || summary "$?"
check_terminal
if (( configure_lightdm )); then
    step 'LightDM graphical login'
    if ! lightdm_allowed; then
        optional_results+=('LightDM: another display manager is configured; it was left alone.')
    elif ! command -v i3 >/dev/null || ! supported_quickshell ||
        [[ ! -f $system_root/usr/share/xsessions/i3.desktop ]] ||
        ! xorg_available ||
        ! lightdm_packages_installed; then
        fail 'LightDM boot setup skipped: the i3 session or required packages are not ready'
        optional_results+=('LightDM: login not configured; verify the i3 config, Quickshell, Xorg, the i3 session entry, and LightDM packages, then rerun ./install.sh --fresh.')
    elif [[ $i3_result != 'i3: config installed and validated with i3 -C; not activated' ]] &&
        ! (cd "$config/i3" && [[ -f config ]] && i3 -C -c "$config/i3/config") 2>&1 | quote; then
        fail 'LightDM boot setup skipped: the existing i3 config could not be validated'
        optional_results+=('LightDM: validate the existing i3 config, then rerun ./install.sh --fresh.')
    elif { [[ $(systemctl is-enabled lightdm.service 2>/dev/null) == enabled ]] || run sudo systemctl enable lightdm.service; } &&
        lightdm_is_default &&
        { [[ $(systemctl get-default 2>/dev/null) == graphical.target ]] || run sudo systemctl set-default graphical.target; } &&
        [[ $(systemctl is-enabled lightdm.service 2>/dev/null) == enabled && $(systemctl get-default 2>/dev/null) == graphical.target ]]; then
        lightdm_boot_ready=1
        optional_results+=('LightDM: enabled for graphical boot; not started. Select i3 at the next graphical login.')
    else
        fail 'LightDM boot setup could not be verified; check systemctl is-enabled lightdm.service and systemctl get-default'
        optional_results+=('LightDM: boot setup incomplete. Check the systemctl output above and rerun ./install.sh --fresh.')
    fi
fi
if (( dry )); then
    i3_result='i3 first login: readiness checks deferred until apply.'
elif [[ -z $i3_result ]]; then
    i3_result='i3 first login: existing configuration left untouched or setup declined; follow the i3 diagnostic above or docs/installer.md for manual integration.'
elif ! command -v i3 >/dev/null || ! supported_quickshell; then
    i3_result+='; first login needs i3 and Quickshell 0.3+ on PATH (see docs/installer.md).'
else
    graphical_login=0 x11_missing=() login_pkgs=()
    if (( lightdm_boot_ready )) || [[ -e $dm_alias || -s $dm_default ]]; then graphical_login=1; fi
    if ! xorg_available; then
        x11_missing+=(Xorg)
        login_pkgs+=("${xorg_pkgs[0]:-}")
    fi
    if (( ! graphical_login )) && ! startx_available; then
        x11_missing+=(startx)
        login_pkgs+=("${xorg_pkgs[1]:-}")
    fi
    if (( ${#x11_missing[@]} )); then
        i3_result+="; X11 login prerequisites not detected: ${x11_missing[*]}."
        if (( ${#x11_install[@]} )); then
            i3_next="Before login: ${x11_install[*]} ${login_pkgs[*]}"
        else
            i3_next='Before login: install the missing X11 prerequisites or set up a login manager (see docs/installer.md).'
        fi
        if [[ $next == 'Use the new i3 config at your next login; no reload was run.' ]]; then
            next='Resolve the X11 login prerequisites above; no reload was run.'
        fi
    else
        i3_result+='; i3, Xorg and Quickshell detected (login was not tested).'
        if (( graphical_login )); then
            i3_next='At your next X11 login, select i3 if offered by your login manager.'
        else
            i3_next='No configured login manager detected. For a TTY X11 login, configure ~/.xinitrc to run exec i3 and use startx, or set up your preferred login manager.'
        fi
    fi
fi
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
fi
step 'GTK3 base theme'
check_gtk3
if (( fresh && ! dry )); then check_optional_features; fi
say 'skip: theme hooks can affect running apps; apply a theme from Settings after login'
if (( dry )) && [[ -z $next ]]; then next='Rerun without --dry-run to review and apply eligible actions.'; fi
summary "$partial"