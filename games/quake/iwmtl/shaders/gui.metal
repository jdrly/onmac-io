#include <metal_stdlib>
#include "shaders.h"

using namespace metal;

static_assert(sizeof(guivertex_t) == 20, "guivertex_t must match C");

constant uint corners[] = {0, 1, 2, 0, 2, 3};

struct gui_varyings {
    float4 position [[position]];
    float2 uv;
    float4 color;
};

vertex gui_varyings gui_vertex(uint id [[vertex_id]],
    const device guivertex_t *vertices [[buffer(IW_GUI_VERTICES)]])
{
    const device guivertex_t &v = vertices[id / 6 * 4 + corners[id % 6]];
    return {float4(v.pos[0], v.pos[1], 0, 1), float2(v.uv[0], v.uv[1]),
        float4(v.color[0], v.color[1], v.color[2], v.color[3]) / 255};
}

fragment float4 gui_fragment(gui_varyings in [[stage_in]],
    texture2d<float> image [[texture(IW_GUI_TEXTURE)]],
    sampler filter [[sampler(IW_GUI_SAMPLER)]],
    constant float &lodbias [[buffer(IW_GUI_LODBIAS)]])
{
    return image.sample(filter, in.uv, bias(lodbias)) * in.color;
}
