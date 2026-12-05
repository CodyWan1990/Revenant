#!/usr/bin/env bash
# Render a KDE scheme from a slot name and nine validated #rrggbb colours.
set -euo pipefail
rgb() { local h=${1#\#}; printf '%d,%d,%d' "0x${h:0:2}" "0x${h:2:2}" "0x${h:4:2}"; }
BG_=$(rgb "$2"); FG_=$(rgb "$3"); CM_=$(rgb "$4"); SL_=$(rgb "$5")
RD_=$(rgb "$6"); GN_=$(rgb "$7"); YL_=$(rgb "$8"); BL_=$(rgb "$9"); MV_=$(rgb "${10}")

# One [Colors:*] group: background normal/alternate, then shared foregrounds
kde_group() {   # name bg_normal bg_alt [fg_normal]
    cat <<G
[Colors:$1]
BackgroundAlternate=$3
BackgroundNormal=$2
DecorationFocus=$BL_
DecorationHover=$BL_
ForegroundActive=$BL_
ForegroundInactive=$CM_
ForegroundLink=$BL_
ForegroundNegative=$RD_
ForegroundNeutral=$YL_
ForegroundNormal=${4:-$FG_}
ForegroundPositive=$GN_
ForegroundVisited=$MV_

G
}

kde_scheme() {   # slot name
    cat <<K
[General]
ColorScheme=$1
Name=$1

[KDE]
contrast=4

[ColorEffects:Disabled]
Color=$BG_
ColorAmount=0
ColorEffect=0
ContrastAmount=0.65
ContrastEffect=1
IntensityAmount=0.1
IntensityEffect=2

[ColorEffects:Inactive]
ChangeSelectionColor=true
Color=$BG_
ColorAmount=0.025
ColorEffect=2
ContrastAmount=0.1
ContrastEffect=2
Enable=false
IntensityAmount=0
IntensityEffect=0

$(kde_group Window "$BG_" "$SL_")
$(kde_group View "$BG_" "$SL_")
$(kde_group Button "$SL_" "$BG_")
$(kde_group Header "$BG_" "$SL_")
$(kde_group "Header][Inactive" "$BG_" "$SL_")
$(kde_group Tooltip "$SL_" "$BG_")
$(kde_group Complementary "$BG_" "$SL_")
$(kde_group Selection "$BL_" "$SL_" "$BG_")
[WM]
activeBackground=$BG_
activeBlend=$FG_
activeForeground=$FG_
inactiveBackground=$BG_
inactiveBlend=$CM_
inactiveForeground=$CM_
K
}

kde_scheme "$1"
