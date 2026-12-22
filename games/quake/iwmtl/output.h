#ifndef IWMTL_OUTPUT_H
#define IWMTL_OUTPUT_H

#include "shaders.h"

constant bool accumulate [[function_constant(IW_ACCUMULATE)]];
constant bool direct = !accumulate;

struct blended {
    float4 color [[color(0), function_constant(direct)]];
    float4 accum [[color(1), function_constant(accumulate)]];
    float reveal [[color(2), function_constant(accumulate)]];
};

static blended veil(float4 color, float4 position)
{
    blended out;
    if (accumulate) {
        color = saturate(color);
        float weight = clamp(color.a * color.a * 0.001875f / (1e-5f + 1e-7f / position.w), 6.25e-4f, 187.5f);
        out.accum = float4(color.rgb * color.a, color.a) * weight;
        out.reveal = color.a;
    } else {
        out.color = color;
    }
    return out;
}

static float3 fog(float3 color, float3 offset, constant gpulightbuffer_t &frame)
{
    if (frame.fogdata[3] <= 0)
        return color;
    float clear = saturate(exp2(-frame.fogdata[3] * dot(offset, offset)));
    return mix(float3(frame.fogdata[0], frame.fogdata[1], frame.fogdata[2]), color, clear);
}

#endif
