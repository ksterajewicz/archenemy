#!/usr/bin/env bash
# =============================================
#   archenemy - tests/install-otd.sh
#   Usługa OpenTabletDriver w install.sh [10] (XP1, 2026-12-06) na STANOWEJ
#   atrapie systemctl. Wycinek kroku od znacznika „>>> 10-otd” do „<<< 10-otd”
#   biegnie z PRAWDZIWYM blokiem platformy instalatora (pkg_route,
#   manual_step, svc_check, svc_dead) na jawnym os-release, jak
#   tests/install-services.sh. Pilnuje:
#     - bez zainstalowanego OTD krok nic nie robi: ani pytania, ani
#       wywołania systemctl, ani wpisu w podsumowaniu;
#     - z OTD na Archu: pytanie [y/N]; „y” = `systemctl --user enable --now
#       opentabletdriver.service` i ✓ dopiero po odczycie enabled + active;
#       Enter/„n” = bez enable, wpis „your choice”; awaria enable i kod 0 bez
#       efektu = ✗ bez DONE; usługa już włączona = ✓ bez pytania; włączona,
#       ale martwa = ostrzeżenie bez pytania i bez zmian;
#     - sterownik jądra (hid_uclogic, wacom) w atrapie /sys/module po
#       włączeniu = ostrzeżenie „reboot” w podsumowaniu, bez rmmod i sudo;
#     - Fedora i NixOS: zero mutacji, porada w podsumowaniu (NixOS:
#       hardware.opentabletdriver.enable, ani jednego `systemctl … enable`);
#     - haki ARCHENEMY_OTD_INSTALLED i ARCHENEMY_SYSMODULE_DIR działają tylko
#       przy ARCHENEMY_TEST=1, a w trybie testowym prawdziwy otd-daemon w PATH
#       (laptop z OTD) nie zmienia scenariuszy innych testów;
#     - wycinek leży w sekcji „10. UFW + SYSTEMD” (wchodzi też do wycinka
#       step10 w tests/install-services.sh).
#   Bez roota, bez sieci, zapisy wyłącznie pod $T.
#   Uruchom: bash tests/install-otd.sh   (kod 0 = wszystko przeszło)
# =============================================

# shellcheck disable=SC2016,SC2034,SC2015,SC1111  # check() robi eval (zmienne żyją w eval); mktemp && … || wyjście jak w install-services.sh; „” w etykietach to tekst
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INST="$REPO/install/install.sh"
# shellcheck source=tests/lib/environment.sh
source "$REPO/tests/lib/environment.sh"
T="$(mktemp -d)" && [[ -n "$T" && -d "$T" && "$T" != / ]] || { echo "mktemp -d nie zadziałał — przerywam bez zapisu"; exit 1; }
trap 'rm -rf "${T:?}"' EXIT
test_environment_init "$T" || exit 1

PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); echo "  ✓ $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  ✗ $1"; }
check() { if eval "$2"; then ok "$1"; else fail "$1"; fi; }

# cut_step <plik> <wzorzec początku> <wzorzec końca> <cel> — [początek, koniec)
cut_step() {
    local s e
    s=$(grep -n -m1 -- "$2" "$1" | cut -d: -f1)
    e=$(grep -n -m1 -- "$3" "$1" | cut -d: -f1)
    [[ -n "$s" && -n "$e" && "$e" -gt "$s" ]] || return 1
    sed -n "${s},$((e-1))p" "$1" > "$4"
}

echo "== wycinki"
mkdir -p "$T/cur"
check "wycinek platformy znaleziony"   'cut_step "$INST" "^# ─── PLATFORMA" "^# ─── 1\. WELCOME" "$T/cur/platform.sh"'
check "wycinek 10-otd znaleziony"      'cut_step "$INST" "^# >>> 10-otd" "^# <<< 10-otd" "$T/cur/otd.sh"'
check "wycinki: składnia poprawna"     'bash -n "$T/cur/platform.sh" && bash -n "$T/cur/otd.sh"'
s10=$(grep -n -m1 '^# ─── 10\. UFW' "$INST" | cut -d: -f1)
s11=$(grep -n -m1 '^# ─── 11\. DONE' "$INST" | cut -d: -f1)
so=$(grep -n -m1 '^# >>> 10-otd' "$INST" | cut -d: -f1)
eo=$(grep -n -m1 '^# <<< 10-otd' "$INST" | cut -d: -f1)
check "blok OTD leży w kroku [10] (przed [11])" '[[ -n "$s10" && -n "$so" && "$s10" -lt "$so" && "$eo" -lt "$s11" ]]'

# ─── atrapy ──────────────────────────────────────────────────────────────────
# systemctl: stan w $ST/<system|user>/<jednostka bez .service>.{enabled,active};
#   MOCK_ENABLE=ok (domyślnie) | fail (kod 1, nic) | noop (kod 0, nic).
mkdir -p "$T/bin" "$T/otdbin"
cat > "$T/bin/systemctl" <<'MOCK'
#!/usr/bin/env bash
echo "systemctl $*" >> "${CALLS:?}"
scope=system; args=(); now=0
for a in "$@"; do case "$a" in --user) scope=user ;; --quiet|-q) ;; --now) now=1 ;; *) args+=("$a") ;; esac; done
d="${ST:?}/$scope"; mkdir -p "$d"
cmd="${args[0]:-}"; units=("${args[@]:1}"); units=("${units[@]%.service}")
case "$cmd" in
    is-enabled) [[ -e "$d/${units[0]}.enabled" ]]; exit ;;
    is-active)  [[ -e "$d/${units[0]}.active" ]]; exit ;;
    enable)
        case "${MOCK_ENABLE:-ok}" in
            fail) echo "Failed to enable unit: Unit ${units[0]} does not exist" >&2; exit 1 ;;
            noop) exit 0 ;;
        esac
        for u in "${units[@]}"; do : > "$d/$u.enabled"; ((now)) && : > "$d/$u.active"; done
        exit 0 ;;
esac
exit 0
MOCK
for c in sudo rmmod modprobe pacman yay dnf; do
    printf '#!/usr/bin/env bash\necho "%s $*" >> "${CALLS:?}"\n[[ "%s" == sudo && "${1:-}" != -k ]] && exec "$@"\nexit 0\n' "$c" "$c" > "$T/bin/$c"
done
# „Prawdziwy” otd-daemon w PATH — tylko dla scenariuszy bez ARCHENEMY_TEST i strażnika laptopa.
printf '#!/usr/bin/env bash\nexit 0\n' > "$T/otdbin/otd-daemon"
chmod +x "$T/bin/"* "$T/otdbin/otd-daemon"
export PATH="$T/bin:$PATH" CALLS="$T/calls" ST="$T/state"

A="$T/archenemy"
mkdir -p "$A/install/lib" "$A/packages" "$A/data"
cp "$REPO/install/lib/pkg.sh" "$A/install/lib/"
cp "$REPO/packages/platform-map.tsv" "$A/packages/"
OS="$T/os"; mkdir -p "$OS"
printf 'NAME="Arch Linux"\nID=arch\n'                    > "$OS/arch"
printf 'NAME="Fedora Linux"\nID=fedora\nVERSION_ID=44\n' > "$OS/fedora"
printf 'NAME=NixOS\nID=nixos\nVERSION_ID=26.05\n'        > "$OS/nixos"
SYSMOD="$T/sysmodule"; mkdir -p "$SYSMOD"

svc() { mkdir -p "$ST/user"; case "$1" in enabled) : > "$ST/user/opentabletdriver.enabled" ;; both) : > "$ST/user/opentabletdriver.enabled"; : > "$ST/user/opentabletdriver.active" ;; esac; }
reset() { rm -rf "${ST:?}" "$SYSMOD"; mkdir -p "$SYSMOD"; unset MOCK_ENABLE; }

# run <platforma> <stdin> [tryb] — tryb: test (domyślnie: ARCHENEMY_TEST=1 przez
# cały bieg) albo prod (platforma z hakami, wycinek OTD już BEZ ARCHENEMY_TEST).
# Wynik: $out, $calls, $done_, $skipped. OTD_HOOK — wartość ARCHENEMY_OTD_INSTALLED.
run() {
    local plat="$1" mode="${3:-test}" unset_cmd=":"
    [[ "$mode" == prod ]] && unset_cmd="unset ARCHENEMY_TEST"
    : > "$CALLS"; mkdir -p "$ST"
    printf '%b' "$2" > "$T/stdin"
    out="$( ARCHENEMY_TEST=1 ARCHENEMY_OS_RELEASE="$OS/$plat" ARCHENEMY_OSTREE_MARKER="$T/no-ostree" \
        ARCHENEMY_OTD_INSTALLED="${OTD_HOOK:-1}" ARCHENEMY_SYSMODULE_DIR="$SYSMOD" \
        ARCHENEMY_DIR="$A" DATA_DIR="$A/data" CONFIG_DIR="$T/home/.config" SKIP_PACKAGES=0 \
        GREEN='' NC='' YELLOW='' RED='' CYAN='' BLUE='' \
        bash -c 'set -uo pipefail; declare -a SUMMARY_DONE=() SUMMARY_SKIPPED=()
                 read() { if [[ "${1:-}" == -rp ]]; then echo "ASK: $2" >&2; builtin read -r "${@:3}"; else builtin read "$@"; fi; }
                 source "$1"; '"$unset_cmd"'; source "$2"
                 printf "DONE=%s\n" "${SUMMARY_DONE[@]}" > "$3"; printf "SKIPPED=%s\n" "${SUMMARY_SKIPPED[@]}" >> "$3"' \
        _ "$T/cur/platform.sh" "$T/cur/otd.sh" "$T/summary" < "$T/stdin" 2>&1 )"
    calls="$(<"$CALLS")"
    done_="$(grep '^DONE=.' "$T/summary")"
    skipped="$(grep '^SKIPPED=.' "$T/summary")"
}
asked()   { grep -q '^ASK: .*opentabletdriver' <<< "$out"; }
enabled() { grep -qxF 'systemctl --user enable --now opentabletdriver.service' <<< "$calls"; }
otd_calls() { grep -c 'opentabletdriver' <<< "$calls"; }
# Mutacje: enable/start/rmmod/modprobe/sudo (sudo -k z pułapki platformy nie jest mutacją).
mutated() { grep -qE '^(sudo |rmmod|modprobe)|^systemctl( --user)? (enable|disable|start|stop|restart)( |$)' < <(grep -vx 'sudo -k' <<< "$calls"); }

echo "== Arch: OTD nie zainstalowany → nic"
reset; OTD_HOOK=0 run arch 'y\n'
check "bez pytania"                                  '! asked'
check "zero wywołań systemctl dla opentabletdriver" '[[ $(otd_calls) -eq 0 ]]'
check "bez wpisu w podsumowaniu"                     '[[ "$done_$skipped" != *OpenTabletDriver* ]]'
check "bez mutacji"                                  '! mutated'

echo "== Arch: OTD zainstalowany, zgoda"
reset; run arch 'y\n'
check "pytanie [y/N] o usługę"                       'asked && grep -q "\[y/N\]" <<< "$out"'
check "systemctl --user enable --now opentabletdriver.service" 'enabled'
check "✓ dopiero po odczycie is-enabled i is-active" 'grep -q "systemctl --user is-active --quiet opentabletdriver.service" <<< "$calls" && grep -q "✓ opentabletdriver.service (user) enabled" <<< "$out"'
check "DONE: usługa włączona"                        'grep -q "DONE=OpenTabletDriver user service enabled" <<< "$done_"'
check "bez ostrzeżenia o module jądra (atrapa pusta)" '[[ "$skipped" != *"kernel driver"* ]]'

echo "== Arch: odmowa (Enter = domyślnie N)"
reset; run arch '\n'
check "bez enable"                                   '! enabled && ! mutated'
check "SKIPPED: your choice + komenda"               'grep -q "SKIPPED=OpenTabletDriver user service not enabled (your choice.*systemctl --user enable --now opentabletdriver.service" <<< "$skipped"'
check "bez DONE"                                     '[[ -z "$done_" ]]'

echo "== Arch: awaria enable"
reset; MOCK_ENABLE=fail run arch 'y\n'
check "✗ i wpis enable failed, bez DONE"             'grep -q "✗ systemctl --user enable --now opentabletdriver.service failed" <<< "$out" && grep -q "enable failed" <<< "$skipped" && [[ -z "$done_" ]]'

echo "== Arch: kod 0 bez efektu"
reset; MOCK_ENABLE=noop run arch 'y\n'
check "✗ not enabled and running, bez ✓ i DONE"      'grep -q "is not enabled and running after" <<< "$out" && ! grep -q "✓ opentabletdriver" <<< "$out" && [[ -z "$done_" ]] && grep -q "not running after enable" <<< "$skipped"'

echo "== Arch: usługa już działa"
reset; svc both; run arch ''
check "✓ already, bez pytania i bez enable"          'grep -q "✓ OpenTabletDriver user service already enabled and running" <<< "$out" && ! asked && ! enabled'

echo "== Arch: włączona, ale martwa"
reset; svc enabled; run arch ''
check "ostrzeżenie svc_dead, bez pytania i zmian"    'grep -q "OpenTabletDriver user service is enabled but not running" <<< "$out" && ! asked && ! mutated'
check "SKIPPED: polecenie sprawdzenia"               'grep -q "journalctl --user -u opentabletdriver" <<< "$skipped"'

echo "== Arch: sterownik jądra w pamięci"
reset; mkdir -p "$SYSMOD/hid_uclogic"; run arch 'y\n'
check "DONE i ostrzeżenie reboot z nazwą modułu"     'grep -q "DONE=OpenTabletDriver" <<< "$done_" && grep -q "kernel driver hid_uclogic still loaded — reboot" <<< "$skipped"'
check "bez rmmod i sudo"                             '! grep -qE "^(rmmod|sudo [^-])" <<< "$calls"'
reset; mkdir -p "$SYSMOD/wacom"; svc both; run arch ''
check "także przy działającej usłudze: wacom"        'grep -q "kernel driver wacom still loaded" <<< "$skipped"'

echo "== Fedora i NixOS: tylko porada"
reset; run fedora 'y\n'
check "Fedora: bez pytania i mutacji, porada w podsumowaniu" '! asked && ! mutated && grep -q "OpenTabletDriver user service — not done on Fedora: systemctl --user enable --now opentabletdriver.service" <<< "$skipped"'
reset; run nixos 'y\n'
check "NixOS: bez pytania i mutacji"                 '! asked && ! mutated'
check "NixOS: hardware.opentabletdriver.enable"      'grep -q "hardware.opentabletdriver.enable = true;" <<< "$out" && grep -q "hardware.opentabletdriver.enable" <<< "$skipped"'
check "NixOS: żadnej porady systemctl enable"        '! grep -qE "systemctl( --user)? (enable|start)" <<< "$out"'
reset; svc both; run nixos ''
check "NixOS: usługa z modułu działa → ✓"            'grep -q "✓ OpenTabletDriver user service already enabled and running" <<< "$out" && ! mutated'

echo "== haki tylko przy ARCHENEMY_TEST=1"
# Tryb testowy: prawdziwy otd-daemon w PATH (laptop z OTD) bez haka = nic.
reset; PATH="$T/otdbin:$PATH" OTD_HOOK=0 run arch 'y\n'
check "test: otd-daemon w PATH bez haka → bez pytania" '! asked && ! mutated'
# Bez ARCHENEMY_TEST hak ignorowany: decyduje command -v otd-daemon.
reset; PATH="$T/otdbin:$PATH" OTD_HOOK=0 run arch 'n\n' prod
check "prod: otd-daemon w PATH, hak=0 ignorowany → pytanie" 'asked && ! enabled'
reset; PATH="$T/bin:/usr/bin:/bin" OTD_HOOK=1 run arch 'y\n' prod
if PATH="/usr/bin:/bin" command -v otd-daemon >/dev/null 2>&1; then
    echo "  – skip: prod bez otd-daemon (host ma prawdziwy otd-daemon w /usr/bin)"
else
    check "prod: bez otd-daemon, hak=1 ignorowany → nic" '! asked && ! mutated'
fi
check "kod: hak sysfs tylko w gałęzi ARCHENEMY_TEST" 'grep -A3 "^if \[\[ \"\${ARCHENEMY_TEST:-}\" == 1 \]\]; then$" "$T/cur/otd.sh" | grep -q "ARCHENEMY_SYSMODULE_DIR" && [[ $(grep -c "ARCHENEMY_SYSMODULE_DIR\|ARCHENEMY_OTD_INSTALLED" <<< "$(grep -v "^ *#" "$T/cur/otd.sh")") -eq 2 ]]'

echo ""
echo "Wynik: $PASS ✓ / $FAIL ✗"
[[ $FAIL -eq 0 ]]
