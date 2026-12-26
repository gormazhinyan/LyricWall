let shaderSource = #"""
#include <metal_stdlib>
using namespace metal;

constexpr sampler smp(filter::linear, mip_filter::linear, address::clamp_to_edge);

struct U {
    float4 c0;
    float4 c1;
    float4 c2;
    float4 b0;
    float4 b1;
    float2 res;
    float time;
    float level;
    float bass;
    float flash;
    float coverMix;
    float pad0;
    int mode;
    int gridW;
    int weather;
    int isDay;
};

float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

float hash11(float n) {
    return fract(sin(n * 12.9898) * 43758.5453);
}

float vnoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 w = f * f * (3.0 - 2.0 * f);
    float a = hash21(i);
    float b = hash21(i + float2(1.0, 0.0));
    float c = hash21(i + float2(0.0, 1.0));
    float d = hash21(i + float2(1.0, 1.0));
    return mix(mix(a, b, w.x), mix(c, d, w.x), w.y);
}

float fbm(float2 p) {
    float v = 0.0;
    float a = 0.5;
    for (int i = 0; i < 5; i++) {
        v += a * vnoise(p);
        p = p * 2.03 + float2(1.7, 9.2);
        a *= 0.5;
    }
    return v;
}

float fbm3(float2 p) {
    float v = 0.0;
    float a = 0.5;
    for (int i = 0; i < 3; i++) {
        v += a * vnoise(p);
        p = p * 2.07 + float2(3.1, 1.3);
        a *= 0.5;
    }
    return v;
}

float2 mod2(float2 a, float2 b) {
    return a - b * floor(a / b);
}

float2 rot2(float2 p, float a) {
    float c = cos(a);
    float s = sin(a);
    return float2(p.x * c - p.y * s, p.x * s + p.y * c);
}

float band(constant U& u, int i) {
    int k = clamp(i, 0, 7);
    if (k < 4) { return u.b0[k]; }
    return u.b1[k - 4];
}

float3 pal3(constant U& u, float x) {
    float f = fract(x) * 3.0;
    if (f < 1.0) { return mix(u.c0.rgb, u.c1.rgb, f); }
    if (f < 2.0) { return mix(u.c1.rgb, u.c2.rgb, f - 1.0); }
    return mix(u.c2.rgb, u.c0.rgb, f - 2.0);
}

float coverMask(float2 uv, constant U& u) {
    if (u.coverMix >= 0.999) { return 1.0; }
    float n = 0.5 + 0.25 * sin(uv.x * 7.0 + 2.0 * sin(uv.y * 5.0)) + 0.25 * sin(uv.y * 8.0 + 2.0 * sin(uv.x * 6.0 + 2.0));
    return smoothstep(0.0, 0.35, u.coverMix * 1.4 - n);
}

float3 coverMixed(texture2d<float> cur, texture2d<float> prev, float2 uv, float lod, float m) {
    float3 a = cur.sample(smp, uv, level(lod)).rgb;
    if (m >= 0.999) { return a; }
    return mix(prev.sample(smp, uv, level(lod)).rgb, a, m);
}

float3 coverAt(texture2d<float> cur, texture2d<float> prev, float2 uv, float lod, constant U& u) {
    float3 a = cur.sample(smp, uv, level(lod)).rgb;
    if (u.coverMix >= 0.999) { return a; }
    float3 b = prev.sample(smp, uv, level(lod)).rgb;
    return mix(b, a, coverMask(uv, u));
}

float2 shakeOffset(constant U& u) {
    float t = u.time;
    return u.flash * 0.012 * float2(sin(t * 91.0), cos(t * 77.0));
}

float3 edgeGlow(float2 uv, constant U& u) {
    float t = u.time;
    float edge = smoothstep(0.55, 1.0, max(abs(uv.x - 0.5), abs(uv.y - 0.5)) * 2.0);
    float3 glow = mix(u.c0.rgb, u.c1.rgb, clamp(uv.x + 0.25 * sin(t * 0.3), 0.0, 1.0));
    return glow * edge * (0.35 + 0.65 * u.bass);
}

float stars(float2 p, float scale, float t) {
    float2 g = p * scale;
    float2 id = floor(g);
    float2 f = fract(g) - 0.5;
    float h = hash21(id);
    if (h < 0.85) { return 0.0; }
    float2 o = float2(hash21(id + 7.1), hash21(id + 3.3)) - 0.5;
    float d = length(f - o * 0.6);
    float tw = 0.6 + 0.4 * sin(t * (1.0 + 3.0 * h) + h * 40.0);
    return smoothstep(0.08, 0.0, d) * tw;
}

float hexDist(float2 p) {
    p = abs(p);
    float c = dot(p, normalize(float2(1.0, 1.73)));
    return max(c, p.x);
}

float4 hexCoords(float2 uv) {
    float2 r = float2(1.0, 1.73);
    float2 h = r * 0.5;
    float2 a = mod2(uv, r) - h;
    float2 b = mod2(uv - h, r) - h;
    float2 gv = dot(a, a) < dot(b, b) ? a : b;
    float y = 0.5 - hexDist(gv);
    float2 id = uv - gv;
    return float4(gv.x, y, id.x, id.y);
}

struct QOut {
    float4 pos [[position]];
    float2 uv;
};

vertex QOut quadVS(uint vid [[vertex_id]], constant U& u [[buffer(0)]]) {
    const float2 pts[4] = { float2(-1.0, -1.0), float2(1.0, -1.0), float2(-1.0, 1.0), float2(1.0, 1.0) };
    QOut o;
    float2 p = pts[vid] * (1.0 + u.flash * 0.03) + shakeOffset(u);
    o.pos = float4(p, 0.0, 1.0);
    o.uv = pts[vid] * 0.5 + 0.5;
    return o;
}

float3 fxAurora(float2 p, constant U& u) {
    float t = u.time;
    float2 q = p * 1.5;
    float n1 = fbm(q + float2(t * 0.05, t * 0.03));
    float n2 = fbm(q * 1.3 + n1 * 2.0 + float2(-t * 0.04, t * 0.06));
    float3 col = mix(u.c0.rgb, u.c1.rgb, smoothstep(0.2, 0.8, n1));
    col = mix(col, u.c2.rgb, smoothstep(0.3, 0.9, n2));
    col *= 0.5 + 0.7 * u.level;
    col *= 1.0 - 0.35 * length(p);
    return col;
}

float3 fxTunnel(float2 p, constant U& u) {
    float t = u.time;
    float r = length(p);
    float a = atan2(p.y, p.x);
    float z = 0.4 / max(r, 0.02) + t * (0.6 + 1.5 * u.bass);
    float rings = 0.5 + 0.5 * sin(z * 6.0);
    float spokes = 0.5 + 0.5 * sin(a * 12.0 + z * 0.5);
    float3 c = mix(u.c0.rgb, u.c2.rgb, 0.5 + 0.5 * sin(z * 0.7));
    float3 col = c * pow(rings * spokes, 3.0) * 2.0;
    col = mix(col, u.c1.rgb, pow(rings, 12.0) * 0.8);
    col *= smoothstep(0.0, 0.5, r) * (0.6 + 0.8 * u.level);
    return col;
}

float3 fxLines(float2 p, constant U& u) {
    float t = u.time;
    float3 col = float3(0.0);
    for (int i = 0; i < 6; i++) {
        float fi = float(i);
        float y = 0.15 * sin(p.x * (2.0 + fi * 0.5) + t * (0.6 + 0.15 * fi) + fi) * (1.0 + u.bass * 1.5) + (fi - 2.5) * 0.08;
        float d = abs(p.y - y);
        float3 c = (i % 3 == 0) ? u.c0.rgb : ((i % 3 == 1) ? u.c1.rgb : u.c2.rgb);
        col += c * (0.0025 / (d + 0.0015)) * (0.5 + u.level);
    }
    return col / (1.0 + col);
}

float3 fxLiquid(float2 uv, float2 p, float aspect, constant U& u, texture2d<float> cover, texture2d<float> prev) {
    float t = u.time;
    float2 q = float2(uv.x, 1.0 - uv.y);
    float zoom = 1.0 - 0.05 * u.bass;
    float2 cuv = 0.5 + (q - 0.5) * float2(1.0, 1.0 / aspect) * zoom;
    float2 warp = float2(fbm(cuv * 3.0 + float2(t * 0.07, 0.0)), fbm(cuv * 3.0 + float2(5.2, -t * 0.06))) - 0.5;
    cuv += warp * (0.10 + 0.12 * u.bass);
    float3 a1 = coverAt(cover, prev, cuv, 3.5, u);
    float3 a2 = coverAt(cover, prev, cuv * 0.9 + 0.05 + warp * 0.1, 6.0, u);
    float3 col = mix(a1, a2, 0.5);
    col = col * (0.55 + 0.5 * u.level);
    col *= 1.0 - 0.45 * length(p);
    return col;
}

float3 fxCity(float2 uv, float aspect, constant U& u) {
    float t = u.time;
    float3 sky = mix(u.c0.rgb * 0.35, float3(0.01, 0.01, 0.03), smoothstep(0.2, 1.0, uv.y));
    float3 col = sky;
    float2 sp = float2(uv.x * aspect, uv.y);
    col += float3(stars(sp, 90.0, t)) * smoothstep(0.35, 0.8, uv.y);
    float2 mp = sp - float2(aspect * 0.78, 0.78);
    float md = length(mp);
    col += mix(u.c2.rgb, float3(1.0), 0.6) * smoothstep(0.075, 0.07, md);
    col += u.c2.rgb * 0.25 * exp(-md * 9.0);

    for (int L = 0; L < 3; L++) {
        float fl = float(L);
        float cols = 26.0 - fl * 6.0;
        float speed = 0.01 + fl * 0.012;
        float bx = (uv.x * aspect / 1.6 + t * speed + fl * 3.7) * cols;
        float id = floor(bx);
        float fx = fract(bx);
        float hb = hash11(id + fl * 91.0);
        int bi = int(fmod(id + 64.0, 8.0));
        float eq = band(u, bi);
        float h = 0.12 + 0.12 * fl + 0.22 * hb + (0.08 + 0.18 * fl) * eq;
        float gap = 0.08;
        bool inside = uv.y < h && fx > gap && fx < 1.0 - gap;
        if (inside) {
            float3 body = mix(float3(0.02, 0.02, 0.04), u.c0.rgb * 0.18, 0.4 + 0.2 * fl);
            float2 w = float2((fx - gap) / (1.0 - 2.0 * gap) * 4.0, uv.y * (60.0 - fl * 10.0));
            float2 wid = floor(w);
            float2 wf = fract(w);
            float lit = step(0.55 - 0.35 * eq, hash21(wid + id * 13.0 + fl));
            float win = step(0.25, wf.x) * step(wf.x, 0.75) * step(0.3, wf.y) * step(wf.y, 0.75);
            float3 wc = (hash21(wid + 2.0) > 0.5) ? u.c1.rgb : u.c2.rgb;
            body += wc * win * lit * (0.5 + 0.8 * eq) * (0.5 + 0.25 * fl);
            body += u.c1.rgb * smoothstep(0.006, 0.0, abs(uv.y - h)) * (0.5 + eq);
            col = body;
        }
    }
    col += u.c1.rgb * 0.15 * smoothstep(0.15, 0.0, uv.y) * (0.5 + u.bass);
    return col;
}

float3 fxStarfield(float2 p, constant U& u) {
    float t = u.time;
    float3 col = float3(0.0);
    float speed = 0.15 + 0.6 * u.bass;
    for (int i = 0; i < 4; i++) {
        float fi = float(i);
        float z = fract(fi * 0.25 + t * speed * 0.25);
        float scale = mix(18.0, 0.6, z);
        float fade = smoothstep(0.0, 0.3, z) * smoothstep(1.0, 0.85, z);
        float2 q = rot2(p, fi * 1.3) * scale + fi * 17.0;
        float2 id = floor(q);
        float2 f = fract(q) - 0.5;
        float h = hash21(id);
        float2 o = float2(hash21(id + 1.7), hash21(id + 4.2)) - 0.5;
        float d = length(f - o * 0.7);
        float s = smoothstep(0.06, 0.0, d) + 0.02 / (d * d * 400.0 + 1.0);
        float3 c = pal3(u, h + t * 0.02);
        col += c * s * fade * step(0.5, h) * (1.0 + 2.0 * u.level);
    }
    col += u.c0.rgb * 0.08 * (1.0 - length(p));
    return col;
}

float3 fxSynthwave(float2 uv, float2 p, constant U& u) {
    float t = u.time;
    float horizon = 0.42;
    float3 col;
    if (uv.y > horizon) {
        float k = (uv.y - horizon) / (1.0 - horizon);
        col = mix(u.c1.rgb * 0.55, u.c0.rgb * 0.12, sqrt(k));
        col += float3(stars(p, 70.0, t)) * smoothstep(0.3, 0.9, k);
        float2 sc = float2(0.0, 0.12);
        float sd = length(p - sc);
        float rad = 0.24 * (1.0 + 0.05 * u.bass);
        if (sd < rad) {
            float sh = (p.y - (sc.y - rad)) / (2.0 * rad);
            float3 sun = mix(u.c1.rgb, float3(1.0, 0.9, 0.4), sh);
            float stripe = step(0.5, fract(p.y * 28.0 - t * 0.6)) + step(0.55, sh);
            col = mix(col, sun, clamp(stripe, 0.0, 1.0));
        }
        col += u.c1.rgb * 0.35 * exp(-sd * 4.0);
        float mh = 0.03 + 0.07 * fbm3(float2(p.x * 3.0, 1.0));
        if (uv.y - horizon < mh) { col = u.c0.rgb * 0.08 + float3(0.01); }
    } else {
        float y = horizon - uv.y;
        float z = 0.25 / max(y, 0.002);
        float x = p.x * z;
        float zz = z + t * (1.0 + 2.5 * u.bass);
        float lw = clamp(0.015 * z, 0.02, 0.45);
        float fx = 0.5 - abs(fract(x * 1.5) - 0.5);
        float fz = 0.5 - abs(fract(zz * 1.5) - 0.5);
        float line = max(smoothstep(lw, 0.0, fx), smoothstep(lw, 0.0, fz));
        float fade = smoothstep(0.0, 0.25, y);
        col = float3(0.02, 0.0, 0.04) + mix(u.c1.rgb, u.c2.rgb, uv.y * 2.0) * line * fade * (0.8 + u.level);
        col += u.c1.rgb * 0.3 * smoothstep(0.06, 0.0, y);
    }
    return col;
}

float3 fxLava(float2 p, constant U& u) {
    float t = u.time * 0.35;
    float f = 0.0;
    float3 acc = float3(0.0);
    for (int i = 0; i < 8; i++) {
        float fi = float(i);
        float2 c = float2(sin(t * (0.7 + 0.13 * fi) + fi * 2.1) * 0.6, sin(t * (0.5 + 0.11 * fi) + fi * 1.3) * 0.38);
        float r = 0.10 + 0.04 * sin(fi * 3.3 + t) + 0.03 * u.bass;
        float v = r * r / max(dot(p - c, p - c), 0.0001);
        f += v;
        acc += pal3(u, fi / 8.0) * v;
    }
    float3 tint = acc / max(f, 0.0001);
    float body = smoothstep(0.9, 1.1, f);
    float rim = smoothstep(0.6, 1.0, f) - body;
    float3 col = float3(0.02, 0.01, 0.03) + u.c0.rgb * 0.08;
    col = mix(col, tint * (0.8 + 0.4 * u.level), body);
    col += tint * rim * 1.4;
    return col;
}

float3 fxSpectrum(float2 p, constant U& u, texture2d<float> cover, texture2d<float> prev) {
    float t = u.time;
    float r = length(p);
    float a = atan2(p.y, p.x);
    float3 col = u.c0.rgb * 0.06 * (1.0 - r);
    float inner = 0.24 + 0.02 * u.bass;
    float n = 72.0;
    float fa = (a + M_PI_F) / (2.0 * M_PI_F) * n;
    float bi = floor(fa);
    float m = abs(bi - n * 0.5) / (n * 0.5);
    int k = int(m * 7.99);
    float v = band(u, k) * (0.7 + 0.3 * hash11(bi + floor(t * 8.0))) + 0.05;
    float len = 0.04 + 0.32 * v;
    float bar = step(0.2, fract(fa)) * step(fract(fa), 0.8);
    if (r > inner && r < inner + len) {
        float k2 = (r - inner) / max(len, 0.001);
        col += mix(u.c1.rgb, u.c2.rgb, k2) * bar * 1.4;
    }
    col += u.c1.rgb * 0.5 * smoothstep(0.012, 0.0, abs(r - inner)) ;
    float disc = inner - 0.015;
    if (r < disc) {
        float2 q = rot2(p, -t * 0.9) / (disc * 2.0) + 0.5;
        float3 cc = coverAt(cover, prev, float2(q.x, 1.0 - q.y), 0.5, u);
        float labelR = disc * 0.62;
        if (r > labelR) {
            float groove = 0.5 + 0.5 * sin(r * 600.0);
            cc = float3(0.03) + float3(0.04) * groove + cc * 0.08;
        }
        if (r < disc * 0.05) { cc = float3(0.0); }
        col = cc;
    }
    return col;
}

float3 fxKaleido(float2 p, constant U& u, texture2d<float> cover, texture2d<float> prev) {
    float t = u.time;
    float r = length(p) * (1.0 - 0.15 * u.bass);
    float a = atan2(p.y, p.x) + t * 0.08;
    float seg = 2.0 * M_PI_F / 8.0;
    a = fmod(a + 100.0 * seg, seg);
    a = abs(a - seg * 0.5);
    float2 q = float2(cos(a), sin(a)) * r;
    q = rot2(q, t * 0.05) * 0.9 + float2(0.5 + 0.12 * sin(t * 0.13), 0.5 + 0.12 * cos(t * 0.11));
    q = abs(fract(q * 0.5) * 2.0 - 1.0);
    float3 col = coverAt(cover, prev, q, 1.0, u);
    col *= 0.6 + 0.6 * u.level;
    col += u.c1.rgb * 0.15 * u.bass;
    col *= 1.0 - 0.4 * length(p);
    return col;
}

float3 fxPlasma(float2 p, constant U& u) {
    float t = u.time * (0.6 + 0.6 * u.level);
    float v = sin(p.x * 6.0 + t);
    v += sin((p.y * 6.0 + t) * 0.5);
    v += sin((p.x * 5.0 + p.y * 5.0 + t) * 0.5);
    float2 c = p + float2(0.5 * sin(t / 5.0), 0.5 * cos(t / 3.0));
    v += sin(sqrt(dot(c, c) * 60.0 + 1.0) + t);
    v = v * 0.25;
    float3 col = pal3(u, v * 0.5 + t * 0.03);
    col *= 0.45 + 0.35 * sin(v * 6.2831) + 0.4 * u.bass;
    return max(col, float3(0.0));
}

float3 fxSmoke(float2 p, constant U& u) {
    float t = u.time * 0.12;
    float2 q = float2(fbm(p * 1.4 + t), fbm(p * 1.4 + float2(5.2, 1.3) - t));
    float2 r = float2(fbm(p * 1.4 + 3.0 * q + float2(1.7, 9.2) + t * 1.5), fbm(p * 1.4 + 3.0 * q + float2(8.3, 2.8) - t));
    float f = fbm(p * 1.4 + 3.0 * r);
    float3 col = mix(u.c0.rgb * 0.15, u.c1.rgb, clamp(f * f * 2.5, 0.0, 1.0));
    col = mix(col, u.c2.rgb, clamp(length(q) * 0.6, 0.0, 1.0));
    col *= f * 1.4 * (0.6 + 0.6 * u.level);
    return col;
}

float3 fxHex(float2 p, constant U& u) {
    float t = u.time;
    float4 h = hexCoords(p * 9.0);
    float2 id = h.zw;
    float d = length(id) * 0.12;
    int bi = int(hash21(id) * 7.99);
    float e = band(u, bi);
    float wave = 0.5 + 0.5 * sin(d * 3.0 - t * 2.5);
    float pulse = pow(wave, 6.0) * (0.4 + u.bass) + e * 0.6;
    float edge = smoothstep(0.06, 0.0, h.y);
    float fill = smoothstep(0.0, 0.05, h.y);
    float3 c = pal3(u, hash21(id) * 0.5 + d * 0.2 + t * 0.03);
    float3 col = c * fill * pulse * 0.8;
    col += u.c1.rgb * edge * (0.25 + 0.6 * pulse);
    col *= 1.0 - 0.4 * length(p);
    return col;
}

float3 fxRings(float2 p, constant U& u) {
    float t = u.time;
    float r = length(p);
    float a = atan2(p.y, p.x);
    float3 col = float3(0.0);
    for (int i = 0; i < 8; i++) {
        float fi = float(i);
        float rr = fract(fi / 8.0 + t * 0.07) * 1.2;
        float e = band(u, i);
        float wob = 0.012 * sin(a * (3.0 + fi) + t * 2.0) * (1.0 + 3.0 * e);
        float d = abs(r - rr - wob);
        float w = 0.004 + 0.01 * e;
        float fade = smoothstep(0.0, 0.15, rr) * smoothstep(1.2, 0.8, rr);
        col += pal3(u, fi / 8.0) * (w / (d + w * 0.6)) * fade * (0.35 + e);
    }
    col += u.c1.rgb * 0.4 * exp(-r * 8.0) * (0.4 + u.bass);
    return col / (1.0 + col * 0.6);
}

float3 fxSilk(float2 p, constant U& u) {
    float3 col = float3(0.014, 0.019, 0.031);
    float t = u.time * 0.20;
    for (int i = 0; i < 6; ++i) {
        float lane = float(i);
        float energy = clamp(band(u, i), 0.0, 1.0);
        float2 q = rot2(p, -0.31 + lane * 0.09);
        float side = 2.0 * float(i % 2) - 1.0;
        float path = side * (0.29 + 0.025 * lane);
        path += sin(q.x * (2.6 + lane * 0.16) + t + lane * 0.80) * (0.055 + 0.036 * energy);
        path += sin(q.x * 6.1 - t * 0.72 + lane * 1.13) * 0.022;
        float dist = abs(q.y - path);
        float width = 0.018 + energy * 0.012;
        float halo = exp(-dist / width) * (0.13 + 0.17 * energy);
        float edge = 1.0 - smoothstep(0.0015, 0.006, dist);
        float weave = 0.56 + 0.44 * cos(q.x * 5.0 - t + lane);
        float clearCenter = mix(0.28, 1.0, smoothstep(0.16, 0.45, length(p)));
        float3 tint = mix(pal3(u, lane / 6.0 + 0.11), float3(0.52, 0.65, 0.92), 0.22);
        col += tint * (halo + edge * (0.16 + 0.24 * energy)) * weave * clearCenter;
    }
    return col / (1.0 + col * 0.55);
}

float3 fxBlend(float2 p, constant U& u, texture2d<float> cover, texture2d<float> prev) {
    float t = u.time * 0.16;
    float3 sum = float3(0.0);
    float total = 0.0;
    float m = smoothstep(0.0, 1.0, u.coverMix);
    for (int i = 0; i < 6; i++) {
        float fi = float(i);
        float2 c = float2(sin(t * (0.8 + 0.17 * fi) + fi * 2.4) * 0.85, cos(t * (0.6 + 0.13 * fi) + fi * 1.7) * 0.55);
        float2 at = float2(0.5) + 0.34 * float2(cos(fi * 1.047), sin(fi * 1.047));
        float3 tint = coverMixed(cover, prev, at, 6.0, m);
        float2 d = p - c;
        float w = 1.0 / (0.05 + dot(d, d) * (2.2 + 0.5 * sin(fi)));
        w *= w;
        sum += tint * w;
        total += w;
    }
    float3 col = sum / total;
    float grey = dot(col, float3(0.299, 0.587, 0.114));
    col = max(float3(0.0), mix(float3(grey), col, 1.35));
    col = col / (1.0 + 0.75 * grey) * (0.60 + 0.12 * u.level + 0.10 * u.bass);
    return col + (hash21(p * 913.0) - 0.5) / 160.0;
}

float3 fxBokeh(float2 p, constant U& u) {
    float t = u.time;
    float3 col = mix(u.c0.rgb, u.c2.rgb, clamp(p.y + 0.5, 0.0, 1.0)) * 0.14;
    for (int L = 0; L < 3; L++) {
        float fl = float(L);
        float scale = 5.5 - fl * 1.5;
        float2 q = p * scale + float2(t * (0.05 + 0.03 * fl) + fl * 9.0, -t * (0.07 + 0.03 * fl));
        float2 id = floor(q);
        float2 f = fract(q) - 0.5;
        float h = hash21(id + fl * 17.0);
        if (h < 0.45) { continue; }
        float2 o = (float2(hash21(id + 2.3), hash21(id + 8.1)) - 0.5) * 0.36;
        float e = band(u, int(h * 97.0) % 8);
        float r = 0.13 + 0.12 * hash21(id + 5.5) + 0.04 * e;
        float d = length(f - o);
        float soft = 0.012 + 0.022 * fl;
        float disc = smoothstep(r + soft, r - soft, d);
        float rim = disc * smoothstep(r - 0.06, r, d);
        float pulse = 0.55 + 0.45 * sin(t * (0.4 + h) + h * 50.0);
        col += pal3(u, h * 3.0 + fl * 0.3) * (disc * 0.24 + rim * 0.26) * pulse * (0.7 + 0.9 * e);
    }
    return col;
}

float3 fxWaves(float2 uv, float2 p, constant U& u) {
    float t = u.time * 0.35;
    float3 col = mix(u.c1.rgb * 0.42, u.c0.rgb * 0.10, smoothstep(0.35, 1.0, uv.y));
    float2 sun = p - float2(0.0, 0.17);
    col += u.c1.rgb * 0.35 * exp(-dot(sun, sun) * 9.0) * (0.8 + 0.5 * u.bass);
    for (int i = 0; i < 7; i++) {
        float fi = float(i);
        float amp = 0.018 + 0.006 * fi + 0.025 * band(u, i);
        float y = 0.58 - fi * 0.085 + amp * sin(p.x * (5.0 - fi * 0.4) + t * (1.0 + fi * 0.22) + fi * 1.9)
                + amp * 0.5 * sin(p.x * 9.0 - t * 1.3 + fi);
        float inside = smoothstep(0.002, -0.002, uv.y - y);
        float3 water = mix(u.c2.rgb, u.c0.rgb, fi / 6.0) * (0.42 - 0.05 * fi);
        water += u.c2.rgb * 0.30 * exp(-abs(uv.y - y) * 70.0);
        col = mix(col, water, inside);
    }
    return col;
}

float3 fxBeams(float2 p, constant U& u) {
    float t = u.time;
    float3 col = u.c0.rgb * 0.05;
    for (int i = 0; i < 6; i++) {
        float fi = float(i);
        float e = band(u, i);
        float2 o = float2((fi - 2.5) * 0.30, -0.56);
        float2 d = p - o;
        float a = atan2(d.x, d.y) - 0.42 * sin(t * (0.28 + 0.05 * fi) + fi * 1.3);
        float width = 0.055 + 0.03 * e;
        float beam = exp(-a * a / (width * width)) * step(0.0, d.y);
        float fade = exp(-length(d) * 1.35);
        col += pal3(u, fi / 6.0) * beam * fade * (0.55 + 1.1 * e);
        col += pal3(u, fi / 6.0) * 0.010 / (dot(d, d) * 7.0 + 0.02);
    }
    float haze = 0.75 + 0.5 * vnoise(p * 3.0 + float2(t * 0.12, -t * 0.05));
    col *= haze;
    return col / (1.0 + col * 0.45);
}

float3 fxLivingCover(float2 uv, float2 p, float aspect, constant U& u, texture2d<float> cover, texture2d<float> prev) {
    float a = u.time * 6.2831853 / 16.0;
    float2 q = float2(uv.x, 1.0 - uv.y) - 0.5;
    float zoom = 0.86 - 0.05 * sin(a) - 0.025 * u.bass;
    float2 fit = aspect > 1.0 ? float2(1.0, 1.0 / aspect) : float2(aspect, 1.0);
    float2 c = 0.5 + rot2(q * fit, 0.012 * sin(a)) * zoom + float2(0.022 * cos(a), 0.016 * sin(2.0 * a));
    float m = coverMask(c, u);
    float depth = dot(coverMixed(cover, prev, c, 4.0, m), float3(0.333)) - 0.4;
    c += depth * 0.030 * float2(sin(a), cos(a));
    c += 0.0035 * float2(sin(c.y * 13.0 + 2.0 * a), cos(c.x * 11.0 - 2.0 * a));
    float3 sharp = coverMixed(cover, prev, c, 0.0, m);
    float3 haze = coverMixed(cover, prev, c, 4.5, m);
    float3 col = mix(sharp, haze, 0.22 + 0.45 * smoothstep(0.25, 0.95, length(p)));
    float2 leak = p - float2(0.75 * cos(a), 0.34 + 0.10 * sin(a));
    col += mix(u.c1.rgb, float3(1.0), 0.25) * exp(-dot(leak, leak) * 3.2) * (0.13 + 0.16 * u.bass);
    col *= 0.62 + 0.10 * u.level;
    col *= 1.0 - 0.42 * dot(p, p);
    return col + (hash21(p * 913.0 + fract(u.time)) - 0.5) * 0.022;
}

fragment float4 bgFS(QOut fin [[stage_in]], constant U& u [[buffer(0)]],
                     texture2d<float> cover [[texture(0)]], texture2d<float> prev [[texture(1)]]) {
    float2 uv = fin.uv;
    float aspect = u.res.x / max(u.res.y, 1.0);
    float2 p = (uv - 0.5) * float2(aspect, 1.0);
    float3 col = float3(0.0);
    int m = u.mode;

    if (m == 0 || m == 5) {
        col = edgeGlow(uv, u) + u.c0.rgb * 0.10 * (1.0 - length(p));
    } else if (m == 6 || m == 7) {
        float2 q = float2(uv.x, 1.0 - uv.y);
        float3 blurC = coverAt(cover, prev, 0.5 + (q - 0.5) * float2(1.0, 1.0 / aspect), 7.0, u);
        col = blurC * 0.22 * (1.0 - 0.6 * length(p)) + edgeGlow(uv, u) * 0.8;
        col += float3(stars(p, 60.0, u.time)) * 0.6;
    } else if (m == 1) {
        col = fxAurora(p, u);
    } else if (m == 2) {
        col = fxTunnel(p, u);
    } else if (m == 3) {
        col = fxLines(p, u);
    } else if (m == 4) {
        col = fxLiquid(uv, p, aspect, u, cover, prev);
    } else if (m == 8) {
        col = fxCity(uv, aspect, u);
    } else if (m == 9) {
        col = fxStarfield(p, u);
    } else if (m == 10) {
        col = fxSynthwave(uv, p, u);
    } else if (m == 11) {
        col = fxLava(p, u);
    } else if (m == 12) {
        col = fxSpectrum(p, u, cover, prev);
    } else if (m == 13) {
        col = fxKaleido(p, u, cover, prev);
    } else if (m == 14) {
        col = fxPlasma(p, u);
    } else if (m == 15) {
        col = fxSmoke(p, u);
    } else if (m == 16) {
        col = fxHex(p, u);
    } else if (m == 18) {
        col = fxSilk(p, u);
    } else if (m == 19) {
        col = fxBlend(p, u, cover, prev);
    } else if (m == 20) {
        col = fxBokeh(p, u);
    } else if (m == 21) {
        col = fxWaves(uv, p, u);
    } else if (m == 22) {
        col = fxBeams(p, u);
    } else if (m == 23) {
        col = fxLivingCover(uv, p, aspect, u, cover, prev);
    } else {
        col = fxRings(p, u);
    }
    col += mix(u.c1.rgb, float3(1.0), 0.5) * u.flash * 0.45;
    return float4(col, 1.0);
}

struct POut {
    float4 pos [[position]];
    float size [[point_size]];
    float4 color;
};

struct PIn {
    float4 pos [[position]];
    float4 color;
};

vertex POut terrainVS(uint vid [[vertex_id]], constant U& u [[buffer(0)]],
                      texture2d<float> cover [[texture(0)]], texture2d<float> prev [[texture(1)]]) {
    int W = max(u.gridW, 2);
    int H = max(W / 2, 2);
    int gx = int(vid) % W;
    int gz = int(vid) / W;
    float fx = float(gx) / float(W - 1) - 0.5;
    float fz = float(gz) / float(H - 1);
    float t = u.time;
    float2 np = float2(fx * 4.0, fz * 3.0 - t * 0.15);

    float h;
    float hn;
    float3 base;
    float farFade;
    float sideFade;
    if (u.mode == 5) {
        float2 tuv = float2(fx + 0.5, 1.0 - fz);
        float3 tc = coverAt(cover, prev, tuv, 1.0, u);
        float lum = dot(tc, float3(0.299, 0.587, 0.114));
        h = lum * (0.5 + 0.9 * u.bass) + 0.06 * fbm(np);
        hn = saturate(0.35 + lum);
        base = min(tc * 1.35 + 0.04, float3(1.0));
        farFade = smoothstep(1.02, 0.95, fz);
        sideFade = smoothstep(0.52, 0.48, abs(fx));
    } else {
        h = fbm(np);
        h = pow(h, 1.6) * (0.8 + 1.6 * u.bass);
        hn = saturate(h * 1.4);
        base = mix(u.c2.rgb, float3(1.0), smoothstep(0.25, 0.75, hn));
        base = mix(base, u.c1.rgb, smoothstep(0.1, 0.9, fx + 0.5) * 0.65);
        farFade = smoothstep(1.0, 0.75, fz);
        sideFade = smoothstep(0.5, 0.42, abs(fx));
    }

    float ripple = sin(length(float2(fx, fz - 0.4)) * 18.0 - t * 3.0) * 0.05 * (u.level + u.flash);
    float y = h * 0.6 + ripple - 0.35;

    float3 w = float3(fx * 2.4 + sin(t * 0.1) * 0.1, y, 1.0 + fz * 3.0);
    float3 v = float3(w.x, w.y - 0.6, w.z);
    float ang = 0.3;
    float ca = cos(ang);
    float sa = sin(ang);
    float3 r = float3(v.x, v.y * ca + v.z * sa, -v.y * sa + v.z * ca);

    float aspect = u.res.x / max(u.res.y, 1.0);
    float f = 1.6;
    float2 sh = shakeOffset(u) * r.z;
    POut o;
    o.pos = float4(r.x * f / aspect + sh.x, r.y * f + sh.y, 0.5 * r.z, r.z);
    o.size = clamp(2.4 / r.z, 0.8, 3.5) * (u.res.y / 1100.0);

    float fade = farFade * smoothstep(0.0, 0.08, fz) * sideFade;
    float a = fade * (0.55 + 0.45 * hn) * (0.7 + 0.5 * u.level + 0.6 * u.flash);
    o.color = float4(base, a);
    return o;
}

vertex POut particlesVS(uint vid [[vertex_id]], constant U& u [[buffer(0)]],
                        texture2d<float> cover [[texture(0)]], texture2d<float> prev [[texture(1)]]) {
    int W = max(u.gridW, 2);
    int gx = int(vid) % W;
    int gy = int(vid) / W;
    float2 cuv = (float2(float(gx), float(gy)) + 0.5) / float(W);
    float t = u.time;
    float3 c = coverAt(cover, prev, cuv, 1.5, u);
    float lum = dot(c, float3(0.299, 0.587, 0.114));
    float hsh = hash21(float2(float(gx), float(gy)));
    float hsh2 = hash21(float2(float(gy), float(gx)) + 3.7);

    float2 p = (cuv - 0.5) * float2(1.0, -1.0) * 1.15;
    float ang = hsh * 6.2831;
    float2 dir = float2(cos(ang), sin(ang));
    float burst = (0.015 + 0.22 * u.bass * u.bass + 0.55 * u.flash) * (0.3 + hsh2);
    p += dir * burst;
    p += 0.012 * float2(sin(t * 0.9 + hsh * 40.0), cos(t * 0.7 + hsh2 * 40.0));
    float z = (lum - 0.5) * 0.4 * (0.3 + u.bass) + (hsh2 - 0.5) * u.flash * 0.6;
    float ry = 0.35 * sin(t * 0.25);
    float rx = 0.15 * sin(t * 0.19);
    float3 q = float3(p, z);
    q = float3(q.x * cos(ry) + q.z * sin(ry), q.y, -q.x * sin(ry) + q.z * cos(ry));
    q = float3(q.x, q.y * cos(rx) - q.z * sin(rx), q.y * sin(rx) + q.z * cos(rx));
    float dist = 2.0 - q.z;
    float aspect = u.res.x / max(u.res.y, 1.0);
    float f = 2.0;
    float2 sh = shakeOffset(u);
    POut o;
    o.pos = float4(q.x * f / dist / aspect + sh.x, q.y * f / dist + sh.y, 0.5, 1.0);
    o.size = (1.6 + 2.2 * lum + 2.0 * u.flash) * (u.res.y / 1100.0) * (2.0 / dist);
    float3 col = min(c * 1.3 + 0.03, float3(1.0));
    o.color = float4(col, 0.75 + 0.25 * u.level);
    return o;
}

fragment float4 pointFS(PIn pin [[stage_in]], float2 pc [[point_coord]]) {
    float d = length(pc - 0.5);
    if (d > 0.5) { discard_fragment(); }
    float a = pin.color.a * smoothstep(0.5, 0.15, d);
    return float4(pin.color.rgb * a, a);
}

struct CubeOut {
    float4 pos [[position]];
    float2 uv;
    float vis;
    float light;
};

float3 rotY3(float3 p, float a) {
    return float3(p.x * cos(a) + p.z * sin(a), p.y, -p.x * sin(a) + p.z * cos(a));
}

float3 rotX3(float3 p, float a) {
    return float3(p.x, p.y * cos(a) - p.z * sin(a), p.y * sin(a) + p.z * cos(a));
}

vertex CubeOut cubeVS(uint vid [[vertex_id]], constant U& u [[buffer(0)]]) {
    const float3 N[6] = { float3(0, 0, 1), float3(0, 0, -1), float3(1, 0, 0), float3(-1, 0, 0), float3(0, 1, 0), float3(0, -1, 0) };
    const float3 TU[6] = { float3(1, 0, 0), float3(-1, 0, 0), float3(0, 0, -1), float3(0, 0, 1), float3(1, 0, 0), float3(1, 0, 0) };
    const float3 TV[6] = { float3(0, 1, 0), float3(0, 1, 0), float3(0, 1, 0), float3(0, 1, 0), float3(0, 0, -1), float3(0, 0, 1) };
    const float2 C[6] = { float2(0, 0), float2(1, 0), float2(0, 1), float2(0, 1), float2(1, 0), float2(1, 1) };
    int face = int(vid) / 6;
    int k = int(vid) % 6;
    float2 c = C[k];
    float3 n = N[face];
    float3 pos = n + (c.x * 2.0 - 1.0) * TU[face] + (c.y * 2.0 - 1.0) * TV[face];
    float t = u.time;
    float ay = t * 0.4 + u.bass * 0.3;
    float ax = 0.45 + 0.25 * sin(t * 0.3);
    float s = 0.42 * (1.0 + 0.08 * u.bass + 0.15 * u.flash);
    float3 p = rotX3(rotY3(pos * s, ay), ax);
    float3 nn = rotX3(rotY3(n, ay), ax);
    float3 cam = float3(0.0, 0.0, 3.0);
    float aspect = u.res.x / max(u.res.y, 1.0);
    float w = cam.z - p.z;
    float f = 2.6;
    float2 sh = shakeOffset(u) * w;
    CubeOut o;
    o.pos = float4(p.x * f / aspect + sh.x, p.y * f + sh.y, 0.5 * w, w);
    o.uv = float2(c.x, 1.0 - c.y);
    o.vis = dot(nn, cam - p);
    o.light = 0.55 + 0.45 * saturate(dot(nn, normalize(float3(0.4, 0.6, 1.0))));
    return o;
}

fragment float4 cubeFS(CubeOut fin [[stage_in]], constant U& u [[buffer(0)]],
                       texture2d<float> cover [[texture(0)]], texture2d<float> prev [[texture(1)]]) {
    if (fin.vis <= 0.0) { discard_fragment(); }
    float3 col = coverAt(cover, prev, fin.uv, 0.0, u) * fin.light;
    float e = max(abs(fin.uv.x - 0.5), abs(fin.uv.y - 0.5)) * 2.0;
    col += mix(u.c1.rgb, float3(1.0), 0.3) * smoothstep(0.9, 1.0, e) * (0.6 + 1.2 * u.bass + u.flash);
    return float4(col, 1.0);
}

float rainLayer(float2 uv, float aspect, float scale, float speed, float t) {
    float2 q = float2(uv.x * aspect * 70.0 * scale + uv.y * 6.0, uv.y * 3.0 * scale + t * speed);
    float cell = floor(q.x);
    float y = fract(q.y + hash11(cell) * 7.0);
    float on = step(0.55, hash11(cell + floor(q.y + hash11(cell) * 7.0) * 17.0));
    float dx = abs(fract(q.x) - 0.5);
    float streak = smoothstep(0.08, 0.0, dx) * smoothstep(0.0, 0.02, y) * smoothstep(0.22, 0.0, y);
    return streak * on;
}

float snowLayer(float2 uv, float aspect, float scale, float t) {
    float2 q = float2(uv.x * aspect, uv.y) * scale;
    q += float2(sin(t * 0.4 + uv.y * 3.0) * 0.4, t * 0.25 * (0.6 + 4.0 / scale));
    float2 id = floor(q);
    float2 f = fract(q) - 0.5;
    float h = hash21(id);
    float2 o = float2(hash21(id + 2.3), hash21(id + 5.1)) - 0.5;
    float d = length(f - o * 0.6);
    float r = 0.04 + 0.05 * h;
    return smoothstep(r, r * 0.3, d) * step(0.35, h);
}

fragment float4 weatherFS(QOut fin [[stage_in]], constant U& u [[buffer(0)]]) {
    float2 uv = fin.uv;
    float aspect = u.res.x / max(u.res.y, 1.0);
    float t = u.time;
    float3 c = float3(0.0);
    float a = 0.0;
    int w = u.weather;
    if (w == 1) {
        if (u.isDay == 1) {
            float2 sp = float2((uv.x - 0.85) * aspect, uv.y - 0.9);
            float d = length(sp);
            float g = exp(-d * 4.0) * 0.35;
            float rays = pow(max(0.0, sin(atan2(sp.y, sp.x) * 12.0 + t * 0.2)), 8.0) * exp(-d * 2.5) * 0.12;
            a = g + rays;
            c = float3(1.0, 0.92, 0.7);
        }
    } else if (w == 2 || w == 6) {
        float2 q = float2(uv.x * aspect * 1.5 + t * 0.02, uv.y * 2.0);
        float n = fbm(q + fbm(q * 0.7 - t * 0.01));
        if (w == 2) {
            a = smoothstep(0.45, 0.8, n) * smoothstep(0.35, 0.8, uv.y) * 0.55;
            c = float3(0.75, 0.78, 0.85);
        } else {
            a = (0.25 + 0.5 * n) * (0.35 + 0.65 * smoothstep(0.7, 0.0, uv.y)) * 0.75;
            c = float3(0.7, 0.72, 0.78);
        }
    } else if (w == 3 || w == 5) {
        float r = rainLayer(uv, aspect, 1.0, 2.6, t) * 0.5 + rainLayer(uv, aspect, 0.6, 1.8, t + 3.0) * 0.35;
        a = r;
        c = float3(0.75, 0.82, 0.95);
        if (w == 5) {
            float tk = floor(t * 7.0);
            float bolt = step(0.97, hash11(tk)) * (0.5 + 0.5 * hash11(tk + 1.0));
            c = mix(c, float3(1.0), bolt);
            a = max(a, bolt * 0.35);
        }
    } else if (w == 4) {
        a = snowLayer(uv, aspect, 9.0, t) * 0.8 + snowLayer(uv, aspect, 16.0, t + 7.0) * 0.55 + snowLayer(uv, aspect, 28.0, t + 3.0) * 0.35;
        a = min(a, 1.0);
        c = float3(1.0);
    }
    return float4(c * a, a);
}
"""#
