#!/usr/bin/env bash
# =============================================
#   archenemy - tests/clipboard-secrets.sh
#   Heurystyka „wpis schowka wygląda jak hasło albo tajny klucz”
#   (scripts/rofi/lib/clipboard-secrets.sh, decyzja właściciela 2026-12-02,
#   wariant A) na tabeli przykładów: co menu Super+C maskuje, a co pokazuje.
#   Przykłady to jednoliniowe podglądy, jakie daje `cliphist list`.
#   - „ukryte”: hasła z trzech rodzajów znaków, znane przedrostki tokenów
#     (także w środku wpisu i w uciętym podglądzie), nagłówek klucza PEM;
#   - „jawne”: zwykłe słowa, liczby, daty, adresy URL, ścieżki i nazwy plików,
#     e-maile, hashe commitów, nazwy techniczne (gałęzie, pakiety, wersje,
#     złącza monitorów), host:port, kolory;
#   - znane granice heurystyki, zapisane jako bieżące zachowanie.
#   Tokeny i klucze są SKŁADANE W CZASIE BIEGU z kawałków: ten plik nie może
#   zawierać niczego, co tests/secrets.sh albo gitleaks uzna za sekret.
#   Bez procesów na ocenę wpisu (menu ocenia do 750 wpisów przy każdym
#   otwarciu) — sprawdzane różnicą numerów PID.
#   Tylko odczyt repo, bez zapisu.
#   Uruchom: bash tests/clipboard-secrets.sh   (kod 0 = wszystko przeszło)
# =============================================

# shellcheck disable=SC2016,SC2088  # przykłady to dosłowne dane (znak dolara, tylda), nie kod
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export LC_ALL=C.UTF-8

PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); echo "  ✓ $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  ✗ $1"; }

# shellcheck source=scripts/rofi/lib/clipboard-secrets.sh
source "$REPO/scripts/rofi/lib/clipboard-secrets.sh"

masked() { if clipboard_looks_secret "$1"; then ok "ukryte: $2"; else fail "JAWNE, a ma być ukryte: $2 [$1]"; fi; }
shown()  { if clipboard_looks_secret "$1"; then fail "UKRYTE, a ma być jawne: $2 [$1]"; else ok "jawne: $2"; fi; }
# rep <znak> <ile> — wypełniacz tokenów składanych w czasie biegu.
rep() { local out=""; local i; for (( i = 0; i < $2; i++ )); do out+="$1"; done; printf '%s' "$out"; }

echo "== hasła: jedno słowo, 8–64 znaki, trzy z czterech rodzajów znaków"
masked 'x7F#kP2mQ9'                     "losowe z symbolem"
masked 'Tr0ub4dor&3'                    "wielkie, małe, cyfry, symbol"
masked 'Summer2024!'                    "słowo, rok i wykrzyknik"
masked 'hunter2!'                       "małe, cyfra, symbol (8 znaków)"
masked 'aB3$xY9z'                       "dokładnie 8 znaków"
masked 'Correct-Horse-9'                "wielkie, małe i cyfra z łącznikami"
masked 'Ala_ma_kota1'                   "wielkie, małe i cyfra z podkreśleniami"
masked 'Zażółć1Gęślą!'                  "polskie litery"
masked 'mJ8k/2Lx+Qn7=='                 "base64 z + i ="
masked 'user:Passw0rd'                  "para login:hasło"
masked "$(rep aB3 21)x"                 "64 znaki"
masked 'P@ssw0rd.Com1'                  "nie e-mail: końcówka z cyfrą"
masked 'Passw0rd.Ab1'                   "nie nazwa pliku: rozszerzenie z wielką literą"
masked 'Summer.2024'                    "nie nazwa pliku: rozszerzenie z samych cyfr"

echo "== znane przedrostki kluczy i tokenów (składane z kawałków)"
J="ey""J"
jwt="${J}$(rep a 20).${J}$(rep b 30).$(rep c 30)"
masked "gh""p_$(rep a 36)"                         "token GitHuba (ghp_)"
masked "gh""s_$(rep a 36)"                         "token GitHuba (ghs_)"
masked "github""_pat_$(rep b 22)_$(rep c 59)"       "token GitHuba (github_pat_)"
masked "glpat""-$(rep d 20)"                       "token GitLaba"
masked "sk""-proj-$(rep e 24)9$(rep f 30)"          "klucz sk-proj- (długi, ucięty podgląd też)"
masked "sk""-ant-api03-$(rep g 20)7"                "klucz sk-ant-"
masked "sk""_live_$(rep h 24)"                     "klucz Stripe (sk_live_)"
masked "xox""b-1234567890-$(rep i 12)"             "token Slacka"
masked "AKIA""IOSFODNN7EXAMPLE"                    "klucz dostępu AWS"
masked "AIza""$(rep k 35)"                         "klucz Google API"
masked "$jwt"                                      "JWT (dwie kropki)"
masked "${J}$(rep a 40).${J}$(rep b 55)…"           "JWT ucięty przez cliphist (jedna kropka, drugi segment eyJ)"
masked "${J}$(rep a 20)..$(rep o 12).$(rep p 12)"   "JWE (pusty segment)"
masked "-----BEGIN ""OPENSSH PRIVATE KEY----- b3BlbnNzaC1rZXk…" "klucz prywatny PEM (podgląd w jednej linii)"
masked "-----BEGIN ""PRIVATE KEY----- MIIEvQIBADAN…" "klucz prywatny PKCS#8"
masked "OPENAI_API_KEY=""sk""-proj-$(rep e 24)9$(rep f 30)" "token w środku wpisu (przypisanie)"
masked "Authorization: Bearer $jwt"                "token w środku wpisu ze spacjami"
masked "export GH_TOKEN=\"gh""p_$(rep a 36)\""     "token w cudzysłowie"

echo "== jawne: zwykłe słowa i liczby"
shown 'hello'                           "krótkie słowo"
shown 'password'                        "jedno słowo małymi literami"
shown 'Kowalski'                        "nazwisko"
shown 'Hello-World'                     "dwa słowa z łącznikiem"
shown 'North_America'                   "dwa słowa z podkreśleniem"
shown 'kebab-case-name'                 "nazwa z łącznikami"
shown 'snake_case_2'                    "nazwa z cyfrą"
shown 'WIELKIE_LITERY_1'                "stała"
shown 'to jest zwykłe zdanie z Liczbą 1!' "zdanie ze spacjami"
shown 'my Passw0rd! here'               "hasło w zdaniu (reguła dotyczy jednego słowa)"
shown '1234567890'                      "liczba"
shown '3.14159265'                      "ułamek"
shown '+48123456789'                    "numer telefonu"
shown '1,234,567.89'                    "kwota"
shown '[[ binary data 2 MiB png 1920x1080 ]]' "etykieta obrazu cliphist"

echo "== jawne: daty i godziny"
shown '2026-12-02'                      "data ISO"
shown '02.12.2026'                      "data z kropkami"
shown '2026-12-02T12:43:03'             "data i godzina ISO"
shown '2026-12-02T12:43:03+01:00'       "data ze strefą"
shown '2026-12-02T12:43:03.123Z'        "data z milisekundami"
shown '2026-12-02_12-43-03'             "znacznik czasu w nazwie"
shown '12:43:03'                        "godzina"
shown '02-Dec-2026'                     "data z nazwą miesiąca"

echo "== jawne: adresy URL, e-maile, ścieżki i nazwy plików"
shown 'https://example.com/Path?x=1&y=Ab2'      "URL https"
shown 'http://localhost:3000/Api2'              "URL lokalny"
shown 'ftp://User1:Pass2@host/x'                "URL z danymi logowania (URL to URL)"
shown 'www.Example2.com'                        "adres www"
shown 'mailto:Jan.Kowalski2@example.com'        "mailto"
shown 'Jan.Kowalski2@Example.com'               "e-mail"
shown '/home/user/Dokumenty/Raport2.pdf'        "ścieżka bezwzględna"
shown '~/archenemy/scripts/waybar/Timer2.sh'    "ścieżka od katalogu domowego"
shown './Build2/out'                            "ścieżka względna z kropką"
shown 'src/Components/App2.tsx'                 "ścieżka względna"
shown 'agent/waybar-timer-2026-12-02'           "nazwa gałęzi"
shown '$HOME/.config/Hypr2'                     "ścieżka ze zmienną"
shown 'C:\Users\Jan2\Desktop'                   "ścieżka Windows"
shown 'README.md'                               "nazwa pliku"
shown 'ZLECENIE.md'                             "nazwa pliku wielkimi literami"
shown 'IMG_20261202.jpg'                        "zdjęcie"
shown 'Faktura-12.pdf'                          "dokument"
shown 'Archive2.tar.gz'                         "archiwum"

echo "== jawne: hashe i nazwy techniczne"
shown '9e8997a'                                 "hash commita, 7 znaków"
shown '4dd457a1b2c3'                            "hash commita, 12 znaków"
shown '9e8997a0d6d66162c9b82bab1be6aece5921321f' "pełny hash commita"
shown "$(rep 0a1b 16)"                          "sha256 szesnastkowo (64 znaki)"
shown '123e4567-e89b-12d3-a456-426614174000'    "UUID"
shown 'rog-control-center'                      "nazwa pakietu"
shown 'python3.12-venv'                         "pakiet z wersją"
shown 'hyprland-0.57.1'                         "program z wersją"
shown 'v1.2.3-rc1'                              "wersja"
shown 'waybar-timer-2026-12-02'                 "nazwa z datą"
shown 'HDMI-A-1'                                "złącze monitora"
shown 'localhost:3000'                          "host i port"
shown '192.168.1.10:8080'                       "adres IP i port"
shown '#ff00aa'                                 "kolor"
shown '#1A2b3C4d'                               "kolor z alfą"

echo "== jawne: zapisy o stałej budowie (adresy, liczby, kod, skróty, tryby ekranu)"
shown '00:1A:2B:3C:4D:5E'                       "adres MAC"
shown 'fe80::1ff:fe23:4567:890a'                "adres IPv6"
shown '0xDEADBEEF'                              "liczba szesnastkowa"
shown '${XDG_RUNTIME_DIR:-/tmp}'                "rozwinięcie zmiennej powłoki"
shown '${HOME}2/Pliki'                          "zmienna w klamrach z dalszym tekstem"
shown '$(nproc)Rdzeni1'                         "podstawienie polecenia"
shown 'rgba(255,255,255,0.38)'                  "wartość CSS"
shown 'hl.dsp.exec_cmd(Menu1)'                  "wywołanie funkcji"
shown 'printf("%d\n",x);'                       "wywołanie ze średnikiem"
shown 'Ctrl+Shift+V'                            "skrót klawiszowy"
shown 'SUPER+SHIFT+t1'                          "skrót wielkimi literami"
shown '1920x1080@60'                            "tryb ekranu"
shown '3840x2160@143.99Hz'                      "tryb ekranu z ułamkiem"
masked 'Summer+2024'                            "słowo+rok to nie skrót klawiszowy"
masked 'P4ss(w0rd)x'                            "nawiasy w środku to nie wywołanie funkcji"
masked '$ecretAb12'                             "dolar bez klamry ani nawiasu"
masked '0xDEADBEEFg!'                           "0x z czymś więcej niż cyfry szesnastkowe"
masked 'Ab:12:xyZ9'                             "dwukropki, ale nie same cyfry szesnastkowe"

echo "== jawne: za krótkie, za długie i podobne do tokenów"
shown 'aB3$xY9'                         "7 znaków"
shown "$(rep aB3 21)xy"                 "65 znaków"
shown 'sk-learn'                        "sk- bez klucza"
shown "sk""-$(rep z 30)"                "sk- bez cyfry (słowa z łącznikami)"
shown 'task-management-system-design-doc' "sk- w środku słowa"
shown 'ghp_short'                       "ghp_ za krótkie"
shown 'AKIA'                            "samo AKIA"
shown "AKIA""IOSFODNN7EXAMPLEXX"        "AKIA + 18 znaków (to nie klucz AWS)"
shown "${J}short.x"                     "eyJ za krótkie"
shown '-----BEGIN CERTIFICATE----- MIID…' "certyfikat (publiczny)"
shown "-----BEGIN ""PGP PUBLIC KEY BLOCK----- mQEN…" "klucz publiczny"

echo "== znane granice (bieżące zachowanie, nie obietnica)"
shown 'qwerty-2024'                     "małe litery, cyfry i separator: jawne"
shown 'aB3x/Yz9Q/kLm2'                  "hasło z ukośnikami wygląda jak ścieżka: jawne"
shown 'MyPass1.go'                      "hasło z końcówką jak rozszerzenie pliku: jawne"
shown 'admin:12345'                     "login:cyfry wygląda jak host:port: jawne"
masked 'iPhone15Pro'                    "nazwa z trzech rodzajów znaków: ukryta"
masked 'getUserById2'                   "identyfikator z cyfrą: ukryty"
masked 'LC_ALL=C.UTF-8x'                "przypisanie z trzech rodzajów znaków: ukryte"

echo "== separatory jako symbole (CLIP_SECRET_WEAK_SYMBOLS='')"
weak_off() ( CLIP_SECRET_WEAK_SYMBOLS=''; clipboard_looks_secret "$1" )
if weak_off 'qwerty-2024' && weak_off 'python3.12-venv' && ! weak_off 'README.md' && ! weak_off '2026-12-02'; then
    ok "pusta lista: qwerty-2024 i python3.12-venv ukryte, plik i data dalej jawne"
else
    fail "pusta lista separatorów nie działa jak dosłowna reguła"
fi

echo "== etykieta zastępcza"
clipboard_mask_label 'x7F#kP2mQ9'
if [[ "$REPLY" == '•••••••• (10 characters)' ]]; then ok "•••••••• (N characters)"; else fail "etykieta: [$REPLY]"; fi
clipboard_mask_label 'Zażółć1Gęślą!'
if [[ "$REPLY" == '•••••••• (13 characters)' ]]; then ok "długość w znakach, nie w bajtach"; else fail "etykieta UTF-8: [$REPLY]"; fi
clipboard_mask_label "$(rep a 100)…"
if [[ "$REPLY" == '•••••••• (100+ characters)' ]]; then ok "podgląd ucięty przez cliphist: N+"; else fail "etykieta uciętego: [$REPLY]"; fi
clipboard_mask_label "$(rep a 120)"
if [[ "$REPLY" == '•••••••• (120+ characters)' ]]; then ok "podgląd ucięty limitem menu: N+"; else fail "etykieta przy limicie: [$REPLY]"; fi
if [[ "$REPLY" != *aaa* ]]; then ok "etykieta nie zawiera treści wpisu"; else fail "etykieta zdradza treść"; fi

echo "== locale C: bez błędów, przykłady ASCII bez zmian"
c_locale() ( export LC_ALL=C; clipboard_looks_secret 'x7F#kP2mQ9' && ! clipboard_looks_secret 'README.md' \
    && ! clipboard_looks_secret 'zwykły tekst ze spacjami' && clipboard_looks_secret "gh""p_$(rep a 36)" )
err="$(c_locale 2>&1)"; rc=$?
if (( rc == 0 )); then ok "LC_ALL=C: te same wyniki"; else fail "LC_ALL=C zmienia wynik"; fi
if [[ -z "$err" ]]; then ok "LC_ALL=C: nic na stderr"; else fail "LC_ALL=C: ${err:0:200}"; fi

echo "== bez procesu na wpis"
# Różnica numerów PID wokół 750 ocen, najlepszy z trzech biegów (inne procesy
# systemu też biorą PID-y). Ocena to same polecenia wbudowane basha.
pid_probe() { bash -c 'echo $$'; }
best=""
for _ in 1 2 3; do
    before=$(pid_probe)
    for (( i = 0; i < 750; i++ )); do
        clipboard_looks_secret "clipboard entry number $i with some ordinary text" || :
        clipboard_looks_secret "Passw0rd!$i" || :
    done
    after=$(pid_probe)
    delta=$(( after - before ))
    (( delta > 0 )) || continue
    [[ -n "$best" ]] && (( best <= delta )) || best=$delta
done
if [[ -n "$best" ]] && (( best < 200 )); then ok "1500 ocen: ${best} nowych PID-ów w najlepszym z 3 biegów (limit 200)"
else fail "ocena wpisu uruchamia procesy: ${best:-?} nowych PID-ów na 1500 ocen"; fi

echo ""
echo "Wynik: $PASS ✓ / $FAIL ✗"
(( FAIL == 0 ))
