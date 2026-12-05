// =============================================================================
// Rain on a Fogged Window — Skyscrapers — Ghostty Custom Shader
// Faithful port of TowersWorld ("Skyscrapers") from https://github.com/mariuszostrowski/rain
// =============================================================================
//
// Customization knobs:
//   RAIN_BRIGHTNESS          : Overall brightness multiplier (1.0 = exact match to rain repo)
//   RAIN_FOG_STRENGTH        : Strength of window condensation / mist (0.0 .. 1.0)
//   RAIN_HEAVY               : 0.0 = gentle rain, 1.0 = heavy downpour
//   RAIN_CAMERA_DRIFT        : 0.0 = still camera, 1.0 = subtle handheld parallax drift
//   RAIN_DIM_TEXT            : Optional highlight compression for terminal text (0.0 = exact match)
//   SKYSCRAPERS_BEACON_BLINK : 1.0 = blinking red aviation lights, 0.0 = steady glow
// =============================================================================

#define RAIN_BRIGHTNESS          0.62
#define RAIN_FOG_STRENGTH        0.88
#define RAIN_HEAVY               0.28
#define RAIN_CAMERA_DRIFT        1.0
#define RAIN_DIM_TEXT            0.22
#define SKYSCRAPERS_BEACON_BLINK 1.0

const float PI = 3.14159265359;

// ───────────────────────── utilities & color space ─────────────────────────

float sat(float x) { return clamp(x, 0.0, 1.0); }
vec3  sat3(vec3 x) { return clamp(x, 0.0, 1.0); }

// Exact linear -> sRGB transfer curve (matches Metal's .bgra8Unorm_srgb output)
vec3 linearToSRGB(vec3 c) {
    c = max(c, vec3(0.0));
    return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), c));
}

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
// Matches BokehField / Shaders.metal in linear light space.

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
    float rEff = radius * mix(1.0, 1.10, blurAmt);
    vec2 diff = g - center;
    float maxR = rEff * mix(1.14, 2.80, blurAmt);
    if (dot(diff, diff) > maxR * maxR) return vec3(0.0);

    vec2 p = diff / max(rEff, 1e-4);

    // Through condensation: luminous frosted disc + wide misty scatter halo
    if (blurAmt > 0.5) {
        float d = length(p);
        float disc = (1.0 - smoothstep(0.84, 1.12, d)) * (0.80 + 0.22 * smoothstep(0.45, 0.94, d));
        float halo = exp(-d * d * 0.55) * 0.26;
        return color * intensity * (disc * 0.64 + halo);
    }

    vec2 halfWin = max(vec2(aspect * 0.5, 0.5), vec2(0.01));
    vec2 catDir = (center - halfWin) / halfWin;
    float cat = length(catDir);
    vec2 cdir = cat > 1e-3 ? catDir / cat : vec2(0.0);
    float catAmt = smoothstep(0.40, 1.35, cat) * 0.42;
    float rot = seed * 6.2831;
    const vec3 chroma = vec3(1.008, 1.0, 0.990);

    vec3 col = vec3(0.0);
    for (int c = 0; c < 3; c++) {
        vec2 q = p * chroma[c];
        float d1 = apertureDist(q, 7.0, rot, 0.76);
        float d2 = length(q + cdir * catAmt);
        float d = max(d1, d2);
        float body = 1.0 - smoothstep(0.95, 1.03, d);
        float rim = smoothstep(0.55, 0.96, d) * 0.45;
        float rings = 1.0 + 0.025 * sin(d * 36.0 + seed * 20.0);
        float dust = 0.95 + 0.05 * vnoise(q * 9.0 + seed * 50.0);
        col[c] = body * (0.78 + rim) * rings * dust;
    }
    return col * color * intensity;
}

// Infrequent, irregular blink for round neon bokeh lights.
// Each long time slot independently rolls whether a blink occurs, with a
// randomized speed ranging from the original snappy max speed (minDur)
// down to a slow, lazy fade (maxDur).
float irregularBokehBlink(float t, float seed, float slotDur, float activeProb,
                          float dimLevel, float minDur, float maxDur) {
    float raw = t + seed * 53.7;
    float slot = floor(raw / slotDur);
    float localT = raw - slot * slotDur;

    vec3 rh = hash32(vec2(slot * 1.37 + seed * 17.3, seed * 31.1 + 4.7));
    if (rh.x > activeProb) return 1.0;

    float speedU = rh.y;
    float dur = min(mix(minDur, maxDur, speedU), slotDur * 0.78);
    float margin = 0.06 * slotDur;
    float start = mix(margin, max(margin + 0.01, slotDur - margin - dur), rh.z);
    // Faster blinks have crisp edges (matching original max speed); slower blinks fade gently
    float edge = dur * mix(0.11, 0.38, speedU);
    float dip = smoothstep(start, start + edge, localT)
              * (1.0 - smoothstep(start + dur - edge, start + dur, localT));
    return mix(1.0, dimLevel, dip);
}

// ───────────────────────── Skyscrapers scene (linear light) ─────────────────────────
// Direct port of TowersWorld.swift + towersBackground / facadeColor in Shaders.metal

vec3 crownColor(float idx) {
    if (idx < 1.5) return vec3(1.00, 0.86, 0.56); // warm gold -> cream in sRGB
    if (idx < 2.5) return vec3(0.58, 0.76, 0.98); // icy sky blue
    if (idx < 3.5) return vec3(0.96, 0.95, 0.96); // soft milky white
    if (idx < 4.5) return vec3(0.36, 0.62, 0.98); // powder blue
    return vec3(1.00, 0.34, 0.54);                // dusty rose pink
}

// Luminous cool slate-navy night sky (calibrated to skyscrap.jpg Top RGB)
vec3 evalTowersSky(vec2 g, float t, float hz) {
    float y = g.y;
    float up = sat((hz - y) / max(hz, 0.01));
    vec3 col = vec3(0.014, 0.018, 0.032) * (0.60 + 0.40 * up)
             + vec3(0.026, 0.032, 0.056) * exp(-abs(y - hz) * 6.5)
             + vec3(0.022, 0.014, 0.008) * exp(-abs(y - hz) * 22.0);
    float clouds = smoothstep(0.45, 0.80, fbm(vec2(g.x * 1.6 + 3.0 + t * 0.004, y * 5.0 + 1.0), 4))
                 * exp(-max(hz - y, 0.0) * 4.5) * step(y, hz + 0.04);
    col += clouds * vec3(0.018, 0.021, 0.032);
    float below = smoothstep(hz - 0.003, hz + 0.025, y);
    vec3 gap = vec3(0.007, 0.009, 0.015) + vec3(0.012, 0.015, 0.024) * exp(-max(y - hz, 0.0) * 10.0);
    return mix(col, gap, below);
}

// Fine defocused skyscraper facade in linear space (2x2 Gaussian window bokeh)
vec3 evalFacade(float u, float floorsFromTop, float cols, float seed,
                float pLit, float office, float bright, float haze,
                float crown, float sideMask, float t, float blurAmt) {
    vec2 c = vec2(u * cols, floorsFromTop);
    vec2 baseId = floor(c - 0.5);

    // Compact optical defocus kernel so fine windows look softly out-of-focus
    float sigma = mix(0.32 + haze * 0.16, 0.56, blurAmt);
    float inv2s2 = 0.5 / (sigma * sigma);

    vec3 winAccum = vec3(0.0);
    float floorOfficeGlow = 0.0;

    for (int oy = 0; oy <= 1; oy++) {
        float rowId = baseId.y + float(oy);
        if (rowId < 0.0) continue;

        bool litFloor = hash12(vec2(rowId * 1.7 + seed, seed * 3.1)) < office;
        float dy = c.y - (rowId + 0.5);
        float wy = exp(-dy * dy * inv2s2 * 1.35);

        if (litFloor) {
            floorOfficeGlow += wy * 0.42;
        }

        for (int ox = 0; ox <= 1; ox++) {
            float colId = baseId.x + float(ox);
            if (colId < 0.0 || colId >= cols) continue;

            vec2 wid = vec2(colId, rowId);
            float dx = c.x - (colId + 0.5);
            float w = exp(-dx * dx * inv2s2) * wy;

            float period = 60.0 + 180.0 * hash12(wid + seed * 0.37);
            float epoch = floor((t + period * hash12(wid * 1.9 + seed)) / period);
            float hw = hash12(vec2(wid.x * 3.1 + seed * 7.0 + epoch * 13.7, wid.y * 1.3 + seed));
            float lit = litFloor ? step(hw, 0.92) : step(hw, pLit);

            if (lit > 0.5) {
                float tint = hash12(vec2(wid.x + seed * 2.0, wid.y * 2.3));
                // Exact Shaders.metal facadeColor window tints
                vec3 wcol = (litFloor || tint < 0.35) ? vec3(0.78, 0.90, 1.00)
                          : (tint > 0.93 ? vec3(0.70, 1.00, 0.82) : vec3(1.00, 0.70, 0.38));
                float level = 0.55 + 0.45 * hash12(vec2(wid.x * 0.7 + 3.0, wid.y * 0.9 + seed * 5.0));
                winAccum += w * level * wcol;
            }
        }
    }

    vec3 winLight = winAccum * mix(1.05, 0.68, blurAmt)
                  + vec3(0.78, 0.90, 1.00) * floorOfficeGlow * 0.45;

    float sideDim = mix(1.0, 0.55, sideMask);
    vec3 e = winLight * bright * sideDim;

    // Illuminated rooftop crown band (top ~3.2 floors, exact Shaders.metal)
    if (crown > 0.5 && floorsFromTop < 4.5) {
        float cSoft = mix(0.6, 1.4, blurAmt);
        float cMask = 1.0 - smoothstep(2.0 - cSoft * 0.3, 3.2 + cSoft, floorsFromTop);
        e += crownColor(crown) * bright * 0.90 * cMask * mix(1.0, 0.65, sideMask);
    }

    // Near-black architectural glass catching city glow + cool slate-blue distance haze
    float gradUp = exp(-floorsFromTop * 0.025);
    vec3 glassBase = vec3(0.008, 0.010, 0.016) * (0.45 + 0.55 * gradUp) * (1.0 - haze * 0.6)
                   + vec3(0.016, 0.020, 0.034) * haze * 0.85;
    e += glassBase * mix(1.0, 0.72, sideMask);

    return e;
}

vec4 evalTowerLayer(vec2 g, float t, float aspect, float blurAmt,
                    float cellW, float phase, float yMin, float yMax,
                    float density, float haze, float brightScale,
                    float floorH, float colW, float crownProb,
                    float heroMode, float layerSeed) {
    float vx = aspect * 0.50;
    float gx = g.x + phase;
    float baseCid = floor(gx / cellW);
    float dofEdge = mix(0.009 + haze * 0.008, 0.024, blurAmt);

    vec3 outCol = vec3(0.0);
    float outA = 0.0;

    for (int dx = -1; dx <= 1; dx++) {
        float cid = baseCid + float(dx);
        vec3 h1 = hash32(vec2(cid * 1.31 + layerSeed, layerSeed * 2.17 + 4.3));
        vec3 h2 = hash32(vec2(cid * 2.73 + 9.1, layerSeed * 3.91 + 1.7));

        if (h1.x > density) continue;

        float center = (cid + 0.5 + (h1.y - 0.5) * 0.28) * cellW - phase;
        float xn = center / max(aspect, 0.01);

        if (heroMode > 0.5) {
            bool isEdge = abs(xn - 0.5) > 0.32;
            bool isHero = abs(xn - 0.52) < 0.09;
            if (!isEdge && !isHero) continue;
        }

        float halfW = cellW * mix(0.32, 0.46, h1.z);
        float x0 = center - halfW;
        float x1 = center + halfW;

        if (g.x < x0 - dofEdge * 2.0 || g.x > x1 + dofEdge * 2.0) continue;

        float hSkew = pow(max(h2.x, 1e-4), 1.35);
        float yTop = mix(yMin, yMax, hSkew);

        if (g.y < yTop - dofEdge * 2.0) continue;

        float mx = smoothstep(x0 - dofEdge, x0 + dofEdge, g.x)
                 * (1.0 - smoothstep(x1 - dofEdge, x1 + dofEdge, g.x));
        float my = smoothstep(yTop - dofEdge, yTop + dofEdge, g.y);
        float alpha = mx * my;
        if (alpha < 0.002) continue;

        float u = sat((g.x - x0) / max(x1 - x0, 1e-4));
        float floorsFromTop = max(g.y - yTop, 0.0) / max(floorH, 1e-4);

        float sideMask = 0.0;
        if (center < vx - 0.08) {
            sideMask = smoothstep(0.76, 0.82, u);
        } else if (center > vx + 0.08) {
            sideMask = 1.0 - smoothstep(0.18, 0.24, u);
        }

        float cols = max(floor((x1 - x0) / max(colW, 1e-4)), 5.0);
        float pLit = mix(0.08, 0.28, h2.y);
        float office = mix(0.02, 0.16, h2.z);
        // Subtle linear brightness so buildings read as atmospheric dark silhouettes with delicate lights
        float bright = mix(0.06, 0.14, hash12(vec2(cid, layerSeed + 19.3))) * brightScale;
        float crown = (h2.x < 0.55 && hash12(vec2(cid * 4.1, layerSeed + 7.7)) < crownProb)
                    ? (1.0 + floor(hash12(vec2(cid * 6.3, layerSeed + 31.1)) * 4.999))
                    : 0.0;

        vec3 fcol = evalFacade(u, floorsFromTop, cols, cid * 3.7 + layerSeed * 13.0,
                               pLit, office, bright, haze, crown, sideMask, t, blurAmt);

        if (alpha > outA) {
            outCol = fcol;
            outA = alpha;
        }
    }

    return vec4(outCol, outA);
}

// Soft defocused glowing rooftop crown bar (linear space)
vec3 softCrownBar(vec2 g, vec2 center, vec2 halfSize, vec3 col, float intensity, float blurAmt) {
    vec2 d = abs(g - center) - halfSize;
    float dist = length(max(d, 0.0)) + min(max(d.x, d.y), 0.0);
    float edge = mix(0.018, 0.036, blurAmt);
    float fill = 1.0 - smoothstep(-edge * 0.5, edge, dist);
    float glow = exp(-max(dist, 0.0) / mix(0.032, 0.060, blurAmt)) * 0.35;
    return col * intensity * (fill * 0.85 + glow);
}

vec3 evalSkyscrapersScene(vec2 gFar, vec2 gMid, float t, float aspect, float blurAmt) {
    float hz = 0.52;
    float ax = aspect;

    // ── Front-to-back opaque skyscraper layers (5 depth tiers, fine realistic window scale)
    vec3 col = vec3(0.0);
    float T = 1.0;

    // Layer 0: Tall hero central tower + flanking left/right edge towers
    {
        vec4 L = evalTowerLayer(gMid, t, ax, blurAmt,
                                0.34, 0.04, -0.05, 0.12, 0.84, 0.10, 1.15,
                                0.014, 0.014, 0.18, 1.0, 1.0);
        col += T * L.rgb * L.a;
        T *= (1.0 - L.a);
    }

    // Layer 1: Near mid-rise blocks filling the bottom so no street shows
    if (T > 0.01) {
        vec4 L = evalTowerLayer(gMid, t, ax, blurAmt,
                                0.25, 0.11, 0.56, 0.80, 0.90, 0.18, 1.05,
                                0.012, 0.012, 0.35, 0.0, 2.0);
        col += T * L.rgb * L.a;
        T *= (1.0 - L.a);
    }

    // Layer 2: Mid-distance tall towers across the skyline
    if (T > 0.01) {
        vec4 L = evalTowerLayer(gMid, t, ax, blurAmt,
                                0.19, 0.08, 0.14, 0.48, 0.76, 0.32, 0.92,
                                0.010, 0.010, 0.32, 0.0, 3.0);
        col += T * L.rgb * L.a;
        T *= (1.0 - L.a);
    }

    // Layer 3: Far dense city fading into cool slate-blue haze
    if (T > 0.01) {
        vec4 L = evalTowerLayer(gFar, t, ax, blurAmt,
                                0.12, 0.05, 0.24, 0.55, 0.88, 0.56, 0.68,
                                0.008, 0.008, 0.20, 0.0, 4.0);
        col += T * L.rgb * L.a;
        T *= (1.0 - L.a);
    }

    // Layer 4: Distant horizon wall of buildings
    if (T > 0.01) {
        vec4 L = evalTowerLayer(gFar, t, ax, blurAmt,
                                0.08, 0.02, 0.36, 0.54, 0.95, 0.78, 0.44,
                                0.0065, 0.0065, 0.0, 0.0, 5.0);
        col += T * L.rgb * L.a;
        T *= (1.0 - L.a);
    }

    // Cool blue-slate night sky behind and between towers
    if (T > 0.005) {
        col += T * evalTowersSky(gFar, t, hz);
    }

    // Iconic soft glowing rooftop crowns (bottom-center icy-blue, upper-left white, lower-left pale blue)
    col += softCrownBar(gMid, vec2(ax * 0.54, 0.92), vec2(ax * 0.14, 0.036), vec3(0.55, 0.78, 1.00), 0.36, blurAmt);
    col += softCrownBar(gMid, vec2(ax * 0.31, 0.27), vec2(ax * 0.055, 0.016), vec3(0.95, 0.96, 1.00), 0.24, blurAmt);
    col += softCrownBar(gMid, vec2(ax * 0.08, 0.75), vec2(ax * 0.055, 0.018), vec3(0.72, 0.82, 0.94), 0.22, blurAmt);

    // ── Lush bokeh field in linear space (ACES + sRGB produces exact skyscrap.jpg pastel/coral tones!)

    // 1. Red aviation lights clustered along the upper-mid skyline (y = 0.24..0.52)
    for (int i = 0; i < 20; i++) {
        float fi = float(i);
        vec3 h1 = hash32(vec2(fi * 3.71 + 1.4, 8.3));
        vec3 h2 = hash32(vec2(fi * 6.13 + 2.7, 17.9));
        float bx = mix(0.03, 0.97, (fi + 0.12 + 0.76 * h1.x) / 20.0) * ax;
        float by = mix(0.24, 0.52, h1.y);
        float rad = mix(0.028, 0.044, h1.z);

        // Sparse, irregular aviation blink: speed varies from original snappy max (0.65s) to slow (4.2s)
        float slotDur = mix(8.0, 17.0, h2.x);
        float blinkProb = (h2.y < 0.60) ? 0.42 : 0.0;
        float irreg = irregularBokehBlink(t, fi * 0.37 + h2.z, slotDur, blinkProb, 0.36, 0.65, 4.2);
        float level = mix(1.0, irreg, SKYSCRAPERS_BEACON_BLINK);

        // Coral-vermilion aviation beacon (linear -> exact skyscrap.jpg coral-red after ACES+sRGB)
        vec3 avCol = vec3(1.00, 0.12, 0.07);
        float pwr = mix(0.42, 0.86, h2.z) * level;
        col += bokehDisc(gMid, vec2(bx, by), rad, avCol, pwr, h2.z, ax, blurAmt);
    }

    // 2. Crown bokeh discs across the mid-skyline (sky blue, rose pink, cream gold, milky white)
    for (int i = 0; i < 26; i++) {
        float fi = float(i);
        vec3 h1 = hash32(vec2(fi * 4.91 + 5.2, 12.1));
        vec3 h2 = hash32(vec2(fi * 7.23 + 1.8, 23.4));
        float bx = mix(0.03, 0.97, (fi + 0.10 + 0.80 * h1.x) / 26.0) * ax;
        float by = mix(0.28, 0.74, h1.y);
        float rad = mix(0.030, 0.048, h1.z);
        float cIdx = 1.0 + floor(h2.x * 4.999);
        vec3 cCol = crownColor(cIdx);
        // Irregular blink speed (0.8s snappy max .. 5.5s slow fade) + gentle ambient drift
        float driftGlow = 0.90 + 0.10 * vnoise(vec2(t * 0.07 + fi * 3.1, h2.z * 11.0));
        float irregDip = irregularBokehBlink(t, fi * 0.53 + h2.z + 5.1, mix(13.0, 24.0, h2.y), 0.32, 0.62, 0.80, 5.5);
        float pwr = mix(0.20, 0.48, h2.y) * driftGlow * irregDip;
        col += bokehDisc(gMid, vec2(bx, by), rad, cCol, pwr, h2.z, ax, blurAmt);
    }

    // 3. Occasional warm window bokeh in the lower city
    for (int i = 0; i < 8; i++) {
        float fi = float(i);
        vec3 h1 = hash32(vec2(fi * 5.17 + 9.3, 31.7));
        vec3 h2 = hash32(vec2(fi * 8.41 + 3.1, 41.2));
        float bx = mix(0.05, 0.95, (fi + 0.15 + 0.7 * h1.x) / 8.0) * ax;
        float by = mix(0.56, 0.94, h1.y);
        float rad = mix(0.024, 0.038, h1.z);
        vec3 wCol = mix(vec3(1.00, 0.80, 0.55), vec3(0.60, 0.80, 1.00), step(0.68, h2.x));
        float pwr = mix(0.14, 0.30, h2.y);
        col += bokehDisc(gMid, vec2(bx, by), rad, wCol, pwr, h2.z, ax, blurAmt);
    }

    return col;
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

// ───────────────────────── realistic water drops & sparse trickles ─────────────────────────
// Mirrors DropSimulation.swift:
//   - Most drops rest quietly on the glass in multiple sizes
//   - Every few seconds, 1..3 heavy plump teardrops break loose, zip rapidly
//     downward with stick-slip pauses (1.6..3.8 s), sweep resting drops clean,
//     and leave lingering cleared trails that slowly re-fog over 15..35 s.

struct DropResult {
    vec2  normal;
    float mask;
    float trail;      // condensation wiped away (0..1)
    float freshTrail; // recently swept path (suppresses static resting drops)
    float radius;
};

DropResult evalTrickleTracks(vec2 g, float t, float aspect, float heavy, float resY) {
    DropResult res;
    res.normal = vec2(0.0);
    res.mask = 0.0;
    res.trail = 0.0;
    res.freshTrail = 0.0;
    res.radius = 0.0;

    const int N_SLOTS = 26;
    float cycleScale = mix(1.25, 0.55, heavy);

    for (int i = 0; i < N_SLOTS; i++) {
        float fi = float(i);
        float baseCycle = mix(40.0, 68.0, hash12(vec2(fi * 3.17, 5.9))) * cycleScale;
        float slotPhase = (fi / float(N_SLOTS)) * baseCycle + hash12(vec2(fi * 7.13, 2.3)) * 12.0;
        float rawTime = t + slotPhase;
        float epoch = floor(rawTime / baseCycle);
        float age = rawTime - epoch * baseCycle;

        vec3 h1 = hash32(vec2(fi * 11.3 + epoch * 5.71, 1.9 + epoch * 0.37));
        vec3 h2 = hash32(vec2(fi * 17.9 + epoch * 3.13, 9.4 + fi * 0.53));
        vec3 h3 = hash32(vec2(fi * 23.1 + epoch * 7.43, 14.2));

        float x0 = mix(0.03, 0.97, h1.x) * aspect;
        float r0 = mix(0.0105, 0.0195, h1.z * h1.z);

        if (abs(g.x - x0) > r0 * 4.2 + 0.028) continue;

        float yStart = mix(0.01, 0.58, h1.y * h1.y);
        float travelDist = mix(0.32, 1.05, h2.x);
        float yEnd = min(1.08, yStart + travelDist);
        float span = max(yEnd - yStart, 0.15);

        float gatherDur = 0.9;
        float slideDur = mix(1.6, 3.8, h2.y) * (span / 0.72);
        float slideT = age - gatherDur;
        float u = sat(slideT / max(slideDur, 0.1));

        float stallFreq = mix(2.0, 4.5, h2.z);
        float stallPhi = h3.x * 6.2831;
        float uWarp = sat(u + (0.86 / (stallFreq * 6.2831)) * (sin(u * stallFreq * 6.2831 + stallPhi) - sin(stallPhi)));
        float moveSpeed = (slideT > 0.0 && slideT < slideDur)
            ? sat(0.5 + 0.5 * cos(u * stallFreq * 6.2831 + stallPhi))
            : 0.0;

        float headY = mix(yStart, yEnd, uWarp);

        float wobAmp = mix(0.0018, 0.0055, h3.y);
        float wobY   = wobAmp * sin(g.y * mix(9.0, 18.0, h3.z) + h3.x * 30.0)
                     + wobAmp * 0.35 * sin(g.y * 29.0 + h2.z * 40.0);
        float wobH   = wobAmp * sin(headY * mix(9.0, 18.0, h3.z) + h3.x * 30.0)
                     + wobAmp * 0.35 * sin(headY * 29.0 + h2.z * 40.0);
        float pathX = x0 + wobY;
        float headX = x0 + wobH;

        float cycleFade = smoothstep(baseCycle, baseCycle - 4.5, age);

        float growIn = smoothstep(0.0, gatherDur, age);
        float afterSlide = max(slideT - slideDur, 0.0);
        float stopFade = (yEnd < 1.01) ? (1.0 - smoothstep(3.0, 14.0, afterSlide)) : 1.0;
        float rHead = r0 * mix(0.55, 1.0, growIn) * mix(1.0, 0.82, uWarp) * stopFade * cycleFade;

        if (rHead > 0.0012 && headY < 1.05 && abs(g.y - headY) < rHead * 2.4) {
            vec2 d = (g - vec2(headX, headY)) / rHead;
            float st = mix(1.22, 1.72, moveSpeed);
            float py = d.y < 0.0 ? d.y / st : d.y / (1.0 + (st - 1.0) * 0.25);
            float taper = 1.0 + max(-py, 0.0) * (st - 1.0) * 0.65;
            vec2 q = vec2(d.x * taper, py);
            float l = length(q);
            float aa = max(1.4 / (rHead * resY), 0.020);
            float m = 1.0 - smoothstep(1.0 - aa, 1.0 + aa, l);
            if (m > res.mask) {
                res.mask = m;
                res.normal = q * 0.92;
                res.radius = rHead;
            }
        }

        if (slideT > 0.0 && g.y >= yStart - r0 && g.y <= headY + r0 * 0.4) {
            float distToPath = abs(g.x - pathX);
            float fracAlong = sat((g.y - yStart) / span);
            float passAge = max(age - (gatherDur + slideDur * fracAlong), 0.0);
            float reFogTime = mix(22.0, 48.0, h3.z) * cycleScale;
            float ageFade = exp(-passAge / reFogTime) * cycleFade;

            float trailHalfW = r0 * mix(0.92, 0.72, fracAlong) * mix(0.95, 0.65, sat(passAge / (reFogTime * 1.4)));
            float endCap = smoothstep(yStart - r0 * 0.5, yStart + r0 * 0.8, g.y)
                         * (1.0 - smoothstep(headY - r0 * 0.2, headY + r0 * 0.5, g.y));
            float tr = (1.0 - smoothstep(trailHalfW * 0.70, trailHalfW * 1.15, distToPath)) * endCap * ageFade;
            res.trail = max(res.trail, tr);

            float fresh = tr * exp(-passAge / 9.0);
            res.freshTrail = max(res.freshTrail, fresh);

            if (g.y < headY - r0 * 1.5 && distToPath < r0 * 1.3 && ageFade > 0.12) {
                float beadFreq = 46.0;
                float bid = floor(g.y * beadFreq);
                vec3 bh = hash32(vec2(bid + fi * 13.7, epoch * 5.3 + 4.1));
                if (bh.x < 0.48) {
                    float evap = sat(1.0 - passAge / mix(12.0, 28.0, bh.y));
                    float br = mix(0.0018, 0.0044, bh.y * bh.y) * evap * cycleFade;
                    if (br > 0.0005) {
                        vec2 bc = vec2(pathX + (bh.z - 0.5) * r0 * 0.75,
                                       (bid + 0.5 + (bh.y - 0.5) * 0.42) / beadFreq);
                        vec2 bd = (g - bc) / br;
                        float bl = length(bd);
                        float baa = max(1.4 / (br * resY), 0.045);
                        float bm = 1.0 - smoothstep(1.0 - baa, 1.0 + baa, bl);
                        if (bm > res.mask) {
                            res.mask = bm;
                            res.normal = bd * 0.86;
                            res.radius = br;
                        }
                    }
                }
            }
        }
    }

    return res;
}

DropResult staticDropsLayer(vec2 g, float t, float scale, float seed, float density, float sag, float resY) {
    DropResult res;
    res.normal = vec2(0.0);
    res.mask = 0.0;
    res.trail = 0.0;
    res.freshTrail = 0.0;
    res.radius = 0.0;

    vec2 p = g * scale;
    vec2 id = floor(p);
    vec2 f = fract(p) - 0.5;
    vec3 h = hash32(id + seed);
    if (h.x > density) return res;

    float cyc = fract(t * (0.006 + 0.010 * h.y) + h.z);
    float grow = smoothstep(0.0, 0.06, cyc) * (1.0 - smoothstep(0.94, 1.0, cyc));
    float rad = mix(0.14, 0.34, h.z * h.z) * grow;
    if (rad < 0.04) return res;

    vec2 c = (h.xy - 0.5) * (1.0 - 2.0 * rad) * 0.88;
    vec2 d = (f - c) / rad;
    d.y /= (d.y < 0.0 ? sag : 1.0);
    float l = length(d);
    float aa = max(1.4 * scale / (rad * resY), 0.030);
    res.mask = 1.0 - smoothstep(1.0 - aa, 1.0 + aa, l);
    res.normal = d * 0.88;
    res.radius = rad / scale;
    res.trail = (1.0 - smoothstep(0.80, 1.32, l)) * 0.88;
    return res;
}

struct Bead {
    vec2 n;
    float mask;
};

Bead microDrop(vec2 g, float scale, float seed, float presence, float resY) {
    vec2 p = g * scale;
    vec2 id = floor(p);
    vec2 f = fract(p) - 0.5;
    vec3 h = hash32(id + seed);
    float rad = mix(0.12, 0.34, h.z * h.z);
    vec2 c = (h.xy - 0.5) * (1.0 - 2.0 * rad);
    float exists = step(hash12(id * 1.37 + seed + 3.3), presence * 0.82);
    vec2 d = (f - c) / rad;
    float l = length(d);
    float aa = max(1.4 * scale / (rad * resY), 0.045);
    Bead b;
    b.mask = (1.0 - smoothstep(1.0 - aa, 1.0 + aa, l)) * exists;
    b.n = d * 0.85;
    return b;
}

// ───────────────────────── main shader ─────────────────────────

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec2 res = max(iResolution.xy, vec2(1.0));
    vec2 uvScreen = fragCoord / res;
    vec2 uvTop = uvScreen;
    float aspect = res.x / res.y;
    float t = iTime;

    // 3-plane slow handheld camera parallax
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

    // ── Sparse fast trickling drops & lingering cleared trails
    DropResult trk = evalTrickleTracks(gGlass, t, aspect, RAIN_HEAVY, res.y);

    // ── Rich multi-scale static resting drops (swept clean inside fresh trails!)
    float keepStatic = 1.0 - smoothstep(0.18, 0.55, trk.freshTrail);
    DropResult stBig = staticDropsLayer(gGlass, t, 18.0,  3.1, mix(0.12, 0.22, RAIN_HEAVY), 1.16, res.y);
    DropResult stMed = staticDropsLayer(gGlass, t, 31.0, 17.4, mix(0.32, 0.48, RAIN_HEAVY), 1.08, res.y);
    DropResult stSml = staticDropsLayer(gGlass, t, 54.0, 41.2, mix(0.38, 0.54, RAIN_HEAVY), 1.03, res.y);

    stBig.mask *= keepStatic; stBig.trail *= keepStatic;
    stMed.mask *= keepStatic; stMed.trail *= keepStatic;
    stSml.mask *= keepStatic; stSml.trail *= keepStatic;

    float dropMask = trk.mask;
    vec2  dropN    = trk.normal;
    float dropR    = trk.radius;

    if (stBig.mask > dropMask) { dropMask = stBig.mask; dropN = stBig.normal; dropR = stBig.radius; }
    if (stMed.mask > dropMask) { dropMask = stMed.mask; dropN = stMed.normal; dropR = stMed.radius; }
    if (stSml.mask > dropMask) { dropMask = stSml.mask; dropN = stSml.normal; dropR = stSml.radius; }

    float wiped = sat(max(trk.trail, max(stBig.trail, max(stMed.trail, stSml.trail))));

    // ── Condensation / mist map
    float baseFog = mix(0.65, 1.0, smoothstep(0.20, 0.78, fbm(gGlass * 1.35 + 7.3, 4)));
    baseFog *= mix(0.84, 1.0, uvGlass.y);
    float smudge = fbm(gGlass * 4.0 + 11.0, 3);
    float fog = sat(baseFog * RAIN_FOG_STRENGTH * (0.78 + 0.35 * smudge) * (1.0 - wiped * 0.98));

    // ── Linear-space fogged & clear scene (calibrated to skyscrap.jpg milky scatter)
    vec3 blurCol = evalSkyscrapersScene(gFar, gMid, t, aspect, 1.0);
    // Broad ambient light scattered across the frosted glass by the mid-skyline bokeh band
    float midBand = exp(-pow((uvTop.y - 0.46) / 0.22, 2.0));
    blurCol += midBand * vec3(0.050, 0.025, 0.022);
    float lum = dot(blurCol, vec3(0.2126, 0.7152, 0.0722));
    vec3 fogCol = blurCol * 0.82 + lum * 0.14 + vec3(0.018, 0.019, 0.022);

    vec3 clearCol = fogCol;
    if (fog < 0.97) {
        vec2 filmRipple = vec2(vnoise(gGlass * 55.0) - 0.5, vnoise(gGlass * 55.0 + 5.2) - 0.5) * 0.005 * wiped;
        clearCol = evalSkyscrapersScene(gFar + filmRipple, gMid + filmRipple, t, aspect, 0.0) * (1.0 - 0.28 * wiped);
        vec3 rainLight = blurCol / (1.0 + lum * 1.5);
        clearCol += rainCurtain(vec2(uvTop.x * aspect, uvTop.y), t, RAIN_HEAVY) * rainLight * mix(1.1, 2.6, RAIN_HEAVY);
    }

    vec3 glass = mix(clearCol, fogCol, fog);

    // ── Micro condensation beads (exact Shaders.metal scales 90 / 160 / 210)
    float fogPres = smoothstep(0.25, 0.80, fog);
    float wetPres = trk.freshTrail * (1.0 - fog);
    Bead b1 = microDrop(gGlass,  90.0,  0.0, fogPres, res.y);
    Bead b2 = microDrop(gGlass, 160.0, 13.7, fogPres, res.y);
    Bead b3 = microDrop(gGlass, 210.0, 41.3, wetPres, res.y);

    float bestBMask = b1.mask;
    vec2  bestBN    = b1.n;
    float bStrength = 0.90;
    if (b2.mask > bestBMask) { bestBMask = b2.mask; bestBN = b2.n; bStrength = 0.70; }
    if (b3.mask > bestBMask) { bestBMask = b3.mask; bestBN = b3.n; bStrength = 0.80; }

    if (bestBMask > 0.001) {
        float bnz = sqrt(sat(1.0 - dot(bestBN, bestBN)));
        float bedge = 1.0 - bnz;
        vec2 brefr = -bestBN * 0.020;
        vec3 bcol = evalSkyscrapersScene(gFar + brefr, gMid + brefr, t, aspect, 0.0);
        bcol *= 1.0 - smoothstep(0.25, 0.85, bedge) * 0.85;
        glass = mix(glass, bcol * 1.05, bestBMask * bStrength);
    }

    // ── Main & trail water drops (exact Shaders.metal lines 943-953)
    vec3 rainCol = glass;
    if (dropMask > 0.001) {
        float nz = sqrt(sat(1.0 - dot(dropN, dropN)));
        vec3 n = normalize(vec3(dropN, max(nz, 0.08)));
        float edge = 1.0 - n.z;

        float refrAmt = 0.032 + dropR * 2.0;
        vec2 refrOff = -n.xy * refrAmt;
        vec3 dropCol = evalSkyscrapersScene(gFar + refrOff, gMid + refrOff, t, aspect, 0.0) * 1.08;

        dropCol *= 1.0 - smoothstep(0.18, 0.70, edge) * 0.88;

        vec3 L = normalize(vec3(-0.35, -0.75, 0.55));
        float spec = pow(sat(dot(n, L)), 140.0);
        dropCol += spec * (0.03 + lum * 0.80);

        float lower = sat(n.y * 1.5) * smoothstep(0.12, 0.45, edge) * (1.0 - smoothstep(0.50, 0.80, edge));
        dropCol += lower * blurCol * 0.70;

        rainCol = mix(glass, dropCol, dropMask);
    }

    // ── Filmic ACES tone mapping, vignette, grain (linear) -> exact sRGB output!
    rainCol = aces(rainCol * 1.10);
    vec2 vc = (uvTop - 0.5) * vec2(aspect, 1.0) / max(aspect, 1.0);
    rainCol *= 1.0 - smoothstep(0.25, 0.85, length(vc)) * 0.45;
    float grain = hash12(fragCoord + fract(t * 7.13) * 1000.0) - 0.5;
    rainCol = max(rainCol + grain * 0.004, 0.0);

    // Convert linear light to sRGB (matches Metal's .bgra8Unorm_srgb framebuffer)
    vec3 bg = linearToSRGB(rainCol) * RAIN_BRIGHTNESS;
    if (RAIN_DIM_TEXT > 0.001) {
        float maxC = max(bg.r, max(bg.g, bg.b));
        bg /= (1.0 + maxC * RAIN_DIM_TEXT);
    }

    // ── Composite behind Ghostty terminal content with crisp text legibility
    vec4 term = texture(iChannel0, uvScreen);
    vec3 termStraight = term.rgb / max(term.a, 0.001);
    float distPremul   = length(term.rgb - iBackgroundColor * term.a);
    float distStraight = length(termStraight - iBackgroundColor);
    float bgDiff       = min(distPremul, distStraight);
    float fgMask       = smoothstep(0.015, 0.14, bgDiff);

    vec3 finalRgb = mix(bg, termStraight, fgMask);
    fragColor = vec4(finalRgb, 1.0);
}
