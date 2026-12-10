#include <metal_stdlib>
using namespace metal;

// MARK: - Shared Uniforms (Metal 2.4 / Apple GPU Family 5 — A12 Bionic compatible)

struct RoomUniforms {
    float2 resolution;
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
    int roomStyle;        // 0 = Enchanted Stone Hearth, 1 = Sunlit Storybook Cottage
    float owlVisibility;  // 0.0...1.0 occasional snowy owl perched on exterior sill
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

// MARK: - Deterministic Hash & Noise Helpers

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

// Two-light pointed lancet window matching docs/art-bible.md §1.3 (x: 0.601...0.799, y: 0.528...0.914)
inline float windowArchMask(float2 uv) {
    float2 p = float2((uv.x - 0.700) / 0.099, (uv.y - 0.528) / 0.386);
    if (p.y < 0.0 || abs(p.x) > 1.0) return 0.0;
    if (p.y < 0.72) return 1.0;
    float archY = (p.y - 0.72) / 0.28;
    float halfWidth = sqrt(max(0.0, 1.0 - archY * archY));
    return (abs(p.x) <= halfWidth) ? 1.0 : 0.0;
}

// Diamond quarries above iron transom (y > 0.689), clear crown-glass owl casement below!
inline float leadedMullionMask(float2 uv) {
    float centerMullion = smoothstep(0.009, 0.004, abs(uv.x - 0.700));
    float transom = smoothstep(0.009, 0.004, abs(uv.y - 0.689));
    float lead = 0.0;
    if (uv.y > 0.689) {
        float2 w = (uv - float2(0.601, 0.689)) * float2(34.0, 26.0);
        float d1 = abs(fract((w.x + w.y) * 0.5) - 0.5);
        float d2 = abs(fract((w.x - w.y) * 0.5) - 0.5);
        lead = smoothstep(0.06, 0.032, min(d1, d2)) * 0.85;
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

// MARK: - Pass 1: Once-per-minute Slow-Light Linear Room Cache (RGBA16Float)

fragment float4 roomSlowLightFragment(
    FullscreenVertexOut in [[stage_in]],
    constant RoomUniforms& u [[buffer(0)]]
) {
    float2 uv = in.uv;
    bool isCottage = (u.roomStyle == 1);
    float stoneTex = fbm(uv * float2(18.0, 14.0));
    float brushTex = fbm(uv * float2(64.0, 48.0));

    // Room style palette:
    // 0 = Enchanted Stone Hearth (warm honey limestone + oak + crimson rug + cream sheepskin)
    // 1 = Sunlit Storybook Cottage (warm parchment plaster + honey oak + airy Velveteen warmth)
    float3 wallLo = isCottage ? float3(0.36, 0.31, 0.24) : float3(0.115, 0.098, 0.082);
    float3 wallHi = isCottage ? float3(0.56, 0.49, 0.39) : float3(0.210, 0.175, 0.138);
    float3 wallAlbedo = mix(wallLo, wallHi, stoneTex);

    float floorMask = smoothstep(0.375, 0.355, uv.y);
    float plankGrain = fbm(float2(uv.x * 9.0, uv.y * 52.0));
    float3 floorLo = isCottage ? float3(0.20, 0.13, 0.075) : float3(0.095, 0.058, 0.032);
    float3 floorHi = isCottage ? float3(0.34, 0.23, 0.135) : float3(0.175, 0.105, 0.055);
    float3 floorAlbedo = mix(floorLo, floorHi, plankGrain);

    // Heirloom crimson rug in mid/foreground
    float2 rugP = (uv - float2(0.38, 0.19)) / float2(0.28, 0.11);
    float rugMask = (abs(rugP.x) < 1.0 && abs(rugP.y) < 1.0) ? floorMask : 0.0;
    float rugPat = valueNoise(uv * float2(42.0, 32.0));
    float3 rugBase = isCottage ? float3(0.32, 0.14, 0.11) : float3(0.23, 0.045, 0.045);
    float3 rugAlbedo = mix(rugBase, float3(0.45, 0.34, 0.22), smoothstep(0.68, 0.85, rugPat));

    // High-contrast Cream Sheepskin hearth pelt (Fable catch: light ground so the glossy black dog pops!)
    float2 sheepP = (uv - float2(0.23, 0.24)) / float2(0.14, 0.075);
    float sheepNoise = (fbm(uv * 28.0) - 0.5) * 0.22;
    float sheepMask = smoothstep(1.02, 0.82, length(sheepP) + sheepNoise) * floorMask;
    float3 sheepAlbedo = mix(float3(0.62, 0.56, 0.46), float3(0.76, 0.71, 0.60), brushTex);

    // Diagonal corner chimney breast (left, x < 0.35) & firebox opening (x: 0.106...0.297, y: 0.36...0.59)
    float hearthSurround = step(uv.x, 0.35) * step(0.29, uv.y) * step(uv.y, 0.96);
    float hearthOpening = step(0.106, uv.x) * step(uv.x, 0.297) * step(0.35, uv.y) * step(uv.y, 0.59);
    float mantelShelf = step(uv.x, 0.36) * step(0.735, uv.y) * step(uv.y, 0.775);
    float3 hearthStone = isCottage
        ? mix(float3(0.32, 0.28, 0.22), float3(0.44, 0.38, 0.30), stoneTex)
        : mix(float3(0.16, 0.135, 0.105), float3(0.26, 0.215, 0.165), stoneTex);

    // Burgundy velvet wingback (x: 0.35...0.55, y: 0.28...0.64) — contrast perch for the spotted dog!
    float2 chairBack = (uv - float2(0.454, 0.50)) / float2(0.095, 0.145);
    float chairMask = smoothstep(1.02, 0.88, length(float2(chairBack.x, chairBack.y * 0.9)));
    float3 chairAlbedo = isCottage ? float3(0.22, 0.28, 0.19) : float3(0.24, 0.032, 0.048);

    // Decluttered walnut bookshelf bay behind wingback (x: 0.38...0.55, y: 0.62...0.95)
    float shelfMask = step(0.38, uv.x) * step(uv.x, 0.55) * step(0.62, uv.y) * step(uv.y, 0.95) * (1.0 - chairMask);
    float shelfRow = fract((uv.y - 0.62) * 5.0);
    float bookCol = hash21(float2(floor(uv.x * 36.0), floor(uv.y * 5.0)));
    float3 bookColor = mix(float3(0.22, 0.075, 0.055), float3(0.085, 0.14, 0.10), bookCol);
    float3 shelfAlbedo = (shelfRow < 0.14) ? float3(0.075, 0.045, 0.025) : bookColor * (0.72 + 0.28 * brushTex);

    // Pale sage window-seat bench cushion (x: 0.595...0.845, y: 0.37...0.515)
    float benchBase = step(0.595, uv.x) * step(uv.x, 0.845) * step(0.37, uv.y) * step(uv.y, 0.475);
    float benchCushion = step(0.595, uv.x) * step(uv.x, 0.845) * step(0.475, uv.y) * step(uv.y, 0.518);
    float3 cushionAlbedo = float3(0.34, 0.39, 0.27); // Pale sage ground for dark coats

    // Arched oak doorway exit on right edge (x > 0.895)
    float doorwayMask = step(0.895, uv.x) * step(0.35, uv.y) * step(uv.y, 0.94);
    float3 doorwayAlbedo = float3(0.085, 0.055, 0.036);

    float3 albedo = mix(wallAlbedo, floorAlbedo, floorMask);
    albedo = mix(albedo, rugAlbedo, rugMask);
    albedo = mix(albedo, sheepAlbedo, sheepMask);
    albedo = mix(albedo, shelfAlbedo, shelfMask);
    albedo = mix(albedo, chairAlbedo, chairMask);
    albedo = mix(albedo, float3(0.14, 0.09, 0.05), benchBase);
    albedo = mix(albedo, cushionAlbedo, benchCushion);
    albedo = mix(albedo, doorwayAlbedo, doorwayMask);
    albedo = mix(albedo, hearthStone, hearthSurround);
    albedo = mix(albedo, hearthStone * 1.18, mantelShelf);
    albedo = mix(albedo, float3(0.024, 0.018, 0.016), hearthOpening);

    // Linear slow-light accumulation (mid-high daytime key; dramatic dusk/night chiaroscuro)
    float dayLift = isCottage ? 0.52 : 0.34;
    float3 skyColor = mix(float3(0.08, 0.13, 0.25), float3(0.55, 0.66, 0.80), u.exteriorSky);
    float3 sunColor = float3(1.22, 0.94, 0.64) * u.windowSun;
    float3 moonColor = float3(0.20, 0.29, 0.48) * u.moonlight;

    float windowFalloff = exp(-length((uv - float2(0.70, 0.64)) * float2(1.3, 1.05)) * 1.5);
    float3 slowLit = albedo * (float3(dayLift) * (0.35 + 0.65 * u.exteriorSky) + skyColor * (0.32 + 0.58 * windowFalloff) + moonColor * (0.40 + 0.72 * windowFalloff));

    // Slanting golden sunbeam across window bench and oak floorboards
    float sunBeam = smoothstep(0.34, 0.0, abs((uv.x - 0.69) + (uv.y - 0.34) * 0.42)) * step(uv.y, 0.76);
    slowLit += albedo * sunColor * (0.55 * sunBeam + 0.25 * windowFalloff);

    // Two-light pointed lancet window: twilight valley + dark yew hedge behind owl pane
    float wMask = windowArchMask(uv);
    if (wMask > 0.5) {
        float hillH = 0.66 + 0.04 * sin(uv.x * 22.0) + 0.02 * fbm(float2(uv.x * 12.0, 2.0));
        float yewH = 0.63 + 0.015 * fbm(float2(uv.x * 34.0, 5.0));
        float3 twilightSky = mix(
            float3(0.045, 0.070, 0.145),
            mix(float3(0.46, 0.58, 0.74), float3(0.95, 0.58, 0.36), clamp(u.windowSun * 1.3 * (1.0 - uv.y), 0.0, 1.0)),
            clamp(u.exteriorSky + 0.22 * u.moonlight, 0.0, 1.0)
        );
        float3 hillColor = mix(float3(0.045, 0.062, 0.088), float3(0.14, 0.18, 0.16), u.exteriorSky);
        float3 yewColor = mix(float3(0.022, 0.036, 0.028), float3(0.055, 0.082, 0.052), u.exteriorSky);
        float3 ext = (uv.y < yewH) ? yewColor : ((uv.y < hillH) ? hillColor : twilightSky);
        float mullions = leadedMullionMask(uv);
        slowLit = mix(ext, float3(0.026, 0.024, 0.026), mullions);
    }

    return float4(max(slowLit, float3(0.0)), 1.0);
}

// MARK: - Pass 1B: Baked 2048x1536 Linear Light-Pass Room Compositor (Blender / .lppkg)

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

    // Linear P3 light colors from docs/art-bible.md §2.3
    float3 sunColor = mix(float3(1.594, 0.879, 0.338), float3(1.102, 0.979, 0.891), clamp(u.windowSun, 0.0, 1.0));
    float3 skyColor = mix(float3(0.696, 0.956, 2.260), float3(0.858, 0.988, 1.512), clamp(u.exteriorSky, 0.0, 1.0));
    float3 moonColor = float3(0.769, 1.015, 1.538);
    float3 candleColor = float3(2.05, 0.74, 0.14);

    float3 slowLit = sunTex * sunColor * (u.windowSun * 1.15)
                   + skyTex * skyColor * (max(0.18, u.exteriorSky) * 0.95)
                   + skyTex * moonColor * (u.moonlight * 0.45)
                   + candleTex * candleColor * (u.candlelight * 0.85);

    // Exterior twilight/day sky behind baked glass alpha mask
    if (glassMask > 0.5) {
        float3 extSky = mix(
            float3(0.05, 0.08, 0.16),
            mix(float3(0.48, 0.60, 0.76), float3(0.95, 0.60, 0.36), clamp(u.windowSun * 1.2 * (1.0 - uv.y), 0.0, 1.0)),
            clamp(u.exteriorSky + 0.25 * u.moonlight, 0.0, 1.0)
        );
        slowLit = mix(slowLit, extSky, glassMask);
    }

    return float4(max(slowLit, float3(0.0)), 1.0);
}

// MARK: - Pass 2: Live Skinned / Instanced Gouache Dog Cards (4x MSAA Alpha-to-Coverage)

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
    float edgeNoise = (valueNoise(in.localUV * 9.0) - 0.5) * 0.28;
    float ellipse = length(float2(p.x * 0.85, p.y * 1.15)) + edgeNoise;
    float alpha = smoothstep(1.02, 0.68, ellipse) * in.baseColor.a;
    if (alpha < 0.08) discard_fragment();

    float3 fireLight = float3(1.25, 0.58, 0.18) * (u.hearthFire * (0.86 + 0.14 * u.fireFlicker));
    float3 coolLight = float3(0.36, 0.52, 0.76) * (u.exteriorSky * 0.72 + u.moonlight * 0.85);
    float3 ambient = float3(0.28, 0.26, 0.24) * (0.45 + 0.55 * u.exteriorSky);

    float3 lit = in.baseColor.rgb * (ambient + fireLight * in.fireResponse + coolLight * in.windowResponse);
    // Warm amber & cool slate rim sheen so glossy jet-black coats gleam instead of reading flat
    float sheen = pow(max(0.0, 1.0 - ellipse), 2.4) * 0.22;
    lit += (fireLight * in.fireResponse + coolLight * in.windowResponse) * sheen;

    return float4(lit, alpha);
}

// MARK: - Pass 3: Final Composite (Slow Cache + Live Fire + Snowy Owl + Weather + Tonemap + Grain)

fragment float4 roomFinalCompositeFragment(
    FullscreenVertexOut in [[stage_in]],
    texture2d<float> slowRoomCache [[texture(0)]],
    texture2d<float> dogLayer [[texture(1)]],
    texture2d<float> bakedFirePass [[texture(2)]],
    texture2d<float> bakedWindowMask [[texture(3)]],
    constant RoomUniforms& u [[buffer(0)]]
) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 uv = in.uv;
    float2 texUV = float2(uv.x, 1.0 - uv.y);

    float3 col = slowRoomCache.sample(s, texUV).rgb;

    // 1. Live per-frame hearth fire (uses real baked fire light pass when loaded, plus subtle glow)
    float flicker = 0.86 + 0.14 * u.fireFlicker;
    float3 bakedFire = bakedFirePass.sample(s, texUV).rgb;
    bool hasBakedFire = (bakedFirePass.get_width() > 4);
    if (hasBakedFire) {
        float3 fireColor = float3(2.243, 0.693, 0.088);
        col += bakedFire * fireColor * (u.hearthFire * flicker * 1.15);
    } else {
        float2 fireCenter = float2(0.193, 0.428);
        float fireDist = length((uv - fireCenter) * float2(1.15, 1.40));
        float warmWash = exp(-fireDist * 2.2) * u.hearthFire * flicker;
        col += float3(0.46, 0.185, 0.048) * warmWash * (1.0 - windowArchMask(uv));

        float inHearth = step(0.115, uv.x) * step(uv.x, 0.285) * step(0.355, uv.y) * step(uv.y, 0.575);
        if (inHearth > 0.5 && u.hearthFire > 0.04) {
            float2 fUV = float2((uv.x - 0.195) / 0.085, (uv.y - 0.355) / 0.22);
            float flameNoise = fbm(float2(fUV.x * 3.5, fUV.y * 4.0 - u.timeSeconds * 3.0));
            float flameShape = smoothstep(0.85, 0.08, length(float2(fUV.x * 1.15, fUV.y * 0.95)) - flameNoise * 0.32);
            float3 flameCol = mix(float3(1.25, 0.26, 0.03), float3(2.1, 1.40, 0.48), flameShape);
            col += flameCol * flameShape * u.hearthFire * flicker;
        }
        float2 c1 = float2(0.135, 0.81);
        float2 c2 = float2(0.285, 0.81);
        float candleHalo = (exp(-length((uv - c1) * 10.0)) + exp(-length((uv - c2) * 10.0)))
            * u.candlelight * (0.92 + 0.08 * sin(u.timeSeconds * 5.8));
        col += float3(1.18, 0.70, 0.24) * candleHalo;
    }

    float wMask = (bakedWindowMask.get_width() > 4) ? bakedWindowMask.sample(s, texUV).r : windowArchMask(uv);
    if (wMask > 0.5 && u.owlVisibility > 0.01) {
        float2 owlBody = (uv - float2(0.643, 0.578)) / float2(0.024, 0.046);
        float headTurn = sin(u.timeSeconds * 0.45) * 0.004;
        float2 owlHead = (uv - float2(0.643 + headTurn, 0.630)) / float2(0.017, 0.019);
        float owlMask = max(smoothstep(1.05, 0.78, length(owlBody)), smoothstep(1.05, 0.76, length(owlHead)));
        if (owlMask > 0.05) {
            float feather = 0.86 + 0.14 * valueNoise(uv * 160.0);
            float3 owlWhite = float3(0.84, 0.82, 0.76) * feather * (0.35 + 0.65 * max(u.exteriorSky, u.moonlight));
            // Periodic gentle owl blink + amber eyes
            float blink = step(0.04, fract(u.timeSeconds * 0.14));
            float eL = smoothstep(0.0038, 0.0018, length(uv - float2(0.638 + headTurn, 0.633)));
            float eR = smoothstep(0.0038, 0.0018, length(uv - float2(0.648 + headTurn, 0.633)));
            float3 owlCol = mix(owlWhite, float3(0.90, 0.52, 0.06), max(eL, eR) * blink);
            col = mix(col, owlCol, owlMask * u.owlVisibility * (1.0 - leadedMullionMask(uv)));
        }
    }

    // 3. Single-layer exterior snow/rain clipped strictly inside the lancet window
    if (wMask > 0.5 && u.weatherIntensity > 0.05 && (u.weatherKind == 2 || u.weatherKind == 3)) {
        float mullions = leadedMullionMask(uv);
        float fallSpeed = (u.weatherKind == 3) ? 0.15 : 0.82;
        float2 pGrid = uv * float2(46.0, 34.0) + float2(sin(u.timeSeconds * 0.6) * 0.5, u.timeSeconds * fallSpeed * 12.0);
        float speck = smoothstep(0.92 - 0.08 * u.weatherIntensity, 0.99, valueNoise(pGrid));
        float3 precipCol = (u.weatherKind == 3) ? float3(0.88, 0.93, 1.0) : float3(0.56, 0.68, 0.82);
        col += precipCol * speck * (1.0 - mullions) * 0.65;
    }

    // 4. Composite live dog layer over room
    float4 dogSample = dogLayer.sample(s, texUV);
    col = mix(col, dogSample.rgb, dogSample.a);

    // 5. Rare Luminous Apparition (original warm gold-leaf + verdigris brushstroke ribbons)
    if (u.spectralIntensity > 0.001) {
        float2 wispCenter = float2(0.66 + 0.05 * sin(u.timeSeconds * 0.4), 0.58 + 0.03 * cos(u.timeSeconds * 0.5));
        float wisp = exp(-length((uv - wispCenter) * float2(3.5, 2.8))) * u.spectralIntensity;
        float shimmer = 0.72 + 0.28 * fbm(uv * 16.0 + float2(u.timeSeconds * 0.4, -u.timeSeconds * 0.3));
        float3 goldLeaf = float3(1.00, 0.745, 0.254);
        float3 verdigris = float3(0.212, 0.651, 0.462);
        float3 apparitionCol = mix(verdigris, goldLeaf, smoothstep(0.2, 0.85, wisp * shimmer));
        col += apparitionCol * wisp * shimmer * 0.90;
    }

    // 6. Soft vignette + extended Reinhard tonemap + warm Ink Umber black floor (docs/art-bible.md §2.8)
    float vig = smoothstep(1.20, 0.44, length((uv - 0.5) * float2(1.22, 1.04)));
    col *= mix(0.68, 1.0, vig);
    float lumP3 = dot(col, float3(0.2290, 0.6917, 0.0793));
    float lumT = (lumP3 * (1.0 + lumP3 / 16.0)) / (1.0 + lumP3);
    col = col * (lumT / max(lumP3, 1e-5));
    col = mix(col, float3(lumT), 0.45 * smoothstep(0.80, 1.40, lumP3));
    float3 inkFloor = float3(u.blackFloor, u.blackFloor * 0.85, u.blackFloor * 0.78);
    col = inkFloor + (1.0 - inkFloor) * clamp(col, 0.0, 1.0);

    // 7. Static cold-pressed paper grain + 8-bit gradient dither
    float2 pixelCoord = uv * u.resolution;
    float paper = (valueNoise(pixelCoord * 0.18) - 0.5) * u.grainStrength;
    float dither = (hash21(pixelCoord) - 0.5) * (1.0 / 255.0);
    col = clamp(col + paper + dither, 0.0, 1.0);

    return float4(col, 1.0);
}
