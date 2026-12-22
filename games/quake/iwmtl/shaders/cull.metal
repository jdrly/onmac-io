#include <metal_stdlib>
#include "shaders.h"

using namespace metal;

static_assert(sizeof(bmodel_draw_indirect_t) == 20, "bmodel_draw_indirect_t must match MTLDrawIndexedPrimitivesIndirectArguments");
static_assert(sizeof(bmodel_gpu_marksurf_t) == 8, "bmodel_gpu_marksurf_t must match C");
static_assert(sizeof(bmodel_gpu_surf_t) == 64, "bmodel_gpu_surf_t must match C");
static_assert(sizeof(iw_call) == 20, "iw_call must match C");
static_assert(sizeof(iw_cull) == 96, "iw_cull must match C");
static_assert(sizeof(gpulightbuffer_t) == 2412, "gpulightbuffer_t must match C");

struct batch {
    command_buffer commands;
};

kernel void clear_indirect(uint id [[thread_position_in_grid]],
    device bmodel_draw_indirect_t *commands [[buffer(IW_CULL_COMMANDS)]])
{
    commands[id].count = 0;
}

kernel void cull_mark(uint id [[thread_position_in_grid]],
    device bmodel_draw_indirect_t *commands [[buffer(IW_CULL_COMMANDS)]],
    device uint *indices [[buffer(IW_CULL_INDICES)]],
    device bmodel_gpu_surf_t *surfaces [[buffer(IW_CULL_SURFACES)]],
    const device bmodel_gpu_marksurf_t *marks [[buffer(IW_CULL_MARKS)]],
    const device uchar *vis [[buffer(IW_CULL_VIS)]],
    constant iw_cull &frame [[buffer(IW_CULL_FRAME)]])
{
    uint leafsky = marks[id].packedleafsky, leaf = leafsky >> 1;
    if ((leafsky & 1) > frame.oldskyleaf || !(vis[leaf >> 3] >> (leaf & 7) & 1))
        return;

    device bmodel_gpu_surf_t &surface = surfaces[marks[id].surfindex];
    float3 normal(surface.plane[0], surface.plane[1], surface.plane[2]);
    if (dot(normal, float3(frame.origin[0], frame.origin[1], frame.origin[2])) < surface.plane[3])
        return;
    float3 mins(surface.mins[0], surface.mins[1], surface.mins[2]);
    float3 maxs(surface.maxs[0], surface.maxs[1], surface.maxs[2]);
    for (uint i = 0; i < 16; i += 4) {
        float3 plane(frame.planes[i], frame.planes[i + 1], frame.planes[i + 2]);
        if (dot(plane, select(maxs, mins, plane < 0)) < frame.planes[i + 3])
            return;
    }
    device atomic_uint *drawn = (device atomic_uint *)&surface.framecount;
    if (atomic_exchange_explicit(drawn, frame.framecount, memory_order_relaxed) == frame.framecount)
        return;

    uint edges = max(surface.numedges, 2u), vertex_index = surface.firstvert;
    device bmodel_draw_indirect_t &command = commands[surface.texnum];
    uint offset = command.firstIndex + atomic_fetch_add_explicit((device atomic_uint *)&command.count,
        3 * (edges - 2), memory_order_relaxed);
    for (uint i = 2; i < edges; ++i) {
        indices[offset++] = vertex_index;
        indices[offset++] = vertex_index + i - 1;
        indices[offset++] = vertex_index + i;
    }
}

kernel void gather_indirect(uint id [[thread_position_in_grid]],
    const device bmodel_draw_indirect_t *commands [[buffer(IW_CULL_COMMANDS)]],
    const device iw_call *calls [[buffer(IW_CULL_CALLS)]],
    device bmodel_draw_indirect_t *draws [[buffer(IW_CULL_DRAWS)]])
{
    bmodel_draw_indirect_t draw = commands[calls[id].command];
    draw.instanceCount = draw.count ? calls[id].count : 0;
    draw.baseInstance = id;
    draws[id] = draw;
}

kernel void gather_batch(uint id [[thread_position_in_grid]],
    const device bmodel_draw_indirect_t *commands [[buffer(IW_CULL_COMMANDS)]],
    device uint *indices [[buffer(IW_CULL_INDICES)]],
    const device iw_call *calls [[buffer(IW_CULL_CALLS)]],
    constant batch &draws [[buffer(IW_CULL_DRAWS)]])
{
    render_command draw(draws.commands, id);
    draw.reset();
    const device bmodel_draw_indirect_t &command = commands[calls[id].command];
    if (command.count)
        draw.draw_indexed_primitives(primitive_type::triangle, command.count, indices + command.firstIndex,
            calls[id].count, 0, id);
}

kernel void cluster_lights(uint3 id [[thread_position_in_grid]],
    texture3d<uint, access::write> clusters [[texture(IW_CULL_CLUSTERS)]],
    constant gpulightbuffer_t &frame [[buffer(IW_CULL_LIGHTS)]],
    constant float4 *places [[buffer(IW_CULL_PLACES)]])
{
    float2 slopes(frame.slopes[0], frame.slopes[1]), tiles(IW_CLUSTERS_X, IW_CLUSTERS_Y);
    float2 low = (float2(id.xy) / tiles * 2 - 1) * slopes, high = (float2(id.xy + 1) / tiles * 2 - 1) * slopes;
    float nearest = exp2((float(id.z) - frame.zlogbias) / frame.zlogscale);
    float farthest = exp2((float(id.z + 1) - frame.zlogbias) / frame.zlogscale);
    float3 mins(min(low * nearest, low * farthest), nearest), maxs(max(high * nearest, high * farthest), farthest);
    uint2 mask(0);
    for (uint i = 0; i < frame.numlights; ++i) {
        float4 light = places[i];
        float3 outside = max(max(mins - light.xyz, light.xyz - maxs), float3(0));
        if (dot(outside, outside) < light.w * light.w)
            mask[i >> 5] |= 1u << (i & 31);
    }
    clusters.write(uint4(mask, 0, 0), id);
}
