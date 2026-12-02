#!/usr/bin/env bash
# =============================================
#   archenemy - tests/waybar-clicks.sh
#   Akcje LPM paska dodane ze standardem kliknięć (decyzja właściciela
#   2026-12-02: PPM przełącza albo wycisza, LPM otwiera panel modułu):
#     - scripts/waybar/profile-panel.sh — panel profilu zasilania:
#       rog-control-center tylko na ASUS ROG (data/hardware.dat), w osobnej
#       sesji (waybar przy przeładowaniu zabija procesy uruchomione z
#       kliknięć), jedna instancja przy podwójnym kliknięciu, powiadomienie
#       zamiast ciszy, gdy programu nie ma albo nie wstał;
#     - scripts/waybar/micmute.sh open — wejścia dźwięku: pavucontrol -t 4,
#       też w osobnej sesji, w języku użytkownika (bez LC_ALL=C skryptu).
#   Które kliknięcie woła który skrypt w każdym rice'ie, sprawdza
#   tests/rice-completeness.sh. Atrapy rog-control-center, pavucontrol
#   i notify-send; bez asusd, PipeWire i waybara, zapis tylko w mktemp.
#   Uruchom: bash tests/waybar-clicks.sh   (kod 0 = wszystko przeszło)
# =============================================

# shellcheck disable=SC2016,SC2034  # check() robi eval na cytowanym wyrażeniu
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tests/lib/timing.sh
source "$REPO/tests/lib/timing.sh"
# shellcheck source=tests/lib/environment.sh
source "$REPO/tests/lib/environment.sh"
T="$(mktemp -d)"
# Atrapy paneli żyją we własnych sesjach (to właśnie sprawdzamy), więc nie
# zabije ich koniec pakietu — sprzątamy po PID-ach z logu.
cleanup() {
    local pid
    while read -r pid; do
        [[ "$pid" =~ ^[0-9]+$ ]] && kill "$pid" 2>/dev/null
    done < <(sed -n 's/^start pid=\([0-9]*\) .*/\1/p' "$T/panel.log" "$T/pavu.log" 2>/dev/null)
    rm -rf "$T"
}
trap cleanup EXIT
test_environment_init "$T" || exit 1
test_timing_init "$T"

PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); echo "  ✓ $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  ✗ $1"; }
check() { if eval "$2"; then ok "$1"; else fail "$1"; fi; }

A="$HOME/archenemy"; HW="$A/data/hardware.dat"
mkdir -p "$A/scripts/waybar" "$A/scripts/lib" "$A/data" "$T/bin" "$T/bin-panel" "$T/bin-min"
cp "$REPO/scripts/waybar/profile-panel.sh" "$REPO/scripts/waybar/micmute.sh" "$A/scripts/waybar/"
cp "$REPO/scripts/lib/runtime-dir.sh" "$A/scripts/lib/"
PANEL_SH="$A/scripts/waybar/profile-panel.sh"
MIC_SH="$A/scripts/waybar/micmute.sh"
LOCK="$XDG_RUNTIME_DIR/archenemy-profile-panel.lock"
export MOCK_LOG="$T/panel.log" MOCK_MODE="$T/panel.mode" PAVU_LOG="$T/pavu.log" NOTIFY_LOG="$T/notify.log"

# Atrapa rog-control-center. Tryb z pliku: run = program działający w tle
# (jak z ikoną w zasobniku), second = druga instancja, która przekazała okno
# działającej i wyszła z 0 (main.rs 6.5.0), fail = kod 1 (asusd nie działa).
# Loguje PID, sesję i to, czy odziedziczyła deskryptor 9 (blokadę startu).
cat > "$T/bin-panel/rog-control-center" <<'MOCK'
#!/usr/bin/env bash
fd9=closed; [[ -e "/proc/$$/fd/9" ]] && fd9=open
sid="$(ps -o sid= -p "$$" | tr -d ' ')"
printf 'start pid=%s sid=%s fd9=%s args=[%s]\n' "$$" "$sid" "$fd9" "$*" >> "$MOCK_LOG"
case "$(cat "$MOCK_MODE" 2>/dev/null)" in
    fail)   exit 1 ;;
    second) exit 0 ;;
    *)      exec sleep 60 ;;
esac
MOCK
cat > "$T/bin/pavucontrol" <<'MOCK'
#!/usr/bin/env bash
sid="$(ps -o sid= -p "$$" | tr -d ' ')"
printf 'start pid=%s sid=%s lc_all=%s args=[%s]\n' "$$" "$sid" "${LC_ALL-unset}" "$*" >> "$PAVU_LOG"
exec sleep 60
MOCK
cat > "$T/bin/notify-send" <<'MOCK'
#!/usr/bin/env bash
echo "NOTIFY: $*" >> "$NOTIFY_LOG"
MOCK
chmod 755 "$T/bin/pavucontrol" "$T/bin/notify-send" "$T/bin-panel/rog-control-center"
# PATH bez programów: tylko bash, env i atrapa notify-send (dowiązania, nie
# chmod — chmod przeszedłby przez dowiązanie do /usr/bin).
for tool in bash env; do ln -s "$(command -v "$tool")" "$T/bin-min/$tool"; done
ln -s "$T/bin/notify-send" "$T/bin-min/notify-send"
BASE_PATH="$PATH"
MY_SID="$(ps -o sid= -p "$$" | tr -d ' ')"

reset_logs() { : > "$MOCK_LOG"; : > "$PAVU_LOG"; : > "$NOTIFY_LOG"; echo run > "$MOCK_MODE"; }
starts() { grep -c '^start ' "$1"; }
field() { sed -n "\$s/.* $2=\([^ ]*\).*/\1/p" "$1"; }
# Okno startu 2 s zamiast 3 (hak tylko z ARCHENEMY_TEST=1).
panel() { ARCHENEMY_TEST=1 ARCHENEMY_PANEL_WINDOW=2 PATH="$T/bin-panel:$T/bin:$BASE_PATH" bash "$PANEL_SH"; }
# Blokada startu wolna = nadzorca poprzedniego kliknięcia skończył.
lock_free() { [[ ! -e "$LOCK" ]] || flock -n "$LOCK" true; }
wait_lock_free() {
    local i
    for (( i = 0; i < 100; i++ )); do lock_free && return 0; sleep 0.1; done
    echo "ZABEZPIECZENIE: blokada startu panelu nie została zwolniona" >&2
    return 1
}

echo "== profile-panel.sh: sprzęt bez panelu"
reset_logs; echo universal > "$HW"
panel; rc=$?
check "universal: kod 0, nic nie uruchamia, bez powiadomienia" '[[ $rc == 0 && ! -s "$MOCK_LOG" && ! -s "$NOTIFY_LOG" ]]'
rm -f "$HW"; panel; rc=$?
check "brak hardware.dat: kod 0, nic nie uruchamia"            '[[ $rc == 0 && ! -s "$MOCK_LOG" && ! -s "$NOTIFY_LOG" ]]'
echo "asus-inny" > "$HW"; panel; rc=$?
check "nieznana wartość: kod 0, nic nie uruchamia"             '[[ $rc == 0 && ! -s "$MOCK_LOG" ]]'

echo "== profile-panel.sh: ASUS ROG"
reset_logs; printf 'asus\n' > "$HW"
panel; rc=$?
if test_wait_file 10 "$MOCK_LOG"; then
    pid="$(field "$MOCK_LOG" pid)"
    check "kod 0 i skrypt wraca, gdy panel jeszcze działa (pasek nie czeka)" '[[ $rc == 0 ]] && kill -0 "$pid" 2>/dev/null'
    check "osobna sesja: przeładowanie waybara nie zabije panelu"           '[[ -n "$(field "$MOCK_LOG" sid)" && "$(field "$MOCK_LOG" sid)" != "$MY_SID" ]]'
    check "panel nie dziedziczy blokady startu (deskryptor 9 zamknięty)"     '[[ "$(field "$MOCK_LOG" fd9)" == closed ]]'
    check "bez argumentów: rog-control-center otwiera okno"                  '[[ "$(field "$MOCK_LOG" args)" == "[]" ]]'
    # Drugie kliknięcie w oknie startu: nadzorca pierwszego trzyma blokadę.
    panel; panel
    sleep 0.5
    check "podwójne kliknięcie przy starcie: jedna instancja"                '[[ "$(starts "$MOCK_LOG")" == 1 ]]'
    wait_lock_free
    check "po oknie startu panel działa dalej, bez powiadomienia"            'kill -0 "$pid" 2>/dev/null && [[ ! -s "$NOTIFY_LOG" ]]'
    # Po starcie kolejne kliknięcie znów woła program: działająca instancja
    # dostaje polecenie otwarcia okna, druga wychodzi z 0 — bez powiadomienia.
    echo second > "$MOCK_MODE"
    panel
    for (( i = 0; i < 100; i++ )); do [[ "$(starts "$MOCK_LOG")" -ge 2 ]] && break; sleep 0.1; done
    wait_lock_free
    check "kliknięcie przy działającym panelu woła program ponownie (okno)"  '[[ "$(starts "$MOCK_LOG")" == 2 ]]'
    check "druga instancja z kodem 0: bez powiadomienia"                     '[[ ! -s "$NOTIFY_LOG" ]]'
    kill "$pid" 2>/dev/null
else
    fail "ZABEZPIECZENIE: panel nie wystartował na ASUS ROG (kod skryptu $rc)"
fi

echo "== profile-panel.sh: nieudany start i brak programu"
reset_logs; echo fail > "$MOCK_MODE"
panel; rc=$?
if test_wait_file 10 "$NOTIFY_LOG"; then
    check "kod 1 programu w oknie startu: krytyczne powiadomienie z kodem"  'grep -q "^NOTIFY: -a archenemy -u critical archenemy rog-control-center did not start (exit code 1)" "$NOTIFY_LOG"'
    check "jedno powiadomienie, jedna próba"                                 '[[ "$(grep -c . "$NOTIFY_LOG")" == 1 && "$(starts "$MOCK_LOG")" == 1 ]]'
else
    fail "ZABEZPIECZENIE: brak powiadomienia po nieudanym starcie"
fi
wait_lock_free
reset_logs
ARCHENEMY_TEST=1 PATH="$T/bin-min" bash "$PANEL_SH"; rc=$?
check "ASUS bez rog-control-center: kod 1 i powiadomienie z instalatorem"    '[[ $rc == 1 ]] && grep -q "^NOTIFY: -a archenemy -u critical archenemy rog-control-center is not installed.*asus-installation.sh" "$NOTIFY_LOG"'
check "bez programu nic nie startuje w tle"                                  '[[ ! -s "$MOCK_LOG" ]]'

echo "== micmute.sh open: wejścia dźwięku w pavucontrol"
reset_logs
PATH="$T/bin:$BASE_PATH" bash "$MIC_SH" open > "$T/open.out" 2>&1; rc=$?
if test_wait_file 10 "$PAVU_LOG"; then
    pid="$(field "$PAVU_LOG" pid)"
    check "pavucontrol -t 4 (zakładka Input Devices)"                        'grep -q "args=\[-t 4\]$" "$PAVU_LOG"'
    check "kod 0, bez wyjścia, skrypt wraca przy otwartym panelu"            '[[ $rc == 0 && ! -s "$T/open.out" ]] && kill -0 "$pid" 2>/dev/null'
    check "osobna sesja"                                                     '[[ -n "$(field "$PAVU_LOG" sid)" && "$(field "$PAVU_LOG" sid)" != "$MY_SID" ]]'
    check "język użytkownika: panel nie dostaje LC_ALL=C skryptu"            '[[ "$(field "$PAVU_LOG" lc_all)" == "$LC_ALL" && "$LC_ALL" != C ]]'
    kill "$pid" 2>/dev/null
else
    fail "ZABEZPIECZENIE: pavucontrol nie wystartował (kod skryptu $rc)"
fi
reset_logs
PATH="$T/bin-min" bash "$MIC_SH" open > "$T/open.out" 2>&1; rc=$?
check "bez pavucontrol: kod 0, cisza, nic nie startuje"                      '[[ $rc == 0 && ! -s "$T/open.out" && ! -s "$PAVU_LOG" ]]'

echo ""
test_timing_ok || FAIL=$((FAIL + 1))
echo "Wynik: $PASS ✓ / $FAIL ✗"
((FAIL == 0))
