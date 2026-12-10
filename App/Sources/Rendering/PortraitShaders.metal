#include <metal_stdlib>
using namespace metal;

// MARK: - Shared Uniforms (Metal 2.4 / Apple GPU Family 5 — A12 Bionic compatible)

struct RoomUniforms {
    float2 resolution;
    float2 fireAnchorUV;
    float2 candleLAnchorUV;
    float2 candleRAnchorUV;
    float2 owlAnchorUV;
    float2 windowCenterUV;
    float2 heroDogCenterUV;
    float2 heroDogSizeUV;
    float4 passPeaks;     // (sun, sky, fire, candle) physical Cycles EXR peaks from pass_manifest.json
    float4 fireboxRect;   // (centerX, centerY, halfW, halfH) for oil-painting hearth flames
    float4 fireGlowParams;// (centerX, centerY, radius, hasFire 0/1) for ±5% warm firelight flicker
    float4 windowRect;    // (centerX, centerY, halfW, halfH) for oil-painting exterior weather & sunbeam
    float2 sunbeamDir;    // Normalized diagonal sunbeam direction from window
    float dogPoseBlend;   // 0.0 awake -> 1.0 asleep calm painterly crossfade
    float timeSeconds;
    float fireFlicker;
    float windowSun;
    float exteriorSky;
    float hearthFire;
    float candlelight;
    float moonlight;
    float weatherIntensity;
    int weatherKind;      // 0 clear, 1 clouds, 2 rain/drizzle, 3 snow, 4 mist
    float spectralIntensity;
    float grainStrength;
    float blackFloor;     // Clamped warm Ink Umber shadow floor (docs/art-bible.md §2.8)
    int roomStyle;        // 0 Stone Hearth, 1 Botanical Conservatory, 2 Sunlit Cottage, 3 Winter Hall
    float owlVisibility;  // 0.0...1.0 occasional snowy owl perched on exterior sill
    float dogBreathPhase; // Kept for layout stability (zero UV-squish applied!)
    float dogAttention;   // 0.0...1.0 subtle highlight lift on tap/presence
    float dogBlinkAmount; // 0.0 open ... 1.0 closed (120 ms pixel-locked painted blink!)
    int hasHeroDogSprite; // 1 when companion overlay/patch is loaded
    float pad0;
    float pad1;
    float pad2;           // Explicit 224-byte (14 x 16) alignment
};

struct RoamUniforms {
    float2 footUV;            // Bottom-center paw contact in Metal UV (0..1, bottom-left origin)
    float2 spriteSizeUV;      // (widthUV, heightUV) of square 1024x1024 dog sprite
    float2 lightmapUV;        // Dog's (u, v) inside 64x64 floor lightmap
    float daybedPatchWeight;  // 1.0 settled on daybed -> 0.0 roaming the hall
    float spriteWeight;       // 0.0 settled on daybed -> 1.0 roaming the hall
    float dogDepthM;          // Axial camera depth in meters
    float depthMinM;          // 0.1 m
    float depthMaxM;          // 30.0 m
    float elevationM;         // Height above floor in meters (softens shadow & reflection on daybed hop)
    float poseCrossfade;      // 0.0 -> 1.0 smooth blend between sprite0 and sprite1
    float flipX;              // 1.0 when mirrored horizontally, 0.0 normal
    int isActive;             // 1 when 3D scene depth + floor mask + roaming sprites are active
    float skipDepthOcc;       // 1.0 during daybed hop-off/hop-on so daybed bolster never clips leaping dog
};

struct StrokeCardInstance {
    float2 center;        // Normalized 0...1 canvas position
    float2 size;          // Normalized card half-extents
    float angle;
    float depth;          // 0.0 foreground ... 1.0 background
    float fireResponse;   // Warm rim-light weight toward diagonal corner hearth
    float windowResponse; // Cool rim-light weight toward two-light lancet window
    float4 baseColor;     // Linear Display-P3 RGB + opacity
};

struct FullscreenVertexOut {
    float4 position [[position]];
    float2 uv;
};

struct CardVertexOut {
    float4 position [[position]];
    float2 localUV;
    float4 baseColor;
    float fireResponse;
    float windowResponse;
};

// MARK: - Deterministic Helpers & Color Encoding

inline float hash21(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

inline float valueNoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    float a = hash21(i);
    float b = hash21(i + float2(1.0, 0.0));
    float c = hash21(i + float2(0.0, 1.0));
    float d = hash21(i + float2(1.0, 1.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

inline float fbm(float2 p) {
    float v = 0.0;
    float amp = 0.5;
    for (int i = 0; i < 4; ++i) {
        v += amp * valueNoise(p);
        p *= 2.03;
        amp *= 0.5;
    }
    return v;
}

/// Exact sRGB/Display-P3 transfer curve encode (fixes dark crushed output on bgra8Unorm).
inline float3 linearToSRGB(float3 c) {
    float3 lo = c * 12.92;
    float3 hi = 1.055 * pow(max(c, float3(0.0)), float3(1.0 / 2.4)) - 0.055;
    return select(hi, lo, c <= float3(0.0031308));
}

inline float windowArchMask(float2 uv) {
    float2 p = float2((uv.x - 0.700) / 0.099, (uv.y - 0.528) / 0.386);
    if (p.y < 0.0 || abs(p.x) > 1.0) return 0.0;
    if (p.y < 0.72) return 1.0;
    float archY = (p.y - 0.72) / 0.28;
    float halfWidth = sqrt(max(0.0, 1.0 - archY * archY));
    return (abs(p.x) <= halfWidth) ? 1.0 : 0.0;
}

/// Safe inverted smoothstep (`lo < hi` guaranteed so Metal MSL `smoothstep` is never undefined).
inline float invSmoothstep(float lo, float hi, float x) {
    return 1.0 - smoothstep(lo, hi, x);
}

inline float leadedMullionMask(float2 uv) {
    float centerMullion = invSmoothstep(0.004, 0.009, abs(uv.x - 0.700));
    float transom = invSmoothstep(0.004, 0.009, abs(uv.y - 0.689));
    float lead = 0.0;
    if (uv.y > 0.689) {
        float2 w = (uv - float2(0.601, 0.689)) * float2(34.0, 26.0);
        float d1 = abs(fract((w.x + w.y) * 0.5) - 0.5);
        float d2 = abs(fract((w.x - w.y) * 0.5) - 0.5);
        lead = invSmoothstep(0.032, 0.06, min(d1, d2)) * 0.85;
    }
    return clamp(max(lead, max(centerMullion, transom)), 0.0, 1.0);
}

// MARK: - Fullscreen Triangle Vertex

vertex FullscreenVertexOut fullscreenVertex(uint vid [[vertex_id]]) {
    float2 positions[3] = {
        float2(-1.0, -1.0),
        float2( 3.0, -1.0),
        float2(-1.0,  3.0)
    };
    FullscreenVertexOut out;
    out.position = float4(positions[vid], 0.0, 1.0);
    out.uv = positions[vid] * 0.5 + 0.5;
    return out;
}

// MARK: - Pass 1A: Procedural Emergency Fallback Slow-Light Cache (rg11b10Float)

fragment float4 roomSlowLightFragment(
    FullscreenVertexOut in [[stage_in]],
    constant RoomUniforms& u [[buffer(0)]]
) {
    float2 uv = in.uv;
    bool isCottage = (u.roomStyle == 1);
    float stoneTex = fbm(uv * float2(18.0, 14.0));
    float brushTex = fbm(uv * float2(64.0, 48.0));

    float3 wallLo = isCottage ? float3(0.36, 0.31, 0.24) : float3(0.14, 0.115, 0.095);
    float3 wallHi = isCottage ? float3(0.56, 0.49, 0.39) : float3(0.24, 0.20, 0.16);
    float3 wallAlbedo = mix(wallLo, wallHi, stoneTex);

    float floorMask = invSmoothstep(0.355, 0.375, uv.y);
    float plankGrain = fbm(float2(uv.x * 9.0, uv.y * 52.0));
    float3 floorAlbedo = mix(float3(0.14, 0.085, 0.048), float3(0.26, 0.16, 0.088), plankGrain);

    float2 rugP = (uv - float2(0.38, 0.19)) / float2(0.28, 0.11);
    float rugMask = (abs(rugP.x) < 1.0 && abs(rugP.y) < 1.0) ? floorMask : 0.0;
    float3 rugAlbedo = mix(float3(0.28, 0.052, 0.048), float3(0.50, 0.38, 0.24), smoothstep(0.66, 0.85, valueNoise(uv * float2(42.0, 32.0))));

    float2 sheepP = (uv - float2(0.23, 0.24)) / float2(0.14, 0.075);
    float sheepMask = invSmoothstep(0.82, 1.02, length(sheepP) + (fbm(uv * 28.0) - 0.5) * 0.22) * floorMask;
    float3 sheepAlbedo = mix(float3(0.66, 0.60, 0.50), float3(0.80, 0.75, 0.65), brushTex);

    float3 albedo = mix(wallAlbedo, floorAlbedo, floorMask);
    albedo = mix(albedo, rugAlbedo, rugMask);
    albedo = mix(albedo, sheepAlbedo, sheepMask);

    float dayLift = isCottage ? 0.58 : 0.38;
    float3 skyColor = mix(float3(0.08, 0.13, 0.25), float3(0.55, 0.66, 0.80), u.exteriorSky);
    float3 sunColor = float3(1.22, 0.94, 0.64) * u.windowSun;
    float3 moonColor = float3(0.20, 0.29, 0.48) * u.moonlight;
    float windowFalloff = exp(-length((uv - float2(0.70, 0.64)) * float2(1.3, 1.05)) * 1.5);

    float3 slowLit = albedo * (float3(dayLift) * (0.35 + 0.65 * u.exteriorSky) + skyColor * (0.35 + 0.55 * windowFalloff) + moonColor * (0.40 + 0.72 * windowFalloff));
    slowLit += albedo * sunColor * 0.45 * windowFalloff;

    if (windowArchMask(uv) > 0.5) {
        float3 ext = mix(float3(0.05, 0.08, 0.16), float3(0.50, 0.62, 0.78), clamp(u.exteriorSky + 0.25 * u.moonlight, 0.0, 1.0));
        slowLit = mix(ext, float3(0.028, 0.025, 0.028), leadedMullionMask(uv));
    }
    return float4(max(slowLit, float3(0.0)), 1.0);
}

// MARK: - Pass 1B: Baked 2048x1536 Painterly Light-Pass Room Compositor (rg11b10Float)

fragment float4 roomBakedLightFragment(
    FullscreenVertexOut in [[stage_in]],
    texture2d<float> sunPass [[texture(0)]],
    texture2d<float> skyPass [[texture(1)]],
    texture2d<float> candlePass [[texture(2)]],
    texture2d<float> windowMaskTex [[texture(3)]],
    constant RoomUniforms& u [[buffer(0)]]
) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 uv = in.uv;
    float2 texUV = float2(uv.x, 1.0 - uv.y);

    float3 sunTex = sunPass.sample(s, texUV).rgb;
    float3 skyTex = skyPass.sample(s, texUV).rgb;
    float3 candleTex = candlePass.sample(s, texUV).rgb;
    float glassMask = windowMaskTex.sample(s, texUV).r;

    // Reconstruct true scene-linear Cycles energy using pass_manifest.json peaks!
    float3 sunLin = sunTex * u.passPeaks.x;
    float3 skyLin = skyTex * u.passPeaks.y;
    float3 candleLin = candleTex * u.passPeaks.w;

    // Linear P3 light colors from docs/art-bible.md §2.3
    float3 sunColor = mix(float3(1.594, 0.879, 0.338), float3(1.102, 0.979, 0.891), clamp(u.windowSun, 0.0, 1.0));
    float3 skyColor = mix(float3(0.696, 0.956, 2.260), float3(0.858, 0.988, 1.512), clamp(u.exteriorSky, 0.0, 1.0));
    float3 moonColor = float3(0.769, 1.015, 1.538);
    float3 candleColor = float3(2.05, 0.74, 0.14);

    float3 slowLit = sunLin * sunColor * (u.windowSun * 1.15)
                   + skyLin * skyColor * (max(0.18, u.exteriorSky) * 0.95)
                   + skyLin * moonColor * (u.moonlight * 0.48)
                   + candleLin * candleColor * (u.candlelight * 0.92);

    // Painted exterior valley + twilight sky behind exact baked glass mask
    if (glassMask > 0.35) {
        float hillH = 0.66 + 0.035 * sin(uv.x * 20.0) + 0.015 * sin(uv.x * 43.0 + 1.2);
        float yewH = 0.625 + 0.01 * sin(uv.x * 65.0);
        float3 twilightSky = mix(
            float3(0.055, 0.085, 0.175),
            mix(float3(0.48, 0.60, 0.76), float3(0.95, 0.58, 0.34), clamp(u.windowSun * 1.2 * (1.0 - uv.y), 0.0, 1.0)),
            clamp(u.exteriorSky + 0.25 * u.moonlight, 0.0, 1.0)
        );
        float3 farHill = mix(float3(0.045, 0.065, 0.10), float3(0.15, 0.20, 0.22), u.exteriorSky);
        float3 yewCol = mix(float3(0.025, 0.042, 0.032), float3(0.06, 0.095, 0.06), u.exteriorSky);
        float3 ext = (uv.y < yewH) ? yewCol : ((uv.y < hillH) ? farHill : twilightSky);
        slowLit = mix(slowLit, ext, clamp(glassMask, 0.0, 1.0));
    }

    return float4(max(slowLit, float3(0.0)), 1.0);
}

// MARK: - Pass 2: Live Gouache Dog Layer (4x MSAA Alpha-to-Coverage, Premultiplied Output)

vertex CardVertexOut dogGouacheCardVertex(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    const device StrokeCardInstance* cards [[buffer(0)]]
) {
    float2 quad[6] = {
        float2(-1.0, -1.0), float2( 1.0, -1.0), float2(-1.0,  1.0),
        float2(-1.0,  1.0), float2( 1.0, -1.0), float2( 1.0,  1.0)
    };
    StrokeCardInstance c = cards[iid];
    float2 q = quad[vid];
    float ca = cos(c.angle);
    float sa = sin(c.angle);
    float2 rot = float2(q.x * ca - q.y * sa, q.x * sa + q.y * ca);
    float2 pos01 = c.center + rot * c.size;

    CardVertexOut out;
    out.position = float4(pos01 * 2.0 - 1.0, clamp(c.depth, 0.01, 0.99), 1.0);
    out.localUV = q * 0.5 + 0.5;
    out.baseColor = c.baseColor;
    out.fireResponse = c.fireResponse;
    out.windowResponse = c.windowResponse;
    return out;
}

fragment float4 dogGouacheCardFragment(
    CardVertexOut in [[stage_in]],
    constant RoomUniforms& u [[buffer(0)]]
) {
    float2 p = in.localUV * 2.0 - 1.0;
    float edgeNoise = (valueNoise(in.localUV * 9.0) - 0.5) * 0.22;
    float ellipse = length(float2(p.x * 0.85, p.y * 1.15)) + edgeNoise;
    // Sharpened alpha for clean 4x MSAA alpha-to-coverage with zero dark fringe
    float alpha = invSmoothstep(0.72, 0.95, ellipse) * in.baseColor.a;
    if (alpha < 0.12) discard_fragment();

    // 3-tone painted banded light (Fable §3) from warm hearth key & cool lancet rim
    float3 fireLight = float3(1.35, 0.62, 0.18) * (u.hearthFire * (0.86 + 0.14 * u.fireFlicker));
    float3 coolLight = float3(0.40, 0.58, 0.86) * (u.exteriorSky * 0.72 + u.moonlight * 0.85);
    float3 ambient = float3(0.32, 0.29, 0.27) * (0.45 + 0.55 * u.exteriorSky);

    float band = floor(clamp((in.fireResponse * 0.6 + in.windowResponse * 0.4) * 3.0, 0.0, 2.99)) / 2.0;
    float3 lit = in.baseColor.rgb * (ambient + (fireLight * in.fireResponse + coolLight * in.windowResponse) * (0.65 + 0.45 * band));

    // Return premultiplied RGB so composite never fringes dark
    return float4(lit * alpha, alpha);
}

// MARK: - Pass 3: Single Fullscreen Composite (Baked Fire + Posterized Flames + Embers + Owl + Tonemap + Paper + sRGB + Dither)

fragment float4 roomFinalCompositeFragment(
    FullscreenVertexOut in [[stage_in]],
    texture2d<float> slowRoomCache [[texture(0)]],
    texture2d<float> dogLayer [[texture(1)]],
    texture2d<float> bakedFirePass [[texture(2)]],
    texture2d<float> bakedWindowMask [[texture(3)]],
    texture2d<float> paperTexture [[texture(4)]],
    texture2d<float> heroDogTex [[texture(5)]],
    texture2d<float> heroDogBlinkTex [[texture(6)]],
    constant RoomUniforms& u [[buffer(0)]]
) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    constexpr sampler tileS(filter::linear, address::repeat);
    float2 uv = in.uv;
    float2 texUV = float2(uv.x, 1.0 - uv.y);

    float3 col = slowRoomCache.sample(s, texUV).rgb;
    float flicker = 0.86 + 0.14 * u.fireFlicker;

    // 1. Live hearth fire pass (reconstructed with exact Cycles fire peak!)
    bool hasBakedFire = (bakedFirePass.get_width() > 4);
    if (hasBakedFire) {
        float3 bakedFire = bakedFirePass.sample(s, texUV).rgb * u.passPeaks.z;
        float3 fireColor = float3(2.243, 0.693, 0.088);
        col += bakedFire * fireColor * (u.hearthFire * flicker * 1.05);
    } else {
        float2 fireCenter = u.fireAnchorUV;
        float warmWash = exp(-length((uv - fireCenter) * float2(1.15, 1.40)) * 2.2) * u.hearthFire * flicker;
        col += float3(0.46, 0.185, 0.048) * warmWash * (1.0 - windowArchMask(uv));
    }

    // 1B. Always render 4-tone posterized storybook flame licks + rising embers at exact projected firebox UV
    if (u.hearthFire > 0.04) {
        float2 fireOrigin = u.fireAnchorUV;
        float2 fUV = (uv - fireOrigin) / float2(0.068, 0.145);
        if (abs(fUV.x) < 1.25 && fUV.y > -0.15 && fUV.y < 1.35) {
            float sway = sin(u.timeSeconds * 3.4 + fUV.y * 4.0) * 0.18 * max(0.0, fUV.y);
            float n = valueNoise(float2((fUV.x + sway) * 3.2, fUV.y * 3.8 - u.timeSeconds * 4.5));
            float teardrop = 1.0 - length(float2((fUV.x + sway) * (1.1 + fUV.y * 0.85), (fUV.y - 0.35) * 1.05));
            float flameVal = clamp(teardrop + (n - 0.45) * 0.45, 0.0, 1.0);
            float qFlame = floor(flameVal * 4.0) / 3.0;
            if (qFlame > 0.05) {
                float3 flameCol = mix(float3(1.4, 0.24, 0.03), float3(2.4, 1.65, 0.55), qFlame);
                col += flameCol * qFlame * u.hearthFire * flicker;
            }
        }
        // Subtle glowing embers drifting upward from hearth
        for (int e = 0; e < 6; ++e) {
            float ef = float(e);
            float phase = fract(u.timeSeconds * (0.18 + ef * 0.03) + ef * 0.37);
            float ex = fireOrigin.x - 0.035 + 0.07 * fract(sin(ef * 78.233) * 43758.545) + sin(phase * 6.28 + ef) * 0.014;
            float ey = fireOrigin.y + phase * 0.20;
            float d = length((uv - float2(ex, ey)) * float2(1.0, 0.75));
            float ember = invSmoothstep(0.0012, 0.0038, d) * (1.0 - phase) * u.hearthFire;
            col += float3(2.2, 0.85, 0.18) * ember;
        }
    }

    // 2. Soft candle halos locked to exact projected mantel candlestick UVs
    if (u.candlelight > 0.05) {
        float cFlick = 0.93 + 0.07 * sin(u.timeSeconds * 5.2);
        float halo = (exp(-length((uv - u.candleLAnchorUV) * 18.0)) + exp(-length((uv - u.candleRAnchorUV) * 18.0))) * u.candlelight * cFlick;
        col += float3(1.15, 0.68, 0.22) * halo * 0.52;
    }

    // 2B. Real-time volumetric sunbeam shafts + floating golden dust motes from gothic window
    if (u.windowSun > 0.10) {
        float2 toWin = uv - u.windowCenterUV;
        // Diagonal sunbeam axis radiating down-left across the armchair and flagstones
        float along = dot(toWin, float2(-0.62, -0.78));
        float across = dot(toWin, float2(0.78, -0.62));
        if (along > -0.08 && along < 0.75) {
            float beamWidth = 0.16 + max(0.0, along) * 0.22;
            float shafts = 0.55 + 0.45 * sin(across * 46.0 + 0.6);
            float beamMask = invSmoothstep(0.02, beamWidth, abs(across)) * smoothstep(-0.06, 0.08, along) * invSmoothstep(0.15, 0.75, along);
            float3 beamCol = mix(float3(1.35, 0.84, 0.40), float3(1.08, 0.98, 0.84), clamp(u.windowSun, 0.0, 1.0));
            // Fable: 6-8% soft-edged additive beam; floor sun pool carries the main light
            col += beamCol * beamMask * shafts * u.windowSun * 0.07;

            // Gentle drifting golden dust motes strictly inside the sunbeam
            for (int m = 0; m < 16; ++m) {
                float mf = float(m);
                float mx = u.windowCenterUV.x - 0.06 - 0.34 * fract(sin(mf * 91.7) * 43758.5) + sin(u.timeSeconds * 0.22 + mf * 2.1) * 0.018;
                float my = u.windowCenterUV.y - 0.04 - 0.42 * fract(cos(mf * 47.3) * 28461.2) + cos(u.timeSeconds * 0.18 + mf * 1.7) * 0.016;
                float md = length((uv - float2(mx, my)) * float2(1.0, u.resolution.y / max(1.0, u.resolution.x)));
                float mote = invSmoothstep(0.0007, 0.0028, md) * (0.35 + 0.65 * sin(u.timeSeconds * 0.85 + mf * 3.1));
                col += beamCol * mote * beamMask * u.windowSun * 0.42;
            }
        }
    }

    // 3. Exterior snowy owl & precipitation clipped cleanly to window mask
    float wMask = (bakedWindowMask.get_width() > 4) ? bakedWindowMask.sample(s, texUV).r : windowArchMask(uv);
    if (wMask > 0.35 && u.owlVisibility > 0.01) {
        float2 owlP = u.owlAnchorUV;
        float2 owlBody = (uv - owlP) / float2(0.022, 0.044);
        float headTurn = sin(u.timeSeconds * 0.45) * 0.0035;
        float2 owlHead = (uv - float2(owlP.x + headTurn, owlP.y + 0.050)) / float2(0.016, 0.018);
        float owlMask = max(invSmoothstep(0.78, 1.05, length(owlBody)), invSmoothstep(0.76, 1.05, length(owlHead)));
        if (owlMask > 0.05) {
            float3 owlWhite = float3(0.84, 0.82, 0.76) * (0.38 + 0.62 * max(u.exteriorSky, u.moonlight));
            float blink = step(0.04, fract(u.timeSeconds * 0.14));
            float eL = invSmoothstep(0.0016, 0.0035, length(uv - float2(owlP.x - 0.005 + headTurn, owlP.y + 0.053)));
            float eR = invSmoothstep(0.0016, 0.0035, length(uv - float2(owlP.x + 0.005 + headTurn, owlP.y + 0.053)));
            float3 owlCol = mix(owlWhite, float3(0.92, 0.54, 0.06), max(eL, eR) * blink);
            col = mix(col, owlCol, owlMask * u.owlVisibility * wMask);
        }
    }

    if (wMask > 0.35 && u.weatherIntensity > 0.05 && (u.weatherKind == 2 || u.weatherKind == 3)) {
        float fallSpeed = (u.weatherKind == 3) ? 0.14 : 0.82;
        float2 pGrid = uv * float2(46.0, 34.0) + float2(sin(u.timeSeconds * 0.6) * 0.5, u.timeSeconds * fallSpeed * 12.0);
        float speck = smoothstep(0.92 - 0.08 * u.weatherIntensity, 0.99, valueNoise(pGrid));
        float3 precipCol = (u.weatherKind == 3) ? float3(0.90, 0.94, 1.0) : float3(0.56, 0.68, 0.82);
        col += precipCol * speck * wMask * 0.65;
    }

    // 4A. Painted-Realism Hero Spotted Dog Layer (Fable anti-sticker spec: wrap-diffuse ±25%, edge bleed, occlusion lip, irregular breathing!)
    if (u.hasHeroDogSprite == 1 && heroDogTex.get_width() > 4) {
        float2 localD = (uv - u.heroDogCenterUV) / max(u.heroDogSizeUV, float2(0.001)) + 0.5;
        // Layer 1 & 2: Soft cushion compression contact shadow + ambient occlusion beneath the dog
        float2 shP = (localD - float2(0.50, 0.18)) / float2(0.40, 0.14);
        float contactShadow = exp(-dot(shP, shP) * 1.65);
        float3 roomUnderDog = col;
        col *= (1.0 - 0.58 * contactShadow);

        if (localD.x > 0.0 && localD.x < 1.0 && localD.y > 0.0 && localD.y < 1.0) {
            // Pure museum-grade stillness (ZERO video-game rubber UV-squish!) — only real painted blink + gentle lighting!
            float2 animUV = float2(localD.x, clamp(1.0 - localD.y, 0.0, 1.0));
            float4 dogRGBA = heroDogTex.sample(s, animUV);
            if (u.dogBlinkAmount > 0.01 && heroDogBlinkTex.get_width() > 4) {
                float4 blinkRGBA = heroDogBlinkTex.sample(s, animUV);
                dogRGBA = mix(dogRGBA, blinkRGBA, clamp(u.dogBlinkAmount, 0.0, 1.0));
            }
            if (dogRGBA.a > 0.01) {
                // Hero sprites are uploaded as straight sRGB so hardware decode yields exact linear fur RGB
                float3 dogAlbedo = clamp(dogRGBA.rgb, float3(0.018), float3(0.78));

                // Fable: Wrap-diffuse room lighting capped at ±25% so painted brushwork always survives!
                float fireSide = invSmoothstep(0.12, 0.88, localD.x);
                float winSide = smoothstep(0.12, 0.88, localD.x);
                float seatAO = smoothstep(0.06, 0.28, localD.y);
                float3 roomBase = float3(0.78, 0.76, 0.74) * (0.48 + 0.52 * max(u.exteriorSky, u.hearthFire * 0.85));
                float3 warmWrap = float3(0.32, 0.13, 0.03) * (u.hearthFire * flicker) * (0.35 + 0.65 * fireSide);
                float3 coolWrap = float3(0.12, 0.16, 0.25) * (u.exteriorSky * 0.65 + u.moonlight * 0.85) * (0.30 + 0.70 * winSide);
                float3 sunWrap = float3(0.24, 0.19, 0.12) * (u.windowSun * 0.55) * winSide;
                float3 lightMult = clamp(roomBase + warmWrap + coolWrap + sunWrap, float3(0.22), float3(1.18));
                float3 relitDog = dogAlbedo * lightMult * mix(0.66, 1.0, seatAO);
                // Warm velvet cushion bounce on lower fur
                relitDog += roomUnderDog * 0.18 * (1.0 - seatAO);

                // Anti-sticker edge integration: bleed 18% of room color into the outer 3-4 px antialiased fur rim!
                float2 pxStep = float2(3.0 / max(1.0, float(heroDogTex.get_width())), 3.0 / max(1.0, float(heroDogTex.get_height())));
                float aMin = min(
                    min(heroDogTex.sample(s, animUV + float2(pxStep.x, 0)).a, heroDogTex.sample(s, animUV - float2(pxStep.x, 0)).a),
                    min(heroDogTex.sample(s, animUV + float2(0, pxStep.y)).a, heroDogTex.sample(s, animUV - float2(0, pxStep.y)).a)
                );
                float rimFactor = clamp(dogRGBA.a - aMin, 0.0, 1.0);
                relitDog = mix(relitDog, roomUnderDog, rimFactor * 0.20);

                // Subtle foreground velvet seat lip soft-feathers the bottom 5% so she sits IN the chair, not on top
                float chairNest = smoothstep(0.02, 0.10, localD.y);
                col = mix(col, relitDog, dogRGBA.a * chairNest);
            }
        }
    }

    // 4B. Optional procedural gouache card layer (guarded against NaN / zero alpha)
    float4 dogSample = dogLayer.sample(s, texUV);
    if (isfinite(dogSample.a) && dogSample.a > 0.001) {
        float3 safeDogRGB = select(float3(0.0), dogSample.rgb, isfinite(dogSample.rgb));
        col = col * (1.0 - clamp(dogSample.a, 0.0, 1.0)) + safeDogRGB;
    }

    // 5. Rare Luminous Apparition (original gold-leaf & verdigris brushstrokes)
    if (u.spectralIntensity > 0.001) {
        float2 wispCenter = float2(0.66 + 0.05 * sin(u.timeSeconds * 0.4), 0.58 + 0.03 * cos(u.timeSeconds * 0.5));
        float wisp = exp(-length((uv - wispCenter) * float2(3.5, 2.8))) * u.spectralIntensity;
        float shimmer = 0.72 + 0.28 * valueNoise(uv * 22.0 + float2(u.timeSeconds * 0.4, -u.timeSeconds * 0.3));
        float3 apparitionCol = mix(float3(0.212, 0.651, 0.462), float3(1.00, 0.745, 0.254), smoothstep(0.2, 0.85, wisp * shimmer));
        col += apparitionCol * wisp * shimmer * 0.85;
    }

    // 6. Soft vignette + extended Reinhard tonemap + warm Ink Umber black floor
    float vig = invSmoothstep(0.44, 1.22, length((uv - 0.5) * float2(1.22, 1.04)));
    col *= mix(0.72, 1.0, vig);
    float lumP3 = dot(col, float3(0.2290, 0.6917, 0.0793));
    float lumT = (lumP3 * (1.0 + lumP3 / 16.0)) / (1.0 + lumP3);
    col = col * (lumT / max(lumP3, 1e-5));
    col = mix(col, float3(lumT), 0.45 * smoothstep(0.80, 1.40, lumP3));
    float3 inkFloor = float3(u.blackFloor, u.blackFloor * 0.85, u.blackFloor * 0.78);
    col = inkFloor + (1.0 - inkFloor) * clamp(col, 0.0, 1.0);

    // 7. Multiplicative cold-pressed paper tooth texture (not additive video noise!)
    float2 paperUV = (uv * u.resolution) / 512.0;
    float paperHeight = paperTexture.sample(tileS, paperUV).r;
    col *= mix(1.0 - u.grainStrength, 1.0 + u.grainStrength * 0.75, paperHeight);

    // 8. Proper sRGB/Display-P3 transfer encode BEFORE final 8-bit gradient dither!
    float3 encoded = linearToSRGB(clamp(col, 0.0, 1.0));
    float dither = (hash21(uv * u.resolution) - 0.5) * (1.0 / 255.0);
    return float4(clamp(encoded + dither, 0.0, 1.0), 1.0);
}

// MARK: - Pass 4: Cohesive Museum Oil-Painting Renderer (Fable 5.2 Blueprint — Zero Drift, Zero UV Squish!)

fragment float4 roomOilPaintingFragment(
    FullscreenVertexOut in [[stage_in]],
    texture2d<float> plateDay [[texture(0)]],
    texture2d<float> plateDusk [[texture(1)]],
    texture2d<float> plateNight [[texture(2)]],
    texture2d<float> dogAwakePatch [[texture(3)]],
    texture2d<float> dogBlinkPatch [[texture(4)]],
    texture2d<float> dogAsleepPatch [[texture(5)]],
    texture2d<float> paperTexture [[texture(6)]],
    texture2d<float> sceneDepth16 [[texture(7)]],
    texture2d<float> sceneFloorMask [[texture(8)]],
    texture2d<float> sceneLightmap [[texture(9)]],
    texture2d<float> roamingDogA [[texture(10)]],
    texture2d<float> roamingDogB [[texture(11)]],
    constant RoomUniforms& u [[buffer(0)]],
    constant RoamUniforms& r [[buffer(1)]]
) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    constexpr sampler tileS(filter::linear, address::repeat);
    float2 uv = in.uv;
    float2 texUV = float2(uv.x, 1.0 - uv.y);

    // 1. Continuous 0-drift Display-P3 linear crossfade across Day <-> Dusk <-> Night plates
    float3 dayCol = plateDay.sample(s, texUV).rgb;
    float3 duskCol = plateDusk.sample(s, texUV).rgb;
    float3 nightCol = plateNight.sample(s, texUV).rgb;

    float daylight = clamp(u.windowSun * 0.65 + u.exteriorSky * 0.55, 0.0, 1.0);
    float nightness = clamp(1.0 - daylight * 1.45, 0.0, 1.0);
    float duskPeak = clamp(1.0 - abs(daylight - 0.42) * 2.2, 0.0, 1.0);

    float wDay = smoothstep(0.35, 0.88, daylight);
    float wNight = smoothstep(0.45, 0.95, nightness);
    float wDusk = max(0.08, duskPeak * (1.0 - 0.45 * wDay) * (1.0 - 0.45 * wNight));
    float wSum = max(0.001, wDay + wDusk + wNight);

    float3 col = (dayCol * wDay + duskCol * wDusk + nightCol * wNight) / wSum;

    // 2. Pixel-locked In-Situ Dog Patch + 120 ms Painted Blink + Calm Sleep Crossfade (ZERO UV Squish & ZERO background-ratio banding!)
    // Use smooth time-of-day glaze multiplier instead of dividing by empty velvet pixels (eliminates chromatic banding!).
    float3 patchTodTint = (float3(1.06, 1.08, 1.14) * wDay + float3(1.0, 1.0, 1.0) * wDusk + float3(0.36, 0.32, 0.36) * wNight) / wSum;
    float daybedWeight = (r.isActive != 0) ? clamp(r.daybedPatchWeight, 0.0, 1.0) : 1.0;
    bool hasAsleepPatch = (dogAsleepPatch.get_width() > 4);
    float sleepCrossfade = hasAsleepPatch ? clamp(u.dogPoseBlend, 0.0, 1.0) : 0.0;
    float awakeWeight = (1.0 - sleepCrossfade) * daybedWeight;
    // When asleep on daybed without a separate sleep patch, peacefully hold painted eyelids closed!
    float effectiveBlink = hasAsleepPatch ? clamp(u.dogBlinkAmount, 0.0, 1.0) : clamp(max(u.dogBlinkAmount, u.dogPoseBlend), 0.0, 1.0);

    if (dogAwakePatch.get_width() > 4) {
        if (awakeWeight > 0.005) {
            float4 awakeS = dogAwakePatch.sample(s, texUV);
            if (effectiveBlink > 0.005 && dogBlinkPatch.get_width() > 4) {
                float4 blinkS = dogBlinkPatch.sample(s, texUV);
                awakeS = mix(awakeS, blinkS, effectiveBlink);
            }
            if (awakeS.a * awakeWeight > 0.005) {
                float3 litPatch = awakeS.rgb * patchTodTint;
                col = mix(col, litPatch, awakeS.a * awakeWeight);
            }
        }
    } else if (effectiveBlink > 0.005 && dogBlinkPatch.get_width() > 4 && awakeWeight > 0.01) {
        // Direct eye-blink patch when the awake dog is already painted in-situ inside the master plates
        float4 blinkS = dogBlinkPatch.sample(s, texUV);
        if (blinkS.a > 0.005) {
            float3 litBlink = blinkS.rgb * patchTodTint;
            col = mix(col, litBlink, blinkS.a * effectiveBlink * awakeWeight);
        }
    }
    if (sleepCrossfade > 0.005 && daybedWeight > 0.005 && hasAsleepPatch) {
        float4 asleepS = dogAsleepPatch.sample(s, texUV);
        if (asleepS.a > 0.005) {
            float3 litAsleep = asleepS.rgb * patchTodTint;
            col = mix(col, litAsleep, asleepS.a * sleepCrossfade * daybedWeight);
        }
    }

    // 2B. True 3D Depth-Occluded, Oak-Floor-Reflected Roaming Dog (1:1 Candlelit Winter Hall)
    if (r.isActive != 0 && r.spriteWeight > 0.005 && roamingDogA.get_width() > 4) {
        float roomDepthM = mix(r.depthMinM, r.depthMaxM, sceneDepth16.sample(s, texUV).r);
        // Smooth anti-aliased depth occlusion behind daybed, dining table/chairs, and gothic archway.
        // Bypass daybed front-rim self-occlusion strictly while leaping onto/off the daybed bolster (`skipDepthOcc > 0.5`).
        float rawDepthVis = smoothstep(r.dogDepthM - 0.14, r.dogDepthM + 0.12, roomDepthM);
        float depthVis = mix(rawDepthVis, 1.0, clamp(r.skipDepthOcc, 0.0, 1.0));
        float oakMask = sceneFloorMask.sample(s, texUV).r;

        // Measured painting-calibrated linear candlelight color match (matches curled daybed oil dog!)
        // Modulated by 3D spatial floor lightmap (warm beeswax candles right/mid, cool snowy twilight near left lancet window).
        float3 localHallLight = (sceneLightmap.get_width() > 4)
            ? sceneLightmap.sample(s, r.lightmapUV).rgb
            : float3(0.45, 0.30, 0.21);
        float3 spatialRel = clamp(localHallLight / float3(0.46, 0.31, 0.21), float3(0.62, 0.68, 0.65), float3(1.22, 1.16, 1.65));
        float3 hallCalibrated = float3(0.71, 0.445, 0.282) * mix(float3(1.0), spatialRel, 0.72);
        // Slightly deepen shadow exposure deeper in the hall (e.g., beneath the candlelit pine boughs)
        float depthShade = mix(1.0, 0.80, smoothstep(3.5, 11.0, r.dogDepthM));
        float3 dogTint = hallCalibrated * depthShade * patchTodTint;

        // Paws live at y = 0.9192 down from top of the square 1024x1024 sprite (0.0808 above bottom edge)
        const float kGroundOffset = 0.0808;
        float2 sizeUV = max(r.spriteSizeUV, float2(0.02));
        float2 quadBottomLeft = float2(r.footUV.x - sizeUV.x * 0.5, r.footUV.y - sizeUV.y * kGroundOffset);

        // (a) Two-layer grounding paw contact shadow (tight dark paw occlusion + broader warm-umber ambient shadow)
        float hopFade = invSmoothstep(0.0, 0.36, r.elevationM);
        float shadowOcc = mix(smoothstep(r.dogDepthM - 0.28, r.dogDepthM + 0.08, roomDepthM), 1.0, clamp(r.skipDepthOcc, 0.0, 1.0));
        float2 tightD = (uv - float2(r.footUV.x, r.footUV.y - sizeUV.y * 0.008)) / float2(sizeUV.x * 0.33, sizeUV.y * 0.024);
        float tightShadow = exp(-dot(tightD, tightD) * 1.9) * 0.78 * hopFade * r.spriteWeight;
        float2 softD = (uv - float2(r.footUV.x, r.footUV.y - sizeUV.y * 0.016)) / float2(sizeUV.x * 0.45, sizeUV.y * 0.072);
        float softShadow = exp(-dot(softD, softD) * 1.4) * 0.44 * hopFade * r.spriteWeight;
        float combinedShadow = clamp(max(tightShadow, softShadow), 0.0, 0.82) * shadowOcc;
        col *= mix(float3(1.0), float3(0.11, 0.075, 0.055), combinedShadow);

        // (b) Real polished oak floor reflection (strictly masked to Hall_OakFloor — zero reflection on Persian rug!)
        if (oakMask > 0.06 && uv.y < r.footUV.y && hopFade > 0.05) {
            float belowFoot = r.footUV.y - uv.y;
            float reflHeight = sizeUV.y * 0.78;
            if (belowFoot < reflHeight) {
                float reflNorm = belowFoot / max(0.001, reflHeight);
                float reflV = (1.0 - kGroundOffset) - reflNorm * (1.0 - kGroundOffset);
                float reflU = (uv.x - quadBottomLeft.x) / sizeUV.x;
                if (reflU > 0.0 && reflU < 1.0 && reflV > 0.0 && reflV < 1.0) {
                    float sampleU = (r.flipX > 0.5) ? (1.0 - reflU) : reflU;
                    // Vertical plank-streak softening matching the painting's candle reflections on varnished oak
                    float plankBreak = 0.80 + 0.20 * sin(uv.y * 380.0 + valueNoise(uv * 32.0) * 5.0);
                    float blurDv = 0.014;
                    float blurDu = 0.008;
                    float4 r0 = roamingDogA.sample(s, float2(sampleU, reflV));
                    float4 r1 = roamingDogA.sample(s, float2(clamp(sampleU - blurDu, 0.0, 1.0), clamp(reflV - blurDv, 0.0, 1.0)));
                    float4 r2 = roamingDogA.sample(s, float2(clamp(sampleU + blurDu, 0.0, 1.0), clamp(reflV + blurDv, 0.0, 1.0)));
                    float4 rSample = (r0 * 0.5 + r1 * 0.25 + r2 * 0.25);
                    if (r.poseCrossfade > 0.005 && roamingDogB.get_width() > 4) {
                        float4 rb = roamingDogB.sample(s, float2(sampleU, reflV));
                        rSample = mix(rSample, rb, clamp(r.poseCrossfade, 0.0, 1.0));
                    }
                    float distFade = exp(-reflNorm * 1.55);
                    // oakMask > 0.06 ALREADY guarantees unobstructed visible oak floorboards (furniture & rug are 0 in floor_mask).
                    // Floor pixels below paws are closer to camera than dogDepthM, so only guard against far background floor behind dog!
                    float reflBehindGuard = invSmoothstep(r.dogDepthM + 0.15, r.dogDepthM + 0.55, roomDepthM);
                    float reflAlpha = rSample.a * oakMask * distFade * plankBreak * hopFade * reflBehindGuard * r.spriteWeight * 0.42;
                    float3 reflLin = pow(max(rSample.rgb, float3(0.0)), float3(1.12));
                    float3 reflRGB = reflLin * dogTint * float3(1.14, 0.90, 0.64);
                    col = mix(col, reflRGB, clamp(reflAlpha, 0.0, 0.44));
                }
            }
        }

        // (c) Main hand-painted roaming / resting spotted dog sprite with per-pixel 3D depth occlusion
        float2 sUV = (uv - quadBottomLeft) / sizeUV;
        if (sUV.x > 0.0 && sUV.x < 1.0 && sUV.y > 0.0 && sUV.y < 1.0) {
            float sampleU = (r.flipX > 0.5) ? (1.0 - sUV.x) : sUV.x;
            float sampleV = 1.0 - sUV.y; // PNG top-left origin
            float4 dogA = roamingDogA.sample(s, float2(sampleU, sampleV));
            float4 dogSample = dogA;
            if (r.poseCrossfade > 0.005 && roamingDogB.get_width() > 4) {
                float4 dogB = roamingDogB.sample(s, float2(sampleU, sampleV));
                dogSample = mix(dogA, dogB, clamp(r.poseCrossfade, 0.0, 1.0));
            }
            float finalAlpha = dogSample.a * depthVis * r.spriteWeight;
            if (finalAlpha > 0.004) {
                // Oil-painting chiaroscuro contrast + top-to-belly candle shading + tight paw contact AO
                float3 dogLin = pow(max(dogSample.rgb, float3(0.0)), float3(1.16));
                float bodyGrad = mix(0.76, 1.08, smoothstep(kGroundOffset, 0.72, sUV.y));
                float footAO = mix(0.68, 1.0, smoothstep(kGroundOffset, kGroundOffset + 0.14, sUV.y));
                float3 litDog = dogLin * dogTint * bodyGrad * footAO;
                col = mix(col, litDog, clamp(finalAlpha, 0.0, 1.0));
            }
        }
    }

    // 3. Fable's restrained live hearth firelight: low-frequency ±5% warm breathing glow over hearth, rug & dog!
    float slowOctave = 0.55 * sin(u.timeSeconds * 2.1) + 0.45 * sin(u.timeSeconds * 4.7 + 1.3);
    float warmPulse = 1.0 + slowOctave * 0.055 * u.hearthFire;
    float2 glowCenter = u.fireGlowParams.xy;
    float glowRadius = max(0.12, u.fireGlowParams.z);
    float glowDist = length((uv - glowCenter) / float2(glowRadius, glowRadius * 1.15));
    float fireFalloff = exp(-glowDist * glowDist * 1.55);
    col *= mix(float3(1.0), float3(warmPulse, 1.0 + (warmPulse - 1.0) * 0.65, 1.0 + (warmPulse - 1.0) * 0.25), fireFalloff);

    // 4. Subtle 12 fps painterly flame shimmer + rare rising sparks strictly inside the firebox opening
    if (u.fireGlowParams.w > 0.5 && u.hearthFire > 0.06) {
        float qTime = floor(u.timeSeconds * 12.0) / 12.0; // Quantized 12 fps storybook brushwork!
        float2 fbCenter = u.fireboxRect.xy;
        float2 fbHalf = max(u.fireboxRect.zw, float2(0.01));
        float2 fUV = (uv - fbCenter) / fbHalf;
        if (abs(fUV.x) < 1.15 && abs(fUV.y) < 1.25) {
            float boxMask = invSmoothstep(0.65, 1.12, abs(fUV.x)) * invSmoothstep(0.75, 1.20, abs(fUV.y));
            float sway = sin(qTime * 3.8 + fUV.y * 3.5) * 0.16 * max(0.0, fUV.y + 0.5);
            float n = valueNoise(float2((fUV.x + sway) * 3.4, (fUV.y + 0.4) * 3.6 - qTime * 4.2));
            float tongue = clamp(1.0 - length(float2((fUV.x + sway) * 1.35, (fUV.y + 0.18) * 1.05)) + (n - 0.48) * 0.42, 0.0, 1.0);
            float qTongue = floor(tongue * 4.0) / 3.0;
            float3 flameTint = mix(float3(0.85, 0.22, 0.03), float3(1.35, 0.88, 0.28), qTongue);
            col += flameTint * qTongue * boxMask * u.hearthFire * 0.26;
        }
        // 3 delicate slow-rising ember sparks inside the hearth
        for (int e = 0; e < 3; ++e) {
            float ef = float(e);
            float phase = fract(u.timeSeconds * (0.14 + ef * 0.035) + ef * 0.41);
            float ex = fbCenter.x + (fract(sin(ef * 91.3) * 43758.5) - 0.5) * fbHalf.x * 1.1 + sin(phase * 6.28 + ef) * 0.008;
            float ey = fbCenter.y - fbHalf.y * 0.35 + phase * fbHalf.y * 1.55;
            float d = length((uv - float2(ex, ey)) * float2(1.0, u.resolution.y / max(1.0, u.resolution.x)));
            float spark = invSmoothstep(0.0009, 0.0030, d) * (1.0 - phase) * smoothstep(0.0, 0.15, phase);
            col += float3(1.65, 0.72, 0.16) * spark * u.hearthFire * 0.75;
        }
    }

    // 5. Restrained 6% volumetric afternoon sunbeam + gentle dust motes from window
    if (u.windowSun > 0.14) {
        float2 winC = u.windowRect.xy;
        float2 toWin = uv - winC;
        float2 dir = normalize(u.sunbeamDir);
        float2 perp = float2(-dir.y, dir.x);
        float along = dot(toWin, dir);
        float across = dot(toWin, perp);
        if (along > -0.05 && along < 0.72) {
            float beamW = 0.14 + max(0.0, along) * 0.20;
            float shafts = 0.62 + 0.38 * sin(across * 40.0 + 0.5);
            float bMask = invSmoothstep(0.02, beamW, abs(across)) * smoothstep(-0.04, 0.08, along) * invSmoothstep(0.18, 0.72, along);
            float3 sunTint = mix(float3(1.25, 0.86, 0.48), float3(1.06, 0.98, 0.86), clamp(u.windowSun, 0.0, 1.0));
            col += sunTint * bMask * shafts * u.windowSun * 0.055;

            for (int m = 0; m < 12; ++m) {
                float mf = float(m);
                float ma = 0.06 + 0.52 * fract(sin(mf * 73.1) * 43758.5);
                float mp = (fract(cos(mf * 39.7) * 28461.2) - 0.5) * 0.22;
                float2 mPos = winC + dir * ma + perp * mp + float2(sin(u.timeSeconds * 0.19 + mf * 2.1), cos(u.timeSeconds * 0.15 + mf * 1.7)) * 0.012;
                float md = length((uv - mPos) * float2(1.0, u.resolution.y / max(1.0, u.resolution.x)));
                float mote = invSmoothstep(0.0006, 0.0024, md) * (0.35 + 0.65 * sin(u.timeSeconds * 0.75 + mf * 3.1));
                col += sunTint * mote * bMask * u.windowSun * 0.32;
            }
        }
    }

    // 6. Gentle precipitation softly masked to the window bay
    if (u.weatherIntensity > 0.08 && (u.weatherKind == 2 || u.weatherKind == 3)) {
        float2 winRel = abs(uv - u.windowRect.xy) / max(u.windowRect.zw, float2(0.01));
        float wMask = invSmoothstep(0.75, 1.05, winRel.x) * invSmoothstep(0.75, 1.05, winRel.y);
        if (wMask > 0.02) {
            float fallSpeed = (u.weatherKind == 3) ? 0.10 : 0.68;
            float2 pGrid = uv * float2(42.0, 32.0) + float2(sin(u.timeSeconds * 0.5) * 0.4, u.timeSeconds * fallSpeed * 10.0);
            float speck = smoothstep(0.93 - 0.06 * u.weatherIntensity, 0.99, valueNoise(pGrid));
            float3 precipCol = (u.weatherKind == 3) ? float3(0.88, 0.92, 0.98) : float3(0.55, 0.66, 0.80);
            col += precipCol * speck * wMask * 0.40;
        }
    }

    // 7. Rare Luminous Apparition (gentle golden-verdigris painted wisp)
    if (u.spectralIntensity > 0.001) {
        float2 wispCenter = float2(0.62 + 0.04 * sin(u.timeSeconds * 0.35), 0.56 + 0.025 * cos(u.timeSeconds * 0.42));
        float wisp = exp(-length((uv - wispCenter) * float2(3.4, 2.6))) * u.spectralIntensity;
        float shimmer = 0.72 + 0.28 * valueNoise(uv * 20.0 + float2(u.timeSeconds * 0.35, -u.timeSeconds * 0.25));
        float3 apparitionCol = mix(float3(0.212, 0.651, 0.462), float3(1.00, 0.745, 0.254), smoothstep(0.2, 0.85, wisp * shimmer));
        col += apparitionCol * wisp * shimmer * 0.65;
    }

    // 8. One shared unifying fine-linen canvas grain + gentle gallery vignette + exact sRGB encode + dither
    float vig = invSmoothstep(0.56, 1.32, length((uv - 0.5) * float2(1.18, 1.04)));
    col *= mix(0.82, 1.0, vig);

    float2 paperUV = (uv * u.resolution) / 512.0;
    float paperHeight = paperTexture.sample(tileS, paperUV).r;
    col *= mix(1.0 - u.grainStrength * 0.65, 1.0 + u.grainStrength * 0.50, paperHeight);

    float3 encoded = linearToSRGB(clamp(col, 0.0, 1.0));
    float dither = (hash21(uv * u.resolution) - 0.5) * (1.0 / 255.0);
    return float4(clamp(encoded + dither, 0.0, 1.0), 1.0);
}
