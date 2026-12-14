#!/usr/bin/env bash
# =============================================
#   archenemy - laptop-screen.sh
#   Klawisze jasności z OSD i tymczasowe wyłączenie panelu laptopa.
#   `recover` z monitor.removed przywraca panel po utracie ostatniego
#   zewnętrznego wyjścia, również bez monitora renderującego klatki.
# =============================================

set -uo pipefail

ARCHENEMY_DIR="$HOME/archenemy"
# shellcheck source=scripts/hypr/lib/monitor-id.sh
source "$ARCHENEMY_DIR/scripts/hypr/lib/monitor-id.sh"
# shellcheck source=scripts/lib/runtime-dir.sh
source "$ARCHENEMY_DIR/scripts/lib/runtime-dir.sh"

action="${1:-}"
case "$action" in
    down) ordinary=lower ;;
    up) ordinary=raise ;;
    recover) ordinary= ;;
    *) exit 2 ;;
esac

adjust() { [[ -z "$ordinary" ]] || swayosd-client --brightness "$ordinary"; }

# Stan należy do instancji Hyprlanda. Blokada obejmuje zapis zamiaru,
# zmianę wyjścia i kontrolę skutku, także gdy w tym czasie nastąpi hotplug.
instance="${HYPRLAND_INSTANCE_SIGNATURE:-}"
if [[ ! "$instance" =~ ^[[:alnum:]_-]+$ ]] || ! runtime="$(archenemy_runtime_dir '')"; then
    adjust
    exit $?
fi
state="$runtime/archenemy-laptop-screen-$instance"
[[ "$action" != recover || -s "$state.off" ]] || exit 0
exec 9>"$state.lock" || exit 1

if [[ "${3:-}" == repeat ]]; then
    flock -n 9 || exit 0
    # Powtórzenie nie może wyprzedzić pierwszego procesu tej serii.
    [[ -f "$state.press" && $(<"$state.press") == "${2:-}" ]] || exit 0
else
    flock 9 || exit 1
    if [[ "$action" == down && -n "${2:-}" ]]; then
        printf '%s\n' "$2" > "$state.press" || exit 1
    fi
fi

# SwayOSD 0.3.0 wybiera domyślne urządzenie brightnessctl. Klasa backlight
# odróżnia panel od LED-ów klawiatury; odczyt zawiera bieżącą i maksymalną
# wartość surową. Przy innym urządzeniu zostawiamy zwykłe działanie SwayOSD.
read_brightness() {
    local info class
    info="$(brightnessctl -m info)" || return 1
    IFS=, read -r device class current _ maximum <<< "$info"
    [[ "$class" == backlight && "$current" =~ ^[0-9]+$ && "$maximum" =~ ^[1-9][0-9]*$ ]]
}

# Taka sama kolejność wyszukiwania config.toml jak w SwayOSD. Domyślne 5%
# i zaokrąglenie (wartość * maksimum + 50) / 100 pochodzą z SwayOSD 0.3.0.
read_minimum() {
    local percentage
    percentage="$(python3 -c '
import os, tomllib
from pathlib import Path

user_dir = os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config"
system_dirs = (os.environ.get("XDG_CONFIG_DIRS") or "/etc/xdg").split(":")
minimum = 5
for directory in (user_dir, *system_dirs):
    path = Path(directory) / "swayosd/config.toml"
    if directory and path.exists():
        with path.open("rb") as config:
            minimum = tomllib.load(config).get("server", {}).get("min_brightness", 5)
        break
if type(minimum) is not int or not 0 <= minimum <= 100:
    raise SystemExit(1)
print(minimum)
')" || return 1
    minimum=$(( (percentage * maximum + 50) / 100 ))
}

# `all` obejmuje również wyłączony panel. Wymagamy rozróżnialnego EDID
# oraz drugiego czynnego wyjścia z DPMS on, niezależnego od panelu.
read_outputs() {
    local outputs name
    outputs="$(hyprctl monitors all -j | python3 -c '
import json, sys

monitors = json.load(sys.stdin)
panels = [m for m in monitors if m["description"].startswith(sys.argv[1])]
if len(panels) != 1:
    raise SystemExit(1)
panel = panels[0]

def visible_external(m):
    if m is panel or m["disabled"] or not m["dpmsStatus"] or m["mirrorOf"] != "none":
        return False
    if m["name"] == "FALLBACK" or m["name"].startswith("HEADLESS-"):
        return False
    # Wyjście headless może mieć własną nazwę. W 0.56 brak pola backend,
    # a wyjście Aquamarine headless nie ma opisu EDID.
    backend = m.get("hardwareDetails", {}).get("backend")
    return backend != "headless" if backend is not None else bool(m["description"].strip())

others = sum(map(visible_external, monitors))
print(panel["name"], "off" if panel["disabled"] else "on", others)
' "${selector#desc:}")" || return 1
    read -r name panel others <<< "$outputs"
    is_internal_panel "$name"
}

restore_panel() {
    # Reload czyta oryginalną regułę maszynową i stosuje ją synchronicznie
    # również bez aktywnego wyjścia (eval czeka na klatkę renderera).
    hyprctl reload >/dev/null
    read_outputs && [[ "$panel" == on ]] || return 1
    rm -f -- "$state.off"

    swayosd-client --brightness raise
    read_brightness && read_minimum || return 1
    # Najmniej jeden krok SwayOSD ponad minimum, także gdy odczyt był poniżej
    # progu albo po zaokrągleniu standardowy krok nie zmienia poziomu.
    local step=$(( (5 * maximum + 50) / 100 )) target
    (( step > 0 )) || step=1
    target=$(( minimum + step ))
    (( target <= maximum )) || target=$maximum
    if (( current < target )); then
        brightnessctl --device "$device" --quiet set "$target"
        read_brightness || return 1
    fi
    (( current >= target ))
}

if [[ -s "$state.off" ]]; then
    selector="$(<"$state.off")"
    if read_outputs; then
        if [[ "$panel" == off ]]; then
            case "$action" in
                up) restore_panel; exit $? ;;
                recover) (( others > 0 )) || restore_panel; exit $? ;;
                down) exit 0 ;;
            esac
        fi
        # Ręczne przeładowanie już przywróciło panel.
        rm -f -- "$state.off"
    else
        # Bez jednoznacznego odczytu po hotplugu przywróć reguły z dysku.
        if [[ "$action" == recover ]]; then restore_panel; exit $?; fi
        adjust
        exit $?
    fi
fi

if [[ "$action" != down || "${3:-}" == repeat ]] ||
    ! read_brightness || ! read_minimum || (( current != minimum || minimum >= maximum )) ||
    ! selector="$(monitor_builtin_selector "$ARCHENEMY_DIR/data/monitors")" ||
    ! read_outputs || [[ "$panel" != on ]] || (( others == 0 )); then
    adjust
    exit $?
fi

# Po zleceniu obniżenia jeszcze raz sprawdź odczyt względem progu.
adjust || exit $?
read_brightness && (( current == minimum )) || exit 0
# Zapis przed eval: monitor.removed może przyjść już podczas wyłączania.
printf '%s\n' "$selector" > "$state.off" || exit 1
hyprctl eval "hl.monitor({ output = $(lua_string "$selector"), disabled = true })" >/dev/null
for (( attempt = 0; attempt < 20; attempt++ )); do
    if read_outputs; then
        (( others > 0 )) || break
        [[ "$panel" != off ]] || exit 0
    fi
    sleep 0.05
done
# Usuń także oczekującą regułę, gdy zewnętrzny ekran zniknął w trakcie eval.
restore_panel
exit 1
