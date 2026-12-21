#!/usr/bin/env bash
# =============================================
#   archenemy - tests/flux-wall-edges.sh
#   Ostrość krawędzi animacji flux-walla (zgłoszenie właściciela 2026-11-24:
#   „czasem jest rozmazane, na wszystkich rice”). Bufor jest 1:1 z pikselami
#   ekranu, a obraz wyglądał na niską rozdzielczość, bo ukośne i okrągłe
#   krawędzie były twarde (piksel w kształcie albo poza nim = schodki).
#   Tryb gładki składa je kryciem `edge_cover` (przejście 1 px); raster
#   Bayera (rice dither-flux) zostaje bez zmian. Dwie części:
#
#   1. Statycznie (zawsze), KAŻDY shaders/*.frag znaleziony globem:
#        - albo ma wspólną definicję edge_cover (tekst 1:1) i jej używa,
#        - albo mówi w nagłówku „Krawędzie: <powód>”, czemu jej nie potrzebuje.
#      Nowy shader bez jednego z dwojga = ✗. Sam detektor jest sprawdzany
#      na złych i dobrych przykładach.
#   2. Render (gdy jest `make -C src/flux-wall tools`): każdy shader
#      z edge_cover obok swojej kopii z twardą krawędzią (step zamiast
#      przejścia): najwyżej połowa schodków (pngstat.py steps), a --dither
#      bajt w bajt. Kształt pilnuje gałąź rastrowa, liczona osobno: przy
#      palecie jednokolorowej średnia jasność obu trybów różni się do 10 %
#      (zmierzone 0–4 %; szprychy tunelu z „duchem” w pół jasności: 78 %).
#      Bez narzędzia: skip, policzony w ostatniej linii.
#   Uruchom: bash tests/flux-wall-edges.sh   (kod 0 = wszystko przeszło)
# =============================================

# shellcheck disable=SC1111  # „” w komunikatach to tekst
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tests/lib/timing.sh
source "$REPO/tests/lib/timing.sh"
FW="$REPO/src/flux-wall"
OFF="$FW/build/offscreen"
# shellcheck source=tests/lib/environment.sh
source "$REPO/tests/lib/environment.sh"
T="$(mktemp -d)" || exit 1
trap 'rm -rf "$T"' EXIT
test_environment_init "$T" || exit 1
test_timing_init "$T"

PASS=0; FAIL=0; SKIP=0
ok()   { PASS=$((PASS + 1)); echo "  ✓ $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  ✗ $1"; }
skip() { SKIP=$((SKIP + 1)); echo "  ? skip: $1"; }

# ─── 1. statycznie: edge_cover albo powód ────────────────────────────────────

DEF='float edge_cover(float d) { return clamp(d + 0.5, 0.0, 1.0); }'

# edge_state <plik> → uzywa | powod | brak | inna-definicja | nieuzywana | sprzeczne
edge_state() {
    local uses reason=0 def=0
    uses="$(grep -c 'edge_cover(' "$1")"
    grep -qE '^ \* Krawędzie: .{10,}' "$1" && reason=1
    grep -qxF -- "$DEF" "$1" && def=1
    if ((uses == 0)); then
        if ((reason)); then echo powod; else echo brak; fi
    elif ((!def)); then echo inna-definicja
    elif ((uses < 2)); then echo nieuzywana
    elif ((reason)); then echo sprzeczne
    else echo uzywa; fi
}

echo "detektor: złe przykłady wykryte, dobre przepuszczone"
expect_state() {  # expect_state <stan> <opis> <treść>
    printf '%s\n' "$3" > "$T/sample.frag"
    local got; got="$(edge_state "$T/sample.frag")"
    if [[ "$got" == "$1" ]]; then ok "$2 → $1"; else fail "$2: oczekiwane $1, jest $got"; fi
}
expect_state brak           "shader bez edge_cover i bez powodu" 'void main() { if (r < R) f = 1.0; }'
expect_state brak           "pusty powód"                         ' * Krawędzie:'
expect_state inna-definicja "zmieniona kopia definicji"           "${DEF/0.5/2.5}"$'\n''x = edge_cover(d);'
expect_state nieuzywana     "sama definicja"                      "$DEF"
expect_state uzywa          "definicja i użycie"                  "$DEF"$'\n''x = edge_cover(d);'
expect_state powod          "powód w nagłówku"                    ' * Krawędzie: brak kształtów, ciągłe pole szumu'

echo "każda animacja: gładkie krawędzie albo powód"
soft=()
n=0
for frag in "$FW"/shaders/*.frag; do
    [[ -f "$frag" ]] || continue
    n=$((n + 1)); name="$(basename "$frag" .frag)"
    case "$(edge_state "$frag")" in
        uzywa)          ok "$name: edge_cover"; soft+=("$frag") ;;
        powod)          ok "$name: $(sed -n 's/^ \* Krawędzie: \(.*\) — bez edge_cover.*/\1/p' "$frag")" ;;
        inna-definicja) fail "$name: definicja edge_cover inna niż wspólna: $DEF" ;;
        nieuzywana)     fail "$name: edge_cover zdefiniowane, ale nieużywane" ;;
        sprzeczne)      fail "$name: ma edge_cover i jednocześnie powód, by go nie mieć" ;;
        *)              fail "$name: ani edge_cover, ani „Krawędzie: <powód>” w nagłówku — ukośne i okrągłe krawędzie wyjdą schodkowe" ;;
    esac
done
((n > 0)) || fail "nie znaleziono żadnego .frag w $FW/shaders"
((${#soft[@]} > 0)) || fail "żaden shader nie używa edge_cover — zmienił się zapis?"

# ─── 2. render: mniej schodków, ten sam kształt, raster bez zmian ────────────

echo "offscreen: edge_cover obok twardej krawędzi"
if [[ ! -x "$OFF" ]]; then
    skip "render krawędzi: brak $OFF — zbuduj: make -C src/flux-wall tools"
else
    stat_png() { python3 "$FW/tools/pngstat.py" "$@"; }
    luma() { stat_png mean "$1" | sed -n 's/^srednia \([0-9.]*\),.*/\1/p'; }
    render() {  # render <frag> <katalog> <dźwięk> <flaga> [paleta]
        mkdir -p "$2"
        test_timeout 120 "$OFF" "$1" -o "$2" -s 1280x720 -f 30 -t 0.35 --audio "$3" -p "${5:-000000,808080,FFFFFF}" "$4" >"$2/log" 2>&1
    }
    check_render() {  # check_render <frag> → linia wyniku „✓…”/„✗…”
        local name d hard audio s h lr ls png
        name="$(basename "$1" .frag)"; d="$T/r/$name"; hard="$d/src/$name.frag"; png="$name-00.35.png"
        mkdir -p "$d/src"
        [[ -f "${1%.frag}.update.glsl" ]] && cp "${1%.frag}.update.glsl" "$d/src/"
        awk -v def="$DEF" '$0 == def { print "float edge_cover(float d) { return d > 0.0 ? 1.0 : 0.0; }"; next } { print }' "$1" > "$hard"
        # cisza: kształty bez szumu cząstek; ślad oscyloskopu ma ukośne krawędzie dopiero z sygnałem
        for audio in silence synth; do
            if ! render "$1" "$d/s" "$audio" --no-dither || ! render "$hard" "$d/h" "$audio" --no-dither; then
                echo "✗ $name: offscreen padł: $(tail -qn 1 "$d/s/log" "$d/h/log" 2>/dev/null | tr '\n' ' ')"; return
            fi
            s="$(stat_png steps "$d/s/$png")"; h="$(stat_png steps "$d/h/$png")"
            [[ "$s" =~ ^[0-9]+$ && "$h" =~ ^[0-9]+$ ]] || { echo "✗ $name: pngstat.py steps: '$s' / '$h'"; return; }
            ((h >= 100)) && break
        done
        if ((h < 100)); then echo "✗ $name: twarda kopia ma tylko $h schodków — nie ma czego porównać"; return; fi
        if ((s * 2 > h)); then echo "✗ $name: schodki $s wobec $h przy twardej krawędzi (najwyżej połowa)"; return; fi
        if ! render "$1" "$d/mr" synth --dither 000000,FFFFFF,FFFFFF || ! render "$1" "$d/ms" synth --no-dither 000000,FFFFFF,FFFFFF; then
            echo "✗ $name: offscreen z paletą jednokolorową padł"; return
        fi
        lr="$(luma "$d/mr/$png")"; ls="$(luma "$d/ms/$png")"
        if ! awk -v a="$lr" -v b="$ls" 'BEGIN { d = a - b; if (d < 0) d = -d; exit !(a > 0 && d <= 0.10 * a) }'; then
            echo "✗ $name: tryb gładki ma inny kształt niż raster: średnia jasność $ls wobec $lr"; return
        fi
        if ! render "$1" "$d/ds" synth --dither || ! render "$hard" "$d/dh" synth --dither; then echo "✗ $name: offscreen --dither padł"; return; fi
        if ! cmp -s "$d/ds/$png" "$d/dh/$png"; then echo "✗ $name: edge_cover zmienia raster (--dither)"; return; fi
        echo "✓ $name: schodki $s wobec $h ($audio), jasność $ls wobec $lr w rastrze, raster bez zmian"
    }
    # po dwa naraz: render liczy programowo, a pakiety testów idą obok siebie
    for ((i = 0; i < ${#soft[@]}; i += 2)); do
        for frag in "${soft[@]:i:2}"; do check_render "$frag" > "$T/result-$(basename "$frag")" & done
        wait
    done
    for frag in "${soft[@]}"; do
        res="$(cat "$T/result-$(basename "$frag")")"
        if [[ "$res" == "✓ "* ]]; then ok "${res#✓ }"; else fail "${res#✗ }"; fi
    done
fi

echo ""
echo "Wynik: $PASS ✓ / $FAIL ✗ / $SKIP skip"
test_timing_ok && ((FAIL == 0 && PASS > 0))
