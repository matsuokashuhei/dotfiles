// =============================================================================
// Rain on a Fogged Window — Ghostty Custom Shader
// Inspired by https://github.com/mariuszostrowski/rain
// =============================================================================
//
// Customization knobs:
//   RAIN_SCENE        : 0 = Tokyo (neon alley + bokeh), 1 = Street (lamps & traffic)
//   RAIN_BRIGHTNESS   : Overall brightness of the rainy background (keep <= 0.65 for crisp text)
//   RAIN_FOG_STRENGTH : Strength of window condensation / mist (0.0 .. 1.0)
//   RAIN_HEAVY        : 0.0 = gentle rain, 1.0 = heavy downpour
//   RAIN_CAMERA_DRIFT : 0.0 = still camera, 1.0 = subtle handheld parallax drift
//   RAIN_DIM_TEXT     : Subtle dark backing behind bright bokeh to keep text legible (0.0 .. 1.0)
// =============================================================================

#define RAIN_SCENE        0
#define RAIN_BRIGHTNESS   0.56
#define RAIN_FOG_STRENGTH 0.78
#define RAIN_HEAVY        0.25
#define RAIN_CAMERA_DRIFT 1.0
#define RAIN_DIM_TEXT     0.42

const float PI = 3.14159265359;

// ───────────────────────── utilities & noise ─────────────────────────

float sat(float x) { return clamp(x, 0.0, 1.0); }
vec3  sat3(vec3 x) { return clamp(x, 0.0, 1.0); }

float hash12(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

vec3 hash32(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
    p3 += dot(p3, p3.yxz + 33.33);
    return fract((p3.xxy + p3.yzz) * p3.zyx);
}

float vnoise(vec2 p) {
    vec2 i = floor(p);
    vec2 f = fract(p);
    vec2 u = f * f * (3.0 - 2.0 * f);
    float a = hash12(i);
    float b = hash12(i + vec2(1.0, 0.0));
    float c = hash12(i + vec2(0.0, 1.0));
    float d = hash12(i + vec2(1.0, 1.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p, int octaves) {
    float v = 0.0;
    float amp = 0.5;
    for (int i = 0; i < 5; i++) {
        if (i >= octaves) break;
        v += amp * vnoise(p);
        p = p * 2.03 + vec2(17.1, 9.7);
        amp *= 0.5;
    }
    return v;
}

vec3 aces(vec3 x) {
    return sat3((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14));
}

// ───────────────────────── physical lens bokeh ─────────────────────────
// Rounded 7-blade polygonal aperture with cat's-eye vignetting, spherical
// aberration rim, aspheric onion rings and lateral chromatic fringing.

float apertureDist(vec2 p, float blades, float rot, float roundness) {
    float r = length(p);
    float seg = 2.0 * PI / blades;
    float a = atan(p.y, p.x) + rot + 64.0 * PI;
    float loc = mod(a, seg) - 0.5 * seg;
    float poly = r * cos(0.5 * seg) / max(cos(loc), 0.001);
    return mix(poly, r, roundness);
}

vec3 bokehDisc(vec2 g, vec2 center, float radius, vec3 color, float intensity,
               float seed, float aspect, float blurAmt) {
    float rEff = radius * mix(1.0, 1.85, blurAmt);
    vec2 diff = g - center;
    float maxR = rEff * 1.18;
    if (dot(diff, diff) > maxR * maxR) return vec3(0.0);

    vec2 p = diff / max(rEff, 1e-4);

    // Through condensation: broad soft Gaussian halo
    if (blurAmt > 0.5) {
        float d2 = dot(p, p);
        float soft = exp(-d2 * 1.9) * (1.0 - smoothstep(0.78, 1.18, sqrt(d2)));
        return color * intensity * soft * 0.56;
    }

    vec2 halfWin = max(vec2(aspect * 0.5, 0.5), vec2(0.01));
    vec2 catDir = (center - halfWin) / halfWin;
    float cat = length(catDir);
    vec2 cdir = cat > 1e-3 ? catDir / cat : vec2(0.0);
    float catAmt = smoothstep(0.35, 1.3, cat) * 0.52;
    float rot = seed * 6.2831;
    const vec3 chroma = vec3(1.012, 1.0, 0.986);

    vec3 col = vec3(0.0);
    for (int c = 0; c < 3; c++) {
        vec2 q = p * chroma[c];
        float d1 = apertureDist(q, 7.0, rot, 0.65);
        float d2 = length(q + cdir * catAmt);
        float d = max(d1, d2);
        float body = 1.0 - smoothstep(0.95, 1.04, d);
        float rim = smoothstep(0.55, 0.97, d) * 0.55;
        float rings = 1.0 + 0.035 * sin(d * 38.0 + seed * 20.0);
        float dust = 0.93 + 0.07 * vnoise(q * 9.0 + seed * 50.0);
        col[c] = body * (0.72 + rim) * rings * dust;
    }
    return col * color * intensity;
}

// ───────────────────────── neon sign helpers (Tokyo) ─────────────────────────

float neonFlicker(float t, float seed) {
    float slot = floor(t * 0.45 + seed * 19.0);
    float burst = step(0.84, hash12(vec2(slot, seed * 31.7)));
    float stutter = step(0.35, hash12(vec2(floor(t * 22.0), seed * 13.3)));
    return mix(1.0, 0.18 + 0.82 * stutter, burst);
}

float neonPulse(float t, float speed, float phase) {
    return 0.62 + 0.38 * sin(t * speed + phase);
}

float sdSegment(vec2 p, vec2 a, vec2 b) {
    vec2 pa = p - a;
    vec2 ba = b - a;
    float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-6), 0.0, 1.0);
    return length(pa - ba * h);
}

float sdBox(vec2 p, vec2 b) {
    vec2 d = abs(p) - b;
    return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0);
}

vec3 neonTube(vec2 g, vec2 a, vec2 b, float width, vec3 col, float intensity, float blurAmt) {
    float d = sdSegment(g, a, b);
    float w = width * mix(1.0, 2.2, blurAmt);
    float core = exp(-d * d / max(w * w, 1e-6));
    float halo = exp(-d / max(w * 3.8, 1e-4)) * 0.42;
    return col * intensity * (core * mix(1.0, 0.48, blurAmt) + halo);
}

vec3 neonPanel(vec2 g, vec2 center, vec2 halfSize, vec3 col, float intensity,
               float glyphScale, float blurAmt) {
    float d = sdBox(g - center, halfSize);
    float edge = mix(0.014, 0.055, blurAmt);
    float fill = 1.0 - smoothstep(-edge * 0.3, edge, d);
    float glow = exp(-max(d, 0.0) / mix(0.032, 0.075, blurAmt)) * 0.32;
    float pat = 1.0;
    if (glyphScale > 0.0 && blurAmt < 0.5) {
        pat = 0.58 + 0.42 * smoothstep(0.32, 0.65, vnoise(vec2(g.x * 36.0, g.y * glyphScale)));
    }
    return col * intensity * (fill * pat * mix(0.85, 0.52, blurAmt) + glow);
}

vec3 neonRing(vec2 g, vec2 center, float radius, float thickness, vec3 col,
              float intensity, float blurAmt) {
    float d = abs(length(g - center) - radius);
    float w = thickness * mix(1.0, 2.6, blurAmt);
    float core = exp(-d * d / max(w * w, 1e-6));
    float halo = exp(-d / max(w * 4.5, 1e-4)) * 0.35;
    return col * intensity * (core * mix(1.0, 0.45, blurAmt) + halo);
}

// ───────────────────────── scene 0: Tokyo ─────────────────────────

vec3 evalTokyoScene(vec2 gFar, vec2 gMid, float t, float aspect, float blurAmt) {
    float vx = aspect * 0.46;
    float hz = 0.58;

    // Dark canyon of buildings + purple neon haze
    vec3 col = vec3(0.006, 0.005, 0.013);
    float dvp = length(vec2((gFar.x - vx) / max(aspect * 0.32, 0.35), (gFar.y - hz + 0.22) / 0.45));
    col += exp(-dvp * 2.1) * vec3(0.10, 0.035, 0.14);
    float road = smoothstep(hz - 0.008, hz + 0.035, gFar.y);
    col = col * (1.0 - road * 0.28) + road * vec3(0.005, 0.005, 0.010);

    // Wet road shimmer mask
    float reflBreak = 0.45 + 0.55 * smoothstep(0.35, 0.72, vnoise(vec2(gMid.x * 48.0, gMid.y * 8.0 + t * 0.25)));

    // Normalized x relative to aspect so composition adapts nicely to any window shape
    float ax = aspect;
    vec3 signs = vec3(0.0);

    // 1. Tall magenta neon blade (upper-left)
    float f1 = neonFlicker(t, 0.17);
    vec2 p1 = vec2(ax * 0.18, 0.18);
    signs += neonPanel(gMid, p1, vec2(0.032 * ax, 0.19), vec3(1.0, 0.14, 0.64), 0.78 * f1, 42.0, blurAmt);
    signs += neonTube(gMid, vec2(ax * 0.15, 0.01), vec2(ax * 0.15, 0.36), 0.009, vec3(1.0, 0.35, 0.78), 0.75 * f1, blurAmt);

    // 2. Diagonal pink neon arrow/bar
    signs += neonTube(gMid, vec2(ax * 0.25, 0.08), vec2(ax * 0.36, 0.21), 0.014, vec3(1.0, 0.18, 0.72), 0.85, blurAmt);

    // 3. Warm golden neon ring (left-mid, iconic Tokyo sign)
    float p3 = neonPulse(t, 0.7, 0.5);
    signs += neonRing(gMid, vec2(ax * 0.14, 0.49), 0.085, 0.007, vec3(1.0, 0.68, 0.18), 0.82 * p3, blurAmt);

    // 4. Teal/cyan shop front panel (lower-left)
    signs += neonPanel(gMid, vec2(ax * 0.12, 0.74), vec2(0.055 * ax, 0.11), vec3(0.10, 0.88, 0.76), 0.62, 24.0, blurAmt);

    // 5. Electric cyan vertical sign (center-left)
    float f5 = neonFlicker(t, 0.63);
    signs += neonPanel(gMid, vec2(ax * 0.43, 0.32), vec2(0.022 * ax, 0.14), vec3(0.12, 0.85, 1.0), 0.80 * f5, 55.0, blurAmt);

    // 6. Bright pink/white vertical neon column (center-right)
    signs += neonPanel(gMid, vec2(ax * 0.68, 0.34), vec2(0.036 * ax, 0.22), vec3(1.0, 0.48, 0.84), 0.72, 34.0, blurAmt);
    signs += neonTube(gMid, vec2(ax * 0.72, 0.14), vec2(ax * 0.72, 0.52), 0.011, vec3(0.92, 0.76, 1.0), 0.65, blurAmt);

    // 7. Violet / blue distant banner (right)
    float p7 = neonPulse(t, 0.5, 2.1);
    signs += neonPanel(gMid, vec2(ax * 0.84, 0.38), vec2(0.028 * ax, 0.13), vec3(0.32, 0.42, 1.0), 0.58 * p7, 48.0, blurAmt);

    // Wet road reflections of the neon signs
    if (gMid.y > hz - 0.03) {
        vec2 gRefl = vec2(gMid.x, hz - (gMid.y - hz) * 0.82);
        vec3 refl = vec3(0.0);
        refl += neonPanel(gRefl, p1, vec2(0.040 * ax, 0.22), vec3(1.0, 0.14, 0.64), 0.34 * f1, 0.0, 1.0);
        refl += neonPanel(gRefl, vec2(ax * 0.43, 0.32), vec2(0.030 * ax, 0.16), vec3(0.12, 0.85, 1.0), 0.32 * f5, 0.0, 1.0);
        refl += neonPanel(gRefl, vec2(ax * 0.68, 0.34), vec2(0.044 * ax, 0.24), vec3(1.0, 0.45, 0.82), 0.36, 0.0, 1.0);
        refl += neonPanel(gRefl, vec2(ax * 0.84, 0.38), vec2(0.036 * ax, 0.15), vec3(0.32, 0.42, 1.0), 0.24 * p7, 0.0, 1.0);
        float fadeRoad = smoothstep(hz - 0.02, hz + 0.07, gMid.y) * exp(-(gMid.y - hz) * 1.6);
        signs += refl * fadeRoad * reflBreak;
    }

    col += signs;

    // ── Procedural neon & street bokeh clusters (7-blade polygonal discs)
    const vec3 pal[8] = vec3[8](
        vec3(1.00, 0.16, 0.62), // magenta
        vec3(0.12, 0.88, 1.00), // cyan
        vec3(0.45, 0.38, 1.00), // indigo-violet
        vec3(1.00, 0.58, 0.18), // warm amber
        vec3(1.00, 0.22, 0.36), // coral red
        vec3(0.32, 0.96, 0.68), // mint/emerald
        vec3(0.96, 0.88, 1.00), // soft white-lilac
        vec3(0.68, 0.95, 0.32)  // lime
    );

    for (int i = 0; i < 20; i++) {
        float fi = float(i);
        vec3 h1 = hash32(vec2(fi * 3.17 + 1.1, 7.3));
        vec3 h2 = hash32(vec2(fi * 5.41 + 2.9, 13.7));
        // Concentrate bokeh along the neon corridor
        float bx = mix(0.07, 0.93, h1.x) * ax;
        float by = mix(0.14, 0.78, h1.y);
        float rad = mix(0.026, 0.056, h1.z);
        int ci = clamp(int(floor(h2.x * 8.0)), 0, 7);
        vec3 bcol = pal[ci];
        float pulse = 0.78 + 0.22 * sin(t * (0.4 + h2.y * 1.4) + h2.z * 6.2831);
        float flick = h2.z > 0.82 ? neonFlicker(t, h2.y) : 1.0;
        float power = mix(0.28, 0.68, h2.y) * pulse * flick;
        col += bokehDisc(gMid, vec2(bx, by), rad, bcol, power, h2.z, aspect, blurAmt);
    }

    // ── Passing traffic (headlights & taillights + wet road reflections)
    for (int i = 0; i < 4; i++) {
        float fi = float(i);
        bool oncoming = (i % 2 == 0);
        float spd = oncoming ? (0.095 + fi * 0.018) : (0.075 + fi * 0.015);
        float prog = fract(t * spd + fi * 0.273);
        float depth = oncoming ? mix(115.0, 7.0, prog) : mix(7.0, 115.0, prog);
        float lane = oncoming ? (-2.2 - mod(fi, 2.0) * 1.2) : (2.2 + mod(fi, 2.0) * 1.2);
        float fade = smoothstep(7.0, 14.0, depth) * (1.0 - smoothstep(82.0, 115.0, depth));
        float focal = 0.85;
        float camH = 1.65;
        float carY = hz + (camH - 0.65) / depth * focal;
        float halfSep = 0.72 / depth * focal;
        float cx = vx + lane / depth * focal;
        float rCar = 0.044 * (1.0 - 0.5 / max(depth, 1.0));
        vec3 carCol = oncoming ? vec3(0.95, 0.93, 1.0) : vec3(1.0, 0.07, 0.04);
        float pwr = (oncoming ? 0.62 : 0.72) * fade;

        col += bokehDisc(gMid, vec2(cx - halfSep, carY), rCar, carCol, pwr, fi * 0.31, aspect, blurAmt);
        col += bokehDisc(gMid, vec2(cx + halfSep, carY), rCar, carCol, pwr, fi * 0.31 + 0.5, aspect, blurAmt);

        // Reflection in wet asphalt
        float refY = hz + (camH + 0.85) / depth * focal;
        col += bokehDisc(gMid, vec2(cx - halfSep, refY), rCar * 1.15, carCol, pwr * 0.32 * reflBreak, fi * 0.31 + 0.2, aspect, blurAmt);
        col += bokehDisc(gMid, vec2(cx + halfSep, refY), rCar * 1.15, carCol, pwr * 0.32 * reflBreak, fi * 0.31 + 0.7, aspect, blurAmt);
    }

    return col;
}

// ───────────────────────── scene 1: Street ─────────────────────────

vec3 evalStreetScene(vec2 gFar, vec2 gMid, float t, float aspect, float blurAmt) {
    float vanish = 0.52;
    float hz = 0.52;
    float warmth = 0.72;
    float sk = 14.3;

    float y = gFar.y;
    float xn = gFar.x / max(aspect, 0.01);
    float side = sat(abs(xn - vanish) / max(vanish, 1.0 - vanish));

    // Sky + horizon haze
    vec3 hazeColor = mix(vec3(0.020, 0.028, 0.052), vec3(0.064, 0.032, 0.013), warmth);
    float haze = exp(-abs(y - hz) * 7.0);
    vec3 col = mix(vec3(0.004, 0.006, 0.013), vec3(0.010, 0.010, 0.016), y);
    col += hazeColor * haze;

    // Out-of-focus buildings framing the street
    float skyline = hz - (0.06 + 0.40 * side * side) * (0.7 + 0.6 * fbm(vec2(gFar.x * 1.7 + sk, 2.3), 3));
    float building = smoothstep(skyline - 0.05, skyline + 0.05, y) * (1.0 - smoothstep(hz, hz + 0.12, y));
    vec3 facade = vec3(0.010, 0.009, 0.011)
                + hazeColor * 0.75 * pow(fbm(gFar * vec2(2.5, 1.8) + 4.0 + sk, 3), 3.0);
    col = mix(col, facade, building * 0.9);

    // Wet asphalt
    float road = smoothstep(hz - 0.01, hz + 0.10, y);
    float streak = fbm(vec2(gFar.x * 4.0 + sk, y * 0.6 + 1.0), 3);
    vec3 asphalt = vec3(0.012, 0.011, 0.013)
                 + hazeColor * haze * 1.5
                 + hazeColor * 0.5 * streak * (1.0 - side * 0.5) * exp(-max(y - hz, 0.0) * 2.0);
    col = mix(col, asphalt, road);

    float vx = aspect * vanish;
    float focal = 0.82;
    float camH = 1.45;
    float baseR = 0.056;
    float reflBreak = 0.5 + 0.5 * smoothstep(0.35, 0.72, vnoise(vec2(gMid.x * 42.0, gMid.y * 8.0)));

    // Street lamps on left and right sides + wet road reflections
    for (int s = 0; s < 2; s++) {
        float dir = (s == 0) ? -1.0 : 1.0;
        vec3 lampCol = (s == 0) ? vec3(1.0, 0.54, 0.18) : vec3(0.86, 0.92, 1.0);
        for (int i = 0; i < 6; i++) {
            float depth = 9.0 + float(i) * 16.5 + float(s) * 5.0;
            float fade = 1.0 - smoothstep(85.0, 125.0, depth);
            float lx = vx + dir * 7.0 / depth * focal;
            float ly = hz + (camH - 6.2) / depth * focal;
            float r = baseR * (1.0 - 0.5 / max(depth, 1.0));
            float seed = float(i * 2 + s) * 0.19;
            float pwr = 0.78 * fade;
            col += bokehDisc(gMid, vec2(lx, ly), r, lampCol, pwr, seed, aspect, blurAmt);
            // Road reflection
            float ry = hz + (camH + 6.2) / depth * focal;
            col += bokehDisc(gMid, vec2(lx, ry), r * 1.15, lampCol, pwr * 0.36 * reflBreak, seed + 0.3, aspect, blurAmt);
        }
    }

    // Distant apartment windows & neon accents
    for (int i = 0; i < 8; i++) {
        float fi = float(i);
        vec3 h = hash32(vec2(fi * 4.7 + 1.3, 9.1));
        float sideSign = (i % 2 == 0) ? -1.0 : 1.0;
        float wx = vx + sideSign * aspect * mix(0.18, 0.46, h.x);
        float wy = hz - mix(0.05, 0.30, h.y);
        vec3 wcol = (i < 6) ? mix(vec3(1.0, 0.74, 0.42), vec3(0.78, 0.88, 1.0), step(0.72, h.z))
                            : mix(vec3(1.0, 0.16, 0.55), vec3(0.12, 0.82, 1.0), float(i - 6));
        float on = 0.65 + 0.35 * sin(t * 0.18 + fi * 2.3);
        col += bokehDisc(gMid, vec2(wx, wy), baseR * mix(0.55, 0.85, h.z), wcol, 0.36 * on, h.z, aspect, blurAmt);
    }

    // Cycling traffic light
    {
        float cyc = mod(t * 0.08 + 0.3, 1.0);
        vec3 sigCol = cyc < 0.45 ? vec3(1.0, 0.08, 0.05)
                    : (cyc < 0.53 ? vec3(1.0, 0.68, 0.08) : vec3(0.12, 0.95, 0.45));
        float sx = vx + 5.2 / 28.0 * focal;
        float sy = hz + (camH - 4.4) / 28.0 * focal;
        col += bokehDisc(gMid, vec2(sx, sy), baseR * 0.78, sigCol, 0.82, 0.41, aspect, blurAmt);
    }

    // Moving cars (headlights & red taillights)
    for (int i = 0; i < 5; i++) {
        float fi = float(i);
        bool oncoming = (i % 2 == 0);
        float spd = oncoming ? (0.085 + fi * 0.014) : (0.068 + fi * 0.012);
        float prog = fract(t * spd + fi * 0.217);
        float depth = oncoming ? mix(115.0, 6.5, prog) : mix(6.5, 115.0, prog);
        float lane = oncoming ? (-2.1 - mod(fi, 2.0) * 1.1) : (2.1 + mod(fi, 2.0) * 1.1);
        float fade = smoothstep(6.5, 13.0, depth) * (1.0 - smoothstep(80.0, 115.0, depth));
        float cy = hz + (camH - 0.68) / depth * focal;
        float halfSep = 0.75 / depth * focal;
        float cx = vx + lane / depth * focal;
        float rCar = baseR * 0.92 * (1.0 - 0.5 / max(depth, 1.0));
        vec3 carCol = oncoming ? mix(vec3(1.0, 0.92, 0.76), vec3(0.88, 0.94, 1.0), mod(fi, 2.0))
                               : vec3(1.0, 0.04, 0.02);
        float pwr = (oncoming ? 0.82 : 0.90) * fade;

        col += bokehDisc(gMid, vec2(cx - halfSep, cy), rCar, carCol, pwr, fi * 0.37, aspect, blurAmt);
        col += bokehDisc(gMid, vec2(cx + halfSep, cy), rCar, carCol, pwr, fi * 0.37 + 0.4, aspect, blurAmt);

        float refY = hz + (camH + 0.85) / depth * focal;
        col += bokehDisc(gMid, vec2(cx - halfSep, refY), rCar * 1.1, carCol, pwr * 0.36 * reflBreak, fi * 0.37 + 0.2, aspect, blurAmt);
        col += bokehDisc(gMid, vec2(cx + halfSep, refY), rCar * 1.1, carCol, pwr * 0.36 * reflBreak, fi * 0.37 + 0.6, aspect, blurAmt);
    }

    return col;
}

vec3 evalScene(vec2 gFar, vec2 gMid, float t, float aspect, float blurAmt) {
#if RAIN_SCENE == 1
    return evalStreetScene(gFar, gMid, t, aspect, blurAmt);
#else
    return evalTokyoScene(gFar, gMid, t, aspect, blurAmt);
#endif
}

// ───────────────────────── rain falling outside ─────────────────────────
// Direct port of rainCurtain from mariuszostrowski/rain Shaders.metal

float rainCurtain(vec2 g, float t, float heavy) {
    const float speeds[2]  = float[2](0.55, 0.36);
    const float lengths[2] = float[2](0.028, 0.017);
    const float columns[2] = float[2](300.0, 460.0);
    const float gains[2]   = float[2](1.0, 0.55);
    float threshold = mix(0.72, 0.14, heavy);
    float total = 0.0;

    for (int L = 0; L < 2; L++) {
        float fl = float(L);
        vec2 p = vec2(g.x + g.y * mix(0.05, 0.08, heavy), g.y);
        float column = floor(p.x * columns[L]);
        float lx = fract(p.x * columns[L]) - 0.5;
        vec3 ch = hash32(vec2(column, 11.0 + fl * 3.0));
        float phase = hash12(vec2(column * 1.37 + 5.3, 7.1 + fl));
        float rep = (2.5 + 2.0 * ch.y) * mix(1.0, 1.6, heavy);
        float speed = speeds[L] * (0.8 + 0.4 * ch.z) * mix(1.0, 1.15, heavy);
        float w = (p.y - t * speed) * rep + phase * 17.0;
        float k = floor(w);
        vec3 dh = hash32(vec2(column * 0.731 + k * 1.913, 3.7 + fl));
        float start = dh.x * 0.55;
        float len = lengths[L] * rep * (0.7 + 0.6 * dh.y);
        float v = fract(w) - start;
        float streak = smoothstep(0.0, len * 0.3, v) * (1.0 - smoothstep(len * 0.55, len, v));
        float present = step(mix(0.30, 0.12, heavy), dh.z);
        float line = 1.0 - smoothstep(0.08, 0.35, abs(lx));
        total += streak * present * line * step(threshold, ch.x) * (0.4 + 0.6 * ch.x) * gains[L];
    }
    return total;
}

// ───────────────────────── water drops on glass ─────────────────────────

struct DropResult {
    vec2  normal;
    float mask;
    float trail;   // condensation wiped away (0..1)
    float radius;
};

// Sliding drop layer with stick-slip gravity, organic meandering, cleared fog
// trails and tiny shed droplets behind each sliding drop.
DropResult slidingDropsLayer(vec2 g, float t, vec2 grid, float speedScale, float seed, float heavy, float resY) {
    DropResult res;
    res.normal = vec2(0.0);
    res.mask = 0.0;
    res.trail = 0.0;
    res.radius = 0.0;

    float colBase = floor(g.x * grid.x);
    float rowBase = floor(g.y * grid.y);

    // Check neighbouring columns and current/lower row so meandering drops and
    // upward trails never clip at cell boundaries
    for (int dx = -1; dx <= 1; dx++) {
        for (int dy = 0; dy <= 1; dy++) {
            float cid = colBase + float(dx);
            float rid = rowBase + float(dy);
            vec2 id = vec2(cid, rid);
            vec3 h = hash32(id + seed);
            vec3 h2 = hash32(id * 1.73 + seed + 19.4);

            // Only a fraction of columns carry active sliding drops
            float activeProb = mix(0.46, 0.72, heavy);
            if (h.x > activeProb) continue;

            // Stick-slip downward progression (stops, releases, slides in fits & starts)
            float spd = (0.042 + 0.055 * h.y) * speedScale * mix(1.0, 1.35, heavy);
            float rawT = t * spd + h.z * 11.0;
            float stickSlip = rawT + 0.42 * sin(rawT * 6.2831 + sin(rawT * 6.2831) * 0.55) / 6.2831;
            float prog = fract(stickSlip);

            // Drop head position in cell space
            float headY = (rid + prog) / grid.y;
            float wobble = 0.19 * sin(g.y * 14.0 + h2.x * 40.0)
                         + 0.09 * sin(g.y * 31.0 + h2.y * 55.0);
            float headWob = 0.19 * sin(headY * 14.0 + h2.x * 40.0)
                          + 0.09 * sin(headY * 31.0 + h2.y * 55.0);
            float baseX = (cid + 0.5 + (h2.z - 0.5) * 0.45) / grid.x;
            float pathX = baseX + wobble / grid.x;
            float headX = baseX + headWob / grid.x;

            // Fade smoothly near cell entry/exit
            float life = smoothstep(0.0, 0.08, prog) * (1.0 - smoothstep(0.88, 1.0, prog));

            // Main sliding drop (teardrop silhouette: tapered tail above, rounded front below)
            float r = mix(0.0085, 0.0155, h2.y) / sqrt(grid.x / 10.0) * life;
            if (r > 0.001) {
                vec2 d = (g - vec2(headX, headY)) / r;
                float st = 1.48;
                float py = d.y < 0.0 ? d.y / st : d.y / (1.0 + (st - 1.0) * 0.3);
                float taper = 1.0 + max(-py, 0.0) * (st - 1.0) * 0.55;
                vec2 q = vec2(d.x * taper, py);
                float l = length(q);
                float aa = max(1.5 / (r * resY), 0.025);
                float m = 1.0 - smoothstep(1.0 - aa, 1.0 + aa, l);
                if (m > res.mask) {
                    res.mask = m;
                    res.normal = q * 0.88;
                    res.radius = r;
                }
            }

            // Cleared condensation trail above the drop (heals exponentially with height above head)
            float above = headY - g.y;
            if (above > -r && above < (0.85 / grid.y)) {
                float distToPath = abs(g.x - pathX);
                float trailHalfW = r * mix(1.05, 0.62, sat(above * grid.y * 1.4));
                float heal = exp(-max(above, 0.0) * grid.y * 2.15) * life;
                float tr = (1.0 - smoothstep(trailHalfW * 0.6, trailHalfW * 1.45, distToPath))
                         * smoothstep(-r * 0.4, r * 0.6, above) * heal;
                res.trail = max(res.trail, tr);

                // Tiny shed droplets left along the trail
                if (above > r * 1.4 && distToPath < r * 1.6) {
                    float beadFreq = 58.0;
                    float bid = floor(g.y * beadFreq);
                    vec3 bh = hash32(vec2(bid + cid * 7.1, rid * 3.3 + seed));
                    if (bh.x < 0.62) {
                        float br = mix(0.0022, 0.0046, bh.y * bh.y) * sat(heal * 1.25);
                        if (br > 0.0004) {
                            vec2 bc = vec2(pathX + (bh.z - 0.5) * r * 0.7, (bid + 0.5 + (bh.y - 0.5) * 0.35) / beadFreq);
                            vec2 bd = (g - bc) / br;
                            float bl = length(bd);
                            float baa = max(1.5 / (br * resY), 0.05);
                            float bm = (1.0 - smoothstep(1.0 - baa, 1.0 + baa, bl)) * smoothstep(0.05, 0.2, heal);
                            if (bm > res.mask) {
                                res.mask = bm;
                                res.normal = bd * 0.82;
                                res.radius = br;
                            }
                        }
                    }
                }
            }
        }
    }
    return res;
}

// Static medium drops resting on the glass, gently appearing & coalescing
DropResult staticDropsLayer(vec2 g, float t, float scale, float seed, float density, float resY) {
    DropResult res;
    res.normal = vec2(0.0);
    res.mask = 0.0;
    res.trail = 0.0;
    res.radius = 0.0;

    vec2 p = g * scale;
    vec2 id = floor(p);
    vec2 f = fract(p) - 0.5;
    vec3 h = hash32(id + seed);
    if (h.x > density) return res;

    // Gentle grow-in cycle
    float cyc = fract(t * (0.012 + 0.015 * h.y) + h.z);
    float grow = smoothstep(0.0, 0.14, cyc) * (1.0 - smoothstep(0.92, 1.0, cyc));
    float rad = mix(0.14, 0.34, h.z * h.z) * grow;
    if (rad < 0.04) return res;

    vec2 c = (h.xy - 0.5) * (1.0 - 2.0 * rad) * 0.85;
    vec2 d = (f - c) / rad;
    float l = length(d);
    float aa = max(1.5 * scale / (rad * resY), 0.035);
    res.mask = 1.0 - smoothstep(1.0 - aa, 1.0 + aa, l);
    res.normal = d * 0.85;
    res.radius = rad / scale;
    res.trail = (1.0 - smoothstep(0.8, 1.45, l)) * 0.85;
    return res;
}

// Micro condensation beads (ported from microDrop in Shaders.metal)
struct Bead {
    vec2 n;
    float mask;
};

Bead microDrop(vec2 g, float scale, float seed, float fogVal, float resY) {
    vec2 p = g * scale;
    vec2 id = floor(p);
    vec2 f = fract(p) - 0.5;
    vec3 h = hash32(id + seed);
    float rad = mix(0.14, 0.34, h.z * h.z);
    vec2 c = (h.xy - 0.5) * (1.0 - 2.0 * rad);
    float presence = smoothstep(0.22, 0.78, fogVal);
    float exists = step(hash12(id * 1.37 + seed + 3.3), presence * 0.78);
    vec2 d = (f - c) / rad;
    float l = length(d);
    float aa = max(1.5 * scale / (rad * resY), 0.05);
    Bead b;
    b.mask = (1.0 - smoothstep(1.0 - aa, 1.0 + aa, l)) * exists;
    b.n = d * 0.85;
    return b;
}

// ───────────────────────── main shader ─────────────────────────

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec2 res = max(iResolution.xy, vec2(1.0));
    vec2 uvScreen = fragCoord / res;
    // Ghostty Metal backend passes top-down fragCoord (y = 0 at top, 1 at bottom)
    vec2 uvTop = uvScreen;
    float aspect = res.x / res.y;
    float t = iTime;

    // 3-plane slow handheld camera parallax (far scene, bokeh/neon, glass pane)
    vec2 drift = vec2(
        sin(t * 0.073) * 0.55 + sin(t * 0.131 + 1.7) * 0.45,
        cos(t * 0.061 + 0.8) * 0.55 + sin(t * 0.109 + 2.4) * 0.45
    ) * RAIN_CAMERA_DRIFT;

    vec2 uvFar   = (uvTop - 0.5) / 1.015 + 0.5 + drift * 0.005;
    vec2 uvMid   = (uvTop - 0.5) / 1.025 + 0.5 + drift * 0.012;
    vec2 uvGlass = (uvTop - 0.5) / 1.035 + 0.5 + drift * 0.022;

    vec2 gFar   = vec2(uvFar.x * aspect, uvFar.y);
    vec2 gMid   = vec2(uvMid.x * aspect, uvMid.y);
    vec2 gGlass = vec2(uvGlass.x * aspect, uvGlass.y);

    // ── Water drops & wiped trails on the pane
    DropResult s1 = slidingDropsLayer(gGlass, t, vec2(11.0, 1.15), 1.00, 1.3, RAIN_HEAVY, res.y);
    DropResult s2 = slidingDropsLayer(gGlass, t, vec2(18.0, 1.75), 0.72, 27.9, RAIN_HEAVY, res.y);
    DropResult st1 = staticDropsLayer(gGlass, t, 26.0, 5.7, mix(0.28, 0.44, RAIN_HEAVY), res.y);
    DropResult st2 = staticDropsLayer(gGlass, t, 46.0, 41.2, mix(0.26, 0.42, RAIN_HEAVY), res.y);

    // Combine drops (largest mask wins for crisp optical refraction)
    float dropMask = s1.mask;
    vec2  dropN    = s1.normal;
    float dropR    = s1.radius;

    if (s2.mask > dropMask) { dropMask = s2.mask; dropN = s2.normal; dropR = s2.radius; }
    if (st1.mask > dropMask) { dropMask = st1.mask; dropN = st1.normal; dropR = st1.radius; }
    if (st2.mask > dropMask) { dropMask = st2.mask; dropN = st2.normal; dropR = st2.radius; }

    float wiped = sat(max(max(s1.trail, s2.trail), max(st1.trail, st2.trail)));

    // ── Condensation / mist map (uneven patches, thicker towards bottom of pane)
    float baseFog = mix(0.55, 1.0, smoothstep(0.25, 0.75, fbm(gGlass * 1.35 + 7.3, 4)));
    baseFog *= mix(0.82, 1.0, uvGlass.y);
    float smudge = fbm(gGlass * 4.0 + 11.0, 3);
    float fog = sat(baseFog * RAIN_FOG_STRENGTH * (0.78 + 0.35 * smudge) * (1.0 - wiped * 0.96));

    // ── Blurred background seen through condensation
    vec3 blurCol = evalScene(gFar, gMid, t, aspect, 1.0);
    float lum = dot(blurCol, vec3(0.2126, 0.7152, 0.0722));
    vec3 fogCol = blurCol * 0.82 + lum * 0.12 + vec3(0.008, 0.010, 0.014);

    // ── Sharp background (computed when glass is cleared or inside drops)
    vec3 clearCol = fogCol;
    if (fog < 0.98) {
        vec2 filmRipple = vec2(vnoise(gGlass * 55.0) - 0.5, vnoise(gGlass * 55.0 + 5.2) - 0.5) * 0.004 * wiped;
        clearCol = evalScene(gFar + filmRipple, gMid + filmRipple, t, aspect, 0.0) * (1.0 - 0.12 * wiped);
        // Falling rain curtain outside, illuminated by the lights behind it
        vec3 rainLight = blurCol / (1.0 + lum * 1.5);
        clearCol += rainCurtain(vec2(uvTop.x * aspect, uvTop.y), t, RAIN_HEAVY) * rainLight * mix(1.0, 2.2, RAIN_HEAVY);
    }

    vec3 glass = mix(clearCol, fogCol, fog);

    // ── Micro condensation beads on the fogged pane
    Bead b1 = microDrop(gGlass, 92.0,  0.0, fog, res.y);
    Bead b2 = microDrop(gGlass, 155.0, 13.7, fog, res.y);
    if (b1.mask > 0.001 || b2.mask > 0.001) {
        Bead b = b1.mask >= b2.mask ? b1 : b2;
        float bStrength = b1.mask >= b2.mask ? 0.85 : 0.65;
        float bnz = sqrt(sat(1.0 - dot(b.n, b.n)));
        float bedge = 1.0 - bnz;
        vec2 brefr = -b.n * 0.022;
        vec3 bcol = evalScene(gFar + brefr, gMid + brefr, t, aspect, 0.0);
        bcol *= 1.0 - smoothstep(0.25, 0.85, bedge) * 0.85;
        glass = mix(glass, bcol * 1.05, b.mask * bStrength);
    }

    // ── Main & trail water drops: inverted lens refraction + dark TIR rim + specular + lower glow
    vec3 rainCol = glass;
    if (dropMask > 0.001) {
        float nz = sqrt(sat(1.0 - dot(dropN, dropN)));
        vec3 n = normalize(vec3(dropN, max(nz, 0.08)));
        float edge = 1.0 - n.z;

        // Inverted refraction through the curved drop lens
        float refrAmt = 0.032 + dropR * 2.2;
        vec2 refrOff = -n.xy * refrAmt;
        vec3 dropCol = evalScene(gFar + refrOff, gMid + refrOff, t, aspect, 0.0) * 1.12;

        // Dark rim (total internal reflection)
        dropCol *= 1.0 - smoothstep(0.18, 0.72, edge) * 0.86;

        // Crisp specular highlight
        vec3 L = normalize(vec3(-0.35, -0.75, 0.55));
        float spec = pow(sat(dot(n, L)), 120.0);
        dropCol += spec * (0.04 + lum * 0.85);

        // Back-light gathered at the lower edge of the drop
        float lower = sat(n.y * 1.5) * smoothstep(0.12, 0.45, edge) * (1.0 - smoothstep(0.50, 0.82, edge));
        dropCol += lower * blurCol * 0.75;

        rainCol = mix(glass, dropCol, dropMask);
    }

    // ── Filmic tone mapping, vignette & subtle grain (from Shaders.metal)
    rainCol = aces(rainCol * 1.15);
    vec2 vc = (uvTop - 0.5) * vec2(aspect, 1.0) / max(aspect, 1.0);
    rainCol *= 1.0 - smoothstep(0.25, 0.88, length(vc)) * 0.42;
    float grain = hash12(fragCoord + fract(t * 7.13) * 1000.0) - 0.5;
    rainCol = max(rainCol + grain * 0.004, 0.0);

    // ── Composite behind Ghostty terminal content with crisp text legibility
    vec4 term = texture(iChannel0, uvScreen);

    // Softly compress bright highlights so light terminal text remains readable everywhere
    vec3 bg = rainCol * RAIN_BRIGHTNESS;
    float maxC = max(bg.r, max(bg.g, bg.b));
    bg /= (1.0 + maxC * RAIN_DIM_TEXT);
    bg = mix(iBackgroundColor * 0.55, bg, 0.92);

    // Separate default background pixels from text, cursor and colored UI cells
    vec3 termStraight = term.rgb / max(term.a, 0.001);
    float distPremul   = length(term.rgb - iBackgroundColor * term.a);
    float distStraight = length(termStraight - iBackgroundColor);
    float bgDiff       = min(distPremul, distStraight);
    float fgMask       = smoothstep(0.015, 0.14, bgDiff);

    vec3 finalRgb = mix(bg, termStraight, fgMask);
    fragColor = vec4(finalRgb, 1.0);
}
