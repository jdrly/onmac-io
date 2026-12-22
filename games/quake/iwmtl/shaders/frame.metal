#include <metal_stdlib>
#include "shaders.h"

using namespace metal;

#include "noise.h"

static_assert(sizeof(iw_lens) == 32 && sizeof(iw_grade) == 32, "postprocessing must match C");

struct present_varyings {
    float4 position [[position]];
    float2 uv;
};

vertex present_varyings present_vertex(uint id [[vertex_id]])
{
    float2 uv(id == 1 ? 2 : 0, id == 2 ? 2 : 0);
    return {float4(uv.x * 2 - 1, 1 - uv.y * 2, 0, 1), uv};
}

static float4 view_color(texture2d<float> scene, float2 uv, constant iw_lens &lens)
{
    constexpr sampler smooth(filter::linear, address::clamp_to_edge), nearest(filter::nearest, address::clamp_to_edge);
    float3 color = lens.smooth > 0 ? scene.sample(smooth, uv).rgb : scene.sample(nearest, uv).rgb;
    return float4(mix(color, float3(lens.blend[0], lens.blend[1], lens.blend[2]), lens.blend[3]), 1);
}

fragment float4 view_blend_fragment(constant iw_lens &lens [[buffer(IW_VIEW_LENS)]])
{
    return float4(lens.blend[0], lens.blend[1], lens.blend[2], lens.blend[3]);
}

fragment float4 view_scale_fragment(present_varyings in [[stage_in]],
    texture2d<float> scene [[texture(IW_IMAGE_TEXTURE)]],
    constant iw_lens &lens [[buffer(IW_VIEW_LENS)]])
{
    return view_color(scene, in.uv, lens);
}

fragment float4 view_warp_fragment(present_varyings in [[stage_in]],
    texture2d<float> scene [[texture(IW_IMAGE_TEXTURE)]],
    constant iw_lens &lens [[buffer(IW_VIEW_LENS)]])
{
    float2 size = float2(lens.warp, lens.warp * lens.aspect), uv(in.uv.x, 1 - in.uv.y);
    uv = size + uv * (1 - 2 * size);
    uv += size * sin(float2(uv.y / lens.aspect, uv.x) * (8 * M_PI_F) + lens.time);
    return view_color(scene, float2(uv.x, 1 - uv.y), lens);
}

static float3 final_color(present_varyings in, texture2d<float> color)
{
    constexpr sampler nearest(filter::nearest, address::clamp_to_edge);
    return color.sample(nearest, in.uv).rgb;
}

static float4 look_up(float3 color, texture3d<uint> table, constant uint *palette)
{
    uint index = table.read(uint3(saturate(color) * float(IW_TABLE_SIZE - 1) + 0.5f)).x;
    return float4(unpack_unorm4x8_to_float(palette[index]).rgb, 1);
}

fragment float4 present_fragment(present_varyings in [[stage_in]],
    texture2d<float> color [[texture(IW_PRESENT_COLOR)]])
{
    return float4(final_color(in, color), 1);
}

fragment float4 graded_fragment(present_varyings in [[stage_in]],
    texture2d<float> color [[texture(IW_PRESENT_COLOR)]],
    constant iw_grade &grade [[buffer(IW_PRESENT_GRADE)]])
{
    return float4(pow(final_color(in, color) * grade.contrast, float3(grade.gamma)), 1);
}

fragment float4 palette_fragment(present_varyings in [[stage_in]],
    texture2d<float> color [[texture(IW_PRESENT_COLOR)]],
    texture3d<uint> table [[texture(IW_PRESENT_TABLE)]],
    constant uint *palette [[buffer(IW_PRESENT_COLORS)]])
{
    return look_up(final_color(in, color), table, palette);
}

fragment float4 dithered_fragment(present_varyings in [[stage_in]],
    texture2d<float> color [[texture(IW_PRESENT_COLOR)]],
    texture3d<uint> table [[texture(IW_PRESENT_TABLE)]],
    constant iw_grade &grade [[buffer(IW_PRESENT_GRADE)]],
    constant uint *palette [[buffer(IW_PRESENT_COLORS)]])
{
    float noise = peaked(bayer(in.position.xy * grade.scale)) * grade.dither;
    return look_up(grain(final_color(in, color), noise), table, palette);
}
