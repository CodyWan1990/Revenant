#!/bin/sh
if [ "$(cat "$HOME/legacy-control" 2>/dev/null)" = hold ]; then
    printf '%s %s\n' "$1" "$REVENANT_HOOKS_DISABLED" >> "$HOME/legacy-started"
    while [ "$(cat "$HOME/legacy-control" 2>/dev/null)" = hold ]; do sleep 0.05; done
fi
printf '%s %s\n' "$1" "$REVENANT_HOOKS_DISABLED" >> "$HOME/legacy-attempts"
