#ifdef USE_FOG
#define MTL_NEED_FOG_TC
#endif
#include "mtl_common.h"

struct LightVertIn {
    float3 in_position  [[attribute(0)]];
    float2 in_tex_coord [[attribute(1)]];
    float3 in_normal    [[attribute(2)]];
};

struct LightVertOut {
    float4 position       [[position]];
    float2 frag_tex_coord [[user(loc0), centroid_perspective]];
    float3 N              [[user(loc1)]];
    float4 L              [[user(loc2)]];
    float4 V              [[user(loc3)]];
#ifdef USE_FOG
    float2 fog_tex_coord  [[user(loc4)]];
#endif
};

vertex LightVertOut MTL_ENTRY(
    LightVertIn in [[stage_in]],
    constant MtlUniform &ubo [[buffer(0)]],
    constant MtlTransform &pc [[buffer(1)]])
{
    LightVertOut out;
    out.position = pc.mvp * float4(in.in_position, 1.0f);

    out.frag_tex_coord = in.in_tex_coord;
    out.N = in.in_normal;
    out.L = ubo.lightPos - float4(in.in_position, 1.0f);
    out.V = ubo.eyePos - float4(in.in_position, 1.0f);

#ifdef USE_FOG
    out.fog_tex_coord = mtl_calc_fog_tc(in.in_position, ubo);
#endif

    return out;
}
