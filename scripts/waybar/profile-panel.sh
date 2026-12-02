#!/usr/bin/env bash

# =============================================
#   archenemy - profile-panel.sh
#   Panel profilu zasilania: LPM na module custom/profileswitcher.
#   Standard kliknięć paska (decyzja właściciela 2026-12-02): PPM przełącza
#   albo wycisza, LPM otwiera panel modułu. Panelem profilu na laptopie
#   ASUS ROG jest rog-control-center; na innym sprzęcie panelu nie ma
#   i skrypt nic nie robi (kod 0, bez powiadomienia).
#
#   Sprzęt z data/hardware.dat czytany w RUNTIME, jak w profile-get.sh
#   i profile-switch.sh — bez podstawiania w czasie instalacji. Tą samą drogą
#   idzie klawisz ROG (XF86Launch1 w generowanym hardware-keys.lua).
#
#   Uruchamianie:
#   - w osobnej sesji (setsid -f): waybar przy przeładowaniu i wyjściu zabija
#     grupy procesów uruchomione z kliknięć (waybar 0.16.0, src/AModule.cpp,
#     ~AModule: killpg SIGTERM), więc panel uruchomiony wprost z "on-click"
#     znikałby przy każdym Super+T; pasek nie czeka też na panel;
#   - jedna instancja: rog-control-center sam pyta D-Bus sesji o działającą
#     instancję, każe jej otworzyć okno i wychodzi z kodem 0
#     (rog-control-center/src/main.rs 6.5.0: „App is already running …
#     opening the window”), więc kolejne kliknięcie pokazuje okno programu
#     schowanego w zasobniku. Blokada na czas startu (STARTUP_WINDOW s) chroni
#     przed dwoma procesami po podwójnym kliknięciu, zanim pierwsza instancja
#     zarejestruje się na D-Busie;
#   - wynik to odczytany stan, nie samo wywołanie: po oknie startu proces
#     żyje albo wyszedł z kodem 0 (przekazał okno działającej instancji).
#     Kod inny niż 0 w oknie startu (np. asusd nie działa) = powiadomienie.
#
#   Użycie: profile-panel.sh   (woła waybar i klawisz ROG; kod 0 = panel
#           uruchomiony albo sprzęt bez panelu, 1 = ASUS bez programu)
# =============================================

set -uo pipefail

SCRIPTS_DIR="$HOME/archenemy/scripts/waybar"
HARDWARE_DAT="$HOME/archenemy/data/hardware.dat"
PANEL="rog-control-center"
STARTUP_WINDOW=3
# Hak testowy tylko z ARCHENEMY_TEST=1 (tests/waybar-clicks.sh).
if [[ "${ARCHENEMY_TEST:-}" == 1 && "${ARCHENEMY_PANEL_WINDOW:-}" =~ ^[0-9]+$ ]]; then
    STARTUP_WINDOW=$ARCHENEMY_PANEL_WINDOW
fi

notify() {
    command -v notify-send >/dev/null 2>&1 && notify-send -a archenemy -u critical "archenemy" "$1"
    return 0
}

HW_PROFILE="universal"
[[ -f "$HARDWARE_DAT" ]] && HW_PROFILE="$(<"$HARDWARE_DAT")"
HW_PROFILE="${HW_PROFILE//[[:space:]]/}"
# Inny sprzęt niż ASUS ROG: moduł profilu nie ma panelu, LPM nic nie robi.
[[ "$HW_PROFILE" == "asus" ]] || exit 0

if ! command -v "$PANEL" >/dev/null 2>&1; then
    notify "$PANEL is not installed. Install the ASUS tools: bash ~/archenemy/install/asus-installation.sh"
    exit 1
fi

# Nadzorca startu — osobny proces w nowej sesji, żyje najwyżej STARTUP_WINDOW s.
if [[ "${1:-}" == "--supervise" ]]; then
    # Blokada tylko na czas startu, w prywatnym katalogu sesji (lib/runtime-dir.sh).
    # Bez flock albo katalogu — bez blokady (jedną instancję i tak trzyma program).
    # Panel dostaje 9>&-: z odziedziczonym deskryptorem trzymałby blokadę do
    # wyjścia i następne kliknięcie nie otworzyłoby jego okna.
    # shellcheck source=scripts/lib/runtime-dir.sh
    source "$SCRIPTS_DIR/../lib/runtime-dir.sh"
    locked=0
    if command -v flock >/dev/null 2>&1 && lock_dir="$(archenemy_runtime_dir)" \
        && { exec 9>>"$lock_dir/archenemy-profile-panel.lock"; } 2>/dev/null; then
        # Zajęta = poprzednie kliknięcie właśnie uruchamia panel.
        flock -n 9 || exit 0
        locked=1
    fi
    if (( locked )); then
        "$PANEL" </dev/null >/dev/null 2>&1 9>&- &
    else
        "$PANEL" </dev/null >/dev/null 2>&1 &
    fi
    pid=$!
    deadline=$(( SECONDS + STARTUP_WINDOW ))
    while kill -0 "$pid" 2>/dev/null && (( SECONDS < deadline )); do
        sleep 0.2
    done
    # Żyje po oknie startu = panel działa; nadzorca kończy, panel zostaje.
    kill -0 "$pid" 2>/dev/null && exit 0
    wait "$pid"; rc=$?
    (( rc == 0 )) && exit 0
    notify "$PANEL did not start (exit code $rc). It needs a running asusd — check: systemctl status asusd"
    exit 1
fi

if command -v setsid >/dev/null 2>&1; then
    setsid -f "$BASH" "${BASH_SOURCE[0]}" --supervise </dev/null >/dev/null 2>&1
else
    "$BASH" "${BASH_SOURCE[0]}" --supervise </dev/null >/dev/null 2>&1 &
fi
exit 0
