#!/usr/bin/env bash
# =============================================
#   archenemy - tests/rofi-clipboard.sh
#   Atrapy bez Wayland; wszystkie zapisy wyłącznie w mktemp.
# =============================================
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export HOME="$T/home" XDG_CACHE_HOME="$T/cache" TMPDIR="$T" TEST_DIR="$T"
mkdir -p "$HOME" "$T/bin"
export PATH="$T/bin:$PATH"
GATE="$REPO/scripts/rofi/rofi_clipboard.sh"
PASS=0; FAIL=0
ok() { PASS=$((PASS+1)); echo "  ✓ $1"; }
fail() { FAIL=$((FAIL+1)); echo "  ✗ $1"; }
check() { local label="$1"; shift; if "$@"; then ok "$label"; else fail "$label"; fi; }
cat > "$T/bin/cliphist" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$TEST_DIR/commands"
case "$1" in
    list) cat "$TEST_DIR/history"; exit "${LIST_RC:-0}" ;;
    decode)
        case "${DECODE_MODE:-success}" in
            fail) exit 1 ;;
            partial) printf 'partial entry'; exit 1 ;;
            empty) exit 0 ;;
            hang) exec sleep 30 ;;
        esac
        if [[ -n "${DECODE_FILE:-}" ]]; then cat "$DECODE_FILE"
        else printf 'full entry %s\nsecond line\n' "$2"; fi ;;
    delete) cat > "$TEST_DIR/deleted" ;;
    wipe) : > "$TEST_DIR/wiped" ;;
esac
MOCK
cat > "$T/bin/wl-copy" <<'MOCK'
#!/usr/bin/env bash
: > "$TEST_DIR/copy-called"
cat > "$TEST_DIR/copied"
MOCK
cat > "$T/bin/rofi" <<'MOCK'
#!/usr/bin/python3
import os, pathlib, sys
p=pathlib.Path(os.environ['TEST_DIR'])
args=sys.argv[1:]
with (p/'rofi-args').open('a') as f: f.write(repr(args)+'\n')
if '-e' in args:
    (p/'message').write_text(args[args.index('-e')+1]); sys.exit(0)
n=len(list(p.glob('menu-*')))
(p/f'menu-{n}').write_bytes(sys.stdin.buffer.read())
answers=(p/'answers').read_text().splitlines()
a=answers.pop(0) if answers else 'ESC'
(p/'answers').write_text('\n'.join(answers)+'\n' if answers else '')
if a=='ESC': sys.exit(1)
print(a)
MOCK
# Miniatury są atrapami: sprawdzamy protokół i sprzątanie, nie renderowanie PNG.
cat > "$T/bin/glycin-thumbnailer" <<'MOCK'
#!/usr/bin/env bash
while (($#)); do
    if [[ "$1" == --output ]]; then printf 'thumbnail' > "$2"; break; fi
    shift
done
MOCK
chmod +x "$T/bin/"*
reset_case() {
    rm -f "$T/"{commands,copied,copy-called,deleted,wiped,message,rofi-args,menu-*}
    printf '92\tfirst\tline\r\n11\tsecond entry\n' > "$T/history"
    printf '%s\n' "$@" > "$T/answers"
}
run() { "$GATE" > "$T/stdout" 2> "$T/stderr"; RC=$?; }
reset_case 1; run
check 'selected index decodes the matching ID' grep -qx 'decode 11' "$T/commands"
printf 'full entry 11\nsecond line\n' > "$T/expected"
check 'full multiline content reaches wl-copy' cmp -s "$T/expected" "$T/copied"
check 'one line per entry, no control characters' python3 -c 'import pathlib,sys; b=pathlib.Path(sys.argv[1]).read_bytes(); assert b == b"first line \nsecond entry\nDelete entry\nClear history\n"' "$T/menu-0"
check 'decoded text cache is removed after copying' test -z "$(find "$XDG_CACHE_HOME" -mindepth 1 -print -quit)"
no_icon_override() { ! grep -q element-icon "$T/rofi-args"; }
check 'text-only menu has no icon override' no_icon_override
check 'successful multiline copy returns zero' test "$RC" = 0
reset_case 0
printf '\211PNG\r\n\032\n\000\377\200binary\000\n' > "$T/expected"
DECODE_FILE="$T/expected" run
check 'binary content including NUL reaches wl-copy unchanged' cmp -s "$T/expected" "$T/copied"
check 'successful binary copy returns zero' test "$RC" = 0
reset_case ESC
printf '92\t%s\n' "$(printf '%160s' x)" > "$T/history"
run
check 'long preview is limited to 120 characters' python3 -c 'import pathlib,sys; assert len(pathlib.Path(sys.argv[1]).read_text().splitlines()[0]) == 120' "$T/menu-0"
reset_case ESC; run
check 'Esc performs no clipboard operation' test "$(cat "$T/commands")" = list
reset_case 999; run
check 'invalid index performs no clipboard operation' test "$(cat "$T/commands")" = list
reset_case 2 1; run
check 'Delete entry passes ID through stdin' test "$(cat "$T/deleted")" = 11
check 'delete does not decode or copy text' test ! -e "$T/copied"
reset_case 3 0; run
check 'clear defaults to No' test ! -e "$T/wiped"
reset_case 3 ESC; run
check 'Esc cancels clear confirmation' test ! -e "$T/wiped"
reset_case 3 1; run
check 'confirmed clear invokes wipe' test -f "$T/wiped"
reset_case; : > "$T/history"; run
check 'empty history shows English message' test "$(cat "$T/message")" = 'Clipboard history is empty'
check 'empty history opens no choice menu' test ! -e "$T/menu-0"
reset_case; printf 'opening db: please store something first' > "$T/history"
LIST_RC=1 run
check 'missing database is an empty history' test "$RC" = 0
reset_case; printf 'permission denied' > "$T/history"; LIST_RC=1 run
check 'database errors are reported as errors' test "$RC" = 1
for mode in fail partial empty; do
    reset_case 0
    printf 'previous clipboard\ncontents\000\377' > "$T/expected"
    cp "$T/expected" "$T/copied"
    DECODE_MODE="$mode" run
    check "$mode decode is reported as an error" test "$RC" = 1
    check "$mode decode shows English error" grep -Fxq 'Cannot decode clipboard entry. It may have been removed.' "$T/message"
    check "$mode decode does not invoke wl-copy" test ! -e "$T/copy-called"
    check "$mode decode preserves previous clipboard" cmp -s "$T/expected" "$T/copied"
    check "$mode decode removes private cache" test -z "$(find "$XDG_CACHE_HOME" -mindepth 1 -print -quit)"
done
reset_case ESC; printf '92\t[[ binary data 1 KiB png 32x32 ]]\n' > "$T/history"; run
check 'image entry carries rofi icon metadata' python3 -c 'import pathlib,sys; b=pathlib.Path(sys.argv[1]).read_bytes(); assert b"\0icon\x1f" in b; assert b"thumbnail" in b or b"archenemy-clipboard." in b' "$T/menu-0"
check 'image previews decode only numeric ID' grep -qx 'decode 92' "$T/commands"
check 'icon size override only with images' grep -q 'element-icon' "$T/rofi-args"
check 'private image cache is removed on Esc' test -z "$(find "$XDG_CACHE_HOME" -mindepth 1 -print -quit)"
# ── Duża historia (zgłoszenie właściciela 2026-12-02: Super+C „włącza się bardzo
# wolno”). cliphist trzyma domyślnie 750 wpisów; dawniej każdy wpis kosztował
# podpowłokę i dwa `tr`, a każdy obraz narzędzie miniatur. Sprawdzamy wynik na
# pełnej historii oraz to, że liczba procesów nie rośnie z liczbą wpisów.
big_history() {  # $1 = liczba wpisów; ID malejąco jak w `cliphist list`
    local i
    for (( i = $1; i >= 1; i-- )); do printf '%d\tentry %d\n' "$i" "$i"; done
}
reset_case 749
big_history 750 > "$T/history"
# W środku historii wpis ze znakami sterującymi (ESC, BEL) i tabulatorem.
sed -i $'s/^400\tentry 400$/400\tesc\e[31m\a\ttab/' "$T/history"
run
big_history 750 | cut -f2 | sed 's/^entry 400$/esc[31m tab/' > "$T/expected-menu"
printf 'Delete entry\nClear history\n' >> "$T/expected-menu"
check '750 entries: every row once, same order, sanitized' cmp -s "$T/expected-menu" "$T/menu-0"
check '750 entries: last row decodes the oldest ID' grep -qx 'decode 1' "$T/commands"
check '750 entries: one list call, one decode' test "$(grep -c . "$T/commands")" = 2
printf 'full entry 1\nsecond line\n' > "$T/expected"
check '750 entries: the selected entry reaches wl-copy' cmp -s "$T/expected" "$T/copied"
reset_case 750 0
big_history 750 > "$T/history"
run
check '750 entries: Delete entry removes the chosen ID' test "$(cat "$T/deleted")" = 750
# Wiersze są dzielone w pamięci (bez `read`): wzorce powłoki, odstępy i wiersze
# bez ID muszą wyjść tak samo jak z pętli `while read`.
reset_case ESC
# shellcheck disable=SC2016  # dosłowne $HOME i `id` to dane testu, nie kod
printf '9\t*\n8\t/etc/*\n\n7\t  two  spaces  \nnot-an-entry\n6x\tbad id\n5\t[a-z]? $HOME `id`\n' > "$T/history"
( cd / && run )
# shellcheck disable=SC2016
printf '*\n/etc/*\n  two  spaces  \n[a-z]? $HOME `id`\nDelete entry\nClear history\n' > "$T/expected-menu"
check 'glob characters, spaces and shell syntax stay literal text' cmp -s "$T/expected-menu" "$T/menu-0"
# Liczba procesów zamiast czasu (czas zależy od maszyny i obciążenia): różnica
# numerów PID sprzed i po zbudowaniu menu, najlepszy z trzech biegów (inne
# procesy systemu też biorą PID-y). Stary kod: ponad 2250 procesów na 750
# wpisów; nowy: kilkanaście, niezależnie od liczby wpisów.
pid_probe() { bash -c 'echo $$'; }
best=""
for _ in 1 2 3; do
    reset_case ESC
    big_history 750 > "$T/history"
    before=$(pid_probe); run; after=$(pid_probe)
    delta=$(( after - before ))
    (( delta > 0 )) || continue   # zawinięcie numeracji PID: bieg bez wyniku
    [[ -n "$best" ]] && (( best <= delta )) || best=$delta
done
no_process_per_entry() { [[ -n "$best" ]] && (( best < 400 )); }
check "750 entries: no process per entry (${best:-?} new PIDs in the best of 3 runs, limit 400)" no_process_per_entry
# Obrazy: podgląd dostaje tylko 48 najnowszych (IMAGE_MAX), reszta samą etykietę.
image_history() {  # $1 = liczba wpisów-obrazów
    local i
    for (( i = $1; i >= 1; i-- )); do printf '%d\t[[ binary data 2 MiB png 1920x1080 ]]\n' "$i"; done
}
# Budżet czasu podniesiony hakiem testowym: tu liczy się sam limit liczby
# (budżet 1 s sprawdza KONTRAKT niżej), a atrapa cliphist na wolnej maszynie
# potrzebuje na 48 dekodowań więcej niż sekundę.
reset_case ESC; image_history 60 > "$T/history"
ARCHENEMY_TEST=1 ARCHENEMY_CLIPBOARD_BUDGET_MS=60000 run
check '60 images: 48 newest are decoded for previews' test "$(grep -c '^decode ' "$T/commands")" = 48
check '60 images: the oldest previewed is ID 13' grep -qx 'decode 13' "$T/commands"
check '60 images: 48 rows carry an icon, 60 rows listed' python3 -c 'import pathlib,sys; b=pathlib.Path(sys.argv[1]).read_bytes(); assert b.count(b"\0icon\x1f") == 48, b.count(b"\0icon\x1f"); assert b.count(b"\n") == 62, b.count(b"\n")' "$T/menu-0"
check '60 images: private cache is removed on Esc' test -z "$(find "$XDG_CACHE_HOME" -mindepth 1 -print -quit)"
reset_case ESC; image_history 3 > "$T/history"; DECODE_MODE=fail run
check 'failed preview decode: row without an icon, menu still opens' python3 -c 'import pathlib,sys; b=pathlib.Path(sys.argv[1]).read_bytes(); assert b"\0icon" not in b; assert b.count(b"\n") == 5' "$T/menu-0"
# KONTRAKT (bez skali): zawieszony cliphist decode nie blokuje menu — każdy
# decode ma limit 1 s, a wszystkie podglądy razem budżet 1 s (IMAGE_BUDGET_MS).
reset_case ESC; image_history 20 > "$T/history"
started=$SECONDS; DECODE_MODE=hang run; elapsed=$(( SECONDS - started ))
check "KONTRAKT: hung preview decodes do not block the menu (${elapsed} s, limit 6 s)" test "$elapsed" -lt 6
check 'hung preview decodes: menu opens with all rows, no icons' python3 -c 'import pathlib,sys; b=pathlib.Path(sys.argv[1]).read_bytes(); assert b"\0icon" not in b; assert b.count(b"\n") == 22' "$T/menu-0"
check 'hung preview decodes: private cache is removed' test -z "$(find "$XDG_CACHE_HOME" -mindepth 1 -print -quit)"
# Izolowany PATH pozwala sprawdzić braki także na maszynie z prawdziwym cliphist.
mkdir "$T/limited"
ln -s "$(command -v dirname)" "$T/limited/dirname"
for missing in cliphist wl-copy rofi; do
    for binary in cliphist wl-copy rofi; do
        rm -f "$T/limited/$binary"
        [[ "$binary" == "$missing" ]] || ln -s "$T/bin/$binary" "$T/limited/$binary"
    done
    reset_case
    PATH="$T/limited" /bin/bash "$GATE" > "$T/stdout" 2> "$T/stderr"; RC=$?
    case "$missing" in cliphist) package=cliphist;; wl-copy) package=wl-clipboard;; rofi) package=rofi;; esac
    check "missing $missing reports package $package" grep -q "Install package: $package" "$T/stderr"
done
for rice in white-blue tron asia-n-rice dither-flux crt yin yang; do
    check "Super+C bind in $rice" grep -Fq 'hl.bind(mainMod .. " + C", hl.dsp.exec_cmd("~/archenemy/scripts/rofi/rofi_clipboard.sh"))' "$REPO/rices/$rice/hypr/hyprland.lua"
done
if grep -q rofi_clipboard "$REPO/rices/white-blue_beta/hypr/hyprland.lua"; then
    fail 'frozen beta has no new bind'
else
    ok 'frozen beta has no new bind'
fi
echo "Result: $PASS passed / $FAIL failed"
[[ "$FAIL" == 0 ]]
