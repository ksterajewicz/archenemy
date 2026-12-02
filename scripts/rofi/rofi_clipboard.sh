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
# =============================================
set -uo pipefail
umask 077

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
IDS=(); LABELS=(); ICONS=(); HAVE_ICONS=0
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
    if [[ "$label" == '[[ binary data '* ]] && (( ${#IMAGE_ROWS[@]} < IMAGE_MAX )) \
        && [[ "$label" =~ ^\[\[\ binary\ data\ .*\ (png|jpeg|gif|bmp|tiff)\ [0-9]+x[0-9]+\ \]\]$ ]]; then
        IMAGE_ROWS+=("${#IDS[@]}")
    fi
    IDS+=("$id"); LABELS+=("$label"); ICONS+=("")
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

# Zwykła lista bieżącego motywu.
entry_menu() {
    local actions="$1" i
    if (( HAVE_ICONS )); then
        for i in "${!IDS[@]}"; do
            printf '%s' "${LABELS[$i]}"
            [[ -z "${ICONS[$i]}" ]] || printf '\0icon\x1f%s' "${ICONS[$i]}"
            printf '\n'
        done
    else
        # Sam tekst: jedno wywołanie printf na całą listę.
        printf '%s\n' "${LABELS[@]}"
    fi
    if [[ "$actions" == yes ]]; then printf 'Delete entry\nClear history\n'; fi
}
select_entry() {
    # Podglądy obrazów: motywy mają ikonę 20px, więc powiększ ją tylko gdy są obrazy.
    local -a theme=()
    (( HAVE_ICONS )) && theme=(-theme-str 'element-icon { size: 3em; }')
    entry_menu "$2" | rofi -dmenu -i -p "$1" -no-custom -format i -no-sort -show-icons "${theme[@]}"
}
selected=$(select_entry 'Clipboard history:' yes) || exit 0
[[ "$selected" =~ ^[0-9]+$ && ${#selected} -lt 9 ]] || exit 0
selected=$((10#$selected))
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
    selected=$(select_entry 'Delete entry:' no) || exit 0
    [[ "$selected" =~ ^[0-9]+$ && ${#selected} -lt 9 ]] || exit 0
    selected=$((10#$selected))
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
