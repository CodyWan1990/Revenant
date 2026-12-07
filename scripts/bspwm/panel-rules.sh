#!/bin/sh
# Compatibility for older bspwmrc files that registered panel rules.
if [ "${1:-}" = --register ]; then
    version=$(bspwm -v) || exit 1
    case $version in
        0.9.[0-9]|0.9.[0-9]-*)
            current=$(bspc config external_rules_command) || exit 1
            if [ -z "$current" ]; then
                bspc config external_rules_command "$0"
            elif [ "$current" != "$0" ]; then
                printf '%s\n' 'Call the Revenant panel-rules.sh helper from your existing BSPWM external rules.' >&2
            fi
            ;;
        *)
            for rule in '*:*:revenant' '*:*:revenant-shot'; do
                bspc rule -r "$rule" 2>/dev/null || :
            done
            bspc rule -a '*:*:revenant' state=floating center=on border=off focus=on
            bspc rule -a '*:*:revenant-shot' state=floating layer=above border=off focus=on
            ;;
    esac
    exit $?
fi

title=$(LC_ALL=C xprop -notype -id "$1" _NET_WM_NAME WM_NAME 2>/dev/null |
    sed -nE '/^(_NET_)?WM_NAME = /{s///;p;q;}')
case $title in
    '"revenant"') printf '%s\n' 'state=floating center=on border=off focus=on' ;;
    '"revenant-shot"') printf '%s\n' 'state=floating layer=above border=off focus=on' ;;
esac
