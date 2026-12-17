// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#include "q4m_common.h"

struct DebugIn {
	float4 position [[attribute(0)]];
	float4 color    [[attribute(1)]];
	float2 st       [[attribute(5)]];
};

struct DebugOut {
	float4 position  [[position, invariant]];
	float  pointSize [[point_size]];
	float4 color     [[user(loc0)]];
	float2 texCoord  [[user(loc1)]];
};

vertex DebugOut debug_vs(
	DebugIn in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]])
{
	DebugOut out;
	out.position = draw.mvp * in.position;
	out.pointSize = max(draw.a.x, 1.0f);
	out.color = in.color;
	out.texCoord = in.st;
	return out;
}

fragment float4 debug_fs(DebugOut in [[stage_in]]) {
	return in.color;
}

fragment float4 debug_tex_fs(
	DebugOut in [[stage_in]],
	texture2d<float> debugTex [[texture(0)]],
	sampler debugSmp [[sampler(0)]])
{
	return debugTex.sample(debugSmp, in.texCoord) * in.color;
}
