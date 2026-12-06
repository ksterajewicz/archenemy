#!/usr/bin/env bash
# =============================================
#   archenemy - scripts/xournalpp/rice-look.sh
#   Wygląd Xournal++ z aktywnego rice'a (XP1, 2026-12-06). Woła go
#   scripts/changing-theme-scripts/lib/switch-rice.sh po podlinkowaniu rice'a
#   (Super+T i install.sh [9]); można też ręcznie: bash rice-look.sh.
#
#   Rice dostarcza TYLKO wygląd: rices/<rice>/archenemy-xournalpp/ (palette.gpl
#   + look.conf) — Super+T linkuje go do ~/.config/archenemy-xournalpp, nazwy,
#   której nikt inny nie używa (jak archenemy-zsh). Folderu ~/.config/xournalpp
#   rice NIGDY nie linkuje: to stan programu (ostatnie pliki, okna, urządzenia,
#   własne paski), który Xournal++ przepisuje przy wyjściu — link zapisywałby
#   go do repo, a zmiana rice'a gubiłaby ustawienia użytkownika.
#   Ten skrypt:
#     1. ~/.config/xournalpp/palettes/archenemy.gpl → dowiązanie do
#        ~/.config/archenemy-xournalpp/palette.gpl (stała ścieżka: po Super+T
#        pisaki zmieniają się same przy następnym starcie programu); cudzy plik
#        o tej nazwie → .bak-<czas>, nigdy rm;
#     2. scala klucze wyglądu w settings.xml i dopisuje pasek „archenemy” do
#        toolbar.ini (lib/xournalpp_look.py — co dokładnie, opisane tam);
#     3. za pierwszym razem (brak data/xournalpp-look.dat) kopia settings.xml
#        i toolbar.ini do .bak-<czas>, pasek „archenemy” wybrany i kratka jako
#        tło nowych stron; potem to wybór użytkownika.
#   Kody wyjścia (kontrakt z lib/switch-rice.sh):
#     0 = nałożone albo nic do zrobienia (brak xournalpp, rice bez wyglądu
#         Xournal++ — np. white-blue_beta: paleta wraca do domyślnej),
#     3 = Xournal++ działa — nic nie zmienione (przy wyjściu przepisałby
#         settings.xml i zgubił zmiany); komunikat na stdout,
#     1 = błąd (plik nie zmieniony); komunikat na stdout.
# =============================================

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
LOOK_DIR="$HOME/.config/archenemy-xournalpp"
XDIR="${XDG_CONFIG_HOME:-$HOME/.config}/xournalpp"   # g_get_user_config_dir() Xournal++
MARK="$REPO/data/xournalpp-look.dat"

command -v xournalpp >/dev/null 2>&1 || exit 0
[[ -f "$LOOK_DIR/palette.gpl" && -f "$LOOK_DIR/look.conf" ]] || exit 0

if pgrep -x xournalpp >/dev/null 2>&1; then
    echo "Xournal++ is open — its page and window colours follow the rice after you close it and switch the rice again (Super+T)."
    exit 3
fi
if ! command -v python3 >/dev/null 2>&1; then
    echo "Xournal++ look not applied: python3 is missing."
    exit 1
fi

stamp="$(date +%Y%m%d_%H%M%S)"
mkdir -p "$XDIR/palettes" || { echo "Xournal++ look not applied: cannot create $XDIR/palettes."; exit 1; }

# 1. Paleta: dowiązanie w katalogu palet użytkownika (okno ustawień Xournal++
#    rozpoznaje tylko palety stamtąd i z katalogu wbudowanego).
pal="$XDIR/palettes/archenemy.gpl"
pal_target="$LOOK_DIR/palette.gpl"
if [[ ! -L "$pal" || "$(readlink "$pal")" != "$pal_target" ]]; then
    if [[ -e "$pal" || -L "$pal" ]]; then
        mv "$pal" "$pal.bak-$stamp" || { echo "Xournal++ look not applied: cannot move $pal aside."; exit 1; }
    fi
    ln -sfn "$pal_target" "$pal" || { echo "Xournal++ look not applied: cannot link $pal."; exit 1; }
fi

# 3. Pierwszy raz: kopie stanu użytkownika, zanim cokolwiek scalimy.
first=()
if [[ ! -f "$MARK" ]]; then
    first=(--first)
    for f in settings.xml toolbar.ini; do
        if [[ -f "$XDIR/$f" ]] && ! cp -p "$XDIR/$f" "$XDIR/$f.bak-$stamp"; then
            echo "Xournal++ look not applied: cannot back up $XDIR/$f."
            exit 1
        fi
    done
fi

# 2. Scalenie kluczy wyglądu i pasek narzędzi.
if ! out="$(python3 "$REPO/scripts/xournalpp/lib/xournalpp_look.py" \
        --look "$LOOK_DIR/look.conf" --palette "$pal_target" --palette-path "$pal" \
        --settings "$XDIR/settings.xml" --toolbar "$XDIR/toolbar.ini" \
        --toolbar-template "$REPO/config/xournalpp/toolbar.ini" "${first[@]}" 2>&1)"; then
    echo "Xournal++ look not applied: ${out:-python3 failed}"
    exit 1
fi
if ((${#first[@]})); then
    mkdir -p "$REPO/data" && printf 'DEFAULTS=1\n' > "$MARK"
fi
echo "$out"
exit 0
