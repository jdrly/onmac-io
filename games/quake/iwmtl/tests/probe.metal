#include <metal_stdlib>

using namespace metal;

#include "skin.h"

constexpr sampler texel_sampler(filter::nearest, mip_filter::nearest, address::clamp_to_edge);

kernel void probe_cube(texturecube<float> image [[texture(0)]], constant float4 *points [[buffer(0)]],
    device float4 *texels [[buffer(1)]], uint id [[thread_position_in_grid]])
{
    texels[id] = image.sample(texel_sampler, points[id].xyz, level(points[id].w));
}

kernel void probe_array(texture2d_array<float> image [[texture(0)]], constant float4 *points [[buffer(0)]],
    device float4 *texels [[buffer(1)]], uint id [[thread_position_in_grid]])
{
    texels[id] = image.sample(texel_sampler, points[id].xy, uint(points[id].z), level(points[id].w));
}

template <typename bonevert>
static void probe_skin(const device bonevert *vertices, const device float4 *joints, constant uint *range, device float4 *output, uint2 at)
{
    uint2 poses = uint2(at.y, (at.y + 1) % range[1]) * range[0];
    model_poses skinned = skin(vertices[at.x], joints, poses, range[0] * range[1]);
    output += (at.y * range[2] + at.x) * 4;
    output[0] = float4(skinned.from.place, 1);
    output[1] = float4(skinned.from.normal, 0);
    output[2] = float4(skinned.to.place, 1);
    output[3] = float4(skinned.to.normal, 0);
}

kernel void probe_md5(const device float4 *joints [[buffer(0)]], const device iw_bonevert4 *vertices [[buffer(1)]],
    constant uint *range [[buffer(2)]], device float4 *output [[buffer(3)]], uint2 at [[thread_position_in_grid]])
{
    probe_skin(vertices, joints, range, output, at);
}

kernel void probe_md5_heavy(const device float4 *joints [[buffer(0)]], const device iw_bonevert8 *vertices [[buffer(1)]],
    constant uint *range [[buffer(2)]], device float4 *output [[buffer(3)]], uint2 at [[thread_position_in_grid]])
{
    probe_skin(vertices, joints, range, output, at);
}
