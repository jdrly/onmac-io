// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#include "q4m_common.h"

struct GuiIn {
	float3 position [[attribute(0)]];
	float4 color    [[attribute(1)]];
	float2 st       [[attribute(5)]];
};

struct GuiOut {
	float4 position [[position, invariant]];
	float2 texCoord [[user(loc0)]];
	float4 color    [[user(loc1)]];
};

vertex GuiOut gui_vs(
	GuiIn in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]])
{
	GuiOut out;
	out.position = draw.mvp * float4(in.position, 1.0f);

	float2 st = in.st;
	if (draw.d.w > 0.5f) {
		float4 stv = float4(in.st, 0.0f, 1.0f);
		st = float2(dot(stv, draw.b), dot(stv, draw.c));
	}
	out.texCoord = st;

	float4 vc = q4m_apply_vertex_color(in.color, fc_vertexColor);
	out.color = vc * draw.a;
	return out;
}

fragment float4 gui_fs(
	GuiOut in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	texture2d<float> tex0 [[texture(0)]],
	sampler smp0 [[sampler(0)]])
{
	float4 texel = tex0.sample(smp0, in.texCoord);
	float4 color = texel * in.color;
	if (fc_alphaTest != Q4M_AT_OFF) {
		if (q4m_alpha_test_fails(color.a, draw.d.z, fc_alphaTest)) {
			discard_fragment();
		}
	}
	return color;
}
