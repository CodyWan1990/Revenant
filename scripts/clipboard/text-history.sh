#!/usr/bin/env bash
# Run CopyQ in a private session so the text history stays in the runtime directory.
set -euo pipefail

dir=${1:?missing clipboard runtime directory}
shift
command -v copyq >/dev/null || exit 3
export COPYQ_SETTINGS_PATH="$dir"
export XDG_DATA_HOME="$dir/data" XDG_STATE_HOME="$dir/state" XDG_CACHE_HOME="$dir/cache"
export COPYQ_ITEM_DATA_PATH="$dir/items" COPYQ_LOG_DIR="$dir/log"
# Save plain text on newer CopyQ releases. Older releases use the plugin settings below.
export COPYQ_CLIPBOARD_MIME_SIZE_LIMIT='image/.*:0;text/html.*:0;.*:1M'

if [[ ${1:-} == start ]]; then
    umask 077
    mkdir -p -- "$dir"
    [[ -O $dir && ! -L $dir ]] || exit 3
    chmod 700 -- "$dir"
    settings="$dir/copyq-revenant"
    mkdir -p -- "$settings"
    [[ -O $settings && ! -L $settings ]] || exit 3
    config="$settings/copyq-revenant.ini"
    if [[ ! -e $config && ! -L $config ]]; then
        (set -o noclobber; cat > "$config" <<'CONFIG'
[Options]
disable_tray=true
hide_main_window=true
check_selection=false
clipboard_tab=History
tabs=History
maxitems=100

[Plugins]
itemdata\enabled=false
itemimage\enabled=false
itemweb\enabled=false
CONFIG
        ) || [[ -f $config && ! -L $config ]]
    fi
    [[ -f $config && ! -L $config ]] || exit 3
    exec copyq --session=revenant
fi

exec copyq --session=revenant eval -- "$(< "${0%/*}/text-history.js")" "$@"
