// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#include "q4m_common.h"

struct BlendLightIn {
	float3 position [[attribute(0)]];
};

struct BlendLightOut {
	float4 position  [[position, invariant]];
	float4 projTC    [[user(loc0)]];
	float2 falloffTC [[user(loc1)]];
};

vertex BlendLightOut blendlight_vs(
	BlendLightIn in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	constant Q4MStage &stage [[buffer(4)]])
{
	BlendLightOut out;
	float4 pos = float4(in.position, 1.0f);
	out.projTC = float4(
		dot(pos, stage.Q4M_STAGE_BLEND_PROJ_S),
		dot(pos, stage.Q4M_STAGE_BLEND_PROJ_T),
		0.0f,
		dot(pos, stage.Q4M_STAGE_BLEND_PROJ_Q));
	out.falloffTC = float2(dot(pos, stage.Q4M_STAGE_BLEND_FALLOFF_S), 0.5f);
	out.position = draw.mvp * pos;
	return out;
}

fragment float4 blendlight_fs(
	BlendLightOut in [[stage_in]],
	constant Q4MStage &stage [[buffer(4)]],
	texture2d<float> lightProjectionMap [[texture(0)]],
	sampler lightProjectionSmp [[sampler(0)]],
	texture2d<float> lightFalloffMap [[texture(1)]],
	sampler lightFalloffSmp [[sampler(1)]])
{
	float invW = abs(in.projTC.w) > 1.0e-6f ? (1.0f / in.projTC.w) : 0.0f;
	float2 projUV = in.projTC.xy * invW;
	return lightProjectionMap.sample(lightProjectionSmp, projUV)
		* lightFalloffMap.sample(lightFalloffSmp, in.falloffTC)
		* stage.stageColor;
}
