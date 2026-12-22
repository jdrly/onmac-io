#include <metal_stdlib>

using namespace metal;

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
