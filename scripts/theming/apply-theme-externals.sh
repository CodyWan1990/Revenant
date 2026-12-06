#!/usr/bin/env bash
# Compatibility entry point for applying personal hooks by theme slug.
set -eu
exec python3 -B "$(dirname "$(readlink -f "$0")")/theme-hooks.py" apply "$@"
