#ifdef MTL_SHADER_fog_vert_spv
#define MTL_NEED_FOG_TC
#endif
#include "mtl_common.h"

#ifdef MTL_SHADER_color_vert_spv
struct ColorVertIn {
    float3 in_position [[attribute(0)]];
};

struct ColorVertOut {
    float4 position [[position]];
};

vertex ColorVertOut MTL_ENTRY(
    ColorVertIn in [[stage_in]],
    constant MtlTransform &pc [[buffer(1)]])
{
    ColorVertOut out;
    out.position = pc.mvp * float4(in.in_position, 1.0f);
    return out;
}
#endif

#ifdef MTL_SHADER_color_frag_spv
MTL_FC_DECL(int, color_mode, 4);

fragment float4 MTL_ENTRY()
{
    const int mode = MTL_FC_VAL(color_mode, 0);
    if (mode == 1) {
        return float4(1.0f, 1.0f, 1.0f, 1.0f);
    } else if (mode == 2) {
        return float4(0.2f, 1.0f, 0.2f, 1.0f);
    } else if (mode == 3) {
        return float4(1.0f, 0.33f, 0.2f, 1.0f);
    }
    return float4(0.0f, 0.0f, 0.0f, 1.0f);
}
#endif

#ifdef MTL_SHADER_dot_vert_spv
struct DotVertIn {
    float3 in_position [[attribute(0)]];
};

struct DotVertOut {
    float4 position   [[position]];
    float  point_size [[point_size]];
};

vertex DotVertOut MTL_ENTRY(
    DotVertIn in [[stage_in]],
    constant MtlTransform &pc [[buffer(1)]])
{
    DotVertOut out;
    out.position = pc.mvp * float4(in.in_position, 1.0f);
    out.point_size = 1.0f;
    return out;
}
#endif

#ifdef MTL_SHADER_dot_frag_spv
[[early_fragment_tests]]
fragment float4 MTL_ENTRY()
{
    return float4(0.0f);
}
#endif

#ifdef MTL_SHADER_fog_vert_spv
struct FogVertIn {
    float3 in_position [[attribute(0)]];
};

struct FogVertOut {
    float4 position      [[position]];
    float2 fog_tex_coord [[user(loc4)]];
};

vertex FogVertOut MTL_ENTRY(
    FogVertIn in [[stage_in]],
    constant MtlUniform &ubo [[buffer(0)]],
    constant MtlTransform &pc [[buffer(1)]])
{
    FogVertOut out;
    out.position = pc.mvp * float4(in.in_position, 1.0f);
    out.fog_tex_coord = mtl_calc_fog_tc(in.in_position, ubo);
    return out;
}
#endif

#ifdef MTL_SHADER_fog_frag_spv
struct FogFragIn {
    float4 position      [[position]];
    float2 fog_tex_coord [[user(loc4)]];
};

fragment float4 MTL_ENTRY(
    FogFragIn in [[stage_in]],
    constant MtlUniform &ubo [[buffer(0)]],
    texture2d<float> fog_texture [[texture(1)]],
    sampler fog_sampler [[sampler(1)]])
{
    float4 fog = fog_texture.sample(fog_sampler, in.fog_tex_coord);
    return fog * ubo.fogColor;
}
#endif
