// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#include "q4m_common.h"

struct InteractionIn {
	float3 position [[attribute(0)]];
	float4 color    [[attribute(1)]];
	float3 normal   [[attribute(2)]];
	float3 tangent0 [[attribute(3)]];
	float3 tangent1 [[attribute(4)]];
	float2 st       [[attribute(5)]];
};

struct InteractionOut {
	float4 position        [[position, invariant]];
	float2 bumpTC          [[user(loc0)]];
	float2 diffuseTC       [[user(loc1)]];
	float2 specularTC      [[user(loc2)]];
	float4 lightFalloffTC  [[user(loc3)]];
	float4 lightProjTC     [[user(loc4)]];
	float3 lightVector     [[user(loc5)]];
	float3 halfAngleVector [[user(loc6)]];
	float3 vertexColor     [[user(loc7)]];
	float3 viewVector      [[user(loc8)]];
};

static inline float3 q4m_to_tangent(float3 t0, float3 t1, float3 n, float3 v) {
	return float3(dot(t0, v), dot(t1, v), dot(n, v));
}

static inline float3 q4m_apply_flat_diffuse_sweep(float3 diffuse, float localZ, float4 flatParams) {
	if (flatParams.x <= 0.0f) {
		return diffuse;
	}
	float height = clamp((localZ - flatParams.y) * flatParams.z, 0.0f, 1.0f);
	float dist = abs(height - fract(flatParams.w));
	dist = min(dist, 1.0f - dist);
	float band = 1.0f - smoothstep(0.045f, 0.16f, dist);
	return mix(diffuse, float3(1.0f), flatParams.x * band);
}

static inline float q4m_cel_ladder(float value, float4 celParams) {
	float steps = max(celParams.y - 1.0f, 1.0f);
	float scaled = value * steps;
	float softness = clamp(celParams.w, 0.0f, 1.0f);
	if (softness <= 0.0f) {
		return floor(scaled + 0.5f) / steps;
	}
	float lower = floor(scaled);
	float halfWidth = softness * 0.5f;
	float blend = smoothstep(0.5f - halfWidth, 0.5f + halfWidth, scaled - lower);
	return (lower + blend) / steps;
}

static inline float3 q4m_cel_quantize_light(float3 light, float4 celParams) {
	if (celParams.x <= 0.5f) {
		return light;
	}
	float peak = max(max(light.r, light.g), light.b);
	if (peak <= 0.0f || peak >= 1.0f) {
		return light;
	}
	return light * (q4m_cel_ladder(peak, celParams) / peak);
}

static inline float q4m_cel_specular_term(float term, float4 celParams) {
	if (celParams.x <= 0.5f || celParams.z <= 0.5f) {
		return term;
	}
	return q4m_cel_ladder(clamp(term, 0.0f, 1.0f), celParams);
}

static inline float3 q4m_enhanced_local_normal(float4 bumpSample, float normalScale) {
	float2 xy = float2(bumpSample.a, bumpSample.g) * 2.0f - 1.0f;
	xy *= max(normalScale, 0.0f);
	float xyLenSq = dot(xy, xy);
	if (xyLenSq > 1.0f) {
		xy *= rsqrt(xyLenSq);
		xyLenSq = 1.0f;
	}
	float encodedZ = max(bumpSample.b * 2.0f - 1.0f, 0.0f);
	float reconstructedZ = sqrt(max(1.0f - xyLenSq, 0.0f));
	return q4m_safe_normalize(float3(xy, mix(encodedZ, reconstructedZ, 0.75f)));
}

static inline float q4m_enhanced_specular_term(
	float3 halfAngle, float3 viewDir, float3 localNormal, float3 specularSample, float specBoost, float fresnelScale)
{
	float ndoth = max(dot(halfAngle, localNormal), 0.0f);
	float ndotv = max(dot(viewDir, localNormal), 0.0f);
	float gloss = clamp(max(max(specularSample.r, specularSample.g), specularSample.b), 0.0f, 1.0f);
	float specularPower = mix(10.0f, 40.0f, gloss);
	float fresnel = 1.0f + (pow(1.0f - ndotv, 5.0f) * 2.0f * clamp(fresnelScale, 0.0f, 1.0f));
	return pow(ndoth, specularPower) * max(specBoost, 0.0f) * fresnel;
}

vertex InteractionOut interaction_vs(
	InteractionIn in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	constant Q4MInteraction &inter [[buffer(3)]])
{
	InteractionOut out;
	float4 pos = float4(in.position, 1.0f);
	float4 tc = float4(in.st, 0.0f, 1.0f);

	float3 toLight = inter.localLightOrigin.xyz - pos.xyz;
	float3 toView = inter.localViewOrigin.xyz - pos.xyz;

	out.lightVector = q4m_to_tangent(in.tangent0, in.tangent1, in.normal, toLight);
	out.halfAngleVector = q4m_to_tangent(
		in.tangent0, in.tangent1, in.normal,
		q4m_safe_normalize(toLight) + q4m_safe_normalize(toView));
	out.viewVector = q4m_to_tangent(in.tangent0, in.tangent1, in.normal, toView);

	out.bumpTC = float2(dot(tc, inter.bumpMatrixS), dot(tc, inter.bumpMatrixT));
	out.diffuseTC = float2(dot(tc, inter.diffuseMatrixS), dot(tc, inter.diffuseMatrixT));
	out.specularTC = float2(dot(tc, inter.specularMatrixS), dot(tc, inter.specularMatrixT));

	out.lightFalloffTC = float4(dot(pos, inter.lightFalloffS), 0.5f, pos.z, 1.0f);
	out.lightProjTC = float4(
		dot(pos, inter.lightProjectionS),
		dot(pos, inter.lightProjectionT),
		0.0f,
		dot(pos, inter.lightProjectionQ));

	float4 vc = q4m_apply_vertex_color(in.color, fc_vertexColor);
	out.vertexColor = vc.rgb;
	out.position = draw.mvp * pos;
	return out;
}

fragment float4 interaction_fs(
	InteractionOut in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	constant Q4MInteraction &inter [[buffer(3)]],
	texture2d<float> specularTableMap [[texture(0)]],
	sampler specularTableSmp [[sampler(0)]],
	texture2d<float> bumpMap [[texture(1)]],
	sampler bumpSmp [[sampler(1)]],
	texture2d<float> lightFalloffMap [[texture(2)]],
	sampler lightFalloffSmp [[sampler(2)]],
	texture2d<float> lightProjectionMap [[texture(3)]],
	sampler lightProjectionSmp [[sampler(3)]],
	texture2d<float> diffuseMap [[texture(4)]],
	sampler diffuseSmp [[sampler(4)]],
	texture2d<float> specularMap [[texture(5)]],
	sampler specularSmp [[sampler(5)]])
{
	float2 bumpTC = in.bumpTC;
	float2 diffuseTC = in.diffuseTC;
	float2 specularTC = in.specularTC;

	if (fc_parallax) {
		float height = bumpMap.sample(bumpSmp, bumpTC).r;
		float2 offset = q4m_safe_normalize(in.viewVector).xy * (height * draw.c.x + draw.c.y);
		bumpTC += offset;
		diffuseTC += offset;
		specularTC += offset;
	}

	float4 bumpSample = bumpMap.sample(bumpSmp, bumpTC);
	bool enhanced = (draw.c.w > 0.5f);
	float3 localNormal = enhanced
		? q4m_enhanced_local_normal(bumpSample, draw.d.w)
		: q4m_decode_rxgb_normal(bumpSample);

	float3 lightDir = fc_ambientLight ? draw.b.xyz : q4m_safe_normalize(in.lightVector);
	float ndotl = max(dot(lightDir, localNormal), 0.0f);

	float2 falloffUV = in.lightFalloffTC.xy / in.lightFalloffTC.w;
	float2 projUV = in.lightProjTC.xy / in.lightProjTC.w;
	float3 light = float3(ndotl)
		* lightFalloffMap.sample(lightFalloffSmp, falloffUV).rgb
		* lightProjectionMap.sample(lightProjectionSmp, projUV).rgb;

	float4 diffuseSample = diffuseMap.sample(diffuseSmp, diffuseTC);
	if (fc_alphaTest != Q4M_AT_OFF) {
		if (q4m_alpha_test_fails(diffuseSample.a * inter.diffuseColor.a, draw.a.w, fc_alphaTest)) {
			discard_fragment();
		}
	}

	float3 specularSample = specularMap.sample(specularSmp, specularTC).rgb;
	if (max(light.r, max(light.g, light.b)) <= 0.0f) {
		discard_fragment();
	}

	float3 diffuse = diffuseSample.rgb * inter.diffuseColor.rgb;
	diffuse = q4m_apply_flat_diffuse_sweep(diffuse, in.lightFalloffTC.z, inter.flatDiffuseParams);

	float3 halfAngle = q4m_safe_normalize(in.halfAngleVector);
	float specularTerm;
	if (enhanced) {
		specularTerm = q4m_enhanced_specular_term(
			halfAngle, q4m_safe_normalize(in.viewVector), localNormal, specularSample, draw.d.y, draw.d.z);
	} else {
		float specDot = clamp(dot(halfAngle, localNormal), 0.0f, 1.0f);
		specularTerm = specularTableMap.sample(specularTableSmp, float2(specDot, 0.5f)).r * 2.0f;
	}
	specularTerm = q4m_cel_specular_term(specularTerm, inter.celParams);
	float3 specular = specularSample * inter.specularColor.rgb * specularTerm;

	light = q4m_cel_quantize_light(light, inter.celParams);
	return float4((diffuse + specular) * light * in.vertexColor, 0.0f);
}
