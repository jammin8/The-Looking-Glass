#include <metal_stdlib>
using namespace metal;

struct RoomUniforms {
    float2 resolution;
    float2 fireAnchorUV;
    float2 candleLAnchorUV;
    float2 candleRAnchorUV;
    float2 owlAnchorUV;
    float2 windowCenterUV;
    float2 heroDogCenterUV;
    float2 heroDogSizeUV;
    float4 passPeaks;
    float4 fireboxRect;
    float4 fireGlowParams;
    float4 windowRect;
    float2 cloudAndWind;
    float dogPoseBlend;
    float timeSeconds;
    float fireFlicker;
    float windowSun;
    float exteriorSky;
    float hearthFire;
    float candlelight;
    float moonlight;
    float weatherIntensity;
    int weatherKind;
    float spectralIntensity;
    float grainStrength;
    float blackFloor;
    int roomStyle;
    float owlVisibility;
    float dogBreathAmount;
    float dogAttention;
    float dogBlinkAmount;
    int hasHeroDogSprite;
    float oilFinish;
    float pad1;
    float dogEarMotion;
};

struct RoamUniforms {
    float2 footUV;
    float2 spriteSizeUV;
    float2 lightmapUV;
    float2 castShadowDirUV;
    float4 warmIrradiance;
    float4 coolIrradiance;
    float daybedPatchWeight;
    float spriteWeight;
    float dogDepthM;
    float depthMinM;
    float depthMaxM;
    float elevationM;
    float poseCrossfade;
    float flipX;
    int isActive;
    float skipDepthOcc;
    float stridePhase;
    int hasSpatialProbes;
    float supportElevationM;
    float depthBiasM;
    float padRoam0;
    float padRoam1;
    float4 contactMotion;
    float4 eyeCenters;
    float4 surfaceMotion;
    int paintedCoat;
    float bodyPressure;
    float4 pawX;
    float4 pawY;
    float4 pressure;
    float2 shadowExtent;
};

struct CandleEmitterGPU {
    float2 uv;
    float radiusUV;
    float intensity;
    float flicker;
    int groupId;
    float litWeight;
    float lean;
};

struct LivingHallFXUniforms {
    float4 passage;
    float4 groupFlicker;
    float4 hearthArchRect;
    float4 dogBreathPane;
    float4 reflZoneCenterX;
    float4 reflZoneWidthX;
    float4 galaxyCenterAndFlags;
    float seasonOverlayAlpha;
    float hearthFireLive;
    float summerFirefliesWeight;
    float vaultGoldGlint;
    int emitterCount;
    int hasGlassOakMask;
    int hasSeasonOverlay;
    float hearthPulse;
};

struct SiderealGalaxyUniforms {
    float4 eqFromHorizCol0;
    float4 eqFromHorizCol1;
    float4 eqFromHorizCol2;
    float4 camRightAndTanX;
    float4 camUpAndTanY;
    float4 camForwardAndFireFrame;
    float4 lightGroupGains0;
    float4 lightGroupExposures0;
    float4 keyTintAndYuleGain;
    float4 fireFlagsAndToe;
    float4 displayWhitePoint;
    float4 solarPath;
    float4 interiorSource;
    float4 windowDrift;
};

struct StarGPU {
    float4 eqDirAndFlux;
    float4 rgbAndStarCount;
};

struct StrokeCardInstance {
    float2 center;
    float2 size;
    float angle;
    float depth;
    float fireResponse;
    float windowResponse;
    float4 baseColor;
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

inline float3 spectralLight(float2 uv, constant RoomUniforms& u) {
    if (u.spectralIntensity > 0.001) {
        float2 wispCenter = float2(0.66 + 0.05 * sin(u.timeSeconds * 0.4), 0.58 + 0.03 * cos(u.timeSeconds * 0.5));
        float wisp = exp(-length((uv - wispCenter) * float2(3.5, 2.8))) * u.spectralIntensity;
        float shimmer = 0.72 + 0.28 * valueNoise(uv * 22.0 + float2(u.timeSeconds * 0.4, -u.timeSeconds * 0.3));
        float3 apparitionCol = mix(float3(0.212, 0.651, 0.462), float3(1.00, 0.745, 0.254), smoothstep(0.2, 0.85, wisp * shimmer));
        return apparitionCol * wisp * shimmer * 0.85;
    }
    return float3(0.0);
}

inline float4 displayColor(float3 color, float2 pixel) {
    float3 linearColor = saturate(color);
    float dither = (hash21(pixel)-.5) / 255.0;
    float3 step = max(float3(.0774),2.20*sqrt(linearColor));
    return float4(saturate(linearColor+step*dither),1);
}

inline float windowArchMask(float2 uv) {
    float2 p = float2((uv.x - 0.700) / 0.099, (uv.y - 0.528) / 0.386);
    if (p.y < 0.0 || abs(p.x) > 1.0) return 0.0;
    if (p.y < 0.72) return 1.0;
    float archY = (p.y - 0.72) / 0.28;
    float halfWidth = sqrt(max(0.0, 1.0 - archY * archY));
    return (abs(p.x) <= halfWidth) ? 1.0 : 0.0;
}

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

    float3 sunLin = sunTex * u.passPeaks.x;
    float3 skyLin = skyTex * u.passPeaks.y;
    float3 candleLin = candleTex * u.passPeaks.w;

    float3 sunColor = mix(float3(1.594, 0.879, 0.338), float3(1.102, 0.979, 0.891), clamp(u.windowSun, 0.0, 1.0));
    float3 skyColor = mix(float3(0.696, 0.956, 2.260), float3(0.858, 0.988, 1.512), clamp(u.exteriorSky, 0.0, 1.0));
    float3 moonColor = float3(0.769, 1.015, 1.538);
    float3 candleColor = float3(2.05, 0.74, 0.14);

    float3 slowLit = sunLin * sunColor * (u.windowSun * 1.15)
                   + skyLin * skyColor * (max(0.18, u.exteriorSky) * 0.95)
                   + skyLin * moonColor * (u.moonlight * 0.48)
                   + candleLin * candleColor * (u.candlelight * 0.92);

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
    float alpha = invSmoothstep(0.72, 0.95, ellipse) * in.baseColor.a;
    if (alpha < 0.12) discard_fragment();

    float3 fireLight = float3(1.35, 0.62, 0.18) * (u.hearthFire * (0.86 + 0.14 * u.fireFlicker));
    float3 coolLight = float3(0.40, 0.58, 0.86) * (u.exteriorSky * 0.72 + u.moonlight * 0.85);
    float3 ambient = float3(0.32, 0.29, 0.27) * (0.45 + 0.55 * u.exteriorSky);

    float band = floor(clamp((in.fireResponse * 0.6 + in.windowResponse * 0.4) * 3.0, 0.0, 2.99)) / 2.0;
    float3 lit = in.baseColor.rgb * (ambient + (fireLight * in.fireResponse + coolLight * in.windowResponse) * (0.65 + 0.45 * band));

    return float4(lit * alpha, alpha);
}

inline float3 oilGlaze(float3 color, float4 canvas, float2 pixel, float amount) {
    if (amount <= 0.0) return color;
    float2 inward = 1.0 - 2.0 * float2(uint2(pixel) & uint2(1));
    float2 paint = inward * (0.09 + 0.30 * canvas.gb);
    float3 softened = color + dfdx(color) * paint.x + dfdy(color) * paint.y;
    float3 base = max(softened, float3(0.0));
    float relief = canvas.a - 0.5;
    float light = dot(base, float3(0.2126, 0.7152, 0.0722));
    float3 pigment = mix(float3(light), base, 1.095) * float3(1.045, 0.994, 0.934);
    float3 scumble = (sqrt(base) - base) * float3(0.085, 0.066, 0.064);
    float3 painted = pigment + scumble + relief * (0.21 * base + 0.008);
    return mix(color, max(painted, float3(0.0)), amount);
}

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
    float4 canvas = paperTexture.sample(tileS, in.uv * u.resolution / 512.0);
    float2 uv = in.uv;
    float2 texUV = float2(uv.x, 1.0 - uv.y);

    float3 col = slowRoomCache.sample(s, texUV).rgb;
    float flicker = 0.86 + 0.14 * u.fireFlicker;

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

    if (u.candlelight > 0.05) {
        float cFlick = 0.93 + 0.07 * sin(u.timeSeconds * 5.2);
        float halo = (exp(-length((uv - u.candleLAnchorUV) * 18.0)) + exp(-length((uv - u.candleRAnchorUV) * 18.0))) * u.candlelight * cFlick;
        col += float3(1.15, 0.68, 0.22) * halo * 0.52;
    }

    if (u.windowSun > 0.10) {
        float2 toWin = uv - u.windowCenterUV;
        float along = dot(toWin, float2(-0.62, -0.78));
        float across = dot(toWin, float2(0.78, -0.62));
        if (along > -0.08 && along < 0.75) {
            float beamWidth = 0.16 + max(0.0, along) * 0.22;
            float shafts = 0.55 + 0.45 * sin(across * 46.0 + 0.6);
            float beamMask = invSmoothstep(0.02, beamWidth, abs(across)) * smoothstep(-0.06, 0.08, along) * invSmoothstep(0.15, 0.75, along);
            float3 beamCol = mix(float3(1.35, 0.84, 0.40), float3(1.08, 0.98, 0.84), clamp(u.windowSun, 0.0, 1.0));
            col += beamCol * beamMask * shafts * u.windowSun * 0.07;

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

    if (u.hasHeroDogSprite == 1 && heroDogTex.get_width() > 4) {
        float2 localD = (uv - u.heroDogCenterUV) / max(u.heroDogSizeUV, float2(0.001)) + 0.5;
        float2 shP = (localD - float2(0.50, 0.18)) / float2(0.40, 0.14);
        float contactShadow = exp(-dot(shP, shP) * 1.65);
        float3 roomUnderDog = col;
        col *= (1.0 - 0.58 * contactShadow);

        if (localD.x > 0.0 && localD.x < 1.0 && localD.y > 0.0 && localD.y < 1.0) {
            float2 animUV = float2(localD.x, clamp(1.0 - localD.y, 0.0, 1.0));
            float4 dogRGBA = heroDogTex.sample(s, animUV);
            if (u.dogBlinkAmount > 0.01 && heroDogBlinkTex.get_width() > 4) {
                float4 blinkRGBA = heroDogBlinkTex.sample(s, animUV);
                dogRGBA = mix(dogRGBA, blinkRGBA, clamp(u.dogBlinkAmount, 0.0, 1.0));
            }
            if (dogRGBA.a > 0.01) {
                float3 dogAlbedo = clamp(dogRGBA.rgb, float3(0.018), float3(0.78));

                float fireSide = invSmoothstep(0.12, 0.88, localD.x);
                float winSide = smoothstep(0.12, 0.88, localD.x);
                float seatAO = smoothstep(0.06, 0.28, localD.y);
                float3 roomBase = float3(0.78, 0.76, 0.74) * (0.48 + 0.52 * max(u.exteriorSky, u.hearthFire * 0.85));
                float3 warmWrap = float3(0.32, 0.13, 0.03) * (u.hearthFire * flicker) * (0.35 + 0.65 * fireSide);
                float3 coolWrap = float3(0.12, 0.16, 0.25) * (u.exteriorSky * 0.65 + u.moonlight * 0.85) * (0.30 + 0.70 * winSide);
                float3 sunWrap = float3(0.24, 0.19, 0.12) * (u.windowSun * 0.55) * winSide;
                float3 lightMult = clamp(roomBase + warmWrap + coolWrap + sunWrap, float3(0.22), float3(1.18));
                float3 relitDog = dogAlbedo * lightMult * mix(0.66, 1.0, seatAO);
                relitDog += roomUnderDog * 0.18 * (1.0 - seatAO);

                float2 pxStep = float2(3.0 / max(1.0, float(heroDogTex.get_width())), 3.0 / max(1.0, float(heroDogTex.get_height())));
                float aMin = min(
                    min(heroDogTex.sample(s, animUV + float2(pxStep.x, 0)).a, heroDogTex.sample(s, animUV - float2(pxStep.x, 0)).a),
                    min(heroDogTex.sample(s, animUV + float2(0, pxStep.y)).a, heroDogTex.sample(s, animUV - float2(0, pxStep.y)).a)
                );
                float rimFactor = clamp(dogRGBA.a - aMin, 0.0, 1.0);
                relitDog = mix(relitDog, roomUnderDog, rimFactor * 0.20);

                float chairNest = smoothstep(0.02, 0.10, localD.y);
                col = mix(col, relitDog, dogRGBA.a * chairNest);
            }
        }
    }

    float4 dogSample = dogLayer.sample(s, texUV);
    if (isfinite(dogSample.a) && dogSample.a > 0.001) {
        float3 safeDogRGB = select(float3(0.0), dogSample.rgb, isfinite(dogSample.rgb));
        col = col * (1.0 - clamp(dogSample.a, 0.0, 1.0)) + safeDogRGB;
    }

    col += spectralLight(uv, u);
    float vig = invSmoothstep(0.44, 1.22, length((uv - 0.5) * float2(1.22, 1.04)));
    col *= mix(0.72, 1.0, vig);
    float lumP3 = dot(col, float3(0.2290, 0.6917, 0.0793));
    float lumT = (lumP3 * (1.0 + lumP3 / 16.0)) / (1.0 + lumP3);
    col = col * (lumT / max(lumP3, 1e-5));
    col = mix(col, float3(lumT), 0.45 * smoothstep(0.80, 1.40, lumP3));
    float3 inkFloor = float3(u.blackFloor, u.blackFloor * 0.85, u.blackFloor * 0.78);
    col = inkFloor + (1.0 - inkFloor) * clamp(col, 0.0, 1.0);

    col = oilGlaze(col, canvas, in.position.xy, u.oilFinish);
    float paperHeight = canvas.r;
    col *= mix(1.0 - u.grainStrength, 1.0 + u.grainStrength * 0.75, paperHeight);

    return displayColor(col,in.position.xy);
}

inline float4 sampleDogPose(texture2d<float> pose, sampler filtering, float2 coord, float height) {
    float4 center = pose.sample(filtering, coord);
    if (height >= 0.29) return center;
    float2 offset = float2(0.0, 3.5 / float(pose.get_height()));
    float4 above = pose.sample(filtering, coord - offset);
    float4 below = pose.sample(filtering, coord + offset);
    float coverage = above.a + below.a + 2.0 * center.a;
    float3 premultiplied = above.rgb * above.a + below.rgb * below.a + 2.0 * center.rgb * center.a;
    float4 softened = float4(premultiplied / max(coverage, 0.001), coverage * 0.25);
    return mix(center, softened, invSmoothstep(0.18, 0.29, height));
}

constant bool supportsGuest [[function_constant(0)]];

inline bool dogCoversPixel(float2 uv, constant RoamUniforms& r) {
    if (r.isActive == 0 || r.spriteWeight <= 0.005) return false;
    float2 relative = uv - r.footUV;
    float2 delta = abs(relative);
    bool shadow = all(abs(relative - float2(r.surfaceMotion.x, r.contactMotion.w)) <= r.shadowExtent);
    return shadow || all(delta <= r.spriteSizeUV * float2(.6,1.02));
}

inline float3 compositeDog(float3 col, float2 uv, float2 texUV, float roomDepthM, float3 patchTodTint, float stormCover,
    float breath, constant RoamUniforms& r, constant LivingHallFXUniforms& fx,
    texture2d<float> sceneFloorMask, texture2d<float> sceneLightmap,
    texture2d<float> roamingDogA, texture2d<float> roamingDogB) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    constexpr sampler dogS(filter::linear, mip_filter::linear, address::clamp_to_edge);
    if (roamingDogA.get_width() > 4) {
        float effectiveDogDepth = max(r.depthMinM, r.dogDepthM - r.depthBiasM);
        float rawDepthVis = smoothstep(effectiveDogDepth - 0.24, effectiveDogDepth - 0.06, roomDepthM);
        float depthVis = mix(rawDepthVis, 1.0, clamp(r.skipDepthOcc, 0.0, 1.0));


        float3 localHallLight = (sceneLightmap.get_width() > 4)
            ? sceneLightmap.sample(s, r.lightmapUV).rgb
            : float3(0.45, 0.30, 0.21);
        float3 spatialRel = clamp(localHallLight / float3(0.46, 0.31, 0.21), float3(0.62, 0.68, 0.65), float3(1.22, 1.16, 1.65));
        float3 hallCalibrated = float3(1.06, 0.85, 0.69) * mix(float3(1.0), spatialRel, 0.48);
        float depthShade = mix(1.0, 0.80, smoothstep(3.5, 11.0, r.dogDepthM));
        float3 dogTint = hallCalibrated * depthShade * mix(patchTodTint, float3(1.0, 0.83, 0.67), 0.28);

        if (!supportsGuest || r.hasSpatialProbes == 2) {
            dogTint = mix(float3(1.0), spatialRel, 0.26) * patchTodTint * depthShade;
        }
        const float kGroundOffset = r.flipX < -0.5 ? 0.20 : 0.0808;
        float2 sizeUV = max(r.spriteSizeUV, float2(0.012));
        float cushion = saturate(r.surfaceMotion.y);
        float seatDepth = r.flipX < -0.5 && r.paintedCoat != 0 ? 0.019 * r.surfaceMotion.y + 0.015 * r.bodyPressure : 0.056 * r.surfaceMotion.y;
        float2 contact = r.footUV - float2(0.0, seatDepth * sizeUV.y);
        float2 quadBottomLeft = contact - sizeUV * float2(0.5, kGroundOffset);

        float heightAboveSurface = max(0.0, r.elevationM - r.supportElevationM);
        float hopFade = invSmoothstep(0.0, 0.36, heightAboveSurface);
        contact += float2(r.surfaceMotion.x, r.contactMotion.w);
        float shadowSpread = 1.0 + heightAboveSurface * 0.8;
        float shadowOcc = mix(smoothstep(effectiveDogDepth - 0.28, effectiveDogDepth + 0.08, roomDepthM), 1.0, clamp(r.skipDepthOcc, 0.0, 1.0));
        float strideBob = 0.88 + 0.12 * cos(r.stridePhase * 12.56637);
        float2 pawDelta = (uv - contact) / sizeUV - r.contactMotion.xy;
        float tightShadow = 0.0;
        if (hopFade > 0.0 && abs(pawDelta.y) < 0.10 && abs(pawDelta.x) < 0.52) {
            float pawU = 0.5 + (r.flipX > 0.5 ? -pawDelta.x : pawDelta.x);
            float2 sole = float2(pawU, 1.0 - kGroundOffset - 0.019);
            float center = roamingDogA.sample(s, sole).a;
            float edges = roamingDogA.sample(s, sole + float2(0.026, 0.0)).a
                        + roamingDogA.sample(s, sole - float2(0.026, 0.0)).a;
            float pressure = (center * 2.0 + edges) * 0.25;
            float distance = (pawDelta.y + 0.003) / mix(0.018, 0.029, cushion);
            tightShadow = exp(-distance * distance) * pressure * 0.84 * strideBob * hopFade * r.spriteWeight;
        }
        float2 shadowSize = sizeUV;
        if (r.flipX < -0.5) shadowSize *= mix(1.0,0.64,cushion);
        float2 softD = (uv - contact) / (shadowSize * shadowSpread * mix(float2(0.45, 0.072), float2(0.60, 0.105), cushion));
        float softShadow = exp(-dot(softD, softD) * 1.4) * 0.42 * mix(0.24, 1.0, hopFade) * r.spriteWeight;
        float castShadow = 0.0;
        if (r.hasSpatialProbes != 0) {
            float2 castCenter = contact + r.castShadowDirUV * 0.52;
            float2 castD = (uv - castCenter) / float2(max(sizeUV.x * 0.48, abs(r.castShadowDirUV.x) * 0.85), max(sizeUV.y * 0.055, abs(r.castShadowDirUV.y) * 0.90));
            float strength = r.hasSpatialProbes == 2 ? r.warmIrradiance.w : 1.0;
            castShadow = exp(-dot(castD, castD) * 1.65) * 0.48 * hopFade * r.spriteWeight * strength;
        }
        float ambientShadow = max(softShadow, castShadow);
        float combinedShadow = min(0.88, ambientShadow + (1.0 - ambientShadow) * tightShadow) * shadowOcc;
        col *= mix(float3(1.0), float3(0.09, 0.062, 0.046), combinedShadow);

        float floorReflFade = invSmoothstep(0.0, 0.32, r.elevationM);
        float2 reflectionRoot = r.footUV + r.contactMotion.xy * sizeUV;
        bool canReflect = floorReflFade > 0.05 && uv.y < reflectionRoot.y && uv.y > reflectionRoot.y - sizeUV.y * 0.78 && abs(uv.x - r.footUV.x) < sizeUV.x * 0.59;
        float oakMask = canReflect ? sceneFloorMask.sample(s, texUV).r : 0.0;
        if (oakMask > 0.06) {
            float belowFoot = reflectionRoot.y - uv.y;
            float reflHeight = sizeUV.y * 0.78;
            if (belowFoot < reflHeight) {
                float reflNorm = belowFoot / max(0.001, reflHeight);
                float reflV = (1.0 - kGroundOffset) - reflNorm * (1.0 - kGroundOffset);
                float plantedReflection = invSmoothstep(kGroundOffset + 0.012, 0.29, 1.0 - reflV);
                float reflU = (uv.x - quadBottomLeft.x) / sizeUV.x - r.contactMotion.x * plantedReflection;
                reflV += r.contactMotion.z * smoothstep(kGroundOffset, 0.42, 1.0 - reflV);
                if (reflU > 0.0 && reflU < 1.0 && reflV > 0.0 && reflV < 1.0) {
                    float sampleU = (r.flipX > 0.5) ? (1.0 - reflU) : reflU;
                    float plankBreak = 0.80 + 0.20 * sin(uv.y * 380.0 + valueNoise(uv * 32.0) * 5.0);
                    float blurDv = 0.014;
                    float blurDu = 0.008;
                    float4 r0 = roamingDogA.sample(dogS, float2(sampleU, reflV));
                    float4 r1 = roamingDogA.sample(dogS, float2(clamp(sampleU - blurDu, 0.0, 1.0), clamp(reflV - blurDv, 0.0, 1.0)));
                    float4 r2 = roamingDogA.sample(dogS, float2(clamp(sampleU + blurDu, 0.0, 1.0), clamp(reflV + blurDv, 0.0, 1.0)));
                    float4 rSample = (r0 * 0.5 + r1 * 0.25 + r2 * 0.25);
                    if (supportsGuest && r.poseCrossfade > 0.005 && roamingDogB.get_width() > 4) {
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

        float2 sUV = (uv - quadBottomLeft) / sizeUV;
        float planted = invSmoothstep(kGroundOffset + 0.012, 0.29, sUV.y);
        sUV -= r.contactMotion.xy * planted;
        sUV.y -= r.contactMotion.z * smoothstep(kGroundOffset, 0.42, sUV.y);
        if (sUV.x > 0.0 && sUV.x < 1.0 && sUV.y > 0.0 && sUV.y < 1.0) {
            float breathZone = smoothstep(0.28, 0.58, sUV.y) * invSmoothstep(0.62, 0.90, sUV.y) * smoothstep(0.22, 0.45, sUV.x) * invSmoothstep(0.55, 0.80, sUV.x);
            float breathOffsetV = breath * 0.008 * clamp(r.padRoam0, 0.0, 1.0) * breathZone;
            float sampleU = (r.flipX > 0.5) ? (1.0 - sUV.x) : sUV.x;
            float sampleV = clamp(1.0 - sUV.y + breathOffsetV, 0.001, 0.999);
            if (supportsGuest && r.eyeCenters.x > 0.0 && any(r.surfaceMotion.zw != float2(0.0))) {
                float2 headUV = float2(sampleU, sampleV);
                float2 neck = (headUV - float2(0.728, 0.444)) / float2(0.273, 0.315);
                float lift = invSmoothstep(0.38, 1.0, dot(neck, neck));
                sampleV += 0.014 * r.surfaceMotion.z * lift;
                float side = r.surfaceMotion.w < 0.0 ? -1.0 : 1.0;
                float2 pivot = float2(side < 0.0 ? 0.616 : 0.830, 0.412);
                float2 arm = headUV - pivot;
                float earWeight = invSmoothstep(-0.10, 0.015, arm.y) * smoothstep(0.035, 0.098, side * (sampleU - 0.72));
                float angle = r.surfaceMotion.w * earWeight * 0.095;
                sampleU += angle * arm.y;
                sampleV -= angle * arm.x;
            }
            float4 dogA = sampleDogPose(roamingDogA, dogS, float2(sampleU, sampleV), sUV.y);
            float4 dogSample = dogA;
            if (supportsGuest && r.poseCrossfade > 0.005 && roamingDogB.get_width() > 4) {
                float4 dogB = sampleDogPose(roamingDogB, dogS, float2(sampleU, sampleV), sUV.y);
                float blend = saturate(r.poseCrossfade);
                if (r.paintedCoat != 0) {
                    float2 eye = sampleU < 0.727 ? r.eyeCenters.xy : r.eyeCenters.zw;
                    float2 lid = (float2(sampleU, sampleV) - eye) / float2(0.036, 0.027);
                    blend *= invSmoothstep(0.43, 1.0, dot(lid, lid));
                }
                dogSample = mix(dogA, dogB, blend);
            }
            float finalAlpha = dogSample.a * depthVis * r.spriteWeight;
            if (cushion > 0.01 && sUV.y < 0.25 && dogSample.a < 0.995) {
                float2 furUV = float2(sampleU, sampleV);
                float nearEdge = roamingDogA.sample(s, furUV - float2(0.0, 0.012)).a;
                float farEdge = roamingDogA.sample(s, furUV - float2(0.0, 0.034)).a;
                float seam = (nearEdge * 0.36 + farEdge * 0.19) * invSmoothstep(0.16, 0.25, sUV.y);
                col *= 1.0 - seam * cushion * shadowOcc * r.spriteWeight;
            }
            if (finalAlpha > 0.004) {
                float3 dogLin = pow(max(dogSample.rgb, float3(0.0)), float3(0.91));
                if (r.paintedCoat != 0) {
                    float value = dot(dogLin, float3(0.2126, 0.7152, 0.0722));
                    dogLin = mix(dogLin, float3(value), 0.05) * float3(0.83, 0.97, 1.13);
                }
                float shadowDetail = smoothstep(0.30, 0.53, sUV.y) * invSmoothstep(0.015, 0.16, dot(dogLin, float3(0.2126, 0.7152, 0.0722)));
                dogLin += 0.145 * shadowDetail * sqrt(dogLin);
                float bodyGrad = mix(0.74, 1.08, smoothstep(kGroundOffset, 0.72, sUV.y));
                float footAO = mix(0.64, 1.0, smoothstep(kGroundOffset, kGroundOffset + 0.14, sUV.y));
                float3 litDog = dogLin * dogTint * bodyGrad * footAO;
                float bouncedLight = cushion * shadowDetail * smoothstep(0.015, 0.85, dogSample.a);
                litDog += float3(0.007, 0.005, 0.004) * bouncedLight;
                if (!supportsGuest || r.hasSpatialProbes == 2) {
                    float3 incident = mix(r.warmIrradiance.rgb, r.coolIrradiance.rgb, smoothstep(0.15,0.85,sUV.x));
                    float exposure = smoothstep(kGroundOffset,0.56,sUV.y);
                    litDog += incident * exposure * (0.34*dogLin + 0.073*sqrt(dogLin));
                    float peak = max(litDog.r,max(litDog.g,litDog.b));
                    float highlight = max(0.0,peak-.63);
                    litDog *= (peak-highlight+highlight/(1.0+2.7*highlight))/max(peak,.0001);
                } else if (r.hasSpatialProbes != 0) {
                    float rimDir = r.coolIrradiance.w;
                    float warmSide = (rimDir >= 0.0) ? smoothstep(0.32, 0.92, sUV.x) : invSmoothstep(0.08, 0.68, sUV.x);
                    float coolSide = 1.0 - warmSide;
                    float upperRim = smoothstep(0.28, 0.85, sUV.y);
                    float fireFlick = 1.0 + fx.hearthPulse * fx.hearthFireLive * 0.13 * r.warmIrradiance.w;
                    float3 warmRim = r.warmIrradiance.rgb * warmSide * (0.40 + 0.60 * upperRim) * fireFlick * 0.42;
                    float3 coolRim = r.coolIrradiance.rgb * coolSide * (0.45 + 0.55 * upperRim) * 0.55;
                    litDog *= 0.97 + warmRim + coolRim;
                    litDog += sqrt(dogLin) * warmRim * 0.18;
                    if (sUV.y > 0.22 && cushion < 0.01) {
                        float facing = r.flipX > 0.5 ? -1.0 : 1.0;
                        float2 towardLight = float2(facing * rimDir * 0.012, -0.011);
                        float2 furUV = float2(sampleU, sampleV);
                        float exposed = 1.0 - roamingDogA.sample(s, furUV + towardLight).a;
                        float skylit = 1.0 - roamingDogA.sample(s, furUV + float2(-towardLight.x, -0.007)).a;
                        float3 grazing = exposed * warmRim + skylit * coolRim;
                        litDog += grazing * (0.05 + 0.52 * sqrt(dogLin)) * smoothstep(0.22, 0.42, sUV.y);
                    }
                }
                if (supportsGuest && r.eyeCenters.x > 0.0 && r.poseCrossfade < 0.96) {
                    float2 eye = sampleU < 0.727 ? r.eyeCenters.xy : r.eyeCenters.zw;
                    float2 local = (float2(sampleU, sampleV) - eye) * 1024.0;
                    float2 iris = local / float2(12.0, 7.5);
                    float2 glint = (local - float2(-3.0, -1.8)) / float2(4.1, 2.7);
                    float openness = invSmoothstep(0.02, 0.85, r.poseCrossfade);
                    float hearth = fx.hearthFireLive * (1.0 + 0.16 * fx.hearthPulse);
                    float3 bounce = float3(0.040, 0.020, 0.009) * exp(-dot(iris, iris)) * (0.75 + 0.45 * hearth);
                    float highlight = exp(-dot(glint, glint));
                    float3 reflection = mix(float3(0.046, 0.058, 0.076), float3(0.132, 0.101, 0.067), saturate(hearth));
                    litDog += (bounce + reflection * highlight) * openness * patchTodTint * (r.paintedCoat != 0 ? 0.24 : 1.0);
                }
                if (stormCover > 0.0) {
                    float cool = max(0.0,litDog.b-max(litDog.r,litDog.g)*1.06);
                    litDog += float3(.15,.04,-.7)*cool*stormCover;
                    float value = dot(litDog,float3(.26,.64,.10));
                    float sunlit = smoothstep(.025,.19,litDog.r-litDog.b)*smoothstep(.035,.21,value);
                    float3 diffuse = mix(litDog,float3(value),.56)*float3(.87,.93,1.02);
                    litDog = mix(litDog,diffuse,stormCover*sunlit);
                }
                col = mix(col, litDog, clamp(finalAlpha, 0.0, 1.0));
            }
        }
    }

    return col;
}



inline float paintedFrame(float2 w, int room, bool portrait) {
    float x = w.x, y = w.y;
    float distance;
    if (room == 2) {
        float left = portrait ? .19 : .186;
        float right = portrait ? .85 : .87;
        float jamb = portrait ? .44 : .45;
        float latch = portrait ? .70 : .72;
        float lintel = portrait ? .325-.235*x : .196-.207*x;
        float casement = max(abs(x-latch)-.021,lintel-y);
        distance = min(abs(x-jamb)-.052,casement);
        if (x < jamb) {
            float upper = portrait ? .266+.204*x : .236+.213*x;
            float lower = portrait ? .645+.058*x : .62+.053*x;
            distance = min(distance,min(abs(x-left)-.014,min(abs(y-upper),abs(y-lower))-.012));
        } else if (x > latch) {
            float upper = portrait ? .307+.18*(1.0-x) : .247+.16*(1.0-x);
            float middle = portrait ? .52+.15*(1.0-x) : .486+.095*(1.0-x);
            float lower = portrait ? .736+.077*(1.0-x) : .721+.053*(1.0-x);
            float glazing = min(abs(x-right)-.012,min(abs(y-upper),min(abs(y-middle),abs(y-lower)))-.009);
            distance = min(distance,max(glazing,lintel-y));
            distance = min(distance,abs(y-lintel)-.012);
        }
    } else if (room == 0 && !portrait) {
        distance = min(abs(x-.5)-.052,abs(y-(.242-.07*x))-.006);
        float peak = x < .5 ? .25 : .775;
        distance = min(distance,y-.20*powr(abs(x-peak)*4.0,1.7));
    } else {
        float left = room == 0 ? .245 : (room == 1 ? (portrait ? .292 : .23) : (portrait ? .352 : .366));
        float right = room == 0 ? .662 : (room == 1 ? (portrait ? .698 : .626) : (portrait ? .693 : .728));
        float width = room == 0 ? .039 : (room == 1 ? .027 : .019);
        distance = min(abs(x-left),abs(x-right))-width;
        if (room == 0) {
            distance = min(distance,min(abs(y-(.628-.042*x))-.009,abs(y-(.78-.03*x))-.004));
        }
        if (room == 3) {
            float peak = x < left ? .145 : (x < right ? .535 : .89);
            float apex = x < left ? .223 : (x < right ? .25 : .303);
            float arch = apex + .11*powr(abs(x-peak)*5.5,1.65);
            distance = min(distance,abs(y-arch)-.010);
        }
    }
    return invSmoothstep(-.003,.009,distance);
}

fragment float4 indirectLight(FullscreenVertexOut in [[stage_in]],
        texture2d<float> key [[texture(0)]], texture2d<float> fire [[texture(1)]],
        texture2d<float> candles [[texture(2)]], constant float4 &weights [[buffer(0)]],
        constant float &candle [[buffer(1)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 uv = float2(in.uv.x,1.0-in.uv.y);
    float3 radiance = key.sample(s,uv).rgb * weights.xyz + fire.sample(s,uv).rgb * weights.w;
    return float4(saturate(radiance + candles.sample(s,uv).rgb * candle),1);
}

struct PaintedVertex {
    float4 position [[position]];
    float2 uv;
    float4 illumination;
    float3 falloff;
};

vertex PaintedVertex paintedRoomVertex(uint id [[vertex_id]], uint row [[instance_id]],
        constant RoomUniforms& u [[buffer(0)]], constant SiderealGalaxyUniforms& sg [[buffer(1)]],
        constant uint &cells [[buffer(2)]], constant LivingHallFXUniforms& fx [[buffer(3)]]) {
    float2 uv = float2(float(id >> 1),float(row + (id & 1u))) / float(cells);
    PaintedVertex out;
    out.position = float4(uv * 2.0 - 1.0,0,1);
    out.uv = uv;
    float daylight = clamp(u.windowSun * 0.65 + u.exteriorSky * 0.55, 0.0, 1.0);
    float nightness = clamp(1.0 - daylight * 1.45, 0.0, 1.0);
    float duskPeak = clamp(1.0 - abs(daylight - 0.42) * 2.2, 0.0, 1.0);

    float wDay = smoothstep(0.35, 0.88, daylight);
    float wNight = smoothstep(0.45, 0.95, nightness);
    float wDusk = max(0.08, duskPeak * (1.0 - 0.45 * wDay) * (1.0 - 0.45 * wNight));
    float wSum = max(0.001, wDay + wDusk + wNight);

    float cloud = saturate(u.cloudAndWind.x);
    float3 skyWash = mix(float3(1.0), float3(0.64, 0.78, 0.98), cloud);
    float3 night = u.roomStyle == 1 || u.roomStyle == 2 ? float3(0.125, 0.17, 0.34) : float3(0.49, 0.46, 0.63);
    float3 patchTodTint = (wDay * float3(1.12, 1.14, 1.18) + wDusk + wNight * night) * skyWash / wSum;
    float4 path = sg.solarPath;
    float4 source = sg.interiorSource;
    float2 fromWindow = uv - u.windowRect.xy;
    float run = fromWindow.x + (0.5-u.windowRect.x + path.x*.35) * fromWindow.y;
    float distanceFromPane = abs(run) + 0.18*abs(fromWindow.y);
    float sunPool = invSmoothstep(.04,.54,distanceFromPane) * path.z;
    float3 warmth = mix(float3(1.0,.57,.31),float3(1,.95,.87),path.y);
    float sweep = saturate(.5 + run / max(.14,2.0*u.windowRect.z) + .08*sg.windowDrift.w);
    float passage = (sg.windowDrift.z*sweep+sg.windowDrift.y)*sweep+sg.windowDrift.x;
    float3 windowLight = sunPool * warmth * .37 + path.w * float3(.062,.10,.18);
    windowLight *= 1.0 + mix(.063,.17,daylight)*passage;
    patchTodTint *= 1.0 + passage*saturate(1.12-1.83*distanceFromPane)*(.043*daylight+.024*path.w);
    float2 lampDelta = (uv-source.xy) * float2(u.resolution.x/u.resolution.y,1.0) / max(.01,source.w);
    float lamp = source.z * exp(-dot(lampDelta,lampDelta)*1.7);
    patchTodTint += windowLight + float3(1,.52,.23)*lamp*.62;
    out.illumination = float4(patchTodTint,lamp);
    float vignette = invSmoothstep(.56,1.32,length((uv-.5)*float2(1.18,1.04)));
    float radius = max(.12,u.fireGlowParams.z);
    float2 fireDistance = (uv-u.fireGlowParams.xy)/float2(radius,radius*1.15);
    float2 hearthDistance = (uv-fx.hearthArchRect.xy)/float2(.30,.24);
    out.falloff = float3(mix(.84,1.0,vignette), exp(-dot(fireDistance,fireDistance)*1.55),
                         exp(-dot(hearthDistance,hearthDistance)*1.75));
    return out;
}

fragment float4 roomOilPaintingFragment(
    PaintedVertex in [[stage_in]],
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
    texture2d<float> guestA [[texture(22)]],
    texture2d<float> guestB [[texture(23)]],
    texture2d<float> exterior [[texture(24)]],
    constant uint2* candleTiles [[buffer(7)]],
    constant uint2* starTiles [[buffer(8)]],
    constant RoamUniforms& guest [[buffer(6)]],
    constant RoomUniforms& u [[buffer(0)]],
    constant RoamUniforms& r [[buffer(1)]],
    constant LivingHallFXUniforms& fx [[buffer(2)]],
    const device CandleEmitterGPU* emitters [[buffer(3)]],
    constant SiderealGalaxyUniforms& sg [[buffer(4)]],
    const device StarGPU* stars [[buffer(5)]]
) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    constexpr sampler tileS(filter::linear, address::repeat);
    constexpr sampler equirectS(filter::linear, s_address::repeat, t_address::clamp_to_edge);
    float2 uv = in.uv;
    float2 texUV = float2(uv.x, 1.0 - uv.y);

    float daylight = clamp(u.windowSun * 0.65 + u.exteriorSky * 0.55, 0.0, 1.0);
    float nightness = clamp(1.0 - daylight * 1.45, 0.0, 1.0);
    float duskPeak = clamp(1.0 - abs(daylight - 0.42) * 2.2, 0.0, 1.0);

    float wDay = smoothstep(0.35, 0.88, daylight);
    float wNight = smoothstep(0.45, 0.95, nightness);
    float wDusk = max(0.08, duskPeak * (1.0 - 0.45 * wDay) * (1.0 - 0.45 * wNight));
    float wSum = max(0.001, wDay + wDusk + wNight);

    float3 col;
    float stormCover = 0.0;
    float3 patchTodTint = (float3(1.06, 1.08, 1.14) * wDay + float3(1.0, 1.0, 1.0) * wDusk + float3(0.36, 0.32, 0.36) * wNight) / wSum;
    bool impasto = !supportsGuest || sg.displayWhitePoint.w > 0.5;
    if (impasto) {
        float2 fabric = texUV;
        float foldLight = 1.0;
        if (r.flipX < -0.5 && r.paintedCoat != 0 && r.padRoam1 > .001) {
            float2 span = max(float2(.001),r.spriteSizeUV);
            float2 bed = (uv-u.fireAnchorUV)/span;
            if (abs(bed.y) < .24 && abs(bed.x) < .87) {
                float sink = .019*r.surfaceMotion.y + .015*r.bodyPressure;
                float2 belly = (bed + float2(.021,.033)) / float2(.316,.102);
                float hollow = saturate(1.0-dot(belly,belly));
                float depth = .034 * r.bodyPressure * hollow * hollow;
                float4 dx = (uv.x-r.pawX) / (.128*span.x);
                float4 dy = ((uv.y-r.pawY)/span.y+sink+.012*r.pressure)/.079;
                float4 edge = saturate(1.0-dx*dx-dy*dy);
                float4 force = r.pressure*edge*edge;
                float4 pad = r.pressure*saturate(1.0-3.4225*dx*dx-12.25*dy*dy);
                float pressure = max(max(force.x,force.y),max(force.z,force.w));
                float contactShade = max(max(pad.x,pad.y),max(pad.z,pad.w));
                float roll = dot(force,dy);
                fabric.y -= span.y * (depth + .029 * pressure);
                foldLight += .61 * clamp(roll,-.5,.5) - .13*pressure - .31*contactShade - 3.5*depth;
            }
        }
        float3 ground = plateDusk.sample(s, fabric).rgb * foldLight;
        float cloud = saturate(u.cloudAndWind.x);
        float4 path = sg.solarPath;
        float4 source = sg.interiorSource;
        patchTodTint = in.illumination.xyz;
        float lamp = in.illumination.w;
        float3 wash = patchTodTint;
        float warmStroke = saturate(ground.r-ground.b);
        if (u.roomStyle == 1 || u.roomStyle == 2) {
            if (u.roomStyle == 2 && cloud > .25) {
                float cover = smoothstep(.25,.91,cloud)*(1.0-path.z);
                float brightness = dot(ground,float3(.28,.62,.10));
                float3 diffuse = mix(ground,float3(brightness),.32)*float3(.92,.96,1.01);
                diffuse = (diffuse+.022)/(1.0+2.8*brightness);
                ground = mix(ground,diffuse,cover);
                stormCover = cover * daylight;
                patchTodTint *= mix(float3(1.0),float3(.49,.54,.59),cover);
            }
            float reflected = saturate(1.0 - path.z - lamp);
            wash *= 1.0 - warmStroke * reflected * .59;
            float dusk = wNight/wSum;
            ground = mix(ground,float3(dot(ground,float3(.3,.54,.16))),dusk*.67*(1.0-lamp));
            wash += float3(.52,.28,.09) * lamp;
        } else {
            float2 hearth = (uv-source.xy)/max(u.fireboxRect.zw,float2(.01));
            float darken = invSmoothstep(.5,1.55,length(hearth))*invSmoothstep(.02,.36,source.z);
            ground *= 1.0-darken*.945;
        }
        if (sg.fireFlagsAndToe.x > 1.5) {
            wash += .36 * lgSkyTex.sample(s,texUV).rgb;
        } else if (sg.fireFlagsAndToe.x > 0.5 && lgKeyTex.get_width() > 4) {
            float3 key = lgKeyTex.sample(s, texUV).rgb * sg.lightGroupGains0.y * sg.keyTintAndYuleGain.xyz;
            float3 amber = lgHearthTex.sample(s, texUV).rgb * sg.lightGroupGains0.z
                         + lgCandlesTex.sample(s, texUV).rgb * sg.lightGroupGains0.w;
            wash += 0.36 * saturate(key + amber);
        }
        col = ground * wash;
        if (u.roomStyle == 2) {
            float shade = invSmoothstep(.045,.30,dot(col,float3(.26,.64,.10)));
            float excess = max(0.0,col.b-max(col.r,col.g)*1.06);
            col += float3(.14,.045,-.72)*excess*shade;
        }
    } else if (sg.fireFlagsAndToe.x > 0.5 && lgSkyTex.get_width() > 4) {
        float3 linSky = lgSkyTex.sample(s, texUV).rgb * sg.lightGroupExposures0.x * sg.lightGroupGains0.x;
        float3 linKey = lgKeyTex.sample(s, texUV).rgb * sg.lightGroupExposures0.y * sg.lightGroupGains0.y * sg.keyTintAndYuleGain.xyz;
        float3 linHearth = sg.lightGroupGains0.z > 0.0 ? lgHearthTex.sample(s, texUV).rgb * sg.lightGroupExposures0.z * sg.lightGroupGains0.z : float3(0.0);
        float3 linCandles = lgCandlesTex.sample(s, texUV).rgb * sg.lightGroupExposures0.w * sg.lightGroupGains0.w;
        float3 linYule = sg.keyTintAndYuleGain.w > 0.0 ? lgYuleTex.sample(s, texUV).rgb * sg.keyTintAndYuleGain.w : float3(0.0);
        float3 hdr = linSky + linKey + linHearth + linCandles + linYule;
        col = hdr / (1.0 + hdr * 0.82);
    } else {
        float3 dayCol = plateDay.sample(s, texUV).rgb;
        float3 duskCol = plateDusk.sample(s, texUV).rgb;
        float3 nightCol = plateNight.sample(s, texUV).rgb;
        col = (dayCol * wDay + duskCol * wDusk + nightCol * wNight) / wSum;
    }

    if (fx.hasSeasonOverlay != 0 && fx.seasonOverlayAlpha > 0.005 && seasonOverlayTex.get_width() > 4) {
        float4 seasonS = seasonOverlayTex.sample(s, texUV);
        float sAlpha = seasonS.a * clamp(fx.seasonOverlayAlpha, 0.0, 1.0);
        if (sAlpha > 0.004) {
            col = mix(col, seasonS.rgb * patchTodTint, sAlpha);
        }
    }

    float3 hallMask = (fx.hasGlassOakMask != 0 && maskGlassOakVault.get_width() > 4)
        ? maskGlassOakVault.sample(s, texUV).rgb
        : float3(0.0);
    float glassMask = hallMask.r;
    if (impasto) {
        float2 pane = (uv - u.windowRect.xy) / max(u.windowRect.zw, float2(0.001));
        float crown = u.roomStyle == 2 ? 1.0 : 1.0 - 0.43 * pane.x * pane.x;
        float edge = max(abs(pane.x), max(-pane.y, pane.y + 1.0 - crown));
        glassMask = invSmoothstep(0.92, 1.0, edge);
        if (edge < 1.38 && (u.roomStyle == 0 || u.roomStyle == 3)) {
            if (u.roomStyle == 3) {
                float arch = smoothstep(.31,.65,pane.y+.43*pane.x*pane.x)*invSmoothstep(1.17,1.38,edge);
                float violet = max(0.0,min(col.r,col.b)-col.g);
                col += float3(-.46,.54,-.65)*violet*arch;
            }
            float blue = max(0.0,col.b-mix(col.r,col.g,.74));
            float rim = invSmoothstep(1.07,1.26,edge)*smoothstep(.003,.037,blue);
            col += float3(.139,.026,-.90)*(rim*blue);
        }
        if (glassMask > 0.0) {
            float pigment = max(col.b, col.g);
            if (u.cloudAndWind.y > 0.1) {
                float ripples = sin(pane.x * 5.0 + u.timeSeconds * 0.83 + sin(pane.y * 7.0 + u.timeSeconds * 0.5));
                col *= 1.0 + ripples * (0.12 * u.cloudAndWind.y * glassMask);
            }
            if (exterior.get_width() > 4) {
                float2 w = pane * float2(.5,-.5)+.5;
                float3 paint = plateDusk.sample(s,texUV).rgb;
                float lead = invSmoothstep(.009,.042,max(paint.b,paint.g));
                float wood = smoothstep(.05,.29,paint.r-paint.b)*invSmoothstep(.02,.15,paint.b);
                float clearance = (1.0-.90*lead)*(1.0-.82*wood);
                bool portrait = u.resolution.y > u.resolution.x;
                float rail = paintedFrame(w,u.roomStyle,portrait);
                if (u.roomStyle == 2) {
                    float gap = smoothstep(.49,.51,w.x)*invSmoothstep(portrait ? .668 : .69,portrait ? .685 : .71,w.x);
                    float belowBeam = smoothstep(.0,.035,w.y-(portrait ? .39*w.x-.188 : .28*w.x-.161));
                    clearance = mix(clearance,1.0,gap*belowBeam);
                } else if (u.roomStyle == 3 && w.y < .39) {
                    float tracery = smoothstep(.004,.033,paint.r-paint.g*.81)*invSmoothstep(.0,.08,paint.b-paint.r);
                    rail = max(rail,tracery);
                }
                float4 view = exterior.sample(s,w);
                float paneCoverage = clearance*(1.0-rail);
                glassMask *= mix(paneCoverage,1.0,view.a);
                float3 transmitted = view.rgb;
                float reflection = sg.interiorSource.z*(1.0-daylight)*(1.0-view.a);
                if (reflection > .001) {
                    float2 towardSource = (sg.interiorSource.xy-u.windowRect.xy)*float2(.92,.75);
                    float2 delta = (pane-towardSource)*float2(1.18,2.65);
                    float glancing = .018+.023*pane.x*pane.x;
                    float energy = reflection*glancing/(1.0+dot(delta,delta));
                    transmitted = mix(transmitted,float3(.78,.35,.105),energy);
                }
                col = mix(col,transmitted,glassMask*.96);
                glassMask *= 1.0-view.a;
            } else {
            glassMask *= smoothstep(0.004, 0.055, pigment);
            float3 skyLight = mix(float3(0.022, 0.047, 0.115), float3(1.05, 1.1, 1.24), daylight);
            col = mix(col, col * skyLight + skyLight * (0.035 + 0.075 * u.moonlight), glassMask);
            }
            if (u.weatherKind == 4) {
                float haze = 0.4 + 0.23 * sin(u.timeSeconds * 0.19 + pane.y * 3.0 + pane.x);
                col = mix(col, float3(0.50, 0.59, 0.68) * (0.19 + daylight), haze * glassMask * u.weatherIntensity);
            }
        }
    }
    float oakSheenMask = hallMask.g;
    float vaultMask = hallMask.b;
    bool needsMoisture = (fx.emitterCount > 0 && oakSheenMask > 0.05) || glassMask > 0.04 || fx.galaxyCenterAndFlags.z > 0.01;
    float moistureVal = (needsMoisture && moistureFieldTex.get_width() > 4) ? moistureFieldTex.sample(s, uv).r : 0.0;

    if (r.isActive != 0 && r.padRoam1 > 0.015 && r.daybedPatchWeight < 0.5) {
        float2 dentDelta = (uv - u.fireAnchorUV) / float2(0.068, 0.026);
        float distanceSquared = dot(dentDelta, dentDelta);
        if (distanceSquared < 5.0) {
            float dentHollow = exp(-distanceSquared * 2.2) * clamp(r.padRoam1, 0.0, 1.0);
            col *= mix(1.0, 0.78, dentHollow * 0.72);
        }
    }

    float daybedWeight = !supportsGuest ? 0.0 : (r.isActive != 0) ? clamp(r.daybedPatchWeight, 0.0, 1.0) : 1.0;
    bool hasAsleepPatch = (dogAsleepPatch.get_width() > 4);
    float sleepCrossfade = hasAsleepPatch ? clamp(u.dogPoseBlend, 0.0, 1.0) : 0.0;
    float awakeWeight = (1.0 - sleepCrossfade) * daybedWeight;
    float effectiveBlink = hasAsleepPatch ? clamp(u.dogBlinkAmount, 0.0, 1.0) : clamp(max(u.dogBlinkAmount, u.dogPoseBlend), 0.0, 1.0);

    if (dogAwakePatch.get_width() > 4) {
        if (awakeWeight > 0.005) {
            float2 patchUV = texUV;
            if (u.roomStyle == 3 && r.isActive != 0 && texUV.x > 0.68 && texUV.y > 0.68 && texUV.y < 0.81) {
                float2 pixel = texUV * float2(1536.0, 2048.0);
                float2 rib = (pixel - float2(1210.0, 1515.0)) / float2(95.0, 82.0);
                float2 head = (pixel - float2(1316.0, 1493.0)) / float2(76.0, 87.0);
                float2 ear = (pixel - float2(u.dogEarMotion < 0.0 ? 1266.0 : 1360.0, 1451.0)) / float2(32.0, 43.0);
                float lift = 2.1 * u.dogBreathAmount * invSmoothstep(0.0, 1.0, dot(rib, rib))
                           + 2.8 * u.dogAttention * invSmoothstep(0.0, 1.0, dot(head, head));
                patchUV.y += lift / 2048.0;
                patchUV.x += 2.4 * u.dogEarMotion * invSmoothstep(0.0, 1.0, dot(ear, ear)) / 1536.0;
            }
            float4 awakeS = dogAwakePatch.sample(s, patchUV);
            if (effectiveBlink > 0.005 && dogBlinkPatch.get_width() > 4) {
                float4 blinkS = dogBlinkPatch.sample(s, patchUV);
                awakeS = mix(awakeS, blinkS, effectiveBlink);
            }
            if (awakeS.a * awakeWeight > 0.005) {
                float3 litPatch = awakeS.rgb * patchTodTint;
                col = mix(col, litPatch, awakeS.a * awakeWeight);
            }
        }
    } else if (effectiveBlink > 0.005 && dogBlinkPatch.get_width() > 4 && awakeWeight > 0.01) {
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

    bool drawLead = dogCoversPixel(uv, r);
    bool drawGuest = supportsGuest && dogCoversPixel(uv, guest);
    float2 passageOffset = (uv - fx.passage.xy) * float2(u.resolution.x / u.resolution.y, 1.0);
    bool corridor = abs(fx.passage.z) > .001 && dot(passageOffset,passageOffset) < .0036;
    bool fireflyArea = fx.summerFirefliesWeight > 0.05 && uv.x > .43 && uv.x < .95 && uv.y < .58 && uv.y > .017;
    bool depthNeeded = oakSheenMask > 0.0 || corridor || fireflyArea
        || drawLead || drawGuest;
    float roomDepthM = (depthNeeded && sceneDepth16.get_width() > 4)
        ? mix(r.depthMinM, r.depthMaxM, sceneDepth16.sample(s, texUV).r)
        : 10.0;
    if (corridor && roomDepthM > 8.0) {
        float light = dot(passageOffset, passageOffset);
        float halo = exp(-light * 3800.0);
        float pin = exp(-light * 85000.0);
        col += float3(1.0, 0.48, 0.17) * max(fx.passage.z, 0.0) * (0.035 * halo + 0.32 * pin);
        col *= 1.0 - 0.24 * max(-fx.passage.z, 0.0) * halo;
    }
    col += float3(0.023, 0.032, 0.046) * fx.passage.w * glassMask;
    if (oakSheenMask > 0.0) {
        float distantOak = oakSheenMask * smoothstep(4.0, 7.0, roomDepthM);
        col /= 1.0 + distantOak * dot(col, float3(0.2126, 0.7152, 0.0722)) * 1.25;
    }
    float aspect = u.resolution.x / max(1.0, u.resolution.y);
    float smoothT = u.timeSeconds;
    if (fx.emitterCount > 0) {
        uint2 tile = uint2(clamp(uv * 16.0, 0.0, 15.0));
        uint2 remaining = candleTiles[tile.y * 16 + tile.x];
        while ((remaining.x | remaining.y) != 0u) {
            uint word = remaining.x != 0u ? 0u : 1u;
            uint bits = remaining[word];
            uint i = 32u * word + ctz(bits);
            remaining[word] = bits & (bits - 1u);
            CandleEmitterGPU em = emitters[i];
            if (em.litWeight < 0.02) continue;
            float2 dUV = uv - em.uv;
            float rad = max(0.006, em.radiusUV);
            if (abs(dUV.x) > rad * 1.8 / aspect + 0.0008 || abs(dUV.y) > rad * 2.4) continue;

            float osc = em.flicker;
            float leanX = em.lean * clamp((dUV.y + rad * 0.3) / rad, 0.0, 1.0);
            float2 offset = float2((dUV.x - leanX) * aspect, dUV.y * 0.85) / rad;
            float dist2 = dot(offset, offset);
            if (dist2 < 3.24) {
                float core = exp(-dist2 * 4.2);
                float halo = exp(-dist2 * 1.15);
                float gain = (0.04 + 0.095 * osc) * em.intensity * em.litWeight;
                col += float3(1.15, 0.78, 0.28) * core * max(0.0, gain) * 0.85;
                col *= (1.0 + halo * osc * 0.075 * em.litWeight);
            }
        }

        if (oakSheenMask > 0.05) {
            float4 distanceX = (float4(uv.x) - fx.reflZoneCenterX) / max(float4(0.05), fx.reflZoneWidthX);
            float4 response = exp(-distanceX * distanceX);
            float floorFlicker = 1.0 + dot((fx.groupFlicker - 1.0) * response, float4(1.15, 1.05, 0.90, 1.05));
            float wetOakBoost = 1.0 + moistureVal * 0.24 * oakSheenMask;
            col *= mix(float3(1.0), float3(floorFlicker, 1.0 + (floorFlicker - 1.0) * 0.72, 1.0 + (floorFlicker - 1.0) * 0.35) * wetOakBoost, oakSheenMask);
        }
    } else if (u.fireGlowParams.w > 0.5) {
        float slowOctave = 0.55 * sin(smoothT * 2.1) + 0.45 * sin(smoothT * 4.7 + 1.3);
        float warmPulse = 1.0 + slowOctave * 0.055 * u.hearthFire;
        float fireFalloff = in.falloff.y;
        col *= mix(float3(1.0), float3(warmPulse, 1.0 + (warmPulse - 1.0) * 0.65, 1.0 + (warmPulse - 1.0) * 0.25), fireFalloff);
    }

    bool activeGothicHearth = u.roomStyle == 3 && fx.hearthFireLive > 0.06;
    if (activeGothicHearth || (u.fireGlowParams.w > 0.5 && u.hearthFire > 0.06)) {
        float2 fbCenter = activeGothicHearth ? fx.hearthArchRect.xy : u.fireboxRect.xy;
        float2 fbHalf = max(activeGothicHearth ? fx.hearthArchRect.zw : u.fireboxRect.zw, float2(0.01));
        float fireAmt = activeGothicHearth ? fx.hearthFireLive : u.hearthFire;

        if (activeGothicHearth) {
            float hearthBreath = fx.hearthPulse;
            float hFall = in.falloff.z;
            col *= mix(float3(1.0), float3(1.0 + hearthBreath * 0.075 * fireAmt, 1.0 + hearthBreath * 0.048 * fireAmt, 1.0 + hearthBreath * 0.018 * fireAmt), hFall);
        }

        float2 fUV = (uv - fbCenter) / fbHalf;
        if (abs(fUV.x) < 1.05 && abs(fUV.y) < 1.05) {
            float boxMask = invSmoothstep(0.55, 1.02, abs(fUV.x)) * invSmoothstep(0.60, 1.02, abs(fUV.y));
            if (sg.fireFlagsAndToe.y > 0.5 && fireFlipbookTex.get_width() > 4) {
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
                float sway = sin(smoothT * 4.2 + fUV.y * 4.0) * 0.10 * max(0.0, fUV.y + 0.5);
                float turb = valueNoise(float2((fUV.x + sway) * 5.2, (fUV.y + 0.5) * 5.6 - u.pad1 * 5.8)) - 0.5;
                float flameLum = dot(col, float3(0.299, 0.587, 0.114));
                float fireHot = smoothstep(0.14, 0.55, flameLum);
                col *= (1.0 + float3(0.22, 0.14, 0.05) * turb * boxMask * fireHot * fireAmt);
            }
        }
        float lintelTopY = fbCenter.y + fbHalf.y * 0.86;
        float sparkWidth = 0.425 * fbHalf.x + 0.0101;
        float sparkBottom = fbCenter.y - 0.38 * fbHalf.y - 0.0021 * aspect;
        if (uv.y < lintelTopY && uv.y > sparkBottom && abs(uv.x - fbCenter.x) < sparkWidth) {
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

    if (glassMask > 0.04) {
        bool snowActive = (fx.galaxyCenterAndFlags.w > 0.5);
        if (snowActive) {
            float snowStrength = max(0.35, u.weatherIntensity);
            float snowSum = 0.0;
            for (int layer = 0; layer < 3; ++layer) {
                float lf = float(layer);
                float scale = 58.0 + lf * 36.0;
                float speed = 0.048 - lf * 0.011;
                float slant = 0.06 + 0.25 * u.cloudAndWind.y + lf * 0.04;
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
            float3 flakeCol = mix(float3(0.86, 0.91, 0.98), float3(0.72, 0.76, 0.82), wDay / wSum);
            col += flakeCol * clamp(snowSum, 0.0, 0.85) * glassMask * snowStrength * 0.55;
        }

        if (u.weatherKind == 2 && u.weatherIntensity > 0.06) {
            float rainAmt = clamp(u.weatherIntensity, 0.0, 1.0);
            float slant = u.cloudAndWind.y * 0.16;
            float2 paneGrid = float2((uv.x * aspect + uv.y * slant) * 46.0, uv.y * 46.0 + u.pad1 * (0.35 + rainAmt));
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

    if (fx.galaxyCenterAndFlags.z > 0.01) {
        float npOp = clamp(fx.galaxyCenterAndFlags.z, 0.0, 1.0);
        float2 npCenter = float2(0.50, 0.34);
        float2 dNP = (uv - npCenter) * float2(aspect, 1.0);
        float haloFog = clamp(moistureVal * exp(-dot(dNP / 0.14, dNP / 0.14)) * 0.30, 0.0, 0.32);
        col = mix(col, float3(0.56, 0.60, 0.66), haloFog);
        float padShape = exp(-dot(dNP / float2(0.020, 0.014), dNP / float2(0.020, 0.014)) * 2.2);
        float nL = exp(-dot((dNP - float2(-0.007, 0.002)) / float2(0.0045, 0.0055), (dNP - float2(-0.007, 0.002)) / float2(0.0045, 0.0055)) * 2.8);
        float nR = exp(-dot((dNP - float2( 0.007, 0.002)) / float2(0.0045, 0.0055), (dNP - float2( 0.007, 0.002)) / float2(0.0045, 0.0055)) * 2.8);
        float printMask = clamp((padShape * 0.55 + (nL + nR) * 0.65) * npOp * 0.28, 0.0, 0.28);
        col = mix(col, col * 0.86 + float3(0.14, 0.15, 0.17), printMask);
    }

    float galaxyPeak = sg.eqFromHorizCol0.w;
    float galaxyActive = (sg.eqFromHorizCol2.w > 0.5) ? max(galaxyPeak, fx.vaultGoldGlint * 0.055) : (fx.vaultGoldGlint * 0.055);
    if (vaultMask > 0.02 && galaxyActive > 0.002) {
        float2 pxStep = float2(2.0, 2.0) / max(u.resolution, float2(1.0));
        float vL = maskGlassOakVault.sample(s, texUV - float2(pxStep.x, 0.0)).b;
        float vR = maskGlassOakVault.sample(s, texUV + float2(pxStep.x, 0.0)).b;
        float vU = maskGlassOakVault.sample(s, texUV - float2(0.0, pxStep.y)).b;
        float vD = maskGlassOakVault.sample(s, texUV + float2(0.0, pxStep.y)).b;
        float erodedVault = min(vaultMask, min(min(vL, vR), min(vU, vD)));
        float ribRim = clamp(vaultMask - erodedVault, 0.0, 1.0);

        float2 ndc = uv * 2.0 - 1.0;
        float3 worldRay = normalize(
            sg.camForwardAndFireFrame.xyz
            + sg.camRightAndTanX.xyz * (ndc.x * sg.camRightAndTanX.w)
            + sg.camUpAndTanY.xyz * (ndc.y * sg.camUpAndTanY.w)
        );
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

        uint2 tile = uint2(clamp(uv * 16.0, 0.0, 15.0));
        uint2 remaining = starTiles[tile.y * 16 + tile.x];
        const float invTwoSigma2 = 1.0 / (2.0 * 0.0028 * 0.0028);
        while ((remaining.x | remaining.y) != 0u) {
            uint word = remaining.x != 0u ? 0u : 1u;
            uint bits = remaining[word];
            uint i = 32u * word + ctz(bits);
            remaining[word] = bits & (bits - 1u);
            StarGPU st = stars[i];
            float cosAng = dot(eqDir, st.eqDirAndFlux.xyz);
            if (cosAng > 0.99975) {
                float ang2 = max(0.0, 2.0 * (1.0 - cosAng));
                float psf = exp(-ang2 * invTwoSigma2);
                float tw = 0.88 + 0.12 * sin(smoothT * 1.3 + float(i) * 2.17);
                skyContrib += st.rgbAndStarCount.xyz * st.eqDirAndFlux.w * psf * tw * 1.85;
            }
        }

        float3 clampedSky = min(skyContrib * galaxyActive, float3(0.06));
        col += clampedSky * erodedVault;
        col += float3(0.42, 0.56, 0.88) * ribRim * galaxyActive * 0.42;
    }

    if (fireflyArea && roomDepthM > 2.4) {
        float fireflyDepthVis = smoothstep(2.4, 3.2, roomDepthM);
        for (int f = 0; f < 2; ++f) {
            float ff = float(f);
            float fxU = 0.62 + ff * 0.14 + 0.075 * sin(smoothT * (0.2 + ff * 0.1) + ff * 2.4) + 0.03 * cos(smoothT * 0.4 + ff);
            float fxV = 0.34 + ff * 0.11 + 0.055 * cos(smoothT * (0.2 + ff * 0.1) + ff * 1.7) + 0.02 * sin(smoothT * 0.4);
            float pCycle = fract(u.pad1 * (0.20 + ff * 0.05) + ff * 0.47);
            float pulse = smoothstep(0.05, 0.12, pCycle) * invSmoothstep(0.24, 0.36, pCycle);
            if (pulse > 0.01) {
                float d = length((uv - float2(fxU, fxV)) * float2(aspect, 1.0));
                float core = invSmoothstep(0.0007, 0.0022, d);
                float halo = exp(-d * d / 0.000045);
                float3 warmGold = float3(1.45, 0.96, 0.28);
                col += warmGold * (core * 0.95 + halo * 0.22) * pulse * fx.summerFirefliesWeight * fireflyDepthVis;
                if (oakSheenMask > 0.08 && uv.y < fxV) {
                    float dRefl = length((uv - float2(fxU, max(0.05, fxV - 0.14))) * float2(aspect * 0.9, 0.45));
                    col += warmGold * exp(-dRefl * dRefl / 0.00012) * oakSheenMask * pulse * fx.summerFirefliesWeight * fireflyDepthVis * 0.09;
                }
            }
        }
    }

    bool guestBehind = guest.dogDepthM >= r.dogDepthM;
    if (drawGuest && guestBehind) {
        col = compositeDog(col, uv, texUV, roomDepthM, patchTodTint, stormCover, 1.0, guest, fx, sceneFloorMask, sceneLightmap, guestA, guestB);
    }
    if (drawLead) {
        col = compositeDog(col, uv, texUV, roomDepthM, patchTodTint, stormCover, u.dogBreathAmount, r, fx, sceneFloorMask, sceneLightmap, roamingDogA, roamingDogB);
    }
    if (drawGuest && !guestBehind) {
        col = compositeDog(col, uv, texUV, roomDepthM, patchTodTint, stormCover, 1.0, guest, fx, sceneFloorMask, sceneLightmap, guestA, guestB);
    }

    col += spectralLight(uv, u);
    col *= in.falloff.x;
    col *= sg.displayWhitePoint.xyz;

    float nightToe = sg.fireFlagsAndToe.w * (wNight / wSum);
    col = max(col, float3(nightToe * 1.0, nightToe * 0.88, nightToe * 0.78));

    float4 canvas = paperTexture.sample(tileS, in.uv * u.resolution / 512.0);
    col = oilGlaze(col, canvas, in.position.xy, u.oilFinish);
    float paperHeight = canvas.r;
    col *= mix(1.0 - u.grainStrength * 0.65, 1.0 + u.grainStrength * 0.50, paperHeight);

    return displayColor(col,in.position.xy);
}

struct CanineSection {
    float4 center;
    float4 axis;
    float4 lateral;
    float4 mapping;
};

struct CanineVertex {
    float4 position [[position]];
    float2 uv;
    float3 normal;
    float3 portrait;
    float bindWeight;
    float material [[flat]];
    float tip;
    float3 secondBrush;
};

vertex CanineVertex canineVertex(uint id [[vertex_id]], uint strip [[instance_id]],
                                  constant CanineSection *rings [[buffer(0)]],
                                  constant float4x4 &transform [[buffer(1)]],
                                  constant float4 &frame [[buffer(2)]],
                                  constant float4 &face [[buffer(3)]],
                                  constant float4 &bind [[buffer(4)]],
                                  constant float2 &spine [[buffer(5)]]) {
    CanineSection ring = rings[strip * 2 + (id & 1)];
    float a = float(id >> 1) * 0.2617993878;
    float3 radius = ring.axis.xyz * cos(a) + ring.lateral.xyz * sin(a);
    float4 clip = transform * float4(ring.center.xyz + radius, 1.0);
    float2 local = (clip.xy / clip.w * 0.5 + 0.5 - frame.xy) / frame.zw;
    CanineVertex out;
    bool orthographic = transform[0].w == 0 && transform[1].w == 0 && transform[2].w == 0;
    float depth = orthographic ? clip.z : (clip.w - transform[3].w) * 0.44 + 0.5 * clip.w;
    out.position = float4((local * 2.0 - float2(0, 0.6)) * clip.w, depth, clip.w);
    out.uv = float2(ring.axis.w, ring.lateral.w) + cos(a) * ring.mapping.xy;
    float3 localPoint = ring.center.xyz + radius;
    float paint = ring.mapping.z;
    out.portrait = float3(0);
    if (paint < 0.0) {
        float3 d = localPoint - face.xyz;
        float2 forward = float2(cos(face.w),sin(face.w));
        float depth = (dot(d.xz,forward)-.055)*ring.mapping.w+.055;
        float side = dot(d.xz,float2(-forward.y,forward.x))*ring.mapping.w;
        float height = (d.y-.01)*ring.mapping.w+.01;
        float reach = depth*cos(bind.w) + height*sin(bind.w);
        height = height*cos(bind.w) - depth*sin(bind.w);
        float muzzle = smoothstep(.112,.166,reach);
        float2 faceUV = float2(.731-side*(1.11+.46*muzzle),.502-height*1.22+.059*muzzle);
        if (ring.center.w == 1 && reach > .15) faceUV = float2(.731-side*.74,.574-height*.65);
        if (ring.center.w == 2) faceUV = float2(.722-side*1.80,.511-height*1.51);
        float faceWeight = ring.center.w == 2 ? 1.0 : smoothstep(.005,.094,reach);
        float frontal = saturate(-paint-.001);
        float crown = smoothstep(.034,.084,height);
        float pigment = mix(frontal,1.0,max(crown,ring.center.w == 2 ? 1.0 : 0.0));
        float coatWeight = mix(faceWeight*pigment,1.0,bind.y);
        if (ring.center.w == 1 && reach > .15) coatWeight = .82;
        out.portrait = float3(faceUV,coatWeight);
    } else if (paint >= 2.0) {
        bool rear = ring.mapping.w < 0;
        float along = abs(ring.mapping.w) - .01;
        float2 origin = rear ? float2(.285,.591) : float2(.606,.698);
        float2 fiber = float2(.72*radius.x-.85*radius.z,-.61*radius.y+.38*radius.x);
        float stride = smoothstep(.30,.91,along);
        fiber.x += stride*(rear ? -.029 : .018);
        float2 brush = origin + float2(.047*along,along*(rear ? .275 : .169)) + fiber;
        out.portrait = float3(brush,mix(.58, .93,paint-2.0));
    } else if (paint > 0.0) {
        float x = dot(localPoint.xz,float2(.943,-.333));
        float y = localPoint.y-ring.mapping.w-.118*localPoint.z;
        float foot = invSmoothstep(.025,.104,y);
        float2 torso = float2(.5+x/.82,clamp(.919-y/.82-.057*foot,.482,.91));
        float bib = .644 + .63 * (torso.y-.482);
        torso.y = mix(torso.y,bib,smoothstep(.536,.616,torso.x));
        out.portrait = float3(torso,paint);
    }
    out.secondBrush = float3(0);
    bool upperLeg = paint >= 2.0;
    float join = upperLeg ? invSmoothstep(.085,.285,abs(ring.mapping.w)) : 1.0-saturate(paint);
    if (upperLeg || (paint >= 0 && ring.center.w == 0)) {
        float back = mix(spine.x,spine.y,smoothstep(-.21,.13,localPoint.x));
        float2 coatUV = float2(.5+localPoint.x*.91-.23*localPoint.z,.618+back-localPoint.y);
        out.uv = mix(out.uv,coatUV,join);
        float flank = smoothstep(-.35,-.27,localPoint.x)*invSmoothstep(.13,.21,localPoint.x);
        float2 spots = float2(.382+.88*localPoint.x-.24*localPoint.z,.628+.98*(back-localPoint.y));
        spots.y += .09*smoothstep(.46,.57,spots.x);
        float rump = invSmoothstep(-.32,-.20,localPoint.x);
        float2 hindUV = float2(.272-.94*localPoint.z,.639+.89*(spine.x-localPoint.y));
        float split = rump * (1.0-saturate(paint)) * (1.0-bind.y);
        if (upperLeg) {
            split = join * (1.0-bind.y);
            out.secondBrush = float3(mix(spots,hindUV,rump),split);
        } else {
            out.secondBrush = float3(hindUV,split);
        }
        float coverage = .86*max(flank,rump)*join;
        float3 movingCoat = float3(spots,coverage);
        if (upperLeg) {
            out.portrait.z = mix(out.portrait.z,coverage,join);
        } else {
            out.portrait = mix(movingCoat,out.portrait,saturate(paint));
        }
        radius = mix(radius,float3(localPoint.x*.067,localPoint.y-back,localPoint.z),join);
    }
    out.tip = ring.center.w == 5 ? ring.mapping.w : 0;
    if (ring.center.w == 5) {
        float2 tangentUV = float2(-ring.mapping.y,ring.mapping.x);
        out.uv += tangentUV * (.47*sin(a) + .15*sin(2.0*a));
    }
    out.bindWeight = bind.y;
    if (bind.y > 0) {
        float2 aligned = float2(.5,.9192) + local * float2(bind.x,-bind.x);
        aligned.y += bind.z * invSmoothstep(.51,.72,aligned.y);
        out.portrait.xy = mix(out.portrait.xy,aligned,bind.y);
        out.portrait.z = mix(out.portrait.z,1.0,bind.y);
    }
    out.normal = radius;
    out.material = ring.center.w;
    return out;
}

fragment float4 canineCoat(CanineVertex in [[stage_in]], texture2d<float> coat [[texture(0)]],
                           texture2d<float> portrait [[texture(1)]],
                           texture2d<float> closedEyes [[texture(2)]],
                           constant float &closure [[buffer(1)]],
                           constant int &painted [[buffer(0)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 mapped = painted != 0 ? in.uv * float2(1.017, 1.03) - float2(0.009, 0.052) : in.uv;
    float4 fur = coat.sample(s, mapped);
    float2 ivory = painted != 0 ? float2(0.32, 0.528) : float2(0.35, 0.645);
    float2 grain = 1.0-abs(fract(in.uv * 2.5)*2.0-1.0);
    float3 pale = coat.sample(s, ivory + grain * 0.029).rgb;
    float3 color = mix(pale, fur.rgb, fur.a);
    if (in.material > 4.5) {
        float3 dark = mix(float3(.039,.021,.063),color,.51);
        float edge = dot(color,float3(.25,.64,.11))-.32;
        color = mix(dark,mix(pale,color,.48),smoothstep(.42,.84,in.tip+.14*edge));
    } else if (in.material > 3.5) color = mix(pale, color, 0.23);
    else if (in.material > 2.5) color = float3(0.78, 0.63, 0.43);
    else if (in.material > 1.5) color = painted != 0 ? mix(float3(0.039, 0.021, 0.063), color, 0.36) : mix(float3(0.035, 0.032, 0.031), color, 0.22);
    else if (in.material > 0.5) color = float3(0.008, 0.006, 0.005);
    float3 n = in.normal * rsqrt(max(0.0000001, dot(in.normal, in.normal)));
    color *= 0.84 + 0.28 * n.y + 0.09 * n.x;
    if (painted == 2 && in.portrait.z > .001) {
        float4 detail = portrait.sample(s,in.portrait.xy);
        if (in.secondBrush.z > .001) {
            float4 other = portrait.sample(s,in.secondBrush.xy);
            detail = mix(detail,other,in.secondBrush.z);
        }
        if (detail.a < .43 * in.bindWeight) discard_fragment();
        if (closure > .001 && in.portrait.y < .5) {
            float2 eye = in.portrait.x < .73 ? float2(.669,.459) : float2(.793,.453);
            float2 q = (in.portrait.xy-eye)/float2(.039,.032);
            detail.rgb = mix(detail.rgb,closedEyes.sample(s,in.portrait.xy).rgb,closure*invSmoothstep(.42,1.0,dot(q,q)));
        }
        color = mix(color,detail.rgb,detail.a*in.portrait.z);
    }
    return float4(color,1);
}

struct SkinPoint {
    short2 xy;
    short2 zMaterial;
    char4 normal;
    uchar4 joints;
    uchar4 weights;
};

struct SkinVarying {
    float4 position [[position]];
    float3 rest;
    float3 normal;
    float material [[flat]];
    float contact;
};

vertex SkinVarying skinVertex(uint id [[vertex_id]], device const SkinPoint *points [[buffer(0)]],
        constant float4x4 &transform [[buffer(1)]], constant float4 &frame [[buffer(2)]],
        constant float4x4 *bones [[buffer(3)]], constant float2 &expression [[buffer(4)]],
        constant float4 *pads [[buffer(5)]]) {
    float blink = expression.x;
    SkinPoint point = points[id];
    float3 p = float3(float2(point.xy),float(point.zMaterial.x)) / 32768.0;
    float material = float(point.zMaterial.y);
    float4 w = float4(point.weights) / 255.0;
    uchar4 j = point.joints;
    float4x4 skin = bones[j.x]*w.x + bones[j.y]*w.y;
    if (point.weights.z != 0) skin += bones[j.z]*w.z + bones[j.w]*w.w;
    SkinVarying out;
    out.rest = p;
    out.material = material;
    if (material == 1 || (material == 3 && p.y > .61)) {
        p.y = mix(.639+(p.y-.639)*1.31,.6385,blink*.97);
        p.z *= 1.028;
        p.x += .0014;
        p.x -= blink*.0025;
    }
    float3 n = float3(point.normal.xyz) / 127.0;
    float3 x = skin[0].xyz, y = skin[1].xyz, z = skin[2].xyz;
    float3 areaNormal = cross(y,z)*n.x + cross(z,x)*n.y + cross(x,y)*n.z;
    float3 rotated = (skin * float4(n,0)).xyz;
    out.normal = dot(areaNormal,rotated) > .0001 ? areaNormal : rotated;
    float4 posed = skin * float4(p,1);
    float body = invSmoothstep(.49,.575,p.y);
    float underside = invSmoothstep(.34,.45,p.y)*smoothstep(.14,.26,p.y);
    float tuck = expression.y*body;
    posed.y -= tuck*(.002+.024*underside);
    posed.z *= 1.0+tuck*.105;
    posed.y = max(-.002,posed.y);
    out.contact = 0;
    if (p.y > .105 && p.y < .49 && material == 0) {
        uint side = p.z > 0 ? 2u : 0u;
        float3 rear = posed.xyz - pads[side].xyz;
        float3 front = posed.xyz - pads[side+1].xyz;
        float nearest = min(dot(rear,rear), dot(front,front));
        out.contact = smoothstep(.105,.17,p.y) * invSmoothstep(.0009,.009,nearest);
    }
    float4 clip = transform * posed;
    float2 local = (clip.xy / clip.w * .5 + .5 - frame.xy) / frame.zw;
    bool ortho = transform[0].w == 0 && transform[1].w == 0 && transform[2].w == 0;
    float depth = ortho ? clip.z : (clip.w - transform[3].w) * .44 + .5 * clip.w;
    out.position = float4((local*2.0-float2(0,.6))*clip.w,depth,clip.w);
    return out;
}

inline float furSpot(float2 local, float radius) {
    return 1.0-smoothstep(radius*.72,radius*1.19,length(local));
}

fragment float4 skinPigment(SkinVarying in [[stage_in]], constant float &blink [[buffer(1)]],
                            texture2d<float> portrait [[texture(1)]]) {
    constexpr sampler paint(filter::linear, address::clamp_to_edge);
    float3 p = in.rest;
    float3 n = in.normal * rsqrt(max(.000001,dot(in.normal,in.normal)));
    float side = abs(p.z);
    float2 brush = float2(p.x-.47*p.z,p.y+.24*p.x+.21*p.z);
    float stroke = valueNoise(brush*float2(117,264))-.5;
    float wash = valueNoise(brush*51.0)-.5;
    float edge = wash*.016+stroke*.008;
    float light = .79+.21*n.y+.085*n.x+.085*wash+.115*stroke;
    if (in.material == 1) {
        float2 eye = float2((side-.045)*.72,p.y-.639);
        float iris = smoothstep(.0033,.0052,length(eye))*invSmoothstep(.006,.009,length(eye));
        iris *= invSmoothstep(-.003,.005,eye.y);
        float3 amber = mix(float3(.006,.004,.004),float3(.179,.063,.016),iris);
        float glint = furSpot(eye-float2(.0019,.0021),.0015);
        return float4(amber*(1.0-.9*blink)+glint*(1.0-blink)*.57,1);
    }
    if (in.material > 1.5) {
        float shine = in.material == 2 ? .048*pow(saturate(n.y*.84+n.x*.53),6.0) : 0.0;
        return float4((in.material == 3 ? float3(.066,.044,.046) : float3(.012,.009,.014))*light+shine,1);
    }
    float saddle = .098-abs(p.x-.081+(p.y-.41)*.21)+edge;
    float ink = smoothstep(-.008,.008,saddle)*smoothstep(.303,.352,p.y+edge);
    float2 flank = (p.xy-float2(-.155,.411))*float2(.88,1.14);
    float patch = furSpot(flank,.074+edge);
    ink = max(ink,patch*smoothstep(-.02,.055,p.z));
    float rump = smoothstep(.199,.24,-p.x+edge)*smoothstep(.32,.39,p.y+edge);
    ink = max(ink,rump);
    if (p.x < -.31) ink = 1.0-smoothstep(.496,.542,p.y+edge);
    float hood = smoothstep(.529,.552,p.y+edge+(p.x-.31)*.25);
    float front = smoothstep(.325,.391,p.x);
    float blaze = .020+.014*smoothstep(.642,.691,p.y)+.040*(1.0-smoothstep(.592,.633,p.y));
    float white = front*(1.0-smoothstep(blaze-.004,blaze+.004,side+edge*.55));
    ink = max(ink,hood*(1.0-white));
    float2 cell = (p.y > .54 ? float2(p.z+.23*p.x,p.y-.46*p.x)*46.0 : brush*28.0);
    float2 seed = floor(cell);
    float2 offset = float2(hash21(seed),hash21(seed+17.3))*.56+.22;
    float speck = furSpot(fract(cell)-offset,.115+.18*hash21(seed+5.4));
    float density = p.y > .54 ? .53 : (p.y < .24 ? .47 : .36);
    float ticking = speck*smoothstep(1.0-density,1.0-density+.19,hash21(seed+8.6));
    ink = max(ink,ticking*.91);
    float3 ivory = float3(.86,.794,.684);
    float3 charcoal = float3(.032,.029,.044)+float3(.024,.026,.04)*saturate(n.y);
    float2 swatch = float2(p.x+.31*p.y-.58*p.z, p.y-.32*p.x+.36*p.z);
    swatch += float2(edge*.52, .006*stroke);
    float2 paleUV = float2(.286,.75) + swatch*float2(.239,-.298);
    float2 darkUV = float2(.465,.79) + swatch*float2(.19,-.385);
    paleUV = clamp(paleUV,float2(.157,.515),float2(.39,.806));
    darkUV = clamp(darkUV,float2(.431,.511),float2(.537,.782));
    float3 whitePaint = portrait.sample(paint,paleUV).rgb;
    float3 blackPaint = portrait.sample(paint,darkUV).rgb;
    float3 pigment = mix(mix(ivory,whitePaint,.66),mix(charcoal,blackPaint,.64),ink);
    float2 cheekUV = float2(.731-1.38*p.z,.458-1.50*(p.y-.64)+.71*max(0.0,p.x-.42));
    float cheek = smoothstep(.32,.40,p.x)*smoothstep(.51,.557,p.y);
    float2 orbit = (cheekUV-float2(p.z>0 ? .669 : .793,.457))/float2(.034,.024);
    cheek *= smoothstep(.95,1.5,length(orbit));
    cheek *= invSmoothstep(.453,.48,p.x);
    if (cheek > .001) {
        float4 facePaint = portrait.sample(paint,cheekUV);
        pigment = mix(pigment,facePaint.rgb,cheek*facePaint.a*.81);
    }
    if (p.y > .663) {
        float2 earUV = float2(.722-1.55*p.z,.412-1.28*(p.y-.67));
        float4 earPaint = portrait.sample(paint,earUV);
        pigment = mix(pigment,earPaint.rgb,earPaint.a*smoothstep(.663,.714,p.y)*.87);
    }
    float rim = smoothstep(.66,.75,p.y) * smoothstep(.3,.33,p.x);
    pigment += float3(.051,.018,.015)*rim;
    return float4(pigment*light*(1.0-.38*in.contact),1);
}
