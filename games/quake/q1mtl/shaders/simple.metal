/*
 * simple.metal - Simple 2D and 3D solid-color MSL shaders (mirrors simple.* and simple3d.*).
 * License: GPL-2.0-or-later
 */

#include "q1_common.h"

Q1M_FC_DECL(int, fog_mode, Q1M_FC_FOG_MODE);

struct Simple2DVertIn {
	float2 position [[attribute(0)]];
};

struct Simple3DVertIn {
	float3 position [[attribute(0)]];
};

struct SimpleVaryings {
	float4 position [[position]];
};

vertex SimpleVaryings simple_vs(Simple2DVertIn in [[stage_in]])
{
	SimpleVaryings out;
	out.position = float4(in.position, 0.0f, 1.0f);
	return out;
}

fragment float4 simple_fs(constant Q1M_SimpleUniforms &u [[buffer(Q1M_BUF_PUSH_CONSTANTS)]])
{
	return u.color;
}

vertex SimpleVaryings simple3d_vs(
	Simple3DVertIn in                        [[stage_in]],
	uint instance_id                         [[instance_id]],
	constant Q1M_FrameConstants &fc          [[buffer(Q1M_BUF_FRAME_CONSTANTS)]],
	device const Q1M_WorldDrawInfo *drawInfo [[buffer(Q1M_BUF_WORLD_DRAW_INFO)]])
{
	SimpleVaryings out;
	out.position = fc.projectionMatrix * drawInfo[instance_id].mvMatrix * float4(in.position, 1.0f);
	return out;
}

fragment float4 simple3d_fs(
	SimpleVaryings in               [[stage_in]],
	constant Q1M_FrameConstants &fc [[buffer(Q1M_BUF_FRAME_CONSTANTS)]],
	constant Q1M_SimpleUniforms &u  [[buffer(Q1M_BUF_PUSH_CONSTANTS)]])
{
	const int fogMode = Q1M_FC_VAL(fog_mode, Q1M_FOG_NONE);

	float4 frag_color = u.color;
	if (fogMode != Q1M_FOG_NONE) {
		frag_color = q1m_apply_fog(frag_color, in.position.z / in.position.w, fc, fogMode);
	}
	return frag_color;
}
