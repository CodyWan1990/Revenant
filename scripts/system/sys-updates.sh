#!/usr/bin/env bash
# Pending system package updates as JSON: [{"name","current","new"}, ...]
# Used by services/Updates.qml. Listing updates does not require root.
#
#   sys-updates.sh check     print the JSON list (default)
#   sys-updates.sh manager   print the detected manager: apt | pacman | dnf | none
#   sys-updates.sh upgrade   interactive upgrade, run inside a terminal (the
#                            package manager asks for your password itself)
#   sys-updates.sh snap      pending snap refreshes, same JSON shape
#   sys-updates.sh flatpak   pending Flatpak updates: [{"name","id"}, ...]
#   sys-updates.sh snap-upgrade     refresh snaps in a terminal
#   sys-updates.sh flatpak-upgrade  update Flatpaks in a terminal
#
# Every upgrade ends by asking the shell to check again over IPC, so the
# badge is right even when the terminal forks and its process exits at once.
#
# The apt parsing follows Dux Shell's sysupdate backend (MIT): parse
# `apt list --upgradable` and drop held packages, which `apt upgrade` skips.
set -uo pipefail

manager() {
    if command -v apt-get >/dev/null 2>&1 && command -v apt >/dev/null 2>&1; then echo apt
    elif command -v checkupdates >/dev/null 2>&1; then echo pacman
    elif command -v dnf >/dev/null 2>&1; then echo dnf
    else echo none; fi
}

# Tab-separated package rows on stdin -> JSON array.
to_json() {
    python3 -B -c '
import json
import sys

keys = sys.argv[1:] or ["name", "current", "new"]
rows = []
for raw in sys.stdin.buffer:
    line = raw.removesuffix(b"\n")
    if line:
        fields = line.decode("utf-8", errors="replace").split("\t")
        rows.append(dict(zip(keys, fields + [""] * len(keys))))
print(json.dumps(rows))
' "$@"
}

check_status() {
    local normal=$1 code=0
    shift
    "$@" || code=$?
    if (( code == normal )); then return 0; fi
    return "$code"
}

check() {
    case "$(manager)" in
    apt)
        # "name/suite new arch [upgradable from: current]"
        local held
        held=$(apt-mark showhold 2>/dev/null | tr '\n' ' ')
        LC_ALL=C apt list --upgradable 2>/dev/null | awk -v held=" $held " '
            /\[upgradable from: / {
                split($1, n, "/"); name = n[1]
                if (index(held, " " name " ")) next
                cur = $0; sub(/.*\[upgradable from: /, "", cur); sub(/\].*/, "", cur)
                printf "%s\t%s\t%s\n", name, cur, $2
            }' | to_json ;;
    pacman)
        # "name current -> new"; exit 2 means no updates.
        check_status 2 checkupdates 2>/dev/null | awk '{printf "%s\t%s\t%s\n", $1, $2, $4}' | to_json ;;
    dnf)
        # exits 100 when updates exist; lines are "name.arch new repo"
        check_status 100 dnf check-update -q 2>/dev/null | awk 'NF == 3 && $1 ~ /\./ {
            name = $1; sub(/\.[^.]*$/, "", name); printf "%s\t\t%s\n", name, $2 }' | to_json ;;
    *) echo '[]' ;;
    esac
}

# Snap: `snap refresh --list` needs no root. Its rows are
# "name new-version rev size publisher notes"; the installed version comes
# from `snap list`. Prints [] when snapd isn't there or all are current.
snap_check() {
    command -v snap >/dev/null 2>&1 || { echo '[]'; return; }
    local pending
    pending=$(snap refresh --list 2>/dev/null | awk 'NR > 1 && NF >= 2 {print $1 "\t" $2}')
    [[ -n $pending ]] || { echo '[]'; return; }
    awk -F'\t' 'FILENAME == ARGV[1] { cur[$1] = $2; next } { printf "%s\t%s\t%s\n", $1, cur[$1], $2 }' \
        <(snap list 2>/dev/null | awk 'NR > 1 {print $1 "\t" $2}') <(printf '%s\n' "$pending") | to_json
}

flatpak_check() {
    command -v flatpak >/dev/null 2>&1 || { echo '[]'; return; }
    flatpak remote-ls --updates --columns=name,application 2>/dev/null \
        | to_json name id
}

# Keep the launch path's symlink spelling: Quickshell IPC matches it literally.
shell_root() {
    local d
    d=$(CDPATH= cd -L -- "$(dirname -- "$1")" && pwd -L) || return 1
    [[ $d == */scripts/system ]] || return 1
    printf '%s\n' "${d%/scripts/system}"
}

run_upgrade() {
    local status=0 root origin_fd=
    if (( explicit_callback )) && [[ $callback_pid =~ ^[1-9][0-9]*$ ]]; then
        # The open proc file belongs to this process even if its PID is reused during the upgrade.
        { exec {origin_fd}<"/proc/$callback_pid/stat"; } 2>/dev/null || origin_fd=
    fi
    "$@" || status=$?
    echo
    if (( status == 0 )); then
        echo "Update command completed."
    else
        printf 'Update failed (exit status %d). See the output above.\n' "$status" >&2
    fi
    if (( explicit_callback )); then
        if [[ -z $origin_fd ]] || ! read -r -u "$origin_fd" _ 2>/dev/null ||
            ! env -u QS_CONFIG_PATH -u QS_CONFIG_NAME -u QS_MANIFEST qs ipc --pid "$callback_pid" \
                call shell updatesRefresh >/dev/null; then
            echo "Could not refresh the originating shell." >&2
        fi
        if [[ -n $origin_fd ]]; then exec {origin_fd}<&-; fi
    # Direct CLI use: follow standalone script links only when outside the shell.
    elif root=$(shell_root "$0" || shell_root "$(readlink -f -- "$0")") && [[ -f $root/shell.qml ]]; then
        env -u QS_CONFIG_PATH -u QS_CONFIG_NAME -u QS_MANIFEST qs ipc --path "$root/shell.qml" \
            call shell updatesRefresh >/dev/null 2>&1 || true
    fi
    read -rp "Press Enter to close..." _
    return "$status"
}

upgrade() {
    case "$(manager)" in
        apt) run_upgrade bash -c 'sudo apt update && sudo apt upgrade' ;;
        pacman) run_upgrade sudo pacman -Syu ;;
        dnf) run_upgrade sudo dnf upgrade ;;
        *) echo "No supported package manager found." >&2; return 1 ;;
    esac
}

explicit_callback=$(( $# >= 2 ))
callback_pid=${2-}
case "${1:-check}" in
    check) check ;;
    manager) manager ;;
    upgrade) upgrade ;;
    snap) snap_check ;;
    flatpak) flatpak_check ;;
    snap-upgrade) run_upgrade sudo snap refresh ;;
    flatpak-upgrade) run_upgrade flatpak update ;;
    *) echo "usage: ${0##*/} [check|manager|upgrade|snap|flatpak|snap-upgrade|flatpak-upgrade]" >&2; exit 2 ;;
esac
