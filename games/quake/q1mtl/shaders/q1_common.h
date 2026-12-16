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

static inline float4 q1m_apply_fog(float4 vecinput, float z, constant Q1M_FrameConstants &fc, int fogMode)
{
	float3 fogCol = float3(fc.fogColor);
	if (fogMode == Q1M_FOG_EXP) {
		float fogmix = clamp(exp(-fc.fogDensity * z), 0.0f, 1.0f);
		return float4(mix(fogCol, vecinput.rgb, fogmix), 1.0f) * vecinput.a;
	}
	if (fogMode == Q1M_FOG_EXP2) {
		constexpr float kLog2 = 1.442695f;
		float fogmix = clamp(exp2(-fc.fogDensity * z * z * kLog2), 0.0f, 1.0f);
		return float4(mix(fogCol, vecinput.rgb, fogmix), 1.0f) * vecinput.a;
	}
	if (fogMode == Q1M_FOG_LINEAR) {
		float denom = fc.fogMaxZ - fc.fogMinZ;
		float fogmix = (denom != 0.0f) ? clamp((fc.fogMaxZ - z) / denom, 0.0f, 1.0f) : 1.0f;
		float3 unpremul = (vecinput.a > 0.0f) ? (vecinput.rgb / vecinput.a) : float3(0.0f);
		return float4(mix(fogCol, unpremul, fogmix), 1.0f) * vecinput.a;
	}
	return vecinput;
}

static inline float4 q1m_apply_fog_blend(float4 vecinput, float z, constant Q1M_FrameConstants &fc, int fogMode)
{
	if (fogMode == Q1M_FOG_EXP) {
		float fogmix = clamp(exp(-fc.fogDensity * z), 0.0f, 1.0f);
		return vecinput * float4(1.0f, 1.0f, 1.0f, fogmix);
	}
	if (fogMode == Q1M_FOG_EXP2) {
		constexpr float kLog2 = 1.442695f;
		float fogmix = clamp(exp2(-fc.fogDensity * z * z * kLog2), 0.0f, 1.0f);
		return vecinput * float4(1.0f, 1.0f, 1.0f, fogmix);
	}
	if (fogMode == Q1M_FOG_LINEAR) {
		float denom = fc.fogMaxZ - fc.fogMinZ;
		float fogmix = (denom != 0.0f) ? clamp((fc.fogMaxZ - z) / denom, 0.0f, 1.0f) : 1.0f;
		return vecinput * float4(1.0f, 1.0f, 1.0f, fogmix);
	}
	return vecinput;
}

#endif
