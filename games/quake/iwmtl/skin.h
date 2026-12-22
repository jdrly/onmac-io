#ifndef IWMTL_SKIN_H
#define IWMTL_SKIN_H

#include "layout.h"

struct model_pose {
    float3 place, normal;
};

struct model_poses {
    model_pose from, to;
};

static float3 unit(float3 normal)
{
    float size = dot(normal, normal);
    return size > 1e-4f ? normal * rsqrt(size) : float3(0);
}

template <typename bonevert>
static model_poses skin(const device bonevert &v, const device float4 *joints, uint2 poses, uint bind)
{
    float3 normal(v.normal[0], v.normal[1], v.normal[2]), places[2] = {float3(0), float3(0)}, normals[2] = {float3(0), float3(0)};
    uint sides = poses.x == poses.y ? 1 : 2;
    for (uint i = 0; i < sizeof(v.joints); ++i) {
        float4 point(v.points[i * 4], v.points[i * 4 + 1], v.points[i * 4 + 2], v.points[i * 4 + 3]);
        if (point.w == 0)
            continue;
        uint joint = v.joints[i];
        const device float4 *back = joints + (bind + joint) * 3;
        float3 local = float3(dot(back[0].xyz, normal), dot(back[1].xyz, normal), dot(back[2].xyz, normal)) * point.w;
        for (uint side = 0; side < sides; ++side) {
            const device float4 *bone = joints + (poses[side] + joint) * 3;
            float4 across = bone[0], along = bone[1], up = bone[2];
            places[side] += float3(dot(across, point), dot(along, point), dot(up, point));
            normals[side] += float3(dot(across.xyz, local), dot(along.xyz, local), dot(up.xyz, local));
        }
    }
    model_pose from = {places[0], unit(normals[0])};
    if (sides == 1)
        return {from, from};
    return {from, {places[1], unit(normals[1])}};
}

#endif
