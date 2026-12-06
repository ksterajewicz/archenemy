#!/usr/bin/env bash
# =============================================
#   archenemy - tests/rice-completeness.sh
#   Każdy rice ma komplet WŁASNYCH konfiguracji (polecenie właściciela
#   2026-11-24: „czy przy nowych riceach są zrobione adekwatne do nich
#   odpowiedniki na przykład neovima, ncmpcpp itd”). Luka, którą to łapie:
#   yin i yang weszły bez zsh/ (dziś archenemy-zsh/: colors.zsh,
#   starship.toml), a asia-n-rice
#   brał wygląd MangoHuda z white-blue przez dowiązanie.
#   Dla każdego rices/<rice>/ spoza EXCEPTIONS:
#     - każdy plik z REQUIRED_FILES istnieje (po rozwiązaniu dowiązań) i nie
#       jest pusty; REQUIRED_LINKS to dowiązania do warstwy maszynowej
#       (w gołym checkoucie wiszą z założenia, więc tylko -L);
#     - rofi/themes/ ma co najmniej jeden motyw *.rasi;
#     - zero pustych katalogów i pustych plików w całym rice'u;
#     - plik wyglądu leży w folderze TEGO rice'a: dowiązanie do innego rice'a
#       wolno tylko dla konfiguracji funkcjonalnych z INHERITABLE
#       (usankcjonowane dziedziczenie, jak networkmanager-dmenu);
#     - paleta: tło z alacritty ([colors.primary] background) występuje
#       w nvim/lua/config/colorscheme.lua i w archenemy-zsh/colors.zsh;
#     - żaden rice (także beta) nie ma folderu zsh/: Super+T linkuje folder
#       do ~/.config/<nazwa>, a ~/.config/zsh bywa ZDOTDIR-em użytkownika
#       (R3 2026-11-24: Super+T odkładał go do .bak i powłoka „znikała”);
#     - Xournal++ (XP1 2026-12-06): archenemy-xournalpp/palette.gpl i look.conf
#       w formacie, który czyta Xournal++ 1.3.8 (paleta GIMP bez pustych linii,
#       dokładnie tyle kolorów, ile przycisków COLOR(n) ma pasek
#       config/xournalpp/toolbar.ini), każdy kolor występuje w innym pliku
#       wyglądu TEGO rice'a, pisaki mają kontrast ≥ 3:1 względem papieru,
#       kratka jest widoczna, ale subtelna (1,2–3:1), wariant dark/light
#       zgodny z jasnością papieru; kontrola negatywna na kopiach w pamięci;
#     - żaden rice (także beta) nie ma folderu xournalpp/: Super+T zlinkowałby
#       stan programu (~/.config/xournalpp, który Xournal++ przepisuje) do repo.
#   Jedno źródło listy: REQUIRED_FILES + REQUIRED_LINKS niżej, zgodne
#   z rice'ami referencyjnymi white-blue i tron (test pilnuje, że ich
#   katalogi najwyższego poziomu są dokładnie te z listy — nowy program
#   w referencji bez wpisu tutaj = ✗). Nowy program w rice'ach = wpis tutaj.
#   white-blue_beta to artefakt legacy (tylko bug-fixy, bez nowych funkcji,
#   bez system-theme.conf) — poza testem plików.
#   Funkcje wspólne rodziny rice'ów (od 2026-12-02), w KAŻDYM rice'ie z glob-a:
#     - kliknięcia waybara według jednego standardu (PPM przełącza albo
#       wycisza, LPM otwiera panel modułu) — także w becie, dla modułów,
#       które ma;
#     - timer: bind Super+Shift+T → timer-ctl.sh switch i reguła
#       #custom-timer.break w style.css (beta: bez modułu i bez skrótu).
#     - każdy rice, także beta, wczytuje wspólne mapowanie tabletu.
#   Tylko odczyt repo, bez roota i bez zapisu.
#   Uruchom: bash tests/rice-completeness.sh   (kod 0 = wszystko przeszło)
# =============================================

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RICES="$REPO/rices"
export LC_ALL=C.UTF-8

PASS=0; FAIL=0; SKIP=0
ok()   { PASS=$((PASS + 1)); echo "  ✓ $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  ✗ $1"; }

REFERENCES=(white-blue tron)
EXCEPTIONS=(white-blue_beta)
REQUIRED_FILES=(
    alacritty/alacritty.toml
    alacritty/font.toml
    fastfetch/config.jsonc
    hypr/hyprland.lua
    hypr/hyprlock.conf
    mako/config
    MangoHud/MangoHud.conf
    mpv/mpv.conf
    ncmpcpp/config
    ncmpcpp/bindings
    networkmanager-dmenu/config.ini
    nvim/init.lua
    nvim/lua/config/cmp.lua
    nvim/lua/config/colorscheme.lua
    nvim/lua/config/lazy.lua
    nvim/lua/config/lsp.lua
    nvim/lua/config/options.lua
    nvim/lua/config/telescope.lua
    rofi/config.rasi
    swayosd/style.css
    waybar/config.jsonc
    waybar/style.css
    archenemy-zsh/colors.zsh
    archenemy-zsh/starship.toml
    archenemy-xournalpp/palette.gpl
    archenemy-xournalpp/look.conf
    flux-wall.conf
    system-theme.conf
    preview.png
)
REQUIRED_LINKS=(hypr/hyprpaper.conf)
# Konfiguracje bez własnego wyglądu (kolory daje rofi rice'a albo nie ma
# ich wcale) — wspólne przez commitowane dowiązanie względne.
INHERITABLE=(networkmanager-dmenu ncmpcpp/bindings hypr/hyprpaper.conf)

is_in() { local x="$1"; shift; local y; for y in "$@"; do [[ "$x" == "$y" ]] && return 0; done; return 1; }

# Ścieżka (albo któryś jej przodek w rice'u) z listy INHERITABLE?
inheritable() {
    local rel="$1" i
    for i in "${INHERITABLE[@]}"; do
        [[ "$rel" == "$i" || "$rel" == "$i/"* ]] && return 0
    done
    return 1
}

# Tło terminala rice'a: [colors.primary] background z alacritty.toml.
alacritty_bg() {
    python3 - "$1" <<'PY'
import sys, tomllib
try:
    with open(sys.argv[1], "rb") as f:
        print(tomllib.load(f)["colors"]["primary"]["background"])
except (OSError, KeyError, ValueError):
    pass
PY
}

echo "── lista wymagań zgodna z rice'ami referencyjnymi (${REFERENCES[*]})"
want="$(for p in "${REQUIRED_FILES[@]}" "${REQUIRED_LINKS[@]}"; do echo "${p%%/*}"; done | sort -u)"
for ref in "${REFERENCES[@]}"; do
    have="$(find "$RICES/$ref" -mindepth 1 -maxdepth 1 -printf '%f\n' | sort -u)"
    if [[ "$have" == "$want" ]]; then
        ok "$ref: katalogi i pliki najwyższego poziomu = lista testu"
    else
        fail "$ref: rozjazd z listą testu: $(diff <(echo "$want") <(echo "$have") | grep '^[<>]' | tr '\n' ' ')"
    fi
done

# ~/.config/zsh to częsty ZDOTDIR (.zshrc, historia) — żaden rice, także
# wyjątek z EXCEPTIONS, nie może mieć folderu o tej nazwie (R3, 2026-11-24).
echo "── folder zsh/ w rice'ach (zderzenie z ZDOTDIR=~/.config/zsh)"
zsh_dirs="$(find "$RICES" -mindepth 2 -maxdepth 2 -name zsh -printf '%P ' 2>/dev/null)"
if [[ -z "$zsh_dirs" ]]; then ok "żaden rice nie ma folderu zsh/ (wygląd zsh: archenemy-zsh/)"
else fail "folder zsh/ zabrałby ~/.config/zsh użytkownika: $zsh_dirs"; fi

for dir in "$RICES"/*/; do
    rice="$(basename "$dir")"
    tablet_requires="$(grep -cxF 'require(HOME .. "/archenemy/config/hypr/tablet.lua")' "${dir}hypr/hyprland.lua" 2>/dev/null)"
    if [[ "$tablet_requires" == 1 ]]; then ok "$rice: wczytuje wspólny tablet.lua dokładnie raz"
    else fail "$rice: brakuje pojedynczego require wspólnego tablet.lua"; fi
    is_in "$rice" "${EXCEPTIONS[@]}" && { echo "── $rice: wyjątek (beta), pominięty"; continue; }
    echo "── $rice"
    real_rice="$(readlink -f "$dir")"

    missing=() empty=() foreign=()
    for rel in "${REQUIRED_FILES[@]}"; do
        p="$dir$rel"
        if [[ ! -f "$p" ]]; then missing+=("$rel"); continue; fi
        [[ -s "$p" ]] || empty+=("$rel")
        real="$(readlink -f "$p")"
        if [[ "$real" != "$real_rice/"* ]] && ! inheritable "$rel"; then
            foreign+=("$rel → ${real#"$RICES/"}")
        fi
    done
    for rel in "${REQUIRED_LINKS[@]}"; do
        [[ -L "$dir$rel" ]] || missing+=("$rel (dowiązanie)")
    done
    themes=("$dir"rofi/themes/*.rasi)
    [[ -f "${themes[0]}" ]] || missing+=("rofi/themes/*.rasi")

    if (( ${#missing[@]} == 0 )); then ok "$rice: komplet plików"
    else fail "$rice: brak: ${missing[*]}"; fi
    if (( ${#empty[@]} == 0 )); then ok "$rice: wymagane pliki niepuste"
    else fail "$rice: puste: ${empty[*]}"; fi
    if (( ${#foreign[@]} == 0 )); then ok "$rice: wygląd we własnym folderze (dziedziczone tylko: ${INHERITABLE[*]})"
    else fail "$rice: wygląd z innego rice'a: ${foreign[*]}"; fi

    # Puste katalogi i pliki w całym rice'u (także za dowiązaniami).
    holes="$(find -L "$dir" -mindepth 1 \( -type d -o -type f \) -empty -printf '%P\n' 2>/dev/null | sort)"
    if [[ -z "$holes" ]]; then ok "$rice: zero pustych katalogów i plików"
    else fail "$rice: puste: $(echo "$holes" | tr '\n' ' ')"; fi

    bg="$(alacritty_bg "$dir/alacritty/alacritty.toml")"
    if [[ ! "$bg" =~ ^#[0-9A-Fa-f]{6}$ ]]; then
        fail "$rice: alacritty bez [colors.primary] background w formacie #RRGGBB (jest: '$bg')"
        continue
    fi
    for rel in nvim/lua/config/colorscheme.lua archenemy-zsh/colors.zsh; do
        if [[ -f "$dir$rel" ]] && grep -qiF -- "$bg" "$dir$rel"; then ok "$rice: $rel używa tła rice'a $bg"
        else fail "$rice: $rel nie zawiera tła rice'a $bg (paleta z innego rice'a albo brak pliku)"; fi
    done
done

# ~/.config/xournalpp to stan programu, który Xournal++ przepisuje przy
# wyjściu — rice dostarcza tylko archenemy-xournalpp/ (XP1, 2026-12-06).
echo "── folder xournalpp/ w rice'ach (stan programu nie może iść do repo)"
xpp_dirs="$(find "$RICES" -mindepth 2 -maxdepth 2 -name xournalpp -printf '%P ' 2>/dev/null)"
if [[ -z "$xpp_dirs" ]]; then ok "żaden rice nie ma folderu xournalpp/ (wygląd: archenemy-xournalpp/)"
else fail "folder xournalpp/ podlinkowałby stan Xournal++ do repo: $xpp_dirs"; fi

# Wygląd Xournal++ (XP1): format, pochodzenie kolorów z TEGO rice'a, kontrast,
# wariant; kontrola negatywna na kopiach w pamięci.
echo "── Xournal++: paleta i wygląd z palety rice'a"
xpp_out=$(python3 - "$REPO" "${EXCEPTIONS[*]}" <<'PY'
import os, re, sys
repo, beta = sys.argv[1], sys.argv[2].split()
HEX = re.compile(r"^#[0-9A-Fa-f]{6}$")
toolbar = open(f"{repo}/config/xournalpp/toolbar.ini", encoding="utf-8").read()
n_buttons = len(set(re.findall(r"COLOR\((\d+)\)", toolbar)))

def lum(h):
    c = [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    c = [x / 12.92 if x <= 0.03928 else ((x + 0.055) / 1.055) ** 2.4 for x in c]
    return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]

def contrast(a, b):
    la, lb = sorted([lum(a), lum(b)], reverse=True)
    return (la + 0.05) / (lb + 0.05)

def parse_palette(text):
    """Reguły parsera Xournal++ 1.3.8 (ColorPalette.cpp): 1. linia „GIMP Palette”,
    potem komentarz „#…”, nagłówek „Klucz: wartość” albo „R G B nazwa” (0–255);
    pustej linii nie ma (parser czyta line.front() przed sprawdzeniem pustej)."""
    lines = text.split("\n")
    if lines and lines[-1] == "":
        lines.pop()
    if not lines or lines[0].strip() != "GIMP Palette":
        return None, "1. linia to nie „GIMP Palette”"
    colors = []
    for n, ln in enumerate(lines[1:], 2):
        if ln == "":
            return None, f"pusta linia {n}"
        if ln.startswith("#"):
            continue
        m = re.match(r"^\s*(\d+)\s+(\d+)\s+(\d+)\s+\S", ln)
        if m:
            rgb = [int(x) for x in m.groups()]
            if max(rgb) > 255:
                return None, f"linia {n}: wartość > 255"
            colors.append("%02X%02X%02X" % tuple(rgb))
            continue
        if re.match(r"^[A-Za-z]+:\s*\S", ln):
            continue
        return None, f"linia {n} nieczytelna dla Xournal++"
    return colors, ""

def parse_look(text):
    look = {}
    for ln in text.splitlines():
        if not ln.strip() or ln.lstrip().startswith("#"):
            continue
        k, sep, v = ln.partition("=")
        if not sep or k in look:
            return None, f"zła albo powtórzona linia: {ln}"
        look[k] = v
    if set(look) != {"THEME", "PAPER", "GRID", "WORKSPACE", "ACCENT"}:
        return None, f"klucze {sorted(look)} ≠ THEME PAPER GRID WORKSPACE ACCENT"
    if look["THEME"] not in ("dark", "light"):
        return None, "THEME ≠ dark|light"
    for k in ("PAPER", "GRID", "WORKSPACE", "ACCENT"):
        if not HEX.match(look[k]):
            return None, f"{k} ≠ #RRGGBB"
        look[k] = look[k][1:].upper()
    return look, ""

def rice_text(rice):
    """Teksty innych plików wyglądu rice'a (bez archenemy-xournalpp i obrazów)."""
    out = []
    base = f"{repo}/rices/{rice}"
    for root, dirs, files in os.walk(base, followlinks=True):
        dirs[:] = [d for d in dirs if d != "archenemy-xournalpp"]
        for f in files:
            if f.endswith((".png", ".jpg", ".svg")):
                continue
            try:
                out.append(open(os.path.join(root, f), encoding="utf-8").read().upper())
            except (OSError, UnicodeDecodeError):
                pass
    return "\n".join(out)

def problems(palette_text, look_text, corpus):
    colors, err = parse_palette(palette_text)
    if colors is None:
        return [f"palette.gpl: {err}"]
    look, err = parse_look(look_text)
    if look is None:
        return [f"look.conf: {err}"]
    bad = []
    if len(colors) != n_buttons:
        bad.append(f"palette.gpl ma {len(colors)} kolorów, pasek {n_buttons} przycisków COLOR(n)")
    if len(set(colors)) != len(colors):
        bad.append("powtórzony kolor pisaka")
    for c in colors + [look[k] for k in ("PAPER", "GRID", "WORKSPACE", "ACCENT")]:
        if c not in corpus:
            bad.append(f"#{c} nie występuje w innych plikach wyglądu tego rice'a")
    paper = look["PAPER"]
    low = [f"#{c} {contrast(c, paper):.1f}" for c in colors if contrast(c, paper) < 3.0]
    if low:
        bad.append("pisaki z kontrastem < 3:1 do papieru #" + paper + ": " + ", ".join(low))
    g = contrast(look["GRID"], paper)
    if not 1.2 <= g <= 3.0:
        bad.append(f"kratka #{look['GRID']} ma kontrast {g:.2f} do papieru (ma być 1,2–3)")
    if look["WORKSPACE"] == paper:
        bad.append("WORKSPACE = PAPER (strona nie odcina się od tła)")
    want = "dark" if lum(paper) < 0.18 else "light"
    if look["THEME"] != want:
        bad.append(f"THEME={look['THEME']}, a papier #{paper} jest {'ciemny' if want == 'dark' else 'jasny'}")
    return bad

rices = sorted(d for d in os.listdir(f"{repo}/rices")
               if d not in beta and os.path.isdir(f"{repo}/rices/{d}"))
for rice in rices:
    d = f"{repo}/rices/{rice}/archenemy-xournalpp"
    try:
        pal = open(f"{d}/palette.gpl", encoding="utf-8").read()
        lk = open(f"{d}/look.conf", encoding="utf-8").read()
    except OSError as e:
        print(f"FAIL {rice}: Xournal++: {e.strerror}: {e.filename}")
        continue
    bad = problems(pal, lk, rice_text(rice))
    print(("ok" if not bad else "FAIL") + f" {rice}: Xournal++ — {n_buttons} pisaków z palety rice'a, kontrast, kratka, wariant"
          + ("" if not bad else ": " + "; ".join(bad)))

# Kontrola negatywna na kopiach pierwszego rice'a w pamięci.
base = rices[0]
d = f"{repo}/rices/{base}/archenemy-xournalpp"
pal = open(f"{d}/palette.gpl", encoding="utf-8").read()
lk = open(f"{d}/look.conf", encoding="utf-8").read()
corpus = rice_text(base)
look0, _ = parse_look(lk)
paper = look0["PAPER"]
ink = parse_palette(pal)[0][0]
ink_line = "%3d %3d %3d" % tuple(int(ink[i:i + 2], 16) for i in (0, 2, 4))
paper_line = "%3d %3d %3d" % tuple(int(paper[i:i + 2], 16) for i in (0, 2, 4))
mutants = [
    (pal.replace("\n", "\n\n", 1), lk),                                   # pusta linia
    (pal.replace(ink_line, paper_line, 1), lk),                          # pisak = papier
    (pal.replace(ink_line, "  1   2   3", 1), lk),                       # kolor spoza rice'a
    (pal.replace("GIMP Palette", "Palette", 1), lk),                     # zły nagłówek
    (pal, lk.replace("THEME=dark", "THEME=x").replace("THEME=light", "THEME=dark").replace("THEME=x", "THEME=light")),
    (pal, lk.replace(f"GRID=#{look0['GRID']}", f"GRID=#{paper}")),       # niewidoczna kratka
]
caught = [bool(problems(p, l, corpus)) for p, l in mutants]
clean = not problems(pal, lk, corpus)
print(("ok" if all(caught) and clean else "FAIL")
      + f" kontrola negatywna Xournal++ ({base}): pusta linia, pisak = papier, kolor spoza rice'a, zły nagłówek, odwrócony wariant, niewidoczna kratka = ✗ ({sum(caught)}/{len(caught)})")
PY
) || xpp_out="FAIL sprawdzenie wyglądu Xournal++ nie wykonało się (python3)"
while IFS= read -r line; do
    case "$line" in
        ok\ *) ok "${line#ok }" ;;
        *) fail "${line#FAIL }" ;;
    esac
done <<< "$xpp_out"

# Standard kliknięć paska (decyzja właściciela 2026-12-02): PPM przełącza albo
# wycisza, LPM otwiera panel modułu; moduł bez panelu (DND) nie ma LPM. Timer
# jest świadomym wyjątkiem (LPM start/pauza, PPM reset). Sprawdzany jest KAŻDY
# rice z glob-a, także beta — dla modułów, które ma; rice parytetu musi mieć
# wszystkie moduły z listy, więc brak modułu albo stare kliknięcie w jednym
# rice'ie = ✗. Komenda zaczynająca się od ~/archenemy/ musi wskazywać istniejący
# plik repo. Kontrola negatywna: trzy zepsute kopie configu (w pamięci).
echo "── kliknięcia waybara: PPM przełącza/wycisza, LPM otwiera panel"
clicks_out=$(python3 - "$REPO" "${EXCEPTIONS[*]}" <<'PY'
import copy, json, os, re, sys
repo, beta = sys.argv[1], sys.argv[2].split()
W = "~/archenemy/scripts/waybar/"
MUTE_SINK = "wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"
# moduł: (LPM = on-click, PPM = on-click-right); None = bez akcji
STANDARD = {
    "custom/profileswitcher": (W + "profile-panel.sh", W + "profile-switch.sh; pkill -RTMIN+8 waybar"),
    "custom/micmute": (W + "micmute.sh open", "wpctl set-mute @DEFAULT_AUDIO_SOURCE@ toggle; pkill -RTMIN+9 waybar"),
    "custom/volumebar": ("pavucontrol", MUTE_SINK),
    "pulseaudio": ("command -v pavucontrol >/dev/null && pavucontrol", MUTE_SINK),
    "custom/bluetooth": (W + "bluetooth.sh open", W + "bluetooth.sh toggle"),
    "custom/dnd": (None, W + "dnd.sh toggle"),
    "custom/timer": (W + "timer-ctl.sh toggle", W + "timer-ctl.sh reset"),
}
REQUIRED_PARITY = ["custom/profileswitcher", "custom/micmute", "custom/volumebar",
                   "custom/bluetooth", "custom/dnd", "custom/timer"]
REQUIRED_BETA = ["custom/profileswitcher", "custom/micmute", "pulseaudio"]

def load(rice):
    text = open(f"{repo}/rices/{rice}/waybar/config.jsonc", encoding="utf-8").read()
    return json.loads(re.sub(r"(?m)^\s*//.*$", "", text))

def problems(cfg, required):
    bad = []
    bar = [m for side in ("modules-left", "modules-center", "modules-right") for m in cfg.get(side, [])]
    for name in required:
        if name not in bar or not isinstance(cfg.get(name), dict):
            bad.append(f"brak modułu {name}")
    for name, want in STANDARD.items():
        module = cfg.get(name)
        if not isinstance(module, dict):
            continue
        for key, label, value in (("on-click", "LPM", want[0]), ("on-click-right", "PPM", want[1])):
            if module.get(key) != value:
                bad.append(f"{name}: {label} ({key}) = {module.get(key)!r}, ma być {value!r}")
            command = module.get(key)
            if isinstance(command, str) and command.startswith("~/archenemy/"):
                path = os.path.join(repo, command.split()[0].rstrip(";")[len("~/archenemy/"):])
                if not (os.path.isfile(path) and os.access(path, os.X_OK)):
                    bad.append(f"{name}: {key} woła nieistniejący albo niewykonywalny {command.split()[0]}")
    return bad

rices = sorted(d for d in os.listdir(f"{repo}/rices") if os.path.isfile(f"{repo}/rices/{d}/waybar/config.jsonc"))
for rice in rices:
    bad = problems(load(rice), REQUIRED_BETA if rice in beta else REQUIRED_PARITY)
    print(("ok" if not bad else "FAIL") + f" {rice}: kliknięcia według standardu" + ("" if not bad else ": " + "; ".join(bad)))

# Kontrola negatywna na kopii pierwszego rice'a parytetu: dawny układ (profil
# pod LPM), DND pod LPM, moduł zdjęty z paska — każda musi dać naruszenie.
base = next(r for r in rices if r not in beta)
old_profile = copy.deepcopy(load(base))
old_profile["custom/profileswitcher"]["on-click"] = STANDARD["custom/profileswitcher"][1]
del old_profile["custom/profileswitcher"]["on-click-right"]
old_dnd = copy.deepcopy(load(base))
old_dnd["custom/dnd"]["on-click"] = old_dnd["custom/dnd"].pop("on-click-right")
no_mic = copy.deepcopy(load(base))
no_mic["modules-right"].remove("custom/micmute")
caught = [bool(problems(c, REQUIRED_PARITY)) for c in (old_profile, old_dnd, no_mic)]
clean = not problems(load(base), REQUIRED_PARITY)
print(("ok" if all(caught) and clean else "FAIL")
      + f" kontrola negatywna ({base}): profil pod LPM, DND pod LPM i brak modułu mikrofonu = ✗ ({sum(caught)}/3)")
PY
) || clicks_out="FAIL sprawdzenie kliknięć nie wykonało się (python3)"
while IFS= read -r line; do
    case "$line" in
        ok\ *) ok "${line#ok }" ;;
        *)     fail "${line#FAIL }" ;;
    esac
done <<< "$clicks_out"

# Timer z dwiema turami (decyzja właściciela 2026-12-02): Super+Shift+T woła
# timer-ctl.sh switch — ten sam bind w każdym rice'ie z modułem custom/timer —
# a turę przerwy widać po klasie .break w style.css tego rice'a (timer.sh
# dodaje ją do JSON-a). Beta nie ma modułu timera, więc i skrótu (zamrożona).
echo "── timer: Super+Shift+T i klasa tury przerwy (.break)"
TIMER_BIND='hl.bind(mainMod .. " + SHIFT + T", hl.dsp.exec_cmd("~/archenemy/scripts/waybar/timer-ctl.sh switch"))'
# Reguła #custom-timer.break z co najmniej jedną właściwością.
break_rule() {
    python3 - "$1" <<'PY'
import re, sys
try:
    css = open(sys.argv[1], encoding="utf-8").read()
except OSError:
    sys.exit(1)
css = re.sub(r"/\*.*?\*/", "", css, flags=re.S)
rule = re.search(r"#custom-timer\.break\s*\{([^}]*)\}", css)
sys.exit(0 if rule and re.search(r"[a-z-]+\s*:\s*[^;]+;", rule.group(1)) else 1)
PY
}
for dir in "$RICES"/*/; do
    rice="$(basename "$dir")"
    lua="${dir}hypr/hyprland.lua"
    if is_in "$rice" "${EXCEPTIONS[@]}"; then
        if grep -q 'timer-ctl.sh' "$lua" 2>/dev/null; then fail "$rice: zamrożona beta dostała skrót timera"
        else ok "$rice: bez skrótu timera (beta zamrożona, bez modułu)"; fi
        continue
    fi
    binds="$(grep -cxF -- "$TIMER_BIND" "$lua" 2>/dev/null)"
    combos="$(grep -c '^hl\.bind(mainMod \.\. " + SHIFT + T"' "$lua" 2>/dev/null)"
    if [[ "$binds" == 1 && "$combos" == 1 ]]; then ok "$rice: Super+Shift+T → timer-ctl.sh switch (jeden bind)"
    else fail "$rice: Super+Shift+T: bindów z timer-ctl.sh switch $binds, wszystkich na tę kombinację $combos (ma być 1 i 1)"; fi
    if break_rule "${dir}waybar/style.css"; then ok "$rice: style.css ma regułę #custom-timer.break"
    else fail "$rice: brak reguły #custom-timer.break w waybar/style.css (tura przerwy bez wyróżnienia)"; fi
done
# Kontrola negatywna: inna komenda pod tą kombinacją i pusta reguła nie przechodzą.
wrong="$(printf '%s\n' 'hl.bind(mainMod .. " + SHIFT + T", hl.dsp.exec_cmd("~/archenemy/scripts/waybar/timer-ctl.sh toggle"))' | grep -cxF -- "$TIMER_BIND")"
if [[ "$wrong" == 0 ]] && ! break_rule <(printf '#custom-timer.break {\n}\n') && ! break_rule <(printf '/* #custom-timer.break { color: red; } */\n#custom-timer { color: red; }\n') \
    && break_rule <(printf '#custom-timer.break {\n    border-color: rgba(1, 2, 3, 0.5);\n}\n'); then
    ok "kontrola negatywna: inna komenda, pusta reguła i reguła w komentarzu = ✗"
else
    fail "kontrola negatywna strażnika timera nie działa"
fi

echo ""
echo "Wynik: $PASS ✓ / $FAIL ✗ / $SKIP skip"
(( FAIL == 0 ))
