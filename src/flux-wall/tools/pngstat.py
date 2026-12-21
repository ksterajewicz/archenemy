#!/usr/bin/env python3
"""archenemy — flux-wall: statystyka stempli akumulatora z klatki PNG.

Narzędzie testowe (tests/flux-wall-bars.sh). Czysty Python (dekoder PNG na
zlib — bez PIL/numpy/ImageMagick, których nie ma w kontenerze i nie wolno ich
wymagać od użytkownika).

Tryby:
  pngstat.py marks <klatka.png> [tol]   klatka z PRAWDZIWEGO bars.frag: liczy
      KRESKI SZCZYTU per połowa ekranu — wiersz, w którym ≥30% pikseli
      szczeliny słupka jest w akcencie (raster Bayera), a wiersz pod nim to
      ≥90% tło (dolna krawędź kreski wiszącej nad słupkiem; końcówka słupka
      ma pod sobą ciało słupka, nie tło).
      Na klatce sprzed poprawki prawa połowa daje 0 (regresja 2026-09-21).
  pngstat.py accum <klatka.png> [tol]   klatka z tools/bars-accum-debug.frag:
      piksele akcentu w paśmie xc±1 per połowa (surowe stemple akumulatora)
      + informacyjnie xc±2.
Kod 0 = obie połowy niezerowe i w proporcji tol..1/tol (domyślnie 0.5).
  pngstat.py mean <klatka.png>          średnia jasność klatki (0..255, luma
      Rec. 601) i udział pikseli jaśniejszych od najciemniejszego o > 8.
  pngstat.py same <a.png> <b.png> [tol] czy dwie klatki wyglądają tak samo
      w skali całego kadru: średnia jasność |a - b| <= tol · max(a, b) + 1
      ORAZ udział zapalonych pikseli |a - b| <= tol · max(a, b) + 1.5 punktu
      (domyślnie tol 0.15). Do porównań tej samej animacji w różnym tempie
      symulacji (tests/flux-wall-rate.sh) — obraz nie ma zależeć od Hz
      monitora. Łapie grube różnice (2× jaśniej, ślady 2× krótsze/dłuższe),
      nie zastępuje obejrzenia animacji.
  pngstat.py steps <klatka.png>         ile krawędzi w wierszach klatki ma
      SCHODEK: cała zmiana jasności (±10 %) wypada między dwoma sąsiednimi
      pikselami. Krawędź złożona kryciem ma po drodze piksel pośredni, twarda
      nie. Sama liczba; porównuj tę samą klatkę (tests/flux-wall-edges.sh).
"""
import struct
import sys
import zlib
from collections import Counter


def read_png(path):
    d = open(path, 'rb').read()
    assert d[:8] == b'\x89PNG\r\n\x1a\n', 'nie PNG'
    p, idat, W, H, ct = 8, b'', 0, 0, 0
    while p < len(d):
        n, = struct.unpack('>I', d[p:p + 4])
        t, c = d[p + 4:p + 8], d[p + 8:p + 8 + n]
        p += 12 + n
        if t == b'IHDR':
            W, H, bd, ct = struct.unpack('>IIBB', c[:10])
            assert bd == 8, 'tylko 8 bitów na kanał'
        elif t == b'IDAT':
            idat += c
    bpp = {2: 3, 6: 4, 0: 1}[ct]
    raw = zlib.decompress(idat)
    stride = W * bpp
    out, prev, q = bytearray(), bytearray(stride), 0
    for _ in range(H):
        f = raw[q]
        line = bytearray(raw[q + 1:q + 1 + stride])
        q += 1 + stride
        for i in range(stride):
            a = line[i - bpp] if i >= bpp else 0
            b = prev[i]
            c = prev[i - bpp] if i >= bpp else 0
            if f == 1:
                line[i] = (line[i] + a) & 255
            elif f == 2:
                line[i] = (line[i] + b) & 255
            elif f == 3:
                line[i] = (line[i] + ((a + b) >> 1)) & 255
            elif f == 4:
                pp = a + b - c
                pa, pb, pc = abs(pp - a), abs(pp - b), abs(pp - c)
                pr = a if pa <= pb and pa <= pc else (b if pb <= pc else c)
                line[i] = (line[i] + pr) & 255
        out += line
        prev = line
    return W, H, bpp, bytes(out)


def mean_luma(path):
    W, H, bpp, px = read_png(path)
    n = W * H
    lum = [(299 * px[i * bpp] + 587 * px[i * bpp + 1] + 114 * px[i * bpp + 2]) // 1000 if bpp >= 3 else px[i * bpp]
           for i in range(n)]
    lo = min(lum)
    return sum(lum) / n, sum(1 for v in lum if v > lo + 8) / n


def hard_steps(path):
    W, H, bpp, px = read_png(path)
    ch = min(bpp, 3)
    n = 0
    for y in range(H):
        row = px[y * W * bpp:(y + 1) * W * bpp]
        lum = [sum(row[i:i + ch]) / ch for i in range(0, W * bpp, bpp)]
        for x in range(1, W - 2):
            jump = abs(lum[x + 1] - lum[x])
            if jump < 13 or jump < abs(lum[x] - lum[x - 1]) or jump <= abs(lum[x + 2] - lum[x + 1]):
                continue
            span = abs(lum[x + 2] - lum[x - 1])     # cała zmiana w otoczeniu krawędzi
            if span >= 30 and 0.9 * span <= jump <= 1.1 * span:
                n += 1
    return n


def main():
    if len(sys.argv) >= 3 and sys.argv[1] == 'steps':
        print(hard_steps(sys.argv[2]))
        return 0
    if len(sys.argv) >= 3 and sys.argv[1] == 'mean':
        m, lit = mean_luma(sys.argv[2])
        print(f'srednia {m:.2f}, zapalone {lit * 100:.1f}%')
        return 0
    if len(sys.argv) >= 4 and sys.argv[1] == 'same':
        tol = float(sys.argv[4]) if len(sys.argv) > 4 else 0.15
        (a, la), (b, lb) = mean_luma(sys.argv[2]), mean_luma(sys.argv[3])
        ok = abs(a - b) <= tol * max(a, b) + 1.0 and abs(la - lb) <= tol * max(la, lb) + 0.015
        print(f'srednia {a:.2f} / {b:.2f}, zapalone {la * 100:.1f}% / {lb * 100:.1f}%  {"OK" if ok else "ROZNE"}')
        return 0 if ok else 1
    if len(sys.argv) < 3 or sys.argv[1] not in ('marks', 'accum'):
        print(__doc__)
        return 2
    mode, path = sys.argv[1], sys.argv[2]
    tol = float(sys.argv[3]) if len(sys.argv) > 3 else 0.5
    W, H, bpp, b = read_png(path)

    def px(x, y):
        k = (y * W + x) * bpp
        return b[k:k + 3]

    # trzy kolory palety: tło (najczęstszy), atrament, akcent (najrzadszy z trzech)
    cols = Counter(px(x, y) for y in range(0, H, 7) for x in range(0, W, 3))
    bg = cols.most_common(1)[0][0]
    acc = cols.most_common(3)[2][0]
    sw = W / 64.0
    y_base = int(H * 0.12)          # jak BASE_FRAC w bars.frag
    top = H - y_base                # wiersz obrazu linii bazowej (PNG: y=0 u góry)

    def slot(i):
        x0, x1 = int(i * sw), int((i + 1) * sw)
        gap = max(int((x1 - x0) * 0.3 * 0.5), 1)   # (1 - BAR_FILL) / 2
        return x0 + gap, x1 - gap, (x0 + x1) // 2

    left = right = 0
    extra = [0, 0]
    for i in range(64):
        a, z, xc = slot(i)
        half = 1 if i >= 32 else 0
        if mode == 'marks':
            n = z - a
            for y in range(1, top - 2):
                # raster Bayera: kreska to ~połowa pikseli szczeliny w akcencie,
                # a wiersz pod nią prawie sam tło (pod końcówką słupka jest ciało
                # słupka — atrament w ~50-80% pikseli, więc odpada)
                acc_frac = sum(1 for x in range(a, z) if px(x, y) == acc) / n
                # dwa wiersze tła pod spodem (MARK_GAP = 2): ciemna linia
                # segmentu w ciele słupka (SEG_PX) ma pod sobą tylko JEDEN
                # ciemny wiersz, a niżej znów ciało słupka
                nonbg_below = max(sum(1 for x in range(a, z) if px(x, y + k) != bg) for k in (1, 2)) / n
                if acc_frac >= 0.3 and nonbg_below <= 0.1:
                    if half: right += 1
                    else: left += 1
        else:
            for y in range(0, top - 2):
                for dx in range(-2, 3):
                    if px(xc + dx, y) == acc:
                        if abs(dx) <= 1:
                            if half: right += 1
                            else: left += 1
                        else:
                            extra[half] += 1
    what = 'kreski szczytu (dolne krawedzie)' if mode == 'marks' else 'stemple w pasmie xc+-1'
    info = '' if mode == 'marks' else f'; akcent w xc+-2: {extra}'
    print(f'{what}: lewa {left}, prawa {right}{info}')
    ok = left > 0 and right > 0 and tol <= right / left <= 1.0 / tol
    print('OK' if ok else 'BLAD: asymetria polow (regresja 2026-09-21: prawa polowa bez kresek)')
    return 0 if ok else 1


if __name__ == '__main__':
    sys.exit(main())
