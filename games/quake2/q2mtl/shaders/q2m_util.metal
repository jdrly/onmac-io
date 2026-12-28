/*
Copyright (C) 2026 QL on Mac contributors

This program is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2 of the License, or
(at your option) any later version.
*/

#include <metal_stdlib>
using namespace metal;

struct Q2MFullscreenOut {
    float4 position [[position]];
    float2 uv       [[user(loc0)]];
};

vertex Q2MFullscreenOut q2m_vs_fullscreen(uint vid [[vertex_id]])
{
    Q2MFullscreenOut out;
    float x = (vid == 1u) ? 3.0f : -1.0f;
    float y = (vid == 2u) ? 3.0f : -1.0f;
    out.position = float4(x, y, 1.0f, 1.0f);
    out.uv = float2(0.5f * x + 0.5f, 0.5f - 0.5f * y);
    return out;
}

constant bool fc_clear_bloom [[function_constant(16)]];

struct Q2MClearOut {
    float4 o_color [[color(0)]];
    float4 o_bloom [[color(1), function_constant(fc_clear_bloom)]];
};

fragment float4 q2m_fs_tile_gamma(
    float4 src [[color(0)]],
    constant float *lut [[buffer(6)]])
{
    float3 c = clamp(src.rgb, 0.0f, 1.0f) * 255.0f;
    uint3 idx = min(uint3(c + 0.5f), uint3(255u));
    return float4(lut[idx.r], lut[idx.g], lut[idx.b], src.a);
}

fragment float4 q2m_fs_gamma_fallback(
    Q2MFullscreenOut in [[stage_in]],
    texture2d<float> srcTex [[texture(0)]],
    sampler srcSmp [[sampler(0)]],
    constant float *lut [[buffer(6)]])
{
    float4 src = srcTex.sample(srcSmp, in.uv);
    float3 c = clamp(src.rgb, 0.0f, 1.0f) * 255.0f;
    uint3 idx = min(uint3(c + 0.5f), uint3(255u));
    return float4(lut[idx.r], lut[idx.g], lut[idx.b], src.a);
}

fragment Q2MClearOut q2m_fs_clear(constant float4 &rgba [[buffer(6)]])
{
    Q2MClearOut out;
    out.o_color = rgba;
    if (fc_clear_bloom)
        out.o_bloom = float4(0.0f, 0.0f, 0.0f, 1.0f);
    return out;
}
