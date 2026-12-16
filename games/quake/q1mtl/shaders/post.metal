/*
 * post.metal - Screen post-processing, FXAA, tonemap, overlay, and Apple Silicon in-tile gamma/polyblend MSL shaders.
 * License: GPL-2.0-or-later
 */

#define Q1M_FXAA_INCLUDE_ONLY 1
#include "fxaa.metal"

Q1M_FC_DECL(bool, post_palette, Q1M_FC_POST_PALETTE);
Q1M_FC_DECL(bool, post_overlay, Q1M_FC_POST_OVERLAY);
Q1M_FC_DECL(bool, post_tonemap, Q1M_FC_POST_TONEMAP);
Q1M_FC_DECL(int, post_fxaa, Q1M_FC_POST_FXAA);

struct PostVertIn {
	float2 position [[attribute(0)]];
	float2 texCoord [[attribute(1)]];
};

static inline float4 q1m_apply_palette_gamma(float4 color, constant Q1M_FrameConstants &fc)
{
	float3 blended = (color.rgb * fc.v_blend.a + fc.v_blend.rgb) * fc.contrast;
	return float4(pow(max(blended, float3(0.0f)), float3(fc.gamma)), 1.0f);
}

vertex Q1M_PostVaryings post_vs(PostVertIn in [[stage_in]])
{
	Q1M_PostVaryings out;
	out.position = float4(in.position, 0.0f, 1.0f);
	out.texCoord = in.texCoord;
	return out;
}

constant float2 kFullscreenPos[3] = {
	float2(-1.0f, -1.0f),
	float2( 3.0f, -1.0f),
	float2(-1.0f,  3.0f)
};

constant float2 kFullscreenUV[3] = {
	float2(0.0f,  1.0f),
	float2(2.0f,  1.0f),
	float2(0.0f, -1.0f)
};

vertex Q1M_PostVaryings fullscreen_vs(uint vertex_id [[vertex_id]])
{
	Q1M_PostVaryings out;
	out.position = float4(kFullscreenPos[vertex_id], 0.0f, 1.0f);
	out.texCoord = kFullscreenUV[vertex_id];
	return out;
}

fragment float4 post_fs(
	Q1M_PostVaryings in             [[stage_in]],
	constant Q1M_FrameConstants &fc [[buffer(Q1M_BUF_FRAME_CONSTANTS)]],
	texture2d<float> baseTex        [[texture(Q1M_TEX_POST_BASE)]],
	texture2d<float> overlayTex     [[texture(Q1M_TEX_POST_OVERLAY)]],
	sampler baseSamp                [[sampler(Q1M_SAMP_DEFAULT)]],
	sampler fxaaSamp                [[sampler(Q1M_SAMP_LINEAR_CLAMP)]])
{
	const bool usePalette = Q1M_FC_VAL(post_palette, false);
	const bool useOverlay = Q1M_FC_VAL(post_overlay, false);
	const bool useTonemap = Q1M_FC_VAL(post_tonemap, false);
	const int fxaaPreset = Q1M_FC_VAL(post_fxaa, 0);

	float4 result;
	if (fxaaPreset > 0) {
		result = q1m_fxaa_pixel_shader(
			in.texCoord,
			baseTex,
			fxaaSamp,
			float2(fc.r_inv_width, fc.r_inv_height),
			0.75f,
			0.166f,
			0.0f,
			fxaaPreset
		);
	} else {
		result = baseTex.sample(baseSamp, in.texCoord);
	}

	if (useTonemap) {
		result.rgb = result.rgb / (result.rgb + 1.0f);
	}

	if (useOverlay) {
		float4 add = overlayTex.sample(baseSamp, in.texCoord);
		result *= (1.0f - add.a);
		result += add;
	}

	if (usePalette) {
		result = q1m_apply_palette_gamma(result, fc);
	}

	return result;
}

fragment float4 gamma_inplace_fs(
	float4 src                      [[color(0)]],
	constant Q1M_FrameConstants &fc [[buffer(Q1M_BUF_FRAME_CONSTANTS)]])
{
	const bool usePalette = Q1M_FC_VAL(post_palette, true);
	const bool useTonemap = Q1M_FC_VAL(post_tonemap, false);

	float4 result = src;
	if (useTonemap) {
		result.rgb = result.rgb / (result.rgb + 1.0f);
	}
	if (usePalette) {
		result = q1m_apply_palette_gamma(result, fc);
	}
	return result;
}
