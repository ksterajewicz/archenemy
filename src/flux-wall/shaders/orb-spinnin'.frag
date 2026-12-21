#version 300 es
/*
 * archenemy — flux-wall: „orb-spinnin'” — wizualizer w stylu kulki NCS, przebieg finalny.
 *
 * Trzy warstwy, wszystkie w rastrze Bayera i trzech kolorach palety:
 *   1. pył cząstek z akumulatora (krok w orb.update.glsl) — tło,
 *   2. 64 promieniste słupki widma wokół tarczy — 32 biny log-freq (uniform
 *      audio_spectrum) odbite lustrzanie lewo/prawo jak w NCS; bas przy górze,
 *      wysokie przy dole; wysokość słupka = poziom pasma; końcówki w akcencie,
 *   3. tarcza: promień oddycha z basem, obrys w akcencie, wnętrze w atramencie
 *      z delikatnym gradientem; całość obraca się powoli, a uderzenie (audio_beat)
 *      dorysowuje rozchodzący się pierścień.
 * Bliźniak bez obrotu: orb-static (ta sama para plików, ORB_SPIN = 0).
 * Nazwa z apostrofem — decyzja właściciela 2026-09-17c; wrapper flux-wall.sh
 * dopuszcza `'` w nazwie animacji.
 * W ciszy: tarcza stoi, słupki mają tylko wysokość bazową, pył ledwo dryfuje.
 *
 * Uniformy: kontrakt flux-wall + accum/gain + audio_* (engine.h).
 */
precision highp float;
precision highp sampler2D;   /* domyślnie lowp — texelFetch z akumulatora/widma byłby zaokrąglany tam, gdzie sterownik honoruje precyzję (Mesa) */

uniform vec2      resolution;
uniform float     time;
uniform vec3      palette_bg;
uniform vec3      palette_ink;
uniform vec3      palette_accent;
uniform float     dither;   /* 1 = raster Bayera, 0 = gładki gradient palety (engine.h) */
uniform float     detail;
uniform sampler2D accum;
uniform float     gain;
uniform float     audio_level;
uniform float     audio_bass;
uniform float     audio_mid;
uniform float     audio_high;
uniform float     audio_beat;
uniform sampler2D audio_spectrum;

out vec4 fragColor;

const float LEVEL    = 0.62;
const float GAMMA    = 1.9;
const float ACC_FROM = 0.80;
const float ACC_SOFT = 0.10;   /* tryb gładki: szerokość przejścia atrament → akcent nad progiem (część LEVEL) */
const float ORB_R    = 0.20;     /* = ORB_R w .update.glsl */
const float ORB_BR   = 0.22;
const int   BARS     = 64;       /* 32 biny × 2 (lustro) */
const float BAR_GAP  = 0.035;    /* odstęp tarcza → słupki */
const float BAR_BASE = 0.03;     /* wysokość w ciszy */
const float BAR_MAX  = 0.42;     /* wysokość przy pełnym pasmie */
const float BAR_FILL = 0.62;     /* część szczeliny kątowej zajęta przez słupek */
const float ORB_SPIN = 0.05;     /* prędkość obrotu całości (rad/s); 0 = wersja static */

float bayer8(vec2 c) {
    ivec2 p = ivec2(mod(c, 8.0));
    int xc = p.x ^ p.y;
    int v = 0;
    for (int i = 0; i < 3; i++) {
        int a = (xc >> i) & 1;
        int b = (p.y >> i) & 1;
        v |= ((b << 1) | a) << (2 * i);
    }
    int r = 0;
    for (int i = 0; i < 6; i++)
        r = (r << 1) | ((v >> i) & 1);
    return (float(r) + 0.5) / 64.0;
}

/* Tryb gładki (dither = 0): kolor, który raster daje z daleka, ale bez
 * rastra — ton `f` (ułamek zapalonych pikseli w rastrze) jako krycie koloru
 * „zapalonego” na tle, a `acc` (0..1) przesuwa ten kolor z atramentu
 * w akcent. Gradient palety tło → atrament → akcent, ciągły. */
vec3 palette_ramp(float f, float acc) {
    vec3 lit = mix(palette_ink, palette_accent, clamp(acc, 0.0, 1.0));
    return mix(palette_bg, lit, clamp(f, 0.0, 1.0));
}

/* Krawędź bez schodków w trybie gładkim: krycie kształtu z odległości `d` od
 * jego brzegu w PIKSELACH (> 0 = wewnątrz). Połowa krycia wypada dokładnie na
 * dawnej twardej krawędzi, więc kształt się nie zmienia, a przejście ma 1 px.
 * Bez nadpróbkowania i dodatkowych przebiegów. Raster (dither = 1) tego nie
 * używa — ma twarde krawędzie. Kopia 1:1 w każdym shaderze z ukośnymi albo
 * okrągłymi krawędziami (tests/flux-wall-edges.sh). */
float edge_cover(float d) { return clamp(d + 0.5, 0.0, 1.0); }

/* Warstwa trybu gładkiego: (ton, ton · akcent) — akcent wprost albo z progu `cut`
 * (część LEVEL). Kolor palety jest liniowy w tej parze, więc warstwy miesza się
 * jako vec2, a paletę liczy raz na piksel (layer_color). */
vec2 tone_layer(float f, bool accent, float cut) {
    f = min(f, 1.0);
    return vec2(f, accent ? f : f * smoothstep(cut * LEVEL, (cut + ACC_SOFT) * LEVEL, f));
}
vec3 layer_color(vec2 t) { return palette_ramp(t.x, t.y / max(t.x, 1e-5)); }

float spectrum(int bin) {
    bin = clamp(bin, 0, 31);
    return texelFetch(audio_spectrum, ivec2(bin, 0), 0).r;
}

void main() {
    /* współrzędne: środek 0, pion ±1, poziom ±aspekt */
    vec2  c = (gl_FragCoord.xy / resolution) * 2.0 - 1.0;
    c.x *= resolution.x / resolution.y;
    float r   = length(c);
    float ang = atan(c.x, c.y);                      /* 0 u góry, rośnie zgodnie z ruchem wskazówek */
    float px  = 2.0 / resolution.y;                  /* piksel w tych jednostkach */
    float acc_cut = ACC_FROM - 0.15 * audio_high;    /* iskrzenie z wysokich obniża próg akcentu */

    /* 1. pył z akumulatora */
    float a = texelFetch(accum, ivec2(gl_FragCoord.xy), 0).r;
    float f = log(1.0 + a * gain) / log(1.0 + gain);
    f = pow(clamp(f, 0.0, 1.0), GAMMA) * LEVEL;
    bool accent = false;
    vec2 soft = tone_layer(f, false, acc_cut);       /* tryb gładki: warstwy składane kryciem krawędzi */

    /* 2. słupki widma — lustro: |ang| od góry (bas) do dołu (wysokie) */
    float R = ORB_R * (1.0 + ORB_BR * audio_bass);
    float rot = time * ORB_SPIN;                     /* powolny obrót całości */
    float am  = abs(mod(ang + rot + 3.14159265, 6.2831853) - 3.14159265);   /* 0..π */
    float slot = am / 3.14159265 * 32.0;             /* 0..32 */
    int   bin  = int(floor(slot));
    float within = fract(slot);
    float lvl = mix(spectrum(bin), spectrum(bin + 1), 0.0);   /* dyskretne słupki jak w NCS */
    float h = BAR_BASE + BAR_MAX * lvl;
    float d_side = (0.5 * BAR_FILL - abs(within - 0.5)) * (3.14159265 / 32.0) * r;   /* do boku słupka, po łuku */
    float d_bar  = min(d_side, min(r - (R + BAR_GAP), R + BAR_GAP + h - r)) / px;    /* px od brzegu, > 0 = w słupku */
    if (d_bar > -0.5) {
        float t = clamp((r - R - BAR_GAP) / h, 0.0, 1.0);   /* 0 przy tarczy, 1 na końcu */
        float fb = LEVEL * (0.55 + 0.45 * t);
        bool  ab = t > 0.82;                         /* końcówka w akcencie */
        soft = mix(soft, tone_layer(fb, ab, acc_cut), edge_cover(d_bar));
        if (d_bar > 0.0) { f = fb; accent = ab; }
    }

    /* 3. tarcza: obrys w akcencie, wnętrze z gradientem; pierścień uderzenia */
    float edge = 0.012;
    float d_disc = (R - r) / px;
    if (d_disc > -0.5) {
        float t = min(r / R, 1.0);
        float fd = LEVEL * (0.35 + 0.35 * t * t + 0.25 * audio_bass);
        vec2  inner = tone_layer(fd, d_disc > 0.0 && accent, acc_cut);
        vec2  rim   = vec2(LEVEL);
        soft = mix(soft, mix(inner, rim, edge_cover((r - (R - edge)) / px)), edge_cover(d_disc));
        if (r < R) {
            f = fd;
            if (r > R - edge) { f = LEVEL; accent = true; }
        }
    }
    float ring_r = R + BAR_GAP + BAR_MAX * (1.0 - audio_beat) * 1.2;   /* rozchodzi się, gdy beat gaśnie */
    float d_ring = (0.006 - abs(r - ring_r)) / px;
    if (audio_beat > 0.02 && d_ring > -0.5) {
        bool ar = accent || audio_beat > 0.5;
        soft = mix(soft, tone_layer(LEVEL * audio_beat, ar, acc_cut), edge_cover(d_ring));
        if (d_ring > 0.0) { f = LEVEL * audio_beat; accent = ar; }
    }

    /* iskrzenie z wysokich jak w pozostałych animacjach */
    vec2  bshift  = floor(vec2(3.0, 5.0) * audio_high);

    vec3 col = palette_bg;
    if (dither > 0.5) {
        if (f > bayer8(gl_FragCoord.xy + bshift))
            col = (accent || f >= acc_cut * LEVEL) ? palette_accent : palette_ink;
    } else {
        col = layer_color(soft);
    }
    fragColor = vec4(col, 1.0);
}
