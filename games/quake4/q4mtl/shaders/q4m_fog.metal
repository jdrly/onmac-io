// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#include "q4m_common.h"

struct FogIn {
	float3 position [[attribute(0)]];
};

struct FogOut {
	float4 position     [[position, invariant]];
	float2 fogTexCoord  [[user(loc0)]];
	float2 enterTexCoord [[user(loc1)]];
};

vertex FogOut fog_vs(
	FogIn in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]])
{
	FogOut out;
	float4 pos = float4(in.position, 1.0f);
	out.fogTexCoord = float2(dot(pos, draw.a), 0.5f);
	out.enterTexCoord = float2(dot(pos, draw.c), dot(pos, draw.b));
	out.position = draw.mvp * pos;
	return out;
}

fragment float4 fog_fs(
	FogOut in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	texture2d<float> fogMap [[texture(0)]],
	sampler fogSmp [[sampler(0)]],
	texture2d<float> fogEnterMap [[texture(1)]],
	sampler fogEnterSmp [[sampler(1)]])
{
	return float4(draw.d.rgb, 1.0f)
		* fogMap.sample(fogSmp, in.fogTexCoord)
		* fogEnterMap.sample(fogEnterSmp, in.enterTexCoord);
}
