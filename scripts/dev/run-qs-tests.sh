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
        XDG_RUNTIME_DIR="$runtime" PATH="$root/tests/bin:$PATH" I3SHELL_TEST=1 \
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
    fi
    mkdir -p "$box/cfg" "$box/home"
    mkdir -m 700 "$run/$name"
    cp -a "$root"/{assets,components,lib,panels,plugins,scripts,services,widgets} "$box/cfg/"
    cp "$root/tests/$name.qml" "$box/cfg/shell.qml"
    case "$name" in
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
        kdetheme)
            cp -a "$root/themes" "$box/cfg/"
            mkdir -p "$box/home/.config/cfg" "$box/home/.state/cfg" "$box/bin"
            printf '%s\n' nord > "$box/home/.state/cfg/current"
            printf '%s\n' '{}' > "$box/home/.config/cfg/settings.json"
            chmod 600 "$box/home/.config/cfg/settings.json"
            install -m 755 "$root/tests/fixtures/kde-theme/"{python3,plasma-apply-colorscheme} "$box/bin/"
            fixture_env=(FIXTURE_PYTHON3="$(command -v python3)" PATH="$box/bin:$root/tests/bin:$PATH") ;;
        qttheme)
            cp -a "$root/themes" "$box/cfg/"
            mkdir -p "$box/home/.config/"{cfg,qt5ct,qt6ct} "$box/home/.state/cfg"
            printf 'nord\n' > "$box/home/.state/cfg/current"
            printf '{"theme":{"hooksDisabled":["kde"]},"plugins":{"qtTheme":{"enabled":true,"token":"%064d"}}}\n' 0 > "$box/home/.config/cfg/settings.json"
            chmod 600 "$box/home/.config/cfg/settings.json"
            printf '[Appearance]\nstyle=Fusion\ncustom_palette=true\ncolor_scheme_path=%s\n' \
                "$box/home/.config/cfg/integrations/qt/palette.conf" > "$box/home/.config/qt5ct/qt5ct.conf"
            printf '[Appearance]\nstyle=Breeze\n' > "$box/home/.config/qt6ct/qt6ct.conf"
            install -m 755 "$root/tests/fixtures/i3-auto/apply-theme-externals.sh" "$box/cfg/scripts/theming/apply-theme-externals.sh"
            mkdir "$box/bin"
            install -m 755 "$root/tests/fixtures/qt-theme/python3" "$box/bin/python3"
            fixture_env=(FIXTURE_PYTHON3="$(command -v python3)" PATH="$box/bin:$root/tests/bin:$PATH") ;;
        kittytheme|kittyenablecommit)
            cp -a "$root/themes" "$box/cfg/"
            mkdir -p -m 700 "$box/home/.config/cfg" "$box/home/.state/cfg"
            printf 'nord\n' > "$box/home/.state/cfg/current"
            if [[ $name == kittyenablecommit ]]; then
                printf '%s\n' '{}' > "$box/home/.config/cfg/settings.json"
                chmod 600 "$box/home/.config/cfg/settings.json"
            fi
            install -m 755 "$root/tests/fixtures/i3-auto/apply-theme-externals.sh" "$box/cfg/scripts/theming/apply-theme-externals.sh"
            mkdir "$box/bin"
            install -m 755 "$root/tests/fixtures/kitty-theme/python3" "$box/bin/python3"
            fixture_env=(FIXTURE_PYTHON3="$(command -v python3)" PATH="$box/bin:$root/tests/bin:$PATH") ;;
        themepublication)
            if ! command -v i3 >/dev/null || ! command -v bwrap >/dev/null \
                || ! bwrap --unshare-all --ro-bind / / -- true; then
                printf '%s\n' 'SKIP: theme publication needs offline i3 and bubblewrap' > "$work/$name.log"
                return
            fi
            cp -a "$root"/{i3,themes} "$box/cfg/"
            mkdir -p -m 700 "$box/home/.config/cfg" "$box/home/i3-fake" "$box/home/.state/cfg" "$box/bin"
            printf 'nord\n' > "$box/home/.state/cfg/current"
            install -m 755 "$root/tests/fixtures/i3-auto/apply-theme-externals.sh" "$box/cfg/scripts/theming/apply-theme-externals.sh"
            cp "$root/tests/fixtures/theme-publication/publication.py" "$box/home/"
            install -m 755 "$root/tests/fixtures/theme-publication/python3" "$box/bin/python3"
            HOME="$box/home" XDG_CONFIG_HOME="$box/home/.config" python3 -B "$box/home/publication.py" \
                "$box/cfg/scripts/i3/integration.py" stage "$box/home/.config/cfg" "$box/home/i3-fake/config"
            fixture_env=(I3SOCK=fixture FIXTURE_PYTHON3="$(command -v python3)" PATH="$box/bin:$root/tests/bin:$PATH") ;;
        i3integration|i3autopublish)
            cp -a "$root"/{i3,themes} "$box/cfg/"
            mkdir -p -m 700 "$box/home/.config/cfg" "$box/home/i3-fake"
            mkdir -p "$box/home/.state/cfg"
            printf 'font pango:monospace 8\n' > "$box/home/i3-fake/config"
            printf 'nord\n' > "$box/home/.state/cfg/current"
            printf '%s\n' '{"theme":{"hooksDisabled":["i3","gtk","qt","kde"]}}' > "$box/home/.config/cfg/settings.json"
            chmod 600 "$box/home/.config/cfg/settings.json"
            fixture_env=(I3SOCK=fixture)
            if [[ $name == i3autopublish ]]; then
                mkdir -p "$box/home/.config/cfg/hooks/theme.d"
                printf '#!/bin/sh\n# theme-hook: Fixture i3 hook\nexit 0\n' > "$box/home/.config/cfg/hooks/theme.d/10-i3.sh"
                chmod +x "$box/home/.config/cfg/hooks/theme.d/10-i3.sh"
                mkdir -p "$box/home/stow/.config"
                mv "$box/home/.config/cfg" "$box/home/stow/.config/cfg"
                ln -s "$box/home/stow/.config/cfg" "$box/home/.config/cfg"
                python3 -c 'import json, sys; from pathlib import Path
path = Path(sys.argv[1]); data = json.loads(path.read_text())
approval = dict(version=1, id="a" * 32, fingerprint="b" * 64, main=sys.argv[2], pin=str(path.parent.resolve()))
data["plugins"] = {"i3Settings": {"integration": {"publish": True, "approval": approval}}}
path.write_text(json.dumps(data))' "$box/home/.config/cfg/settings.json" "$box/home/i3-fake/config"
            fi
            mkdir "$box/bin"
            install -m 755 "$root/tests/fixtures/i3-auto/apply-theme-externals.sh" "$box/cfg/scripts/theming/apply-theme-externals.sh"
            mv "$box/cfg/scripts/i3/integration.py" "$box/cfg/scripts/i3/real-integration.py"
            install -m 644 "$root/tests/fixtures/i3-auto/stub-worker.py" "$box/cfg/scripts/i3/integration.py"
            install -m 755 "$root/tests/fixtures/i3-auto/stub-python3" "$box/bin/python3"
            fixture_env+=(FIXTURE_PYTHON3="$(command -v python3)" PATH="$box/bin:$root/tests/bin:$PATH") ;;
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
        kdetheme) restart=REVENANT_TEST_KDE_RESTART ;;
        kittytheme) restart=REVENANT_TEST_KITTY_RESTART ;;
        i3integration) restart=REVENANT_TEST_I3_RESTART ;;
        plugins) restart=REVENANT_TEST_PLUGINS_RESTART ;;
    esac
    if [[ -n $restart ]] && grep -q 'RESULT: all .* passed' "$box/raw.log"; then
        if [[ $name == kdetheme ]]; then
            printf '%s\n' '{"plugins":{"kdeTheme":true}}' > "$box/home/.config/cfg/settings.json"
        fi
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
skipped=0
for name in "${names[@]}"; do
    log="$work/$name.log"
    if grep -q 'RESULT: all .* passed' "$log"; then
        echo "tests: $name — $(grep -c '  ok:' "$log") assertions passed"
    elif [[ $name == themepublication ]] && grep -q '^SKIP:' "$log"; then
        skipped=$((skipped + 1))
        echo "tests: $name — $(<"$log")"
    else
        failed=$((failed + 1))
        echo "tests: $name FAILED" >&2
        grep -E 'FAIL|RESULT|ERROR|caused by' "$log" >&2 \
            || { echo "  (no RESULT line within ${timeout_s}s; last output:)" >&2; tail -15 "$log" >&2; }
    fi
done
echo "tests: $((${#names[@]} - skipped)) run in $((SECONDS - start))s ($skipped skipped)"
[[ $failed -eq 0 ]]
