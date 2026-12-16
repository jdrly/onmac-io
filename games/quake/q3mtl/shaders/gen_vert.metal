#ifdef USE_FOG
#define MTL_NEED_FOG_TC
#endif
#include "mtl_common.h"

#ifdef USE_TX2
#define USE_TX1
#endif

#ifdef USE_CL2
#define USE_CL1
#endif

struct GenVertIn {
    float3 in_position [[attribute(0)]];
#if !defined(USE_CLX_IDENT) && !defined(USE_FIXED_COLOR)
    float4 in_color0 [[attribute(1)]];
#endif
#ifndef USE_ENV
    float2 in_tex_coord0 [[attribute(2)]];
#endif
#ifdef USE_TX1
    float2 in_tex_coord1 [[attribute(3)]];
#endif
#ifdef USE_TX2
    float2 in_tex_coord2 [[attribute(4)]];
#endif
#ifdef USE_ENV
    float3 in_normal [[attribute(5)]];
#endif
#if !defined(USE_CLX_IDENT) && !defined(USE_FIXED_COLOR)
#ifdef USE_CL1
    float4 in_color1 [[attribute(6)]];
#endif
#ifdef USE_CL2
    float4 in_color2 [[attribute(7)]];
#endif
#endif
};

struct GenVertOut {
    float4 position [[position]];
#if !defined(USE_CLX_IDENT) && !defined(USE_FIXED_COLOR)
    float4 frag_color0 [[user(loc0)]];
#ifdef USE_CL1
    float4 frag_color1 [[user(loc5)]];
#endif
#ifdef USE_CL2
    float4 frag_color2 [[user(loc6)]];
#endif
#endif
    float2 frag_tex_coord0 [[user(loc1), centroid_perspective]];
#ifdef USE_TX1
    float2 frag_tex_coord1 [[user(loc2), centroid_perspective]];
#endif
#ifdef USE_TX2
    float2 frag_tex_coord2 [[user(loc3), centroid_perspective]];
#endif
#ifdef USE_FOG
    float2 fog_tex_coord [[user(loc4)]];
#endif
};

vertex GenVertOut MTL_ENTRY(
    GenVertIn in [[stage_in]],
#if defined(USE_FOG) || defined(USE_ENV)
    constant MtlUniform &ubo [[buffer(0)]],
#endif
    constant MtlTransform &pc [[buffer(1)]])
{
    GenVertOut out;
    out.position = pc.mvp * float4(in.in_position, 1.0f);

#if !defined(USE_CLX_IDENT) && !defined(USE_FIXED_COLOR)
    out.frag_color0 = in.in_color0;
#ifdef USE_CL1
    out.frag_color1 = in.in_color1;
#endif
#ifdef USE_CL2
    out.frag_color2 = in.in_color2;
#endif
#endif

#ifdef USE_ENV
    float3 viewer = normalize(ubo.eyePos.xyz - in.in_position);
    float d = dot(in.in_normal, viewer);
    float2 reflected = in.in_normal.yz * (2.0f * d) - viewer.yz;

    out.frag_tex_coord0.x = 0.5f + reflected.x * 0.5f;
    out.frag_tex_coord0.y = 0.5f - reflected.y * 0.5f;
#else
    out.frag_tex_coord0 = in.in_tex_coord0;
#endif

#ifdef USE_TX1
    out.frag_tex_coord1 = in.in_tex_coord1;
#endif
#ifdef USE_TX2
    out.frag_tex_coord2 = in.in_tex_coord2;
#endif

#ifdef USE_FOG
    out.fog_tex_coord = mtl_calc_fog_tc(in.in_position, ubo);
#endif

    return out;
}
