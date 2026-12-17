// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#include "q4m_common.h"

struct PostOut {
	float4 position [[position]];
	float2 uv       [[user(loc0)]];
};

static inline float4 q4m_apply_display_mapping(float4 sampleColor, float4 settings) {
	float brightness = settings.x;
	float gamma = max(settings.y, 0.001f);
	float overbright = settings.z > 0.0f ? settings.z : 1.0f;
	float3 color = clamp(sampleColor.rgb * brightness, float3(0.0f), float3(1.0f));
	color = pow(color, float3(1.0f / gamma)) * overbright;
	return float4(color, sampleColor.a);
}

static inline float2 q4m_stored_uv(float2 uv, float bottomUpFlag) {
	return bottomUpFlag > 0.5f ? float2(uv.x, 1.0f - uv.y) : uv;
}

vertex PostOut fullscreen_vs(uint vid [[vertex_id]]) {
	PostOut out;
	float2 t = float2(float((vid << 1) & 2u), float(vid & 2u));
	out.position = float4(t.x * 2.0f - 1.0f, 1.0f - t.y * 2.0f, 0.0f, 1.0f);
	out.uv = fc_lowerOrigin ? float2(t.x, 1.0f - t.y) : t;
	return out;
}

fragment float4 colormap_fs(
	PostOut in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	texture2d<float> sceneTex [[texture(0)]],
	sampler sceneSmp [[sampler(0)]])
{
	float4 sampled = sceneTex.sample(sceneSmp, in.uv);
	return q4m_apply_display_mapping(sampled, draw.a);
}

fragment float4 colormap_tile_fs(
	float4 inColor [[color(0)]],
	constant Q4MDraw &draw [[buffer(2)]])
{
	if (!fc_tileGamma) {
		return inColor;
	}
	return q4m_apply_display_mapping(inColor, draw.a);
}

fragment float4 scale_fs(
	PostOut in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	texture2d<float> sceneTex [[texture(0)]],
	sampler sceneSmp [[sampler(0)]])
{
	float2 uv = in.uv;
	float bottomUp = draw.b.x;
	if (draw.a.w > 2.5f) {
		uint2 size = uint2(sceneTex.get_width(), sceneTex.get_height());
		float2 stored = clamp(q4m_stored_uv(uv, bottomUp), float2(0.0f), float2(1.0f));
		uint2 texel = min(uint2(stored * float2(size)), size - uint2(1u));
		return sceneTex.read(texel, 0u);
	}

	float4 scene = sceneTex.sample(sceneSmp, q4m_stored_uv(uv, bottomUp));
	float sharpenAmount = draw.a.z;
	if (sharpenAmount <= 0.0001f) {
		return scene;
	}

	float2 texel = draw.a.xy;
	float3 center = scene.rgb;
	float3 n  = sceneTex.sample(sceneSmp, q4m_stored_uv(clamp(uv + float2(0.0f,  texel.y), 0.0f, 1.0f), bottomUp)).rgb;
	float3 s  = sceneTex.sample(sceneSmp, q4m_stored_uv(clamp(uv + float2(0.0f, -texel.y), 0.0f, 1.0f), bottomUp)).rgb;
	float3 e  = sceneTex.sample(sceneSmp, q4m_stored_uv(clamp(uv + float2( texel.x, 0.0f), 0.0f, 1.0f), bottomUp)).rgb;
	float3 w  = sceneTex.sample(sceneSmp, q4m_stored_uv(clamp(uv + float2(-texel.x, 0.0f), 0.0f, 1.0f), bottomUp)).rgb;
	float3 ne = sceneTex.sample(sceneSmp, q4m_stored_uv(clamp(uv + float2( texel.x,  texel.y), 0.0f, 1.0f), bottomUp)).rgb;
	float3 nw = sceneTex.sample(sceneSmp, q4m_stored_uv(clamp(uv + float2(-texel.x,  texel.y), 0.0f, 1.0f), bottomUp)).rgb;
	float3 se = sceneTex.sample(sceneSmp, q4m_stored_uv(clamp(uv + float2( texel.x, -texel.y), 0.0f, 1.0f), bottomUp)).rgb;
	float3 sw = sceneTex.sample(sceneSmp, q4m_stored_uv(clamp(uv + float2(-texel.x, -texel.y), 0.0f, 1.0f), bottomUp)).rgb;

	float3 blur = (center * 4.0f + (n + s + e + w) * 2.0f + (ne + nw + se + sw)) * (1.0f / 16.0f);
	float3 sharpened = clamp(center + (center - blur) * sharpenAmount, float3(0.0f), float3(1.0f));
	return float4(sharpened, scene.a);
}
