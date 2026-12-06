#!/usr/bin/env bash
# Set the wallpaper with feh, on every monitor or per monitor, and
# remember the choice. The shell's Wallpapers page and theme bindings call
# --set; the shell runs --restore whenever it starts, to bring it back.
#
# Usage: wallpaper.sh --set SPEC...  set and remember. Each SPEC is
#                                    PATH          every monitor (drops the
#                                                  per-monitor choices)
#                                    OUTPUT=PATH   only that monitor (an
#                                                  xrandr name); the others keep
#                                                  theirs
#        wallpaper.sh --restore    re-apply the last choice
#        wallpaper.sh --state      print the choice: "<output>\t<image>" per
#                                  line, output "*" = every other monitor
#        wallpaper.sh --random     a random image from WALL_DIR
#        wallpaper.sh --list       "<image>\t<thumbnail>" per image in WALL_DIR
#                                  (makes missing thumbnails first)
# Env:   WALL_DIR   image folder for --random / --list (default ~/Pictures/Wallpapers)
#        WALL_MODE  wallpaper scaling: zoom | maximize | stretch | center
#                   (default zoom = fill the screen, crop the overflow)
# Needs feh, xrandr and xdpyinfo. ImageMagick builds thumbnails.

set -uo pipefail

WALL_DIR="${WALL_DIR:-$HOME/Pictures/Wallpapers}"
WALL_MODE="${WALL_MODE:-zoom}"
# Named after the shell's directory (scripts/..), like its other state.
# The shell's directory: the nearest one up from here holding shell.qml.
shell_root() { local d; d=$(cd "$(dirname "$(readlink -f "$0")")" && pwd); while [[ ! -e $d/shell.qml && $d != / ]]; do d=$(dirname "$d"); done; printf '%s\n' "$d"; }
shell=$(basename "$(shell_root)")
# The current choice: "*\t<image>" for every monitor, then "<output>\t<image>"
# per monitor with its own. An older one-line file is just the "*" image.
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/$shell/wallpaper"
THUMBS="${XDG_CACHE_HOME:-$HOME/.cache}/$shell/wallpaper-thumbs"       # --list previews

notify() { command -v notify-send >/dev/null && notify-send -a wallpaper "Wallpaper" "$1"; }

# choice[output]=image, "*" = every monitor without its own.
declare -A choice=()
read_state() {
    choice=()
    [[ -f $STATE ]] || return 0
    local out img
    while IFS=$'\t' read -r out img; do
        [[ -z $img ]] && { img=$out; out="*"; }     # the old one-line file
        [[ -n $out && -f $img ]] && choice[$out]=$img
    done < "$STATE"
}

# Fold one SPEC into choice[]: a bare path replaces everything.
add_spec() {
    if [[ $1 =~ ^([^/=]+)=(/.*)$ ]]; then
        choice[${BASH_REMATCH[1]}]=${BASH_REMATCH[2]}
    else
        choice=(["*"]="$1")
    fi
}

# feh draws all monitors in Xinerama order in one call. Match XRandR output
# names by geometry, since connector order and Xinerama indices can differ.
apply() (
    local mode out geometry layout heads line blank='' image visible=0
    local -a images=()
    local -A by_geometry=()
    local output_pattern='^([^[:space:]]+) connected( primary)?[[:space:]]+([0-9]+x[0-9]+)([+-]-?[0-9]+)([+-]-?[0-9]+)([[:space:]]|$)'
    local head_pattern='^[[:space:]]+head #[0-9]+:[[:space:]]+([0-9]+x[0-9]+)[[:space:]]+@[[:space:]]+(-?[0-9]+),(-?[0-9]+)'
    (( ${#choice[@]} )) || return 0
    command -v feh >/dev/null || { notify "feh is not installed"; return 1; }
    case $WALL_MODE in
        zoom) mode=fill ;;
        maximize) mode=max ;;
        stretch) mode=scale ;;
        center) mode=center ;;
        *) printf 'Unknown wallpaper mode: %s\n' "$WALL_MODE" >&2; return 1 ;;
    esac
    if (( ${#choice[@]} == 1 )) && [[ -n ${choice["*"]:-} ]]; then
        feh --no-fehbg "--bg-$mode" -- "${choice["*"]}"
        return
    fi

    layout=$(LC_ALL=C xrandr --query) && heads=$(LC_ALL=C xdpyinfo -ext XINERAMA) || return 1
    while IFS= read -r line; do
        if [[ $line =~ $output_pattern ]]; then
            out=${BASH_REMATCH[1]}
            geometry="${BASH_REMATCH[3]}@${BASH_REMATCH[4]#+},${BASH_REMATCH[5]#+}"
            # Mirrored connectors share one Xinerama rectangle. Prefer an
            # explicit wallpaper, with the primary connector winning ties.
            if [[ -n ${choice[$out]:-} ]] &&
                { [[ -z ${by_geometry[$geometry]:-} ]] || [[ -n ${BASH_REMATCH[2]} ]]; }; then
                by_geometry[$geometry]=${choice[$out]}
            fi
        fi
    done <<< "$layout"
    while IFS= read -r line; do
        if [[ $line =~ $head_pattern ]]; then
            geometry="${BASH_REMATCH[1]}@${BASH_REMATCH[2]},${BASH_REMATCH[3]}"
            image=${by_geometry[$geometry]:-${choice["*"]:-}}
            if [[ -n $image ]]; then visible=1; fi
            images+=("$image")
        fi
    done <<< "$heads"
    if (( ! ${#images[@]} )); then
        # Some single-output X servers do not expose Xinerama.
        local -a connected=()
        while IFS= read -r line; do
            if [[ $line =~ $output_pattern ]]; then connected+=("${BASH_REMATCH[1]}"); fi
        done <<< "$layout"
        if (( ${#connected[@]} != 1 )); then
            printf 'Could not map Xinerama monitors to XRandR outputs.\n' >&2
            return 1
        fi
        out=${connected[0]}
        image=${choice[$out]:-${choice["*"]:-}}
        if [[ -z $image ]]; then return 0; fi
        feh --no-fehbg "--bg-$mode" -- "$image"
        return
    fi
    (( visible )) || return 0
    for out in "${!images[@]}"; do
        if [[ -z ${images[out]} ]]; then
            if [[ -z $blank ]]; then
                blank=$(mktemp --suffix=.ppm) || return 1
                trap 'rm -f -- "$blank"' EXIT
                printf 'P6\n1 1\n255\n\0\0\0' > "$blank" || return 1
            fi
            images[out]=$blank
        fi
    done
    feh --no-fehbg "--bg-$mode" -- "${images[@]}"
)

# Serialize read/paint/save across settings, shell startup and manual callers.
lock_state() {
    mkdir -p "$(dirname "$STATE")" && exec 9> "$STATE.lock" && flock -x 9
}

save_state() {
    local out temporary
    temporary=$(mktemp "$STATE.XXXXXXXX") || return 1
    if { [[ -z ${choice["*"]:-} ]] || printf '*\t%s\n' "${choice["*"]}"
         for out in "${!choice[@]}"; do [[ $out == "*" ]] || printf '%s\t%s\n' "$out" "${choice[$out]}"; done
       } > "$temporary" && mv -f -- "$temporary" "$STATE"; then
        return 0
    fi
    rm -f -- "$temporary"
    return 1
}

apply_and_save() {
    if ! apply; then
        notify "Failed to set the wallpaper"
        return 1
    fi
    save_state
}

list_walls() {
    find -L "$WALL_DIR" -type f -iregex '.*\.\(jpe?g\|png\|webp\)' 2>/dev/null | sort
}

# Small cached thumbnails so the pickers don't load full-size images.
thumb_path() { printf '%s/%s.png' "$THUMBS" "$(printf '%s' "$1" | md5sum | cut -d' ' -f1)"; }

# Called by the xargs child shell below.
# shellcheck disable=SC2329
make_thumb() {   # make_thumb <src> <thumb>
    magick "${1}[0]" -thumbnail '400x225^' -gravity center -extent 400x225 "$2" 2>/dev/null
}
export -f make_thumb

# Fill walls[] (images) and icons[] (their thumbnails, or the image itself if
# there's no thumbnail), building missing/stale thumbnails in parallel.
load_walls() {
    mapfile -t walls < <(list_walls)
    icons=()
    local i
    for i in "${!walls[@]}"; do icons[i]=$(thumb_path "${walls[$i]}"); done
    if command -v magick >/dev/null; then
        mkdir -p "$THUMBS"
        # shellcheck disable=SC2016  # $1/$2 expand in the child bash, not here
        for i in "${!walls[@]}"; do
            [[ -f ${icons[$i]} && ! ${walls[$i]} -nt ${icons[$i]} ]] || printf '%s\0%s\0' "${walls[$i]}" "${icons[$i]}"
        done | xargs -0 -r -n2 -P"$(nproc)" bash -c 'make_thumb "$1" "$2"' _
    fi
    for i in "${!walls[@]}"; do [[ -f ${icons[$i]} ]] || icons[i]=${walls[$i]}; done
}

case "${1:-}" in
    --restore)
        [[ -f $STATE ]] || exit 0
        lock_state || exit 1
        read_state
        apply
        exit
        ;;
    --random)
        pick=$(list_walls | shuf -n1)
        [[ -n $pick ]] || exit 0
        lock_state || exit 1
        choice=(["*"]="$pick")
        apply_and_save
        exit
        ;;
    --list)
        load_walls
        for i in "${!walls[@]}"; do printf '%s\t%s\n' "${walls[$i]}" "${icons[$i]}"; done
        exit 0
        ;;
    --state)
        read_state
        for out in "${!choice[@]}"; do printf '%s\t%s\n' "$out" "${choice[$out]}"; done | sort
        exit 0
        ;;
    --set)
        shift
        (( $# )) || { echo "${0##*/}: --set needs an image" >&2; exit 2; }
        lock_state || exit 1
        read_state
        for spec in "$@"; do
            img=${spec#*=}; [[ $spec == /* ]] && img=$spec
            [[ -f $img ]] || { echo "${0##*/}: no such image: $img" >&2; exit 2; }
            add_spec "$spec"
        done
        apply_and_save
        exit
        ;;
    *)
        echo "usage: ${0##*/} --set [OUTPUT=]PATH... | --restore | --state | --random | --list" >&2
        exit 2
        ;;
esac
