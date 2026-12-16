/*
 * sprite.metal - 3D sprite, particle, corona, and chat icon MSL shaders (mirrors draw_sprites.{vertex,fragment}.glsl).
 * License: GPL-2.0-or-later
 */

#include "q1_common.h"

Q1M_FC_DECL(bool, alphatest, Q1M_FC_ALPHATEST);
Q1M_FC_DECL(int, fog_mode, Q1M_FC_FOG_MODE);

struct SpriteVertIn {
	float3 position [[attribute(0)]];
	float3 texCoord [[attribute(1)]];
	float4 colour   [[attribute(2)]];
};

struct SpriteVaryings {
	float4 position [[position]];
	float3 texCoord [[user(loc0)]];
	float4 color    [[user(loc1)]];
};

vertex SpriteVaryings sprite_vs(
	SpriteVertIn in                 [[stage_in]],
	constant Q1M_FrameConstants &fc [[buffer(Q1M_BUF_FRAME_CONSTANTS)]])
{
	SpriteVaryings out;
	out.position = fc.projectionMatrix * fc.modelViewMatrix * float4(in.position, 1.0f);
	out.texCoord = in.texCoord;
	out.color = in.colour;
	return out;
}

fragment float4 sprite_fs(
	SpriteVaryings in                  [[stage_in]],
	constant Q1M_FrameConstants &fc    [[buffer(Q1M_BUF_FRAME_CONSTANTS)]],
	texture2d_array<float> materialTex [[texture(Q1M_TEX_SPRITE_ARRAY)]],
	sampler materialSamp               [[sampler(Q1M_SAMP_DEFAULT)]])
{
	const bool alphaTest = Q1M_FC_VAL(alphatest, false);
	const int fogMode = Q1M_FC_VAL(fog_mode, Q1M_FOG_NONE);

	float4 frag_color = materialTex.sample(materialSamp, in.texCoord.xy, q1m_array_layer(in.texCoord.z, materialTex.get_array_size()));
	frag_color *= in.color;

	if (alphaTest && frag_color.a < 0.3f) {
		discard_fragment();
	}

	if (fogMode != Q1M_FOG_NONE) {
		frag_color = q1m_apply_fog_blend(frag_color, in.position.z / in.position.w, fc, fogMode);
	}

	return frag_color;
}
