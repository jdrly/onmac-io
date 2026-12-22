#include <metal_stdlib>
#include "shaders.h"

using namespace metal;

#include "palette.h"

kernel void palette_init(uint3 cell [[thread_position_in_grid]], uint lane [[thread_index_in_threadgroup]],
    uint3 lanes [[threads_per_threadgroup]],
    constant uint *palette [[buffer(IW_INIT_COLORS)]],
    constant uint &metric [[buffer(IW_INIT_METRIC)]],
    texture3d<uint, access::write> table [[texture(IW_INIT_TABLE)]])
{
    threadgroup iw_shade colors[IW_PALETTE_SIZE];
    for (uint index = lane; index < IW_PALETTE_SIZE; index += lanes.x)
        colors[index] = iw_measure(iw_unpack(palette[index]), metric);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    iw_shade wanted = iw_measure(iw_cell(cell.x, cell.y, cell.z), metric);
    float nearest = INFINITY;
    uint best = 0;
    for (uint index = 0; index < IW_PALETTE_SIZE; ++index) {
        float distance = iw_distance(wanted, colors[index], metric);
        if (distance < nearest) {
            nearest = distance;
            best = index;
        }
    }
    table.write(uint4(best), cell);
}

kernel void palette_postprocess(uint index [[thread_position_in_grid]],
    constant uint *palette [[buffer(IW_REMAP_COLORS)]],
    constant iw_grade &grade [[buffer(IW_REMAP_GRADE)]],
    device uint *remapped [[buffer(IW_REMAPPED)]])
{
    iw_shade color = iw_unpack(palette[index]);
    remapped[index] = iw_pack(iw_regrade(color.x, grade.blend[0], grade.blend[3], grade.gamma, grade.contrast),
        iw_regrade(color.y, grade.blend[1], grade.blend[3], grade.gamma, grade.contrast),
        iw_regrade(color.z, grade.blend[2], grade.blend[3], grade.gamma, grade.contrast));
}
