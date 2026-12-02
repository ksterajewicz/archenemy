#!/usr/bin/env bash
# =============================================
#   archenemy - rofi_clipboard.sh
#   Historia schowka Super+C; wybór kopiuje, Ctrl+V wkleja.
#
#   Szybkość otwarcia (zgłoszenie właściciela 2026-12-02: „włącza się bardzo
#   wolno”): listę budują wyłącznie polecenia wbudowane basha. Dawniej każdy
#   wpis uruchamiał podpowłokę i dwa `tr` (750 wpisów = ok. 2250 procesów),
#   a każdy obraz jeszcze narzędzie miniatur — przy każdym otwarciu od nowa,
#   bo cache jest prywatny i znika razem z menu.
#   Obrazy: ikoną jest zdekodowany oryginał w tym prywatnym cache. rofi sam
#   wczytuje i skaluje go w wątku roboczym, i to dopiero dla widocznych
#   wierszy (rofi 2.1.2, source/rofi-icon-fetcher.c: ścieżka bezwzględna →
#   gdk_pixbuf_new_from_file_at_scale w puli wątków), więc osobna miniatura
#   była tylko kosztem. Dekodowanie idzie równolegle, dla IMAGE_MAX najnowszych
#   obrazów i najwyżej przez IMAGE_BUDGET_MS; starsze obrazy mają samą etykietę
#   cliphist („[[ binary data … ]]”) i dalej dają się skopiować.
#   Strażnik: tests/rofi-clipboard.sh (750 wpisów, bez procesu na wpis).
#
#   Hasła (decyzja właściciela 2026-12-02, wariant A): wpis, który wygląda jak
#   hasło albo tajny klucz (lib/clipboard-secrets.sh — jedna heurystyka,
#   przykłady w tests/clipboard-secrets.sh), ma w menu etykietę
#   „•••••••• (N characters)” zamiast treści, także na liście „Delete entry”.
#   Enter kopiuje prawdziwą wartość jak dotąd (po indeksie, z cliphist decode).
#   Alt+R (kb-custom-1 rofi, kod wyjścia 10 — rofi-dmenu(5)) odsłania
#   zaznaczony wpis: menu otwiera się ponownie na tym samym wierszu z tym
#   jednym wpisem jawnym; Alt+R na nim chowa go z powrotem, na innym —
#   przenosi odsłonięcie. Ocena idzie po podglądzie z `cliphist list`, bez
#   dekodowania wpisów. Bez biblioteki menu się nie otwiera (nie pokazuje
#   wtedy haseł jawnie).
# =============================================
set -uo pipefail
umask 077
# Etykiety liczone i przycinane w znakach, nie w bajtach (długość w masce
# hasła, limit 120 znaków). Sesja bez locale UTF-8 dostaje C.UTF-8 — tak samo
# jak TUI Super+A.
[[ "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" == *[Uu][Tt][Ff]* ]] || export LC_ALL=C.UTF-8
# Katalog skryptu bez podpowłoki i dirname (Hyprland woła pełną ścieżką).
SCRIPT_DIR=${BASH_SOURCE[0]%/*}
[[ "$SCRIPT_DIR" != "${BASH_SOURCE[0]}" ]] || SCRIPT_DIR=.

IMAGE_MAX=48            # tyle najnowszych obrazów dostaje podgląd
IMAGE_BUDGET_MS=1000    # limit dekodowania podglądów na jedno otwarcie menu
# Hak testowy tylko z ARCHENEMY_TEST=1 (tests/rofi-clipboard.sh): limit liczby
# podglądów sprawdzany bez wyścigu z budżetem czasu na wolnej maszynie.
if [[ "${ARCHENEMY_TEST:-}" == 1 && "${ARCHENEMY_CLIPBOARD_BUDGET_MS:-}" =~ ^[0-9]+$ ]]; then
    IMAGE_BUDGET_MS=$ARCHENEMY_CLIPBOARD_BUDGET_MS
fi

message() {
    printf '%s\n' "$1" >&2
    if command -v rofi >/dev/null 2>&1; then
        rofi -e "$1" >/dev/null 2>&1 || :
    elif command -v notify-send >/dev/null 2>&1; then
        notify-send -a archenemy archenemy "$1" || :
    fi
}
for dependency in rofi cliphist wl-copy; do
    case "$dependency" in
        rofi) package=rofi ;;
        cliphist) package=cliphist ;;
        wl-copy) package=wl-clipboard ;;
    esac
    if ! command -v "$dependency" >/dev/null 2>&1; then
        message "Clipboard history requires $dependency. Install package: $package."
        exit 1
    fi
done

# shellcheck source=scripts/rofi/lib/clipboard-secrets.sh
if ! source "$SCRIPT_DIR/lib/clipboard-secrets.sh" 2>/dev/null; then
    message 'Clipboard history cannot hide passwords: scripts/rofi/lib/clipboard-secrets.sh is missing. Update archenemy.'
    exit 1
fi
REVEAL_KEY='Alt+r'      # kb-custom-1 w menu z ukrytymi wpisami

# Indeksy rofi odnoszą się do tablic, nigdy do tekstu schowka.
# Brak bazy przy pierwszym uruchomieniu to również pusta historia.
if ! history=$(cliphist list 2>&1); then
    if [[ "$history" == *'please store something first'* ]]; then
        message 'Clipboard history is empty'
        exit 0
    fi
    message 'Cannot read clipboard history. Check cliphist configuration.'
    exit 1
fi
# LABELS = prawdziwe podglądy, SHOWN = to, co widać w menu (maska dla wpisów
# z SECRET_ROWS); REVEALED = indeks jedynego odsłoniętego wpisu albo -1.
IDS=(); LABELS=(); SHOWN=(); ICONS=(); HAVE_ICONS=0
SECRET_ROWS=(); REVEALED=-1
CACHE_DIR=""
trap '[[ -z "$CACHE_DIR" ]] || rm -rf -- "$CACHE_DIR"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP
# Jeden prywatny katalog dla podglądów obrazów i wybranego wpisu; EXIT usuwa całość.
ensure_cache_dir() {
    [[ -n "$CACHE_DIR" ]] && return 0
    local cache_root="${XDG_CACHE_HOME:-$HOME/.cache}"
    mkdir -p -- "$cache_root" || return 1
    CACHE_DIR=$(mktemp -d "$cache_root/archenemy-clipboard.XXXXXX") || return 1
}
# Czas w milisekundach bez procesu `date` (EPOCHREALTIME: sekundy i 6 cyfr
# mikrosekund, separator zależny od locale) — wynik w REPLY.
now_ms() {
    local t=${EPOCHREALTIME/[.,]/}
    REPLY=$(( t / 1000 ))
}
IMAGE_ROWS=()
# Wiersze dzielone w pamięci: `while read <<< "$history"` czyta potok bajt po
# bajcie (750 wierszy to ok. 60 ms samego czytania). set -f wyłącza na ten
# moment rozwijanie wzorców, więc wpis w rodzaju `*` zostaje tekstem.
old_ifs=$IFS; IFS=$'\n'; set -f
# shellcheck disable=SC2206  # celowy podział wyłącznie po znakach nowej linii
rows=($history)
set +f; IFS=$old_ifs
for row in "${rows[@]}"; do
    id=${row%%$'\t'*}
    # Wiersz bez tabulatora albo bez liczbowego ID nie jest wpisem cliphist.
    [[ "$id" != "$row" && -n "$id" && "$id" != *[!0-9]* ]] || continue
    label=${row#*$'\t'}
    # cliphist już spłaszcza tekst; usuń również znaki sterujące/metadane rofi.
    # Podstawienia basha zamiast `printf | tr | tr`: bez procesu na wpis.
    if [[ "$label" == *[[:cntrl:]]* ]]; then
        label=${label//[$'\t\r\n']/ }
        label=${label//[[:cntrl:]]/}
    fi
    label=${label:0:120}
    shown=$label
    if [[ "$label" == '[[ binary data '* ]]; then
        if (( ${#IMAGE_ROWS[@]} < IMAGE_MAX )) \
            && [[ "$label" =~ ^\[\[\ binary\ data\ .*\ (png|jpeg|gif|bmp|tiff)\ [0-9]+x[0-9]+\ \]\]$ ]]; then
            IMAGE_ROWS+=("${#IDS[@]}")
        fi
    elif clipboard_looks_secret "$label"; then
        SECRET_ROWS+=("${#IDS[@]}")
        clipboard_mask_label "$label" 120
        shown=$REPLY
    fi
    IDS+=("$id"); LABELS+=("$label"); SHOWN+=("$shown"); ICONS+=("")
done
# Podglądy obrazów: prywatny cache tylko na czas menu (wipe/delete nie
# zostawiają kopii obrazów). Każdy cliphist decode ma własny limit czasu;
# nieudany albo pusty wynik = wpis bez ikony. Nazwa pliku to samo ID (liczba
# sprawdzona wyżej).
decode_previews() {
    (( ${#IMAGE_ROWS[@]} )) || return 0
    ensure_cache_dir || return 0
    local jobs running=0 deadline row raw
    jobs=$(nproc 2>/dev/null) || jobs=2
    [[ "$jobs" =~ ^[0-9]+$ ]] && (( jobs >= 1 )) || jobs=2
    (( jobs > 8 )) && jobs=8
    now_ms; deadline=$(( REPLY + IMAGE_BUDGET_MS ))
    for row in "${IMAGE_ROWS[@]}"; do
        now_ms; (( REPLY < deadline )) || break
        raw="$CACHE_DIR/${IDS[$row]}"
        ( timeout -k 1 1 cliphist decode "${IDS[$row]}" > "$raw" 2>/dev/null || rm -f -- "$raw" ) &
        if (( ++running >= jobs )); then
            wait -n 2>/dev/null
            running=$((running - 1))
        fi
    done
    wait
    for row in "${IMAGE_ROWS[@]}"; do
        raw="$CACHE_DIR/${IDS[$row]}"
        if [[ -s "$raw" ]]; then
            ICONS[row]="$raw"
            HAVE_ICONS=1
        fi
    done
}
decode_previews
count=${#IDS[@]}
if (( count == 0 )); then
    message 'Clipboard history is empty'
    exit 0
fi

# Zwykła lista bieżącego motywu; etykiety z SHOWN (hasła zamaskowane).
entry_menu() {
    local actions="$1" i
    if (( HAVE_ICONS )); then
        for i in "${!IDS[@]}"; do
            printf '%s' "${SHOWN[$i]}"
            [[ -z "${ICONS[$i]}" ]] || printf '\0icon\x1f%s' "${ICONS[$i]}"
            printf '\n'
        done
    else
        # Sam tekst: jedno wywołanie printf na całą listę.
        printf '%s\n' "${SHOWN[@]}"
    fi
    if [[ "$actions" == yes ]]; then printf 'Delete entry\nClear history\n'; fi
}
# select_entry <prompt> <akcje yes|no> [wiersz startowy] — jedno okno rofi;
# wypisuje indeks, zwraca kod rofi (0 = Enter, 10 = Alt+R, inne = anulowano),
# a nie kod potoku: entry_menu może dostać SIGPIPE, gdy rofi zamknie wejście.
select_entry() {
    local -a args=(-dmenu -i -p "$1" -no-custom -format i -no-sort -show-icons)
    # Podglądy obrazów: motywy mają ikonę 20px, więc powiększ ją tylko gdy są obrazy.
    (( HAVE_ICONS )) && args+=(-theme-str 'element-icon { size: 3em; }')
    (( ${#SECRET_ROWS[@]} )) && args+=(-kb-custom-1 "$REVEAL_KEY")
    [[ -z "${3:-}" ]] || args+=(-selected-row "$3")
    entry_menu "$2" | rofi "${args[@]}"
    return "${PIPESTATUS[1]}"
}
# Odsłoń albo schowaj wpis $1; odsłonięty jest najwyżej jeden naraz. Wiersz
# bez hasła (zwykły wpis, obraz, pozycja akcji) niczego nie zmienia.
toggle_reveal() {
    local row="$1" i secret=0
    for i in "${SECRET_ROWS[@]}"; do
        if (( i == row )); then secret=1; break; fi
    done
    (( secret )) || return 0
    if (( REVEALED >= 0 )); then
        clipboard_mask_label "${LABELS[$REVEALED]}" 120
        SHOWN[REVEALED]=$REPLY
    fi
    if (( REVEALED == row )); then
        REVEALED=-1
    else
        REVEALED=$row
        SHOWN[row]=${LABELS[$row]}
    fi
}
# pick_entry <prompt> <akcje yes|no> — wybór wiersza z obsługą Alt+R: po
# odsłonięciu menu otwiera się ponownie na tym samym wierszu. Indeks w REPLY,
# kod 1 = anulowano albo odpowiedź rofi nie jest indeksem.
pick_entry() {
    local prompt="$1" actions="$2" row="" selected rc
    # Podpowiedź skrótu tylko wtedy, gdy jest co odsłaniać.
    (( ${#SECRET_ROWS[@]} )) && prompt="${prompt%:} (Alt+R reveals):"
    while :; do
        selected=$(select_entry "$prompt" "$actions" "$row"); rc=$?
        (( rc == 0 || rc == 10 )) || return 1
        [[ "$selected" =~ ^[0-9]+$ && ${#selected} -lt 9 ]] || return 1
        selected=$((10#$selected))
        if (( rc == 0 )); then
            REPLY=$selected
            return 0
        fi
        toggle_reveal "$selected"
        row=$selected
    done
}
pick_entry 'Clipboard history:' yes || exit 0
selected=$REPLY
if (( selected < count )); then
    if ! ensure_cache_dir; then
        message 'Cannot prepare clipboard entry. Check cache directory permissions.'
        exit 1
    fi
    decoded="$CACHE_DIR/selected"
    # Nie uruchamiaj wl-copy dla pustego ani częściowo zdekodowanego wpisu.
    if ! cliphist decode "${IDS[$selected]}" > "$decoded" || [[ ! -s "$decoded" ]]; then
        message 'Cannot decode clipboard entry. It may have been removed.'
        exit 1
    fi
    if ! wl-copy < "$decoded"; then
        message 'Cannot copy clipboard entry. It may have been removed.'
        exit 1
    fi
elif (( selected == count )); then
    pick_entry 'Delete entry:' no || exit 0
    selected=$REPLY
    (( selected < count )) || exit 0
    if ! printf '%s\n' "${IDS[$selected]}" | cliphist delete; then
        message 'Cannot delete clipboard entry.'
        exit 1
    fi
elif (( selected == count + 1 )); then
    answer=$(printf 'No\nYes\n' | rofi -dmenu -i -p 'Clear history?' -no-custom -format i -no-sort) || exit 0
    [[ "$answer" == 1 ]] || exit 0
    if ! cliphist wipe; then
        message 'Cannot clear clipboard history.'
        exit 1
    fi
fi
