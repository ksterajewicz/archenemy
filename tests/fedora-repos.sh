#!/usr/bin/env bash
# =============================================
#   archenemy - tests/fedora-repos.sh
#   Czy nazwy RPM z packages/platform-map.tsv istnieją tam, skąd instalator
#   bierze je na Fedorze (E2a, 2026-12-15):
#     - fedora_source=fedora → każda nazwa jest w repo `fedora` albo `updates`
#       (`dnf repoquery --repo=fedora --repo=updates` — te same repozytoria co
#       pkg_install, decyzja właściciela 2026-11-17 „A”);
#     - fedora_source=copr:nett00n/hyprland → każda nazwa jest w repo COPR-a,
#       o ile COPR jest włączony (włącza go job CI albo użytkownik przez
#       `dnf copr enable`; ten test niczego nie włącza ani nie instaluje);
#     - min_version z mapy: wersja PIERWSZEJ nazwy wiersza (jak pkg_version)
#       ≥ minimum (sort -V), w obu źródłach.
#   Inne źródła (RPM Fusion, producenci, „-”) nie są odpytywane.
#   Poza Fedorą (Arch, NixOS, inne, brak dnf) = skip, nigdy ✓. COPR
#   niewłączony albo błąd dnf (np. brak sieci) = skip;
#   ARCHENEMY_FEDORA_REPOS_STRICT=1 (job CI Fedory) zamienia każdy skip
#   prawdziwej części w ✗ — w CI brak sprawdzenia to porażka.
#   Mapa przez install/lib/pkg.sh (_pkg_load_map): te same reguły co instalator.
#   Jedno zapytanie na źródło (wszystkie pakiety repozytorium), więc kod
#   wyjścia dnf ≠ 0 znaczy błąd dnf, a nie brak nazwy.
#   Hak testowy: ARCHENEMY_FEDORA_REPOS_DNF — komenda zamiast `dnf` (atrapa).
#   Najpierw autotest logiki na atrapie dnf w mktemp (bez sieci), potem
#   prawdziwe repozytoria. Bez roota; dnf tylko czyta (repoquery, repo list).
#   Uruchom: bash tests/fedora-repos.sh   (kod 0 = brak ✗; skip ≠ ✓)
# =============================================

# shellcheck disable=SC1111  # „” w komunikatach to tekst
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

PASS=0; FAIL=0; SKIP=0
ok()   { PASS=$((PASS + 1)); echo "  ✓ $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  ✗ $1"; }
skip() { SKIP=$((SKIP + 1)); echo "  ? skip: $1"; }
# soft <powód> — skip, a z ARCHENEMY_FEDORA_REPOS_STRICT=1 porażka.
soft() {
    if [[ "${ARCHENEMY_FEDORA_REPOS_STRICT:-}" == 1 ]]; then fail "$1 (ARCHENEMY_FEDORA_REPOS_STRICT=1)"
    else skip "$1"; fi
}

DNF="${ARCHENEMY_FEDORA_REPOS_DNF:-dnf}"

# repo_versions <tablica> <nazwy oddzielone spacją> <argumenty repo…> — do
# tablicy asocjacyjnej trafia najwyższa wersja (sort -V) każdej z podanych
# nazw. Zapytanie obejmuje WSZYSTKIE pakiety repozytoriów (kod ≠ 0 = błąd
# dnf, nie brak nazwy); x86_64 i i686 tej samej nazwy dają dwie linie.
# 1 = błąd dnf albo pusty wynik (repo bez metadanych to nie „brak pakietów”).
repo_versions() {
    local -n _rv="$1"
    local want=" $2 " out n v _rest lines=0
    shift 2
    out="$(LC_ALL=C "$DNF" -q repoquery "$@" --latest-limit=1 --qf '%{name} %{version}\n' 2>/dev/null)" || return 1
    while read -r n v _rest; do
        [[ -n "$n" && -n "$v" ]] || continue
        lines=$((lines + 1))
        [[ "$want" == *" $n "* ]] || continue
        if [[ -z "${_rv[$n]:-}" ]] || ! pkg_version_ge "${_rv[$n]}" "$v"; then _rv["$n"]="$v"; fi
    done <<< "$out"
    ((lines > 0))
}

# copr_enabled <id repo> — 0 włączony, 1 nie, 2 błąd dnf (`repo list --json`,
# DNF5 od 2024-05; id porównywane po usunięciu białych znaków z JSON-u).
copr_enabled() {
    local out
    out="$(LC_ALL=C "$DNF" -q repo list --enabled --json 2>/dev/null)" || return 2
    out="${out//[[:space:]]/}"
    [[ "$out" == *"\"id\":\"$1\""* ]]
}

# check_repos — cała prawdziwa część (mapa, platforma i dnf z otoczenia).
check_repos() {
    # shellcheck source=install/lib/pkg.sh
    source "$REPO/install/lib/pkg.sh" || { fail "nie da się wczytać install/lib/pkg.sh"; return; }
    if ! pkg_detect 2>/dev/null || [[ "$PKG_PLATFORM" != fedora ]]; then
        soft "to nie Fedora (ID=${PKG_OS_ID:-?}) — repozytoriów Fedory nie odpytuję"
        return
    fi
    if ! command -v "$DNF" >/dev/null 2>&1; then
        soft "brak dnf na Fedorze ${PKG_OS_VERSION:-?}"
        return
    fi
    if ! _pkg_load_map 2>/dev/null; then
        fail "packages/platform-map.tsv odrzucona przez install/lib/pkg.sh"
        return
    fi
    local id src first min v n copr_id fed_ok=1 copr_ok=1 fed_want="" copr_want=""
    local -a names ids
    # shellcheck disable=SC2034  # czytane przez nazwę: repo_versions i local -n tbl
    local -A FED=() COPR=()
    copr_id="copr:copr.fedorainfracloud.org:${PKG_COPR_PROJECT/\//:}"
    mapfile -t ids < <(printf '%s\n' "${!_PKG_FSRC[@]}" | sort)
    for id in "${ids[@]}"; do
        case "${_PKG_FSRC[$id]}" in
            fedora) fed_want+=" ${_PKG_FNAMES[$id]}" ;;
            "copr:$PKG_COPR_PROJECT") copr_want+=" ${_PKG_FNAMES[$id]}" ;;
        esac
    done
    echo "  (Fedora ${PKG_OS_VERSION:-?}, $("$DNF" --version 2>/dev/null | head -n 1))"
    if ! repo_versions FED "$fed_want" --repo=fedora --repo=updates; then
        soft "dnf repoquery --repo=fedora --repo=updates nie zadziałał (sieć? metadane?)"
        fed_ok=0
    fi
    copr_enabled "$copr_id"
    case $? in
        0) if ! repo_versions COPR "$copr_want" "--repo=$copr_id"; then
               soft "dnf repoquery --repo=$copr_id nie zadziałał (sieć? metadane?)"
               copr_ok=0
           fi ;;
        1) soft "COPR $PKG_COPR_PROJECT nie jest włączony (sudo dnf copr enable $PKG_COPR_PROJECT) — nazw z COPR-a nie sprawdzam"
           copr_ok=0 ;;
        *) soft "dnf repo list --enabled --json nie zadziałał — nazw z COPR-a nie sprawdzam"
           copr_ok=0 ;;
    esac
    for id in "${ids[@]}"; do
        src="${_PKG_FSRC[$id]}"
        case "$src" in
            fedora) ((fed_ok)) || continue
                    local -n tbl=FED ;;
            "copr:$PKG_COPR_PROJECT") ((copr_ok)) || continue
                    local -n tbl=COPR ;;
            *) continue ;;
        esac
        read -ra names <<< "${_PKG_FNAMES[$id]}"
        for n in "${names[@]}"; do
            if [[ -n "${tbl[$n]:-}" ]]; then ok "$src: $n ${tbl[$n]} ($id)"
            else fail "$src: $n — nie ma w repozytorium ($id)"; fi
        done
        first="${names[0]}"; min="${_PKG_MIN[$id]}"
        v="${tbl[$first]:-}"
        if [[ "$min" != - && -n "$v" ]]; then
            if pkg_version_ge "$v" "$min"; then ok "$src: $first $v ≥ min_version $min ($id)"
            else fail "$src: $first $v < min_version $min ($id)"; fi
        fi
        unset -n tbl
    done
}

if [[ "${1:-}" == --check-only ]]; then
    check_repos
    echo "Result: $PASS passed / $FAIL failed / $SKIP skipped"
    ((FAIL == 0)); exit
fi

# ── autotest logiki na atrapach (bez sieci, bez prawdziwego dnf) ────────────
REAL_HOME="$HOME"
# shellcheck source=tests/lib/environment.sh
source "$REPO/tests/lib/environment.sh"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
test_environment_init "$T" || exit 1
mkdir -p "$T/bin" "$T/dnf"
cat > "$T/bin/dnf" <<'EOF'
#!/usr/bin/env bash
# Atrapa dnf: `-q repoquery --repo=A [--repo=B] --latest-limit=1 --qf …` wypisuje
# $MOCK_DNF/<A>.txt [<B>.txt] (nieznane repo = błąd jak w DNF5);
# `-q repo list --enabled --json` wypisuje $MOCK_DNF/repos.json; `--version` jedną
# linię. MOCK_DNF_FAIL=1 = każde zapytanie kończy się błędem. Argumenty → $MOCK_DNF/log.
printf '%s\n' "$*" >> "$MOCK_DNF/log"
[[ "${1:-}" == --version ]] && { echo "dnf5 version 5.4.9.0 (atrapa)"; exit 0; }
[[ "${MOCK_DNF_FAIL:-}" == 1 ]] && { echo "Failed to download metadata" >&2; exit 1; }
[[ "${1:-}" == -q ]] && shift
case "${1:-} ${2:-}" in
    "repo list") cat "$MOCK_DNF/repos.json"; exit 0 ;;
esac
[[ "${1:-}" == repoquery ]] || exit 2
shift
for a in "$@"; do
    case "$a" in
        --repo=*) f="$MOCK_DNF/${a#--repo=}.txt"
                  [[ -f "$f" ]] || { echo "No matching repositories for ${a#--repo=}" >&2; exit 1; }
                  cat "$f" ;;
    esac
done
EOF
chmod +x "$T/bin/dnf"
COPR_TXT="$T/dnf/copr:copr.fedorainfracloud.org:nett00n:hyprland.txt"
# rofi: dwie linie (x86_64 i i686), liczy się wyższa; oldtool poniżej minimum;
# libglvnd-devel tylko w updates; ghostpkg nigdzie; steam (rpmfusion) nieodpytywany.
printf 'waybar 0.15.0\nrofi 1.7.9\nrofi 2.1.2\noldtool 2.9\nmesa-dri-drivers 25.2.0\nkernel-devel 6.17.1\n' > "$T/dnf/fedora.txt"
printf 'libglvnd-devel 1.7.0\nwaybar 0.15.1\n' > "$T/dnf/updates.txt"
printf 'hyprland 0.57.2\nhyprland-devel 0.57.2\n' > "$COPR_TXT"
printf '[{"id":"fedora","name":"Fedora","is_enabled":true},\n {"id": "copr:copr.fedorainfracloud.org:nett00n:hyprland", "name": "Copr", "is_enabled": true}]\n' > "$T/dnf/repos.json"
printf '[{"id":"fedora","name":"Fedora","is_enabled":true}]\n' > "$T/dnf/repos-nocopr.json"
U=https://example.org/x
{
    printf '# atrapa mapy\n'
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        waybar waybar pacman waybar fedora waybar cmd:waybar - "fedora=ok;nixos=ok" "$U" \
        rofi rofi pacman rofi fedora rofi cmd:rofi 2.0 "fedora=ok;nixos=ok" "$U" \
        oldtool oldtool pacman oldtool fedora oldtool - 3.0 "fedora=ok;nixos=ok" "$U" \
        mesa mesa pacman "mesa-dri-drivers libglvnd-devel" fedora libGL - - "fedora=ok;nixos=ok" "$U" \
        linux-headers linux-headers pacman kernel-devel fedora boot.kernelPackages - - "fedora=system-managed;nixos=system-managed" "$U" \
        ghost ghost pacman ghostpkg fedora ghost - - "fedora=ok;nixos=ok" "$U" \
        hyprland hyprland pacman hyprland copr:nett00n/hyprland programs.hyprland.enable cmd:hyprctl 0.56 "fedora=ok;nixos=system-managed" "$U" \
        swayosd swayosd pacman swayosd copr:nett00n/hyprland swayosd - - "fedora=ok;nixos=ok" "$U" \
        steam steam pacman steam rpmfusion-nonfree steam - - "fedora=manual;nixos=ok" "$U"
} > "$T/map.tsv"
printf 'NAME="Fedora Linux"\nID=fedora\nVERSION_ID=45\n' > "$T/os-fedora"
printf 'NAME="Arch Linux"\nID=arch\n' > "$T/os-arch"

# run_mock <env…> — część prawdziwa na atrapach; wyjście do $T/out, kod do $T/rc.
run_mock() {
    : > "$T/dnf/log"
    env -u ARCHENEMY_FEDORA_REPOS_STRICT ARCHENEMY_TEST=1 ARCHENEMY_OS_RELEASE="$T/os-fedora" \
        ARCHENEMY_PKG_MAP="$T/map.tsv" ARCHENEMY_FEDORA_REPOS_DNF="$T/bin/dnf" MOCK_DNF="$T/dnf" \
        "$@" bash "${BASH_SOURCE[0]}" --check-only > "$T/out" 2>&1
    echo "$?" > "$T/rc"
}
has()  { if grep -qF -- "$2" "$T/out"; then ok "autotest: $1"; else fail "autotest: $1 — brak „$2”"; sed 's/^/      /' "$T/out"; fi; }
hasnt() { if grep -qF -- "$2" "$T/out"; then fail "autotest: $1 — jest „$2”"; else ok "autotest: $1"; fi; }

echo "== autotest logiki (atrapa dnf, atrapa mapy)"
run_mock
has "nazwa z repo fedora → ✓" "✓ fedora: waybar"
has "nazwa tylko z updates → ✓" "✓ fedora: libglvnd-devel 1.7.0 (mesa)"
has "wyższa wersja z dwóch linii (x86_64/i686) → ✓ min_version" "✓ fedora: rofi 2.1.2 ≥ min_version 2.0"
has "wersja poniżej min_version → ✗" "✗ fedora: oldtool 2.9 < min_version 3.0"
has "brak nazwy w fedora/updates → ✗" "✗ fedora: ghostpkg — nie ma w repozytorium"
has "pakiet system-managed ze źródłem fedora też sprawdzany" "✓ fedora: kernel-devel"
has "COPR włączony: hyprland ≥ 0.56 → ✓" "✓ copr:nett00n/hyprland: hyprland 0.57.2 ≥ min_version 0.56"
has "COPR: brak nazwy → ✗" "✗ copr:nett00n/hyprland: swayosd — nie ma w repozytorium"
hasnt "rpmfusion nie jest odpytywany" "steam"
if grep -qx -- "-q repoquery --repo=fedora --repo=updates --latest-limit=1 --qf %{name} %{version}\\\\n" "$T/dnf/log"; then
    ok "autotest: zapytanie fedora = --repo=fedora --repo=updates (jak pkg_install)"
else fail "autotest: inne zapytanie o repo fedora: $(grep -m1 repoquery "$T/dnf/log")"; fi
if grep -q -- "^-q repoquery --repo=copr:copr.fedorainfracloud.org:nett00n:hyprland " "$T/dnf/log"; then
    ok "autotest: COPR odpytany po id repo z DNF5 (copr:<hub>:<owner>:<project>)"
else fail "autotest: COPR nie odpytany po id repo DNF5"; fi
if [[ "$(cat "$T/rc")" != 0 ]]; then ok "autotest: ✗ w części prawdziwej → kod ≠ 0"; else fail "autotest: ✗, a kod 0"; fi

printf 'hyprland 0.55.4\n' > "$COPR_TXT"
run_mock
has "COPR: hyprland 0.55.4 < 0.56 → ✗" "✗ copr:nett00n/hyprland: hyprland 0.55.4 < min_version 0.56"
printf 'hyprland 0.57.2\n' > "$COPR_TXT"

cp "$T/dnf/repos.json" "$T/repos.bak"; cp "$T/dnf/repos-nocopr.json" "$T/dnf/repos.json"
run_mock
has "COPR niewłączony → skip" "? skip: COPR nett00n/hyprland nie jest włączony"
hasnt "COPR niewłączony → żadnego ✓ z COPR-a" "✓ copr:"
run_mock ARCHENEMY_FEDORA_REPOS_STRICT=1
has "COPR niewłączony + STRICT → ✗" "✗ COPR nett00n/hyprland nie jest włączony"
cp "$T/repos.bak" "$T/dnf/repos.json"

run_mock MOCK_DNF_FAIL=1
has "błąd dnf → skip, nie ✗ za nazwy" "? skip: dnf repoquery --repo=fedora --repo=updates nie zadziałał"
hasnt "błąd dnf → żadnego ✓" "  ✓ "
run_mock MOCK_DNF_FAIL=1 ARCHENEMY_FEDORA_REPOS_STRICT=1
has "błąd dnf + STRICT → ✗" "✗ dnf repoquery --repo=fedora --repo=updates nie zadziałał"

mv "$T/dnf/updates.txt" "$T/updates.bak"
run_mock
has "brak repo updates (DNF5: błąd) → skip, nie fałszywe ✗" "? skip: dnf repoquery --repo=fedora --repo=updates"
mv "$T/updates.bak" "$T/dnf/updates.txt"

run_mock ARCHENEMY_OS_RELEASE="$T/os-arch"
has "Arch → skip" "? skip: to nie Fedora (ID=arch)"
if [[ ! -s "$T/dnf/log" ]]; then ok "autotest: poza Fedorą dnf nie jest wołany"; else fail "autotest: poza Fedorą wołany dnf"; fi
if [[ "$(cat "$T/rc")" == 0 ]]; then ok "autotest: poza Fedorą kod 0 (skip ≠ ✗)"; else fail "autotest: poza Fedorą kod ≠ 0"; fi
run_mock ARCHENEMY_OS_RELEASE="$T/os-arch" ARCHENEMY_FEDORA_REPOS_STRICT=1
has "Arch + STRICT → ✗ (job CI na złym obrazie)" "✗ to nie Fedora (ID=arch)"
run_mock ARCHENEMY_FEDORA_REPOS_DNF="$T/nie-ma-dnf"
has "Fedora bez dnf → skip" "? skip: brak dnf na Fedorze 45"

echo "== prawdziwe repozytoria (packages/platform-map.tsv)"
env -u ARCHENEMY_TEST -u ARCHENEMY_OS_RELEASE -u ARCHENEMY_PKG_MAP -u ARCHENEMY_FEDORA_REPOS_DNF \
    HOME="$REAL_HOME" bash "${BASH_SOURCE[0]}" --check-only > "$T/real" 2>&1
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
