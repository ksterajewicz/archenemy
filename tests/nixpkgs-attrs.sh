#!/usr/bin/env bash
# =============================================
#   archenemy - tests/nixpkgs-attrs.sh
#   Czy atrybuty z nix/packages.nix (wiersze nixos=ok mapy
#   packages/platform-map.tsv + dodatki generatora) istnieją w PRAWDZIWYM
#   nixpkgs (E2b, 2026-12-15; job CI NixOS na obrazie nixos/nix):
#     - nix-instantiate --parse nix/packages.nix;
#     - tests/lib/nixpkgs-attrs.nix: każdy atrybut istnieje, jest derywacją
#       i daje drvPath (unfree dozwolone; nic się nie buduje); alias nixpkgs
#       = ✓ z uwagą; potem import nix/packages.nix: grupy core/fonts/build/
#       optional i drvPath każdego elementu;
#     - wersja pkgs.hyprland (programs.hyprland) i pkgs.hyprpaper
#       ≥ min_version z mapy.
#   Drzewo nixpkgs wskazuje ARCHENEMY_NIXPKGS (katalog z default.nix; job CI
#   pobiera je gitem: przypiętą rewizję z nix/generate-packages.sh albo
#   nixos-unstable). Bez nix-instantiate albo bez ARCHENEMY_NIXPKGS = skip,
#   nigdy ✓; ARCHENEMY_NIXPKGS_STRICT=1 (job CI NixOS) zamienia taki skip w ✗.
#   Hak testowy: ARCHENEMY_NIX_INSTANTIATE — komenda zamiast nix-instantiate.
#   Najpierw autotest logiki na atrapie nix-instantiate w mktemp (bez nix,
#   bez sieci), potem część prawdziwa. Bez roota; nix tylko ewaluuje.
#   Uruchom: bash tests/nixpkgs-attrs.sh   (kod 0 = brak ✗; skip ≠ ✓)
# =============================================

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

PASS=0; FAIL=0; SKIP=0
ok()   { PASS=$((PASS + 1)); echo "  ✓ $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  ✗ $1"; }
skip() { SKIP=$((SKIP + 1)); echo "  ? skip: $1"; }
# soft <powód> — skip, a z ARCHENEMY_NIXPKGS_STRICT=1 porażka.
soft() {
    if [[ "${ARCHENEMY_NIXPKGS_STRICT:-}" == 1 ]]; then fail "$1 (ARCHENEMY_NIXPKGS_STRICT=1)"
    else skip "$1"; fi
}

NIX_INST="${ARCHENEMY_NIX_INSTANTIATE:-nix-instantiate}"
NIXF="$REPO/nix/packages.nix"
EXPR="$REPO/tests/lib/nixpkgs-attrs.nix"
VERSION_IDS=(hyprland hyprpaper)   # id mapy = atrybut nixpkgs z wersją do porównania

# nix_attrs — atrybuty pkgs.* z nix/packages.nix, kolejność pliku, bez
# powtórzeń i bez komentarzy (kształt generatora sprawdza nix-packages.sh).
nix_attrs() {
    grep -v '^[[:space:]]*#' "$NIXF" | grep -oE "pkgs\.[A-Za-z_][A-Za-z0-9_'.-]*" \
        | sed -e 's/^pkgs\.//' -e 's/\.$//' | awk '!seen[$0]++'
}

# check_nixpkgs — cała prawdziwa część (nix-instantiate i drzewo z otoczenia).
check_nixpkgs() {
    local np="${ARCHENEMY_NIXPKGS:-}" out state attr detail id min l n_attr=0 n_groups=0 rc
    local -a attrs lines
    local -A ver=()
    if ! command -v "$NIX_INST" >/dev/null 2>&1; then
        soft "brak nix-instantiate — atrybutów nixpkgs nie sprawdzam"
        return
    fi
    if [[ -z "$np" || ! -f "$np/default.nix" ]]; then
        soft "ARCHENEMY_NIXPKGS nie wskazuje drzewa nixpkgs (katalog z default.nix): '${np}'"
        return
    fi
    if ! command -v python3 >/dev/null 2>&1; then
        soft "brak python3 (odczyt wyniku JSON) — atrybutów nixpkgs nie sprawdzam"
        return
    fi
    np="$(cd "$np" && pwd)" || { fail "nie da się wejść do $np"; return; }
    echo "  (nixpkgs $(git -C "$np" log -1 --format='%H %cs' 2>/dev/null || echo "$np"), $("$NIX_INST" --version 2>/dev/null | head -n 1))"
    if "$NIX_INST" --parse "$NIXF" >/dev/null 2>"$T/parse.err"; then ok "nix-instantiate --parse nix/packages.nix"
    else fail "nix-instantiate --parse nix/packages.nix: $(head -n 3 "$T/parse.err" | tr '\n' ' ')"; fi
    mapfile -t attrs < <(nix_attrs)
    ((${#attrs[@]})) || { fail "nix/packages.nix bez atrybutów pkgs.*"; return; }
    out="$("$NIX_INST" --eval --strict --json "$EXPR" \
        --argstr nixpkgs "$np" --argstr packagesNix "$NIXF" \
        --argstr attrs "${attrs[*]}" --argstr versions "${VERSION_IDS[*]}" 2>"$T/eval.err")"
    rc=$?
    if ((rc != 0)); then
        fail "nix-instantiate --eval tests/lib/nixpkgs-attrs.nix: kod $rc"
        tail -n 20 "$T/eval.err" | sed 's/^/      /'
        return
    fi
    mapfile -t lines < <(python3 -c 'import json, sys
for x in json.load(sys.stdin): print(x)' <<< "$out")
    ((${#lines[@]})) || { fail "pusty albo nieczytelny wynik ewaluacji (JSON)"; return; }
    for l in "${lines[@]}"; do
        IFS=$'\t' read -r state attr detail <<< "$l"
        case "$state" in
            ok)             n_attr=$((n_attr + 1)); ok "pkgs.$attr → $detail" ;;
            ok-alias)       n_attr=$((n_attr + 1)); ok "pkgs.$attr → $detail (alias w tym nixpkgs — działa, ale może zniknąć)" ;;
            missing)        n_attr=$((n_attr + 1)); fail "pkgs.$attr — nie ma takiego atrybutu" ;;
            throws)         n_attr=$((n_attr + 1)); fail "pkgs.$attr — ewaluacja rzuca błąd (usunięty alias?)" ;;
            not-derivation) n_attr=$((n_attr + 1)); fail "pkgs.$attr — to nie derywacja" ;;
            no-drvpath)     n_attr=$((n_attr + 1)); fail "pkgs.$attr — brak drvPath (broken/insecure/platforma?)" ;;
            groups)         if [[ "$detail" == "build core fonts optional" ]]; then ok "import nix/packages.nix: grupy $detail"
                            else fail "import nix/packages.nix: grupy '$detail' zamiast 'build core fonts optional'"; fi ;;
            group)          n_groups=$((n_groups + 1))
                            if [[ "$detail" =~ ^[1-9][0-9]*$ ]]; then ok "grupa $attr: drvPath $detail elementów"
                            else fail "grupa $attr: '$detail' zamiast liczby elementów"; fi ;;
            version)        ver["$attr"]="$detail" ;;
            *)              fail "nieznany wiersz wyniku: $l" ;;
        esac
    done
    if ((n_attr == ${#attrs[@]})); then ok "wynik dla każdego z ${#attrs[@]} atrybutów"
    else fail "wyników dla atrybutów: $n_attr, atrybutów w nix/packages.nix: ${#attrs[@]}"; fi
    # Grupy liczy wyrażenie tylko po pełnym sukcesie atrybutów.
    if ((FAIL == 0 && n_groups != 4)); then fail "import nix/packages.nix: $n_groups grup zamiast 4"; fi
    # shellcheck source=install/lib/pkg.sh
    source "$REPO/install/lib/pkg.sh" || { fail "nie da się wczytać install/lib/pkg.sh"; return; }
    _pkg_load_map 2>/dev/null || { fail "packages/platform-map.tsv odrzucona przez install/lib/pkg.sh"; return; }
    for id in "${VERSION_IDS[@]}"; do
        min="${_PKG_MIN[$id]:--}"
        if [[ -z "${ver[$id]:-}" || "${ver[$id]}" == - ]]; then fail "pkgs.$id: wersja nieznana"
        elif [[ "$min" == - ]]; then ok "pkgs.$id ${ver[$id]} (mapa bez min_version)"
        elif pkg_version_ge "${ver[$id]}" "$min"; then ok "pkgs.$id ${ver[$id]} ≥ min_version $min"
        else fail "pkgs.$id ${ver[$id]} < min_version $min"; fi
    done
}

if [[ "${1:-}" == --check-only ]]; then
    T="$(mktemp -d)" && [[ -n "$T" && -d "$T" && "$T" != / ]] || exit 1
    trap 'rm -rf "${T:?}"' EXIT
    check_nixpkgs
    echo "Result: $PASS passed / $FAIL failed / $SKIP skipped"
    ((FAIL == 0)); exit
fi

# ── autotest logiki na atrapie nix-instantiate (bez nix, bez sieci) ─────────
REAL_HOME="$HOME"
# shellcheck source=tests/lib/environment.sh
source "$REPO/tests/lib/environment.sh"
T="$(mktemp -d)" && [[ -n "$T" && -d "$T" && "$T" != / ]] || exit 1
trap 'rm -rf "${T:?}"' EXIT
test_environment_init "$T" || exit 1
mkdir -p "$T/bin" "$T/np" "$T/mock"
: > "$T/np/default.nix"
cat > "$T/bin/nix-instantiate" <<'EOF'
#!/usr/bin/env bash
# Atrapa nix-instantiate: `--version` jedna linia, `--parse` kod 0 (MOCK_NIX_PARSE_FAIL=1 → 1),
# `--eval …` wypisuje listę JSON: ok dla każdego atrybutu z --argstr attrs poza
# MOCK_NIX_MISSING (missing), grupy (gdy wszystko ok) i wersje z MOCK_NIX_VER_<id>.
# MOCK_NIX_DROP=1 gubi wynik ostatniego atrybutu. Argumenty → $MOCK_NIX/log.
printf '%s\n' "$*" >> "$MOCK_NIX/log"
[[ "${1:-}" == --version ]] && { echo "nix-instantiate (Nix) 2.36.1 (atrapa)"; exit 0; }
[[ "${1:-}" == --parse ]] && { [[ "${MOCK_NIX_PARSE_FAIL:-}" == 1 ]] && exit 1; exit 0; }
[[ "${MOCK_NIX_EVAL_FAIL:-}" == 1 ]] && { echo "error: atrapa" >&2; exit 1; }
attrs=""; versions=""
while (($#)); do
    if [[ "$1" == --argstr ]]; then
        case "$2" in attrs) attrs="$3" ;; versions) versions="$3" ;; esac
        shift 3
    else shift; fi
done
read -ra A <<< "$attrs"
[[ "${MOCK_NIX_DROP:-}" == 1 ]] && unset 'A[-1]'
out=(); bad=0
for a in "${A[@]}"; do
    if [[ " ${MOCK_NIX_MISSING:-} " == *" $a "* ]]; then out+=("missing\\t$a\\t-"); bad=1
    else out+=("ok\\t$a\\t$a-1.0"); fi
done
if ((bad == 0)); then
    out+=("groups\\t-\\t${MOCK_NIX_GROUPS:-build core fonts optional}")
    for g in core fonts build optional; do out+=("group\\t$g\\t3"); done
fi
for v in $versions; do n="MOCK_NIX_VER_$v"; out+=("version\\t$v\\t${!n:--}"); done
printf '['; sep=""
for o in "${out[@]}"; do printf '%s"%s"' "$sep" "$o"; sep=","; done
printf ']\n'
EOF
chmod +x "$T/bin/nix-instantiate"

# run_mock [ZMIENNA=wartość…] — część prawdziwa (--check-only) na atrapie.
run_mock() {
    : > "$T/mock/log"
    env -u ARCHENEMY_NIXPKGS_STRICT ARCHENEMY_NIX_INSTANTIATE="$T/bin/nix-instantiate" \
        ARCHENEMY_NIXPKGS="$T/np" MOCK_NIX="$T/mock" MOCK_NIX_VER_hyprland=0.57.2 MOCK_NIX_VER_hyprpaper=0.8.5 \
        "$@" bash "${BASH_SOURCE[0]}" --check-only > "$T/out" 2>&1
    echo "$?" > "$T/rc"
}
has()  { if grep -qF -- "$2" "$T/out"; then ok "autotest: $1"; else fail "autotest: $1 (brak: $2)"; sed 's/^/      /' "$T/out"; fi; }
code() { if [[ "$(cat "$T/rc")" == "$2" ]]; then ok "autotest: $1"; else fail "autotest: $1 (kod $(cat "$T/rc"), oczekiwano $2)"; fi; }

echo "== autotest: atrapa nix-instantiate"
mapfile -t ALL < <(nix_attrs)
run_mock
code "wszystko ok → kod 0" 0
has "wiersz ✓ dla atrybutu z kropką" "✓ pkgs.nerd-fonts.iosevka → nerd-fonts.iosevka-1.0"
has "wynik dla każdego atrybutu" "✓ wynik dla każdego z ${#ALL[@]} atrybutów"
has "grupy z importu" "✓ import nix/packages.nix: grupy build core fonts optional"
has "hyprland ≥ min_version z mapy" "✓ pkgs.hyprland 0.57.2 ≥ min_version 0.56"
has "hyprpaper ≥ min_version z mapy" "✓ pkgs.hyprpaper 0.8.5 ≥ min_version 0.8.2"
args="$(grep -F -- '--eval' "$T/mock/log")"
if [[ "$args" == *"--argstr attrs ${ALL[*]} "* && "$args" == *"--argstr nixpkgs $T/np "* \
      && "$args" == *"--argstr packagesNix $REPO/nix/packages.nix "* && "$args" == *"--strict --json"* ]]; then
    ok "autotest: atrapa dostała wszystkie ${#ALL[@]} atrybuty, drzewo nixpkgs i nix/packages.nix"
else fail "autotest: argumenty ewaluacji: $args"; fi
if ((${#ALL[@]} >= 60)) && [[ " ${ALL[*]} " == *" brave "* && " ${ALL[*]} " == *" vscodium "* && " ${ALL[*]} " != *" programs."* ]]; then
    ok "autotest: lista atrybutów z nix/packages.nix (${#ALL[@]}, z optional, bez opcji)"
else fail "autotest: lista atrybutów: ${ALL[*]}"; fi
run_mock MOCK_NIX_MISSING="brave nerd-fonts.iosevka"
code "brak atrybutu → kod ≠ 0" 1
has "brak atrybutu → ✗" "✗ pkgs.brave — nie ma takiego atrybutu"
has "brak atrybutu z kropką → ✗" "✗ pkgs.nerd-fonts.iosevka — nie ma takiego atrybutu"
run_mock MOCK_NIX_VER_hyprland=0.55.4
has "hyprland 0.55.4 (nixos-26.05) < 0.56 → ✗" "✗ pkgs.hyprland 0.55.4 < min_version 0.56"
run_mock MOCK_NIX_VER_hyprpaper=-
has "wersja nieznana → ✗" "✗ pkgs.hyprpaper: wersja nieznana"
run_mock MOCK_NIX_DROP=1
has "zgubiony wynik atrybutu → ✗" "✗ wyników dla atrybutów: $((${#ALL[@]} - 1))"
run_mock MOCK_NIX_GROUPS="core fonts"
has "inne grupy w imporcie → ✗" "✗ import nix/packages.nix: grupy 'core fonts'"
run_mock MOCK_NIX_PARSE_FAIL=1
has "błąd --parse → ✗" "✗ nix-instantiate --parse nix/packages.nix"
run_mock MOCK_NIX_EVAL_FAIL=1
has "błąd ewaluacji → ✗ z kodem" "✗ nix-instantiate --eval tests/lib/nixpkgs-attrs.nix: kod 1"
code "błąd ewaluacji → kod ≠ 0" 1
run_mock ARCHENEMY_NIX_INSTANTIATE="$T/nie-ma-nix"
has "bez nix-instantiate → skip" "? skip: brak nix-instantiate"
code "bez nix-instantiate → kod 0 (skip ≠ ✗)" 0
run_mock ARCHENEMY_NIX_INSTANTIATE="$T/nie-ma-nix" ARCHENEMY_NIXPKGS_STRICT=1
has "bez nix-instantiate + STRICT → ✗" "✗ brak nix-instantiate — atrybutów nixpkgs nie sprawdzam (ARCHENEMY_NIXPKGS_STRICT=1)"
run_mock ARCHENEMY_NIXPKGS="$T/nie-ma-drzewa"
has "bez drzewa nixpkgs → skip" "? skip: ARCHENEMY_NIXPKGS nie wskazuje drzewa nixpkgs"
if ! grep -qF -- '--eval' "$T/mock/log"; then ok "autotest: bez drzewa nixpkgs ewaluacja nie startuje"
else fail "autotest: bez drzewa nixpkgs wołana ewaluacja"; fi

echo "== prawdziwy nixpkgs (ARCHENEMY_NIXPKGS=${ARCHENEMY_NIXPKGS:-})"
env -u ARCHENEMY_NIX_INSTANTIATE HOME="$REAL_HOME" bash "${BASH_SOURCE[0]}" --check-only > "$T/real" 2>&1
real_rc=$?
grep -v '^Result:' "$T/real"
if [[ "$(tail -n 1 "$T/real")" =~ ^Result:\ ([0-9]+)\ passed\ /\ ([0-9]+)\ failed\ /\ ([0-9]+)\ skipped$ ]]; then
    PASS=$((PASS + BASH_REMATCH[1])); FAIL=$((FAIL + BASH_REMATCH[2])); SKIP=$((SKIP + BASH_REMATCH[3]))
    ((real_rc == 0 || BASH_REMATCH[2] > 0)) || fail "część prawdziwa: kod $real_rc bez ✗"
else
    fail "część prawdziwa nie podała wyniku (kod $real_rc)"
fi

echo ""
echo "Result: $PASS passed / $FAIL failed / $SKIP skipped"
((FAIL == 0))
