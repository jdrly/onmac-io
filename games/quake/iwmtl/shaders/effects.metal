#include <metal_stdlib>
#include "shaders.h"

using namespace metal;

#include "output.h"

static_assert(sizeof(iw_corner) == 20 && sizeof(iw_point) == 16, "effects must match C");

constant uint corners[] = {0, 1, 2, 0, 2, 3};

struct sprite_varyings {
    float4 position [[position]];
    float3 place;
    float2 uv;
};

struct particle_varyings {
    float4 position [[position]];
    float2 uv;
    float4 color [[flat]];
};

struct line_varyings {
    float4 position [[position]];
    float4 color [[flat]];
};

static float4 paint(const device iw_point &point)
{
    return float4(point.color[0], point.color[1], point.color[2], point.color[3]) / 255;
}

static float3 from_eye(float3 place, constant gpulightbuffer_t &frame)
{
    return place - float3(frame.origin[0], frame.origin[1], frame.origin[2]);
}

vertex sprite_varyings sprite_vertex(uint id [[vertex_id]],
    const device iw_corner *vertices [[buffer(IW_EFFECT_POINTS)]],
    constant float4x4 &viewproj [[buffer(IW_WORLD_VIEW)]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_STYLES)]])
{
    const device iw_corner &v = vertices[id / 6 * 4 + corners[id % 6]];
    float3 place(v.pos[0], v.pos[1], v.pos[2]);
    return {viewproj * float4(place, 1), from_eye(place, frame), float2(v.uv[0], v.uv[1])};
}

fragment float4 sprite_fragment(sprite_varyings in [[stage_in]],
    texture2d<float> image [[texture(IW_IMAGE_TEXTURE)]],
    sampler filter [[sampler(IW_IMAGE_SAMPLER)]],
    constant float &lodbias [[buffer(IW_LODBIAS)]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_LIGHTS)]])
{
    float4 color = image.sample(filter, in.uv, bias(lodbias));
    if (color.a < 0.666f)
        discard_fragment();
    return float4(dithered(fog(color.rgb, in.place, frame), in.position, frame.fogdata[3] > 0, frame), 1);
}

vertex particle_varyings particle_vertex(uint id [[vertex_id]], uint which [[instance_id]],
    const device iw_point *points [[buffer(IW_EFFECT_POINTS)]],
    constant float &size [[buffer(IW_PARTICLE_SIZE)]],
    constant float4x4 &viewproj [[buffer(IW_WORLD_VIEW)]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_STYLES)]])
{
    const device iw_point &point = points[which];
    float3 place(point.pos[0], point.pos[1], point.pos[2]);
    float2 corner = float2(id & 1, id >> 1) * 2 - 1;
    float4 position = viewproj * float4(place, 1), color = paint(point);
    position.xy += corner * (size * max(1 + position.w * 0.004f, 1.08f)) / float2(frame.slopes[0], frame.slopes[1]);
    return {position, corner, float4(fog(color.rgb, from_eye(place, frame), frame), color.a)};
}

static float3 dust(particle_varyings in, constant gpulightbuffer_t &frame)
{
    return dithered(in.color.rgb, in.position, frame.fogdata[3] > 0, frame);
}

fragment float4 square_particle_fragment(particle_varyings in [[stage_in]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_LIGHTS)]])
{
    return float4(dust(in, frame), 1);
}

fragment blended round_particle_fragment(particle_varyings in [[stage_in]],
    constant gpulightbuffer_t &frame [[buffer(IW_WORLD_LIGHTS)]])
{
    float radius = length(in.uv);
    float alpha = in.color.a * saturate((1 - radius) / fwidth(radius));
    if (alpha <= 0)
        discard_fragment();
    return veil(float4(dust(in, frame), accumulate ? alpha * 0.9f : alpha), in.position);
}

vertex line_varyings line_vertex(uint id [[vertex_id]],
    const device iw_point *points [[buffer(IW_EFFECT_POINTS)]],
    constant float4x4 &viewproj [[buffer(IW_WORLD_VIEW)]])
{
    const device iw_point &point = points[id];
    return {viewproj * float4(point.pos[0], point.pos[1], point.pos[2], 1), paint(point)};
}

fragment float4 line_fragment(line_varyings in [[stage_in]])
{
    return in.color;
}

fragment float4 resolve_fragment(float4 accum [[color(1)]], float reveal [[color(2)]])
{
    accum = min(accum, float4(65504));
    return float4(saturate(accum.rgb / max(accum.a, 1e-6f)), 1 - reveal);
}
