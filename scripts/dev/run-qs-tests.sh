#!/usr/bin/env bash
# Run the QML regression tests in tests/ — all in parallel, each stopped as
# soon as it prints its `RESULT:` line.
#
#   run-qs-tests.sh              every tests/*.qml
#   run-qs-tests.sh navcursor …  just those (names without .qml)
#
# Staging: Quickshell will not import a module from outside its config folder,
# so each test is copied in as shell.qml beside copies of the shell's dirs.
# Isolation: HOME/XDG dirs point into the staging box (Settings writes a real
# dotfile), XDG_RUNTIME_DIR too (Quickshell's instance dirs and the shell's
# per-login flags stay out of the live session's), each run gets its own D-Bus
# session, so a test's notification
# server or tray never collides with the live shell, and tests/bin comes first
# on PATH: its xset and pactl only log to $HOME, so no test can change the real
# X server's key repeat or blanking, or the volume.
#
# Qt.quit() does not stop Quickshell, so a run is judged by what it printed:
# a test passes when it prints "RESULT: all … passed". TEST_TIMEOUT (seconds,
# default 60) bounds a test that hangs or never reports; a run that won't stop
# on TERM is killed (qs-sandbox.sh).
set -euo pipefail

# The shell's directory: the nearest one up from here holding shell.qml.
shell_root() { local d; d=$(cd "$(dirname "$(readlink -f "$0")")" && pwd); while [[ ! -e $d/shell.qml && $d != / ]]; do d=$(dirname "$d"); done; printf '%s\n' "$d"; }
root="$(shell_root)"
timeout_s="${TEST_TIMEOUT:-60}"
# shellcheck source=qs-sandbox.sh
source "$root/scripts/dev/qs-sandbox.sh"

command -v qs >/dev/null 2>&1 || {
    echo "tests: quickshell (qs) not found, skipping QML tests" >&2
    exit 0
}
dbus=()
command -v dbus-run-session >/dev/null 2>&1 && dbus=(dbus-run-session --)

if [[ $# -gt 0 ]]; then
    names=("$@")
else
    names=()
    for t in "$root"/tests/*.qml; do names+=("$(basename "$t" .qml)"); done
fi

work="$(mktemp -d)"
# Quickshell's IPC socket is under XDG_RUNTIME_DIR and a socket path must stay
# under ~108 bytes, so the runtime dirs get a short root of their own.
run="$(mktemp -d /tmp/rv.XXXX)"
trap 'rm -rf "$work" "$run"' EXIT

# Run a fixture instance with a private D-Bus session and process group.
run_fixture() {
    local box="$1" runtime="$2" log="$3"
    shift 3
    HOME="$box/home" XDG_CONFIG_HOME="$box/home/.config" \
        XDG_CACHE_HOME="$box/home/.cache" XDG_STATE_HOME="$box/home/.state" \
        XDG_RUNTIME_DIR="$runtime" PATH="$root/tests/bin:$PATH" I3SHELL_TEST=1 BSPWM_SOCKET= \
        QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software \
        env "$@" setsid "${dbus[@]}" qs -p "$box/cfg" >"$log" 2>&1 &
    local pid=$!
    await_result "$pid" "$log" "$timeout_s"
    stop_group "$pid"
}

# Run one test to completion; leaves its cleaned log in $work/<name>.log.
run_one() {
    local name="$1" box="$work/$1" restart=""
    local -a fixture_env=()
    if [[ $name == touchpad ]]; then
        # The fake xinput needs a nonempty DISPLAY, not a connection to X.
        fixture_env=(DISPLAY=:fixture)
    elif [[ $name == themehub || $name == popupstyle ]]; then
        # Opening the popup must not watch pointer activity on the real desktop.
        fixture_env=(DISPLAY=)
    fi
    mkdir -p "$box/cfg" "$box/home"
    mkdir -m 700 "$run/$name"
    cp -a "$root"/{assets,components,lib,panels,plugins,scripts,services,widgets} "$box/cfg/"
    cp "$root/tests/$name.qml" "$box/cfg/shell.qml"
    case "$name" in
        clipboardpoll)
            cat > "$box/cfg/scripts/clipboard/text-history.sh" <<'CLIPBOARD'
#!/bin/sh
printf '%s\n' "$2" >> "$HOME/clipboard-poll.log"
case "$2" in
    count)
        [ ! -s "$HOME/clipboard-off" ] || exit 3
        if [ -f "$HOME/clipboard-cleared" ]; then echo 0; else echo 7; fi ;;
    clear) touch "$HOME/clipboard-cleared" ;;
esac
CLIPBOARD
            ;;
        shellstartup)
            cp "$root/shell.qml" "$box/cfg/Revenant.qml"
            cp "$root/AGENTS.md" "$box/cfg/"
            # PanelWindow needs X11. The shell's action wiring does not.
            printf '%s\n' 'import QtQuick' 'Item { required property var modelData; property bool screenshotActive }' \
                > "$box/cfg/panels/TopBar.qml"
            fixture_env=(DISPLAY= I3SOCK=) ;;
        taskmanager)
            mkdir -p "$box/bin"
            cat > "$box/bin/top" <<'TOP'
#!/bin/sh
# Emit two headers and enough rows to scroll, even on a quiet test host.
snapshot() {
    printf 'PID USER PR NI VIRT RES SHR S %%CPU %%MEM TIME+ COMMAND\n'
    if IFS= read -r pid < "$HOME/taskmanager-pid" && [ -d "/proc/$pid" ]; then
        printf '%s %s 20 0 512 256 64 S %s 0.0 0:00.00 sleep\n' "$pid" "$USER" "$1"
    fi
    i=0
    while [ "$i" -lt 80 ]; do
        printf '%s other-user 20 0 512 256 64 S 0.0 0.0 0:00.00 fixture\n' "$((10000000 + i))"
        i=$((i + 1))
    done
    printf '\n'
}
snapshot 99.9
while [ ! -f "$HOME/taskmanager-release" ]; do sleep 0.05; done
snapshot 23.5
TOP
            chmod +x "$box/bin/top"
            fixture_env+=(USER=revenant-test PATH="$box/bin:$root/tests/bin:$PATH") ;;
        sxhkdsettings)
            mkdir -p "$box/home/.config/sxhkd" "$box/home/.local/share/applications"
            printf '%s\n' '# Applications' 'super + ~@b' '    gtk-launch revenant-test-calculator' \
                '' '## Windows' 'super + q' '    bspc node --close' \
                '' 'super + shift + {h,j,k,l}' '    bspc node -s {west,south,north,east}' \
                '' '## Audio' 'super + {F11,F12}' '    pactl set-sink-volume @DEFAULT_SINK@ {-5%,+5%}' \
                > "$box/home/.config/sxhkd/sxhkdrc"
            printf '%s\n' '[Desktop Entry]' 'Type=Application' 'Name=Fixture Calculator' 'Exec=true' \
                > "$box/home/.local/share/applications/revenant-test-calculator.desktop"
            mv "$box/cfg/scripts/sxhkd/key_editor.py" "$box/cfg/scripts/sxhkd/real_key_editor.py"
            cat > "$box/cfg/scripts/sxhkd/key_editor.py" <<'PY'
from pathlib import Path
import runpy
import sys

if sys.argv[1:] == ['capture', 'cfg-settings']:
    print('{"chord":"super + Return"}')
else:
    runpy.run_path(str(Path(__file__).with_name('real_key_editor.py')), run_name='__main__')
PY
            fixture_env=(DISPLAY= XDG_DATA_HOME="$box/home/.local/share") ;;
        bspwmbackend|bspwmoptions)
            mkdir -p "$box/home/bspwm-fake"
            cp "$root/tests/fixtures/bspwm-state.json" "$box/home/bspwm-fake/state.json"
            touch "$box/home/bspwm-fake/events"
            printf '%s\n' '{"1024":"Terminal","1025":"Browser","1026":"Files"}' > "$box/home/bspwm-fake/titles"
            printf '%s\n' 'import os' 'os.execlp("tail", "tail", "-n", "+1", "-s", ".05", "-f", os.path.join(os.environ["HOME"], "bspwm-fake/titles"))' \
                > "$box/cfg/scripts/system/window-titles.py"
            mkdir "$box/home/bspwm-fake/config"
            for option in window_gap=10 border_width=3 automatic_scheme=longest_side initial_polarity=second_child \
                split_ratio=0.5 single_monocle=true gapless_monocle=true borderless_monocle=true \
                focus_follows_pointer=false normal_border_color='#000000' active_border_color='#000000' \
                focused_border_color='#000000' presel_feedback_color='#000000'; do
                printf '%s\n' "${option#*=}" > "$box/home/bspwm-fake/config/${option%=*}"
            done
            if [[ $name == bspwmoptions ]]; then
                cp -a "$root/themes" "$box/cfg/"
                cp "$root/tests/fixtures/bspwm-desktop-move.py" "$box/home/bspwm-fake/desktop-move.py"
            fi
            fixture_env=(I3SOCK=) ;;
        network|settingssearch|settingslifecycle)
            cp "$root/tests/fixtures/network/Wifi.qml" "$box/cfg/services/Wifi.qml" ;;
        defaultappshandoff|plugins)
            cp -a "$root/i3/starter" "$box/home/i3-fake"
            fixture_env=(I3SOCK=fixture) ;;
        gtkhookpolicy)
            cp -a "$root/themes" "$box/cfg/"
            mkdir -p "$box/home/.config/cfg/hooks/theme.d" "$box/home/.state/cfg"
            printf '%s\n' nord > "$box/home/.state/cfg/current"
            printf '%s\n' '{"theme":{"hooksDisabled":["hermes","unrelated"]}}' > "$box/home/.config/cfg/settings.json"
            chmod 600 "$box/home/.config/cfg/settings.json"
            local hook_dir="$box/home/.config/cfg/hooks/theme.d"
            printf '%s\n' '#!/bin/sh' '# theme-hook: Herdr' '# Herdr colours.' '# Fixture only.' \
                'echo "herdr $THEME_SLUG" >> "$HOME/hooks.log"' > "$hook_dir/25-herdr.sh"
            printf '%s\n' '#!/bin/sh' '# theme-hook: Hermes' '# Hermes colours.' \
                'echo "hermes $THEME_SLUG" >> "$HOME/hooks.log"' > "$hook_dir/40-hermes.sh"
            chmod 755 "$hook_dir/"*.sh ;;
        themepublication)
            cp -a "$root/themes" "$box/cfg/"
            mkdir -p "$box/home/.config/"{cfg/hooks/theme.d,kitty} "$box/home/dotfiles" "$box/bin"
            printf '%s\n' '{"plugins":{"kdeTheme":true,"qtTheme":true},"theme":{"hooksDisabled":["kitty"]}}' > "$box/home/dotfiles/settings.json"
            printf '#!/bin/sh\nexit 0\n' > "$box/home/.config/cfg/hooks/theme.d/kitty"
            chmod 755 "$box/home/.config/cfg/hooks/theme.d/kitty"
            ln -s "$box/home/dotfiles/settings.json" "$box/home/.config/cfg/settings.json"
            printf '%s\n' 'font_size 12' 'include local.conf' > "$box/home/.config/kitty/kitty.conf"
            printf '#!/bin/sh\nexit 1\n' > "$box/bin/qt5ct"
            chmod 755 "$box/bin/qt5ct"
            fixture_env+=(DISPLAY= KITTY_CONFIG_DIRECTORY="$box/home/.config/kitty" XDG_DATA_HOME="$box/home/.local/share"
                          QT_QPA_PLATFORMTHEME=qt5ct PATH="$box/bin:$root/tests/bin:$PATH") ;;
    esac
    if [[ $name == plugins ]]; then
        mkdir "$box/bin"
        install -m 755 "$root/tests/fixtures/plugins/python3" "$box/bin/python3"
        fixture_env+=(FIXTURE_PYTHON3="$(command -v python3)" PATH="$box/bin:$root/tests/bin:$PATH")
        fixture_env+=(REVENANT_TEST_PLUGINS_RESTART=0)
    fi
    run_fixture "$box" "$run/$name" "$box/raw.log" "${fixture_env[@]}"
    case "$name" in
        gtkhookpolicy) restart=REVENANT_TEST_PERSONAL_RESTART ;;
        plugins) restart=REVENANT_TEST_PLUGINS_RESTART ;;
    esac
    if [[ -n $restart ]] && grep -q 'RESULT: all .* passed' "$box/raw.log"; then
        # Keep the fixture HOME, but start a new instance and D-Bus session.
        mkdir -m 700 "$run/$name-restart"
        run_fixture "$box" "$run/$name-restart" "$box/restart.log" "${fixture_env[@]}" "$restart=1"
        # Only the restarted instance can report final success.
        sed -i '/RESULT:/d' "$box/raw.log"
        cat "$box/restart.log" >>"$box/raw.log"
        if [[ $name == plugins ]]; then
            if [[ -e $box/home/i3-editor-writes.log ]] \
                || ! diff -ru -x queries -x subscribes "$root/i3/starter" "$box/home/i3-fake" >>"$box/raw.log" 2>&1 \
                || { [[ -f $box/home/i3-msg.log ]] && grep -v ' resize set ' "$box/home/i3-msg.log" >>"$box/raw.log"; }; then
                sed -i '/RESULT:/d' "$box/raw.log"
                if [[ -e $box/home/i3-editor-writes.log ]]; then
                    cat "$box/home/i3-editor-writes.log" >>"$box/raw.log"
                fi
                echo 'FAIL: plugin opt-out invoked an i3 writer, changed fixture config, or sent an i3 write command' >>"$box/raw.log"
            else
                echo '  ok: plugin opt-out invoked no editor writer and left fixture config and i3 commands untouched (except window resizing)' >>"$box/raw.log"
            fi
        fi
    fi
    sed 's/\x1b\[[0-9;]*m//g' "$box/raw.log" >"$work/$name.log"
}

start=$SECONDS
for name in "${names[@]}"; do
    [[ -f "$root/tests/$name.qml" ]] || { echo "tests: no tests/$name.qml" >&2; exit 2; }
    run_one "$name" &
done
wait

failed=0
for name in "${names[@]}"; do
    log="$work/$name.log"
    if grep -q 'RESULT: all .* passed' "$log"; then
        echo "tests: $name — $(grep -c '  ok:' "$log") assertions passed"
    else
        failed=$((failed + 1))
        echo "tests: $name FAILED" >&2
        grep -E 'FAIL|RESULT|ERROR|caused by' "$log" >&2 \
            || { echo "  (no RESULT line within ${timeout_s}s; last output:)" >&2; tail -15 "$log" >&2; }
    fi
done
echo "tests: ${#names[@]} run in $((SECONDS - start))s"
[[ $failed -eq 0 ]]
