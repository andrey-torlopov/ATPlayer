#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

struct RetroVertex {
    float4 position [[position]];
    float2 uv;
};

struct RetroUniforms {
    float4 damage;       // intensity, roll phase, grain time, seed
    float4 dimensions;  // output width, output height, orientation, static mode
};

vertex RetroVertex retro_interference_vertex(uint vertexID [[vertex_id]]) {
    const float2 positions[] = { float2(-1, -1), float2(3, -1), float2(-1, 3) };
    float2 p = positions[vertexID];
    RetroVertex result;
    result.position = float4(p, 0, 1);
    result.uv = float2((p.x + 1) * 0.5, (1 - p.y) * 0.5);
    return result;
}

static float retro_hash(float2 p, float seed) {
    float3 q = fract(float3(p.x, p.y, p.x) * float3(0.1031, 0.1030, 0.0973));
    q += dot(q, q.yzx + 33.33 + seed);
    return fract((q.x + q.y) * q.z);
}

static float retro_row_shift(float row, float time, float seed) {
    return 2 * (retro_hash(float2(row, floor(time * 16)), seed) - 0.5);
}

static float2 oriented_uv(float2 uv, int orientation) {
    if (orientation == 1) return float2(uv.y, 1 - uv.x);
    if (orientation == 2) return 1 - uv;
    if (orientation == 3) return float2(1 - uv.y, uv.x);
    return uv;
}

fragment float4 retro_interference_fragment(RetroVertex in [[stage_in]],
                                           texture2d<float> picture [[texture(0)]],
                                           constant RetroUniforms &u [[buffer(0)]]) {
    constexpr sampler imageSampler(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 outputSize = max(u.dimensions.xy, float2(1));
    float intensity = clamp(u.damage.x, 0.03, 1.0);
    float strength = clamp((intensity - 0.03) / 0.97, 0.0, 1.0);
    bool staticMode = u.dimensions.w > 0.5;
    float time = staticMode ? 0 : u.damage.z;
    float2 originalUV = in.uv;
    float2 distortedUV = originalUV;
    distortedUV.y = fract(distortedUV.y + u.damage.y);

    float row = floor(in.uv.y * outputSize.y);
    // Residual displacement is zero; a tuned image retains the real control positions.
    float jitterPixels = retro_row_shift(row, time, u.damage.w) * 14 * strength;
    distortedUV.x += jitterPixels / outputSize.x;
    float4 original = picture.sample(imageSampler, oriented_uv(originalUV, int(u.dimensions.z)));
    float4 disturbed = picture.sample(imageSampler, oriented_uv(distortedUV, int(u.dimensions.z)));
    float4 color = mix(original, disturbed, smoothstep(0.0, 0.18, strength));

    float seam = min(distortedUV.y, 1 - distortedUV.y);
    float blanking = 1 - smoothstep(0.0, 0.015 + 0.025 * strength, seam);
    color.rgb *= 1 - blanking * strength * 0.65;
    float scanline = 0.5 + 0.5 * cos(in.uv.y * outputSize.y * 3.14159265);
    color.rgb *= 1 - scanline * (0.018 + 0.065 * strength);

    float2 pixel = floor(in.uv * outputSize);
    float grain = retro_hash(pixel + float2(floor(time * 24), floor(time * 11)), u.damage.w);
    float fleck = smoothstep(0.88 - 0.3 * strength, 1.0, grain);
    color.rgb = mix(color.rgb, float3(0.96), fleck * (0.035 + 0.55 * strength));
    color.rgb = clamp(color.rgb, 0.0, 1.0);
    return color;
}

struct RetroNoiseUniforms {
    float4 grain;       // intensity, grain time, seed, static mode
    float4 dimensions;  // output width, output height, unused, unused
};

static float4 retro_grain(float2 pixel, float time, float seed, float strength) {
    float grain = retro_hash(pixel + float2(floor(time * 24), floor(time * 11)), seed);
    float fleck = smoothstep(0.88 - 0.3 * strength, 1.0, grain);
    float whiteAlpha = fleck * 0.585 * strength;
    // Sparse dark flecks keep the same grain readable over a light-themed spectrum.
    // Their hash range is disjoint from the white flecks; there is no opaque backing fill.
    float darkFleck = 1 - smoothstep(0.0, 0.035 + 0.035 * strength, grain);
    float darkAlpha = darkFleck * 0.36 * strength;
    float alpha = clamp(whiteAlpha + darkAlpha, 0.0, 1.0);
    float3 premultiplied = float3(0.96) * whiteAlpha + float3(0.22) * darkAlpha;
    return float4(premultiplied, alpha);
}

fragment float4 retro_noise_overlay_fragment(RetroVertex in [[stage_in]],
                                             constant RetroNoiseUniforms &u [[buffer(0)]]) {
    float2 pixel = floor(in.uv * max(u.dimensions.xy, float2(1)));
    return retro_grain(pixel, u.grain.w > 0.5 ? 0 : u.grain.y, u.grain.z, saturate(u.grain.x));
}

[[ stitchable ]] half4 retro_dial_interference(float2 position, SwiftUI::Layer dial,
                                               float strength, float time, float seed,
                                               float pixelScale, float maxShift) {
    float2 pixel = floor(position * pixelScale);
    float offset = retro_row_shift(pixel.y, time, seed) * maxShift;
    half4 color = dial.sample(position + float2(offset, 0));
    if (maxShift > 0) {
        float scanline = 0.5 + 0.5 * cos(position.y * pixelScale * 3.14159265);
        color.rgb *= half(1 - scanline * 0.065 * strength);
    }
    half4 grain = half4(retro_grain(pixel, time, seed, strength));
    color.rgb = color.rgb * (1 - grain.a) + grain.rgb * color.a;
    return color;
}
