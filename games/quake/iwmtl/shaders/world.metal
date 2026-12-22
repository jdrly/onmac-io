#include <metal_stdlib>
#include "shaders.h"

using namespace metal;

static_assert(sizeof(glvert_t) == 36, "glvert_t must match C");
static_assert(sizeof(iw_instance) == 64, "iw_instance must match C");
static_assert(sizeof(gpulightbuffer_t) == 2352, "gpulightbuffer_t must match C");

struct world_varyings {
    float4 position [[position]];
    float4 place;
    float2 uv;
    float2 light;
    float4 styles [[flat]];
    float tap [[flat]];
    uint taps [[flat]];
    uint call [[flat]];
    uint glow [[flat]];
};

struct material {
    texture2d<float> image, glow, lightmap;
    sampler filter;
};

struct cluster_map {
    texture3d<uint> cells;
};

static float style(constant gpulightbuffer_t &frame, uint index)
{
    return index < IW_STYLES ? frame.lightstyles[index] : 1;
}

vertex world_varyings world_vertex(uint id [[vertex_id]], uint which [[instance_id]], uint base [[base_instance]],
    const device glvert_t *vertices [[buffer(IW_WORLD_VERTICES)]],
    const device iw_instance *instances [[buffer(IW_WORLD_INSTANCES)]],
    const device iw_call *calls [[buffer(IW_WORLD_CALLS)]],
    constant float4x4 &viewproj [[buffer(IW_WORLD_VIEW)]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_STYLES)]])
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
    float4 place(world.xyz - float3(frame.origin[0], frame.origin[1], frame.origin[2]), position.w);
    uint second = v.styles >> 8 & 255, third = v.styles >> 16 & 255, taps = second == 255 ? 1 : third == 255 ? 2 : 3;
    float4 styles(style(frame, v.styles & 255), style(frame, second), style(frame, third), style(frame, v.styles >> 24));
    return {position, place, float2(v.st[0], v.st[1]), float2(v.st[2], v.st[3]), styles, v.lmofs, taps, base, call.glow};
}

static float3 baked_light(world_varyings in, texture2d<float> lightmap)
{
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    float4 light = lightmap.sample(smooth, in.light, level(0));
    if (in.taps == 1)
        return light.rgb * in.styles.x;
    float4 second = lightmap.sample(smooth, float2(in.light.x + in.tap, in.light.y), level(0));
    if (in.taps == 2)
        return light.rgb * in.styles.x + second.rgb * in.styles.y;
    float4 third = lightmap.sample(smooth, float2(in.light.x + in.tap * 2, in.light.y), level(0));
    return float3(dot(light, in.styles), dot(second, in.styles), dot(third, in.styles));
}

struct tangents {
    float3 across, down;
};

static tangents surface(world_varyings in, constant gpulightbuffer_t &frame)
{
    if (!frame.numlights)
        return {float3(0), float3(0)};
    return {dfdx(in.place.xyz), dfdy(in.place.xyz)};
}

static float3 dynamic_light(world_varyings in, tangents plane, constant gpulightbuffer_t &frame, texture3d<uint> clusters)
{
    int3 cell = int3(float3(in.position.x * frame.tiles[0] + frame.tiles[2], in.position.y * frame.tiles[1] + frame.tiles[3],
        log2(in.place.w) * frame.zlogscale + frame.zlogbias));
    uint2 masks = clusters.read(uint3(clamp(cell, int3(0), int3(IW_CLUSTERS_X - 1, IW_CLUSTERS_Y - 1, IW_CLUSTERS_Z - 1)))).xy;
    float3 total(0);
    if (!(masks.x | masks.y))
        return total;
    float3 normal = normalize(cross(plane.across, plane.down));
    float3 point = float3(frame.origin[0], frame.origin[1], frame.origin[2]) + in.place.xyz;
    for (uint word = 0; word < 2; ++word)
        for (uint mask = masks[word]; mask; mask &= mask - 1) {
            constant gpulight_t &light = frame.lights[word * 32 + ctz(mask)];
            float3 offset = float3(light.pos[0], light.pos[1], light.pos[2]) - point;
            float height = dot(offset, normal), radius = light.radius - abs(height);
            if (radius < light.minlight)
                continue;
            float distance = length(offset - normal * height);
            total += saturate((radius - light.minlight - distance) / 16) * max(0.0f, radius - distance) / 256 *
                float3(light.color[0], light.color[1], light.color[2]);
        }
    return total;
}

static float3 lighting(world_varyings in, tangents plane, texture2d<float> lightmap, constant gpulightbuffer_t &frame,
    texture3d<uint> clusters)
{
    float3 light = baked_light(in, lightmap);
    if (frame.numlights)
        light += max(min(dynamic_light(in, plane, frame, clusters), 1 - light), float3(0));
    return light * 2;
}

static float4 solid(world_varyings in, texture2d<float> image, texture2d<float> glow, texture2d<float> lightmap,
    sampler filter, float lodbias, constant gpulightbuffer_t &frame, texture3d<uint> clusters)
{
    float4 color = image.sample(filter, in.uv, bias(lodbias));
    float3 light = lighting(in, surface(in, frame), lightmap, frame, clusters);
    float3 lit = mix(color.rgb, color.rgb * light, color.a);
    if (in.glow)
        lit += glow.sample(filter, in.uv, bias(lodbias)).rgb;
    return float4(saturate(lit), 1);
}

static float4 cutout(world_varyings in, texture2d<float> image, texture2d<float> glow, texture2d<float> lightmap,
    sampler filter, float lodbias, constant gpulightbuffer_t &frame, texture3d<uint> clusters)
{
    float4 color = image.sample(filter, in.uv, bias(lodbias));
    tangents plane = surface(in, frame);
    if (color.a < 0.666)
        discard_fragment();
    float3 lit = color.rgb * lighting(in, plane, lightmap, frame, clusters);
    if (in.glow)
        lit += glow.sample(filter, in.uv, bias(lodbias)).rgb;
    return float4(saturate(lit), 1);
}

fragment float4 world_solid_fragment(world_varyings in [[stage_in]],
    texture2d<float> image [[texture(IW_IMAGE_TEXTURE)]],
    texture2d<float> glow [[texture(IW_WORLD_GLOW)]],
    texture2d<float> lightmap [[texture(IW_WORLD_LIGHTMAP)]],
    texture3d<uint> clusters [[texture(IW_WORLD_CLUSTERS)]],
    sampler filter [[sampler(IW_IMAGE_SAMPLER)]],
    constant float &lodbias [[buffer(IW_LODBIAS)]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_LIGHTS)]])
{
    return solid(in, image, glow, lightmap, filter, lodbias, frame, clusters);
}

fragment float4 world_cutout_fragment(world_varyings in [[stage_in]],
    texture2d<float> image [[texture(IW_IMAGE_TEXTURE)]],
    texture2d<float> glow [[texture(IW_WORLD_GLOW)]],
    texture2d<float> lightmap [[texture(IW_WORLD_LIGHTMAP)]],
    texture3d<uint> clusters [[texture(IW_WORLD_CLUSTERS)]],
    sampler filter [[sampler(IW_IMAGE_SAMPLER)]],
    constant float &lodbias [[buffer(IW_LODBIAS)]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_LIGHTS)]])
{
    return cutout(in, image, glow, lightmap, filter, lodbias, frame, clusters);
}

fragment float4 batch_solid_fragment(world_varyings in [[stage_in]],
    const device material *materials [[buffer(IW_WORLD_MATERIALS)]],
    constant cluster_map &clusters [[buffer(IW_BATCH_CLUSTERS)]],
    constant float &lodbias [[buffer(IW_LODBIAS)]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_LIGHTS)]])
{
    const device material &m = materials[in.call];
    return solid(in, m.image, m.glow, m.lightmap, m.filter, lodbias, frame, clusters.cells);
}

fragment float4 batch_cutout_fragment(world_varyings in [[stage_in]],
    const device material *materials [[buffer(IW_WORLD_MATERIALS)]],
    constant cluster_map &clusters [[buffer(IW_BATCH_CLUSTERS)]],
    constant float &lodbias [[buffer(IW_LODBIAS)]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_LIGHTS)]])
{
    const device material &m = materials[in.call];
    return cutout(in, m.image, m.glow, m.lightmap, m.filter, lodbias, frame, clusters.cells);
}
