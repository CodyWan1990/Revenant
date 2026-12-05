#!/usr/bin/env bash
# Stable ownership checks for QML patterns that have intentionally been shared.
set -euo pipefail

# The shell's directory: the nearest one up from here holding shell.qml.
shell_root() { local d; d=$(cd "$(dirname "$(readlink -f "$0")")" && pwd); while [[ ! -e $d/shell.qml && $d != / ]]; do d=$(dirname "$d"); done; printf '%s\n' "$d"; }
root="$(shell_root)"
fail=0

problem() {
    echo "architecture: $*" >&2
    fail=$((fail + 1))
}

mapfile -t mpris_owners < <(rg -l '^import Quickshell\.Services\.Mpris' "$root" --glob '*.qml' | sort)
[[ ${#mpris_owners[@]} -eq 1 && ${mpris_owners[0]} == "$root/services/Media.qml" ]] \
    || problem "services/Media.qml must be the only direct MPRIS importer"

mapfile -t safe_markup_owners < <(rg -l 'Fmt\.(safeMarkup|openableUrl)' "$root" --glob '*.qml' | sort)
[[ ${#safe_markup_owners[@]} -eq 1 && ${safe_markup_owners[0]} == "$root/components/NotificationContent.qml" ]] \
    || problem "components/NotificationContent.qml must own notification markup and URL handling"

[[ $(rg -c 'BarUi\.BarSection[[:space:]]*\{' "$root/panels/TopBar.qml") -eq 3 ]] \
    || problem "TopBar must contain exactly three shared BarSection instances"
rg -q 'delegate:[[:space:]]*Loader' "$root/panels/TopBar.qml" \
    && problem "TopBar contains an inline widget Loader instead of BarSection"

# Settings window pages must be SettingsPages: that is what gives them the
# keyboard row cursor SettingsWindow drives. (BarWidgetsPage uses KeyNavCursor itself.)
shopt -s nullglob
plugin_pages=("$root"/plugins/*/*Page.qml)
plugin_manifests=("$root"/plugins/*/*Plugin.qml)
shopt -u nullglob
for page in "$root"/panels/settings/pages/*.qml "${plugin_pages[@]}"; do
    [[ $(basename "$page") == BarWidgetsPage.qml ]] && continue   # drives KeyNavCursor itself
    rg -q '^SettingsUi\.SettingsPage[[:space:]]*\{' "$page" \
        || problem "${page#"$root/"} must use SettingsPage"
done

# services/Wm.qml is the only window-manager seam, with its backends in
# services/wm/ (the i3 config editors are Python scripts, not QML services),
# so no paw/niri service may survive. Only services/wm/*.qml may run a WM's
# IPC tool from QML: no string literal elsewhere may name one (as an argv
# element or inside an `sh -c` script), nor start `i3` itself. The one
# exception is services/Wm.qml's detection probe, exempt as that exact line
# (WM_PROBE_LINE: change both together). Comments and regex literals are
# fine; .qml and .js files are scanned, scripts/ are exempt (they are
# .sh/.py). Shell QML uses Services.Wm, not the deprecated
# Services.I3 forwarder.
WM_PROBE_LINE='property var probeCommand: ["sh", "-c", "command -v i3 >/dev/null && exec i3 --get-socketpath >/dev/null"]'
wm_hits="$(WM_PROBE_LINE="$WM_PROBE_LINE" python3 -B - "$root" <<'EOF'
import os, re, sys
from pathlib import Path

root = Path(sys.argv[1])
probe = os.environ["WM_PROBE_LINE"]
tool = re.compile(r"\b(i3-msg|bspc|awesome-client|wmctrl|herbstclient)\b"
                  r"|(^|[\s;&|(`])i3\s+-")       # `i3 --…` / `i3 -C` in a script
literal = re.compile(r'"(?:\\.|[^"\\\n])*"' r"|'(?:\\.|[^'\\\n])*'" r"|`(?:\\.|[^`\\])*`")

# A `/` starts a regex literal (not a division) after one of these or one of
# these keywords, as in JS's grammar.
regex_after = set("(,=:[!&|?{};+-*%~^<>")
regex_keywords = {"return", "typeof", "case", "in", "of", "delete", "void", "throw", "new", "else", "do"}
regex_body = re.compile(r"/(?:\\.|\[(?:\\.|[^\]\\\n])*\]|[^/\\\n\[])+/[a-z]*")

def regex_starts(out):
    """Would a `/` here start a regex literal? `out` is the code before it."""
    before = "".join(out[-64:]).rstrip()
    # `n++ / 2`: after a postfix ++/-- a `/` divides (`++ /re/` isn't valid JS).
    if before.endswith(("++", "--")):
        return False
    if not before or before[-1] in regex_after:
        return True
    word = re.search(r"[A-Za-z_$][\w$]*$", before)
    return bool(word) and word.group(0) in regex_keywords

def code_only(text):
    """`text` with // and /* */ comments and regex literal bodies blanked
    (strings kept), so neither a `//` inside a regex starts a comment nor a
    quote inside one starts a string."""
    out, i, n = [], 0, len(text)
    while i < n:
        c = text[i]
        if c in "\"'`":
            m = literal.match(text, i)
            j = m.end() if m else i + 1
            out.append(text[i:j]); i = j
        elif c == "/" and not text.startswith(("//", "/*"), i) and regex_starts(out) \
                and (m := regex_body.match(text, i)):
            out.append("/" + " " * (m.end() - i - 2) + "/"); i = m.end()
        elif text.startswith("//", i):
            j = text.find("\n", i); j = n if j < 0 else j
            out.append(" " * (j - i)); i = j
        elif text.startswith("/*", i):
            j = text.find("*/", i + 2); j = n if j < 0 else j + 2
            out.append(re.sub(r"[^\n]", " ", text[i:j])); i = j
        else:
            out.append(c); i += 1
    return "".join(out)

for path in sorted([*root.rglob("*.qml"), *root.rglob("*.js")]):
    rel = path.relative_to(root).as_posix()
    if rel.startswith(("services/wm/", "tests/", "examples/")):
        continue
    lines = code_only(path.read_text(encoding="utf-8")).split("\n")
    for number, line in enumerate(lines, 1):
        if rel == "services/Wm.qml" and line.strip() == probe:
            continue
        for m in literal.finditer(line):
            text = m.group(0)[1:-1]
            # "i3" alone is also the backend id; as argv[0] it starts i3.
            argv0 = text == "i3" and line[:m.start()].rstrip().endswith("[")
            if argv0 or tool.search(text):
                print(f"{rel}:{number}: {line.strip()[:120]}")
                break
EOF
)" || problem "the WM IPC tool check could not run"
while IFS= read -r hit; do
    [[ -n $hit ]] && problem "$hit: a WM IPC tool is named outside services/wm/ (go through Services.Wm)"
done <<< "$wm_hits"
rg -n 'Services\.I3\b' "$root" --glob '*.qml' --glob '!services/I3.qml' --glob '!tests/**' \
    && problem "shell QML uses the deprecated Services.I3 (use Services.Wm)"
rg -q 'Services\.(Paw|PawConfig|Outputs|Xkb|Niri)\b' "$root" --glob '*.qml' \
    && problem "a paw/niri compositor service reference survived the port"
rg -q 'Quickshell\.Wayland|WlrLayershell' "$root" --glob '*.qml' \
    && problem "Wayland-only API in an X11 shell"
# …and the Wayland CLI tools nirishell used; the X11 equivalents are xclip /
# clipmenu, maim / slop, xdotool and scripts/theming/wallpaper.sh.
rg -q '\b(wl-copy|wl-paste|cliphist|grim|slurp|swaybg|swww|wtype|ydotool|niri)\b' "$root" \
    --glob '*.qml' --glob '*.sh' --glob '!check-architecture.sh' \
    && problem "a Wayland-only tool is called (use the X11 equivalent)"

# services/WidgetCatalog.qml is the one widget registration: every entry's
# file must exist, and every widgets/*.qml must be some entry's file.
mapfile -t catalog_files < <(rg -o '\bfile: "[^"]+"' -r '$0' "$root/services/WidgetCatalog.qml" \
    | sed 's/file: "\(.*\)"/\1/' | sort -u)
for file in "${catalog_files[@]}"; do
    [[ -f "$root/widgets/$file" ]] || problem "WidgetCatalog names widgets/$file, which does not exist"
done
for widget in "$root"/widgets/*.qml; do
    printf '%s\n' "${catalog_files[@]}" | grep -qxF "$(basename "$widget")" \
        || problem "widgets/$(basename "$widget") has no WidgetCatalog entry"
done
# A widget's file is named after its catalog type (type "diskUsage" ->
# DiskUsage.qml); `optionsFrom` aliases (spacer) share their source's file.
while IFS=$'\t' read -r type file; do
    want="$(tr '[:lower:]' '[:upper:]' <<< "${type:0:1}")${type:1}.qml"
    [[ $file == "$want" ]] || problem "widget type $type should live in widgets/$want, not $file"
done < <(rg -o 'type: "[A-Za-z]+", name: "[^"]*", icon: "[^"]*", file: "[^"]+"(, hidden: true, optionsFrom)?' \
    "$root/services/WidgetCatalog.qml" | grep -v 'optionsFrom' \
    | sed -E 's/type: "([^"]+)".*file: "([^"]+)".*/\1\t\2/')
# Text sizes come from Services.Ui (textBody, textTitle, …, or Ui.px(n)),
# so Settings → Fonts → Panel text size scales them; bar text follows
# Settings.fontSize. A literal pixel size skips both, also inside an
# expression (`cond ? 18 : 15`, `x ?? 12`, `Math.max(10, x)`). Only a number
# in a value position counts: operands of * / + - scale a size that already
# came from somewhere (`Math.round(0.6 * size)`, on either side of the
# operator), Ui.px(…) is the allowed form even with calls inside it
# (`Ui.px(Math.max(10, n))`; perl's recursive pattern strips nested
# parentheses), and 0 is an "unset" fallback, not a size. (Checks the line
# holding `pixelSize:`.)
command -v perl >/dev/null 2>&1 || { echo "architecture: perl is required for the pixelSize check" >&2; exit 1; }
while IFS= read -r hit; do
    expr="$(perl -pe 's/Ui\.px(\((?:[^()]++|(?1))*\))//g' <<< "${hit#*pixelSize:}")"
    grep -oE '(^|[?:(,|])[[:space:]]*\(*[[:space:]]*[0-9]+(\.[0-9]+)?[[:space:]]*[*/+-]?' <<< "$expr" \
        | grep -vE '[*/+-]$' | grep -qE '[1-9]' \
        && problem "a literal font pixelSize (use Services.Ui.text* or Ui.px()) at $(cut -d: -f1,2 <<< "$hit")"
done < <(rg -n --no-heading 'pixelSize:' "$root" --glob '*.qml' --glob '!tests/**' | sed "s|^$root/||")
rg -q 'widgetRegistry|inlineWidgets|widgetSpecs|availableWidgets|widgetInfo' "$root" --glob '*.qml' \
    && problem "a widget list outside services/WidgetCatalog.qml"

rg -q '^[[:space:]]*component[[:space:]]+[A-Za-z]' "$root/panels" "$root/widgets" --glob '*.qml' \
    && problem "panels/widgets contain a named inline component that belongs in components/"

rg -q 'id:[[:space:]]*(boolComp|sliderComp|paletteComp|presetComp|textComp|noteComp)' \
    "$root/panels/settings/pages/BarWidgetsPage.qml" \
    && problem "settings tabs contain obsolete inline option editors"

rg -q 'launcher\.gridStep|function[[:space:]]+gridStep' "$root/panels/AppLauncher.qml" "$root/panels/launcher" --glob '*.qml' \
    && problem "launcher views must consume Ui.gridStep directly"

# Every component (components/, its area folders, lib/) has a user: Name { or
# Alias.Name { / property Alias.Name, or a Loader by path (`source:
# ".../Name.qml"`: SystemTray loads TintedIcon that way so a missing
# QtQuick.Effects module degrades to a plain icon).
while IFS= read -r component; do
    name="$(basename "$component" .qml)"
    if ! rg -q "(\\b\\w+\\.)?${name}[[:space:]]*\\{|property[[:space:]]+(\\w+\\.)?${name}\\b|/${name}\\.qml\"" "$root" \
            --glob '*.qml' --glob "!${component#"$root/"}"; then
        problem "${component#"$root/"} has no QML consumer"
    fi
done < <(find "$root/components" "$root/lib" -name '*.qml' | sort)

# The bundled Material Symbols font is subset to lib/MaterialCodepoints.js,
# so a Settings sidebar icon name missing there renders as nothing.
while IFS= read -r icon; do
    grep -qE "^[[:space:]]+${icon}:" "$root/lib/MaterialCodepoints.js" \
        || problem "services/SettingsTabs.qml: material icon \"$icon\" is not in lib/MaterialCodepoints.js (the font is subset to it)"
done < <(grep -hoE 'material: "[a-z_0-9]+"' "$root/services/SettingsTabs.qml" "${plugin_manifests[@]}" | cut -d'"' -f2 | sort -u)

# Qt's JavaScript engine (V4) lacks some newer built-ins; calling one throws
# a TypeError at run time that qmllint doesn't see (the user-widget watchers
# and the theme dropdowns each broke this way). Comments are fine.
while IFS= read -r hit; do
    problem "${hit%%|*}: Qt's JS engine has no ${hit##*|} (use a loop or reduce)"
done < <(rg -n --no-heading -o '^[^/]*?(Object\.fromEntries|\.flatMap)\(' \
    "$root" --glob '*.qml' --glob '*.js' --glob '!examples/**' --replace '$1' 2>/dev/null | sed -E "s|^$root/([^:]+):([0-9]+):|\\1:\\2\||")

# Quickshell writes a qmldir for each directory its scanner reaches from
# shell.qml; a directory only Settings pages import (loaded by URL, never
# scanned) needs a hand-written one, or its files can't see each other
# ("X is not a type"). A file missing from a hand-written qmldir is the same
# break, so each one must list every .qml beside it.
while IFS= read -r qmldir; do
    dir="$(dirname "$qmldir")"
    for file in "$dir"/*.qml; do
        grep -qE "[[:space:]]$(basename "$file")\$" "$qmldir" \
            || problem "${qmldir#"$root/"} doesn't list $(basename "$file")"
    done
done < <(find "$root" -name qmldir -not -path '*/tests/*' | sort)

if [[ $fail -gt 0 ]]; then
    echo "architecture: $fail ownership check(s) failed" >&2
    exit 1
fi
echo "architecture: shared-component ownership checks passed"
