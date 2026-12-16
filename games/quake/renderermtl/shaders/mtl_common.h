#pragma once

#include <metal_stdlib>
using namespace metal;

#ifndef MTL_ENTRY
#define MTL_ENTRY mtl_main
#endif

#define MTL_VERTEX_BUFFER_BASE 8

#define MTL_FC_DECL(type, name, idx) \
    constant type fc_##name [[function_constant(idx)]]; \
    constant bool has_##name = is_function_constant_defined(fc_##name)

#define MTL_FC_VAL(name, defval) (has_##name ? fc_##name : (defval))

struct MtlTransform {
    float4x4 mvp;
};

struct MtlUniform {
    float4 eyePos;
#ifdef USE_ENT_COLOR
    float4 ent_color0;
    float4 ent_color1;
    float4 ent_color2;
#else
    float4 lightPos;
    float4 lightColor;
    float4 lightVector;
#endif
    float4 fogDistanceVector;
    float4 fogDepthVector;
    float4 fogEyeT;
    float4 fogColor;
};

struct MtlBloomPush {
    uint enabled;
};

#ifdef MTL_NEED_FOG_TC
static inline float2 mtl_calc_fog_tc(float3 pos, constant MtlUniform &ubo) {
    float s = dot(pos, ubo.fogDistanceVector.xyz) + ubo.fogDistanceVector.w;
    float t = dot(pos, ubo.fogDepthVector.xyz) + ubo.fogDepthVector.w;

    if (ubo.fogEyeT.y == 1.0f) {
        if (t < 0.0f) {
            t = 1.0f / 32.0f;
        } else {
            t = 31.0f / 32.0f;
        }
    } else {
        if (t < 1.0f) {
            t = 1.0f / 32.0f;
        } else {
            t = 1.0f / 32.0f + (30.0f / 32.0f * t) / (t - ubo.fogEyeT.x);
        }
    }

    return float2(s, t);
}
#endif
