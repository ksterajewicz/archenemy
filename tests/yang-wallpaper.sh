#!/usr/bin/env bash
# =============================================
#   archenemy - tests/yang-wallpaper.sh
#   Generator tapety rice'a yang (scripts/wallpapers/gen_yang_wallpaper.py,
#   „zaćmienie w negatywie”): wynik deterministyczny i zgodny z repo.
#     - dwa biegi do mktemp → ten sam SHA-256 każdego PNG (stałe ziarno
#       losowego zaokrąglenia, zero zależności od czasu i środowiska),
#     - pierwszy bieg = obraz z wallpapers/yang/: ta sama kolejność chunków,
#       nagłówek IHDR, paleta PLTE i ROZPAKOWANE dane obrazu (PNG w repo
#       to naprawdę wynik generatora, nie ręczna edycja). Skompresowanych
#       bajtów nie porównujemy: zlib-ng (Fedora 40+) daje przy tym samym
#       poziomie inny strumień deflate niż zlib (Arch), a obraz jest ten sam;
#       porównanie samo sprawdza się w obie strony (autotest niżej),
#     - rozmiary v1 1920×1080 i v2 2560×1600 (konwencja Super+W),
#     - najciemniejszy poziom ≥ 110 (#6E6E73) — na nim stoi rachunek
#       kontrastu tekstu na szkle w README (sekcja yang); zmiana stałych
#       generatora, która przyciemni rant, wymaga nowego rachunku.
#   Bez roota, zapis tylko w mktemp.
#   Uruchom: bash tests/yang-wallpaper.sh   (kod 0 = wszystko przeszło)
# =============================================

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

GEN="$REPO/scripts/wallpapers/gen_yang_wallpaper.py"
FILES=(yang-eclipse-v1-1920x1080.png yang-eclipse-v2-2560x1600.png)

echo "== dwa biegi generatora"
for run in a b; do
    if out="$(cd "$T" && python3 -I "$GEN" "$T/$run" 2>&1)"; then ok "bieg $run: $(grep -c "^✓" <<< "$out") PNG"
    else fail "bieg $run padł: $out"; fi
done

# Porównanie obrazu PNG bez skompresowanych bajtów: kolejność chunków (kolejne
# IDAT jako jeden), IHDR, PLTE i rozpakowane IDAT. „variant” robi z PNG wersję
# kontrolną: recompress (te same dane, zlib poziom 1), pixel (jeden bajt danych
# obrazu inny), palette (jeden wpis palety inny).
cat > "$T/pngcmp.py" <<'PY'
import struct, sys, zlib
def chunks(path):
    data = open(path, "rb").read()
    assert data[:8] == b"\x89PNG\r\n\x1a\n", f"{path}: brak sygnatury PNG"
    pos, out = 8, []
    while pos < len(data):
        n, tag = struct.unpack(">I4s", data[pos:pos + 8])
        out.append((tag, data[pos + 8:pos + 8 + n]))
        pos += 12 + n
    return out
def image(path):
    ch = chunks(path)
    tags = []
    for tag, _ in ch:
        if not (tag == b"IDAT" and tags and tags[-1] == "IDAT"):
            tags.append(tag.decode("latin-1"))
    part = lambda t: b"".join(body for tag, body in ch if tag == t)
    return tags, part(b"IHDR"), part(b"PLTE"), zlib.decompress(part(b"IDAT"))
def chunk(tag, body):
    return struct.pack(">I", len(body)) + tag + body + struct.pack(">I", zlib.crc32(tag + body) & 0xffffffff)
if sys.argv[1] == "compare":
    (ta, ha, pa, ra), (tb, hb, pb, rb) = image(sys.argv[2]), image(sys.argv[3])
    diff = []
    if ta != tb:
        diff.append(f"chunki {ta} ≠ {tb}")
    if ha != hb:
        diff.append("nagłówek IHDR inny")
    if pa != pb:
        bad = [k for k in range(max(len(pa), len(pb)) // 3) if pa[3 * k:3 * k + 3] != pb[3 * k:3 * k + 3]]
        diff.append(f"paleta: {len(bad)} wpisów innych (pierwszy {bad[0] if bad else '-'})")
    if ra != rb:
        w = struct.unpack(">I", ha[:4])[0] + 1
        bad = [i for i in range(min(len(ra), len(rb))) if ra[i] != rb[i]]
        first = f"wiersz {bad[0] // w}, bajt {bad[0] % w}" if bad else "inna długość"
        diff.append(f"dane obrazu: {len(bad)} bajtów innych ({first}; długości {len(ra)}/{len(rb)})")
    print("; ".join(diff) or "ten sam obraz")
    sys.exit(1 if diff else 0)
src, dst, kind = sys.argv[2:5]
raw = image(src)[3]
out = b"\x89PNG\r\n\x1a\n"
for tag, body in chunks(src):
    if tag == b"IDAT":
        if kind == "idat-done":
            continue
        if kind == "pixel":
            i = len(raw) // 2 + 1
            raw = raw[:i] + bytes([raw[i] ^ 1]) + raw[i + 1:]
        if kind in ("pixel", "recompress"):
            body, kind = zlib.compress(raw, 1), "idat-done"
    elif tag == b"PLTE" and kind == "palette":
        body = bytes([body[0] ^ 1]) + body[1:]
    out += chunk(tag, body)
open(dst, "wb").write(out)
PY
same_image() { python3 -I "$T/pngcmp.py" compare "$1" "$2" 2>&1; }

echo "== autotest porównania (w obie strony, na PNG z repo)"
ref="$REPO/wallpapers/yang/${FILES[0]}"
for kind in recompress pixel palette; do
    python3 -I "$T/pngcmp.py" variant "$ref" "$T/$kind.png" "$kind" || fail "$kind: wariant kontrolny nie powstał"
done
if ! cmp -s "$ref" "$T/recompress.png" && res="$(same_image "$ref" "$T/recompress.png")"; then
    ok "inny poziom zlib, te same piksele → $res"
else fail "inny poziom zlib: porównanie odrzuca ten sam obraz albo plik się nie zmienił (${res:-pliki identyczne})"; fi
for kind in pixel palette; do
    if res="$(same_image "$ref" "$T/$kind.png")"; then fail "$kind: zmiana niewykryta ($res)"
    else ok "$kind: zmiana wykryta ($res)"; fi
done

echo "== deterministyczność i zgodność z repo"
zlib_ver="$(python3 -I -c 'import zlib; print(zlib.ZLIB_RUNTIME_VERSION)' 2>&1)"
for f in "${FILES[@]}"; do
    a="$(sha256sum "$T/a/$f" 2>/dev/null | cut -d' ' -f1)"
    b="$(sha256sum "$T/b/$f" 2>/dev/null | cut -d' ' -f1)"
    r="$(sha256sum "$REPO/wallpapers/yang/$f" 2>/dev/null | cut -d' ' -f1)"
    if [[ -n "$a" && "$a" == "$b" ]]; then ok "$f: dwa biegi → ten sam SHA-256 (${a:0:12}…)"
    else fail "$f: biegi różne (${a:-brak} vs ${b:-brak})"; fi
    if [[ ! -f "$T/a/$f" || ! -f "$REPO/wallpapers/yang/$f" ]]; then
        fail "$f: brak pliku (wynik generatora albo wallpapers/yang/$f)"
    elif res="$(same_image "$T/a/$f" "$REPO/wallpapers/yang/$f")"; then
        ok "$f: obraz = wallpapers/yang/$f (chunki, IHDR, PLTE, piksele)"
        # Tylko informacja do logu (bez wpływu na wynik): inny strumień deflate tej samej treści.
        [[ "$a" == "$r" ]] || echo "    (skompresowane bajty inne niż w repo, zlib $zlib_ver — obraz ten sam)"
    else
        fail "$f: obraz inny niż w repo: $res — przebuduj: python3 scripts/wallpapers/gen_yang_wallpaper.py"
    fi
done

echo "== rozmiary i najciemniejszy poziom (PNG typ 3 z paletą)"
cat > "$T/png.py" <<'PY'
import struct, sys, zlib
data = open(sys.argv[1], "rb").read()
assert data[:8] == b"\x89PNG\r\n\x1a\n", "brak sygnatury PNG"
pos, idat, plte = 8, b"", b""
while pos < len(data):
    n, tag = struct.unpack(">I4s", data[pos:pos + 8])
    body = data[pos + 8:pos + 8 + n]
    if tag == b"IHDR":
        w, h, depth, ctype = struct.unpack(">IIBB", body[:10])
    elif tag == b"PLTE":
        plte = body
    elif tag == b"IDAT":
        idat += body
    pos += 12 + n
assert depth == 8 and ctype == 3, f"oczekiwano 8-bit indeksowany, jest {depth}/{ctype}"
raw = zlib.decompress(idat)
stride = w + 1
assert len(raw) == stride * h
assert all(raw[y * stride] == 0 for y in range(h)), "filtr wiersza inny niż 0"
levels = set()
for y in range(h):
    levels.update(raw[y * stride + 1:(y + 1) * stride])
dark = min(levels)
r, g, b = plte[dark * 3:dark * 3 + 3]
print(f"{w}x{h} {dark} #{r:02X}{g:02X}{b:02X}")
PY
for f in "${FILES[@]}"; do
    want="${f#yang-eclipse-v?-}"; want="${want%.png}"
    info="$(python3 -I "$T/png.py" "$T/a/$f" 2>&1)" || { fail "$f: nieczytelny PNG: $info"; continue; }
    read -r dims dark hex <<< "$info"
    if [[ "$dims" == "$want" ]]; then ok "$f: $dims"; else fail "$f: $dims zamiast $want"; fi
    if (( dark >= 110 )); then ok "$f: najciemniejszy poziom $dark ($hex) ≥ 110 — rachunek kontrastu z README aktualny"
    else fail "$f: najciemniejszy poziom $dark ($hex) < 110 — przelicz kontrast w README (sekcja yang)"; fi
done

echo ""
echo "Wynik: $PASS ✓ / $FAIL ✗"
(( FAIL == 0 ))
