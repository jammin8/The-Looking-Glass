#include <metal_stdlib>
using namespace metal;

// MARK: - Tier 3 Shared 512x256 R8Unorm Evaporating Moisture Field (0.25 MiB total double-buffered VRAM)
// Unifies three living-world physical effects in one GPU buffer:
//   1. Mid-morning wet-oak mop sheen (sharpens candle & dog reflections, dries 2.2x faster near hearth!)
//   2. Cold-pane canine breath condensation (< 7 C, shrinks inward from edges over 20-30 s)
//   3. Weekly cold-day "Nose Print on the Looking Glass" front-glass breath halo + damp nose print

struct MoistureStampGPU {
    float2 centerUV;     // Normalized 0..1 field UV
    float2 radiusUV;     // Elliptical semi-axes (rx, ry)
    float strength;      // 0..1 additive stamp intensity
    float softness;      // Edge feather exponent
    float pad0;
    float pad1;          // 32-byte alignment
};

struct MoistureFieldUniforms {
    float2 hearthHeatUV; // Hearth position in moisture UV space (drives 2.2x faster thermal drying!)
    float dtSeconds;     // Frame delta clamped <= 0.25 s
    float baseEvapRate;  // Base evaporation speed (default ~0.018 / s)
    float edgeErodeGain; // Inward-from-edges shrinking weight (Laplacian/gradient driven)
    int stampCount;      // Active stamps this step (0..16)
    float timePhase;     // Subtle organic breakup phase
    float pad0;          // 32-byte alignment
};

inline float moistureHash(float2 p) {
    p = fract(p * float2(127.1, 311.7));
    p += dot(p, p + 34.23);
    return fract(p.x * p.y);
}

kernel void updateMoistureFieldKernel(
    texture2d<float, access::read> prevField [[texture(0)]],
    texture2d<float, access::write> nextField [[texture(1)]],
    constant MoistureFieldUniforms& u [[buffer(0)]],
    const device MoistureStampGPU* stamps [[buffer(1)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint w = prevField.get_width();
    uint h = prevField.get_height();
    if (gid.x >= w || gid.y >= h) return;

    int2 p = int2(gid);
    int2 maxP = int2(int(w) - 1, int(h) - 1);
    float2 uv = (float2(gid) + 0.5) / float2(float(w), float(h));

    float c = prevField.read(uint2(p)).r;
    float l = prevField.read(uint2(clamp(p + int2(-1, 0), int2(0), maxP))).r;
    float r = prevField.read(uint2(clamp(p + int2( 1, 0), int2(0), maxP))).r;
    float d = prevField.read(uint2(clamp(p + int2( 0,-1), int2(0), maxP))).r;
    float t = prevField.read(uint2(clamp(p + int2( 0, 1), int2(0), maxP))).r;

    // Subtle diffusion keeps organic meniscus smooth without blurring crisp nose-print detail
    float avgN = 0.25 * (l + r + d + t);
    float val = mix(c, avgN, clamp(u.dtSeconds * 0.45, 0.0, 0.12));

    // Physically grounded inward-from-edges evaporation: perimeter pixels (high neighbor deficit)
    // dry significantly faster than thick moist centers so fog & mop trails shrink organically inward!
    float minNeighbor = min(min(l, r), min(d, t));
    float edgeExposure = clamp(val - minNeighbor, 0.0, 1.0);

    // Spatial thermal gradient: oak floorboards near the hearth dry ~2.2x faster than near the cold lancet window!
    float hearthDist = length(uv - u.hearthHeatUV);
    float thermalBoost = 1.0 + 1.2 * exp(-hearthDist * hearthDist * 7.5);

    float microBreakup = 0.85 + 0.30 * moistureHash(floor(uv * 96.0) + float2(u.timePhase, 0.0));
    float evap = (u.baseEvapRate + u.edgeErodeGain * edgeExposure) * thermalBoost * microBreakup * u.dtSeconds;
    val = max(0.0, val - evap);

    // Inject active stamps (mop strokes, cold-window breath blooms, weekly front-glass nose print)
    int count = min(u.stampCount, 16);
    for (int i = 0; i < count; ++i) {
        MoistureStampGPU st = stamps[i];
        float2 dUV = (uv - st.centerUV) / max(st.radiusUV, float2(0.002));
        float r2 = dot(dUV, dUV);
        if (r2 < 2.2) {
            float shape = exp(-r2 * max(0.6, st.softness));
            val = max(val, clamp(val + shape * st.strength, 0.0, 1.0));
        }
    }

    nextField.write(float4(val, 0.0, 0.0, 1.0), gid);
}
