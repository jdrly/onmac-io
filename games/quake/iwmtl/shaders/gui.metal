#include <metal_stdlib>
#include "shaders.h"

using namespace metal;

static_assert(sizeof(guivertex_t) == 20, "guivertex_t must match C");

constant uint corners[] = {0, 1, 2, 0, 2, 3};

struct gui_varyings {
    float4 position [[position]];
    float2 uv [[centroid_perspective]];
    float4 color [[centroid_perspective]];
};

vertex gui_varyings gui_vertex(uint id [[vertex_id]],
    const device guivertex_t *vertices [[buffer(IW_GUI_VERTICES)]],
    constant float2 &size [[buffer(IW_GUI_SIZE)]])
{
    const device guivertex_t *quad = vertices + id / 6 * 4;
    uint corner = corners[id % 6];
    const device guivertex_t &v = quad[corner], &across = quad[corner ^ 1], &down = quad[3 - corner];
    float2 scale = float2(size.x, -size.y) / 2, origin = float2(-1, 1);
    float2 place = (float2(v.pos[0], v.pos[1]) - origin) * scale, pixel = ceil(place - 0.5f);
    float2 extent = float2(across.pos[0] - v.pos[0], down.pos[1] - v.pos[1]) * scale;
    float2 moved = select(float2(0), (pixel - place) / extent, extent != 0);
    float2 uv = float2(v.uv[0], v.uv[1]) + float2(across.uv[0] - v.uv[0], across.uv[1] - v.uv[1]) * moved.x +
        float2(down.uv[0] - v.uv[0], down.uv[1] - v.uv[1]) * moved.y;
    return {float4(pixel / scale + origin, 0, 1), uv, float4(v.color[0], v.color[1], v.color[2], v.color[3]) / 255};
}

fragment float4 gui_fragment(gui_varyings in [[stage_in]],
    texture2d<float> image [[texture(IW_IMAGE_TEXTURE)]],
    sampler filter [[sampler(IW_IMAGE_SAMPLER)]],
    constant float &lodbias [[buffer(IW_LODBIAS)]])
{
    return image.sample(filter, in.uv, bias(lodbias)) * in.color;
}
