#!/usr/bin/env bash

# =============================================
#   archenemy - lib/timer-state.sh
#   Wspólna warstwa danych timera waybara (moduł custom/timer).
#   Source'ują to: scripts/waybar/timer.sh (render) i timer-ctl.sh (klikanie,
#   Super+Shift+T). Biblioteka — NIE uruchamiaj bezpośrednio.
#
#   Pięć plików warstwy MASZYNOWEJ (data/, poza gitem):
#     timer-enabled.dat   1/0        — czy moduł ma się w ogóle pokazać
#     timer-duration.dat  1..999     — czas główny (tura pracy) w minutach
#     timer-break.dat     1..999     — drugi czas (tura przerwy) w minutach
#     timer-color.dat     #rrggbb    — kolor tekstu (pango span, nie CSS)
#     timer-state.dat     key=value  — stan biegu (status/phase/remaining/end/notified)
#
#   Dwie tury (decyzja właściciela 2026-12-02, pomodoro): "work" odlicza czas
#   główny, "break" drugi; Super+Shift+T (timer-ctl.sh switch) kończy bieżącą
#   turę i od razu startuje drugą. Po zejściu do zera licznik NIE staje: idzie
#   dalej na minusie (nadwyżka), a przy przełączeniu nadwyżka wydłuża następną
#   turę w skali czasów z TUI — timer_carry_seconds niżej.
#
#   KAŻDY odczyt ma fallback: pliki pisze TUI (Super+A → [t]) i install.sh [8k],
#   ale człowiek też może je edytować ręcznie — nierozpoznana wartość nigdy nie
#   wywala modułu, tylko wraca do domyślnej.
# =============================================

TIMER_DATA_DIR="${TIMER_DATA_DIR:-$HOME/archenemy/data}"
TIMER_ENABLED_DAT="$TIMER_DATA_DIR/timer-enabled.dat"
TIMER_DURATION_DAT="$TIMER_DATA_DIR/timer-duration.dat"
TIMER_BREAK_DAT="$TIMER_DATA_DIR/timer-break.dat"
TIMER_COLOR_DAT="$TIMER_DATA_DIR/timer-color.dat"
TIMER_STATE_DAT="$TIMER_DATA_DIR/timer-state.dat"

TIMER_DEFAULT_COLOR="#ff0000"
TIMER_DEFAULT_MINUTES=25
TIMER_DEFAULT_BREAK_MINUTES=5
TIMER_MAX_MINUTES=999

# Stan wczytany przez timer_load_state (globalne, bo bash nie zwraca struktur)
TIMER_STATUS="stopped"   # stopped | running | paused
TIMER_PHASE="work"       # work (czas główny) | break (drugi czas)
TIMER_REMAINING=0        # sekundy dla stopped/paused; ujemne = nadwyżka po zerze
TIMER_END=0              # epoch chwili zera — ważny dla running (także po zerze)
TIMER_NOTIFIED=0         # 1 = powiadomienie o zerze tej tury już poszło

# Wczytaj jedną wartość z pliku .dat, obcinając białe znaki (plik pisany
# ręcznie potrafi mieć \n, spacje, CR — ten sam zabieg co w volume-bar.sh).
_timer_read_dat() {
    local file="$1" val=""
    [[ -f "$file" ]] && val="$(<"$file")"
    val="${val//[[:space:]]/}"
    printf '%s' "$val"
}

# Minuty z pliku (1..TIMER_MAX_MINUTES) albo wartość domyślna z $2.
_timer_minutes_dat() {
    local val; val="$(_timer_read_dat "$1")"
    if [[ "$val" =~ ^[0-9]+$ ]] && (( 10#$val >= 1 && 10#$val <= TIMER_MAX_MINUTES )); then
        printf '%s' "$(( 10#$val ))"
    else
        printf '%s' "$2"
    fi
}

# Czy moduł jest włączony w TUI? Domyślnie NIE — timer jest opcjonalny,
# świeża instalacja nie ma go na pasku, dopóki właściciel go nie włączy.
timer_enabled() {
    [[ "$(_timer_read_dat "$TIMER_ENABLED_DAT")" == "1" ]]
}

# Czas główny (tura pracy) w minutach
timer_duration_minutes() {
    _timer_minutes_dat "$TIMER_DURATION_DAT" "$TIMER_DEFAULT_MINUTES"
}

# Drugi czas (tura przerwy) w minutach
timer_break_minutes() {
    _timer_minutes_dat "$TIMER_BREAK_DAT" "$TIMER_DEFAULT_BREAK_MINUTES"
}

# Ustawiony czas tury $1 (work|break) w minutach
timer_phase_minutes() {
    if [[ "$1" == "break" ]]; then timer_break_minutes; else timer_duration_minutes; fi
}

# Druga tura względem $1
timer_other_phase() {
    if [[ "$1" == "break" ]]; then printf 'work'; else printf 'break'; fi
}

# Kolor tekstu. Walidacja jest OBOWIĄZKOWA, nie kosmetyczna: wartość ląduje
# w markupie pango (<span color='...'>), więc byle co z pliku mogłoby rozbić
# renderowanie etykiety całego modułu.
timer_color() {
    local val; val="$(_timer_read_dat "$TIMER_COLOR_DAT")"
    if [[ "$val" =~ ^#[0-9a-fA-F]{6}$ ]]; then
        printf '%s' "$val"
    else
        printf '%s' "$TIMER_DEFAULT_COLOR"
    fi
}

# Bieżący czas (epoch, sekundy). Jedno miejsce — testy stanu podstawiają
# atrapę `date` z ustawionym zegarem (tests/timer.sh).
timer_now() {
    date +%s
}

# Wczytaj stan biegu do zmiennych TIMER_*. Format key=value, jedna para
# na linię — czytany pętlą, NIGDY przez `source` (plik danych nie jest kodem).
timer_load_state() {
    TIMER_STATUS="stopped"
    TIMER_PHASE="work"
    TIMER_REMAINING=$(( $(timer_duration_minutes) * 60 ))
    TIMER_END=0
    TIMER_NOTIFIED=0

    [[ -f "$TIMER_STATE_DAT" ]] || return 0

    local line key val
    while IFS= read -r line; do
        [[ "$line" == *"="* ]] || continue
        key="${line%%=*}"
        val="${line#*=}"
        key="${key//[[:space:]]/}"
        val="${val//[[:space:]]/}"
        case "$key" in
            status)    [[ "$val" =~ ^(stopped|running|paused|finished)$ ]] && TIMER_STATUS="$val" ;;
            phase)     [[ "$val" =~ ^(work|break)$ ]] && TIMER_PHASE="$val" ;;
            remaining) [[ "$val" =~ ^-?[0-9]+$ ]] && TIMER_REMAINING="$val" ;;
            end)       [[ "$val" =~ ^[0-9]+$ ]] && TIMER_END="$val" ;;
            notified)  [[ "$val" == "1" ]] && TIMER_NOTIFIED=1 ;;
        esac
    done < "$TIMER_STATE_DAT"
    # "finished" zapisywały wersje sprzed 2026-12-02 (timer stawał na zerze
    # i czekał na kliknięcie). Taki plik po aktualizacji = skasowany alarm:
    # timer stoi na czasie głównym.
    if [[ "$TIMER_STATUS" == "finished" ]]; then
        TIMER_STATUS="stopped"
        TIMER_PHASE="work"
        TIMER_REMAINING=$(( $(timer_duration_minutes) * 60 ))
        TIMER_END=0
        TIMER_NOTIFIED=0
    fi
    return 0
}

# Zapisz stan atomowo (tmp + mv) — ten sam wzorzec co przełącznik tapet
# i workspace-mode-switch.sh: moduł odpala się co sekundę i nie może
# przeczytać pliku w połowie zapisu.
timer_save_state() {
    mkdir -p "$TIMER_DATA_DIR" 2>/dev/null
    local tmp
    tmp="$(mktemp "${TIMER_STATE_DAT}.XXXXXX")" || return 1
    {
        echo "# generated by archenemy - stan timera waybara (custom/timer)"
        echo "status=$TIMER_STATUS"
        echo "phase=$TIMER_PHASE"
        echo "remaining=$TIMER_REMAINING"
        echo "end=$TIMER_END"
        echo "notified=$TIMER_NOTIFIED"
    } > "$tmp"
    mv "$tmp" "$TIMER_STATE_DAT"
}

# Blokada zmiany stanu. Na dwóch monitorach waybar ma dwa paski i każdy co
# sekundę odpala własny timer.sh: oba czytały „running” i oba wysyłały
# „Timer finished.” (audyt 2026-11-05, A11). Od 2026-12-02 bierze ją też
# timer-ctl.sh: bez niej render, który właśnie zapisuje flagę powiadomienia,
# nadpisałby starym stanem świeże przełączenie tury (zgubione Super+Shift+T).
# Blokowany jest sam katalog danych (flock na deskryptorze katalogu, bez
# pliku .lock): plik stanu podmienia mv, więc blokada na nim trzymałaby stary
# i-węzeł. Bez flock — dawne zachowanie (bez blokady). Kod 1 = blokada zajęta
# dłużej niż 2 s albo brak katalogu; render zrobi wtedy swoje przy następnym tiku.
timer_lock() {
    command -v flock >/dev/null 2>&1 || return 0
    exec {TIMER_LOCK_FD}<"$TIMER_DATA_DIR" || return 1
    flock -w 2 "$TIMER_LOCK_FD" && return 0
    timer_unlock
    return 1
}

timer_unlock() {
    [[ -n "${TIMER_LOCK_FD:-}" ]] && exec {TIMER_LOCK_FD}<&-
    TIMER_LOCK_FD=""
}

# Ile sekund zostało DO WYŚWIETLENIA; ujemne = nadwyżka (tyle minęło od zera).
# Dla running liczone z zegara ściennego (end - teraz), nie z odejmowania po
# tyknięciach: dzięki temu przeładowanie waybara, przełączenie rice'a czy
# zgubione tyknięcie niczego nie przesuwają.
timer_remaining_now() {
    local rem="$TIMER_REMAINING"
    if [[ "$TIMER_STATUS" == "running" ]]; then
        rem=$(( TIMER_END - $(timer_now) ))
    fi
    printf '%s' "$rem"
}

# Nadwyżka tury w skali następnej: timer_carry_seconds <nadwyżka s>
# <minuty bieżącej tury> <minuty następnej tury> → sekundy doliczane do
# następnej tury, zaokrąglone do pełnej sekundy (połówki w górę). Skala z
# ustawionych czasów, nie na sztywno: przy 25:5 dziesięć minut ponad pracę
# daje 2 minuty przerwy więcej, a minuta ponad przerwę — 5 minut pracy więcej.
timer_carry_seconds() {
    local over="$1" current="$2" next="$3"
    (( over > 0 && current > 0 )) || { printf '0'; return; }
    printf '%s' $(( (2 * over * next + current) / (2 * current) ))
}

# MM:SS z minutami dopełnionymi do dwóch cyfr; ujemny czas (nadwyżka po
# zerze) ze znakiem minus: -00:01. Powyżej 99 minut etykieta rośnie o cyfrę
# (np. 120:00) — świadomie, bo alternatywa (HH:MM:SS) zmienia format w locie.
# Szerokość modułu jest stała w typowym zakresie, więc wyśrodkowany zegar
# obok nie drga przy każdej sekundzie.
timer_format() {
    local total="$1" sign=""
    if (( total < 0 )); then
        sign="-"
        total=$(( -total ))
    fi
    printf '%s%02d:%02d' "$sign" $(( total / 60 )) $(( total % 60 ))
}
