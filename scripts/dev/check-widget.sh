#!/usr/bin/env bash
# Check one of your own bar widgets before calling it done:
#   1. widget.json: valid, known option row types, no reserved keys
#      using the same manifest reader as the running shell.
#   2. Widget.qml: loaded once in a sandbox shell (offscreen, its own HOME and
#      D-Bus session, the tests/bin stand-ins first on PATH, like
#      run-qs-tests.sh) with every option at its fallback. Fails if it doesn't
#      load or prints a QML warning or error from its own folder in the first
#      seconds, or if widget.json's `icon` or the loaded widget's `icon` is not
#      an Icons.qml key (the bar would show no glyph, silently).
# It doesn't lay the widget out on a real bar or click it, and it doesn't check
# the values the widget shows: run its command once by hand and look at it live.
#
# Usage: check-widget.sh <widget folder>     e.g. ~/.config/revenant/widgets/vpn
set -euo pipefail

shell_root() { local d; d=$(cd "$(dirname "$(readlink -f "$0")")" && pwd); while [[ ! -e $d/shell.qml && $d != / ]]; do d=$(dirname "$d"); done; printf '%s\n' "$d"; }
root="$(shell_root)"
folder="$(cd "${1:?usage: check-widget.sh <widget folder>}" && pwd)"
settle_s="${CHECK_SETTLE:-2}"
# shellcheck source=qs-sandbox.sh
source "$root/scripts/dev/qs-sandbox.sh"

command -v qs >/dev/null 2>&1 || { echo "check-widget: qs not found, widget check skipped" >&2; exit 0; }

work="$(mktemp -d)"
# Its own runtime dir, kept short: Quickshell's IPC socket goes in it.
run="$(mktemp -d /tmp/rv.XXXX)"
trap 'rm -rf "$work" "$run"' EXIT
mkdir -p "$work/cfg" "$work/home"
cp -a "$root"/{assets,components,lib,panels,plugins,scripts,services,themes,widgets} "$work/cfg/"

# Quickshell registers a qs.<dir> module only for folders the shell's own
# files import (it scans from shell.qml), so import them here as the real
# shell.qml does through its panels: a widget's `import qs.lib` resolves.
cat > "$work/cfg/shell.qml" <<EOF
import QtQuick
import Quickshell
import "services" as Services
import "lib" as Lib
import "components" as Components
import "components/bar" as BarUi
import "components/settings" as SettingsUi
import "panels" as Panels
ShellRoot {
    Lib.UserWidgetManifest {
        id: manifest
        folder: Quickshell.env("REVENANT_CHECK_WIDGET")
        onResultChanged: if (result?.error) console.warn("RESULT: " + result.error)
    }
    FloatingWindow {
        implicitWidth: 600; implicitHeight: 40; visible: true
        Row {
            anchors.fill: parent
            Loader {
                id: loader
                height: parent.height
                source: manifest.result?.entry ? manifest.widgetUrl : ""
                onLoaded: {
                    const entry = manifest.result.entry;
                    const instance = { id: "check", type: entry.type, style: "underline",
                                       color: "auto", iconSet: "auto", surface: "inherit" };
                    for (const row of entry.options)
                        if (row.key != null && row.fallback != null) instance[row.key] = row.fallback;
                    if ("instance" in item) item.instance = instance;
                }
            }
        }
    }
    Timer {
        interval: $settle_s * 1000; running: !!manifest.result?.entry
        onTriggered: {
            if (loader.status !== Loader.Ready) {
                console.warn("RESULT: did not load (status " + loader.status + ")");
                return;
            }
            const icons = [["widget.json icon", manifest.result.entry.icon], ["Widget.qml icon", loader.item.icon || ""]];
            for (const [where, key] of icons)
                if (key && !(key in Services.Icons.map))
                    console.warn("BADICON: " + where + " \"" + key + "\" is not an Icons key; use one of: "
                        + Object.keys(Services.Icons.map).join(" "));
            // What it shows after its first poll: a fallback ("0", "--") here means its data didn't arrive.
            const shown = typeof loader.item.text === "string"
                ? ", shows \"" + loader.item.text.replace(/<[^>]*>/g, "") + "\"" : "";
            console.warn("RESULT: loaded, width " + loader.item.implicitWidth + shown);
        }
    }
}
EOF

dbus=()
command -v dbus-run-session >/dev/null 2>&1 && dbus=(dbus-run-session --)
box="$work/home"
HOME="$box" XDG_CONFIG_HOME="$box/.config" XDG_CACHE_HOME="$box/.cache" XDG_STATE_HOME="$box/.state" \
    XDG_RUNTIME_DIR="$run" PATH="$root/tests/bin:$PATH" I3SHELL_TEST=1 QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software \
    REVENANT_CHECK_WIDGET="$folder" setsid "${dbus[@]}" qs -p "$work/cfg" >"$work/raw.log" 2>&1 &
pid=$!
await_result "$pid" "$work/raw.log" $((settle_s + 20))
stop_group "$pid"
log="$(sed 's/\x1b\[[0-9;]*m//g' "$work/raw.log")"

problems="$(grep -F "$folder/" <<<"$log" | grep -viE 'DEBUG|INFO' || true)"
result="$(grep -o 'RESULT: .*' <<<"$log" | head -1 || true)"
badicons="$(grep -o 'BADICON: .*' <<<"$log" | sed 's/^BADICON: //' || true)"
[[ -n $badicons ]] && problems="${problems:+$problems$'\n'}$badicons"
if [[ $result == "RESULT: loaded"* && -z $problems ]]; then
    echo "check-widget: $(basename "$folder") ok (${result#RESULT: })"
    exit 0
fi
echo "check-widget: $(basename "$folder") FAILED${result:+: ${result#RESULT: }}" >&2
[[ -n $problems ]] && echo "$problems" >&2
[[ -z $result ]] && tail -15 <<<"$log" >&2
exit 1
