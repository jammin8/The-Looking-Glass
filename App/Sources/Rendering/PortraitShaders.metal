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
    float blackFloor;     // Clamped shadow floor so dark coats never crush to #000000
    float pad0;
    float pad1;
};

struct StrokeCardInstance {
    float2 center;        // Normalized 0...1 canvas position
    float2 size;          // Normalized card half-extents
    float angle;
    float depth;          // 0.0 foreground ... 1.0 background
    float fireResponse;   // Warm rim-light weight toward hearth
    float windowResponse; // Cool rim-light weight toward arched window
    float4 baseColor;     // Linear RGB + opacity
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

// Pointed Gothic/Tudor arch window SDF mask in normalized canvas UV (0...1, y up = 0 bottom -> 1 top)
inline float windowArchMask(float2 uv) {
    // Window sits on right side of the corner nook: x in [0.58, 0.87], y in [0.38, 0.88]
    float2 p = float2((uv.x - 0.725) / 0.145, (uv.y - 0.38) / 0.50);
    if (p.y < 0.0 || abs(p.x) > 1.0) return 0.0;
    if (p.y < 0.65) return 1.0;
    // Pointed arch crown
    float archY = (p.y - 0.65) / 0.35;
    float halfWidth = sqrt(max(0.0, 1.0 - archY * archY));
    return (abs(p.x) <= halfWidth) ? 1.0 : 0.0;
}

// Diamond leaded-pane lattice inside the arched window
inline float leadedMullionMask(float2 uv) {
    float2 w = (uv - float2(0.58, 0.38)) * float2(26.0, 20.0);
    float d1 = abs(fract((w.x + w.y) * 0.5) - 0.5);
    float d2 = abs(fract((w.x - w.y) * 0.5) - 0.5);
    float lead = smoothstep(0.055, 0.03, min(d1, d2));
    // Vertical stone mullions dividing into 3 lancets
    float m1 = smoothstep(0.011, 0.005, abs(uv.x - 0.676));
    float m2 = smoothstep(0.011, 0.005, abs(uv.x - 0.774));
    // Horizontal stone transom
    float t1 = smoothstep(0.012, 0.006, abs(uv.y - 0.62));
    return clamp(max(lead * 0.85, max(max(m1, m2), t1)), 0.0, 1.0);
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
    // Flip Y so uv.y = 0 at bottom (floor) and uv.y = 1 at top (arch/ceiling)
    out.uv = positions[vid] * 0.5 + 0.5;
    return out;
}

// MARK: - Pass 1: Once-per-minute Slow-Light Linear Room Cache (RGBA16Float)

fragment float4 roomSlowLightFragment(
    FullscreenVertexOut in [[stage_in]],
    constant RoomUniforms& u [[buffer(0)]]
) {
    float2 uv = in.uv;
    float stoneTex = fbm(uv * float2(18.0, 14.0));
    float brushTex = fbm(uv * float2(64.0, 48.0));

    // Base warm antique stone wall + floorboard plane (linear values)
    float3 wallAlbedo = mix(float3(0.095, 0.082, 0.070), float3(0.145, 0.125, 0.102), stoneTex);
    float floorMask = smoothstep(0.36, 0.34, uv.y);
    float plankGrain = fbm(float2(uv.x * 8.0, uv.y * 55.0));
    float3 floorAlbedo = mix(float3(0.065, 0.042, 0.028), float3(0.115, 0.075, 0.046), plankGrain);

    // Heirloom faded crimson & parchment woven hearth rug in foreground/mid-room
    float2 rugP = (uv - float2(0.45, 0.20)) / float2(0.34, 0.13);
    float rugMask = (abs(rugP.x) < 1.0 && abs(rugP.y) < 1.0) ? floorMask : 0.0;
    float rugPattern = valueNoise(uv * float2(42.0, 32.0));
    float3 rugAlbedo = mix(float3(0.24, 0.052, 0.048), float3(0.36, 0.24, 0.14), smoothstep(0.68, 0.85, rugPattern));

    // Carved stone hearth surround on the left (x < 0.31)
    float hearthSurround = step(uv.x, 0.30) * step(0.26, uv.y) * step(uv.y, 0.86);
    float hearthOpening = step(0.06, uv.x) * step(uv.x, 0.24) * step(0.28, uv.y) * step(uv.y, 0.56);
    float3 stoneHearth = mix(float3(0.10, 0.09, 0.078), float3(0.17, 0.15, 0.125), stoneTex);

    // Dark walnut bookshelf bay between hearth & arched window (x in [0.33, 0.54], y in [0.37, 0.88])
    float shelfMask = step(0.33, uv.x) * step(uv.x, 0.54) * step(0.37, uv.y) * step(uv.y, 0.88);
    float shelfRow = fract((uv.y - 0.37) * 11.0);
    float bookCol = hash21(float2(floor(uv.x * 70.0), floor(uv.y * 11.0)));
    float3 bookColor = mix(float3(0.16, 0.055, 0.045), float3(0.055, 0.11, 0.075), bookCol);
    float3 shelfAlbedo = (shelfRow < 0.12) ? float3(0.045, 0.028, 0.018) : bookColor * (0.65 + 0.35 * brushTex);

    float3 albedo = mix(wallAlbedo, floorAlbedo, floorMask);
    albedo = mix(albedo, rugAlbedo, rugMask);
    albedo = mix(albedo, shelfAlbedo, shelfMask);
    albedo = mix(albedo, stoneHearth, hearthSurround);
    albedo = mix(albedo, float3(0.022, 0.016, 0.014), hearthOpening);

    // Linear slow-light accumulation: exterior sky + sun shaft + moonlight
    float3 skyColor = mix(float3(0.06, 0.10, 0.19), float3(0.38, 0.48, 0.62), u.exteriorSky);
    float3 sunColor = float3(1.15, 0.88, 0.58) * u.windowSun;
    float3 moonColor = float3(0.18, 0.26, 0.44) * u.moonlight;

    // Directional cool rim from arched window across right half of room
    float windowFalloff = exp(-length((uv - float2(0.72, 0.56)) * float2(1.4, 1.1)) * 1.8);
    float3 slowLit = albedo * (float3(0.16, 0.15, 0.16) + skyColor * (0.28 + 0.55 * windowFalloff) + moonColor * (0.40 + 0.75 * windowFalloff));

    // Diagonal sunbeam pool on the floorboards & window seat
    float sunBeam = smoothstep(0.35, 0.0, abs((uv.x - 0.68) + (uv.y - 0.35) * 0.45)) * step(uv.y, 0.72);
    slowLit += albedo * sunColor * (0.45 * sunBeam + 0.22 * windowFalloff);

    // Arched diamond-pane window exterior sky & distant misty hills
    float wMask = windowArchMask(uv);
    if (wMask > 0.5) {
        float hillH = 0.48 + 0.06 * sin(uv.x * 16.0) + 0.03 * fbm(float2(uv.x * 10.0, 2.0));
        float3 twilightSky = mix(
            float3(0.035, 0.055, 0.115),
            mix(float3(0.42, 0.54, 0.68), float3(0.92, 0.56, 0.34), clamp(u.windowSun * 1.4 * (1.0 - uv.y), 0.0, 1.0)),
            clamp(u.exteriorSky + 0.22 * u.moonlight, 0.0, 1.0)
        );
        float3 hillColor = mix(float3(0.028, 0.042, 0.055), float3(0.09, 0.12, 0.11), u.exteriorSky);
        float3 ext = (uv.y < hillH) ? hillColor : twilightSky;
        float mullions = leadedMullionMask(uv);
        slowLit = mix(ext, float3(0.025, 0.022, 0.024), mullions);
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
    // Organic gouache bristle shape for 4x MSAA alpha-to-coverage (soft opaque edges, zero sorting!)
    float2 p = in.localUV * 2.0 - 1.0;
    float edgeNoise = (valueNoise(in.localUV * 9.0) - 0.5) * 0.28;
    float ellipse = length(float2(p.x * 0.85, p.y * 1.15)) + edgeNoise;
    float alpha = smoothstep(1.02, 0.68, ellipse) * in.baseColor.a;
    if (alpha < 0.08) discard_fragment();

    // Chiaroscuro rim lighting: warm hearth fire from left, cool window sky/moon from right
    float3 fireLight = float3(1.18, 0.56, 0.18) * (u.hearthFire * (0.85 + 0.15 * u.fireFlicker));
    float3 coolLight = float3(0.32, 0.48, 0.72) * (u.exteriorSky * 0.65 + u.moonlight * 0.80);
    float3 ambient = float3(0.24, 0.22, 0.21);

    float3 lit = in.baseColor.rgb * (ambient + fireLight * in.fireResponse + coolLight * in.windowResponse);
    // Specular sheen hint so glossy dark coats catch warm fire & cool sky rims
    float sheen = pow(max(0.0, 1.0 - ellipse), 2.5) * 0.16;
    lit += (fireLight * in.fireResponse + coolLight * in.windowResponse) * sheen;

    return float4(lit, alpha);
}

// MARK: - Pass 3: Final Composite (Slow Cache + Dynamic Hearth Fire + Exterior Weather + Tonemap + Grain/Dither)

inline float3 acesFilmic(float3 x) {
    float a = 2.51;
    float b = 0.03;
    float c = 2.43;
    float d = 0.59;
    float e = 0.14;
    return clamp((x * (a * x + b)) / (x * (c * x + d) + e), 0.0, 1.0);
}

fragment float4 roomFinalCompositeFragment(
    FullscreenVertexOut in [[stage_in]],
    texture2d<float> slowRoomCache [[texture(0)]],
    texture2d<float> dogLayer [[texture(1)]],
    constant RoomUniforms& u [[buffer(0)]]
) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 uv = in.uv;
    // Flip V when sampling texture rendered with bottom-left UV vs Metal top-left texture space
    float2 texUV = float2(uv.x, 1.0 - uv.y);

    float3 col = slowRoomCache.sample(s, texUV).rgb;

    // 1. Live per-frame hearth fire & warm flicker wash
    float2 fireCenter = float2(0.15, 0.37);
    float fireDist = length((uv - fireCenter) * float2(1.15, 1.45));
    float flicker = 0.86 + 0.14 * u.fireFlicker;
    float warmWash = exp(-fireDist * 2.4) * u.hearthFire * flicker;
    col += float3(0.42, 0.17, 0.045) * warmWash * (1.0 - windowArchMask(uv));

    // Flickering flames inside stone hearth opening
    float inHearth = step(0.075, uv.x) * step(uv.x, 0.225) * step(0.285, uv.y) * step(uv.y, 0.53);
    if (inHearth > 0.5 && u.hearthFire > 0.05) {
        float2 fUV = float2((uv.x - 0.15) / 0.075, (uv.y - 0.285) / 0.245);
        float flameNoise = fbm(float2(fUV.x * 3.5, fUV.y * 4.0 - u.timeSeconds * 3.2));
        float flameShape = smoothstep(0.85, 0.1, length(float2(fUV.x * 1.15, fUV.y * 0.95)) - flameNoise * 0.32);
        float3 flameCol = mix(float3(1.2, 0.25, 0.03), float3(2.0, 1.35, 0.45), flameShape);
        col += flameCol * flameShape * u.hearthFire * flicker;
    }

    // Mantel candlelight halos
    float2 c1 = float2(0.11, 0.62);
    float2 c2 = float2(0.24, 0.62);
    float candleHalo = (exp(-length((uv - c1) * 9.0)) + exp(-length((uv - c2) * 9.0))) * u.candlelight * (0.9 + 0.1 * sin(u.timeSeconds * 6.5));
    col += float3(1.15, 0.68, 0.22) * candleHalo;

    // 2. Exterior snow / rain strictly clipped inside the arched leaded window
    float wMask = windowArchMask(uv);
    if (wMask > 0.5 && u.weatherIntensity > 0.05 && (u.weatherKind == 2 || u.weatherKind == 3)) {
        float mullions = leadedMullionMask(uv);
        float fallSpeed = (u.weatherKind == 3) ? 0.16 : 0.85;
        float2 pGrid = uv * float2(42.0, 32.0) + float2(sin(u.timeSeconds * 0.7) * 0.6, u.timeSeconds * fallSpeed * 12.0);
        float speck = smoothstep(0.92 - 0.08 * u.weatherIntensity, 0.99, valueNoise(pGrid));
        float3 precipCol = (u.weatherKind == 3) ? float3(0.85, 0.92, 1.0) : float3(0.55, 0.68, 0.82);
        col += precipCol * speck * (1.0 - mullions) * 0.65;
    }

    // 3. Composite live dog layer over room
    float4 dogSample = dogLayer.sample(s, texUV);
    col = mix(col, dogSample.rgb, dogSample.a);

    // 4. Rare Luminous Apparition spectral veil (soft ethereal silver-blue glow)
    if (u.spectralIntensity > 0.001) {
        float2 wispCenter = float2(0.68 + 0.05 * sin(u.timeSeconds * 0.4), 0.56 + 0.03 * cos(u.timeSeconds * 0.5));
        float wisp = exp(-length((uv - wispCenter) * float2(3.5, 2.8))) * u.spectralIntensity;
        float shimmer = 0.75 + 0.25 * fbm(uv * 14.0 + float2(u.timeSeconds * 0.4, -u.timeSeconds * 0.3));
        col += float3(0.45, 0.78, 1.15) * wisp * shimmer * 0.95;
    }

    // 5. Soft antique vignette + Filmic tonemap + clamped black floor (preserves dark coat detail)
    float vig = smoothstep(1.18, 0.42, length((uv - 0.5) * float2(1.25, 1.05)));
    col *= mix(0.62, 1.0, vig);
    col = acesFilmic(col);
    col = max(col, float3(u.blackFloor));

    // 6. Mandatory static cold-pressed paper grain + 8-bit gradient dither (hides ASTC/night banding)
    float2 pixelCoord = uv * u.resolution;
    float paper = (valueNoise(pixelCoord * 0.18) - 0.5) * u.grainStrength;
    float dither = (hash21(pixelCoord) - 0.5) * (1.0 / 255.0);
    col = clamp(col + paper + dither, 0.0, 1.0);

    return float4(col, 1.0);
}
