// =============================================================================
// Rain on a Fogged Window — Neon Clock — Ghostty Custom Shader
// Inspired by NeonClock & DropSimulation in https://github.com/mariuszostrowski/rain
// =============================================================================
//
// Customization knobs:
//   RAIN_BRIGHTNESS    : Overall brightness multiplier (1.0 = exact match to rain repo)
//   RAIN_FOG_STRENGTH  : Strength of window condensation / mist (0.0 .. 1.0)
//   RAIN_HEAVY         : 0.0 = gentle rain, 1.0 = heavy downpour
//   RAIN_CAMERA_DRIFT  : 0.0 = still camera, 1.0 = subtle handheld parallax drift
//   RAIN_DIM_TEXT      : Optional highlight compression for terminal text (0.0 = exact match)
//   NEON_CLOCK_FLICKER : 1.0 = realistic transformer flicker bursts, 0.0 = steady glow
//   CLOCK_24H          : 0 = 12-hour format with AM/PM, 1 = 24-hour format
//   CLOCK_START_HOUR   : Fallback start hour when Ghostty iDate is 0 (0..23, default 0 -> 12 AM)
//   CLOCK_START_MIN    : Fallback start minute when Ghostty iDate is 0 (0..59, default 58 -> 12:58 AM)
// =============================================================================

#define RAIN_BRIGHTNESS    0.58
#define RAIN_FOG_STRENGTH  0.88
#define RAIN_HEAVY         0.28
#define RAIN_CAMERA_DRIFT  1.0
#define RAIN_DIM_TEXT      0.24
#define NEON_CLOCK_FLICKER 1.0
#define CLOCK_24H          0
#define CLOCK_START_HOUR   0
#define CLOCK_START_MIN    58
// Synced automatically by ghostty/scripts/sync-neon-clock.sh (-1 = disabled)
#define CLOCK_LIVE_HOUR   -1
#define CLOCK_LIVE_MIN    -1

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

// ───────────────────────── SDF primitives for neon tubes ─────────────────────────

float sdSeg(vec2 p, vec2 a, vec2 b) {
    vec2 pa = p - a, ba = b - a;
    float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-6), 0.0, 1.0);
    return length(pa - ba * h);
}

float sdArc(vec2 p, vec2 c, float r, float a0, float a1) {
    vec2 q = p - c;
    float a = atan(q.y, q.x);
    float mid = 0.5 * (a0 + a1);
    float halfSpan = 0.5 * (a1 - a0);
    float diff = mod(a - mid + PI, 2.0 * PI) - PI;
    if (abs(diff) <= halfSpan) {
        return abs(length(q) - r);
    }
    vec2 p0 = c + r * vec2(cos(a0), sin(a0));
    vec2 p1 = c + r * vec2(cos(a1), sin(a1));
    return min(length(p - p0), length(p - p1));
}

float sdOvalRing(vec2 p, float rx, float ry) {
    float straight = max(ry - rx, 0.0);
    vec2 q = vec2(p.x, abs(p.y) - straight);
    float dArc = abs(length(vec2(q.x, max(q.y, 0.0))) - rx);
    float dSide = abs(abs(p.x) - rx);
    return abs(p.y) <= straight ? dSide : dArc;
}

float sdDigit(vec2 p, int n) {
    float d = 1e5;
    if (n == 0) {
        d = sdOvalRing(p, 0.25, 0.48);
    } else if (n == 1) {
        d = min(d, sdSeg(p, vec2(0.05, -0.48), vec2(0.05, 0.48)));
        d = min(d, sdSeg(p, vec2(-0.14, -0.34), vec2(0.05, -0.48)));
    } else if (n == 2) {
        d = min(d, sdArc(p, vec2(0.0, -0.25), 0.23, -PI * 0.92, PI * 0.20));
        d = min(d, sdSeg(p, vec2(0.18, -0.11), vec2(-0.24, 0.48)));
        d = min(d, sdSeg(p, vec2(-0.24, 0.48), vec2(0.25, 0.48)));
    } else if (n == 3) {
        d = min(d, sdArc(p, vec2(-0.01, -0.25), 0.23, -PI * 0.88, PI * 0.50));
        d = min(d, sdArc(p, vec2(-0.01,  0.23), 0.25, -PI * 0.50, PI * 0.88));
    } else if (n == 4) {
        d = min(d, sdSeg(p, vec2(0.12, -0.48), vec2(-0.26, 0.16)));
        d = min(d, sdSeg(p, vec2(-0.26, 0.16), vec2(0.26, 0.16)));
        d = min(d, sdSeg(p, vec2(0.12, -0.48), vec2(0.12, 0.48)));
    } else if (n == 5) {
        d = min(d, sdSeg(p, vec2(0.22, -0.48), vec2(-0.18, -0.48)));
        d = min(d, sdSeg(p, vec2(-0.18, -0.48), vec2(-0.21, -0.06)));
        d = min(d, sdArc(p, vec2(0.0, 0.21), 0.27, -PI * 0.72, PI * 0.86));
    } else if (n == 6) {
        d = min(d, sdArc(p, vec2(0.03, -0.14), 0.34, -PI * 0.85, -PI * 0.22));
        d = min(d, sdSeg(p, vec2(-0.26, -0.18), vec2(-0.26, 0.22)));
        d = min(d, sdOvalRing(p - vec2(0.0, 0.22), 0.25, 0.26));
    } else if (n == 7) {
        d = min(d, sdSeg(p, vec2(-0.24, -0.48), vec2(0.25, -0.48)));
        d = min(d, sdSeg(p, vec2(0.25, -0.48), vec2(-0.08, 0.48)));
    } else if (n == 8) {
        d = min(d, sdOvalRing(p - vec2(0.0, -0.25), 0.22, 0.23));
        d = min(d, sdOvalRing(p - vec2(0.0,  0.23), 0.25, 0.25));
    } else if (n == 9) {
        d = min(d, sdOvalRing(p - vec2(0.0, -0.22), 0.25, 0.26));
        d = min(d, sdSeg(p, vec2(0.25, -0.22), vec2(0.25, 0.14)));
        d = min(d, sdArc(p, vec2(-0.02, 0.14), 0.32, 0.0, PI * 0.78));
    }
    return d;
}

float sdColon(vec2 p) {
    float d1 = length(p - vec2(0.0, -0.16)) - 0.025;
    float d2 = length(p - vec2(0.0,  0.18)) - 0.025;
    return max(min(d1, d2), 0.0);
}

float sdLetterA(vec2 p) {
    float d = sdSeg(p, vec2(-0.24, 0.48), vec2(0.0, -0.48));
    d = min(d, sdSeg(p, vec2(0.0, -0.48), vec2(0.24, 0.48)));
    d = min(d, sdSeg(p, vec2(-0.15, 0.14), vec2(0.15, 0.14)));
    return d;
}

float sdLetterM(vec2 p) {
    float d = sdSeg(p, vec2(-0.28, 0.48), vec2(-0.28, -0.48));
    d = min(d, sdSeg(p, vec2(-0.28, -0.48), vec2(0.0, 0.16)));
    d = min(d, sdSeg(p, vec2(0.0, 0.16), vec2(0.28, -0.48)));
    d = min(d, sdSeg(p, vec2(0.28, -0.48), vec2(0.28, 0.48)));
    return d;
}

float sdLetterP(vec2 p) {
    float d = sdSeg(p, vec2(-0.20, -0.48), vec2(-0.20, 0.48));
    d = min(d, sdSeg(p, vec2(-0.20, -0.48), vec2(0.04, -0.48)));
    d = min(d, sdSeg(p, vec2(-0.20,  0.02), vec2(0.04,  0.02)));
    d = min(d, sdArc(p, vec2(0.04, -0.23), 0.25, -PI * 0.5, PI * 0.5));
    return d;
}

float clockFlicker(float t) {
    if (NEON_CLOCK_FLICKER < 0.5) return 1.0;
    float slot = floor(t / 11.0);
    float localT = mod(t, 11.0);
    float burstStart = 4.0 + hash12(vec2(slot, 13.7)) * 5.0;
    float dt = localT - burstStart;
    if (dt < 0.0 || dt > 0.72) return 1.0;
    float stepIdx = floor(dt * 14.0);
    float r = hash12(vec2(slot * 19.3 + stepIdx, 7.1));
    return r < 0.36 ? (0.10 + 0.30 * hash12(vec2(stepIdx, slot))) : 1.0;
}

vec3 evalNeonClock(vec2 g, float t, float aspect, float blurAmt) {
    int hour24;
    int minute;
    if (iDate.w > 0.5) {
        float s = mod(iDate.w, 86400.0);
        hour24 = int(floor(s / 3600.0)) % 24;
        minute = int(floor(mod(s, 3600.0) / 60.0)) % 60;
    } else if (CLOCK_LIVE_HOUR >= 0) {
        hour24 = CLOCK_LIVE_HOUR % 24;
        minute = CLOCK_LIVE_MIN % 60;
    } else {
        float s = mod(float(CLOCK_START_HOUR) * 3600.0 + float(CLOCK_START_MIN) * 60.0 + t, 86400.0);
        hour24 = int(floor(s / 3600.0)) % 24;
        minute = int(floor(mod(s, 3600.0) / 60.0)) % 60;
    }
    bool isAM = (hour24 < 12);

    int dispHour = hour24;
#if CLOCK_24H == 0
    dispHour = hour24 % 12;
    if (dispHour == 0) dispHour = 12;
#endif

    int h1 = dispHour / 10;
    int h0 = dispHour % 10;
    int m1 = minute / 10;
    int m0 = minute % 10;
    bool twoHourDigits = (CLOCK_24H == 1) || (dispHour >= 10);

    float H = 0.130;
    float adv = H * 0.78;
    float colonW = H * 0.36;
    float amScale = H * 0.34;
    float amGap = H * 0.18;
    float amW = (CLOCK_24H == 0) ? (amGap + amScale * 1.70) : 0.0;

    float totalW = (twoHourDigits ? 4.0 : 3.0) * adv + colonW + amW;
    float rightEdge = aspect - 0.085;
    float leftEdge = rightEdge - totalW;
    float cy = 0.155;

    float pad = 0.32;
    if (g.x < leftEdge - pad || g.x > rightEdge + pad || g.y < cy - H - pad || g.y > cy + H + pad) {
        return vec3(0.0);
    }

    float dLit = 1e5;
    float dOff = 1e5;

    float cx = leftEdge + adv * 0.5;
    if (twoHourDigits) {
        dLit = min(dLit, sdDigit((g - vec2(cx, cy)) / H, h1) * H);
        cx += adv;
    }
    dLit = min(dLit, sdDigit((g - vec2(cx, cy)) / H, h0) * H);
    cx += adv * 0.5 + colonW * 0.5;

    dLit = min(dLit, sdColon((g - vec2(cx, cy)) / H) * H);
    cx += colonW * 0.5 + adv * 0.5;

    dLit = min(dLit, sdDigit((g - vec2(cx, cy)) / H, m1) * H);
    cx += adv;
    dLit = min(dLit, sdDigit((g - vec2(cx, cy)) / H, m0) * H);

    float dAmLit = 1e5;
#if CLOCK_24H == 0
    float amX = cx + adv * 0.5 + amGap + amScale * 0.25;
    float amY = cy - H * 0.29;
    float pmY = cy + H * 0.29;
    float letterStep = amScale * 0.88;

    float dAM = min(
        sdLetterA((g - vec2(amX, amY)) / amScale) * amScale,
        sdLetterM((g - vec2(amX + letterStep, amY)) / amScale) * amScale
    );
    float dPM = min(
        sdLetterP((g - vec2(amX, pmY)) / amScale) * amScale,
        sdLetterM((g - vec2(amX + letterStep, pmY)) / amScale) * amScale
    );

    if (isAM) {
        dAmLit = dAM;
        dOff = min(dOff, dPM);
    } else {
        dAmLit = dPM;
        dOff = min(dOff, dAM);
    }
#endif

    float s0 = 0.0036 * mix(1.0, 2.05, blurAmt);
    float s1 = 0.0085 * mix(1.0, 1.75, blurAmt);
    float s2 = 0.0260 * mix(1.0, 1.45, blurAmt);
    float s3 = 0.0950 * mix(1.0, 1.25, blurAmt);

    float s0s = s0 * 0.65;
    float s1s = s1 * 0.70;
    float dAll = min(dLit, dAmLit);

    float core  = max(exp(-dLit * dLit / (2.0 * s0 * s0)), exp(-dAmLit * dAmLit / (2.0 * s0s * s0s)) * 0.92);
    float glow1 = max(exp(-dLit * dLit / (2.0 * s1 * s1)), exp(-dAmLit * dAmLit / (2.0 * s1s * s1s)) * 0.85);
    float glow2 = exp(-dAll * dAll / (2.0 * s2 * s2));
    float haze  = exp(-dAll * dAll / (2.0 * s3 * s3));

    const vec3 tube     = vec3(0.24, 0.78, 1.00);
    const vec3 hazeCol  = vec3(0.18, 0.58, 1.00);
    const vec3 hot      = vec3(1.00, 0.97, 0.95);

    vec3 lit = core  * (tube * 1.45 + hot * 1.25 * core)
             + glow1 * tube * 1.25
             + glow2 * hazeCol * 0.82
             + haze  * hazeCol * 0.34;

    float offCore  = exp(-dOff * dOff / (2.0 * s0s * s0s));
    float offGlow1 = exp(-dOff * dOff / (2.0 * s1s * s1s));
    vec3 off = offCore * (tube * 0.06 + 0.018) + offGlow1 * tube * 0.02;

    return lit * clockFlicker(t) + off;
}

// ───────────────────────── physical lens bokeh ─────────────────────────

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
    float maxR = rEff * mix(1.14, 2.40, blurAmt);
    if (dot(diff, diff) > maxR * maxR) return vec3(0.0);

    vec2 p = diff / max(rEff, 1e-4);

    if (blurAmt > 0.5) {
        float d = length(p);
        float disc = (1.0 - smoothstep(0.84, 1.10, d)) * (0.82 + 0.22 * smoothstep(0.45, 0.94, d));
        float halo = exp(-d * d * 0.65) * 0.24;
        return color * intensity * (disc * 0.72 + halo);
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
        float d1 = apertureDist(q, 7.0, rot, 0.78);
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
// Variable speed per blink: fastest matches original snappy speed (minDur),
// slowest fades gently (maxDur).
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
    float edge = dur * mix(0.11, 0.38, speedU);
    float dip = smoothstep(start, start + edge, localT)
              * (1.0 - smoothstep(start + dur - edge, start + dur, localT));
    return mix(1.0, dimLevel, dip);
}

// ───────────────────────── Night street + giant bokeh scene ─────────────────────────

vec3 evalNeonClockScene(vec2 gFar, vec2 gMid, float t, float aspect, float blurAmt) {
    float ax = aspect;
    float hz = 0.58;
    float y = gFar.y;

    float up = sat((hz - y) / max(hz, 0.01));
    vec3 col = vec3(0.010, 0.013, 0.028) * (0.55 + 0.45 * up)
             + vec3(0.024, 0.022, 0.044) * exp(-abs(y - hz) * 5.5)
             + vec3(0.020, 0.012, 0.008) * exp(-abs(y - hz) * 18.0);

    float skyLine = hz - 0.16 * fbm(vec2(gFar.x * 2.2 + 4.1, 1.7), 3) * (1.0 - smoothstep(ax * 0.45, ax * 0.78, gFar.x));
    float bldg = smoothstep(skyLine - 0.02, skyLine + 0.03, y) * (1.0 - smoothstep(hz, hz + 0.10, y));
    col = mix(col, vec3(0.006, 0.007, 0.014), bldg * 0.65);

    float road = smoothstep(hz - 0.01, hz + 0.08, y);
    vec3 asphalt = vec3(0.006, 0.007, 0.013) + vec3(0.016, 0.015, 0.028) * exp(-max(y - hz, 0.0) * 5.0);
    col = mix(col, asphalt, road);

    const vec3 pal[6] = vec3[6](
        vec3(1.00, 0.94, 0.80), // warm cream-white
        vec3(0.95, 0.36, 1.00), // luminous lavender-magenta
        vec3(1.00, 0.88, 0.64), // soft champagne gold
        vec3(0.55, 0.72, 1.00), // pale periwinkle blue
        vec3(1.00, 0.62, 0.28), // warm streetlamp amber
        vec3(1.00, 0.98, 0.94)  // bright ivory white
    );

    for (int i = 0; i < 14; i++) {
        float fi = float(i);
        vec3 h1 = hash32(vec2(fi * 3.91 + 2.3, 11.7));
        vec3 h2 = hash32(vec2(fi * 6.47 + 4.1, 19.3));
        float bx = mix(0.04, 0.96, (fi + 0.15 + 0.70 * h1.x) / 14.0) * ax;
        float by = mix(0.58, 0.96, h1.y);
        float rad = mix(0.062, 0.105, h1.z);
        int ci = clamp(int(floor(h2.x * 6.0)), 0, 5);
        vec3 bcol = pal[ci];
        float driftGlow = 0.90 + 0.10 * vnoise(vec2(t * 0.07 + fi * 3.1, h2.z * 11.0));
        float irregDip = irregularBokehBlink(t, fi * 0.47 + h2.z + 2.3, mix(12.0, 24.0, h2.y), 0.34, 0.58, 0.65, 5.5);
        float pwr = mix(0.32, 0.82, h2.y) * driftGlow * irregDip;
        col += bokehDisc(gMid, vec2(bx, by), rad, bcol, pwr, h2.z, ax, blurAmt);
    }

    for (int i = 0; i < 12; i++) {
        float fi = float(i);
        vec3 h1 = hash32(vec2(fi * 5.23 + 7.1, 29.3));
        vec3 h2 = hash32(vec2(fi * 8.17 + 1.9, 37.1));
        float bx = mix(0.04, 0.94, h1.x) * ax;
        float by = mix(0.38, 0.84, h1.y);
        if (bx > ax * 0.55 && by < 0.46) continue;
        float rad = mix(0.032, 0.058, h1.z);
        int ci = clamp(int(floor(h2.x * 6.0)), 0, 5);
        vec3 bcol = pal[ci];
        float driftGlow = 0.92 + 0.08 * vnoise(vec2(t * 0.06 + fi * 4.7, h2.z * 13.0));
        float irregDip = irregularBokehBlink(t, fi * 0.61 + h2.z + 9.7, mix(14.0, 26.0, h2.y), 0.28, 0.55, 0.75, 5.5);
        float pwr = mix(0.18, 0.46, h2.y) * driftGlow * irregDip;
        col += bokehDisc(gMid, vec2(bx, by), rad, bcol, pwr, h2.z, ax, blurAmt);
    }

    for (int i = 0; i < 3; i++) {
        float fi = float(i);
        bool oncoming = (i % 2 == 0);
        float prog = fract(t * (0.055 + fi * 0.012) + fi * 0.33);
        float depth = oncoming ? mix(100.0, 9.0, prog) : mix(9.0, 100.0, prog);
        float fade = smoothstep(9.0, 18.0, depth) * (1.0 - smoothstep(72.0, 100.0, depth));
        float cx = ax * 0.34 + (oncoming ? -2.2 : 2.2) / depth * 0.85;
        float cy = hz + 0.95 / depth * 0.85;
        float sep = 0.70 / depth * 0.85;
        float rCar = 0.048 * (1.0 - 0.45 / max(depth, 1.0));
        vec3 carCol = oncoming ? vec3(1.00, 0.94, 0.82) : vec3(1.00, 0.10, 0.08);
        float pwr = 0.52 * fade;
        col += bokehDisc(gMid, vec2(cx - sep, cy), rCar, carCol, pwr, fi * 0.4, ax, blurAmt);
        col += bokehDisc(gMid, vec2(cx + sep, cy), rCar, carCol, pwr, fi * 0.4 + 0.5, ax, blurAmt);
    }

    col += evalNeonClock(gMid, t, ax, blurAmt);
    return col;
}

// ───────────────────────── rain falling outside ─────────────────────────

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

    // 26 independent long-cycle slots -> only ~1..2 drops actively sliding at any moment,
    // while ~10..14 older trails from past drops linger at random heights & fade ages!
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

        // Random horizontal track position & plump drop radius (r ~ 0.011 .. 0.020)
        float x0 = mix(0.03, 0.97, h1.x) * aspect;
        float r0 = mix(0.0105, 0.0195, h1.z * h1.z);

        // Fast horizontal bounding reject (skips ~16 of 18 slots per pixel!)
        if (abs(g.x - x0) > r0 * 4.2 + 0.028) continue;

        // Random start height (mid-pane or upper pane, NOT a uniform curtain from y=0!)
        float yStart = mix(0.01, 0.58, h1.y * h1.y);
        // Some drops run all the way off the bottom, others lose mass and stop mid-pane
        float travelDist = mix(0.32, 1.05, h2.x);
        float yEnd = min(1.08, yStart + travelDist);
        float span = max(yEnd - yStart, 0.15);

        // Fast active slide (1.6 .. 3.8 s) after brief swelling pause (0.9 s)
        float gatherDur = 0.9;
        float slideDur = mix(1.6, 3.8, h2.y) * (span / 0.72);
        float slideT = age - gatherDur;
        float u = sat(slideT / max(slideDur, 0.1));

        // Stick-slip stalls: strictly monotonic with genuine near-stops and fast bursts
        float stallFreq = mix(2.0, 4.5, h2.z);
        float stallPhi = h3.x * 6.2831;
        float uWarp = sat(u + (0.86 / (stallFreq * 6.2831)) * (sin(u * stallFreq * 6.2831 + stallPhi) - sin(stallPhi)));
        float moveSpeed = (slideT > 0.0 && slideT < slideDur)
            ? sat(0.5 + 0.5 * cos(u * stallFreq * 6.2831 + stallPhi))
            : 0.0;

        float headY = mix(yStart, yEnd, uWarp);

        // Subtle gravity-led meander along the vertical track
        float wobAmp = mix(0.0018, 0.0055, h3.y);
        float wobY   = wobAmp * sin(g.y * mix(9.0, 18.0, h3.z) + h3.x * 30.0)
                     + wobAmp * 0.35 * sin(g.y * 29.0 + h2.z * 40.0);
        float wobH   = wobAmp * sin(headY * mix(9.0, 18.0, h3.z) + h3.x * 30.0)
                     + wobAmp * 0.35 * sin(headY * 29.0 + h2.z * 40.0);
        float pathX = x0 + wobY;
        float headX = x0 + wobH;

        // Smooth fade-out at very end of long cycle so epoch rollover never pops
        float cycleFade = smoothstep(baseCycle, baseCycle - 4.5, age);

        // ── 1. Plump sliding teardrop head (visible while gathering, sliding, or resting at yEnd)
        float growIn = smoothstep(0.0, gatherDur, age);
        float afterSlide = max(slideT - slideDur, 0.0);
        // If drop stopped on-pane (yEnd < 1.0), slowly evaporate; if off-pane, already gone
        float stopFade = (yEnd < 1.01) ? (1.0 - smoothstep(3.0, 14.0, afterSlide)) : 1.0;
        // Slight mass loss while shedding along the path
        float rHead = r0 * mix(0.55, 1.0, growIn) * mix(1.0, 0.82, uWarp) * stopFade * cycleFade;

        if (rHead > 0.0012 && headY < 1.05 && abs(g.y - headY) < rHead * 2.4) {
            vec2 d = (g - vec2(headX, headY)) / rHead;
            // Elongated teardrop when zipping fast; plumper when paused/stalled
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

        // ── 2. Lingering cleared dark trail from yStart down to headY
        if (slideT > 0.0 && g.y >= yStart - r0 && g.y <= headY + r0 * 0.4) {
            float distToPath = abs(g.x - pathX);
            float fracAlong = sat((g.y - yStart) / span);
            // Approximate time elapsed since the drop passed through g.y
            float passAge = max(age - (gatherDur + slideDur * fracAlong), 0.0);
            float reFogTime = mix(22.0, 48.0, h3.z) * cycleScale;
            float ageFade = exp(-passAge / reFogTime) * cycleFade;

            float trailHalfW = r0 * mix(0.92, 0.72, fracAlong) * mix(0.95, 0.65, sat(passAge / (reFogTime * 1.4)));
            float endCap = smoothstep(yStart - r0 * 0.5, yStart + r0 * 0.8, g.y)
                         * (1.0 - smoothstep(headY - r0 * 0.2, headY + r0 * 0.5, g.y));
            float tr = (1.0 - smoothstep(trailHalfW * 0.70, trailHalfW * 1.15, distToPath)) * endCap * ageFade;
            res.trail = max(res.trail, tr);

            // Recently swept track suppresses static resting drops
            float fresh = tr * exp(-passAge / 9.0);
            res.freshTrail = max(res.freshTrail, fresh);

            // ── 3. Tiny shed droplets left along the trail (slowly evaporating)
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

// Static resting drops sitting patiently on the pane (3 natural size tiers)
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

    // Gentle rain-hit pop-in & very slow lifecycle
    float cyc = fract(t * (0.006 + 0.010 * h.y) + h.z);
    float grow = smoothstep(0.0, 0.06, cyc) * (1.0 - smoothstep(0.94, 1.0, cyc));
    float rad = mix(0.14, 0.34, h.z * h.z) * grow;
    if (rad < 0.04) return res;

    vec2 c = (h.xy - 0.5) * (1.0 - 2.0 * rad) * 0.88;
    vec2 d = (f - c) / rad;
    // Slight downward gravity sag on larger resting drops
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
    baseFog *= mix(0.86, 1.0, uvGlass.y);
    float smudge = fbm(gGlass * 4.0 + 11.0, 3);
    float fog = sat(baseFog * RAIN_FOG_STRENGTH * (0.78 + 0.35 * smudge) * (1.0 - wiped * 0.98));

    // ── Linear-space fogged & clear scene
    vec3 blurCol = evalNeonClockScene(gFar, gMid, t, aspect, 1.0);
    float lum = dot(blurCol, vec3(0.2126, 0.7152, 0.0722));
    vec3 fogCol = blurCol * 0.82 + lum * 0.14 + vec3(0.014, 0.016, 0.024);

    vec3 clearCol = fogCol;
    if (fog < 0.97) {
        vec2 filmRipple = vec2(vnoise(gGlass * 55.0) - 0.5, vnoise(gGlass * 55.0 + 5.2) - 0.5) * 0.005 * wiped;
        clearCol = evalNeonClockScene(gFar + filmRipple, gMid + filmRipple, t, aspect, 0.0) * (1.0 - 0.24 * wiped);
        vec3 rainLight = blurCol / (1.0 + lum * 1.5);
        clearCol += rainCurtain(vec2(uvTop.x * aspect, uvTop.y), t, RAIN_HEAVY) * rainLight * mix(1.1, 2.6, RAIN_HEAVY);
    }

    vec3 glass = mix(clearCol, fogCol, fog);

    // ── Micro condensation beads (3 scales)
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
        vec3 bcol = evalNeonClockScene(gFar + brefr, gMid + brefr, t, aspect, 0.0);
        bcol *= 1.0 - smoothstep(0.25, 0.85, bedge) * 0.85;
        glass = mix(glass, bcol * 1.05, bestBMask * bStrength);
    }

    // ── Main & resting water drops: inverted lens refraction + dark TIR rim + specular + lower glow
    vec3 rainCol = glass;
    if (dropMask > 0.001) {
        float nz = sqrt(sat(1.0 - dot(dropN, dropN)));
        vec3 n = normalize(vec3(dropN, max(nz, 0.08)));
        float edge = 1.0 - n.z;

        float refrAmt = 0.032 + dropR * 2.2;
        vec2 refrOff = -n.xy * refrAmt;
        vec3 dropCol = evalNeonClockScene(gFar + refrOff, gMid + refrOff, t, aspect, 0.0) * 1.08;

        dropCol *= 1.0 - smoothstep(0.18, 0.70, edge) * 0.88;

        vec3 L = normalize(vec3(-0.35, -0.75, 0.55));
        float spec = pow(sat(dot(n, L)), 140.0);
        dropCol += spec * (0.04 + lum * 0.85);

        float lower = sat(n.y * 1.5) * smoothstep(0.12, 0.45, edge) * (1.0 - smoothstep(0.50, 0.80, edge));
        dropCol += lower * blurCol * 0.72;

        rainCol = mix(glass, dropCol, dropMask);
    }

    // ── Filmic ACES tone mapping, vignette, grain (linear) -> exact sRGB output
    rainCol = aces(rainCol * 1.10);
    vec2 vc = (uvTop - 0.5) * vec2(aspect, 1.0) / max(aspect, 1.0);
    rainCol *= 1.0 - smoothstep(0.25, 0.85, length(vc)) * 0.45;
    float grain = hash12(fragCoord + fract(t * 7.13) * 1000.0) - 0.5;
    rainCol = max(rainCol + grain * 0.004, 0.0);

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
