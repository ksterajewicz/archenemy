#!/usr/bin/env bash
# =============================================
#   archenemy - tests/timer.sh
#   Timer waybara: scripts/waybar/timer.sh (render), timer-ctl.sh (kliknięcia,
#   Super+Shift+T) i lib/timer-state.sh (stan) na atrapach notify-send, pkill
#   i zegara.
#
#   1. Zejście do zera i jedno powiadomienie (audyt 2026-11-05, A11): na dwóch
#      monitorach waybar ma dwa paski i każdy co sekundę odpala własny
#      timer.sh. Oba czytały „running”, a flaga `notified` trafiała do pliku
#      dopiero po notify-send, więc „Timer finished.” przychodziło dwa razy.
#      Atrapa notify-send czeka 1 s jak demon, który odpowiada z opóźnieniem.
#   2. Dwie tury i nadwyżka (decyzja właściciela 2026-12-02): po zerze licznik
#      idzie na minus, Super+Shift+T (timer-ctl.sh switch) startuje drugą turę
#      i dolicza nadwyżkę w skali czas główny : drugi czas (25:5 → 10 min ponad
#      pracę = przerwa 7 min; 1 min ponad przerwę = praca 30 min). Przejścia,
#      pauza, reset i scroll sprawdzane na ATRAPIE ZEGARA: `date +%s` z pliku
#      $T/now, więc czas w teście nie zależy od maszyny ani obciążenia.
#   Uruchom: bash tests/timer.sh   (kod 0 = wszystko przeszło)
# =============================================

# shellcheck disable=SC2016,SC2034  # check() robi eval na cytowanym wyrażeniu
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tests/lib/environment.sh
source "$REPO/tests/lib/environment.sh"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
test_environment_init "$T" || exit 1

PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); echo "  ✓ $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  ✗ $1"; }
check() { if eval "$2"; then ok "$1"; else fail "$1"; fi; }

A="$HOME/archenemy"; D="$A/data"; ST="$D/timer-state.dat"
mkdir -p "$A/scripts/waybar/lib" "$D" "$T/bin"
cp "$REPO/scripts/waybar/timer.sh" "$REPO/scripts/waybar/timer-ctl.sh" "$A/scripts/waybar/"
cp "$REPO/scripts/waybar/lib/timer-state.sh" "$A/scripts/waybar/lib/"
cat > "$T/bin/notify-send" <<MOCK
#!/usr/bin/env bash
echo "\$*" >> "$T/notify.log"
sleep "\$(cat "$T/notify-delay" 2>/dev/null || echo 0)"
MOCK
cat > "$T/bin/pkill" <<MOCK
#!/usr/bin/env bash
echo "pkill \$*" >> "$T/pkill.log"
MOCK
# Atrapa zegara: `date +%s` oddaje liczbę z pliku $T/now; bez pliku i dla
# innych wywołań — prawdziwy date.
REAL_DATE="$(command -v date)"
cat > "$T/bin/date" <<MOCK
#!/usr/bin/env bash
if [[ "\${1:-}" == "+%s" && -f "$T/now" ]]; then cat "$T/now"; else exec "$REAL_DATE" "\$@"; fi
MOCK
chmod +x "$T/bin/"*
export PATH="$T/bin:$PATH"
echo 1 > "$D/timer-enabled.dat"

render() { bash "$A/scripts/waybar/timer.sh"; }
ctl() { bash "$A/scripts/waybar/timer-ctl.sh" "$@"; }
notes() { grep -c . "$T/notify.log"; }
field() { sed -n "s/^$1=//p" "$ST"; }
# Jedno pole z JSON-a rendera: text (bez znaczników pango), state, phase.
json() {
    python3 -c 'import json, re, sys
d = json.loads(sys.argv[1])
cls = d["class"]
print({"text": re.sub(r"<[^>]+>", "", d["text"]).split()[-1] if d["text"] else "",
       "icon": re.sub(r"<[^>]+>", "", d["text"]).split()[0] if d["text"] else "",
       "state": cls[0] if isinstance(cls, list) else cls,
       "phase": cls[1] if isinstance(cls, list) and len(cls) == 2 else ""}[sys.argv[2]])' "$1" "$2"
}
shows() { local out; out="$(render)"; [[ "$(json "$out" text)" == "$1" && "$(json "$out" state)" == "$2" && "$(json "$out" phase)" == "$3" ]]; }

# ── Część 1: prawdziwy zegar, wolne powiadomienie, dwa paski ─────────────────
echo 1 > "$T/notify-delay"
# Odliczanie skończyło się 5 s temu, powiadomienia jeszcze nie było.
expired() { : > "$T/notify.log"; printf 'status=running\nremaining=0\nend=%s\nnotified=0\n' "$(( $(date +%s) - 5 ))" > "$ST"; }

echo "== jeden pasek"
expired
out="$(render)"
check "powiadomienie: Timer finished."            '[[ "$(notes)" == 1 && "$(<"$T/notify.log")" == "-a archenemy -u critical archenemy Timer finished." ]]'
check "timer nie staje: running + notified=1"      'grep -qx status=running "$ST" && grep -qx notified=1 "$ST"'
check "render: stan overtime, licznik na minusie"  '[[ "$(json "$out" state)" == overtime && "$(json "$out" text)" == -00:0[5-9] ]]'
out="$(render)"
check "następny tik bez powiadomienia"             '[[ "$(notes)" == 1 && "$(json "$out" state)" == overtime ]]'

echo "== dwa paski naraz (dwa monitory)"
expired
render > "$T/out1" & p1=$!
render > "$T/out2" & p2=$!
wait "$p1" "$p2"
check "jedno powiadomienie, nie dwa"               '[[ "$(notes)" == 1 ]]'
check "oba paski pokazują overtime"                '[[ "$(json "$(<"$T/out1")" state)" == overtime && "$(json "$(<"$T/out2")" state)" == overtime ]]'
check "stan running + notified=1"                  'grep -qx status=running "$ST" && grep -qx notified=1 "$ST"'
check "żadnych plików pomocniczych w data/"        '[[ "$(cd "$D" && echo *)" == "timer-enabled.dat timer-state.dat" ]]'

echo "== biegnący timer"
: > "$T/notify.log"; printf 'status=running\nremaining=0\nend=%s\nnotified=0\n' "$(( $(date +%s) + 120 ))" > "$ST"
out="$(render)"
check "przed zerem bez powiadomienia i zapisu"     '[[ "$(notes)" == 0 && "$(json "$out" state)" == running ]] && grep -qx notified=0 "$ST"'

# ── Część 2: atrapa zegara ───────────────────────────────────────────────────
echo 0 > "$T/notify-delay"
at() { echo "$1" > "$T/now"; }
fresh() { rm -f "$ST" "$D/timer-duration.dat" "$D/timer-break.dat"; : > "$T/notify.log"; : > "$T/pkill.log"; }

echo "== start, zero, licznik na minusie (25 min)"
fresh; at 1000
check "świeży stan: stoi na czasie głównym"        'shows 25:00 stopped work'
ctl toggle
check "start: running, zero o 2500"                '[[ "$(field status)" == running && "$(field end)" == 2500 && "$(field phase)" == work ]]'
check "każda zmiana odświeża pasek (sygnał 11)"    'grep -qx "pkill -RTMIN+11 waybar" "$T/pkill.log"'
at 2499
check "sekunda przed zerem: 00:01, bez alarmu"     'shows 00:01 running work && [[ "$(notes)" == 0 ]]'
at 2500
check "zero: 00:00, alarm, timer biegnie dalej"    'shows 00:00 overtime work && [[ "$(notes)" == 1 && "$(field status)" == running ]]'
at 2501
check "sekunda po zerze: -00:01"                   'shows -00:01 overtime work'
at 2560
check "minuta po zerze: -01:00"                    'shows -01:00 overtime work'
at 3100
check "dziesięć minut po zerze: -10:00"            'shows -10:00 overtime work'
check "alarm tury tylko raz"                       '[[ "$(notes)" == 1 ]]'
out="$(render)"
check "po zerze ikona alarmu, JSON z dwiema klasami" '[[ "$(json "$out" icon)" == "$(printf "\xf3\xb0\x80\xa6")" ]] && python3 -c "import json,sys; d=json.loads(sys.argv[1]); assert d[\"class\"] == [\"overtime\", \"work\"]; assert \"\n\" in d[\"tooltip\"]" "$out"'

echo "== Super+Shift+T: nadwyżka pracy wydłuża przerwę (25:5)"
ctl switch
check "10 min ponad pracę → przerwa 5 + 2 = 7 min" '[[ "$(field phase)" == break && "$(field status)" == running && "$(field remaining)" == 420 && "$(field end)" == 3520 && "$(field notified)" == 0 ]]'
check "pasek: 07:00, tura break"                   'shows 07:00 running break'
out="$(render)"
check "tura przerwy ma ikonę filiżanki"            '[[ "$(json "$out" icon)" == "$(printf "\xf3\xb0\x85\xb6")" ]]'

echo "== Super+Shift+T: nadwyżka przerwy wydłuża pracę"
at 3580
check "minuta ponad przerwę: -01:00, Break finished." 'shows -01:00 overtime break && [[ "$(notes)" == 2 && "$(tail -n 1 "$T/notify.log")" == *"Break finished." ]]'
ctl switch
check "1 min ponad przerwę → praca 25 + 5 = 30 min" '[[ "$(field phase)" == work && "$(field status)" == running && "$(field remaining)" == 1800 && "$(field end)" == 5380 ]]'
check "pasek: 30:00, tura work"                    'shows 30:00 running work'

echo "== przełączenie przed zerem: następna tura z domyślnym czasem"
at 5000   # zostało 380 s pracy
ctl switch
check "praca przed zerem → przerwa równo 5 min"    '[[ "$(field phase)" == break && "$(field remaining)" == 300 && "$(field end)" == 5300 ]]'
at 5100
ctl switch
check "przerwa przed zerem → praca równo 25 min"   '[[ "$(field phase)" == work && "$(field remaining)" == 1500 && "$(field end)" == 6600 ]]'
fresh; at 100
ctl switch
check "z zatrzymanego: od razu startuje drugi czas" '[[ "$(field phase)" == break && "$(field status)" == running && "$(field remaining)" == 300 ]]'

echo "== skala z ustawionych czasów, zaokrąglenie do sekundy"
fresh; echo 50 > "$D/timer-duration.dat"; echo 10 > "$D/timer-break.dat"; at 0
ctl toggle; at 3300   # 300 s ponad 50 min pracy
ctl switch
check "50:10, 5 min ponad pracę → przerwa 10 + 1 min" '[[ "$(field phase)" == break && "$(field remaining)" == 660 ]]'
fresh; echo 30 > "$D/timer-duration.dat"; echo 7 > "$D/timer-break.dat"; at 0
ctl toggle; at 1900   # 100 s ponad 30 min pracy: 100·7/30 = 23,33
ctl switch
check "30:7, 100 s ponad pracę → +23 s (w dół)"    '[[ "$(field remaining)" == 443 ]]'
at 2443               # zero przerwy o 1900 + 443 = 2343; 100 s ponad: 100·30/7 = 428,57
ctl switch
check "30:7, 100 s ponad przerwę → +429 s (w górę)" '[[ "$(field phase)" == work && "$(field remaining)" == 2229 ]]'
fresh; at 0; ctl toggle; at 1501
ctl switch
check "25:5, 1 s ponad pracę → +0 s (0,2)"         '[[ "$(field remaining)" == 300 ]]'
fresh; at 0; ctl toggle; at 1503
ctl switch
check "25:5, 3 s ponad pracę → +1 s (0,6)"         '[[ "$(field remaining)" == 301 ]]'
fresh; at 0; ctl switch; at 100300   # 100000 s ponad przerwę · 5 = ponad limit
ctl switch
check "nadwyżka nie wydłuża tury ponad 999 min"    '[[ "$(field phase)" == work && "$(field remaining)" == 59940 ]]'

echo "== pauza"
fresh; at 1000; ctl toggle; at 1600
ctl toggle
check "pauza przed zerem zamraża resztę"           '[[ "$(field status)" == paused && "$(field remaining)" == 900 && "$(field end)" == 0 ]]'
at 5000
check "w pauzie czas stoi: 15:00"                  'shows 15:00 paused work'
ctl toggle
check "wznowienie liczy od teraz"                  '[[ "$(field status)" == running && "$(field end)" == 5900 ]]'
at 5930   # 30 s po zerze
render >/dev/null
ctl toggle
check "pauza po zerze zamraża nadwyżkę"            '[[ "$(field status)" == paused && "$(field remaining)" == -30 ]]'
at 9000
check "zapauzowana nadwyżka stoi: -00:30"          'shows -00:30 paused work'
n_before="$(notes)"
ctl toggle; at 9010
check "wznowiona nadwyżka idzie dalej: -00:40"     'shows -00:40 overtime work'
check "wznowienie nadwyżki bez drugiego alarmu"    '[[ "$(notes)" == "$n_before" ]]'
ctl toggle   # pauza przy -40 s
at 9500
ctl switch
check "przełączenie z pauzy po zerze liczy zamrożoną nadwyżkę (40 s → +8 s)" '[[ "$(field phase)" == break && "$(field status)" == running && "$(field remaining)" == 308 ]]'
fresh; at 0; ctl toggle; at 600; ctl toggle; at 700
ctl switch
check "przełączenie z pauzy przed zerem: domyślny czas" '[[ "$(field phase)" == break && "$(field remaining)" == 300 ]]'

echo "== reset i scroll"
fresh; at 0; ctl switch; at 400   # przerwa, 100 s po zerze
render >/dev/null
ctl reset
check "reset: stoi na czasie głównym, tura work"   '[[ "$(field status)" == stopped && "$(field phase)" == work && "$(field remaining)" == 1500 && "$(field notified)" == 0 ]] && shows 25:00 stopped work'
ctl adjust +1
check "scroll w górę na zatrzymanym: +1 min"       '[[ "$(field remaining)" == 1560 ]]'
ctl adjust -1; ctl adjust -1
check "scroll w dół: -1 min"                       '[[ "$(field remaining)" == 1440 ]]'
ctl toggle; before="$(<"$ST")"; ctl adjust +1
check "scroll na biegnącym: bez zmiany"            '[[ "$(<"$ST")" == "$before" ]]'
at 3000   # po zerze (start o 400, 1440 s → zero o 1840)
ctl toggle; before="$(<"$ST")"; ctl adjust +1
check "scroll na zapauzowanej nadwyżce: bez zmiany" '[[ "$(field remaining)" == -1160 && "$(<"$ST")" == "$before" ]]'
ctl reset
for _ in $(seq 30); do ctl adjust -1; done
check "scroll nie schodzi poniżej minuty"          '[[ "$(field remaining)" == 60 ]]'
check "zły argument adjust: kod 1, stan bez zmian" '! ctl adjust 5 2>/dev/null && [[ "$(field remaining)" == 60 ]]'
check "nieznana komenda: kod 1"                    '! ctl nope 2>/dev/null'

echo "== skrót przy wyłączonym timerze"
fresh; at 0; echo 0 > "$D/timer-enabled.dat"
ctl switch; rc=$?
check "kod 0, stan nietknięty, podpowiedź gdzie włączyć" '[[ $rc == 0 && ! -e "$ST" ]] && grep -q "^-a archenemy archenemy Timer is off" "$T/notify.log"'
check "wyłączony moduł: pusty tekst, klasa off"    '[[ "$(render)" == "{\"text\":\"\",\"class\":\"off\"}" ]]'
echo 1 > "$D/timer-enabled.dat"

echo "== plik stanu sprzed dwóch tur (status=finished, bez phase)"
fresh; at 7000
printf 'status=finished\nremaining=0\nend=0\nnotified=1\n' > "$ST"
check "dawny alarm = skasowany: stoi na czasie głównym" 'shows 25:00 stopped work && [[ "$(notes)" == 0 ]]'
ctl toggle
check "klik startuje od czasu głównego"            '[[ "$(field status)" == running && "$(field phase)" == work && "$(field end)" == 8500 && "$(field notified)" == 0 ]]'
printf 'status=running\nremaining=0\nend=7300\nnotified=0\n' > "$ST"
check "biegnący plik bez phase: tura work"         'shows 05:00 running work'
printf 'status=paused\nphase=obiad\nremaining=abc\nend=-5\nnotified=x\n' > "$ST"
check "śmieci w pliku: wartości domyślne, kod 0"   'shows 25:00 paused work'

echo "== zmiana stanu pod blokadą katalogu danych"
if command -v flock >/dev/null 2>&1; then
    fresh; at 0
    ( flock 9; sleep 0.7; : > "$T/released" ) 9<"$D" &
    holder=$!
    for _ in $(seq 50); do flock -n "$D" true 2>/dev/null || break; sleep 0.05; done
    rm -f "$T/released"
    ctl switch
    check "timer-ctl czeka na blokadę rendera, potem zapisuje" '[[ -e "$T/released" && "$(field phase)" == break ]]'
    wait "$holder"
else
    ok "brak flock — bez blokady, jak w skryptach (pominięte)"
fi
check "żadnych plików pomocniczych w data/"        '[[ "$(cd "$D" && echo *)" == "timer-enabled.dat timer-state.dat" ]]'

echo ""
echo "Wynik: $PASS ✓ / $FAIL ✗"
((FAIL == 0))
