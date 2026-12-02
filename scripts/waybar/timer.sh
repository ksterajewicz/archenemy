#!/usr/bin/env bash

# =============================================
#   archenemy - timer.sh
#   Timer (odliczanie) dla waybara — moduł custom/timer, return-type json.
#   Osobna wyspa po prawej od zegara; opcjonalny, domyślnie WYŁĄCZONY.
#
#   Włączanie, czas główny, drugi czas (przerwa) i kolor tekstu: TUI
#   Super+A → [t] timer (pliki data/timer-*.dat, warstwa maszynowa poza gitem).
#
#   Dwie tury (decyzja właściciela 2026-12-02): "work" odlicza czas główny,
#   "break" drugi (domyślnie 5 min, przerwa pomodoro); Super+Shift+T
#   (timer-ctl.sh switch) przełącza. Po zejściu do zera timer NIE staje:
#   alarm jak dawniej (jedno powiadomienie na turę), a licznik idzie dalej na
#   minusie (-00:01, -00:02, …) — to nadwyżka, którą `switch` doliczy do
#   następnej tury w skali ustawionych czasów (lib/timer-state.sh).
#
#   Pasek pokazuje turę i stan: JSON "class" to tablica [stan, tura] —
#   stan: stopped | running | paused | overtime (po zerze), tura: work | break
#   (waybar przyjmuje tablicę klas: man waybar-custom(5), src/modules/custom.cpp).
#   Turę przerwy widać po ikonie filiżanki i klasie .break w style.css rice'a.
#
#   KOLOR IDZIE PRZEZ PANGO, NIE PRZEZ CSS: tekst jest owinięty w
#   <span color='#rrggbb'>, więc jest czerwony (albo dowolny wybrany w TUI)
#   niezależnie od rice'a i bez dotykania style.css. Pigułka pod spodem
#   zostaje w palecie rice'a (CSS), zmienia się tylko kolor cyfr.
#
#   Wyłączony w TUI = pusty "text" → waybar chowa moduł, a wyśrodkowany
#   zegar wraca dokładnie na środek. Klasa "off" dodatkowo zeruje pigułkę
#   w CSS, gdyby pusty moduł mimo wszystko został narysowany.
#
#   Sterowanie (timer-ctl.sh): LPM start/pauza, PPM reset, scroll ±1 min,
#   Super+Shift+T druga tura. Odświeżanie: interval 1 (odliczanie musi tykać)
#   + signal 11 (natychmiastowy push po kliknięciu i po zmianach w TUI).
#
#   Użycie: timer.sh   (woła waybar; wypisuje jedną linię JSON)
# =============================================

set -uo pipefail

# shellcheck source=SCRIPTDIR/lib/timer-state.sh
source "$HOME/archenemy/scripts/waybar/lib/timer-state.sh"

# Ikony — glify Nerd Font z tego samego bloku MDI co reszta paska
# (󰓅 profil, 󰍬 mikrofon, 󰕾 głośność). Gdyby font ich nie miał, podmieniasz
# je TU, w jednym miejscu.
ICON_WORK="󰔟"     # U+F051F nf-md-timer_sand — tura pracy: stoi albo odlicza
ICON_BREAK="󰅶"    # U+F0176 nf-md-coffee — tura przerwy: stoi albo odlicza
ICON_PAUSED="󰏤"   # U+F03E4 nf-md-pause — pauza
ICON_OVER="󰀦"     # U+F0026 nf-md-alert — po zerze: alarm, licznik na minusie

# ─── Wyłączony w TUI = moduł znika z paska ────────────────────────────────────
if ! timer_enabled; then
    printf '{"text":"","class":"off"}\n'
    exit 0
fi

timer_load_state

# ─── Zejście do zera ──────────────────────────────────────────────────────────
# Wykryć może to TYLKO ten skrypt (odpalany co sekundę) — kliknięcia lecą
# przez timer-ctl.sh, a nic nie woła go „samo z siebie" o właściwej porze.
# Dlatego render wyjątkowo ZAPISUJE stan: flagę notified tej tury, żeby alarm
# przyszedł raz (bez niej mako dostawałoby popup co sekundę). Status zostaje
# "running" — licznik idzie dalej na minusie.
# Każdy monitor ma własny pasek, a więc własny timer.sh. Zapis idzie pod
# blokadą z ponownym odczytem stanu: powiadamia tylko ten bieg, który sam
# zapisał flagę (dawniej oba paski widziały „running” i były dwa
# powiadomienia — A11). notify-send dopiero po zapisie i po zwolnieniu
# blokady, bo potrafi czekać na demona powiadomień.
if [[ "$TIMER_STATUS" == "running" ]] && (( TIMER_NOTIFIED == 0 )) && (( $(timer_remaining_now) <= 0 )); then
    notify=0
    notice="Timer finished."
    if timer_lock; then
        timer_load_state
        if [[ "$TIMER_STATUS" == "running" ]] && (( TIMER_NOTIFIED == 0 )) && (( $(timer_remaining_now) <= 0 )); then
            TIMER_NOTIFIED=1
            notify=1
            [[ "$TIMER_PHASE" == "break" ]] && notice="Break finished."
            timer_save_state
        fi
        timer_unlock
    fi
    if (( notify )) && command -v notify-send &>/dev/null; then
        notify-send -a archenemy -u critical "archenemy" "$notice"
    fi
fi

remaining="$(timer_remaining_now)"
clock="$(timer_format "$remaining")"

# ─── Ikona + stan ─────────────────────────────────────────────────────────────
if [[ "$TIMER_PHASE" == "break" ]]; then icon="$ICON_BREAK"; else icon="$ICON_WORK"; fi
case "$TIMER_STATUS" in
    running)
        # Od zera (chwila alarmu) stan "overtime"; minus pojawia się sekundę później.
        if (( remaining <= 0 )); then
            state="overtime"; icon="$ICON_OVER"
        else
            state="running"
        fi
        ;;
    paused) state="paused"; icon="$ICON_PAUSED" ;;
    *)      state="stopped" ;;
esac

# ─── Wyjście JSON (return-type: json) ─────────────────────────────────────────
# Tekst w markupie pango — waybar renderuje etykiety przez set_markup, tak samo
# jak przygaszone sekundy zegara. Kolor jest zwalidowany w bibliotece
# (^#[0-9a-fA-F]{6}$), a stan i tura to stałe słowa, więc do markupu ani do
# JSON-u nie trafi nic, co mogłoby je rozbić.
printf '{"text":"<span color='"'"'%s'"'"'>%s %s</span>","class":["%s","%s"],"tooltip":"Timer (%s): %s — %s\\nLMB start/pause · RMB reset · scroll ±1 min (stopped or paused) · Super+Shift+T other timer"}\n' \
    "$(timer_color)" "$icon" "$clock" "$state" "$TIMER_PHASE" "$TIMER_PHASE" "$state" "$clock"
