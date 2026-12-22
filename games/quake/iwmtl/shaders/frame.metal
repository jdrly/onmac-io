#include <metal_stdlib>
#include "shaders.h"

using namespace metal;

struct scene_varyings {
    float4 position [[position]];
    float4 color;
};

struct present_varyings {
    float4 position [[position]];
    float2 uv;
};

vertex scene_varyings scene_vertex(uint id [[vertex_id]],
    constant iw_scene_vertex *vertices [[buffer(IW_SCENE_VERTICES)]])
{
    return {vertices[id].position, vertices[id].color};
}

fragment float4 scene_fragment(scene_varyings in [[stage_in]])
{
    return in.color;
}

vertex present_varyings present_vertex(uint id [[vertex_id]])
{
    float2 uv(id == 1 ? 2 : 0, id == 2 ? 2 : 0);
    return {float4(uv.x * 2 - 1, 1 - uv.y * 2, 0, 1), uv};
}

fragment float4 present_fragment(present_varyings in [[stage_in]],
    texture2d<float> color [[texture(IW_PRESENT_COLOR)]])
{
    constexpr sampler nearest(filter::nearest, address::clamp_to_edge);
    return float4(color.sample(nearest, in.uv).rgb, 1);
}
