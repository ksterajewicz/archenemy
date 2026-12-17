#!/usr/bin/env bash
# =============================================
#   archenemy - tests/ci-workflow-paths.sh
#   Ścieżki w krokach .github/workflows/tests.yml istnieją względem katalogu,
#   w którym krok stoi (F1, 2026-12-17). Joby klonują repo do ./src
#   (`git init -q src`), więc od workspace repo zaczyna się od src/, a po
#   `cd src` albo przy `working-directory: src` — od korzenia klonu.
#   Krok budowania Fedory wołał `make -C src/flux-wall` (= ./src/flux-wall,
#   którego nie ma) i padał w CI kodem 2 bez kompilacji.
#     1. prawdziwy workflow: zero ✗ w tests/lib/ci_workflow_paths.py
#        (wszystkie joby: Arch, Fedora, NixOS; pętle `for t in …` rozwinięte);
#     2. testy negatywne na kopiach workflowu: stara ścieżka kroku budowania,
#        podwójny przedrostek po `cd src`, literówka w pętli pakietów NixOS,
#        nieblokujący krok budowania, nieblokujący job, brak kroku klonu;
#     3. blok `run:` kroku budowania wykonany naprawdę na atrapie make:
#        błąd kompilacji → kod 1 i jednoliniowa adnotacja ::error:: z liniami
#        błędu (%, CR, LF zakodowane), make 0 bez binarki → ::error::,
#        udany build → kod 0 bez adnotacji.
#   Bez sieci, bez roota, bez kompilatora.
#   Uruchom: bash tests/ci-workflow-paths.sh   (kod 0 = wszystko przeszło)
# =============================================

# shellcheck disable=SC1111  # „” w komunikatach to tekst
# shellcheck disable=SC2016  # atrapa make i warunki bash -c celowo w '…' (rozwija je dziecko)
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
check() { local opis="$1"; shift; if "$@"; then ok "$opis"; else fail "$opis"; fi; }

WF="$REPO/.github/workflows/tests.yml"
CHK="$REPO/tests/lib/ci_workflow_paths.py"
BUILD_STEP="Build flux-wall on Fedora headers"

if ! command -v python3 >/dev/null 2>&1; then
    fail "brak python3 — nie da się sprawdzić workflowu"
    echo "Wynik: $PASS ✓ / $FAIL ✗"
    exit 1
fi

# ── 1. prawdziwy workflow ──
echo "== ścieżki w krokach $WF"
out="$(python3 "$CHK" "$WF" "$REPO")"; rc=$?
oks="$(grep -c '^OK ' <<< "$out")"
bads="$(grep '^BAD ' <<< "$out")"
if ((rc == 0)) && [[ -z $bads ]] && ((oks > 0)); then
    ok "workflow: $oks sprawdzeń, zero złych ścieżek i nieblokujących kroków budowania"
else
    fail "workflow (kod $rc):"$'\n'"${bads:-$out}"
fi
# Kompletność: sprawdzenie objęło każdy job z klonem i krok budowania Fedory.
for job in shell-tests fedora-tests nixos-tests; do
    check "workflow: sprawdzono ścieżki joba $job" grep -q "^OK $job / " <<< "$out"
done
check "workflow: sprawdzono ścieżkę kroku „$BUILD_STEP”" \
    grep -qF "OK fedora-tests / $BUILD_STEP: src/src/flux-wall → src/flux-wall" <<< "$out"

# ── 2. testy negatywne na kopiach ──
# neg <opis> <oczekiwany fragment linii BAD> <sed na kopii>
neg() {
    local opis="$1" want="$2" expr="$3" copy="$T/neg.yml" res rc
    sed -e "$expr" "$WF" > "$copy"
    if cmp -s "$WF" "$copy"; then fail "negatywny „$opis”: sed niczego nie zmienił (zmiana workflowu?)"; return; fi
    res="$(python3 "$CHK" "$copy" "$REPO")"; rc=$?
    if ((rc != 0)) && grep -qF "BAD " <<< "$res" && grep -qF -- "$want" <<< "$res"; then
        ok "negatywny „$opis” → ✗"
    else
        fail "negatywny „$opis”: oczekiwano BAD z „$want”, kod $rc:"$'\n'"$(grep '^BAD ' <<< "$res")"
    fi
}
echo "== testy negatywne"
neg "make -C src/flux-wall (błąd z CI 50043839039)" "brak flux-wall w repo" \
    's#^\( *\)FW=src/src/flux-wall#\1FW=src/flux-wall#'
neg "src/ przed ścieżką po cd src" "brak src/install/lib/pkg.sh w repo" \
    's#source install/lib/pkg.sh#source src/install/lib/pkg.sh#'
neg "literówka w pętli pakietów NixOS" "brak tests/nix-pathz.sh w repo" \
    's#for t in nix-packages nix-paths #for t in nix-packages nix-pathz #'
neg "krok budowania z continue-on-error" "krok bez continue-on-error" \
    "/- name: $BUILD_STEP/a\\        continue-on-error: true"
neg "job Fedory nieblokujący dla każdego wydania" "continue-on-error joba tylko dla rawhide" \
    "s#continue-on-error: \${{ matrix.release == 'rawhide' }}#continue-on-error: true#"
neg "brak kroku klonu" "brak kroku klonu" \
    's#git init -q src#git init src#'

# ── 3. blok run: kroku budowania na atrapie make ──
echo "== blok run: „$BUILD_STEP” na atrapie make"
check "blok run: shell: bash (adnotacja używa składni basha)" \
    grep -qx '        shell: bash' <(sed -n "/- name: $BUILD_STEP/,/run: |/p" "$WF")
python3 "$CHK" --run fedora-tests "$BUILD_STEP" "$WF" > "$T/build-step.sh"
check "blok run: wyciągnięty z workflowu" grep -q 'make -C' "$T/build-step.sh"
mkdir -p "$T/bin"
printf '%s\n' '#!/usr/bin/env bash' \
    'echo "$*" >> "$MOCK_LOG"' \
    '[[ $1 == -C ]] || exit 99' \
    'case "$MOCK_MAKE" in' \
    '  fail) echo "make: Entering directory '"'"'$2'"'"'"' \
    '        echo "main.c:70:10: fatal error: GLES3/gl3.h: No such file or directory"' \
    '        printf "%s\r\n" "engine.c:5: error: 100% busy"' \
    '        echo "make: *** [Makefile:47: build/flux-wall] Error 1"; exit 2 ;;' \
    '  nobin) exit 0 ;;' \
    '  ok) mkdir -p "$2/build" && printf "#!/bin/sh\n" > "$2/build/flux-wall" && chmod +x "$2/build/flux-wall" ;;' \
    'esac' > "$T/bin/make"
chmod +x "$T/bin/make"

# step <tryb> — wykonuje blok w świeżym workspace (z ./src/src/flux-wall jak w CI)
# tak jak GitHub dla `shell: bash`: `bash --noprofile --norc -eo pipefail {0}`
# (z -e nieudany make kończyłby krok przed adnotacją, jeśli blok nie zdejmie -e).
step() {
    rm -rf "$T/ws"; mkdir -p "$T/ws/src/src/flux-wall"; : > "$T/make.log"
    (cd "$T/ws" && MOCK_MAKE="$1" MOCK_LOG="$T/make.log" PATH="$T/bin:$PATH" bash --noprofile --norc -eo pipefail "$T/build-step.sh") > "$T/step.out" 2>&1
}
annotation() { grep '^::error' "$T/step.out"; }

step fail; rc=$?
ann="$(annotation)"
check "błąd kompilacji: kod 1" test "$rc" -eq 1
check "błąd kompilacji: make -C src/src/flux-wall (katalog klonu)" grep -qx -- '-C src/src/flux-wall' "$T/make.log"
check "błąd kompilacji: pełny log make w wyjściu kroku" grep -qF 'fatal error: GLES3/gl3.h' "$T/step.out"
check "błąd kompilacji: dokładnie jedna linia ::error:: z kodem make" \
    test "$(grep -c '^::error title=flux-wall build failed (exit 2)::' "$T/step.out")" -eq 1
check "błąd kompilacji: adnotacja niesie linię błędu gcc i make" \
    bash -c '[[ $1 == *"fatal error: GLES3/gl3.h: No such file or directory%0A"* && $1 == *"Error 1"* ]]' _ "$ann"
check "błąd kompilacji: %, CR i LF zakodowane (%25, %0D, %0A)" \
    bash -c '[[ $1 == *"100%25 busy%0D%0A"* && $1 != *$'"'"'\r'"'"'* ]]' _ "$ann"

step nobin; rc=$?
check "make 0 bez binarki: kod 1" test "$rc" -eq 1
check "make 0 bez binarki: ::error:: mówi, czego brak" \
    bash -c '[[ $1 == *"(exit 1)::"*"build/flux-wall is not an executable"* ]]' _ "$(annotation)"

step ok; rc=$?
check "udany build: kod 0" test "$rc" -eq 0
check "udany build: bez adnotacji ::error::" bash -c '! grep -q "^::error" "$1"' _ "$T/step.out"

echo ""
echo "Wynik: $PASS ✓ / $FAIL ✗"
((FAIL == 0))
