#!/usr/bin/env bash
# CPU stats as JSON: { freqGhz, temp, model, cores }. Usage comes from
# /proc/stat in services/SystemStats.qml (over the whole poll interval).
set -euo pipefail

cores=$(nproc)
{
    IFS= read -r model
    IFS= read -r freq
} < <(awk -F: '
    /model name/ && !found {
        model = substr($0, index($0, ":") + 1)
        sub(/^ */, "", model)
        gsub(/"/, "", model)
        found = 1
    }
    /cpu MHz/ { sum += $2; count++ }
    END { printf "%s\n%.2f\n", model, count ? sum / count / 1000 : 0 }
' /proc/cpuinfo)

temp=0
# Prefer the CPU package sensor from hwmon (k10temp/zenpower/coretemp). AMD's
# k10temp lives in hwmon, not thermal_zone (which is often just acpitz).
for h in /sys/class/hwmon/hwmon*; do
    [[ -r "$h/name" ]] || continue
    case "$(< "$h/name")" in
        k10temp|zenpower|coretemp) ;;
        *) continue ;;
    esac
    # Pick the Tctl / Tdie / Package label if present, else temp1_input.
    pick=""
    for l in "$h"/temp*_label; do
        [[ -r "$l" ]] || continue
        case "$(< "$l")" in
            Tctl|Tdie|*Package*) pick="${l%_label}_input"; break ;;
        esac
    done
    [[ -z "$pick" && -r "$h/temp1_input" ]] && pick="$h/temp1_input"
    [[ -n "$pick" && -r "$pick" ]] && { temp=$(( $(< "$pick") / 1000 )); break; }
done
# Fall back to a CPU-ish thermal zone, then zone0.
if (( temp == 0 )); then
    for z in /sys/class/thermal/thermal_zone*; do
        [[ -r "$z/type" && -r "$z/temp" ]] || continue
        case "$(< "$z/type")" in
            *x86_pkg_temp*|*coretemp*|*k10temp*|*cpu*|*CPU*)
                temp=$(( $(< "$z/temp") / 1000 )); break ;;
        esac
    done
fi

printf '{"freqGhz":"%s","temp":%d,"model":"%s","cores":%d}\n' \
    "$freq" "$temp" "$model" "$cores"
