/*
 * q1_common.h - Shared Metal Shading Language helpers for q1mtl shaders.
 * License: GPL-2.0-or-later
 */

#ifndef Q1_COMMON_H
#define Q1_COMMON_H

#include "q1mtl_shared.h"

#define Q1M_FC_DECL(type, name, idx) \
	constant type fc_##name [[function_constant(idx)]]; \
	constant bool has_##name = is_function_constant_defined(fc_##name)

#define Q1M_FC_VAL(name, defval) (has_##name ? fc_##name : (defval))

struct Q1M_PostVaryings {
	float4 position [[position]];
	float2 texCoord [[user(loc0)]];
};

static inline uint q1m_array_layer(float layer, uint arraySize)
{
	uint rounded = uint(max(0.0f, floor(layer + 0.5f)));
	return (arraySize > 0u) ? min(rounded, arraySize - 1u) : 0u;
}

static inline float q1m_fog_factor(float z, constant Q1M_FrameConstants &fc, int fogMode)
{
	if (fogMode == Q1M_FOG_EXP) {
		return clamp(exp(-fc.fogDensity * z), 0.0f, 1.0f);
	}
	if (fogMode == Q1M_FOG_EXP2) {
		constexpr float kLog2 = 1.442695f;
		return clamp(exp2(-fc.fogDensity * z * z * kLog2), 0.0f, 1.0f);
	}
	if (fogMode == Q1M_FOG_LINEAR) {
		float denom = fc.fogMaxZ - fc.fogMinZ;
		return (denom != 0.0f) ? clamp((fc.fogMaxZ - z) / denom, 0.0f, 1.0f) : 1.0f;
	}
	return 1.0f;
}

static inline float4 q1m_apply_fog(float4 vecinput, float z, constant Q1M_FrameConstants &fc, int fogMode)
{
	if (fogMode == Q1M_FOG_NONE) {
		return vecinput;
	}
	float3 color = vecinput.rgb;
	if (fogMode == Q1M_FOG_LINEAR) {
		color = (vecinput.a > 0.0f) ? (color / vecinput.a) : float3(0.0f);
	}
	return float4(mix(float3(fc.fogColor), color, q1m_fog_factor(z, fc, fogMode)), 1.0f) * vecinput.a;
}

static inline float4 q1m_apply_fog_blend(float4 vecinput, float z, constant Q1M_FrameConstants &fc, int fogMode)
{
	return vecinput * q1m_fog_factor(z, fc, fogMode);
}

#endif
