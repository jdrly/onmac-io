/*
 * outline.metal - World geometry normal/depth edge-detection MSL shaders (mirrors fx_world_geometry.*).
 * License: GPL-2.0-or-later
 */

#include "q1_common.h"

struct OutlineVertIn {
	float2 position [[attribute(0)]];
	float2 texCoord [[attribute(1)]];
};

static inline float4 q1m_texel_fetch_zero(texture2d<float> tex, int2 coords, int2 dims)
{
	if (coords.x < 0 || coords.y < 0 || coords.x >= dims.x || coords.y >= dims.y) {
		return float4(0.0f);
	}
	return tex.read(uint2(coords), 0);
}

static inline bool q1m_vec_nequ(float3 a, float3 b, float threshold)
{
	return dot(a, b) < threshold;
}

vertex Q1M_PostVaryings outline_vs(OutlineVertIn in [[stage_in]])
{
	Q1M_PostVaryings out;
	out.position = float4(in.position, 0.0f, 1.0f);
	out.texCoord = in.texCoord;
	return out;
}

fragment float4 outline_fs(
	Q1M_PostVaryings in              [[stage_in]],
	constant Q1M_FrameConstants &fc  [[buffer(Q1M_BUF_FRAME_CONSTANTS)]],
	constant Q1M_OutlineUniforms &u  [[buffer(Q1M_BUF_PUSH_CONSTANTS)]],
	texture2d<float> normal_texture  [[texture(Q1M_TEX_WORLD_NORMALS)]])
{
	int2 dims = int2(int(normal_texture.get_width()), int(normal_texture.get_height()));
	int2 coords = int2(int(in.texCoord.x * float(fc.r_width)), int(in.texCoord.y * float(fc.r_height)));

	int scale = max(1, int(u.outline_scale));
	int2 offset_x = int2(scale, 0);
	int2 offset_y = int2(0, scale);

	float4 center = q1m_texel_fetch_zero(normal_texture, coords, dims);
	float4 left   = q1m_texel_fetch_zero(normal_texture, coords - offset_x, dims);
	float4 right  = q1m_texel_fetch_zero(normal_texture, coords + offset_x, dims);
	float4 up     = q1m_texel_fetch_zero(normal_texture, coords - offset_y, dims);
	float4 down   = q1m_texel_fetch_zero(normal_texture, coords + offset_y, dims);

	bool ignore = (center.a == left.a) && (center.a == right.a) && (center.a == up.a) && (center.a == down.a);
	if (ignore || center.a == 0.0f) {
		return float4(0.0f);
	}

	float3 outlineColor = float3(u.outline_color);
	float normalThresh = u.outline_normal_threshold;
	if ((left.a  != 0.0f && q1m_vec_nequ(center.rgb, left.rgb, normalThresh))  ||
		(right.a != 0.0f && q1m_vec_nequ(center.rgb, right.rgb, normalThresh)) ||
		(up.a    != 0.0f && q1m_vec_nequ(center.rgb, up.rgb, normalThresh))    ||
		(down.a  != 0.0f && q1m_vec_nequ(center.rgb, down.rgb, normalThresh))) {
		return float4(outlineColor, 1.0f);
	}

	bool z_diff  = fc.r_zFar * abs((right.a - center.a) - (center.a - left.a)) > u.outline_depth_threshold;
	bool z_diff2 = fc.r_zFar * abs((down.a - center.a) - (center.a - up.a)) > u.outline_depth_threshold;

	if ((left.a != 0.0f && right.a != 0.0f && z_diff) ||
		(down.a != 0.0f && up.a != 0.0f && z_diff2)) {
		return float4(outlineColor, 1.0f);
	}

	return float4(0.0f);
}
