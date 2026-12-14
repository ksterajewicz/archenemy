#!/usr/bin/env bash
# =============================================
#   Test klawiszy jasności bez sesji Hyprlanda. Sprawdzamy stan wyjść i
#   jasność po akcji, w tym po odpowiedzi IPC ok bez zmiany monitora.
# =============================================

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tests/lib/environment.sh
source "$REPO/tests/lib/environment.sh"
T="$(mktemp -d)" || exit 1
trap 'rm -rf "$T"' EXIT
test_environment_init "$T" || exit 1

A="$HOME/archenemy"
D="$A/data/monitors"
LUA="$A/config/hypr/monitorshyprl.lua"
OSD="$HOME/.config/swayosd/config.toml"
mkdir -p "$A" "$D" "${LUA%/*}" "${OSD%/*}" "$T/bin"
ln -s "$REPO/scripts" "$A/scripts"
for mock in hyprctl brightnessctl swayosd-client; do
    ln -s "$REPO/tests/lib/mock_laptop_screen.py" "$T/bin/$mock"
done
export PATH="$T/bin:$PATH" HYPRLAND_INSTANCE_SIGNATURE=laptop-screen-test
export XDG_CONFIG_DIRS="$T/etc/xdg" MOCK_LAPTOP_SCREEN="$T/effects.json"

reset() {
    rm -f -- "$XDG_RUNTIME_DIR"/archenemy-laptop-screen-* "$OSD"
    printf 'MONITOR=eDP-2\nDESCRIPTION=Test Panel 123\nRESOLUTION=1920x1200\nRATE=59.9\nPOSITION=-1280x120\nSCALE=1.5\nORDER=1\n' > "$D/panel.dat"
    (
        # shellcheck source=scripts/hypr/lib/monitor-id.sh
        source "$A/scripts/hypr/lib/monitor-id.sh"
        # shellcheck source=scripts/hypr/lib/gen-monitors.sh
        source "$A/scripts/hypr/lib/gen-monitors.sh"
        generate_monitors_conf "$LUA" "$D"
    ) || exit 1
    cat > "$MOCK_LAPTOP_SCREEN" <<EOF
{
 "brightness": $1,
 "monitors": [
    {"name":"eDP-1","description":"Test Panel 123 (eDP-1)","disabled":false,"dpmsStatus":true,"mirrorOf":"none"},
    {"name":"DP-3","description":"Test External 456 (DP-3)","disabled":false,"dpmsStatus":true,"mirrorOf":"none"}
 ]
}
EOF
}

change_mock() {
    python3 -c 'import json, sys; from pathlib import Path
p = Path(sys.argv[1]); state = json.loads(p.read_text()); exec(sys.argv[2]); p.write_text(json.dumps(state))' \
        "$MOCK_LAPTOP_SCREEN" "$1"
}

effect() {
    python3 -c 'import json, sys
with open(sys.argv[1]) as f: state = json.load(f)
panel, external = state["monitors"]
sys.exit(not eval(sys.argv[2]))' "$MOCK_LAPTOP_SCREEN" "$1"
}

key() { "$A/scripts/hypr/laptop-screen.sh" "$@"; }
PASS=0 FAIL=0 SKIP=0
skip() { SKIP=$((SKIP + 1)); printf '  ? skip: %s\n' "$1"; }
check() {
    local label="$1"; shift
    if "$@"; then
        PASS=$((PASS + 1)); printf '  ✓ %s\n' "$label"
    else
        FAIL=$((FAIL + 1)); printf '  ✗ %s\n' "$label"
        cat "$MOCK_LAPTOP_SCREEN"
        printf '\n'
    fi
}

reset 26; key down tap-1
check 'naciśnięcie powyżej minimum obniża jasność do zaokrąglonego progu 5%' effect 'state["brightness"] == 13 and not panel["disabled"]'
key down tap-2
check 'kolejne naciśnięcie wyłącza panel po EDID mimo zmiany nazwy złącza' effect 'panel["disabled"] and not external["disabled"] and state["evals"] == 1'
key up
check 'up przywraca tryb, odświeżanie, pozycję i skalę z pliku maszynowego' effect 'not panel["disabled"] and (panel["width"], panel["height"], panel["refreshRate"], panel["x"], panel["y"], panel["scale"]) == (1920, 1200, 59.9, -1280, 120, 1.5) and state["brightness"] == 26'
key up
check 'up na włączonym panelu zwiększa jasność o zwykły krok' effect 'not panel["disabled"] and state["brightness"] == 39'

reset 39; key down held repeat
check 'spóźniony start pierwszego procesu nie pozwala powtórzeniu go wyprzedzić' effect 'state["brightness"] == 39 and not panel["disabled"]'
key down held; key down held repeat; key down held repeat
check 'powtórzenia tej samej serii dochodzą do minimum i zatrzymują się na nim' effect 'state["brightness"] == 13 and not panel["disabled"]'
key down new
check 'nowe naciśnięcie po serii powtórzeń wyłącza ekran' effect 'panel["disabled"]'
key recover
check 'zdarzenie usunięcia panelu przy aktywnym zewnętrznym nie cofa wyłączenia' effect 'panel["disabled"]'
change_mock 'state["connected"] = False'; key recover
check 'odłączenie ostatniego zewnętrznego przywraca panel oraz jasność' effect 'not panel["disabled"] and state["brightness"] == 26'

reset 13; change_mock 'state["connected"] = False'; key down
check 'jedyny aktywny panel pozostaje włączony' effect 'not panel["disabled"] and "evals" not in state'
reset 13; change_mock 'state["monitors"][1]["dpmsStatus"] = False'; key down
check 'zewnętrzny w DPMS off nie spełnia bezpiecznika' effect 'not panel["disabled"] and "evals" not in state'
reset 13; change_mock 'state["monitors"][1]["name"] = "FALLBACK"'; key down
check 'wirtualny ekran awaryjny nie spełnia bezpiecznika' effect 'not panel["disabled"] and "evals" not in state'
reset 13; change_mock 'state["monitors"][1].update(name="Virtual", hardwareDetails={"backend": "headless"})'; key down
check 'wyjście headless o własnej nazwie nie spełnia bezpiecznika (0.57)' effect 'not panel["disabled"] and "evals" not in state'
reset 13; change_mock 'state["monitors"][1].update(name="Virtual", description="")'; key down
check 'wyjście bez opisu i typu backendu nie spełnia bezpiecznika (0.56)' effect 'not panel["disabled"] and "evals" not in state'
reset 13; change_mock 'state["monitors"][1]["description"] = "Test Panel 123 (DP-3)"'; key down
check 'niejednoznaczny EDID pozostawia zwykłą zmianę jasności' effect 'not panel["disabled"] and "evals" not in state'
reset 13; sed -i '/^DESCRIPTION=/d' "$D/panel.dat"; key down
check 'stary zapis bez EDID pozostawia zwykłą zmianę jasności' effect 'not panel["disabled"] and "evals" not in state'

reset 0; printf '[server]\nmin_brightness = 0\n' > "$OSD"
change_mock 'state.update(floor=0, ignore_raise=True)'; key down; key up
check 'próg z konfiguracji i odczyt awaryjnego podniesienia jasności po zerze' effect 'not panel["disabled"] and state["evals"] == 1 and state["brightness"] == 13'
reset 13; change_mock 'state["unplug_on_eval"] = True'; key down || :
check 'odpięcie ostatniego zewnętrznego podczas wyłączania cofa zmianę' effect 'not panel["disabled"] and state["brightness"] == 26'
reset 13; change_mock 'state["ignore_eval"] = True'
reject_false_success() { ! key down && effect 'not panel["disabled"] and state["evals"] == 1'; }
check 'ok z eval bez zmiany stanu nie jest sukcesem' reject_false_success
reset 13; key down; hyprctl reload >/dev/null; key up
check 'ręczny reload przywraca panel i kolejny up działa zwyczajnie' effect 'not panel["disabled"] and state["brightness"] == 26'

if command -v lua5.4 >/dev/null 2>&1; then
    lua_callbacks() {
        lua5.4 - "$REPO/config/hypr/keyboard.lua" <<'LUA'
local trigger, release, removed, up
local calls = {}
hl = {
    exec_cmd = function(command) calls[#calls + 1] = command end,
    dsp = { exec_cmd = function(command) return command end },
    on = function(event, fn) if event == "monitor.removed" then removed = fn end end,
    bind = function(key, fn, opts)
        if key == "XF86MonBrightnessUp" then
            assert(opts.repeating)
            up = fn
        elseif key == "XF86MonBrightnessDown" then
            if opts.release then release = fn else assert(opts.repeating); trigger = fn end
        end
    end,
}
dofile(arg[1])
trigger(); trigger(); release(); trigger(); removed()
local first = assert(calls[1]:match("laptop%-screen%.sh down ([%x]+%-1)$"))
assert(calls[2]:sub(-#first - 7) == first .. " repeat")
assert(calls[3]:match("laptop%-screen%.sh down [%x]+%-2$"))
assert(calls[4]:match("laptop%-screen%.sh recover$"))
assert(up:match("laptop%-screen%.sh up$"))
LUA
    }
    check 'bindy Lua rozróżniają pierwsze naciśnięcie, powtórzenie i puszczenie' lua_callbacks
else
    skip 'lua5.4 is not installed — bindy Lua nie zostały wykonane'
fi

echo ""
echo "passed: $PASS, failed: $FAIL, skipped: $SKIP"
(( FAIL == 0 ))
