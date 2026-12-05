// =============================================================================
// Rain on a Fogged Window — Neon Clock — Ghostty Custom Shader (Optimized HQ)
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

vec3 linearToSRGB(vec3 c) {
    c = max(c, vec3(0.0));
    return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(vec3(0.0031308), c));
}

float hash12(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

// Fast 2D -> 3D uncorrelated hash (~2x fewer ALU ops than 3-component hash32)
vec3 fastHash32(vec2 p) {
    vec2 q = fract(p * vec2(0.1031, 0.1030));
    q += dot(q, q.yx + 33.33);
    float s = q.x + q.y;
    return fract(vec3(s * q.x, s * q.y, q.x * q.y * 95.4337));
}

float vnoise1D(float x) {
    float i = floor(x);
    float f = fract(x);
    float u = f * f * (3.0 - 2.0 * f);
    return mix(hash12(vec2(i, 1.7)), hash12(vec2(i + 1.0, 1.7)), u);
}

vec3 aces(vec3 x) {
    return sat3((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14));
}

vec3 bokehPalette(int ci) {
    if (ci == 0) return vec3(1.00, 0.94, 0.80); // warm cream-white
    if (ci == 1) return vec3(0.95, 0.36, 1.00); // luminous lavender-magenta
    if (ci == 2) return vec3(1.00, 0.88, 0.64); // soft champagne gold
    if (ci == 3) return vec3(0.55, 0.72, 1.00); // pale periwinkle blue
    if (ci == 4) return vec3(1.00, 0.62, 0.28); // warm streetlamp amber
    return vec3(1.00, 0.98, 0.94);              // bright ivory white
}

// ───────────────────────── SDF primitives for neon tubes ─────────────────────────

float sdSeg(vec2 p, vec2 a, vec2 b) {
    vec2 pa = p - a, ba = b - a;
    float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-6), 0.0, 1.0);
    return length(pa - ba * h);
}

float sdArcFast(vec2 p, vec2 c, float r, vec2 midCS, vec2 hsCS) {
    vec2 q = p - c;
    float qx =  q.x * midCS.x + q.y * midCS.y;
    float qy = abs(-q.x * midCS.y + q.y * midCS.x);
    return (qx * hsCS.y >= qy * hsCS.x)
        ? abs(length(q) - r)
        : length(vec2(qx, qy) - r * hsCS);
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
        d = min(sdSeg(p, vec2(0.05, -0.48), vec2(0.05, 0.48)),
                sdSeg(p, vec2(-0.14, -0.34), vec2(0.05, -0.48)));
    } else if (n == 2) {
        d = sdArcFast(p, vec2(0.0, -0.25), 0.23, vec2(0.425779, -0.904827), vec2(-0.187381, 0.982287));
        d = min(d, sdSeg(p, vec2(0.18, -0.11), vec2(-0.24, 0.48)));
        d = min(d, sdSeg(p, vec2(-0.24, 0.48), vec2(0.25, 0.48)));
    } else if (n == 3) {
        d = min(sdArcFast(p, vec2(-0.01, -0.25), 0.23, vec2(0.827081, -0.562083), vec2(-0.562083, 0.827081)),
                sdArcFast(p, vec2(-0.01,  0.23), 0.25, vec2(0.827081,  0.562083), vec2(-0.562083, 0.827081)));
    } else if (n == 4) {
        d = sdSeg(p, vec2(0.12, -0.48), vec2(-0.26, 0.16));
        d = min(d, sdSeg(p, vec2(-0.26, 0.16), vec2(0.26, 0.16)));
        d = min(d, sdSeg(p, vec2(0.12, -0.48), vec2(0.12, 0.48)));
    } else if (n == 5) {
        d = sdSeg(p, vec2(0.22, -0.48), vec2(-0.18, -0.48));
        d = min(d, sdSeg(p, vec2(-0.18, -0.48), vec2(-0.21, -0.06)));
        d = min(d, sdArcFast(p, vec2(0.0, 0.21), 0.27, vec2(0.975917, 0.218143), vec2(-0.790155, 0.612907)));
    } else if (n == 6) {
        d = sdArcFast(p, vec2(0.03, -0.14), 0.34, vec2(-0.109734, -0.993961), vec2(0.549023, 0.835807));
        d = min(d, sdSeg(p, vec2(-0.26, -0.18), vec2(-0.26, 0.22)));
        d = min(d, sdOvalRing(p - vec2(0.0, 0.22), 0.25, 0.26));
    } else if (n == 7) {
        d = min(sdSeg(p, vec2(-0.24, -0.48), vec2(0.25, -0.48)),
                sdSeg(p, vec2(0.25, -0.48), vec2(-0.08, 0.48)));
    } else if (n == 8) {
        d = min(sdOvalRing(p - vec2(0.0, -0.25), 0.22, 0.23),
                sdOvalRing(p - vec2(0.0,  0.23), 0.25, 0.25));
    } else if (n == 9) {
        d = sdOvalRing(p - vec2(0.0, -0.22), 0.25, 0.26);
        d = min(d, sdSeg(p, vec2(0.25, -0.22), vec2(0.25, 0.14)));
        d = min(d, sdArcFast(p, vec2(-0.02, 0.14), 0.32, vec2(0.338738, 0.940881), vec2(0.338738, 0.940881)));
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
    d = min(d, sdArcFast(p, vec2(0.04, -0.23), 0.25, vec2(1.0, 0.0), vec2(0.0, 1.0)));
    return d;
}

float clockFlicker(float t) {
    if (NEON_CLOCK_FLICKER < 0.5) return 1.0;
    float slot = floor(t * (1.0 / 11.0));
    float localT = t - slot * 11.0;
    float burstStart = 4.0 + hash12(vec2(slot, 13.7)) * 5.0;
    float dt = localT - burstStart;
    if (dt < 0.0 || dt > 0.72) return 1.0;
    float stepIdx = floor(dt * 14.0);
    float r = hash12(vec2(slot * 19.3 + stepIdx, 7.1));
    return r < 0.36 ? (0.10 + 0.30 * hash12(vec2(stepIdx, slot))) : 1.0;
}

vec3 shadeNeonTube(float dLit2, float dAm2, float dAll2, float dOff, float blurAmt, float flick) {
    float s0 = 0.0036 * (1.0 + 1.05 * blurAmt);
    float s1 = 0.0085 * (1.0 + 0.75 * blurAmt);
    float s2 = 0.0260 * (1.0 + 0.45 * blurAmt);
    float s3 = 0.0950 * (1.0 + 0.25 * blurAmt);

    float s0s = s0 * 0.65;
    float s1s = s1 * 0.70;

    float core  = max(exp(-dLit2 / (2.0 * s0 * s0)), exp(-dAm2 / (2.0 * s0s * s0s)) * 0.92);
    float glow1 = max(exp(-dLit2 / (2.0 * s1 * s1)), exp(-dAm2 / (2.0 * s1s * s1s)) * 0.85);
    float glow2 = exp(-dAll2 / (2.0 * s2 * s2));
    float haze  = exp(-dAll2 / (2.0 * s3 * s3));

    const vec3 tube    = vec3(0.24, 0.78, 1.00);
    const vec3 hazeCol = vec3(0.18, 0.58, 1.00);
    const vec3 hot     = vec3(1.00, 0.97, 0.95);

    vec3 lit = core  * (tube * 1.45 + hot * 1.25 * core)
             + glow1 * tube * 1.25
             + glow2 * hazeCol * 0.82
             + haze  * hazeCol * 0.34;

    vec3 off = vec3(0.0);
    if (dOff < 0.045) {
        float dOff2 = dOff * dOff;
        float offCore  = exp(-dOff2 / (2.0 * s0s * s0s));
        float offGlow1 = exp(-dOff2 / (2.0 * s1s * s1s));
        off = offCore * (tube * 0.06 + 0.018) + offGlow1 * tube * 0.02;
    }

    return lit * flick + off;
}

// Evaluates BOTH clear (blur=0) and fogged (blur=1) neon clock from ONE SDF pass!
void evalNeonClockDual(vec2 g, float t, float aspect, bool needBlur,
                       inout vec3 colClear, inout vec3 colBlur) {
    const float H = 0.130;
    const float cy = 0.155;
    const float pad = 0.32;
    if (g.y < cy - H - pad || g.y > cy + H + pad || g.x < aspect - 0.92) {
        return;
    }

#if CLOCK_LIVE_HOUR >= 0
    const int hour24 = CLOCK_LIVE_HOUR % 24;
    const int minute = CLOCK_LIVE_MIN % 60;
#else
    int hour24;
    int minute;
    if (iDate.w > 0.5) {
        float s = mod(iDate.w, 86400.0);
        hour24 = int(floor(s / 3600.0)) % 24;
        minute = int(floor(mod(s, 3600.0) / 60.0)) % 60;
    } else {
        float s = mod(float(CLOCK_START_HOUR) * 3600.0 + float(CLOCK_START_MIN) * 60.0 + t, 86400.0);
        hour24 = int(floor(s / 3600.0)) % 24;
        minute = int(floor(mod(s, 3600.0) / 60.0)) % 60;
    }
#endif
    bool isAM = (hour24 < 12);

    int dispHour = hour24;
#if CLOCK_24H == 0
    dispHour = hour24 % 12;
    if (dispHour == 0) dispHour = 12;
#endif

    bool twoHourDigits = (CLOCK_24H == 1) || (dispHour >= 10);

    const float adv = H * 0.78;
    const float colonW = H * 0.36;
    const float amScale = H * 0.34;
    const float amGap = H * 0.18;
    const float amW = (CLOCK_24H == 0) ? (amGap + amScale * 1.70) : 0.0;

    float totalW = (twoHourDigits ? 4.0 : 3.0) * adv + colonW + amW;
    float rightEdge = aspect - 0.085;
    float leftEdge = rightEdge - totalW;

    if (g.x < leftEdge - pad || g.x > rightEdge + pad) {
        return;
    }

    float flick = clockFlicker(t);
    vec2 boxCenter = vec2(0.5 * (leftEdge + rightEdge), cy);
    vec2 boxHalf = vec2(0.5 * totalW - 0.015, H * 0.48);
    float dBox = length(max(abs(g - boxCenter) - boxHalf, 0.0));

    if (dBox > 0.095) {
        float dA = dBox + 0.012;
        float dA2 = dA * dA;
        const vec3 hazeCol = vec3(0.18, 0.58, 1.00);
        colClear += (exp(-dA2 / (2.0 * 0.026 * 0.026)) * 0.82
                   + exp(-dA2 / (2.0 * 0.095 * 0.095)) * 0.34) * hazeCol * flick;
        if (needBlur) {
            colBlur += (exp(-dA2 / (2.0 * 0.0377 * 0.0377)) * 0.82
                      + exp(-dA2 / (2.0 * 0.11875 * 0.11875)) * 0.34) * hazeCol * flick;
        }
        return;
    }

    int h1 = dispHour / 10;
    int h0 = dispHour % 10;
    int m1 = minute / 10;
    int m0 = minute % 10;

    float cx0 = leftEdge + adv * 0.5;
    float cx1 = twoHourDigits ? (cx0 + adv) : cx0;
    float cxCol = cx1 + adv * 0.5 + colonW * 0.5;
    float cx2 = cxCol + colonW * 0.5 + adv * 0.5;
    float cx3 = cx2 + adv;

    const float invH = 1.0 / H;
    float dLit = 1e5;
    float dOff = 1e5;

    int startIdx = twoHourDigits ? 0 : 1;
    for (int i = startIdx; i < 4; i++) {
        float cxi = (i == 0) ? cx0 : ((i == 1) ? cx1 : ((i == 2) ? cx2 : cx3));
        float dx = max(abs(g.x - cxi) - 0.037, 0.0);
        if (dx < min(dLit, 0.105)) {
            int di = (i == 0) ? h1 : ((i == 1) ? h0 : ((i == 2) ? m1 : m0));
            dLit = min(dLit, sdDigit((g - vec2(cxi, cy)) * invH, di) * H);
        }
    }
    if (max(abs(g.x - cxCol) - 0.010, 0.0) < min(dLit, 0.105)) {
        dLit = min(dLit, sdColon((g - vec2(cxCol, cy)) * invH) * H);
    }

    float dAmLit = 1e5;
#if CLOCK_24H == 0
    float amX = cx3 + adv * 0.5 + amGap + amScale * 0.25;
    const float amY = cy - H * 0.29;
    const float pmY = cy + H * 0.29;
    const float letterStep = amScale * 0.88;
    const float invAm = 1.0 / amScale;

    float dxAm = max(abs(g.x - (amX + letterStep * 0.5)) - (letterStep * 0.5 + amScale * 0.30), 0.0);
    if (dxAm < max(min(dLit, 0.105), 0.060)) {
        float dyLit = isAM ? abs(g.y - amY) : abs(g.y - pmY);
        if (max(dyLit - amScale * 0.50, 0.0) < max(min(dLit, 0.105), 0.060)) {
            if (isAM) {
                dAmLit = min(
                    sdLetterA((g - vec2(amX, amY)) * invAm) * amScale,
                    sdLetterM((g - vec2(amX + letterStep, amY)) * invAm) * amScale
                );
            } else {
                dAmLit = min(
                    sdLetterP((g - vec2(amX, pmY)) * invAm) * amScale,
                    sdLetterM((g - vec2(amX + letterStep, pmY)) * invAm) * amScale
                );
            }
        }
        float dyOff = isAM ? abs(g.y - pmY) : abs(g.y - amY);
        if (dxAm < 0.044 && dyOff < amScale * 0.50 + 0.044) {
            if (isAM) {
                dOff = min(
                    sdLetterP((g - vec2(amX, pmY)) * invAm) * amScale,
                    sdLetterM((g - vec2(amX + letterStep, pmY)) * invAm) * amScale
                );
            } else {
                dOff = min(
                    sdLetterA((g - vec2(amX, amY)) * invAm) * amScale,
                    sdLetterM((g - vec2(amX + letterStep, amY)) * invAm) * amScale
                );
            }
        }
    }
#endif

    float dNear = min(min(dLit, dAmLit), dBox + 0.025);
    float dAll = mix(dNear, dBox + 0.012, smoothstep(0.066, 0.095, dBox));

    float dLit2 = dLit * dLit;
    float dAm2  = dAmLit * dAmLit;
    float dAll2 = dAll * dAll;

    colClear += shadeNeonTube(dLit2, dAm2, dAll2, dOff, 0.0, flick);
    if (needBlur) {
        colBlur += shadeNeonTube(dLit2, dAm2, dAll2, dOff, 1.0, flick);
    }
}

// ───────────────────────── Exact HQ dual-layer physical bokeh (ZERO sqrt!) ─────────────────────────

void accumBokehDual(float r2, float radius, vec3 color, float intensity, bool needBlur,
                    inout vec3 colClear, inout vec3 colBlur) {
    float invRBlur = 1.0 / (radius * 1.10);
    float dBlur2 = r2 * (invRBlur * invRBlur);

    if (needBlur) {
        // Exact original wide soft halo: exp(-d^2 * 0.65) * 0.24
        float halo = exp(-dBlur2 * 0.65) * 0.24;
        if (dBlur2 > 1.24) {
            // Outer halo-only zone (~75% of maxR area!): ZERO smoothsteps!
            colBlur += color * (intensity * halo);
            return;
        }
        // Squared-distance smoothstep matches smoothstep(0.84, 1.10, d) with ZERO sqrt!
        float disc = (1.0 - smoothstep(0.7056, 1.2100, dBlur2))
                   * (0.82 + 0.22 * smoothstep(0.2025, 0.8836, dBlur2));
        colBlur += color * (intensity * (disc * 0.72 + halo));

        float dClear2 = dBlur2 * 1.21;
        if (dClear2 < 1.08) {
            float body = 1.0 - smoothstep(0.9025, 1.0609, dClear2);
            float rim  = smoothstep(0.3025, 0.9216, dClear2) * 0.45;
            colClear += color * (intensity * body * (0.78 + rim));
        }
    } else {
        float dClear2 = dBlur2 * 1.21;
        if (dClear2 > 1.08) return;
        float body = 1.0 - smoothstep(0.9025, 1.0609, dClear2);
        float rim  = smoothstep(0.3025, 0.9216, dClear2) * 0.45;
        colClear += color * (intensity * body * (0.78 + rim));
    }
}

float fastBokehBlink(float t, float seed, float slotDur, float activeProb, float dimLevel) {
    float raw = t + seed * 53.7;
    float invSlot = 1.0 / slotDur;
    float slot = floor(raw * invSlot);
    float r = hash12(vec2(slot * 1.37 + seed * 17.3, seed * 31.1 + 4.7));
    if (r > activeProb) return 1.0;
    float u = (raw - slot * slotDur) * invSlot;
    float speedU = fract(r * 19.73);
    float start = 0.08 + fract(r * 7.31) * 0.35;
    float dur = mix(0.08, 0.36, speedU);
    float edge = dur * mix(0.12, 0.36, speedU);
    float dip = smoothstep(start, start + edge, u) * (1.0 - smoothstep(start + dur - edge, start + dur, u));
    return mix(1.0, dimLevel, dip);
}

// Precomputed exact HQ Layer 1 (14 large bokeh) — ZERO hash32 calls!
void evalLargeBokehDisc(int i, vec2 gMid, float ax, float t, float maxRMult, bool needBlur,
                        inout vec3 colClear, inout vec3 colBlur) {
    vec3 geom;
    vec3 meta;
    float seed;
    if (i == 0)       { geom = vec3(0.0798, 0.6674, 0.1030); meta = vec3(5.0, 0.439, 14.86); seed = 2.49; }
    else if (i == 1)  { geom = vec3(0.1496, 0.9407, 0.0839); meta = vec3(4.0, 0.528, 17.00); seed = 3.23; }
    else if (i == 2)  { geom = vec3(0.2007, 0.7994, 0.0883); meta = vec3(4.0, 0.325, 12.13); seed = 3.61; }
    else if (i == 3)  { geom = vec3(0.2588, 0.8506, 0.0644); meta = vec3(3.0, 0.427, 14.57); seed = 4.18; }
    else if (i == 4)  { geom = vec3(0.3271, 0.9352, 0.0909); meta = vec3(0.0, 0.743, 22.16); seed = 4.52; }
    else if (i == 5)  { geom = vec3(0.4072, 0.6536, 0.0677); meta = vec3(5.0, 0.720, 21.59); seed = 5.15; }
    else if (i == 6)  { geom = vec3(0.4646, 0.7148, 0.0776); meta = vec3(3.0, 0.632, 19.49); seed = 5.79; }
    else if (i == 7)  { geom = vec3(0.5115, 0.6898, 0.0807); meta = vec3(3.0, 0.396, 13.83); seed = 6.27; }
    else if (i == 8)  { geom = vec3(0.6204, 0.9567, 0.0677); meta = vec3(1.0, 0.739, 22.05); seed = 6.53; }
    else if (i == 9)  { geom = vec3(0.6863, 0.9235, 0.0897); meta = vec3(4.0, 0.496, 16.22); seed = 7.12; }
    else if (i == 10) { geom = vec3(0.7305, 0.7832, 0.0878); meta = vec3(2.0, 0.337, 12.40); seed = 7.45; }
    else if (i == 11) { geom = vec3(0.8097, 0.9057, 0.0719); meta = vec3(3.0, 0.816, 23.90); seed = 8.07; }
    else if (i == 12) { geom = vec3(0.8620, 0.6875, 0.0811); meta = vec3(5.0, 0.688, 20.82); seed = 8.64; }
    else              { geom = vec3(0.9107, 0.6471, 0.0632); meta = vec3(3.0, 0.489, 16.06); seed = 9.13; }

    vec2 diff = gMid - vec2(geom.x * ax, geom.y);
    float maxR = geom.z * maxRMult;
    float r2 = dot(diff, diff);
    if (r2 > maxR * maxR) return;

    float driftGlow = 0.95 + 0.05 * sin(t * 0.42 + seed * 3.1);
    float irregDip = fastBokehBlink(t, seed, meta.z, 0.34, 0.58);
    accumBokehDual(r2, geom.z, bokehPalette(int(meta.x)), meta.y * driftGlow * irregDip, needBlur, colClear, colBlur);
}

// Precomputed exact HQ Layer 2 (12 medium bokeh, sorted by xNorm) — ZERO hash32 calls!
void evalMedBokehDisc(int i, vec2 gMid, float ax, float t, float maxRMult, bool needBlur,
                      inout vec3 colClear, inout vec3 colBlur) {
    vec3 geom;
    vec3 meta;
    float seed;
    if (i == 0)       { geom = vec3(0.1009, 0.6257, 0.0385); meta = vec3(0.0, 0.243, 16.72); seed = 15.52; }
    else if (i == 1)  { geom = vec3(0.1462, 0.7887, 0.0505); meta = vec3(1.0, 0.256, 17.28); seed = 14.37; }
    else if (i == 2)  { geom = vec3(0.2148, 0.4757, 0.0370); meta = vec3(1.0, 0.190, 14.45); seed = 13.91; }
    else if (i == 3)  { geom = vec3(0.2705, 0.5186, 0.0429); meta = vec3(2.0, 0.251, 17.02); seed = 16.84; }
    else if (i == 4)  { geom = vec3(0.3315, 0.5585, 0.0370); meta = vec3(5.0, 0.421, 24.33); seed = 15.11; }
    else if (i == 5)  { geom = vec3(0.3438, 0.3938, 0.0479); meta = vec3(4.0, 0.404, 23.60); seed = 11.45; }
    else if (i == 6)  { geom = vec3(0.3843, 0.5363, 0.0522); meta = vec3(1.0, 0.365, 21.95); seed = 13.18; }
    else if (i == 7)  { geom = vec3(0.4026, 0.7550, 0.0409); meta = vec3(1.0, 0.368, 22.06); seed = 12.64; }
    else if (i == 8)  { geom = vec3(0.4503, 0.5803, 0.0483); meta = vec3(0.0, 0.216, 15.53); seed = 10.82; }
    else if (i == 9)  { geom = vec3(0.6695, 0.7201, 0.0359); meta = vec3(4.0, 0.428, 24.61); seed = 16.19; }
    else if (i == 10) { geom = vec3(0.7930, 0.7773, 0.0430); meta = vec3(3.0, 0.405, 23.62); seed = 12.11; }
    else              { geom = vec3(0.9160, 0.7609, 0.0573); meta = vec3(5.0, 0.390, 22.99); seed = 10.23; }

    vec2 diff = gMid - vec2(geom.x * ax, geom.y);
    float maxR = geom.z * maxRMult;
    float r2 = dot(diff, diff);
    if (r2 > maxR * maxR) return;

    float driftGlow = 0.96 + 0.04 * sin(t * 0.38 + seed * 4.7);
    float irregDip = fastBokehBlink(t, seed, meta.z, 0.28, 0.55);
    accumBokehDual(r2, geom.z, bokehPalette(int(meta.x)), meta.y * driftGlow * irregDip, needBlur, colClear, colBlur);
}

// ───────────────────────── Night street + giant bokeh scene (single dual pass) ─────────────────────────

void evalNeonClockSceneDual(vec2 gFar, vec2 gMid, float t, float aspect, bool needBlur,
                            out vec3 colClear, out vec3 colBlur) {
    float ax = aspect;
    float invAx = 1.0 / ax;
    const float hz = 0.58;
    float y = gFar.y;

    float up = sat((hz - y) * (1.0 / hz));
    float dyHz = abs(y - hz);
    float eHz = exp(-dyHz * 5.5);
    float eHz3 = eHz * eHz * eHz;
    vec3 baseCol = vec3(0.010, 0.013, 0.028) * (0.55 + 0.45 * up)
                 + vec3(0.024, 0.022, 0.044) * eHz
                 + vec3(0.020, 0.012, 0.008) * eHz3;

    if (y > 0.39 && y < 0.69 && gFar.x < ax * 0.79) {
        float x0 = gFar.x * 2.2 + 4.1;
        float skyN = 0.65 * vnoise1D(x0) + 0.35 * vnoise1D(x0 * 2.03 + 17.1);
        float skyLine = hz - 0.16 * skyN * (1.0 - smoothstep(ax * 0.45, ax * 0.78, gFar.x));
        float bldg = smoothstep(skyLine - 0.02, skyLine + 0.03, y) * (1.0 - smoothstep(hz, hz + 0.10, y));
        baseCol = mix(baseCol, vec3(0.006, 0.007, 0.014), bldg * 0.65);
    }

    if (y > hz - 0.015) {
        float road = smoothstep(hz - 0.01, hz + 0.08, y);
        vec3 asphalt = vec3(0.006, 0.007, 0.013) + vec3(0.016, 0.015, 0.028) * eHz;
        baseCol = mix(baseCol, asphalt, road);
    }

    colClear = baseCol;
    colBlur  = baseCol;

    float maxRMult = needBlur ? 2.40 : 1.05;
    float xNorm = gMid.x * invAx;

    // Layer 1: Exact 14 HQ large bokeh discs — spatially indexed window along X
    if (gMid.y > 0.64 - 0.105 * maxRMult) {
        float uX = (xNorm - 0.04) * (14.0 / 0.92);
        int span = needBlur ? 2 : 1;
        int cI = int(floor(uX));
        int iMin = max(0, cI - span);
        int iMax = min(13, cI + span);
        for (int i = iMin; i <= iMax; i++) {
            evalLargeBokehDisc(i, gMid, ax, t, maxRMult, needBlur, colClear, colBlur);
        }
    }

    // Layer 2: Exact 12 HQ medium bokeh discs — single call-site loop (zero code bloat!)
    float medPad = 0.058 * maxRMult;
    if (gMid.y > 0.39 - medPad && gMid.y < 0.80 + medPad) {
        int mMin = 0;
        int mMax = -1;
        if (xNorm < 0.25) {
            mMin = 0; mMax = 4;
        } else if (xNorm < 0.56) {
            mMin = 1; mMax = 8;
        } else if (gMid.y > 0.71 - medPad) {
            mMin = 8; mMax = 11;
        }
        for (int i = mMin; i <= mMax; i++) {
            evalMedBokehDisc(i, gMid, ax, t, maxRMult, needBlur, colClear, colBlur);
        }
    }

    // Layer 3: 3 moving cars — tightly culled to road corridor
    float carPad = 0.048 * maxRMult;
    if (gMid.y > 0.58 - carPad && gMid.y < 0.68 + carPad && abs(gMid.x - ax * 0.34) < 0.29 + carPad) {
        for (int i = 0; i < 3; i++) {
            float fi = float(i);
            bool oncoming = (i != 1);
            float prog = fract(t * (0.055 + fi * 0.012) + fi * 0.33);
            float depth = oncoming ? mix(100.0, 9.0, prog) : mix(9.0, 100.0, prog);
            float fade = smoothstep(9.0, 18.0, depth) * (1.0 - smoothstep(72.0, 100.0, depth));
            if (fade < 0.005) continue;
            float invD = 0.85 / depth;
            float cy = hz + 0.95 * invD;
            float rCar = 0.048 * (1.0 - 0.45 / max(depth, 1.0));
            float maxR = rCar * maxRMult;
            float dy = gMid.y - cy;
            if (abs(dy) > maxR) continue;

            float cx = ax * 0.34 + (oncoming ? -2.2 : 2.2) * invD;
            float sep = 0.70 * invD;
            float maxR2 = maxR * maxR;
            vec3 carCol = oncoming ? vec3(1.00, 0.94, 0.82) : vec3(1.00, 0.10, 0.08);
            float pwr = 0.52 * fade;

            for (int s = 0; s < 2; s++) {
                float dx = gMid.x - (s == 0 ? (cx - sep) : (cx + sep));
                float r2 = dx * dx + dy * dy;
                if (r2 < maxR2) accumBokehDual(r2, rCar, carCol, pwr, needBlur, colClear, colBlur);
            }
        }
    }

    evalNeonClockDual(gMid, t, ax, needBlur, colClear, colBlur);
}

// ───────────────────────── rain falling outside ─────────────────────────

float rainCurtainLayer(vec2 p, float t, float heavy, float cols, float spd, float segLen, float seedOff, float threshold, float presThresh) {
    float px = p.x * cols;
    float column = floor(px);
    float lx = abs(fract(px) - 0.5);
    if (lx > 0.35) return 0.0;

    float chx = hash12(vec2(column, 11.0 + seedOff * 3.0));
    if (chx < threshold) return 0.0;

    float chy = fract(chx * 17.31);
    float chz = fract(chx * 43.17);
    float rep = (2.5 + 2.0 * chy) * mix(1.0, 1.6, heavy);
    float speed = spd * (0.8 + 0.4 * chz) * mix(1.0, 1.15, heavy);
    float w = (p.y - t * speed) * rep + fract(chx * 91.7) * 17.0;
    float k = floor(w);
    vec3 dh = fastHash32(vec2(column * 0.731 + k * 1.913, 3.7 + seedOff));
    if (dh.z < presThresh) return 0.0;

    float start = dh.x * 0.55;
    float len = segLen * rep * (0.7 + 0.6 * dh.y);
    float v = fract(w) - start;
    if (v <= 0.0 || v >= len) return 0.0;

    float streak = sat(min(v / (len * 0.3), (len - v) / (len * 0.45)));
    float line = sat((0.35 - lx) * (1.0 / 0.27));
    return streak * line * (0.4 + 0.6 * chx);
}

float rainCurtain(vec2 g, float t, float heavy) {
    float threshold = mix(0.72, 0.14, heavy);
    float presThresh = mix(0.30, 0.12, heavy);
    vec2 p = vec2(g.x + g.y * mix(0.05, 0.08, heavy), g.y);
    float r = rainCurtainLayer(p, t, heavy, 300.0, 0.55, 0.028, 0.0, threshold, presThresh);
    if (heavy > 0.35) {
        r += rainCurtainLayer(p, t, heavy, 460.0, 0.36, 0.017, 1.0, threshold, presThresh) * 0.55;
    }
    return r;
}

// ───────────────────────── realistic water drops & organic sparse trickles ─────────────────────────

struct DropResult {
    vec2  normal;
    float mask;
    float trail;
    float freshTrail;
    float radius;
};

void evalTrickleCol(float col, vec2 g, float t, float cycleScale, float invCycleScale, float invResY,
                    inout DropResult res) {
    const float COL_W = 0.068;
    vec3 ch = fastHash32(vec2(col * 3.17 + 1.3, 5.9));
    float invBaseCycle = mix(1.0 / 68.0, 1.0 / 40.0, ch.x) * invCycleScale;
    float baseCycle = 1.0 / invBaseCycle;
    float slotPhase = fract(col * 0.6180339) * baseCycle + ch.y * 12.0;
    float rawTime = t + slotPhase;
    float epoch = floor(rawTime * invBaseCycle);

    vec3 h1 = fastHash32(vec2(col * 11.3 + epoch * 5.71, 1.9 + epoch * 0.37));
    float x0 = (col + mix(0.15, 0.85, h1.x)) * COL_W;
    float r0 = mix(0.0105, 0.0195, h1.z * h1.z);

    if (abs(g.x - x0) > r0 * 1.40 + 0.007) return;

    float age = rawTime - epoch * baseCycle;
    vec3 h2 = fastHash32(vec2(col * 17.9 + epoch * 3.13, 9.4 + col * 0.53));
    vec3 h3 = fastHash32(vec2(col * 23.1 + epoch * 7.43, 14.2));

    float yStart = mix(0.01, 0.58, h1.y * h1.y);
    float travelDist = mix(0.32, 1.05, h2.x);
    float yEnd = min(1.08, yStart + travelDist);
    float span = max(yEnd - yStart, 0.15);

    const float gatherDur = 0.9;
    float slideDur = mix(1.6, 3.8, h2.y) * (span * (1.0 / 0.72));
    float slideT = age - gatherDur;
    float u = sat(slideT / max(slideDur, 0.1));

    float stallFreq = mix(2.0, 4.5, h2.z);
    float stallPhi = h3.x * 6.2831;
    float phaseAngle = u * stallFreq * 6.2831 + stallPhi;
    float uWarp = sat(u + (0.86 / (stallFreq * 6.2831)) * (sin(phaseAngle) - sin(stallPhi)));
    float headY = mix(yStart, yEnd, uWarp);

    if (g.y < yStart - r0 * 2.4 || g.y > headY + r0 * 2.4) return;

    float wobAmp = mix(0.0018, 0.0052, h3.y);
    float wobFreq = mix(9.0, 18.0, h3.z);
    float pathX = x0 + wobAmp * sin(g.y * wobFreq + h3.x * 30.0);
    float cycleFade = smoothstep(baseCycle, baseCycle - 4.5, age);

    // 1. Plump sliding teardrop head
    float growIn = sat(age * (1.0 / gatherDur));
    float afterSlide = max(slideT - slideDur, 0.0);
    float stopFade = (yEnd < 1.01) ? (1.0 - smoothstep(3.0, 14.0, afterSlide)) : 1.0;
    float rHead = r0 * mix(0.55, 1.0, growIn) * mix(1.0, 0.82, uWarp) * stopFade * cycleFade;

    if (rHead > 0.0012 && headY < 1.05 && abs(g.y - headY) < rHead * 2.4) {
        float moveSpeed = (slideT > 0.0 && slideT < slideDur)
            ? sat(0.5 + 0.5 * cos(phaseAngle))
            : 0.0;
        float headX = x0 + wobAmp * sin(headY * wobFreq + h3.x * 30.0);
        vec2 d = (g - vec2(headX, headY)) / rHead;
        float st = mix(1.22, 1.72, moveSpeed);
        float py = d.y < 0.0 ? d.y / st : d.y / (1.0 + (st - 1.0) * 0.25);
        float taper = 1.0 + max(-py, 0.0) * (st - 1.0) * 0.65;
        vec2 q = vec2(d.x * taper, py);
        float l2 = dot(q, q);
        if (l2 < 1.25) {
            float aa2 = max(2.8 * invResY / rHead, 0.040);
            float m = 1.0 - smoothstep(1.0 - aa2, 1.0 + aa2, l2);
            if (m > res.mask) {
                res.mask = m;
                res.normal = q * 0.92;
                res.radius = rHead;
            }
        }
    }

    // 2. Lingering cleared dark trail from yStart down to headY
    if (slideT > 0.0 && g.y >= yStart - r0 && g.y <= headY + r0 * 0.4) {
        float distToPath = abs(g.x - pathX);
        if (distToPath < r0 * 1.28) {
            float fracAlong = sat((g.y - yStart) / span);
            float passAge = max(age - (gatherDur + slideDur * fracAlong), 0.0);
            float reFogTime = mix(22.0, 48.0, h3.z) * cycleScale;
            float ageFade = exp(-passAge / reFogTime) * cycleFade;

            float trailHalfW = r0 * mix(0.92, 0.72, fracAlong) * mix(0.95, 0.65, sat(passAge / (reFogTime * 1.4)));
            float endCap = smoothstep(yStart - r0 * 0.5, yStart + r0 * 0.8, g.y)
                         * (1.0 - smoothstep(headY - r0 * 0.2, headY + r0 * 0.5, g.y));
            float tr = (1.0 - smoothstep(trailHalfW * 0.70, trailHalfW * 1.15, distToPath)) * endCap * ageFade;
            res.trail = max(res.trail, tr);
            res.freshTrail = max(res.freshTrail, tr * exp(-passAge * (1.0 / 9.0)));

            // 3. Tiny shed droplets left along the trail
            if (g.y < headY - r0 * 1.5 && ageFade > 0.12) {
                const float beadFreq = 46.0;
                float bid = floor(g.y * beadFreq);
                vec3 bh = fastHash32(vec2(bid + col * 13.7, epoch * 5.3 + 4.1));
                if (bh.x < 0.48) {
                    float evap = sat(1.0 - passAge / mix(12.0, 28.0, bh.y));
                    float br = mix(0.0018, 0.0044, bh.y * bh.y) * evap * cycleFade;
                    if (br > 0.0005) {
                        vec2 bc = vec2(pathX + (bh.z - 0.5) * r0 * 0.75,
                                       (bid + 0.5 + (bh.y - 0.5) * 0.42) * (1.0 / beadFreq));
                        vec2 bd = (g - bc) / br;
                        float bl2 = dot(bd, bd);
                        if (bl2 < 1.35) {
                            float baa2 = max(2.8 * invResY / br, 0.090);
                            float bm = 1.0 - smoothstep(1.0 - baa2, 1.0 + baa2, bl2);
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
    }
}

DropResult evalTrickleTracks(vec2 g, float t, float heavy, float invResY) {
    DropResult res;
    res.normal = vec2(0.0);
    res.mask = 0.0;
    res.trail = 0.0;
    res.freshTrail = 0.0;
    res.radius = 0.0;

    const float COL_W = 0.068;
    float cycleScale = mix(1.25, 0.55, heavy);
    float invCycleScale = 1.0 / cycleScale;
    float uCol = g.x * (1.0 / COL_W);
    float baseCol = floor(uCol);
    float fx = fract(uCol);

    int nCols = (fx < 0.28 || fx > 0.72) ? 2 : 1;
    float nbCol = baseCol + (fx < 0.5 ? -1.0 : 1.0);
    for (int k = 0; k < 2; k++) {
        if (k >= nCols) break;
        float col = (k == 0) ? baseCol : nbCol;
        if (col >= 0.0) {
            evalTrickleCol(col, g, t, cycleScale, invCycleScale, invResY, res);
        }
    }
    return res;
}

// Static resting drops sitting patiently on the pane (3 natural size tiers, zero sqrt!)
void accumStaticDrop(vec2 g, float t, float scale, float invScale, float seed, float density, float invSag,
                     float invResY, float keepStatic,
                     inout float dropMask, inout vec2 dropN, inout float dropR, inout float wiped) {
    vec2 p = g * scale;
    vec2 id = floor(p);
    vec3 h = fastHash32(id + seed);
    if (h.x > density) return;

    float cyc = fract(t * (0.006 + 0.010 * h.y) + h.z);
    float grow = min(min(cyc * 16.6, (1.0 - cyc) * 16.6), 1.0);
    float rad = mix(0.14, 0.34, h.z * h.z) * grow;
    if (rad < 0.04) return;

    vec2 f = fract(p) - 0.5;
    vec2 c = (h.xy - 0.5) * ((1.0 - 2.0 * rad) * 0.88);
    float invRad = 1.0 / rad;
    vec2 d = (f - c) * invRad;
    if (d.y < 0.0) d.y *= invSag;
    float l2 = dot(d, d);
    if (l2 > 1.75) return;

    float aa2 = max(2.8 * scale * invResY * invRad, 0.060);
    float m = (1.0 - smoothstep(1.0 - aa2, 1.0 + aa2, l2)) * keepStatic;
    float tr = (1.0 - smoothstep(0.64, 1.74, l2)) * (0.88 * keepStatic);
    wiped = max(wiped, tr);
    if (m > dropMask) {
        dropMask = m;
        dropN = d * 0.88;
        dropR = rad * invScale;
    }
}

void accumMicroDrop(vec2 g, float scale, float seed, float presence, float strength, float invResY,
                    inout float bestMask, inout vec2 bestN, inout float bestStr) {
    if (presence < 0.01) return;
    vec2 p = g * scale;
    vec2 id = floor(p);
    vec3 h = fastHash32(id + seed);
    if (h.z > presence * 0.82) return;

    float rz = fract(h.x * 19.37 + h.y * 11.13);
    float rad = mix(0.12, 0.34, rz * rz);
    vec2 c = (h.xy - 0.5) * (1.0 - 2.0 * rad);
    vec2 f = fract(p) - 0.5;
    float invRad = 1.0 / rad;
    vec2 d = (f - c) * invRad;
    float l2 = dot(d, d);
    if (l2 > 1.35) return;

    float aa2 = max(2.8 * scale * invResY * invRad, 0.090);
    float m = 1.0 - smoothstep(1.0 - aa2, 1.0 + aa2, l2);
    if (m > bestMask) {
        bestMask = m;
        bestN = d * 0.85;
        bestStr = strength;
    }
}

// ───────────────────────── main shader ─────────────────────────

void mainImage(out vec4 fragColor, in vec2 fragCoord) {
    vec2 res = max(iResolution.xy, vec2(1.0));
    float invResY = 1.0 / res.y;
    vec2 uvScreen = fragCoord / res;
    vec2 uvTop = uvScreen;
    float aspect = res.x * invResY;
    float t = iTime;

    // 3-plane slow handheld camera parallax
    vec2 drift = vec2(
        sin(t * 0.073) * 0.55 + sin(t * 0.131 + 1.7) * 0.45,
        cos(t * 0.061 + 0.8) * 0.55 + sin(t * 0.109 + 2.4) * 0.45
    ) * RAIN_CAMERA_DRIFT;

    vec2 uvFar   = (uvTop - 0.5) * (1.0 / 1.015) + 0.5 + drift * 0.005;
    vec2 uvMid   = (uvTop - 0.5) * (1.0 / 1.025) + 0.5 + drift * 0.012;
    vec2 uvGlass = (uvTop - 0.5) * (1.0 / 1.035) + 0.5 + drift * 0.022;

    vec2 gFar   = vec2(uvFar.x * aspect, uvFar.y);
    vec2 gMid   = vec2(uvMid.x * aspect, uvMid.y);
    vec2 gGlass = vec2(uvGlass.x * aspect, uvGlass.y);

    // ── Organic sparse fast trickling drops & lingering cleared trails
    DropResult trk = evalTrickleTracks(gGlass, t, RAIN_HEAVY, invResY);

    // ── Rich multi-scale static resting drops (swept clean inside fresh trails!)
    float keepStatic = 1.0 - smoothstep(0.18, 0.55, trk.freshTrail);

    float dropMask = trk.mask;
    vec2  dropN    = trk.normal;
    float dropR    = trk.radius;
    float wiped    = trk.trail;

    if (keepStatic > 0.001 && (dropMask < 0.999 || wiped < 0.88)) {
        accumStaticDrop(gGlass, t, 18.0, 1.0 / 18.0,  3.1, mix(0.12, 0.22, RAIN_HEAVY), 1.0 / 1.16, invResY, keepStatic, dropMask, dropN, dropR, wiped);
        if (dropMask < 0.999 || wiped < 0.88) {
            accumStaticDrop(gGlass, t, 31.0, 1.0 / 31.0, 17.4, mix(0.32, 0.48, RAIN_HEAVY), 1.0 / 1.08, invResY, keepStatic, dropMask, dropN, dropR, wiped);
        }
        if (dropMask < 0.999 || wiped < 0.88) {
            accumStaticDrop(gGlass, t, 54.0, 1.0 / 54.0, 41.2, mix(0.38, 0.54, RAIN_HEAVY), 1.0 / 1.03, invResY, keepStatic, dropMask, dropN, dropR, wiped);
        }
    }
    wiped = sat(wiped);

    // ── Condensation / mist map
    vec2 fp = gGlass * 3.1;
    float s1 = sin(fp.x + 0.65 * sin(fp.y * 1.35 + 1.1));
    float s2 = cos(fp.y * 1.25 - 0.55 * s1 + fp.x * 0.85);
    float baseFog = mix(0.65, 1.0, smoothstep(0.20, 0.78, 0.50 + 0.36 * s1 * s2 + 0.14 * s2));
    baseFog *= mix(0.86, 1.0, uvGlass.y);
    float smudge = 0.50 + 0.35 * s2 + 0.15 * sin(gGlass.x * 10.7 - gGlass.y * 8.9);
    float fog = sat(baseFog * RAIN_FOG_STRENGTH * (0.78 + 0.35 * smudge) * (1.0 - wiped * 0.98));

    // ── Micro condensation beads (3 scales; skipped inside main drops)
    float bestBMask = 0.0;
    vec2  bestBN    = vec2(0.0);
    float bStrength = 0.0;
    if (dropMask < 0.999) {
        float fogPres = smoothstep(0.25, 0.80, fog);
        accumMicroDrop(gGlass,  90.0,  0.0, fogPres, 0.90, invResY, bestBMask, bestBN, bStrength);
        if (bestBMask < 0.999) {
            accumMicroDrop(gGlass, 160.0, 13.7, fogPres, 0.70, invResY, bestBMask, bestBN, bStrength);
        }
        if (bestBMask < 0.999) {
            float wetPres = trk.freshTrail * (1.0 - fog);
            accumMicroDrop(gGlass, 210.0, 41.3, wetPres, 0.80, invResY, bestBMask, bestBN, bStrength);
        }
    }

    // ── SINGLE unified dual-layer scene evaluation per pixel (produces BOTH exact clearCol & blurCol!)
    vec2 evalOff = vec2(0.0);
    float beadWeight = bestBMask * bStrength;

    vec3 dropN3 = vec3(0.0, 0.0, 1.0);
    float dropEdge = 0.0;
    bool needBlur = (dropMask < 0.999);

    if (dropMask > 0.001) {
        float nz = sqrt(sat(1.0 - dot(dropN, dropN)));
        dropN3 = normalize(vec3(dropN, max(nz, 0.08)));
        dropEdge = 1.0 - dropN3.z;
        float refrAmt = 0.032 + dropR * 2.2;
        evalOff = -dropN3.xy * (refrAmt * dropMask);
        if (dropN3.y > 0.05 && dropEdge > 0.10) needBlur = true;
    } else if (beadWeight > 0.001) {
        evalOff = -bestBN * (0.020 * beadWeight);
    } else if (wiped > 0.01) {
        evalOff = vec2(
            sin(gGlass.x * 165.0 + gGlass.y * 95.0),
            cos(gGlass.y * 155.0 - gGlass.x * 85.0)
        ) * (0.0022 * wiped);
    }

    vec3 clearScene, blurScene;
    evalNeonClockSceneDual(gFar + evalOff, gMid + evalOff, t, aspect, needBlur, clearScene, blurScene);

    float lumBlur = dot(blurScene, vec3(0.2126, 0.7152, 0.0722));
    vec3 fogCol = blurScene * 0.82 + lumBlur * 0.14 + vec3(0.014, 0.016, 0.024);

    vec3 clearCol = clearScene * (1.0 - 0.24 * wiped);
    if (dropMask < 0.99 && fog < 0.50 && beadWeight < 0.95) {
        float rainVis = smoothstep(0.50, 0.24, fog);
        vec3 rainLight = blurScene / (1.0 + lumBlur * 1.5);
        clearCol += rainCurtain(vec2(uvTop.x * aspect, uvTop.y), t, RAIN_HEAVY)
                  * rainLight * (mix(1.1, 2.6, RAIN_HEAVY) * rainVis);
    }

    vec3 glass = mix(clearCol, fogCol, fog);

    // Micro condensation beads: crisp refracted clearScene with dark rim over soft misty glass
    if (beadWeight > 0.001 && dropMask < 0.999) {
        float bnz = sqrt(sat(1.0 - dot(bestBN, bestBN)));
        float bedge = 1.0 - bnz;
        vec3 bcol = clearScene * ((1.0 - smoothstep(0.25, 0.85, bedge) * 0.85) * 1.05);
        glass = mix(glass, bcol, beadWeight);
    }

    // Main & resting drops: sharp refracted clearScene + dark TIR rim + specular + lower caustic glow
    vec3 rainCol = glass;
    if (dropMask > 0.001) {
        vec3 dropCol = clearScene * (1.08 * (1.0 - smoothstep(0.18, 0.70, dropEdge) * 0.88));

        const vec3 L = normalize(vec3(-0.35, -0.75, 0.55));
        float spec = pow(sat(dot(dropN3, L)), 140.0);
        float specLum = needBlur ? lumBlur : dot(clearScene, vec3(0.2126, 0.7152, 0.0722));
        dropCol += spec * (0.04 + specLum * 0.85);

        float lower = sat(dropN3.y * 1.5) * smoothstep(0.12, 0.45, dropEdge) * (1.0 - smoothstep(0.50, 0.80, dropEdge));
        dropCol += lower * blurScene * 0.72;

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
