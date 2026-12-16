/*
 * hud.metal - 2D HUD image and circle MSL shaders (mirrors hud_draw_image.* and hud_draw_circle.*).
 * License: GPL-2.0-or-later
 */

#include "q1_common.h"

Q1M_FC_DECL(bool, hud_mixed_sampling, Q1M_FC_HUD_MIXED_SAMPLING);
Q1M_FC_DECL(bool, hud_premult_alpha_hack, Q1M_FC_HUD_PREMULT_ALPHA_HACK);

struct HudImageVertIn {
	float2 position [[attribute(0)]];
	float2 texCoord [[attribute(1)]];
	float4 colour   [[attribute(2)]];
	int    flags    [[attribute(3)]];
};

struct HudImageVaryings {
	float4 position  [[position]];
	float2 texCoord  [[user(loc0)]];
	float4 colour    [[user(loc1)]];
	float  alphaTest [[user(loc2)]];
	int    isNearest [[user(loc3), flat]];
};

struct HudCircleVertIn {
	float2 position [[attribute(0)]];
};

struct HudCircleVaryings {
	float4 position [[position]];
};

vertex HudImageVaryings hud_image_vs(
	HudImageVertIn in               [[stage_in]],
	constant Q1M_FrameConstants &fc [[buffer(Q1M_BUF_FRAME_CONSTANTS)]])
{
	const bool mixedSampling = Q1M_FC_VAL(hud_mixed_sampling, false);

	HudImageVaryings out;
	out.position = float4(in.position, 0.0f, 1.0f);
	out.texCoord = in.texCoord;
	out.colour = in.colour;
	out.isNearest = (mixedSampling && (in.flags & Q1M_IMAGEPROG_FLAGS_NEAREST) != 0) ? 1 : 0;
	out.alphaTest = float((in.flags & Q1M_IMAGEPROG_FLAGS_TEXT) * fc.r_alphatestfont + (in.flags & Q1M_IMAGEPROG_FLAGS_ALPHATEST));
	return out;
}

fragment float4 hud_image_fs(
	HudImageVaryings in      [[stage_in]],
	texture2d<float> hudTex  [[texture(Q1M_TEX_HUD_IMAGE)]],
	sampler defaultSamp      [[sampler(Q1M_SAMP_DEFAULT)]],
	sampler nearestSamp      [[sampler(Q1M_SAMP_NEAREST)]])
{
	const bool mixedSampling = Q1M_FC_VAL(hud_mixed_sampling, false);
	const bool premultHack = Q1M_FC_VAL(hud_premult_alpha_hack, false);

	float4 texColor;
	if (mixedSampling && in.isNearest != 0) {
		texColor = hudTex.sample(nearestSamp, in.texCoord);
	} else {
		texColor = hudTex.sample(defaultSamp, in.texCoord);
	}

	if (in.alphaTest != 0.0f && texColor.a < 0.666f) {
		discard_fragment();
	}

	if (premultHack) {
		texColor.rgb *= texColor.a;
	}

	return texColor * in.colour;
}

vertex HudCircleVaryings hud_circle_vs(
	HudCircleVertIn in                [[stage_in]],
	constant Q1M_HudCircleUniforms &u [[buffer(Q1M_BUF_PUSH_CONSTANTS)]])
{
	HudCircleVaryings out;
	out.position = u.matrix * float4(in.position, 0.0f, 1.0f);
	return out;
}

fragment float4 hud_circle_fs(
	constant Q1M_HudCircleUniforms &u [[buffer(Q1M_BUF_PUSH_CONSTANTS)]])
{
	return u.color;
}
