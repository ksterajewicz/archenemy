#!/usr/bin/env bash
# =============================================
#   archenemy - scripts/rofi/lib/clipboard-secrets.sh
#   „Ten wpis schowka wygląda jak hasło albo tajny klucz” — jedna heurystyka
#   dla menu Super+C (decyzja właściciela 2026-12-02, wariant A): taki wpis
#   rofi_clipboard.sh pokazuje jako „•••••••• (N characters)”, Enter dalej
#   kopiuje prawdziwą wartość, Alt+R odsłania zaznaczony wpis.
#   Biblioteka source'owana przez rofi_clipboard.sh i tests/clipboard-secrets.sh,
#   bez efektów ubocznych przy wczytaniu. NIE uruchamiaj bezpośrednio.
#
#   Wejście to JEDNOLINIOWY podgląd z `cliphist list`: tekst przycięty, każdy
#   ciąg białych znaków (także nowe linie) zamieniony na jedną spację, powyżej
#   szerokości podglądu ucięty i zakończony „…” (cliphist.go, preview). Dzięki
#   temu ocena nie wymaga dekodowania wpisów — menu zostaje szybkie.
#
#   Reguły (clipboard_looks_secret, kod 0 = wygląda jak sekret):
#   1. Znany przedrostek tajnego klucza albo tokenu, gdziekolwiek we wpisie na
#      granicy słowa: GitHub (ghp_/gho_/ghu_/ghs_/ghr_, github_pat_), GitLab
#      (glpat-), sk-… z cyfrą (OpenAI, Anthropic i podobne), sk_live_/rk_test_
#      (Stripe), Slack (xoxb- itd.), AWS (AKIA/ASIA + 16 znaków), Google
#      (AIza…), JWT (eyJ… z dwiema kropkami albo — w uciętym podglądzie —
#      z drugim segmentem eyJ…), nagłówek PEM „-----BEGIN … PRIVATE KEY”.
#   2. Jedno słowo bez spacji, 8–64 znaki, co najmniej 3 z 4 rodzajów znaków
#      (małe litery, wielkie litery, cyfry, symbole), które nie jest adresem
#      URL, e-mailem, ścieżką ani nazwą pliku, datą, parą host:port, kolorem
#      #rrggbb, adresem MAC albo IPv6, liczbą 0x…, rozwinięciem powłoki
#      (${NAZWA…}, $(…)), wywołaniem funkcji (rgba(…), nazwa(…)), skrótem
#      klawiszowym (Ctrl+Shift+V) ani trybem ekranu (1920x1080@60). To zapisy
#      o stałej budowie, częste w schowku, a losowe hasło trafia w nie rzadko.
#   Separatory nazw „.”, „-” i „_” NIE liczą się jako symbol
#   (CLIP_SECRET_WEAK_SYMBOLS): inaczej maskowane byłyby nazwy gałęzi,
#   pakietów, plików i wersji (waybar-timer-2026-12-02, python3.12-venv,
#   README.md, HDMI-A-1), czyli codzienna zawartość schowka. Koszt: hasło
#   z samych małych liter, cyfr i takiego separatora (qwerty-2024) zostaje
#   jawne. Pusta wartość zmiennej = dosłowne „każdy znak niealfanumeryczny
#   to symbol”.
#   To ochrona przed podglądaniem ekranu, nie sejf: historia cliphist dalej
#   trzyma treść wpisów. Hasła z menedżerów, które oznaczają schowek jako
#   poufny (x-kde-passwordManagerHint), w ogóle nie trafiają do historii —
#   wl-paste --watch ustawia wtedy CLIPBOARD_STATE=sensitive (wl-clipboard
#   2.3.0+), a `cliphist store` taki wpis pomija (cliphist 0.5.0+).
#   Przykłady i znane granice: tests/clipboard-secrets.sh.
# =============================================

CLIP_SECRET_WEAK_SYMBOLS='._-'
CLIP_SECRET_MIN=8
CLIP_SECRET_MAX=64
CLIP_SECRET_MASK='••••••••'

# Wyrażenia w zmiennych: [[ =~ ]] bierze wtedy wzorzec bez cytowania po stronie basha.
_CLIP_RE_TOKEN='(^|[^A-Za-z0-9_])(gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_-]{20,}|xox[abeoprs]-[A-Za-z0-9-]{10,}|(AKIA|ASIA)[0-9A-Z]{16}([^0-9A-Za-z]|$)|AIza[0-9A-Za-z_-]{35}|[sr]k_(live|test)_[A-Za-z0-9]{16,}|eyJ[A-Za-z0-9_-]{8,}\.([A-Za-z0-9_-]*\.[A-Za-z0-9_-]+|eyJ[A-Za-z0-9_-]{8,}))'
_CLIP_RE_SK='(^|[^A-Za-z0-9_-])(sk-[A-Za-z0-9_-]{20,})'
_CLIP_RE_PEM='-----BEGIN [A-Z0-9 ]*PRIVATE KEY'
_CLIP_RE_URL='^([A-Za-z][A-Za-z0-9+.-]*://|www\.|mailto:)'
_CLIP_RE_EMAIL='^[^@[:space:]]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,24}$'
_CLIP_RE_PATH='^(~|\.{1,2}|\$\{?[A-Za-z_][A-Za-z0-9_]*\}?)?/|^[A-Za-z]:[\\/]'
_CLIP_RE_RELPATH='^[A-Za-z0-9._~@-]+(/[A-Za-z0-9._~@-]+)+/?$'
_CLIP_RE_FILE='^[A-Za-z0-9._-]+\.[a-z][a-z0-9]{0,4}$'
_CLIP_RE_DATE='^[0-9]{4}-[0-9]{2}-[0-9]{2}([T_][0-9:.,+Zz-]*)?$|^[0-9]{1,2}[-.][A-Za-z]{3,9}[-.][0-9]{2,4}$'
_CLIP_RE_HOSTPORT='^[A-Za-z0-9.-]+:[0-9]{1,5}$'
_CLIP_RE_COLOR='^#[0-9A-Fa-f]{3,8}$'
_CLIP_RE_HEXADDR='^[0-9A-Fa-f]{0,4}(:[0-9A-Fa-f]{0,4}){2,}$'
_CLIP_RE_HEXNUM='^0[xX][0-9A-Fa-f]+$'
# Dolar w nawiasie kwadratowym: zapis „dolar + nawias” w apostrofach shellcheck bierze za rozwinięcie.
_CLIP_RE_SHELL='^[$](\{[A-Za-z_][A-Za-z0-9_]*[^A-Za-z0-9_]|\([^)]+\))'
_CLIP_RE_CALL='^[A-Za-z_][A-Za-z0-9_.]+\(.*\);?$'
_CLIP_RE_KEYS='^(ctrl|control|shift|alt|altgr|super|meta|win|cmd|mod[1-5]|fn)(\+[a-z0-9_]+)+$'
_CLIP_RE_MODE='^[0-9]{3,5}x[0-9]{3,5}(@[0-9.]+(Hz)?)?$'

# clipboard_looks_secret <jednoliniowy podgląd wpisu> — kod 0 = maskować.
clipboard_looks_secret() {
    local s="$1" n classes=0
    # 1. Znane klucze i tokeny. Tani filtr wzorcem, zanim ruszy wyrażenie regularne.
    case "$s" in
        *gh[pousr]_*|*github_pat_*|*glpat-*|*xox[abeoprs]-*|*AKIA*|*ASIA*|*AIza*|*k_live_*|*k_test_*|*eyJ*)
            [[ "$s" =~ $_CLIP_RE_TOKEN ]] && return 0 ;;
    esac
    if [[ "$s" == *sk-* && "$s" =~ $_CLIP_RE_SK && "${BASH_REMATCH[2]}" == *[0-9]* ]]; then
        return 0
    fi
    if [[ "$s" == *'-----BEGIN '* && "$s" =~ $_CLIP_RE_PEM ]]; then
        return 0
    fi
    # 2. Jedno „słowo” o długości hasła, z trzech rodzajów znaków.
    n=${#s}
    (( n >= CLIP_SECRET_MIN && n <= CLIP_SECRET_MAX )) || return 1
    [[ "$s" != *[[:space:]]* ]] || return 1
    [[ "$s" == *[[:lower:]]* ]] && classes=$((classes + 1))
    [[ "$s" == *[[:upper:]]* ]] && classes=$((classes + 1))
    [[ "$s" == *[[:digit:]]* ]] && classes=$((classes + 1))
    # shellcheck disable=SC2101  # [^[:alnum:]…] to poprawne wyrażenie nawiasowe z klasą znaków
    [[ "$s" == *[^[:alnum:]$CLIP_SECRET_WEAK_SYMBOLS]* ]] && classes=$((classes + 1))
    (( classes >= 3 )) || return 1
    # Wyjątki na końcu i każdy za tanim filtrem wzorcem: bash kompiluje wyrażenie
    # regularne przy każdym użyciu, a większość wpisów odpada już wyżej.
    case "$s" in
        *://*|www.*|mailto:*) [[ "$s" =~ $_CLIP_RE_URL ]] && return 1 ;;
    esac
    [[ "$s" == *@*.* && "$s" =~ $_CLIP_RE_EMAIL ]] && return 1
    if [[ "$s" == */* || "$s" == [A-Za-z]:\\* ]]; then
        [[ "$s" =~ $_CLIP_RE_PATH || "$s" =~ $_CLIP_RE_RELPATH ]] && return 1
    fi
    [[ "$s" == *.[a-z]* && "$s" =~ $_CLIP_RE_FILE ]] && return 1
    [[ "$s" == [0-9]* && "$s" =~ $_CLIP_RE_DATE ]] && return 1
    [[ "$s" == *:[0-9]* && "$s" =~ $_CLIP_RE_HOSTPORT ]] && return 1
    [[ "$s" == \#* && "$s" =~ $_CLIP_RE_COLOR ]] && return 1
    [[ "$s" == *:*:* && "$s" =~ $_CLIP_RE_HEXADDR ]] && return 1
    [[ "$s" == 0[xX]* && "$s" =~ $_CLIP_RE_HEXNUM ]] && return 1
    [[ "$s" == \$* && "$s" =~ $_CLIP_RE_SHELL ]] && return 1
    [[ "$s" == *\(*\) || "$s" == *\(*\)\; ]] && [[ "$s" =~ $_CLIP_RE_CALL ]] && return 1
    [[ "$s" == *+* && "${s,,}" =~ $_CLIP_RE_KEYS ]] && return 1
    [[ "$s" == [0-9]*x[0-9]* && "$s" =~ $_CLIP_RE_MODE ]] && return 1
    return 0
}

# clipboard_mask_label <podgląd> — etykieta zastępcza w REPLY (bez podpowłoki):
# „•••••••• (N characters)”. Podgląd ucięty przez cliphist („…” na końcu) albo
# przez limit etykiety menu ($2, domyślnie 120 znaków) nie zna pełnej długości,
# stąd „N+”.
clipboard_mask_label() {
    local s="$1" limit="${2:-120}" n
    n=${#s}
    if [[ "$s" == *… ]]; then
        REPLY="$CLIP_SECRET_MASK ($(( n - 1 ))+ characters)"
    elif (( n >= limit )); then
        REPLY="$CLIP_SECRET_MASK (${n}+ characters)"
    else
        REPLY="$CLIP_SECRET_MASK ($n characters)"
    fi
}
