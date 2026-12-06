#!/usr/bin/env bash
# =============================================
#   archenemy - tests/xournalpp-look.sh
#   Wygląd Xournal++ per rice (XP1, 2026-12-06): scripts/xournalpp/rice-look.sh
#   + lib/xournalpp_look.py na atrapie $HOME w mktemp; xournalpp i pgrep to
#   atrapy w PATH (prawdziwy, działający Xournal++ hosta nie zmienia wyniku).
#   Pilnuje:
#     - bez xournalpp, w rice'ie bez wyglądu i przy otwartym programie (kod 3)
#       nic nie powstaje i nic się nie zmienia;
#     - świeży użytkownik: settings.xml z kluczami wyglądu rice'a (paleta,
#       wariant, tło, zaznaczenie, papier i kratka szablonu, kolor pen/text),
#       pasek „archenemy” dopisany i wybrany, kratka jako tło nowych stron,
#       paleta jako dowiązanie w ~/.config/xournalpp/palettes/;
#     - istniejący settings.xml: kopia .bak-<czas> za pierwszym razem, stan
#       użytkownika zostaje (ostatnie ścieżki, grubość pisaka, <data> urządzeń),
#       przy drugim rice'ie bez nowych kopii, a wybór paska i tła strony
#       zrobiony przez użytkownika po pierwszym razie zostaje; sekcja paska nie
#       dubluje się, a zmieniona przez użytkownika zostaje;
#     - cudzy plik palettes/archenemy.gpl → .bak, nie rm; zepsuty settings.xml
#       = kod 1, plik bez zmian, bez znacznika pierwszego razu;
#     - zapisany settings.xml parsuje się, a pageTemplate wraca z nowymi
#       liniami (libxml2 czyta &#10; jako nową linię);
#     - integracja: prawdziwy lib/switch-rice.sh (tryb „tylko linki”) linkuje
#       ~/.config/archenemy-xournalpp, NIE linkuje ~/.config/xournalpp i nakłada
#       wygląd; przejście na white-blue_beta (bez wyglądu Xournal++) usuwa
#       link, a stan użytkownika zostaje.
#   Bez roota, bez sieci, zapisy wyłącznie pod $T.
#   Uruchom: bash tests/xournalpp-look.sh   (kod 0 = wszystko przeszło)
# =============================================

# shellcheck disable=SC2016,SC2034,SC2015,SC2088  # check() robi eval (zmienne żyją w eval); mktemp && … || wyjście; ~ w etykietach to tekst
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tests/lib/environment.sh
source "$REPO/tests/lib/environment.sh"
T="$(mktemp -d)" && [[ -n "$T" && -d "$T" && "$T" != / ]] || { echo "mktemp -d nie zadziałał"; exit 1; }
trap 'rm -rf "${T:?}"' EXIT
test_environment_init "$T" || exit 1

PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); echo "  ✓ $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  ✗ $1"; }
check() { if eval "$2"; then ok "$1"; else fail "$1"; fi; }

if ! command -v python3 >/dev/null 2>&1; then
    echo "  – skip: brak python3"; echo "Wynik: 0 ✓ / 0 ✗"; exit 0
fi

mkdir -p "$T/bin" "$T/nox"
printf '#!/usr/bin/env bash\nexit 0\n' > "$T/bin/xournalpp"
# pgrep: MOCK_RUNNING=1 = „xournalpp działa”; inne nazwy — brak procesu.
printf '#!/usr/bin/env bash\n[[ "${MOCK_RUNNING:-0}" == 1 && "$*" == *xournalpp* ]]\n' > "$T/bin/pgrep"
printf '#!/usr/bin/env bash\n[[ "${MOCK_RUNNING:-0}" == 1 && "$*" == *xournalpp* ]]\n' > "$T/nox/pgrep"
chmod +x "$T/bin/"* "$T/nox/"*
BASE_PATH="$PATH"

# home <nazwa> <rice|-> — atrapa: $H/archenemy (skrypty z repo przez dowiązania),
# ~/.config/archenemy-xournalpp → rices/<rice>/archenemy-xournalpp (jak Super+T).
home() {
    H="$T/$1"; A="$H/archenemy"; X="$H/.config/xournalpp"
    mkdir -p "$A/scripts" "$A/config" "$A/data" "$H/.config"
    ln -sfn "$REPO/scripts/xournalpp" "$A/scripts/xournalpp"
    ln -sfn "$REPO/config/xournalpp" "$A/config/xournalpp"
    ln -sfn "$REPO/rices" "$A/rices"
    [[ "$2" == - ]] || ln -sfn "$A/rices/$2/archenemy-xournalpp" "$H/.config/archenemy-xournalpp"
}
# look [env…] — bieg skryptu; wynik: $out, $rc.
look() { out="$(env HOME="$H" PATH="$T/bin:$BASE_PATH" "$@" bash "$H/archenemy/scripts/xournalpp/rice-look.sh" 2>&1)"; rc=$?; }
# prop <plik> <nazwa> — wartość <property> (pageTemplate z prawdziwymi nowymi liniami).
prop() { python3 - "$1" "$2" <<'PY'
import sys, xml.etree.ElementTree as ET
r = ET.parse(sys.argv[1]).getroot()
for e in r.findall("property"):
    if e.get("name") == sys.argv[2]:
        print(e.get("value")); break
PY
}
# tool <plik> <narzędzie> <atrybut> — wartość atrybutu narzędzia z <data name="tools">.
tool() { python3 - "$1" "$2" "$3" <<'PY'
import sys, xml.etree.ElementTree as ET
r = ET.parse(sys.argv[1]).getroot()
for d in r.findall("data"):
    if d.get("name") == "tools":
        for t in d.findall("data"):
            if t.get("name") == sys.argv[2]:
                for a in t.findall("attribute"):
                    if a.get("name") == sys.argv[3]:
                        print(a.get("value"))
PY
}
argb() { printf '%u' "$((0xFF000000 | 16#${1#\#}))"; }
lookval() { sed -n "s/^$2=//p" "$REPO/rices/$1/archenemy-xournalpp/look.conf"; }
ink() { awk 'NR>1 && $1 ~ /^[0-9]+$/ {printf "%02x%02x%02x", $1, $2, $3; exit}' "$REPO/rices/$1/archenemy-xournalpp/palette.gpl"; }

echo "== nic do zrobienia"
home nox tron
out="$(env HOME="$H" PATH="$T/nox:/usr/bin:/bin" bash "$H/archenemy/scripts/xournalpp/rice-look.sh" 2>&1)"; rc=$?
if PATH="/usr/bin:/bin" command -v xournalpp >/dev/null 2>&1; then
    echo "  – skip: bez xournalpp (host ma prawdziwy xournalpp w /usr/bin)"
else
    check "bez xournalpp: kod 0, nic w ~/.config/xournalpp" '[[ $rc -eq 0 && ! -e "$X" && ! -e "$A/data/xournalpp-look.dat" ]]'
fi
home nolook -
look
check "rice bez wyglądu Xournal++: kod 0, nic nie powstaje" '[[ $rc -eq 0 && ! -e "$X" ]]'
home running tron
mkdir -p "$X"; printf '<?xml version="1.0"?>\n<settings><property name="themeVariant" value="useSystem"/></settings>\n' > "$X/settings.xml"
cp "$X/settings.xml" "$T/running.orig"
look MOCK_RUNNING=1
check "Xournal++ otwarty: kod 3 i komunikat"  '[[ $rc -eq 3 && "$out" == *"Xournal++ is open"* ]]'
check "Xournal++ otwarty: settings.xml bez zmian, bez kopii i znacznika" 'cmp -s "$X/settings.xml" "$T/running.orig" && ! compgen -G "$X/settings.xml.bak-*" >/dev/null && [[ ! -e "$A/data/xournalpp-look.dat" && ! -e "$X/palettes" ]]'

echo "== świeży użytkownik, rice tron"
home fresh tron
look
S="$X/settings.xml"
check "kod 0"                                   '[[ $rc -eq 0 ]]'
check "settings.xml to poprawny XML z <settings>" 'python3 -c "import sys,xml.etree.ElementTree as E; sys.exit(E.parse(sys.argv[1]).getroot().tag!=\"settings\")" "$S"'
check "paleta: dowiązanie palettes/archenemy.gpl → ~/.config/archenemy-xournalpp/palette.gpl" '[[ -L "$X/palettes/archenemy.gpl" && "$(readlink "$X/palettes/archenemy.gpl")" == "$H/.config/archenemy-xournalpp/palette.gpl" && -f "$X/palettes/archenemy.gpl" ]]'
check "colorPalette = ta ścieżka"               '[[ "$(prop "$S" colorPalette)" == "$X/palettes/archenemy.gpl" ]]'
check "themeVariant = forceDark (tron)"         '[[ "$(prop "$S" themeVariant)" == forceDark ]]'
check "backgroundColor = WORKSPACE z alfą"      '[[ "$(prop "$S" backgroundColor)" == "$(argb "$(lookval tron WORKSPACE)")" ]]'
check "zaznaczenie = ACCENT (3 klucze)"         'a="$(argb "$(lookval tron ACCENT)")"; [[ "$(prop "$S" selectionBorderColor)$(prop "$S" selectionMarkerColor)$(prop "$S" activeSelectionColor)" == "$a$a$a" ]]'
tpl="$(prop "$S" pageTemplate)"
check "pageTemplate: xoj/template z nowymi liniami" '[[ "${tpl%%$'"'"'\n'"'"'*}" == xoj/template ]] && [[ $(grep -c . <<< "$tpl") -ge 5 ]]'
check "pageTemplate: kratka (graph) za pierwszym razem" 'grep -qx "backgroundType=graph" <<< "$tpl"'
check "pageTemplate: papier = PAPER"            'grep -qix "backgroundColor=$(lookval tron PAPER)" <<< "$tpl"'
g="$(lookval tron GRID)"; g="${g#\#}"
check "pageTemplate: kratka f1/af1 = GRID"      'grep -qix "backgroundTypeConfig=f1=$g,af1=$g" <<< "$tpl"'
check "selectedToolbar = archenemy"             '[[ "$(prop "$S" selectedToolbar)" == archenemy ]]'
check "pen i text = atrament palety (ff+RGB)"   '[[ "$(tool "$S" pen color)" == "ff$(ink tron)" && "$(tool "$S" text color)" == "ff$(ink tron)" ]]'
check "toolbar.ini: sekcja [archenemy] z szablonu" 'cmp -s "$X/toolbar.ini" "$REPO/config/xournalpp/toolbar.ini"'
check "znacznik pierwszego razu"               '[[ -f "$A/data/xournalpp-look.dat" ]]'
check "bez kopii .bak (nie było czego kopiować)" '! compgen -G "$X/*.bak-*" >/dev/null'
check "folder ~/.config/xournalpp to katalog, nie dowiązanie" '[[ -d "$X" && ! -L "$X" ]]'

echo "== istniejący użytkownik"
home user tron
mkdir -p "$X"
cat > "$X/settings.xml" <<'EOF'
<?xml version="1.0"?>
<!--The Xournal++ settings file. Do not edit this file! Most settings are available in the Settings dialog, the others are commented in this file, but handle with care!-->
<settings>
  <property name="selectedToolbar" value="Portrait"/>
  <property name="lastOpenPath" value="/home/user/Notes"/>
  <property name="themeVariant" value="useSystem"/>
  <property name="pageTemplate" value="xoj/template&#10;copyLastPageSize=false&#10;copyLastPageSettings=true&#10;size=595.275591x841.889764&#10;backgroundType=lined&#10;backgroundTypeConfig=m1=-72,f1=ff0000&#10;backgroundColor=#ffffff&#10;"/>
  <data name="tools">
    <attribute name="current" type="string" value="pen"/>
    <data name="pen">
      <attribute name="color" type="hex" value="ff3333cc"/>
      <attribute name="size" type="string" value="MEDIUM"/>
    </data>
    <data name="highlighter">
      <attribute name="color" type="hex" value="ffffff00"/>
    </data>
  </data>
  <data name="deviceClasses">
    <data name="Huion Tablet Pen">
      <attribute name="deviceClass" type="int" value="2"/>
    </data>
  </data>
</settings>
EOF
cp "$X/settings.xml" "$T/user.orig"
printf '[Mine]\nname=Mine\ntoolbarTop1=PEN,ERASER\n' > "$X/toolbar.ini"
look
S="$X/settings.xml"; tpl="$(prop "$S" pageTemplate)"
check "kod 0"                                   '[[ $rc -eq 0 ]]'
check "kopia settings.xml.bak-<czas> = oryginał" 'b=("$X"/settings.xml.bak-*); [[ ${#b[@]} -eq 1 ]] && cmp -s "${b[0]}" "$T/user.orig"'
check "kopia toolbar.ini.bak-<czas>"            'compgen -G "$X/toolbar.ini.bak-*" >/dev/null'
check "stan użytkownika zostaje: lastOpenPath"  '[[ "$(prop "$S" lastOpenPath)" == /home/user/Notes ]]'
check "stan użytkownika zostaje: grubość pisaka, narzędzie, highlighter" '[[ "$(tool "$S" pen size)" == MEDIUM && "$(tool "$S" highlighter color)" == ffffff00 ]] && grep -q "name=\"current\" type=\"string\" value=\"pen\"" "$S"'
check "stan użytkownika zostaje: <data> urządzeń" 'grep -q "Huion Tablet Pen" "$S" && grep -q "name=\"deviceClass\" type=\"int\" value=\"2\"" "$S"'
check "pageTemplate: inne klucze i m1 zostają, f1 podmienione" 'grep -qx "copyLastPageSize=false" <<< "$tpl" && grep -qix "backgroundTypeConfig=m1=-72,f1=$g,af1=$g" <<< "$tpl"'
check "pierwszy raz: lined → graph, Portrait → archenemy" 'grep -qx "backgroundType=graph" <<< "$tpl" && [[ "$(prop "$S" selectedToolbar)" == archenemy ]]'
check "toolbar.ini: własny pasek zostaje, [archenemy] dopisany" 'grep -qx "\[Mine\]" "$X/toolbar.ini" && [[ $(grep -cx "\[archenemy\]" "$X/toolbar.ini") -eq 1 ]]'

echo "== drugi rice (yang) po zmianach użytkownika"
# Użytkownik wybiera inny pasek, ruled zamiast kratki i zmienia pasek archenemy.
python3 - "$S" <<'PY'
import sys, xml.etree.ElementTree as ET
t = ET.parse(sys.argv[1]); r = t.getroot()
for e in r.findall("property"):
    if e.get("name") == "selectedToolbar": e.set("value", "Portrait")
    if e.get("name") == "pageTemplate": e.set("value", e.get("value").replace("backgroundType=graph", "backgroundType=ruled"))
t.write(sys.argv[1], encoding="UTF-8", xml_declaration=True)
PY
sed -i 's/^toolbarTop2=PEN,/toolbarTop2=ERASER,PEN,/' "$X/toolbar.ini"
cp "$X/toolbar.ini" "$T/toolbar.mine"
ln -sfn "$A/rices/yang/archenemy-xournalpp" "$H/.config/archenemy-xournalpp"
look
tpl="$(prop "$S" pageTemplate)"; g="$(lookval yang GRID)"; g="${g#\#}"
check "kod 0"                                   '[[ $rc -eq 0 ]]'
check "themeVariant = forceLight (yang)"        '[[ "$(prop "$S" themeVariant)" == forceLight ]]'
check "papier i kratka z yang"                  'grep -qix "backgroundColor=$(lookval yang PAPER)" <<< "$tpl" && grep -qix "backgroundTypeConfig=m1=-72,f1=$g,af1=$g" <<< "$tpl"'
check "pen = atrament yang"                     '[[ "$(tool "$S" pen color)" == "ff$(ink yang)" ]]'
check "wybór użytkownika zostaje: Portrait i ruled" '[[ "$(prop "$S" selectedToolbar)" == Portrait ]] && grep -qx "backgroundType=ruled" <<< "$tpl"'
check "bez nowych kopii .bak"                   'b=("$X"/settings.xml.bak-*); [[ ${#b[@]} -eq 1 ]]'
check "toolbar.ini bez zmian (pasek już jest, zmiany użytkownika zostają)" 'cmp -s "$X/toolbar.ini" "$T/toolbar.mine"'
check "dowiązanie palety dalej wskazuje stałą ścieżkę (teraz yang)" '[[ "$(head -2 "$X/palettes/archenemy.gpl" | tail -1)" == "Name: archenemy yang" ]]'

echo "== cudzy plik palety i zepsuty settings.xml"
home foreign tron
mkdir -p "$X/palettes"; printf 'GIMP Palette\nName: mine\n0 0 0 Black\n' > "$X/palettes/archenemy.gpl"
look
check "cudza paleta → .bak, nie rm"             'b=("$X"/palettes/archenemy.gpl.bak-*); [[ -f "${b[0]}" ]] && grep -q "Name: mine" "${b[0]}" && [[ -L "$X/palettes/archenemy.gpl" ]]'
home broken tron
mkdir -p "$X"; printf 'to nie jest XML <settings' > "$X/settings.xml"; cp "$X/settings.xml" "$T/broken.orig"
look
check "zepsuty settings.xml: kod 1 i komunikat" '[[ $rc -eq 1 && "$out" == *"not applied"* ]]'
check "zepsuty settings.xml: plik bez zmian, bez znacznika" 'cmp -s "$X/settings.xml" "$T/broken.orig" && [[ ! -e "$A/data/xournalpp-look.dat" ]]'
home wrongroot tron
mkdir -p "$X"; printf '<?xml version="1.0"?>\n<other/>\n' > "$X/settings.xml"
look
check "obcy korzeń XML: kod 1, plik bez zmian" '[[ $rc -eq 1 ]] && grep -q "<other/>" "$X/settings.xml"'

echo "== integracja: lib/switch-rice.sh (tryb tylko linki)"
H="$T/sw"; A="$H/archenemy"; X="$H/.config/xournalpp"
mkdir -p "$A/rices" "$A/scripts/changing-theme-scripts" "$A/config" "$H/.config"
for r in tron white-blue_beta white-blue; do cp -a "$REPO/rices/$r" "$A/rices/"; done
ln -s "$REPO/scripts/changing-theme-scripts/lib" "$A/scripts/changing-theme-scripts/lib"
ln -s "$REPO/scripts/hypr" "$A/scripts/hypr"
ln -s "$REPO/scripts/lib" "$A/scripts/lib"
ln -s "$REPO/scripts/xournalpp" "$A/scripts/xournalpp"
ln -s "$REPO/config/xournalpp" "$A/config/xournalpp"
sw() { out="$(HOME="$H" PATH="$T/bin:$BASE_PATH" RICE_NAME="$1" SWITCH_RICE_LINK_ONLY=1 bash "$A/scripts/changing-theme-scripts/lib/switch-rice.sh" 2>&1)"; rc=$?; }
sw tron
check "Super+T tron: kod 0"                     '[[ $rc -eq 0 ]]'
check "~/.config/archenemy-xournalpp → rices/tron" '[[ "$(readlink -f "$H/.config/archenemy-xournalpp")" == "$(readlink -f "$A/rices/tron/archenemy-xournalpp")" ]]'
check "~/.config/xournalpp NIE jest dowiązaniem do rices/" '[[ -d "$X" && ! -L "$X" ]]'
check "wygląd nałożony (forceDark, pasek archenemy)" '[[ "$(prop "$X/settings.xml" themeVariant)" == forceDark && "$(prop "$X/settings.xml" selectedToolbar)" == archenemy ]]'
check "nic nie zapisane do rices/ (git status czysty w kopii)" '[[ -z "$(find "$A/rices/tron/archenemy-xournalpp" -newer "$A/data/xournalpp-look.dat" -type f)" && $(find "$A/rices/tron/archenemy-xournalpp" -mindepth 1 | wc -l) -eq 2 ]]'
sw white-blue_beta
check "beta (bez wyglądu): link archenemy-xournalpp usunięty, kod 0" '[[ $rc -eq 0 && ! -e "$H/.config/archenemy-xournalpp" && ! -L "$H/.config/archenemy-xournalpp" ]]'
check "beta: stan użytkownika zostaje (settings.xml istnieje)" '[[ -f "$X/settings.xml" ]]'
check "beta: dowiązanie palety wisi → Xournal++ cicho bierze paletę domyślną" '[[ -L "$X/palettes/archenemy.gpl" && ! -e "$X/palettes/archenemy.gpl" ]]'
sw white-blue
check "white-blue: forceLight"                  '[[ "$(prop "$X/settings.xml" themeVariant)" == forceLight ]]'
# Otwarty Xournal++ przy Super+T w trybie tylko linki: komunikat na stdout, kod 0 przełącznika.
MOCK_RUNNING=1 sw tron
check "otwarty Xournal++: przełączenie działa, komunikat, wygląd bez zmian" '[[ $rc -eq 0 && "$out" == *"Xournal++ is open"* && "$(prop "$X/settings.xml" themeVariant)" == forceLight ]]'

echo ""
echo "Wynik: $PASS ✓ / $FAIL ✗"
[[ $FAIL -eq 0 ]]
