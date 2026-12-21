#version 300 es
/*
 * archenemy — flux-wall: „dither-dejong” — przebieg finalny (atraktor de Jonga).
 *
 * Krok cząstek jest w dither-dejong.update.glsl; tu akumulator śladów
 * (`accum`) przechodzi log-tonowanie z `gain`, winietę, gamma/level i dither
 * Bayera jak dither-flow — plus RUCH tej animacji: ślady stoją (kształt z tapety
 * nietknięty, decyzja właściciela 2026-09-08), a po kształcie obiega spiralna
 * fala jasności — dwa ramiona, obrót w ~4 s, głębokość 55%.
 *
 * Uniformy: kontrakt flux-wall (resolution, time, palette_*, detail)
 *           + accum (sampler2D), gain — tryb cząstkowy (engine.h).
 * Krawędzie: punkty 1 px z akumulatora w pełnej rozdzielczości — bez edge_cover (tests/flux-wall-edges.sh).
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

out vec4 fragColor;

const float LEVEL    = 0.62;
const float GAMMA    = 1.9;
const float ACC_FROM = 0.80;
const float ACC_SOFT = 0.10;   /* tryb gładki: szerokość przejścia atrament → akcent nad progiem (część LEVEL) */
const float VIGNETTE = 0.10;      /* atraktor siedzi w środku kadru — winieta ledwo widoczna */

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

void main() {
    float a = texelFetch(accum, ivec2(gl_FragCoord.xy), 0).r;
    float f = log(1.0 + a * gain) / log(1.0 + gain);

    vec2 c = (gl_FragCoord.xy / resolution) * 2.0 - 1.0;
    f *= max(0.0, 1.0 - VIGNETTE * dot(c, c));

    /* Fala jasności: kąt wokół środka (2 ramiona) + składowa promieniowa = spirala. */
    vec2  cc   = c * vec2(resolution.x / resolution.y, 1.0);
    float ang  = atan(cc.y, cc.x);
    float wave = 0.5 + 0.5 * sin(ang * 2.0 + length(cc) * 4.0 - time * 1.5);
    f *= 0.45 + 0.55 * wave;
    f = pow(clamp(f, 0.0, 1.0), GAMMA) * LEVEL;

    vec3 col = palette_bg;
    if (dither > 0.5) {
        if (f > bayer8(gl_FragCoord.xy))
            col = (f >= ACC_FROM * LEVEL) ? palette_accent : palette_ink;
    } else {
        col = palette_ramp(f, smoothstep(ACC_FROM * LEVEL, (ACC_FROM + ACC_SOFT) * LEVEL, f));
    }
    fragColor = vec4(col, 1.0);
}
