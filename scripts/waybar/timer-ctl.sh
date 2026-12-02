#!/usr/bin/env bash

# =============================================
#   archenemy - timer-ctl.sh
#   Sterowanie timerem waybara (moduł custom/timer). Woła to pasek
#   (kliknięcia i scroll), skrót Super+Shift+T oraz TUI Super+A → [t] po
#   zmianie domyślnego czasu.
#
#   Użycie:
#     timer-ctl.sh toggle       LPM  — start / pauza / wznów
#     timer-ctl.sh reset        PPM  — stop, z powrotem na czas główny
#     timer-ctl.sh adjust +1    scroll ↑ — +1 minuta
#     timer-ctl.sh adjust -1    scroll ↓ — -1 minuta
#     timer-ctl.sh switch       Super+Shift+T — koniec bieżącej tury i od razu
#                               start drugiej (czas główny ↔ drugi czas)
#
#   Dwie tury (decyzja właściciela 2026-12-02): "work" = czas główny,
#   "break" = drugi czas (domyślnie 5 min, przerwa pomodoro), oba z TUI.
#   Po zerze licznik idzie dalej na minusie (timer.sh). `switch` po zerze
#   dolicza nadwyżkę do następnej tury w skali ustawionych czasów:
#     nadwyżka pracy X   → przerwa = drugi  + X · (drugi / główny)
#     nadwyżka przerwy Y → praca   = główny + Y · (główny / drugi)
#   (25:5 → 10 min ponad pracę = przerwa 7 min; 1 min ponad przerwę = praca
#   30 min), zaokrąglone do sekundy, najwyżej TIMER_MAX_MINUTES. `switch`
#   przed zerem, z pauzy przed zerem albo z zatrzymanego timera = następna
#   tura z domyślnym czasem. Timer wyłączony w TUI: `switch` nic nie zmienia
#   i podpowiada, gdzie go włączyć.
#
#   Scroll działa TYLKO gdy timer stoi albo jest zapauzowany przed zerem
#   (decyzja właściciela 2026-09-04) — podkręcanie biegnącego odliczania
#   w locie byłoby mylące, więc w stanie running to świadomy no-op.
#
#   Stan trzyma data/timer-state.dat (zapis atomowy w bibliotece), zmiana
#   idzie pod blokadą katalogu danych — tą samą co powiadomienie o zerze
#   w timer.sh. Po każdej zmianie leci signal 11 do waybara = pasek
#   przerysowuje się natychmiast, bez czekania na sekundowy interval.
# =============================================

set -uo pipefail

# shellcheck source=SCRIPTDIR/lib/timer-state.sh
source "$HOME/archenemy/scripts/waybar/lib/timer-state.sh"

CMD="${1:-}"
ARG="${2:-}"

case "$CMD" in
    toggle|reset|switch) ;;
    adjust)
        case "$ARG" in
            +1|1|-1) ;;
            *) echo "timer-ctl.sh: adjust wymaga +1 albo -1" >&2; exit 1 ;;
        esac
        ;;
    *)
        echo "Użycie: timer-ctl.sh {toggle|reset|adjust +1|adjust -1|switch}" >&2
        exit 1
        ;;
esac

# Skrót działa także wtedy, gdy modułu nie widać — bez tego ukryty timer
# ruszałby w tle i po kilku minutach wysyłał alarm „znikąd”.
if [[ "$CMD" == "switch" ]] && ! timer_enabled; then
    command -v notify-send >/dev/null 2>&1 && \
        notify-send -a archenemy "archenemy" "Timer is off. Turn it on in Super+A → [t]."
    exit 0
fi

# Odczyt, zmiana i zapis pod jedną blokadą; bez katalogu danych (pierwsze
# użycie) albo przy zajętej blokadzie — jak dawniej, bez niej.
mkdir -p "$TIMER_DATA_DIR" 2>/dev/null
timer_lock || true
timer_load_state
now="$(timer_now)"
duration_secs=$(( $(timer_duration_minutes) * 60 ))
changed=1

case "$CMD" in
    toggle)
        case "$TIMER_STATUS" in
            running)
                # Pauza: zamrażamy resztę policzoną z zegara ściennego. Po
                # zerze reszta jest ujemna — nadwyżka stoi, dopóki trwa pauza.
                TIMER_REMAINING=$(( TIMER_END - now ))
                TIMER_END=0
                TIMER_STATUS="paused"
                ;;
            paused)
                # Wznowienie, także nadwyżki (ujemna reszta = zero już minęło;
                # flaga powiadomienia zostaje, alarm tej tury nie wraca).
                TIMER_END=$(( now + TIMER_REMAINING ))
                TIMER_STATUS="running"
                ;;
            *)
                # Start. Zera ani czasu ujemnego nie da się wystartować —
                # wracamy wtedy do czasu głównego z TUI.
                (( TIMER_REMAINING <= 0 )) && TIMER_REMAINING="$duration_secs"
                TIMER_END=$(( now + TIMER_REMAINING ))
                TIMER_STATUS="running"
                TIMER_NOTIFIED=0
                ;;
        esac
        ;;
    reset)
        TIMER_STATUS="stopped"
        TIMER_PHASE="work"
        TIMER_REMAINING="$duration_secs"
        TIMER_END=0
        TIMER_NOTIFIED=0
        ;;
    adjust)
        # Tylko przy zatrzymanym/zapauzowanym odliczaniu (patrz nagłówek);
        # zapauzowanej nadwyżki scroll nie rusza.
        if [[ "$TIMER_STATUS" != "stopped" && "$TIMER_STATUS" != "paused" ]] || (( TIMER_REMAINING < 0 )); then
            changed=0
        else
            case "$ARG" in
                +1|1) TIMER_REMAINING=$(( TIMER_REMAINING + 60 )) ;;
                -1)   TIMER_REMAINING=$(( TIMER_REMAINING - 60 )) ;;
            esac
            # Dół 1 minuta (timer na zero jest bez sensu), góra jak w TUI.
            (( TIMER_REMAINING < 60 )) && TIMER_REMAINING=60
            (( TIMER_REMAINING > TIMER_MAX_MINUTES * 60 )) && TIMER_REMAINING=$(( TIMER_MAX_MINUTES * 60 ))
        fi
        ;;
    switch)
        # Nadwyżka bieżącej tury: running — z zegara, pauza — zamrożona
        # reszta, zatrzymany — brak (reszta dodatnia).
        remaining="$(timer_remaining_now)"
        over=0
        (( remaining < 0 )) && over=$(( -remaining ))
        current_minutes="$(timer_phase_minutes "$TIMER_PHASE")"
        TIMER_PHASE="$(timer_other_phase "$TIMER_PHASE")"
        next_minutes="$(timer_phase_minutes "$TIMER_PHASE")"
        TIMER_REMAINING=$(( next_minutes * 60 + $(timer_carry_seconds "$over" "$current_minutes" "$next_minutes") ))
        (( TIMER_REMAINING > TIMER_MAX_MINUTES * 60 )) && TIMER_REMAINING=$(( TIMER_MAX_MINUTES * 60 ))
        TIMER_END=$(( now + TIMER_REMAINING ))
        TIMER_STATUS="running"
        TIMER_NOTIFIED=0
        ;;
esac

if (( changed )); then
    timer_save_state
fi
timer_unlock
pkill -RTMIN+11 waybar 2>/dev/null
exit 0
