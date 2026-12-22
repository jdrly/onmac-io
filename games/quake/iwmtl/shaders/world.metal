#include <metal_stdlib>
#include "shaders.h"

using namespace metal;

static_assert(sizeof(glvert_t) == 36, "glvert_t must match C");
static_assert(sizeof(iw_instance) == 64, "iw_instance must match C");

struct world_varyings {
    float4 position [[position]];
    float2 uv;
    float2 light;
    float tap [[flat]];
    uint taps [[flat]];
    uint call [[flat]];
    uint glow [[flat]];
};

struct material {
    texture2d<float> image, glow, lightmap;
    sampler filter;
};

vertex world_varyings world_vertex(uint id [[vertex_id]], uint which [[instance_id]], uint base [[base_instance]],
    const device glvert_t *vertices [[buffer(IW_WORLD_VERTICES)]],
    const device iw_instance *instances [[buffer(IW_WORLD_INSTANCES)]],
    const device iw_call *calls [[buffer(IW_WORLD_CALLS)]],
    constant float4x4 &viewproj [[buffer(IW_WORLD_VIEW)]])
{
    const device glvert_t &v = vertices[id];
    const device iw_call &call = calls[base];
    const device iw_instance &instance = instances[call.instance + which - base];
    float4 local(v.pos[0], v.pos[1], v.pos[2], 1);
    float4 world(0, 0, 0, 1);
    for (int row = 0; row < 3; ++row)
        world[row] = dot(local, float4(instance.world[row * 4], instance.world[row * 4 + 1],
            instance.world[row * 4 + 2], instance.world[row * 4 + 3]));
    float4 position = viewproj * world;
    position.z += instance.bias;
    uint taps = (v.styles >> 8 & 255) == 255 ? 1 : (v.styles >> 16 & 255) == 255 ? 2 : 3;
    return {position, float2(v.st[0], v.st[1]), float2(v.st[2], v.st[3]), v.lmofs, taps, base, call.glow};
}

static float3 lighting(world_varyings in, texture2d<float> lightmap)
{
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    float4 light = lightmap.sample(smooth, in.light, level(0));
    if (in.taps == 1)
        return light.rgb * 2;
    float4 second = lightmap.sample(smooth, float2(in.light.x + in.tap, in.light.y), level(0));
    if (in.taps == 2)
        return (light.rgb + second.rgb) * 2;
    float4 third = lightmap.sample(smooth, float2(in.light.x + in.tap * 2, in.light.y), level(0));
    float4 weights(1);
    return float3(dot(light, weights), dot(second, weights), dot(third, weights)) * 2;
}

static float4 solid(world_varyings in, texture2d<float> image, texture2d<float> glow, texture2d<float> lightmap,
    sampler filter, float lodbias)
{
    float4 color = image.sample(filter, in.uv, bias(lodbias));
    float3 lit = mix(color.rgb, color.rgb * lighting(in, lightmap), color.a);
    if (in.glow)
        lit += glow.sample(filter, in.uv, bias(lodbias)).rgb;
    return float4(saturate(lit), 1);
}

static float4 cutout(world_varyings in, texture2d<float> image, texture2d<float> glow, texture2d<float> lightmap,
    sampler filter, float lodbias)
{
    float4 color = image.sample(filter, in.uv, bias(lodbias));
    if (color.a < 0.666)
        discard_fragment();
    float3 lit = color.rgb * lighting(in, lightmap);
    if (in.glow)
        lit += glow.sample(filter, in.uv, bias(lodbias)).rgb;
    return float4(saturate(lit), 1);
}

fragment float4 world_solid_fragment(world_varyings in [[stage_in]],
    texture2d<float> image [[texture(IW_IMAGE_TEXTURE)]],
    texture2d<float> glow [[texture(IW_WORLD_GLOW)]],
    texture2d<float> lightmap [[texture(IW_WORLD_LIGHTMAP)]],
    sampler filter [[sampler(IW_IMAGE_SAMPLER)]],
    constant float &lodbias [[buffer(IW_LODBIAS)]])
{
    return solid(in, image, glow, lightmap, filter, lodbias);
}

fragment float4 world_cutout_fragment(world_varyings in [[stage_in]],
    texture2d<float> image [[texture(IW_IMAGE_TEXTURE)]],
    texture2d<float> glow [[texture(IW_WORLD_GLOW)]],
    texture2d<float> lightmap [[texture(IW_WORLD_LIGHTMAP)]],
    sampler filter [[sampler(IW_IMAGE_SAMPLER)]],
    constant float &lodbias [[buffer(IW_LODBIAS)]])
{
    return cutout(in, image, glow, lightmap, filter, lodbias);
}

fragment float4 batch_solid_fragment(world_varyings in [[stage_in]],
    const device material *materials [[buffer(IW_WORLD_MATERIALS)]],
    constant float &lodbias [[buffer(IW_LODBIAS)]])
{
    const device material &m = materials[in.call];
    return solid(in, m.image, m.glow, m.lightmap, m.filter, lodbias);
}

fragment float4 batch_cutout_fragment(world_varyings in [[stage_in]],
    const device material *materials [[buffer(IW_WORLD_MATERIALS)]],
    constant float &lodbias [[buffer(IW_LODBIAS)]])
{
    const device material &m = materials[in.call];
    return cutout(in, m.image, m.glow, m.lightmap, m.filter, lodbias);
}
