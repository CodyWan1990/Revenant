#!/usr/bin/env bash
# Push a colour scheme to everything outside the window manager, for
# switchers that have a palette but no Revenant theme file (awesome's
# switcher.sh). It runs only the user's hooks (<config>/hooks/theme.d/),
# honouring the switches in Settings -> Shell -> Plugins -> Personal.
#
# Usage: apply-theme.sh NAME BG FG COMMENT SELECTION RED GREEN YELLOW BLUE MAUVE CYAN
#        (hex, '#' optional)
set -euo pipefail
exec python3 -B "$(dirname "$(readlink -f "$0")")/theme-hooks.py" run "$@"
