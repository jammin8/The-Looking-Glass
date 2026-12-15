#include <metal_stdlib>
using namespace metal;

struct MoistureStampGPU {
    float2 centerUV;
    float2 radiusUV;
    float strength;
    float softness;
    float pad0;
    float pad1;
};

struct MoistureFieldUniforms {
    float2 hearthHeatUV;
    float dtSeconds;
    float baseEvapRate;
    float edgeErodeGain;
    int stampCount;
    float timePhase;
    int resetField;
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

    float c = u.resetField != 0 ? 0.0 : prevField.read(uint2(p)).r;
    float l = u.resetField != 0 ? 0.0 : prevField.read(uint2(clamp(p + int2(-1, 0), int2(0), maxP))).r;
    float r = u.resetField != 0 ? 0.0 : prevField.read(uint2(clamp(p + int2( 1, 0), int2(0), maxP))).r;
    float d = u.resetField != 0 ? 0.0 : prevField.read(uint2(clamp(p + int2( 0,-1), int2(0), maxP))).r;
    float t = u.resetField != 0 ? 0.0 : prevField.read(uint2(clamp(p + int2( 0, 1), int2(0), maxP))).r;

    float avgN = 0.25 * (l + r + d + t);
    float val = mix(c, avgN, clamp(u.dtSeconds * 0.45, 0.0, 0.12));

    float minNeighbor = min(min(l, r), min(d, t));
    float edgeExposure = clamp(val - minNeighbor, 0.0, 1.0);

    float hearthDist = length(uv - u.hearthHeatUV);
    float thermalBoost = 1.0 + 1.2 * exp(-hearthDist * hearthDist * 7.5);

    float microBreakup = 0.85 + 0.30 * moistureHash(floor(uv * 96.0) + float2(u.timePhase, 0.0));
    float evap = (u.baseEvapRate + u.edgeErodeGain * edgeExposure) * thermalBoost * microBreakup * u.dtSeconds;
    val = max(0.0, val - evap);

    int count = min(u.stampCount, 16);
    for (int i = 0; i < count; ++i) {
        MoistureStampGPU st = stamps[i];
        float2 dUV = (uv - st.centerUV) / max(st.radiusUV, float2(0.002));
        float r2 = dot(dUV, dUV);
        if (r2 < 2.2) {
            float shape = exp(-r2 * max(0.6, st.softness));
            val = max(val, clamp(val + shape * st.strength * u.dtSeconds * 15.0, 0.0, 1.0));
        }
    }

    nextField.write(float4(val, 0.0, 0.0, 1.0), gid);
}
