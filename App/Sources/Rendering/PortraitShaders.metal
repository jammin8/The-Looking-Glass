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
    float2 lightmapUV;        // Dog's (u, v) inside floor lightmap
    float2 castShadowDirUV;   // Projected screen-space directional shadow vector away from dominant light
    float4 warmIrradiance;    // Local 3D physical warm irradiance RGB + w=hearth fire flicker coupling
    float4 coolIrradiance;    // Local 3D physical cool moonlight irradiance RGB + w=horizontal rim sign (-1..+1)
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
    float stridePhase;        // 0..1 continuous gait phase modulating paw contact lift
    int hasSpatialProbes;     // 1 when 3D spatial_light_probes.json drives directional rim & cast shadows
    float supportElevationM;  // Support-surface Z in meters (0.0 floor, ~0.50 chaise) for true hopFade
    float depthBiasM;         // Targeted chaise-rim depth bias replacing blanket occlusion disable
    float padRoam0;
    float padRoam1;           // Explicit 128-byte (8 x 16) alignment
};

struct CandleEmitterGPU {
    float2 uv;                // Metal bottom-left 0..1 calibrated flame core position
    float radiusUV;
    float intensity;
    float phaseSeed;
    int groupId;              // 0=buffet, 1=table, 2=corridor, 3=tree_or_hearth
    float litWeight;          // 0..1 (supports sequential dusk lighting & seasonal tree toggle)
    float pad0;               // Explicit 32-byte alignment
};

struct LivingHallFXUniforms {
    float4 groupFlicker;        // x=buffet, y=table, z=corridor, w=tree_or_hearth
    float4 hearthArchRect;      // (centerU, centerV, halfW, halfH) carved Gothic fireplace firebox
    float4 dogBreathPane;       // (paneU, paneV, fogAmount 0..1, exhalePulse 0..1)
    float4 reflZoneCenterX;     // Baked per-orientation oak reflection band X centers
    float4 reflZoneWidthX;      // Baked per-orientation oak reflection band X half-widths
    float4 galaxyCenterAndFlags;// (galaxyU, galaxyV, 0, snowFalling 0/1)
    float seasonOverlayAlpha;   // 1.0 Winter Yule tree up, 0.0 cleared carved stone fireplace
    float hearthFireLive;       // 0..1 Almanac hearth fire intensity (respects banked embers & summer)
    float summerFirefliesWeight;
    float vaultGoldGlint;
    int emitterCount;
    int hasGlassOakMask;
    int hasSeasonOverlay;
    int isWinterWeather;
};

struct SiderealGalaxyUniforms {
    float4 eqFromHorizCol0;        // xyz = col0 (EQ<-Horiz LST), w = galaxyPeakLuminance (<= 0.06)
    float4 eqFromHorizCol1;        // xyz = col1, w = constellationGlint
    float4 eqFromHorizCol2;        // xyz = col2, w = hasMilkyWayTex
    float4 camRightAndTanX;        // xyz = world camera right, w = tanHalfFovX
    float4 camUpAndTanY;           // xyz = world camera up, w = tanHalfFovY
    float4 camForwardAndFireFrame; // xyz = world camera forward, w = continuous 24fps fire frame
    float4 lightGroupGains0;       // x=sky, y=key, z=hearth, w=candles
    float4 lightGroupExposures0;   // x=skyExp, y=keyExp, z=hearthExp, w=candlesExp
    float4 keyTintAndYuleGain;     // xyz = Living Sundial keyTint RGB, w = yuleGain * yuleExp
    float4 fireFlagsAndToe;        // x=hasLightGroups, y=hasFireFlipbook, z=fireExpScale, w=lcdNightToeLinear
    float4 displayWhitePoint;      // xyz = ambient warm white-point linear multiplier (AmbientDisplayMath), w unused
};

struct StarGPU {
    float4 eqDirAndFlux;           // xyz = J2000 equatorial unit dir, w = visual flux
    float4 rgbAndStarCount;        // xyz = B-V linear RGB, w = starCount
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
    texture2d<float> maskGlassOakVault [[texture(12)]],
    texture2d<float> seasonOverlayTex [[texture(13)]],
    texture2d<float> milkyWayEquirect [[texture(14)]],
    texture2d<float> fireFlipbookTex [[texture(15)]],
    texture2d<float> lgSkyTex [[texture(16)]],
    texture2d<float> lgKeyTex [[texture(17)]],
    texture2d<float> lgHearthTex [[texture(18)]],
    texture2d<float> lgCandlesTex [[texture(19)]],
    texture2d<float> lgYuleTex [[texture(20)]],
    texture2d<float> moistureFieldTex [[texture(21)]],
    constant RoomUniforms& u [[buffer(0)]],
    constant RoamUniforms& r [[buffer(1)]],
    constant LivingHallFXUniforms& fx [[buffer(2)]],
    const device CandleEmitterGPU* emitters [[buffer(3)]],
    constant SiderealGalaxyUniforms& sg [[buffer(4)]],
    const device StarGPU* stars [[buffer(5)]]
) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    constexpr sampler dogS(filter::linear, mip_filter::linear, address::clamp_to_edge);
    constexpr sampler tileS(filter::linear, address::repeat);
    constexpr sampler equirectS(filter::linear, s_address::repeat, t_address::clamp_to_edge);
    float2 uv = in.uv;
    float2 texUV = float2(uv.x, 1.0 - uv.y);

    // 1. True 5-Group Linear Cycles Compositor (when baked light groups exist) OR Day/Dusk/Night plate crossfade
    float daylight = clamp(u.windowSun * 0.65 + u.exteriorSky * 0.55, 0.0, 1.0);
    float nightness = clamp(1.0 - daylight * 1.45, 0.0, 1.0);
    float duskPeak = clamp(1.0 - abs(daylight - 0.42) * 2.2, 0.0, 1.0);

    float wDay = smoothstep(0.35, 0.88, daylight);
    float wNight = smoothstep(0.45, 0.95, nightness);
    float wDusk = max(0.08, duskPeak * (1.0 - 0.45 * wDay) * (1.0 - 0.45 * wNight));
    float wSum = max(0.001, wDay + wDusk + wNight);

    float3 col;
    float3 patchTodTint;
    if (sg.fireFlagsAndToe.x > 0.5 && lgSkyTex.get_width() > 4) {
        float3 linSky = lgSkyTex.sample(s, texUV).rgb * sg.lightGroupExposures0.x * sg.lightGroupGains0.x;
        float3 linKey = lgKeyTex.sample(s, texUV).rgb * sg.lightGroupExposures0.y * sg.lightGroupGains0.y * sg.keyTintAndYuleGain.xyz;
        float3 linHearth = lgHearthTex.sample(s, texUV).rgb * sg.lightGroupExposures0.z * sg.lightGroupGains0.z;
        float3 linCandles = lgCandlesTex.sample(s, texUV).rgb * sg.lightGroupExposures0.w * sg.lightGroupGains0.w;
        float3 linYule = lgYuleTex.sample(s, texUV).rgb * sg.keyTintAndYuleGain.w;
        float3 hdr = linSky + linKey + linHearth + linCandles + linYule;
        // Soft shoulder Reinhard preserving glowing candle/fire emitters while ambient dims at night
        col = hdr / (1.0 + hdr * 0.82);
        patchTodTint = float3(1.0);
    } else {
        float3 dayCol = plateDay.sample(s, texUV).rgb;
        float3 duskCol = plateDusk.sample(s, texUV).rgb;
        float3 nightCol = plateNight.sample(s, texUV).rgb;
        col = (dayCol * wDay + duskCol * wDusk + nightCol * wNight) / wSum;
        patchTodTint = (float3(1.06, 1.08, 1.14) * wDay + float3(1.0, 1.0, 1.0) * wDusk + float3(0.36, 0.32, 0.36) * wNight) / wSum;
    }

    // 1B. Swappable Seasonal Overlay (e.g. Winter Yule Pine over Permanent Carved Gothic Stone Fireplace)
    if (fx.hasSeasonOverlay != 0 && fx.seasonOverlayAlpha > 0.005 && seasonOverlayTex.get_width() > 4) {
        float4 seasonS = seasonOverlayTex.sample(s, texUV);
        float sAlpha = seasonS.a * clamp(fx.seasonOverlayAlpha, 0.0, 1.0);
        if (sAlpha > 0.004) {
            col = mix(col, seasonS.rgb * patchTodTint, sAlpha);
        }
    }

    // Read lossless R=diamond glass, G=visible oak floor sheen, B=starry vault & Sun/Moon fresco
    float3 hallMask = (fx.hasGlassOakMask != 0 && maskGlassOakVault.get_width() > 4)
        ? maskGlassOakVault.sample(s, texUV).rgb
        : float3(0.0);
    float glassMask = hallMask.r;
    float oakSheenMask = hallMask.g;
    float vaultMask = hallMask.b;
    float moistureVal = (moistureFieldTex.get_width() > 4) ? moistureFieldTex.sample(s, uv).r : 0.0;

    // 1C. "The Room Remembers Him" — Rebounding viscoelastic velvet chaise cushion dent (~5.5 min recovery!)
    if (r.isActive != 0 && r.padRoam1 > 0.015 && r.daybedPatchWeight < 0.5) {
        float2 dentDelta = (uv - u.fireAnchorUV) / float2(0.068, 0.026);
        float dentHollow = exp(-dot(dentDelta, dentDelta) * 2.2) * clamp(r.padRoam1, 0.0, 1.0);
        // Subtle velvet nap crease shadow that rebounds softly back to flat upholstery
        col *= mix(1.0, 0.78, dentHollow * 0.72);
    }

    // 2. Pixel-locked In-Situ Dog Patch + 120 ms Painted Blink + Calm Sleep Crossfade (ZERO UV Squish & ZERO background-ratio banding!)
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
    float roomDepthM = (sceneDepth16.get_width() > 4)
        ? mix(r.depthMinM, r.depthMaxM, sceneDepth16.sample(s, texUV).r)
        : 10.0;
    if (r.isActive != 0 && r.spriteWeight > 0.005 && roamingDogA.get_width() > 4) {
        // Smooth anti-aliased depth occlusion behind foreground furniture (chaise, armchair, dining table, arch jambs).
        // Apply targeted chaise-rim depth bias instead of blanket occlusion bypass.
        float effectiveDogDepth = max(r.depthMinM, r.dogDepthM - r.depthBiasM);
        float rawDepthVis = smoothstep(effectiveDogDepth - 0.24, effectiveDogDepth - 0.06, roomDepthM);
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
        float2 sizeUV = max(r.spriteSizeUV, float2(0.012));
        float2 quadBottomLeft = float2(r.footUV.x - sizeUV.x * 0.5, r.footUV.y - sizeUV.y * kGroundOffset);

        // (a) Three-layer physically grounded shadow:
        // Measure height ABOVE support surface (floor=0, chaise=0.50m) so resting on the chaise keeps full contact shadows!
        float heightAboveSurface = max(0.0, r.elevationM - r.supportElevationM);
        float hopFade = invSmoothstep(0.0, 0.36, heightAboveSurface);
        float shadowOcc = mix(smoothstep(effectiveDogDepth - 0.28, effectiveDogDepth + 0.08, roomDepthM), 1.0, clamp(r.skipDepthOcc, 0.0, 1.0));
        float strideBob = 0.88 + 0.12 * cos(r.stridePhase * 12.56637);
        float2 tightD = (uv - float2(r.footUV.x, r.footUV.y - sizeUV.y * 0.008)) / float2(sizeUV.x * 0.33, sizeUV.y * 0.022);
        float tightShadow = exp(-dot(tightD, tightD) * 2.0) * 0.80 * strideBob * hopFade * r.spriteWeight;
        float2 softD = (uv - float2(r.footUV.x, r.footUV.y - sizeUV.y * 0.016)) / float2(sizeUV.x * 0.45, sizeUV.y * 0.072);
        float softShadow = exp(-dot(softD, softD) * 1.4) * 0.42 * hopFade * r.spriteWeight;
        float castShadow = 0.0;
        if (r.hasSpatialProbes != 0) {
            float2 castCenter = r.footUV + r.castShadowDirUV * 0.52;
            float2 castD = (uv - castCenter) / float2(max(sizeUV.x * 0.48, abs(r.castShadowDirUV.x) * 0.85), max(sizeUV.y * 0.055, abs(r.castShadowDirUV.y) * 0.90));
            castShadow = exp(-dot(castD, castD) * 1.65) * 0.48 * hopFade * r.spriteWeight;
        }
        float combinedShadow = clamp(max(max(tightShadow, softShadow), castShadow), 0.0, 0.85) * shadowOcc;
        col *= mix(float3(1.0), float3(0.09, 0.062, 0.046), combinedShadow);

        // (b) Real polished oak floor reflection (strictly masked to Hall_OakFloor & floor-level dogs — zero reflection from chaise!)
        float floorReflFade = invSmoothstep(0.0, 0.32, r.elevationM);
        if (oakMask > 0.06 && uv.y < r.footUV.y && floorReflFade > 0.05) {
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
                    float4 r0 = roamingDogA.sample(dogS, float2(sampleU, reflV));
                    float4 r1 = roamingDogA.sample(dogS, float2(clamp(sampleU - blurDu, 0.0, 1.0), clamp(reflV - blurDv, 0.0, 1.0)));
                    float4 r2 = roamingDogA.sample(dogS, float2(clamp(sampleU + blurDu, 0.0, 1.0), clamp(reflV + blurDv, 0.0, 1.0)));
                    float4 rSample = (r0 * 0.5 + r1 * 0.25 + r2 * 0.25);
                    if (r.poseCrossfade > 0.005 && roamingDogB.get_width() > 4) {
                        float4 rb = roamingDogB.sample(dogS, float2(sampleU, reflV));
                        rSample = mix(rSample, rb, clamp(r.poseCrossfade, 0.0, 1.0));
                    }
                    float distFade = exp(-reflNorm * 1.55);
                    float reflBehindGuard = invSmoothstep(r.dogDepthM + 0.15, r.dogDepthM + 0.55, roomDepthM);
                    float reflAlpha = rSample.a * oakMask * distFade * plankBreak * floorReflFade * reflBehindGuard * r.spriteWeight * 0.42;
                    float3 reflLin = pow(max(rSample.rgb, float3(0.0)), float3(1.12));
                    float3 reflRGB = reflLin * dogTint * float3(1.14, 0.90, 0.64);
                    col = mix(col, reflRGB, clamp(reflAlpha, 0.0, 0.44));
                }
            }
        }

        // (c) Main hand-painted roaming / resting spotted dog sprite with per-pixel 3D depth occlusion, mipmaps & subtle ribcage breathing!
        float2 sUV = (uv - quadBottomLeft) / sizeUV;
        if (sUV.x > 0.0 && sUV.x < 1.0 && sUV.y > 0.0 && sUV.y < 1.0) {
            // Subtle 1-2 px upper-flank sinusoidal ribcage breathing at rest (paws remain 100% locked!)
            float breathZone = smoothstep(0.28, 0.58, sUV.y) * invSmoothstep(0.62, 0.90, sUV.y) * smoothstep(0.22, 0.45, sUV.x) * invSmoothstep(0.55, 0.80, sUV.x);
            float breathOffsetV = sin(u.dogBreathPhase) * 0.0045 * clamp(r.padRoam0, 0.0, 1.0) * breathZone;
            float sampleU = (r.flipX > 0.5) ? (1.0 - sUV.x) : sUV.x;
            float sampleV = clamp(1.0 - sUV.y + breathOffsetV, 0.001, 0.999); // PNG top-left origin
            float4 dogA = roamingDogA.sample(dogS, float2(sampleU, sampleV));
            float4 dogSample = dogA;
            if (r.poseCrossfade > 0.005 && roamingDogB.get_width() > 4) {
                float4 dogB = roamingDogB.sample(dogS, float2(sampleU, sampleV));
                dogSample = mix(dogA, dogB, clamp(r.poseCrossfade, 0.0, 1.0));
            }
            float finalAlpha = dogSample.a * depthVis * r.spriteWeight;
            if (finalAlpha > 0.004) {
                // Physically grounded chiaroscuro coat shading + 3D spatial firelight/moonlight directional rim-lighting!
                float3 dogLin = pow(max(dogSample.rgb, float3(0.0)), float3(1.16));
                float bodyGrad = mix(0.74, 1.08, smoothstep(kGroundOffset, 0.72, sUV.y));
                float footAO = mix(0.64, 1.0, smoothstep(kGroundOffset, kGroundOffset + 0.14, sUV.y));
                float3 litDog = dogLin * dogTint * bodyGrad * footAO;
                if (r.hasSpatialProbes != 0) {
                    float rimDir = r.coolIrradiance.w; // +1 dominant light on right (hearth), -1 on left (window)
                    float warmSide = (rimDir >= 0.0) ? smoothstep(0.32, 0.92, sUV.x) : invSmoothstep(0.08, 0.68, sUV.x);
                    float coolSide = 1.0 - warmSide;
                    float upperRim = smoothstep(0.28, 0.85, sUV.y);
                    float fireFlick = 1.0 + (fx.groupFlicker.w - 1.0) * 1.6 * r.warmIrradiance.w;
                    float3 warmRim = r.warmIrradiance.rgb * warmSide * (0.40 + 0.60 * upperRim) * fireFlick * 0.42;
                    float3 coolRim = r.coolIrradiance.rgb * coolSide * (0.45 + 0.55 * upperRim) * 0.55;
                    litDog = litDog * (0.86 + warmRim + coolRim);
                }
                col = mix(col, litDog, clamp(finalAlpha, 0.0, 1.0));
            }
        }
    }

    // 3. Calibrated Beeswax Candle Emitters & Phase-Locked Varnished Oak Reflections (Smooth continuous motion!)
    float aspect = u.resolution.x / max(1.0, u.resolution.y);
    float smoothT = u.timeSeconds;
    if (fx.emitterCount > 0) {
        int count = min(fx.emitterCount, 56);
        for (int i = 0; i < count; ++i) {
            CandleEmitterGPU em = emitters[i];
            if (em.litWeight < 0.02) continue;
            float2 dUV = uv - em.uv;
            float rad = max(0.006, em.radiusUV);
            if (abs(dUV.x) > rad * 2.2 || abs(dUV.y) > rad * 2.4) continue;

            // Smooth 0.1-rad/s quantized frequencies ensure zero discontinuity across 2000*pi wrap!
            float f1 = floor((4.4 + fract(em.phaseSeed) * 3.8) * 10.0) * 0.1;
            float f2 = floor((9.1 + fract(em.phaseSeed * 2.3) * 4.5) * 10.0) * 0.1;
            float osc = 0.60 * sin(smoothT * f1 + em.phaseSeed)
                      + 0.40 * sin(smoothT * f2 + em.phaseSeed * 1.9);
            float leanX = sin(smoothT * 3.1 + em.phaseSeed) * 0.0007 * clamp((dUV.y + rad * 0.3) / rad, 0.0, 1.0);
            float dist = length(float2((dUV.x - leanX) * aspect, dUV.y * 0.85)) / rad;
            if (dist < 1.8) {
                float core = exp(-dist * dist * 4.2);
                float halo = exp(-dist * dist * 1.15);
                float gain = (0.04 + 0.095 * osc) * em.intensity * em.litWeight;
                col += float3(1.15, 0.78, 0.28) * core * max(0.0, gain) * 0.85;
                col *= (1.0 + halo * osc * 0.075 * em.litWeight);
            }
        }

        // Phase-locked varnished oak floor reflection shimmer driven by baked per-orientation reflectionZones!
        if (oakSheenMask > 0.05) {
            float gBuffet = exp(-pow((uv.x - fx.reflZoneCenterX.x) / max(0.05, fx.reflZoneWidthX.x), 2.0));
            float gTable = exp(-pow((uv.x - fx.reflZoneCenterX.y) / max(0.05, fx.reflZoneWidthX.y), 2.0));
            float gCorr = exp(-pow((uv.x - fx.reflZoneCenterX.z) / max(0.05, fx.reflZoneWidthX.z), 2.0));
            float gRight = exp(-pow((uv.x - fx.reflZoneCenterX.w) / max(0.05, fx.reflZoneWidthX.w), 2.0));
            float floorFlicker = 1.0
                + (fx.groupFlicker.x - 1.0) * gBuffet * 1.15
                + (fx.groupFlicker.y - 1.0) * gTable * 1.05
                + (fx.groupFlicker.z - 1.0) * gCorr * 0.90
                + (fx.groupFlicker.w - 1.0) * gRight * 1.05;
            // Shared evaporating moisture field: wet mopped oak floorboards visibly sharpen candle sheen & dry 2.2x faster near hearth!
            float wetOakBoost = 1.0 + moistureVal * 0.24 * oakSheenMask;
            col *= mix(float3(1.0), float3(floorFlicker, 1.0 + (floorFlicker - 1.0) * 0.72, 1.0 + (floorFlicker - 1.0) * 0.35) * wetOakBoost, oakSheenMask);
        }
    } else if (u.fireGlowParams.w > 0.5) {
        // Legacy hearth glow strictly for rooms with an actual hearth firebox (never fires on uncalibrated candle halls)
        float slowOctave = 0.55 * sin(smoothT * 2.1) + 0.45 * sin(smoothT * 4.7 + 1.3);
        float warmPulse = 1.0 + slowOctave * 0.055 * u.hearthFire;
        float2 glowCenter = u.fireGlowParams.xy;
        float glowRadius = max(0.12, u.fireGlowParams.z);
        float glowDist = length((uv - glowCenter) / float2(glowRadius, glowRadius * 1.15));
        float fireFalloff = exp(-glowDist * glowDist * 1.55);
        col *= mix(float3(1.0), float3(warmPulse, 1.0 + (warmPulse - 1.0) * 0.65, 1.0 + (warmPulse - 1.0) * 0.25), fireFalloff);
    }

    // 4. Live Carved Gothic Stone Fireplace Flames & Rising Buoyant Embers
    bool activeGothicHearth = (fx.hearthFireLive > 0.06);
    if (activeGothicHearth || (u.fireGlowParams.w > 0.5 && u.hearthFire > 0.06)) {
        float2 fbCenter = activeGothicHearth ? fx.hearthArchRect.xy : u.fireboxRect.xy;
        float2 fbHalf = max(activeGothicHearth ? fx.hearthArchRect.zw : u.fireboxRect.zw, float2(0.01));
        float fireAmt = activeGothicHearth ? fx.hearthFireLive : u.hearthFire;

        // Live organic firelight modulation & rising hot ember sparks over the real Mantaflow hearth fire
        if (activeGothicHearth) {
            float hearthBreath = 0.52 * sin(smoothT * 3.1) + 0.30 * sin(smoothT * 6.8 + 1.4) + 0.18 * sin(smoothT * 11.3 + 0.7);
            float hDist = length((uv - fbCenter) / float2(0.30, 0.24));
            float hFall = exp(-hDist * hDist * 1.75);
            col *= mix(float3(1.0), float3(1.0 + hearthBreath * 0.075 * fireAmt, 1.0 + hearthBreath * 0.048 * fireAmt, 1.0 + hearthBreath * 0.018 * fireAmt), hFall);
        }

        float2 fUV = (uv - fbCenter) / fbHalf;
        if (abs(fUV.x) < 1.05 && abs(fUV.y) < 1.05) {
            float boxMask = invSmoothstep(0.55, 1.02, abs(fUV.x)) * invSmoothstep(0.60, 1.02, abs(fUV.y));
            if (sg.fireFlagsAndToe.y > 0.5 && fireFlipbookTex.get_width() > 4) {
                // 24 fps 8x8 Mantaflow fire flipbook crossfade phase-locked to hearth light group!
                float fCont = sg.camForwardAndFireFrame.w;
                int f0 = int(floor(fCont)) & 63;
                int f1 = (f0 + 1) & 63;
                float fracF = fract(fCont);
                float2 localTile = clamp(fUV * 0.5 + 0.5, float2(0.01), float2(0.99));
                localTile.y = 1.0 - localTile.y;
                float2 uv0 = (float2(float(f0 & 7), float(f0 >> 3)) + localTile) / 8.0;
                float2 uv1 = (float2(float(f1 & 7), float(f1 >> 3)) + localTile) / 8.0;
                float3 flipCol = mix(fireFlipbookTex.sample(s, uv0).rgb, fireFlipbookTex.sample(s, uv1).rgb, fracF);
                col += flipCol * sg.fireFlagsAndToe.z * boxMask * fireAmt * 0.85;
            } else {
                // Subtle continuous turbulent shimmer strictly modulating the real Mantaflow flame luminance
                float sway = sin(smoothT * 4.2 + fUV.y * 4.0) * 0.10 * max(0.0, fUV.y + 0.5);
                float turb = valueNoise(float2((fUV.x + sway) * 5.2, (fUV.y + 0.5) * 5.6 - u.pad1 * 5.8)) - 0.5;
                float flameLum = dot(col, float3(0.299, 0.587, 0.114));
                float fireHot = smoothstep(0.14, 0.55, flameLum);
                col *= (1.0 + float3(0.22, 0.14, 0.05) * turb * boxMask * fireHot * fireAmt);
            }
        }
        // 6 delicate buoyant glowing ember sparks clipped strictly BELOW the stone firebox lintel!
        float lintelTopY = fbCenter.y + fbHalf.y * 0.86;
        if (uv.y < lintelTopY) {
            float lintelFade = invSmoothstep(lintelTopY - fbHalf.y * 0.20, lintelTopY, uv.y);
            for (int e = 0; e < 6; ++e) {
                float ef = float(e);
                float rate = 0.14 + ef * 0.03;
                float phase = fract(u.pad1 * rate + ef * 0.31);
                float ex = fbCenter.x + (fract(sin(ef * 91.3) * 43758.5) - 0.5) * fbHalf.x * 0.85 + sin(phase * 6.283185 + ef * 1.7) * 0.008;
                float ey = fbCenter.y - fbHalf.y * 0.38 + phase * fbHalf.y * 1.22;
                float d = length((uv - float2(ex, ey)) * float2(1.0, u.resolution.y / max(1.0, u.resolution.x)));
                float spark = invSmoothstep(0.0005, 0.0020, d) * (1.0 - phase) * smoothstep(0.0, 0.12, phase) * lintelFade;
                col += float3(1.85, 0.78, 0.18) * spark * fireAmt * 0.78;
            }
        }
    }

    // 5. Real Exterior Weather STRICTLY Behind Diamond-Lead Gothic Glass (Zero Stone/Mullion Spill!)
    if (glassMask > 0.04) {
        // (a) 3-depth-plane wind-eddy winter snow — strictly gated on actual snowy precipitation!
        bool snowActive = (fx.galaxyCenterAndFlags.w > 0.5);
        if (snowActive) {
            float snowStrength = max(0.35, u.weatherIntensity);
            float snowSum = 0.0;
            for (int layer = 0; layer < 3; ++layer) {
                float lf = float(layer);
                float scale = 58.0 + lf * 36.0;
                float speed = 0.048 - lf * 0.011;
                float slant = 0.14 + lf * 0.04;
                float eddy = sin(uv.y * (14.0 + lf * 6.0) + smoothT * (0.7 + lf * 0.3) + lf * 2.1) * 0.012;
                float2 p = float2(uv.x * aspect + uv.y * slant + eddy, uv.y + u.pad1 * speed) * scale;
                float2 cell = floor(p);
                float2 local = fract(p) - 0.5;
                float rnd = hash21(cell + lf * 31.7);
                if (rnd > (0.935 - 0.035 * snowStrength)) {
                    float2 jitter = float2(hash21(cell + 11.3) - 0.5, hash21(cell + 27.9) - 0.5) * 0.55;
                    float rad = 0.18 - lf * 0.035;
                    float flake = invSmoothstep(rad * 0.35, rad, length(local - jitter));
                    snowSum += flake * (0.55 - lf * 0.14);
                }
            }
            // Grey-silver against bright daylight sky, crisp snow-white against twilight firs!
            float3 flakeCol = mix(float3(0.86, 0.91, 0.98), float3(0.72, 0.76, 0.82), wDay / wSum);
            col += flakeCol * clamp(snowSum, 0.0, 0.85) * glassMask * snowStrength * 0.55;
        }

        // (b) Diamond-pane rain beading & gravity rivulets strictly inside leaded panes
        if (u.weatherKind == 2 && u.weatherIntensity > 0.06) {
            float rainAmt = clamp(u.weatherIntensity, 0.0, 1.0);
            float2 paneGrid = float2(uv.x * aspect * 46.0, uv.y * 46.0 + u.pad1 * 0.55);
            float2 rc = floor(paneGrid);
            float2 rf = fract(paneGrid) - 0.5;
            float rSeed = hash21(rc + 4.2);
            if (rSeed > (0.86 - 0.08 * rainAmt)) {
                float dropY = sin(smoothT * 1.4 + rSeed * 19.0) * 0.12;
                float bead = invSmoothstep(0.05, 0.16, length(float2(rf.x * 1.3, rf.y - dropY)));
                float streak = invSmoothstep(0.02, 0.07, abs(rf.x)) * smoothstep(-0.4, 0.35, rf.y) * 0.35;
                col += float3(0.45, 0.58, 0.78) * (bead + streak) * glassMask * rainAmt * 0.42;
            }
        }

        // (c) Winter dog-breath condensation blooming on the cold Gothic pane & shrinking inward from edges via shared moisture field!
        float fieldGlassFog = moistureVal * glassMask * 0.42;
        if (fx.dogBreathPane.z > 0.01 || fieldGlassFog > 0.01) {
            float2 bDelta = (uv - fx.dogBreathPane.xy) * float2(aspect, 1.0);
            float bRad = 0.036 + 0.008 * fx.dogBreathPane.w;
            float oval = exp(-dot(bDelta / float2(bRad * 0.95, bRad * 1.25), bDelta / float2(bRad * 0.95, bRad * 1.25)) * 1.8);
            float mistNoise = 0.78 + 0.22 * valueNoise(uv * 36.0 + float2(0.0, -u.pad1 * 0.4));
            float analyticFog = oval * mistNoise * fx.dogBreathPane.z * glassMask * 0.26;
            float fogAlpha = clamp(max(analyticFog, fieldGlassFog), 0.0, 0.38);
            col = mix(col, float3(0.52, 0.58, 0.68), fogAlpha);
        }
    }

    // 5A. Weekly Cold-Day "Nose Print on the Looking Glass" — subtle front-glass breath halo & lingering damp nose print!
    if (fx.galaxyCenterAndFlags.z > 0.01) {
        float npOp = clamp(fx.galaxyCenterAndFlags.z, 0.0, 1.0);
        float2 npCenter = float2(0.50, 0.34);
        float2 dNP = (uv - npCenter) * float2(aspect, 1.0);
        // Subtle front-glass breath halo driven by shared evaporating moisture field
        float haloFog = clamp(moistureVal * exp(-dot(dNP / 0.14, dNP / 0.14)) * 0.30, 0.0, 0.32);
        col = mix(col, float3(0.56, 0.60, 0.66), haloFog);
        // Delicate twin-nostril + leather-pad canine nose print silhouette lingering ~60 s as it evaporates
        float padShape = exp(-dot(dNP / float2(0.020, 0.014), dNP / float2(0.020, 0.014)) * 2.2);
        float nL = exp(-dot((dNP - float2(-0.007, 0.002)) / float2(0.0045, 0.0055), (dNP - float2(-0.007, 0.002)) / float2(0.0045, 0.0055)) * 2.8);
        float nR = exp(-dot((dNP - float2( 0.007, 0.002)) / float2(0.0045, 0.0055), (dNP - float2( 0.007, 0.002)) / float2(0.0045, 0.0055)) * 2.8);
        float printMask = clamp((padShape * 0.55 + (nL + nR) * 0.65) * npOp * 0.28, 0.0, 0.28);
        col = mix(col, col * 0.86 + float3(0.14, 0.15, 0.17), printMask);
    }

    // 5B. Night-Only Real-Sky Sidereal Milky Way & Catalogue Gaussian-PSF Stars inside the Real Stone Vault Dome
    // Anchored to tonight's Local Sidereal Time across both orientations, eroded 2 px behind stone ribs & bosses!
    float galaxyPeak = sg.eqFromHorizCol0.w;
    float galaxyActive = (sg.eqFromHorizCol2.w > 0.5) ? max(galaxyPeak, fx.vaultGoldGlint * 0.055) : (fx.vaultGoldGlint * 0.055);
    if (vaultMask > 0.02 && galaxyActive > 0.002) {
        // 2-pixel erosion keeps the cosmos strictly between ribs & behind bosses/chandelier,
        // while `ribRim` gives a whisper-subtle 2.5% cool celestial catchlight along the carved stone rib edges!
        float2 pxStep = float2(2.0, 2.0) / max(u.resolution, float2(1.0));
        float vL = maskGlassOakVault.sample(s, texUV - float2(pxStep.x, 0.0)).b;
        float vR = maskGlassOakVault.sample(s, texUV + float2(pxStep.x, 0.0)).b;
        float vU = maskGlassOakVault.sample(s, texUV - float2(0.0, pxStep.y)).b;
        float vD = maskGlassOakVault.sample(s, texUV + float2(0.0, pxStep.y)).b;
        float erodedVault = min(vaultMask, min(min(vL, vR), min(vU, vD)));
        float ribRim = clamp(vaultMask - erodedVault, 0.0, 1.0);

        // Reconstruct world-space ray from camera basis + screen NDC, then rotate into J2000 Equatorial (tonight's sky!)
        float2 ndc = uv * 2.0 - 1.0;
        float3 worldRay = normalize(
            sg.camForwardAndFireFrame.xyz
            + sg.camRightAndTanX.xyz * (ndc.x * sg.camRightAndTanX.w)
            + sg.camUpAndTanY.xyz * (ndc.y * sg.camUpAndTanY.w)
        );
        // Hall +X = East, +Y = North, +Z = Up -> apply EQ<-Horiz orthogonal LST matrix
        float3 eqDir = normalize(
            sg.eqFromHorizCol0.xyz * worldRay.x
            + sg.eqFromHorizCol1.xyz * worldRay.y
            + sg.eqFromHorizCol2.xyz * worldRay.z
        );

        float3 skyContrib = float3(0.0);
        if (sg.eqFromHorizCol2.w > 0.5 && milkyWayEquirect.get_width() > 4) {
            float ra = atan2(eqDir.y, eqDir.x);
            float uEq = fract((ra / 6.2831853) + 1.0);
            float vEq = clamp(0.5 - asin(clamp(eqDir.z, -1.0, 1.0)) / 3.14159265, 0.002, 0.998);
            float3 mw = milkyWayEquirect.sample(equirectS, float2(uEq, vEq)).rgb;
            skyContrib += mw * 1.15;
        }

        // Real J2000 bright catalogue stars rendered as smooth anti-aliased Gaussian PSFs (zero dead-pixel dots!)
        int sCount = min(56, int(stars[0].rgbAndStarCount.w + 0.5));
        const float invTwoSigma2 = 1.0 / (2.0 * 0.0028 * 0.0028);
        for (int i = 0; i < sCount; ++i) {
            StarGPU st = stars[i];
            float cosAng = dot(eqDir, st.eqDirAndFlux.xyz);
            if (cosAng > 0.99975) {
                float ang2 = max(0.0, 2.0 * (1.0 - cosAng));
                float psf = exp(-ang2 * invTwoSigma2);
                float tw = 0.88 + 0.12 * sin(smoothT * 1.3 + float(i) * 2.17);
                skyContrib += st.rgbAndStarCount.xyz * st.eqDirAndFlux.w * psf * tw * 1.85;
            }
        }

        // Strict Round-2 museum restraint: cap peak vault cosmos <= 6% white luminance + subtle 2.5% cool rib rim
        float3 clampedSky = min(skyContrib * galaxyActive, float3(0.06));
        col += clampedSky * erodedVault;
        col += float3(0.42, 0.56, 0.88) * ribRim * galaxyActive * 0.42;
    }

    // 6. Rare Summer-Dusk Fireflies (1-2 Warm 2400K Lantern-Gold Fireflies, Depth-Occluded behind Foreground Furniture!)
    if (fx.summerFirefliesWeight > 0.05 && roomDepthM > 2.4) {
        float fireflyDepthVis = smoothstep(2.4, 3.2, roomDepthM);
        for (int f = 0; f < 2; ++f) {
            float ff = float(f);
            // Slow organic 5-8 cm/s figure-eight meander over the right oak floor & hearthstone
            float fxU = 0.62 + ff * 0.14 + 0.075 * sin(smoothT * (0.2 + ff * 0.1) + ff * 2.4) + 0.03 * cos(smoothT * 0.4 + ff);
            float fxV = 0.34 + ff * 0.11 + 0.055 * cos(smoothT * (0.2 + ff * 0.1) + ff * 1.7) + 0.02 * sin(smoothT * 0.4);
            // Natural bioluminescent pulse: 0.3s rise, 0.6s hold, 2-5s dark
            float pCycle = fract(u.pad1 * (0.20 + ff * 0.05) + ff * 0.47);
            float pulse = smoothstep(0.05, 0.12, pCycle) * invSmoothstep(0.24, 0.36, pCycle);
            if (pulse > 0.01) {
                float d = length((uv - float2(fxU, fxV)) * float2(aspect, 1.0));
                float core = invSmoothstep(0.0007, 0.0022, d);
                float halo = exp(-d * d / 0.000045);
                float3 warmGold = float3(1.45, 0.96, 0.28);
                col += warmGold * (core * 0.95 + halo * 0.22) * pulse * fx.summerFirefliesWeight * fireflyDepthVis;
                // Faint oak floor reflection directly below the firefly
                if (oakSheenMask > 0.08 && uv.y < fxV) {
                    float dRefl = length((uv - float2(fxU, max(0.05, fxV - 0.14))) * float2(aspect * 0.9, 0.45));
                    col += warmGold * exp(-dRefl * dRefl / 0.00012) * oakSheenMask * pulse * fx.summerFirefliesWeight * fireflyDepthVis * 0.09;
                }
            }
        }
    }

    // 7. IPS LCD Night Toe (>= 12/255 sRGB), film-level grain, gentle vignette, sRGB encode + dither
    float vig = invSmoothstep(0.56, 1.32, length((uv - 0.5) * float2(1.18, 1.04)));
    col *= mix(0.84, 1.0, vig);

    // Ambient 6500 K -> 4800 K white-point slew so the 24/7 LCD never glares blue-white in a dark room.
    col *= sg.displayWhitePoint.xyz;

    float nightToe = sg.fireFlagsAndToe.w * (wNight / wSum);
    col = max(col, float3(nightToe * 1.0, nightToe * 0.88, nightToe * 0.78));

    float2 paperUV = (uv * u.resolution) / 512.0;
    float paperHeight = paperTexture.sample(tileS, paperUV).r;
    col *= mix(1.0 - u.grainStrength * 0.65, 1.0 + u.grainStrength * 0.50, paperHeight);

    float3 encoded = linearToSRGB(clamp(col, 0.0, 1.0));
    float dither = (hash21(uv * u.resolution) - 0.5) * (1.0 / 255.0);
    return float4(clamp(encoded + dither, 0.0, 1.0), 1.0);
}
