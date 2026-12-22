#include <metal_stdlib>
#include "shaders.h"

using namespace metal;

#include "skin.h"

static_assert(sizeof(glvert_t) == 36, "glvert_t must match C");
static_assert(sizeof(iw_instance) == 64, "iw_instance must match C");
static_assert(sizeof(iw_model) == 96, "iw_model must match C");
static_assert(sizeof(iw_bonevert4) == 80 && sizeof(iw_bonevert8) == 148, "skeletons must match C");
static_assert(sizeof(gpulightbuffer_t) == 2404, "gpulightbuffer_t must match C");

struct world_varyings {
    float4 position [[position]];
    float4 place;
    float2 uv;
    float2 light;
    float4 styles [[flat]];
    float tap [[flat]];
    uint flags [[flat]];
    uint call [[flat]];
    float alpha [[flat]];
};

struct material {
    texture2d<float> image, glow, lightmap;
    sampler filter;
};

struct sky_varyings {
    float4 position [[position]];
    float3 way;
    uint call [[flat]];
};

struct sky_material {
    texturecube<float> image, glow;
    texture2d<float> lightmap;
    sampler filter;
};

struct skybox_varyings {
    float4 position [[position]];
    float2 uv;
};

struct model_varyings {
    float4 position [[position]];
    float3 place;
    float2 uv;
    float3 light;
    float alpha [[flat]];
    float veil [[flat]];
};

struct cluster_map {
    texture3d<uint> cells;
};

static float style(constant gpulightbuffer_t &frame, uint index)
{
    return index < IW_STYLES ? frame.lightstyles[index] : 1;
}

static float4 place(float3 point, const device float *matrix)
{
    float4 local(point, 1);
    float4 world(0, 0, 0, 1);
    for (int row = 0; row < 3; ++row)
        world[row] = dot(local, float4(matrix[row * 4], matrix[row * 4 + 1], matrix[row * 4 + 2], matrix[row * 4 + 3]));
    return world;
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
    float4 world = place(float3(v.pos[0], v.pos[1], v.pos[2]), instance.world), position = viewproj * world;
    position.z += instance.bias;
    float4 offset(world.xyz - float3(frame.origin[0], frame.origin[1], frame.origin[2]), position.w);
    uint second = v.styles >> 8 & 255, third = v.styles >> 16 & 255, taps = second == 255 ? 1 : third == 255 ? 2 : 3;
    float4 styles(style(frame, v.styles & 255), style(frame, second), style(frame, third), style(frame, v.styles >> 24));
    return {position, offset, float2(v.st[0], v.st[1]), float2(v.st[2], v.st[3]), styles, v.lmofs, taps | (call.glow ? 4 : 0),
        base, call.alpha};
}

static float3 baked_light(world_varyings in, texture2d<float> lightmap)
{
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    float4 light = lightmap.sample(smooth, in.light, level(0));
    uint taps = in.flags & 3;
    if (taps == 1)
        return light.rgb * in.styles.x;
    float4 second = lightmap.sample(smooth, float2(in.light.x + in.tap, in.light.y), level(0));
    if (taps == 2)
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

static float3 fog(float3 color, float3 offset, constant gpulightbuffer_t &frame)
{
    if (frame.fogdata[3] <= 0)
        return color;
    float clear = saturate(exp2(-frame.fogdata[3] * dot(offset, offset)));
    return mix(float3(frame.fogdata[0], frame.fogdata[1], frame.fogdata[2]), color, clear);
}

static float2 warp(float2 uv, constant gpulightbuffer_t &frame)
{
    return uv * 2 + 0.125f * sin(uv.yx * (2 * M_PI_F) + frame.time);
}

static float4 solid(world_varyings in, float2 uv, texture2d<float> image, texture2d<float> glow, texture2d<float> lightmap,
    sampler filter, float lodbias, constant gpulightbuffer_t &frame, texture3d<uint> clusters)
{
    float4 color = image.sample(filter, uv, bias(lodbias));
    float3 light = lighting(in, surface(in, frame), lightmap, frame, clusters);
    float3 lit = mix(color.rgb, color.rgb * light, color.a);
    if (in.flags & 4)
        lit += glow.sample(filter, uv, bias(lodbias)).rgb;
    return float4(fog(saturate(lit), in.place.xyz, frame), in.alpha);
}

static float4 cutout(world_varyings in, texture2d<float> image, texture2d<float> glow, texture2d<float> lightmap,
    sampler filter, float lodbias, constant gpulightbuffer_t &frame, texture3d<uint> clusters)
{
    float4 color = image.sample(filter, in.uv, bias(lodbias));
    tangents plane = surface(in, frame);
    if (color.a < 0.666)
        discard_fragment();
    float3 lit = color.rgb * lighting(in, plane, lightmap, frame, clusters);
    if (in.flags & 4)
        lit += glow.sample(filter, in.uv, bias(lodbias)).rgb;
    return float4(fog(saturate(lit), in.place.xyz, frame), 1);
}

static float4 water(world_varyings in, texture2d<float> image, sampler filter, float lodbias,
    constant gpulightbuffer_t &frame)
{
    float4 color = image.sample(filter, warp(in.uv, frame), bias(lodbias));
    return float4(fog(color.rgb, in.place.xyz, frame), color.a * in.alpha);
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
    return solid(in, in.uv, image, glow, lightmap, filter, lodbias, frame, clusters);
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
    return solid(in, in.uv, m.image, m.glow, m.lightmap, m.filter, lodbias, frame, clusters.cells);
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

fragment float4 world_water_fragment(world_varyings in [[stage_in]],
    texture2d<float> image [[texture(IW_IMAGE_TEXTURE)]],
    sampler filter [[sampler(IW_IMAGE_SAMPLER)]],
    constant float &lodbias [[buffer(IW_LODBIAS)]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_LIGHTS)]])
{
    return water(in, image, filter, lodbias, frame);
}

fragment float4 world_lit_water_fragment(world_varyings in [[stage_in]],
    texture2d<float> image [[texture(IW_IMAGE_TEXTURE)]],
    texture2d<float> glow [[texture(IW_WORLD_GLOW)]],
    texture2d<float> lightmap [[texture(IW_WORLD_LIGHTMAP)]],
    texture3d<uint> clusters [[texture(IW_WORLD_CLUSTERS)]],
    sampler filter [[sampler(IW_IMAGE_SAMPLER)]],
    constant float &lodbias [[buffer(IW_LODBIAS)]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_LIGHTS)]])
{
    return solid(in, warp(in.uv, frame), image, glow, lightmap, filter, lodbias, frame, clusters);
}

fragment float4 batch_water_fragment(world_varyings in [[stage_in]],
    const device material *materials [[buffer(IW_WORLD_MATERIALS)]],
    constant float &lodbias [[buffer(IW_LODBIAS)]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_LIGHTS)]])
{
    const device material &m = materials[in.call];
    return water(in, m.image, m.filter, lodbias, frame);
}

fragment float4 batch_lit_water_fragment(world_varyings in [[stage_in]],
    const device material *materials [[buffer(IW_WORLD_MATERIALS)]],
    constant cluster_map &clusters [[buffer(IW_BATCH_CLUSTERS)]],
    constant float &lodbias [[buffer(IW_LODBIAS)]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_LIGHTS)]])
{
    const device material &m = materials[in.call];
    return solid(in, warp(in.uv, frame), m.image, m.glow, m.lightmap, m.filter, lodbias, frame, clusters.cells);
}

vertex sky_varyings sky_vertex(uint id [[vertex_id]], uint which [[instance_id]], uint base [[base_instance]],
    const device glvert_t *vertices [[buffer(IW_WORLD_VERTICES)]],
    const device iw_instance *instances [[buffer(IW_WORLD_INSTANCES)]],
    const device iw_call *calls [[buffer(IW_WORLD_CALLS)]],
    constant float4x4 &viewproj [[buffer(IW_WORLD_VIEW)]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_STYLES)]])
{
    const device glvert_t &v = vertices[id];
    float4 world = place(float3(v.pos[0], v.pos[1], v.pos[2]), instances[calls[base].instance + which - base].world);
    return {viewproj * world, world.xyz - float3(frame.origin[0], frame.origin[1], frame.origin[2]), base};
}

static float4 sky_fog(float3 color, constant gpulightbuffer_t &frame)
{
    return float4(mix(color, float3(frame.skyfogdata[0], frame.skyfogdata[1], frame.skyfogdata[2]), frame.skyfogdata[3]), 1);
}

static float4 layered_sky(float3 way, texture2d<float> back, texture2d<float> front, sampler filter,
    constant gpulightbuffer_t &frame)
{
    float2 uv = normalize(float3(way.xy, way.z * 3)).xy * (189.0f / 64);
    float4 color = back.sample(filter, uv + frame.time / 16), cloud = front.sample(filter, uv + frame.time / 8);
    return sky_fog(mix(color.rgb, cloud.rgb, cloud.a), frame);
}

static float4 cube_sky(float3 way, texturecube<float> image, sampler filter, constant gpulightbuffer_t &frame)
{
    return sky_fog(image.sample(filter, float3(-way.y, way.z, way.x)).rgb, frame);
}

static float4 windy_sky(float3 way, texturecube<float> image, sampler filter, constant gpulightbuffer_t &frame)
{
    float3 dir = normalize(float3(-way.y, way.z, way.x)), wind(frame.winddir[0], frame.winddir[1], frame.winddir[2]);
    float phase = frame.windphase, blend = abs(phase * 2);
    float4 color = image.sample(filter, dir), first = image.sample(filter, dir + phase * wind);
    float4 second = image.sample(filter, dir + (fract(phase) - 0.5f) * wind);
    first.a *= 1 - blend;
    second.a *= blend;
    return sky_fog(color.rgb * (1 - first.a - second.a) + first.rgb * first.a + second.rgb * second.a, frame);
}

fragment float4 layered_sky_fragment(sky_varyings in [[stage_in]],
    texture2d<float> back [[texture(IW_IMAGE_TEXTURE)]],
    texture2d<float> front [[texture(IW_WORLD_GLOW)]],
    sampler filter [[sampler(IW_IMAGE_SAMPLER)]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_LIGHTS)]])
{
    return layered_sky(in.way, back, front, filter, frame);
}

fragment float4 batch_layered_sky_fragment(sky_varyings in [[stage_in]],
    const device material *materials [[buffer(IW_WORLD_MATERIALS)]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_LIGHTS)]])
{
    const device material &m = materials[in.call];
    return layered_sky(in.way, m.image, m.glow, m.filter, frame);
}

fragment float4 cube_sky_fragment(sky_varyings in [[stage_in]],
    texturecube<float> image [[texture(IW_IMAGE_TEXTURE)]],
    sampler filter [[sampler(IW_IMAGE_SAMPLER)]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_LIGHTS)]])
{
    return cube_sky(in.way, image, filter, frame);
}

fragment float4 windy_sky_fragment(sky_varyings in [[stage_in]],
    texturecube<float> image [[texture(IW_IMAGE_TEXTURE)]],
    sampler filter [[sampler(IW_IMAGE_SAMPLER)]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_LIGHTS)]])
{
    return windy_sky(in.way, image, filter, frame);
}

fragment float4 batch_cube_sky_fragment(sky_varyings in [[stage_in]],
    const device sky_material *materials [[buffer(IW_WORLD_MATERIALS)]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_LIGHTS)]])
{
    const device sky_material &m = materials[in.call];
    return cube_sky(in.way, m.image, m.filter, frame);
}

fragment float4 batch_windy_sky_fragment(sky_varyings in [[stage_in]],
    const device sky_material *materials [[buffer(IW_WORLD_MATERIALS)]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_LIGHTS)]])
{
    const device sky_material &m = materials[in.call];
    return windy_sky(in.way, m.image, m.filter, frame);
}

constant float3 fronts[] = {float3(1, 0, 0), float3(0, 1, 0), float3(-1, 0, 0), float3(0, -1, 0), float3(0, 0, 1), float3(0, 0, -1)};
constant float3 rights[] = {float3(0, -1, 0), float3(1, 0, 0), float3(0, 1, 0), float3(-1, 0, 0), float3(0, -1, 0), float3(0, -1, 0)};
constant float3 tops[] = {float3(0, 0, 1), float3(0, 0, 1), float3(0, 0, 1), float3(0, 0, 1), float3(-1, 0, 0), float3(1, 0, 0)};

vertex skybox_varyings skybox_vertex(uint id [[vertex_id]], constant float4x4 &viewproj [[buffer(IW_WORLD_VIEW)]])
{
    float2 uv(id & 1, id >> 1 & 1);
    uint face = id >> 2;
    float4 position = viewproj * float4(fronts[face] + rights[face] * (uv.x * 2 - 1) + tops[face] * (1 - uv.y * 2), 0);
    return {float4(position.xy, 0, position.w), uv};
}

fragment float4 skybox_fragment(skybox_varyings in [[stage_in]],
    texture2d<float> image [[texture(IW_IMAGE_TEXTURE)]],
    sampler filter [[sampler(IW_IMAGE_SAMPLER)]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_LIGHTS)]])
{
    float2 size(image.get_width(), image.get_height());
    return sky_fog(image.sample(filter, (in.uv * (size - 1) + 0.5f) / size).rgb, frame);
}

static model_pose mdl_pose(uint2 data)
{
    return {float3(uint3(data.x, data.x >> 8, data.x >> 16) & uint3(255)), unpack_snorm4x8_to_float(data.y).xyz};
}

static model_pose md3_pose(uint2 data)
{
    int3 point = int3(uint3(data.x, data.x >> 16, data.y) & uint3(65535)) - int3(32768);
    float2 angles = float2(uint2(data.y >> 16, data.y >> 24) & uint2(255)) * (2 * M_PI_F / 255);
    float2 around = sin(angles), along = cos(angles);
    return {float3(point), float3(along.y * around.x, around.y * around.x, along.x)};
}

static float shade(float3 normal, float3 toward)
{
    float facing = dot(normal, toward);
    return facing < 0 ? 1 + facing * (13.0f / 44) : 1 + facing;
}

static model_varyings pose_model(model_pose from, model_pose to, float2 uv, float veil, const device iw_model &m,
    constant float4x4 &viewproj, constant gpulightbuffer_t &frame)
{
    float4 world = place(mix(from.place, to.place, m.blend), m.world);
    float3 toward(m.shade[0], m.shade[1], m.shade[2]);
    float3 light = float3(m.light[0], m.light[1], m.light[2]) * mix(shade(from.normal, toward), shade(to.normal, toward), m.blend);
    return {viewproj * world, world.xyz - float3(frame.origin[0], frame.origin[1], frame.origin[2]), uv,
        clamp(light, float3(0), float3(m.limit)), m.alpha, veil};
}

vertex model_varyings mdl_vertex(uint id [[vertex_id]], uint which [[instance_id]],
    const device uint2 *poses [[buffer(IW_MODEL_POSES)]],
    const device float2 *uvs [[buffer(IW_MODEL_VERTS)]],
    const device iw_model *models [[buffer(IW_MODEL_INSTANCES)]],
    constant float4x4 &viewproj [[buffer(IW_WORLD_VIEW)]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_STYLES)]])
{
    const device iw_model &m = models[which];
    return pose_model(mdl_pose(poses[m.poses[0] + id]), mdl_pose(poses[m.poses[1] + id]), uvs[id], 0, m, viewproj, frame);
}

vertex model_varyings md3_vertex(uint id [[vertex_id]], uint which [[instance_id]],
    const device uint2 *poses [[buffer(IW_MODEL_POSES)]],
    const device float2 *uvs [[buffer(IW_MODEL_VERTS)]],
    const device iw_model *models [[buffer(IW_MODEL_INSTANCES)]],
    constant float4x4 &viewproj [[buffer(IW_WORLD_VIEW)]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_STYLES)]])
{
    const device iw_model &m = models[which];
    return pose_model(md3_pose(poses[m.poses[0] + id]), md3_pose(poses[m.poses[1] + id]), uvs[id], 1, m, viewproj, frame);
}

template <typename bonevert>
static model_varyings bone_model(const device bonevert &v, const device float4 *joints, const device iw_model &m,
    constant float4x4 &viewproj, constant gpulightbuffer_t &frame)
{
    model_poses poses = skin(v, joints, uint2(m.poses[0], m.poses[1]), m.bind);
    return pose_model(poses.from, poses.to, float2(v.st[0], v.st[1]), 0, m, viewproj, frame);
}

vertex model_varyings md5_vertex(uint id [[vertex_id]], uint which [[instance_id]],
    const device float4 *joints [[buffer(IW_MODEL_POSES)]],
    const device iw_bonevert4 *vertices [[buffer(IW_MODEL_VERTS)]],
    const device iw_model *models [[buffer(IW_MODEL_INSTANCES)]],
    constant float4x4 &viewproj [[buffer(IW_WORLD_VIEW)]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_STYLES)]])
{
    return bone_model(vertices[id], joints, models[which], viewproj, frame);
}

vertex model_varyings md5_heavy_vertex(uint id [[vertex_id]], uint which [[instance_id]],
    const device float4 *joints [[buffer(IW_MODEL_POSES)]],
    const device iw_bonevert8 *vertices [[buffer(IW_MODEL_VERTS)]],
    const device iw_model *models [[buffer(IW_MODEL_INSTANCES)]],
    constant float4x4 &viewproj [[buffer(IW_WORLD_VIEW)]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_STYLES)]])
{
    return bone_model(vertices[id], joints, models[which], viewproj, frame);
}

vertex float4 skeleton_vertex(uint id [[vertex_id]], const device packed_float3 *points [[buffer(IW_SKELETON_POINTS)]],
    constant float4x4 &viewproj [[buffer(IW_WORLD_VIEW)]])
{
    return viewproj * float4(float3(points[id]), 1);
}

fragment float4 skeleton_fragment()
{
    return float4(1, 0, 1, 1);
}

static float4 finish_model(model_varyings in, float3 lit, float alpha, texture2d<float> glow, sampler filter, float lodbias,
    uint shine, constant gpulightbuffer_t &frame)
{
    if (shine)
        lit += glow.sample(filter, in.uv, bias(lodbias)).rgb;
    return float4(fog(saturate(lit), in.place, frame), in.alpha * mix(1.0f, alpha, in.veil));
}

fragment float4 model_fragment(model_varyings in [[stage_in]],
    texture2d<float> image [[texture(IW_IMAGE_TEXTURE)]],
    texture2d<float> glow [[texture(IW_WORLD_GLOW)]],
    sampler filter [[sampler(IW_IMAGE_SAMPLER)]],
    constant float &lodbias [[buffer(IW_LODBIAS)]],
    constant uint &shine [[buffer(IW_MODEL_GLOW)]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_LIGHTS)]])
{
    float4 color = image.sample(filter, in.uv, bias(lodbias));
    return finish_model(in, mix(color.rgb, color.rgb * in.light, color.a), color.a, glow, filter, lodbias, shine, frame);
}

fragment float4 model_cutout_fragment(model_varyings in [[stage_in]],
    texture2d<float> image [[texture(IW_IMAGE_TEXTURE)]],
    texture2d<float> glow [[texture(IW_WORLD_GLOW)]],
    sampler filter [[sampler(IW_IMAGE_SAMPLER)]],
    constant float &lodbias [[buffer(IW_LODBIAS)]],
    constant uint &shine [[buffer(IW_MODEL_GLOW)]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_LIGHTS)]])
{
    float4 color = image.sample(filter, in.uv, bias(lodbias));
    if (color.a < 0.666)
        discard_fragment();
    return finish_model(in, color.rgb * in.light, color.a, glow, filter, lodbias, shine, frame);
}
