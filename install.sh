#!/usr/bin/env bash
# Guided setup and offline managed-copy updates.
set -euo pipefail

interactive=0 screen=0 accent='' off=''
if [[ -t 0 && -t 1 ]]; then interactive=1; fi
if [[ -t 1 && -n ${TERM:-} && $TERM != dumb ]]; then
    screen=1
    if [[ -z ${NO_COLOR:-} ]]; then accent=$'\e[35m' off=$'\e[0m'; fi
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
        'Usage: ./install.sh [--fresh | --update] [--i3-starter] [--no-packages] [-n] [-y]' \
        '       ./install.sh -h | --help' \
        '' \
        'Default: set up a missing copy or update an existing managed copy.'
    if [[ -t 1 ]]; then step 'Options'; fi
    printf '%s\n' \
        '--fresh       Review dependencies and window manager setup.' \
        '--update      Update the managed shell copy only.' \
        '--i3-starter  Explicitly request the i3 starter (also works with --fresh).' \
        '--no-packages Skip system packages and repository changes.' \
        '-n, --dry-run Plan only; never write or prompt.' \
        '-y, --yes     Approve eligible actions; protected actions still ask.'
    if [[ -t 1 ]]; then step 'Examples'; else printf '\nExamples:\n'; fi
    printf '%s\n' '  ./install.sh --dry-run' '  ./install.sh --fresh --no-packages' '  ./install.sh --update'
}

yes=0 dry=0 packages=1 i3starter=0 fresh=0 update=0 help=0
for arg in "$@"; do
    case "$arg" in
        -y|--yes) yes=1 ;;
        -n|--dry-run) dry=1 ;;
        --no-packages) packages=0 ;;
        --i3-starter) i3starter=1 ;;
        --fresh) fresh=1 ;;
        --update) update=1 ;;
        -h|--help) help=1 ;;
        *) printf 'error: unknown option %q (see --help)\n' "$arg" >&2; exit 2 ;;
    esac
done
if (( help )); then usage; exit 0; fi
if (( update && (fresh || i3starter) )); then
    printf 'error: --update cannot be combined with --fresh or --i3-starter\n' >&2
    exit 2
fi

config="${XDG_CONFIG_HOME:-${HOME:-}/.config}"
dest="$config/quickshell/revenant"
src="$(dirname -- "$(readlink -f -- "$0")")"
if (( ! update && ! i3starter )) && [[ ! -e $dest && ! -L $dest ]]; then fresh=1; fi
mode=update title=Update
if (( fresh )); then mode=fresh title='Fresh setup'
elif (( i3starter )); then mode=i3 title='i3 starter'; fi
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
banner
printf 'Distro: %s %s%s\nMode: %s\nSource: %q\nTarget: %q\n' \
    "${ID:-unknown}" "$VERSION_ID" "${VERSION_CODENAME:+ ($VERSION_CODENAME)}" "$title" "$src" "$dest"

partial=0 changes=0 backups=() results=() next=''
wm='' install_wm='' detected=()
progress() {
    local completed=$1 heading=$2 bar='#####.....'
    if (( screen )); then
        step "${bar:5-completed:5}  $heading"
    else
        step "$heading"
    fi
}

summary() {
    local code=$1 message=${2:-} item
    if [[ -z $message ]]; then
        if (( code && changes )); then message='partial setup; see the summary and diagnostics'
        elif (( code == 3 )); then message='blocked'
        elif (( code )); then message='setup failed; see the diagnostics'
        elif (( dry )); then message='no changes made (dry run)'
        elif (( changes )); then message='approved changes applied'
        else message='no changes made'; fi
    fi
    if [[ -t 1 ]]; then
        if [[ $mode == update ]] || (( dry )); then step 'Summary'; else progress 5 'Summary'; fi
        printf '%s\n' "$message"
    else
        printf '\nSummary: %s\n' "$message"
    fi
    if [[ $mode != update ]]; then
        printf 'Shell target: %q\n' "$dest"
        printf 'Window manager: %s%s\n' "${wm:-shell only}" "${install_wm:+ (installation selected)}"
    fi
    for item in "${results[@]}"; do printf '%s\n' "$item"; done
    for item in "${backups[@]}"; do printf 'Retained %s\n' "$item"; done
    if [[ -n $next ]]; then printf 'Next: %s\n' "$next"; fi
    exit "$code"
}

say() { printf '  %s\n' "$*"; }
fail() { say "error: $*"; partial=1; }
quote() { sed 's/^/    /'; }
ask() {
    local prompt=$1 policy=${2:-auto} reply=''
    (( ! dry )) || return 1
    if [[ $policy == auto ]] && (( yes )); then return 0; fi
    if (( ! interactive )); then
        if [[ $policy == auto ]]; then say 'Use --yes to apply from a non-interactive session.'
        else say 'Separate interactive approval required.'; fi
        return 1
    fi
    printf '  %s [y/N] ' "$prompt"
    IFS= read -r reply || return 1
    [[ $reply =~ ^([yY]|[yY][eE][sS])$ ]]
}

active_log='' indicator=''
stop_indicator() {
    if [[ -n $indicator ]]; then
        kill "$indicator" 2>/dev/null || true
        wait "$indicator" 2>/dev/null || true
        indicator=''
        printf '\r\e[2K'
    fi
}
# Called by the signal traps below.
# shellcheck disable=SC2329
interrupted() {
    stop_indicator
    if [[ -n $active_log ]]; then say "Install log: $active_log"; fi
    summary "$1" 'interrupted; review any actions that already ran'
}
trap 'interrupted 130' INT
trap 'interrupted 143' TERM
trap 'interrupted 129' HUP

run() {
    local label=${2##*/} rc=0 frame
    case $label in
        sh) label='Write Debian Backports source' ;;
        *) label+=" ${3:-}" ;;
    esac
    say "$label"
    if (( interactive )) && ! sudo -v; then
        fail 'Administrator authentication failed'
        return 1
    fi
    if ! active_log=$(mktemp "${TMPDIR:-/tmp}/revenant-install.XXXXXXXX.log"); then
        fail 'Could not create a private install log'
        return 1
    fi
    if (( screen && interactive )); then
        (
            while true; do
                for frame in '#......' '.#.....' '..#....' '...#...' '....#..' '.....#.' '......#'; do
                    printf '\r  [%s] %s' "$frame" "$label"
                    sleep 0.15
                done
            done
        ) &
        indicator=$!
    fi
    # The ordinary user owns the log and opens it before sudo runs.
    { sudo -n "${@:2}"; } </dev/null >"$active_log" 2>&1 || rc=$?
    stop_indicator
    if (( rc )); then
        say "$label failed (exit $rc). Install log: $active_log"
        tail -n 12 -- "$active_log" | quote
        active_log=''
        partial=1
        return "$rc"
    fi
    rm -f -- "$active_log"
    active_log=''
    changes=1
}

helper() { python3 -B "$src/scripts/install/shell-copy.py" "$1" "$src" "$dest" "$mode" "${@:2}"; }

plan_output() {
    local first=${1%%$'\n'*} line detail=${2:-full}
    kind=${first%% *} token=${first#* }
    while IFS= read -r line; do
        case $line in
            'Next: '*) next=${line#Next: } ;;
            '  add: '*|'  update: '*|'  remove: '*)
                if [[ $detail == full ]]; then say "$line"; fi ;;
            *) say "$line" ;;
        esac
    done <<< "${1#*$'\n'}"
}

apply_output() {
    local line
    while IFS= read -r line; do
        say "$line"
        if [[ $line == 'backup: '* ]]; then backups+=("${line#backup: }"); fi
    done <<< "$1"
    changes=1
}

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

apt_refresh=(sudo apt-get update -q -o APT::Update::Error-Mode=any)
refresh_apt_indexes() {
    if run "${apt_refresh[@]}"; then
        return 0
    fi
    fail 'APT index refresh failed; package installation was not attempted'
    return 1
}

review_trixie_quickshell() {
    local targets cached_targets arch parts candidate file=/etc/apt/sources.list.d/revenant-trixie-backports.sources
    local alias_suite='(stable|oldstable)-backports'
    local suite='(trixie|stable|oldstable)-backports'
    local source='Types: deb
URIs: https://deb.debian.org/debian
Suites: trixie-backports
Components: main
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg'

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
        if ! candidate=$(apt_candidate quickshell); then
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
    say "plan: ${mgr[*]} quickshell/trixie-backports (only Quickshell is explicitly requested from Backports; APT may need backported dependencies)"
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
        backports_create=1
        backports_source=$source
    elif ! ask 'Refresh APT indexes and install Quickshell from the configured Backports source?'; then
        say 'skip: Backports Quickshell transaction not approved'
        return 0
    fi
    backports_targets_reviewed=$targets
    backports_approved=1
}

apply_trixie_quickshell() {
    local rechecked parts file=/etc/apt/sources.list.d/revenant-trixie-backports.sources
    if ! rechecked=$(backports_targets) || [[ $rechecked != "$backports_targets_reviewed" ]]; then
        fail 'APT index targets changed or could not be rechecked after approval; retry fresh setup'
        return 1
    fi
    if (( backports_create )); then
        if ! parts=$(apt-config shell parts Dir::Etc::sourceparts/d) ||
            [[ $parts != "parts='/etc/apt/sources.list.d/'" ]]; then
            fail 'APT source directory changed after approval; retry fresh setup'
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
        ' revenant-backports "$file" "$backports_source"; then
            fail "Could not create $file; APT refresh and Quickshell install were not attempted"
            return 1
        fi
        say "applied: created $file"
    fi
    if ! refresh_apt_indexes; then
        if (( backports_create )); then say "The new source remains at $file for inspection or retry."; fi
        return 1
    fi
    apt_refreshed=1
    if ! run "${mgr[@]}" quickshell/trixie-backports; then
        # Keep the partial result, but the refreshed indexes are usable for a
        # separately approved ordinary bundle (still excluding Quickshell).
        fail 'Backports Quickshell install failed; check the install log and your configured sources'
        results+=('Packages: Debian Backports Quickshell install failed.')
    else
        results+=('Packages: installed Quickshell from Debian Backports.')
    fi
}

detect_wms() {
    detected=()
    if command -v i3 >/dev/null; then detected+=(i3); fi
    if command -v bspwm >/dev/null; then detected+=(bspwm); fi
}

choose_wm() {
    local reply i3_active=0 bspwm_active=0
    case ${#detected[@]} in
        1) wm=${detected[0]}; return ;;
        2)
            if timeout 2s i3 --get-socketpath >/dev/null 2>&1; then i3_active=1; fi
            if timeout 2s bspc query -M >/dev/null 2>&1; then bspwm_active=1; fi
            if (( i3_active && ! bspwm_active )); then wm=i3; return; fi
            if (( bspwm_active && ! i3_active )); then wm=bspwm; return; fi
            say '1  Configure i3'
            say '2  Configure BSPWM'
            ;;
        0)
            if (( ! packages )) || [[ -z $fam ]]; then
                say 'Shell-only setup is available. See docs/installer.md for manual WM setup.'
                return
            fi
            say "1  Install i3 (${i3_pkg})"
            say '2  Install BSPWM (bspwm and sxhkd)'
            ;;
    esac
    say '0  Shell only'
    if (( dry || ! interactive )); then
        say 'No WM choice made. Setup without a selection only prepares the shell.'
        return
    fi
    while true; do
        printf '  Choose [1/2/0, Enter for shell only] '
        IFS= read -r reply || return
        case $reply in
            1) wm=i3; break ;;
            2) wm=bspwm; break ;;
            0|'') return ;;
            *) say 'Enter 1, 2, or 0.' ;;
        esac
    done
    if (( ! ${#detected[@]} )); then install_wm=$wm; fi
}

xorg_available() {
    [[ -x $system_root/usr/lib/xorg/Xorg || -x $system_root/usr/bin/Xorg || -x $system_root/usr/libexec/Xorg ]]
}

startx_available() {
    if [[ -n $system_root ]]; then [[ -x $system_root/usr/bin/startx ]]
    else command -v startx >/dev/null; fi
}

graphical_login() {
    [[ -e $system_root/etc/systemd/system/display-manager.service || -s $system_root/etc/X11/default-display-manager ]]
}

fam='' pkgs=() mgr=() pending=() missing=() xorg_pkgs=()
case $ids in
    *' debian '*|*' ubuntu '*)
        fam=apt
        mgr=(sudo apt-get install -y -q --no-remove)
        i3_pkg=i3
        xorg_pkgs=(xserver-xorg xinit)
        pkgs=(quickshell xclip xdotool maim imagemagick xwallpaper jq x11-xserver-utils xinput
              libnotify-bin xdg-utils python3-xlib python3-gi qml6-module-qt-labs-folderlistmodel
              qml6-module-qtquick-effects network-manager pipewire-pulse wireplumber pulseaudio-utils bluez upower
              brightnessctl lm-sensors cava dex fonts-cascadia-code
              fonts-noto-color-emoji papirus-icon-theme fontconfig) ;;
    *' arch '*)
        fam=pacman
        mgr=(sudo pacman -Syu --needed --noconfirm)
        i3_pkg=i3-wm
        xorg_pkgs=(xorg-server xorg-xinit)
        pkgs=(quickshell xclip xdotool maim imagemagick xwallpaper jq xorg-xset xorg-xrandr
              xorg-xinput libnotify xdg-utils python-xlib python-gobject qt6-declarative
              networkmanager pipewire-pulse wireplumber libpulse bluez upower brightnessctl lm_sensors
              cava dex ttf-cascadia-code-nerd noto-fonts-emoji
              papirus-icon-theme fontconfig) ;;
    *' fedora '*)
        fam=dnf
        mgr=(sudo dnf install -y --skip-unavailable)
        i3_pkg=i3
        xorg_pkgs=(xorg-x11-server-Xorg xorg-x11-xinit)
        pkgs=(quickshell xclip xdotool maim ImageMagick xwallpaper jq xset xrandr xinput
              libnotify xdg-utils python3-xlib python3-gobject qt6-qtdeclarative
              NetworkManager pipewire-pulseaudio wireplumber pulseaudio-utils bluez upower
              brightnessctl lm_sensors cava dex-autostart cascadia-code-nf-fonts
              google-noto-color-emoji-fonts papirus-icon-theme fontconfig) ;;
esac

package_block='Unsupported distro. See the README for manual installation.'
if [[ -n $fam ]] && { ! command -v "${mgr[1]}" >/dev/null || ! command -v sudo >/dev/null; }; then
    package_block="Package setup needs sudo and ${mgr[1]}. See the README for manual installation."
    fam=''
fi

apt_candidate() {
    LC_ALL=C apt-cache -o Dir::Cache::pkgcache= -o Dir::Cache::srcpkgcache= policy "$1" |
        sed -nE 's/^[[:space:]]*Candidate: ([^[:space:](]+)$/\1/p'
}

package_plan() {
    local p status
    pending=() missing=()
    for p in "${pkgs[@]}"; do
        if [[ $p == quickshell ]]; then
            if (( skip_apt_quickshell )) || supported_quickshell; then continue; fi
        fi
        case $fam in
            apt)
                status=$(dpkg-query -W -f='${db:Status-Status}' "$p" 2>/dev/null) || status=''
                if [[ $status == installed && $p != quickshell ]]; then continue; fi
                if [[ -z $(apt_candidate "$p" 2>/dev/null) ]]; then missing+=("$p"); continue; fi ;;
            pacman)
                if [[ $p != quickshell ]] && pacman -Q "$p" >/dev/null 2>&1; then continue; fi
                if ! pacman -Si "$p" >/dev/null 2>&1; then missing+=("$p"); continue; fi ;;
            dnf)
                if [[ $p != quickshell ]] && rpm -q "$p" >/dev/null 2>&1; then continue; fi ;;
        esac
        pending+=("$p")
    done
}

copr_project=errornointernet/quickshell
review_packages() {
    local command
    if (( ! packages )); then say 'Packages: skipped (--no-packages).'; results+=('Packages: skipped (--no-packages).'); return; fi
    if [[ -z $fam ]]; then
        say "$package_block"
        results+=("Packages: $package_block")
        return
    fi
    xorg_available || pkgs+=("${xorg_pkgs[0]}")
    if ! graphical_login && ! startx_available; then pkgs+=("${xorg_pkgs[1]}"); fi
    case $install_wm in
        i3) pkgs+=("$i3_pkg") ;;
        bspwm) pkgs+=(bspwm sxhkd) ;;
    esac

    if [[ $fam == apt && $ID == debian && $VERSION_CODENAME == trixie ]]; then
        review_trixie_quickshell || true
    fi
    package_plan
    if (( ${#missing[@]} )); then
        say "Unavailable in local package metadata: ${missing[*]}"
        if [[ $fam == apt ]] && (( ! backports_approved )); then
            say 'Optional APT index refresh. Any reviewed packages found after refresh can be installed.'
            if ask 'Refresh configured APT indexes?' protected; then refresh_approved=1; fi
        fi
    fi
    if (( ${#pending[@]} )); then
        printf -v command '%q ' "${mgr[@]}" "${pending[@]}"
        say "plan: ${command% }"
    else
        say 'No installable missing packages in current metadata.'
    fi
    if [[ $fam == pacman ]] && (( ${#pending[@]} )); then
        say 'Arch will synchronize repositories and upgrade the full system in this transaction.'
    fi

    if [[ $fam == dnf ]] && ! supported_quickshell; then
        say "If Quickshell 0.3+ is still unavailable, use third-party COPR $copr_project."
        say 'The repository stays enabled and its DNF plugin may need installation.'
        if ask 'Allow this Quickshell COPR fallback?' protected; then copr_approved=1; fi
    fi
}

apply_copr() {
    local plugin=dnf-plugins-core action=install
    if ! LC_ALL=C dnf --cacheonly repolist --enabled 2>/dev/null |
            awk -v id="copr:copr.fedorainfracloud.org:$copr_project" '
                BEGIN { sub("/", ":", id) }
                $1 == id { found=1 } END { exit !found }'; then
        if ! dnf copr --help >/dev/null 2>&1; then
            if LC_ALL=C dnf --version 2>/dev/null | grep '^libdnf5 version' >/dev/null; then plugin=dnf5-plugins; fi
            run sudo dnf install -y "$plugin" || return
        fi
        run sudo dnf -y copr enable "$copr_project" || return
    fi
    if rpm -q quickshell >/dev/null 2>&1; then action=upgrade; fi
    run sudo dnf "$action" -y quickshell
}

apply_packages() {
    (( packages )) && [[ -n $fam ]] || return 0
    local p tx_failed=0 skipped=()
    if (( backports_approved )); then
        if ! apply_trixie_quickshell; then
            tx_failed=1
            results+=('Packages: Debian Backports setup failed.')
        fi
    elif (( refresh_approved )); then
        if refresh_apt_indexes; then apt_refreshed=1; else tx_failed=1; fi
    fi
    if (( apt_refreshed )); then package_plan; fi
    if (( ! tx_failed && ${#pending[@]} )); then
        if run "${mgr[@]}" "${pending[@]}"; then
            results+=('Packages: dependency transaction completed.')
            if [[ $fam == dnf ]]; then
                for p in "${pending[@]}"; do
                    if ! rpm -q "$p" >/dev/null 2>&1; then skipped+=("$p"); fi
                done
            fi
        else
            results+=('Packages: dependency transaction failed. See the install log.')
            tx_failed=1
        fi
    elif (( tx_failed )); then
        results+=('Packages: general dependency transaction skipped after an earlier package error.')
    else
        results+=('Packages: no dependency transaction needed.')
    fi
    if (( copr_approved && ! tx_failed )) && ! supported_quickshell; then
        if apply_copr; then
            results+=('Packages: Quickshell COPR transaction completed.')
            if (( ${#skipped[@]} )) && [[ ${skipped[0]} == quickshell ]]; then skipped=("${skipped[@]:1}"); fi
        else
            fail 'Quickshell COPR setup failed. See the install log.'
        fi
    fi
    if (( ${#missing[@]} )); then results+=("Packages unavailable: ${missing[*]}."); fi
    if (( ${#skipped[@]} )); then results+=("Packages skipped by DNF: ${skipped[*]}."); fi
}

review_config() {
    local area=$1 option=$2 output rc reply operation=review label=$2
    if [[ $area == i3 ]]; then label='i3'; fi
    if (( dry )); then operation=preview
    elif [[ $shell_kind == change ]]; then operation=review-source; fi
    if output=$(helper integration "$area" "$option" "$operation"); then
        plan_output "$output"
    else
        rc=$?
        if (( i3starter )) && [[ $area == i3 ]]; then summary "$rc"; fi
        results+=("Config: $label needs manual integration (see docs/installer.md).")
        if (( rc != 3 )); then partial=1; fi
        return 0
    fi
    if (( dry )); then
        case $kind in
            change) say 'Would apply after approval.' ;;
            protected) say 'Protected: separate approval required.' ;;
            phrase) say 'Protected: type "replace i3" in a terminal to apply.' ;;
        esac
        return 0
    fi
    case $kind in
        keep) results+=("Config: ${output#*$'\n'}"); return ;;
        phrase)
            if (( ! interactive )); then
                say 'blocked: replacing an existing i3 config requires an interactive terminal'
                summary 3
            fi
            printf '  Type "replace i3" to replace the entire i3 directory: '
            IFS= read -r reply || reply=''
            if [[ $reply != 'replace i3' ]]; then results+=('Config: i3 replacement declined.'); return; fi ;;
        protected)
            if ! ask 'Append Revenant integration to the existing i3 config?' protected; then
                results+=('Config: i3 append declined.')
                return
            fi ;;
        change)
            if [[ $area == bspwm ]] && ! ask "Create the missing $option starter?"; then
                results+=("Config: $option starter declined.")
                return
            fi ;;
    esac
    config_areas+=("$area") config_options+=("$option") config_tokens+=("$token")
}

apply_configs() {
    local i area option output rc label
    for i in "${!config_tokens[@]}"; do
        area=${config_areas[i]} option=${config_options[i]}
        label=$option
        if [[ $area == i3 ]]; then label='i3'; fi
        if ! command -v "$area" >/dev/null || { [[ $area == bspwm ]] && ! command -v sxhkd >/dev/null; }; then
            fail "Missing runtime for $label config. See docs/installer.md."
            results+=("Config: $label skipped because a WM prerequisite is missing.")
            continue
        fi
        if output=$(helper integration "$area" "$option" apply "${config_tokens[i]}"); then
            apply_output "$output"
            results+=("Config: $label applied for the next login.")
        else
            rc=$?
            results+=("Config: $label failed. See the diagnostic above.")
            if (( i3starter )); then summary "$rc"; fi
            partial=1
        fi
    done
}

if [[ $mode == update ]]; then
    step 'Plan'
    say 'skip: packages (not part of this mode)'
else
    progress 1 'Detect'
    if (( EUID == 0 )); then say 'blocked: run setup as your regular user'; summary 3; fi
fi
if [[ ! -f $src/shell.qml || ! -f $src/scripts/install/shell-copy.py ]]; then
    say 'error: run install.sh from a complete Revenant checkout'
    summary 1
fi
if ! command -v python3 >/dev/null; then
    say 'error: install Python 3 manually, then preview again; no target verification or package actions ran'
    say 'Debian/Ubuntu: sudo apt-get install python3; Fedora: sudo dnf install python3; Arch: sudo pacman -Syu python'
    summary 1
fi
if plan=$(helper plan); then
    shell_review=${plan%%$'\n'*}
else
    summary "$?"
fi
shell_kind=${shell_review%% *}
shell_token=${shell_review#* }

if [[ $mode == update ]]; then
    plan_output "$plan"
    if [[ $shell_kind == change ]]; then
        if ask 'Apply this shell update?'; then
            if output=$(helper apply "$shell_token"); then apply_output "$output"; else summary "$?"; fi
            next='Start the updated shell with qs -c revenant from your X11 session.'
        elif (( dry )); then next='Rerun without --dry-run to review and apply.'; fi
    fi
    summary 0
fi

detect_wms
reviewed_wms=${detected[*]}
say "Supported WMs detected: ${reviewed_wms:-none}"
if supported_quickshell; then say "Quickshell $qs_version detected."; else say 'Quickshell 0.3+ is required.'; fi
progress 2 'Choose'
if (( i3starter )); then
    wm=i3
    if (( fresh )) && [[ $reviewed_wms != *i3* ]]; then
        if [[ -n $reviewed_wms ]]; then
            say 'i3 starter requires i3. The detected BSPWM installation can be configured with --fresh.'
            summary 1
        elif (( packages )) && [[ -n $fam ]]; then install_wm=i3; fi
    fi
else
    choose_wm
fi
say "Setup choice: ${wm:-shell only}${install_wm:+ (install)}."

progress 3 'Review'
plan_output "$plan" summary
config_areas=() config_options=() config_tokens=()
skip_apt_quickshell=0 apt_refreshed=0 refresh_approved=0 backports_approved=0 backports_create=0 copr_approved=0
if [[ $mode == fresh ]]; then review_packages; else results+=('Packages: skipped (i3 starter mode).'); fi
case $wm in
    i3)
        if (( i3starter )); then review_config i3 starter
        else review_config i3 guided; fi ;;
    bspwm)
        review_config bspwm bspwmrc
        review_config bspwm sxhkdrc ;;
esac
if (( dry )); then summary "$partial"; fi
if ! ask 'Apply the reviewed setup?'; then summary 0 'setup cancelled'; fi

# Recheck the selected target before any system transaction.
if recheck=$(helper plan); then
    if [[ ${recheck%%$'\n'*} != "$shell_review" ]]; then
        say 'blocked: shell plan changed before installation; preview again'
        summary 3
    fi
else
    summary "$?"
fi
if [[ -n $install_wm ]]; then
    detect_wms
    if [[ ${detected[*]} != "$reviewed_wms" ]]; then
        say 'blocked: detected window managers changed before installation; preview again'
        summary 3
    fi
fi

progress 4 'Install'
if [[ $mode == fresh ]]; then apply_packages; fi
if [[ -n $install_wm ]]; then
    wm_dependencies=$install_wm
    if [[ $install_wm == bspwm ]]; then wm_dependencies+=' and sxhkd'; fi
    if command -v "$install_wm" >/dev/null && { [[ $install_wm != bspwm ]] || command -v sxhkd >/dev/null; }; then
        results+=("WM packages: $wm_dependencies detected after installation.")
    else
        fail "Could not verify the selected $install_wm installation."
        results+=("WM packages: $install_wm installation incomplete. See the dependency results.")
    fi
fi
if [[ $shell_kind == change ]]; then
    if output=$(helper apply "$shell_token"); then
        apply_output "$output"
        results+=('Shell copy: installed.')
    else
        summary "$?"
    fi
else
    results+=('Shell copy: kept.')
fi

if supported_quickshell; then
    results+=("Quickshell: $qs_version detected.")
    apply_configs
    next='Run qs -c revenant from your X11 session, or log in with the configured WM.'
    if [[ $wm == bspwm ]]; then
        printf -v next 'In X11 run qs --path %q, or log in with the configured BSPWM startup.' "$dest/shell.qml"
    fi
else
    fail "Quickshell 0.3+ was not verified (found: ${qs_version:-none})."
    results+=('Readiness: Revenant is not ready to run.')
    if (( ${#config_tokens[@]} )); then results+=('Config: skipped until Quickshell 0.3+ is available.'); fi
    next='Install Quickshell 0.3+, check qs --version, then rerun setup. See docs/installer.md.'
fi
if [[ $wm == i3 ]] && command -v i3 >/dev/null; then
    terminal=$(helper terminal 2>/dev/null) || terminal=unknown
    case $terminal in
        'resolves '*) results+=("Open terminal: resolves to ${terminal#resolves }.") ;;
        'missing binding') results+=('Open terminal: no global binding found. Choose an installed terminal and add a binding before login.') ;;
        'missing '*) results+=('Open terminal: no suitable executable found. Install a terminal or check your i3 binding before login.') ;;
        *) results+=('Open terminal: binding could not be determined. Check the effective i3 binding before login.') ;;
    esac
fi
if ! xorg_available; then results+=('X11 login: Xorg was not detected. See the README for packages.'); fi
if ! graphical_login && ! startx_available; then
    results+=('X11 login: startx and a configured graphical login manager were not detected.')
fi
if [[ -n $wm ]] && ! graphical_login; then
    results+=("TTY login: configure ~/.xinitrc to run exec $wm, then use startx.")
fi
if (( fresh )); then
    if ! command -v clipmenud >/dev/null; then results+=('Clipboard history: Clipmenu 7 is a manual setup.'); fi
    if ! command -v xwallpaper >/dev/null; then results+=('Wallpapers: install xwallpaper to set and restore them.'); fi
fi
summary "$partial"
