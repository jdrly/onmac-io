// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#include "q4m_common.h"

struct PlayerVisVert {
	float3 pos    [[attribute(Q4M_ATTR_POSITION)]];
	float3 normal [[attribute(Q4M_ATTR_NORMAL)]];
};

struct PlayerOutlineOut {
	float4 position [[position, invariant]];
};

vertex PlayerOutlineOut player_outline_vs(
	PlayerVisVert in [[stage_in]],
	constant Q4MDraw &draw [[buffer(Q4M_BUF_DRAW)]])
{
	PlayerOutlineOut out;
	float4 clipPos = draw.mvp * float4(in.pos, 1.0f);
	if (draw.b.x > 0.0f && draw.b.y > 0.0f && draw.b.z > 0.0f && clipPos.w > 0.01f) {
		float4 dclip = draw.mvp * float4(q4m_safe_normalize(in.normal), 0.0f);
		float2 clipNormal = dclip.xy - clipPos.xy * (dclip.w / clipPos.w);
		float2 pixelsPerClip = float2(1.0f / draw.b.y, 1.0f / draw.b.z);
		float2 pixelNormal = clipNormal * pixelsPerClip;
		float pixelLength = length(pixelNormal);
		if (pixelLength > 0.0001f) {
			float widthPx = draw.b.x;
			if (draw.b.w > 0.5f) {
				float fade = clamp((clipPos.w - 320.0f) / 1280.0f, 0.0f, 1.0f);
				widthPx = mix(widthPx, min(widthPx, max(1.0f, widthPx * 0.45f)), fade);
			}
			float2 offset = (pixelNormal / pixelLength) * draw.b.yz;
			clipPos.xy += offset * widthPx * clipPos.w;
		}
	}
	out.position = clipPos;
	return out;
}

fragment float4 player_outline_fs(
	PlayerOutlineOut in [[stage_in]],
	constant Q4MDraw &draw [[buffer(Q4M_BUF_DRAW)]])
{
	(void)in;
	return draw.a;
}

struct PlayerRimlightOut {
	float4 position [[position, invariant]];
	float3 worldNormal;
	float3 worldPos;
};

vertex PlayerRimlightOut player_rimlight_vs(
	PlayerVisVert in [[stage_in]],
	constant Q4MDraw &draw [[buffer(Q4M_BUF_DRAW)]],
	constant Q4MStage &st [[buffer(Q4M_BUF_STAGE)]])
{
	PlayerRimlightOut out;
	float4 pos = float4(in.pos, 1.0f);
	float3 wn = float3(
		dot(in.normal, st.extra[0].xyz),
		dot(in.normal, st.extra[1].xyz),
		dot(in.normal, st.extra[2].xyz));
	out.worldNormal = q4m_safe_normalize(wn);
	out.worldPos = float3(
		dot(pos, st.extra[0]),
		dot(pos, st.extra[1]),
		dot(pos, st.extra[2]));
	out.position = draw.mvp * pos;
	return out;
}

fragment float4 player_rimlight_fs(
	PlayerRimlightOut in [[stage_in]],
	constant Q4MStage &st [[buffer(Q4M_BUF_STAGE)]])
{
	float3 n = q4m_safe_normalize(in.worldNormal);
	float3 viewDir = q4m_safe_normalize(st.extra[3].xyz - in.worldPos);
	float ndv = clamp(abs(dot(n, viewDir)), 0.0f, 1.0f);
	float fresnel = pow(1.0f - ndv, max(st.stageParams.x, 0.001f));
	float rim = mix(clamp(st.stageParams.z, 0.0f, 1.0f), 1.0f, fresnel);
	float weight = clamp(st.stageColor.a * rim * st.stageParams.y, 0.0f, 1.0f);
	float mixWeight = 0.72f * weight;
	return float4(st.stageColor.rgb * (mixWeight + 0.45f * weight), mixWeight);
}

struct PlayerBrightSkinVert {
	float3 pos    [[attribute(Q4M_ATTR_POSITION)]];
	float3 normal [[attribute(Q4M_ATTR_NORMAL)]];
	float2 st     [[attribute(Q4M_ATTR_TEXCOORD)]];
};

struct PlayerBrightSkinOut {
	float4 position [[position, invariant]];
	float3 worldNormal;
	float3 worldPos;
	float2 texCoord;
};

vertex PlayerBrightSkinOut player_brightskin_vs(
	PlayerBrightSkinVert in [[stage_in]],
	constant Q4MDraw &draw [[buffer(Q4M_BUF_DRAW)]],
	constant Q4MStage &st [[buffer(Q4M_BUF_STAGE)]])
{
	PlayerBrightSkinOut out;
	float4 pos = float4(in.pos, 1.0f);
	float3 wn = float3(
		dot(in.normal, st.extra[0].xyz),
		dot(in.normal, st.extra[1].xyz),
		dot(in.normal, st.extra[2].xyz));
	out.worldNormal = q4m_safe_normalize(wn);
	out.worldPos = float3(
		dot(pos, st.extra[0]),
		dot(pos, st.extra[1]),
		dot(pos, st.extra[2]));
	float2 uv = in.st;
	if (st.stageParams.z > 0.5f) {
		float4 stv = float4(in.st, 0.0f, 1.0f);
		uv = float2(dot(stv, st.texMatrixS), dot(stv, st.texMatrixT));
	}
	out.texCoord = uv;
	out.position = draw.mvp * pos;
	return out;
}

fragment float4 player_brightskin_fs(
	PlayerBrightSkinOut in [[stage_in]],
	constant Q4MStage &st [[buffer(Q4M_BUF_STAGE)]],
	texture2d<float> maskTex [[texture(0)]],
	sampler maskSmp [[sampler(0)]],
	texture2d<float> diffuseTex [[texture(1)]],
	sampler diffuseSmp [[sampler(1)]])
{
	float strength = clamp(st.stageColor.a, 0.0f, 1.0f);
	float4 maskSample = maskTex.sample(maskSmp, in.texCoord);
	float4 diffSample = diffuseTex.sample(diffuseSmp, in.texCoord);

	float3 n = q4m_safe_normalize(in.worldNormal);
	float3 viewDir = q4m_safe_normalize(st.extra[3].xyz - in.worldPos);
	float hemi = 0.5f + 0.5f * clamp(n.z, -1.0f, 1.0f);
	float ndotv = clamp(abs(dot(n, viewDir)), 0.0f, 1.0f);
	float form = 0.50f + 0.35f * hemi + 0.25f * ndotv;

	float diffLuma;
	float mask;
	float glowBoost = 0.0f;
	if (st.stageParams.x > 0.5f) {
		float rawGlow = max(maskSample.r, max(maskSample.g, maskSample.b));
		float glowMask = smoothstep(0.03f, 0.14f, rawGlow);
		diffLuma = mix(0.50f, dot(diffSample.rgb, float3(0.299f, 0.587f, 0.114f)), st.stageParams.y);
		float suitMask = smoothstep(0.08f, 0.20f, diffLuma);
		mask = max(suitMask, glowMask);
		glowBoost = glowMask * 0.12f;
	} else {
		diffLuma = dot(maskSample.rgb, float3(0.299f, 0.587f, 0.114f));
		mask = smoothstep(0.08f, 0.20f, diffLuma);
	}

	float detail = mix(0.66f, 1.14f, clamp((diffLuma - 0.10f) / 0.58f, 0.0f, 1.0f)) + glowBoost;
	float lit = clamp(form * detail, 0.62f, 1.04f);
	float alpha = clamp(strength * mask, 0.0f, 1.0f);
	return float4(st.stageColor.rgb * lit, alpha);
}
