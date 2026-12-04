#!/usr/bin/env bash
# =============================================
#   archenemy - tests/waybar-workspaces.sh
#   Moduł hyprland/workspaces Waybara przy dwóch monitorach (zgłoszenie
#   właściciela 2026-12-04: „po wciśnięciu Super+2 na jednym monitorze na
#   drugim znika w waybar drugi workspace”; laptop w trybie decades).
#
#   Mechanizm: w decades generator nadawał ID 11-20 default_name "1".."10",
#   więc ID 2 (panel) i ID 12 (drugi monitor) miały tę samą nazwę „2”.
#   Waybar 0.16.0 szuka przycisku do usunięcia najpierw po adresie (ID),
#   a gdy na swoim pasku go nie ma — po selektorze {Numbered, nazwa}
#   (src/modules/hyprland/workspaces.cpp 0.16.0, findWorkspace/removeWorkspace,
#   include/modules/hyprland/workspace_identity.hpp matches). Zdarzenie
#   destroyworkspacev2>>2,2 z panelu (np. Super+2, potem Super+1 — pusta „2”
#   ginie) zdejmuje więc z paska drugiego monitora przycisk ID 12.
#   Waybar 0.15.0 szukał po ID i tego nie robił.
#
#   Test składa się z dwóch części, obie na prawdziwych plikach repo:
#     1. generator (scripts/hypr/lib/gen-workspaces.sh) w obu trybach
#        → reguły workspace'ów, z nich nazwy, jakie nada Hyprland
#        (default_name albo ID — Hyprland v0.57.2 HLWorkspace.cpp:74-85);
#     2. model obsługi zdarzeń Waybara 0.16.0 (dopasowanie jak wyżej, wybór
#        etykiety jak Workspace::selectIcon) z konfiguracją z KAŻDEGO
#        rices/*/waybar/config.jsonc, który ma moduł hyprland/workspaces.
#   Sprawdza: nazwy w decades są unikalne; scenariusz „pusty workspace N
#   panelu ginie” nie zdejmuje przycisku 10+N z drugiego paska (N = 1..10);
#   etykieta na pasku = (ID−1) % 10 + 1 dla wszystkich ID dziesięciu dekad;
#   shared wygląda jak dotąd (ID 1-10 = etykiety 1-10). Kontrola negatywna:
#   model z kolizją nazw musi zgubić przycisk (inaczej test nic nie łapie).
#   Tylko odczyt repo, pliki w mktemp, bez Hyprlanda i Waybara.
#   Uruchom: bash tests/waybar-workspaces.sh   (kod 0 = wszystko przeszło)
# =============================================

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tests/lib/environment.sh
source "$REPO/tests/lib/environment.sh"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
test_environment_init "$T" || exit 1

PASS=0; FAIL=0; SKIP=0
ok()   { PASS=$((PASS + 1)); echo "  ✓ $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  ✗ $1"; }

# shellcheck source=scripts/hypr/lib/gen-workspaces.sh
source "$REPO/scripts/hypr/lib/gen-workspaces.sh"

# Dwa monitory jak na laptopie właściciela: panel (pierwsza dekada) + zewnętrzny.
generate_workspaces_monitors "$T/dec.lua" decades "eDP-1"$'\t'"desc:Panel A" "HDMI-A-1"$'\t'"desc:Ext B"
generate_workspaces_monitors "$T/sh.lua" shared "eDP-1"$'\t'"desc:Panel A" "HDMI-A-1"$'\t'"desc:Ext B"
# Dziesięć monitorów = dziesięć dekad (ID 1-100) — zakres mapy etykiet w paskach.
mons=("eDP-1"$'\t'"desc:Panel A")
for i in 1 2 3 4 5 6 7 8 9; do mons+=("DP-$i"$'\t'"desc:Ext $i"); done
generate_workspaces_monitors "$T/dec10.lua" decades "${mons[@]}"

echo "── moduł hyprland/workspaces: nazwy z generatora i paski każdego rice'a"
out=$(python3 - "$REPO" "$T/dec.lua" "$T/sh.lua" "$T/dec10.lua" <<'PY'
import json, os, re, sys

repo, dec_path, sh_path, dec10_path = sys.argv[1:5]
DECADES = 10   # dekady, które pasek musi umieć podpisać (README: do 10 monitorów)

RULE = re.compile(r'^hl\.workspace_rule\(\{ workspace = "(\d+)", monitor = "([^"]+)"(.*)\}\)$')

def rules(path):
    """id → (selektor monitora, default_name albo None) z generowanego Lua."""
    out = {}
    for line in open(path, encoding="utf-8"):
        m = RULE.match(line.strip())
        if m:
            dn = re.search(r'default_name = "([^"]*)"', m.group(3))
            out[int(m.group(1))] = (m.group(2), dn.group(1) if dn else None)
    return out

def hypr_name(rule_map, ws_id):
    # Hyprland v0.57.2 HLWorkspace.cpp:74-85: nazwa = default_name z reguły,
    # bez niej = ID jako tekst.
    rule = rule_map.get(ws_id)
    return rule[1] if rule and rule[1] is not None else str(ws_id)

# ── Waybar 0.16.0: tożsamość i wyszukiwanie przycisku ──────────────────────
def kind_of(selector):
    # workspace_identity.cpp: WorkspaceSelector / workspaceKindForAddress
    if selector.startswith("special:") or selector == "special":
        return "special"
    if selector.startswith("name:"):
        return "named"
    return "numbered" if selector.isdigit() else "named"

class Bar:
    """Jeden pasek (wyjście) z modułem hyprland/workspaces, all-outputs: false."""
    def __init__(self, output, cfg):
        self.output, self.cfg, self.buttons, self.active = output, cfg, [], None

    def find(self, ident):
        # workspaces.cpp 0.16.0 findWorkspace: najpierw adres, potem selektor
        # {kind, name} (selector name = cały identyfikator bez prefiksu).
        for b in self.buttons:
            if b["address"] == ident:
                return b
        sel_kind = kind_of(ident)
        sel_name = ident.split(":", 1)[1] if sel_kind != "numbered" and ":" in ident else ident
        for b in self.buttons:
            if b["kind"] == sel_kind and b["name"] == sel_name:
                return b
        return None

    def create(self, ws_id, name, monitor):
        if monitor != self.output:              # all-outputs: false
            return
        if any(b["address"] == str(ws_id) for b in self.buttons):
            return
        self.buttons.append({"address": str(ws_id), "kind": "numbered", "name": name})

    def destroy(self, ident):
        b = self.find(ident)                    # removeWorkspace
        if b is not None:
            self.buttons.remove(b)

    def label(self, b):
        # Workspace::selectIcon 0.16.0 (bez urgent/special): active → nazwa →
        # visible/empty/persistent → default → sama nazwa; potem format.
        icons = self.cfg.get("format-icons", {})
        active = b["address"] == self.active
        icon = None
        if active and "active:" + b["name"] in icons: icon = icons["active:" + b["name"]]
        elif active and "active" in icons: icon = icons["active"]
        elif b["name"] in icons: icon = icons[b["name"]]
        else:
            for key in ("visible", "empty", "persistent", "default"):
                if key in icons:
                    icon = icons[key]; break
        if icon is None:
            icon = b["name"]
        fmt = self.cfg.get("format", "{name}")
        return fmt.replace("{icon}", icon).replace("{name}", b["name"]).replace("{id}", b["address"])

class Hypr:
    """Hyprland w zakresie zdarzeń workspace'ów (socket2, warianty v2)."""
    def __init__(self, rule_map, outputs):
        self.rules, self.outputs = rule_map, outputs   # selektor → nazwa wyjścia
        self.ws = {}          # id → {"mon": wyjście, "windows": n}
        self.active = {}      # wyjście → id
        self.events = []

    def mon_of(self, ws_id):
        return self.outputs[self.rules[ws_id][0]]

    def ensure(self, ws_id, windows=0):
        if ws_id not in self.ws:
            self.ws[ws_id] = {"mon": self.mon_of(ws_id), "windows": windows}
            self.events.append(("createworkspacev2", ws_id))
        else:
            self.ws[ws_id]["windows"] = max(self.ws[ws_id]["windows"], windows)

    def show(self, ws_id):
        """Aktywuje workspace na jego monitorze; pusty poprzednik ginie."""
        self.ensure(ws_id)
        mon = self.ws[ws_id]["mon"]
        old = self.active.get(mon)
        self.active[mon] = ws_id
        self.events.append(("workspacev2", ws_id))
        if old is not None and old != ws_id and self.ws[old]["windows"] == 0:
            del self.ws[old]
            self.events.append(("destroyworkspacev2", old))

    def feed(self, bars):
        for ev, ws_id in self.events:
            name = hypr_name(self.rules, ws_id)
            for bar in bars:
                if ev == "createworkspacev2":
                    bar.create(ws_id, name, self.ws.get(ws_id, {}).get("mon", ""))
                elif ev == "destroyworkspacev2":
                    bar.destroy(str(ws_id))     # pierwsze pole: ID (adres)
                elif ev == "workspacev2" and self.mon_of(ws_id) == bar.output:
                    bar.active = str(ws_id)
        self.events.clear()

def scenario(rule_map, cfg, n):
    """A: pusty workspace n, B: 10+n z oknem; Super+(n%10+1) na A → n ginie.
    Zwraca (przyciski B, etykiety B)."""
    outputs = {"desc:Panel A": "A", "desc:Ext B": "B"}
    h = Hypr(rule_map, outputs)
    bars = [Bar("A", cfg), Bar("B", cfg)]
    h.ensure(10 + n, windows=1); h.show(10 + n)
    h.show(n)
    h.feed(bars)
    h.show(n % 10 + 1)                          # Super+(n%10+1) na panelu
    h.feed(bars)
    b = bars[1]
    return [x["address"] for x in b.buttons], [b.label(x) for x in b.buttons]

def load(rice):
    text = open(f"{repo}/rices/{rice}/waybar/config.jsonc", encoding="utf-8").read()
    return json.loads(re.sub(r"(?m)^\s*//.*$", "", text))

dec, sh, dec10 = rules(dec_path), rules(sh_path), rules(dec10_path)

# 1. Generator: nazwy w decades unikalne (kolizja = błąd w Waybarze 0.16.0).
names = [hypr_name(dec, i) for i in sorted(dec)]
dups = sorted({n for n in names if names.count(n) > 1}, key=int)
print(("ok" if not dups else "FAIL") + " decades: nazwy workspace'ów unikalne"
      + ("" if not dups else f" (powtórzone: {' '.join(dups)})"))
print(("ok" if sorted(dec10) == list(range(1, 10 * DECADES + 1)) else "FAIL")
      + f" decades: dziesięć monitorów = ID 1-{10 * DECADES}")
sh_names = [hypr_name(sh, i) for i in sorted(sh)]
print(("ok" if sh_names == [str(i) for i in sorted(sh)] else "FAIL")
      + " shared: nazwy = ID (bez default_name)")

# 2. Paski: wszystkie rice'y z modułem hyprland/workspaces.
rices = []
for d in sorted(os.listdir(f"{repo}/rices")):
    if not os.path.isfile(f"{repo}/rices/{d}/waybar/config.jsonc"):
        continue
    cfg = load(d)
    bar = [m for side in ("modules-left", "modules-center", "modules-right") for m in cfg.get(side, [])]
    if "hyprland/workspaces" in bar:
        rices.append((d, cfg["hyprland/workspaces"]))
print(("ok" if len(rices) >= 8 else "FAIL") + f" rice'y z modułem hyprland/workspaces: {len(rices)}")

for rice, cfg in rices:
    lost, bad_label = [], []
    for n in range(1, 11):
        addrs, labels = scenario(dec, cfg, n)
        if str(10 + n) not in addrs:
            lost.append(str(10 + n))
        elif labels[addrs.index(str(10 + n))] != str(n):
            bad_label.append(f"{10 + n}→{labels[addrs.index(str(10 + n))]}")
    print(("ok" if not lost else "FAIL") + f" {rice}: pusty workspace panelu ginie, przycisk drugiego paska zostaje"
          + ("" if not lost else f" (zniknęły: {' '.join(lost)})"))
    if bad_label:
        print(f"FAIL {rice}: etykiety drugiego paska po scenariuszu: {' '.join(bad_label)}")

    # Etykieta = (ID−1) % 10 + 1 dla każdego ID dziesięciu dekad, aktywnego i nie.
    wrong = []
    for ws_id in sorted(dec10):
        b = Bar("X", cfg)
        b.buttons.append({"address": str(ws_id), "kind": "numbered", "name": hypr_name(dec10, ws_id)})
        want = str((ws_id - 1) % 10 + 1)
        for active in (None, str(ws_id)):
            b.active = active
            if b.label(b.buttons[0]) != want:
                wrong.append(f"{ws_id}→{b.label(b.buttons[0])}")
    print(("ok" if not wrong else "FAIL") + f" {rice}: etykieta = (ID−1)%10+1 dla ID 1-{10 * DECADES}"
          + ("" if not wrong else f" (złe: {' '.join(wrong[:8])}{' …' if len(wrong) > 8 else ''})"))

    # shared: ID 1-10 z etykietami 1-10, jak przy "{name}".
    plain = {"format": "{name}"}
    changed = []
    for ws_id in sorted(sh) + list(range(1, 11)):
        b, ref = Bar("X", cfg), Bar("X", plain)
        for x in (b, ref):
            x.buttons.append({"address": str(ws_id), "kind": "numbered", "name": hypr_name(sh, ws_id)})
        if b.label(b.buttons[0]) != ref.label(ref.buttons[0]):
            changed.append(str(ws_id))
    print(("ok" if not changed else "FAIL") + f" {rice}: shared — etykiety 1-10 jak dotąd"
          + ("" if not changed else f" (zmienione: {' '.join(sorted(set(changed), key=int))})"))

# Kontrola negatywna: reguły z kolizją nazw (ID 12 o nazwie „2”) — model musi
# zgubić przycisk 12 na drugim pasku, a z unikalnymi nazwami go zachować.
collide = dict(dec)
for i in range(11, 21):
    collide[i] = (collide[i][0], str(i - 10))
unique = {i: (sel, None) for i, (sel, _) in dec.items()}
lost_c, _ = scenario(collide, {"format": "{name}"}, 2)
kept_u, _ = scenario(unique, {"format": "{name}"}, 2)
print(("ok" if "12" not in lost_c and "12" in kept_u else "FAIL")
      + " kontrola negatywna: kolizja nazw gubi przycisk 12, unikalne nazwy go zachowują")
PY
) || out="FAIL sprawdzenie nie wykonało się (python3)"
while IFS= read -r line; do
    case "$line" in
        ok\ *) ok "${line#ok }" ;;
        *)     fail "${line#FAIL }" ;;
    esac
done <<< "$out"

echo ""
echo "Wynik: $PASS ✓ / $FAIL ✗ / $SKIP skip"
(( FAIL == 0 ))
