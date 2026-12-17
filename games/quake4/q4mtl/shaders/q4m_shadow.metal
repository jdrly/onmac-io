// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#include "q4m_common.h"

struct ShadowIn {
	float4 position [[attribute(0)]];
};

struct ShadowOut {
	float4 position [[position, invariant]];
};

vertex ShadowOut shadow_vs(
	ShadowIn in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]])
{
	ShadowOut out;
	float4 pos = float4(in.position.xyz - draw.a.xyz * (1.0f - in.position.w), in.position.w);
	out.position = draw.mvp * pos;
	return out;
}
