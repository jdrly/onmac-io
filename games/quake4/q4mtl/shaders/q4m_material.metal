// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#include "q4m_common.h"

struct MatFullIn {
	float3 position [[attribute(0)]];
	float4 color    [[attribute(1)]];
	float3 normal   [[attribute(2)]];
	float3 tangent0 [[attribute(3)]];
	float3 tangent1 [[attribute(4)]];
	float2 st       [[attribute(5)]];
};

struct MatColorIn {
	float3 position [[attribute(0)]];
	float4 color    [[attribute(1)]];
	float2 st       [[attribute(5)]];
};

struct MatStIn {
	float3 position [[attribute(0)]];
	float2 st       [[attribute(5)]];
};

struct HeatHazeOut {
	float4 position    [[position, invariant]];
	float2 maskTC      [[user(loc0)]];
	float2 scrollTC    [[user(loc1)]];
	float4 deformScale [[user(loc2)]];
	float4 vertexColor [[user(loc3)]];
};

vertex HeatHazeOut heathaze_vs(
	MatColorIn in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	constant Q4MMaterialParms &material [[buffer(4)]])
{
	HeatHazeOut out;
	out.position = draw.mvp * float4(in.position, 1.0f);
	out.maskTC = in.st;
	out.scrollTC = in.st + material.shaderParms[0].xy;

	float4 projPos = float4(1.0f, 0.0f, dot(float4(in.position, 1.0f), material.shaderParms[2]), 1.0f);
	float projDist = dot(projPos, material.shaderParms[3]);
	float projW = max(dot(projPos, material.shaderParms[4]), 1.0f);
	float distScale = min(projDist / projW, 0.02f);
	out.deformScale = float4(distScale) * material.shaderParms[1];

	bool hasVertex = (fc_haze % 3) == 2;
	out.vertexColor = hasVertex ? in.color : float4(1.0f);
	return out;
}

fragment float4 heathaze_fs(
	HeatHazeOut in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	constant Q4MMaterialParms &material [[buffer(4)]],
	texture2d<float> currentRenderMap [[texture(0)]],
	sampler currentRenderSmp [[sampler(0)]],
	texture2d<float> normalMap [[texture(1)]],
	sampler normalSmp [[sampler(1)]],
	texture2d<float> maskMap [[texture(2)]],
	sampler maskSmp [[sampler(2)]],
	texture2d<float> sceneDepthMap [[texture(5)]],
	sampler sceneDepthSmp [[sampler(5)]])
{
	bool hasMask = (fc_haze % 3) >= 1;
	bool hasVertex = (fc_haze % 3) == 2;
	bool depthReject = (fc_haze >= 3);

	float4 mask = float4(1.0f);
	if (hasMask) {
		mask = maskMap.sample(maskSmp, in.maskTC);
		if (hasVertex) {
			mask.xy *= in.vertexColor.xy;
		}
		mask.xy -= 0.01f;
		if (mask.x < 0.0f || mask.y < 0.0f) {
			discard_fragment();
		}
	}

	float4 localNormal = normalMap.sample(normalSmp, in.scrollTC);
	localNormal.x = localNormal.a;
	localNormal = localNormal * 2.0f - 1.0f;
	if (hasMask) {
		localNormal *= mask;
	}

	float2 windowGL = float2(
		in.position.x - material.shaderParms[7].x,
		q4m_canonical_window_y(in.position.y, material.shaderParms[6].z, fc_lowerOrigin) - material.shaderParms[7].y);
	float4 screenTC = float4(windowGL * material.shaderParms[6].xy, 0.0f, 1.0f);
	float4 undistortedTC = screenTC;
	screenTC = clamp(localNormal * in.deformScale + screenTC, 0.0f, 1.0f);

	if (depthReject) {
		float sceneDepth = sceneDepthMap.sample(sceneDepthSmp, screenTC.xy * material.shaderParms[7].zw).r;
		if (sceneDepth < in.position.z) {
			screenTC.xy = undistortedTC.xy;
		}
	}
	screenTC *= material.shaderParms[5];

	float4 color = float4(currentRenderMap.sample(currentRenderSmp, screenTC.xy).rgb, 1.0f);
	if (fc_alphaTest != Q4M_AT_OFF) {
		if (q4m_alpha_test_fails(color.a, draw.d.z, fc_alphaTest)) {
			discard_fragment();
		}
	}
	return color;
}

struct BumpyEnvOut {
	float4 position        [[position, invariant]];
	float2 normalTC        [[user(loc0)]];
	float3 globalToEye     [[user(loc1)]];
	float3 globalTangent   [[user(loc2)]];
	float3 globalBitangent [[user(loc3)]];
	float3 globalNormal    [[user(loc4)]];
};

static inline float3 q4m_dir_to_global(float3 dir, constant Q4MMaterialParms &material) {
	return float3(
		dot(dir, material.shaderParms[1].xyz),
		dot(dir, material.shaderParms[2].xyz),
		dot(dir, material.shaderParms[3].xyz));
}

vertex BumpyEnvOut bumpyenv_vs(
	MatFullIn in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	constant Q4MMaterialParms &material [[buffer(4)]])
{
	BumpyEnvOut out;
	out.position = draw.mvp * float4(in.position, 1.0f);
	out.normalTC = in.st;
	out.globalToEye = q4m_dir_to_global(material.shaderParms[0].xyz - in.position, material);
	out.globalTangent = q4m_dir_to_global(in.tangent0, material);
	out.globalBitangent = q4m_dir_to_global(in.tangent1, material);
	out.globalNormal = q4m_dir_to_global(in.normal, material);
	return out;
}

fragment float4 bumpyenv_fs(
	BumpyEnvOut in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	texturecube<float> envMap [[texture(0)]],
	sampler envSmp [[sampler(0)]],
	texture2d<float> normalMap [[texture(1)]],
	sampler normalSmp [[sampler(1)]])
{
	float4 bumpSample = normalMap.sample(normalSmp, in.normalTC);
	float3 localNormal = q4m_safe_normalize(q4m_decode_rxgb_normal(bumpSample));
	float3 globalNormal =
		localNormal.x * in.globalTangent +
		localNormal.y * in.globalBitangent +
		localNormal.z * in.globalNormal;
	float3 globalEye = q4m_safe_normalize(in.globalToEye);
	float3 refl = 2.0f * dot(globalEye, globalNormal) * globalNormal - globalEye;
	float4 envSample = envMap.sample(envSmp, refl);
	float4 color = float4(envSample.rgb, 1.0f);
	if (fc_alphaTest != Q4M_AT_OFF) {
		if (q4m_alpha_test_fails(color.a, draw.d.z, fc_alphaTest)) {
			discard_fragment();
		}
	}
	return color;
}

struct GlassOut {
	float4 position       [[position, invariant]];
	float2 offsetTC       [[user(loc0)]];
	float3 localPosition  [[user(loc1)]];
	float3 localNormal    [[user(loc2)]];
	float3 localTangent   [[user(loc3)]];
	float3 localBitangent [[user(loc4)]];
};

static inline float2 q4m_current_render_coord(float2 fragXY, constant Q4MMaterialParms &material) {
	float fbHeight = max(material.shaderParms[12].x, 1.0f);
	float2 vpOrigin = material.shaderParms[13].xy;
	float2 vpSize = max(material.shaderParms[14].xy, float2(1.0f));
	float2 texScale = max(material.shaderParms[15].xy, float2(1.0e-6f));
	float2 winGL = float2(fragXY.x, q4m_canonical_window_y(fragXY.y, fbHeight, fc_lowerOrigin));
	float2 vpCoord = (winGL - vpOrigin) / vpSize;
	return clamp(vpCoord * texScale, float2(0.0f), texScale);
}

vertex GlassOut glass_vs(
	MatFullIn in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]])
{
	GlassOut out;
	out.position = draw.mvp * float4(in.position, 1.0f);
	out.offsetTC = in.st;
	out.localPosition = in.position;
	out.localNormal = in.normal;
	out.localTangent = in.tangent0;
	out.localBitangent = in.tangent1;
	return out;
}

fragment float4 glass_fs(
	GlassOut in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	constant Q4MMaterialParms &material [[buffer(4)]],
	texture2d<float> offsetImage [[texture(0)]],
	sampler offsetSmp [[sampler(0)]],
	texture2d<float> currentRender [[texture(1)]],
	sampler currentRenderSmp [[sampler(1)]],
	texturecube<float> envImage [[texture(2)]],
	sampler envSmp [[sampler(2)]])
{
	float3 tangentNormal = q4m_safe_normalize(q4m_decode_rxgb_normal(offsetImage.sample(offsetSmp, in.offsetTC)));
	float3 localNormal = q4m_safe_normalize(
		tangentNormal.x * in.localTangent +
		tangentNormal.y * in.localBitangent +
		tangentNormal.z * in.localNormal);
	float3 toEye = q4m_safe_normalize(material.shaderParms[2].xyz - in.localPosition);

	float ior = max(material.shaderParms[1].x, 1.0001f);
	float fresnelPower = max(material.shaderParms[1].y, 0.001f);
	float f0 = (ior - 1.0f) / (ior + 1.0f);
	f0 *= f0;
	float fresnel = f0 + (1.0f - f0) * pow(1.0f - clamp(dot(toEye, localNormal), 0.0f, 1.0f), fresnelPower);

	float2 texScale = max(material.shaderParms[15].xy, float2(1.0e-6f));
	float2 vpSize = max(material.shaderParms[14].xy, float2(1.0f));
	float2 potCorr = material.shaderParms[0].xy;
	if (any(potCorr <= float2(0.0f))) {
		potCorr = float2(1.0f);
	}

	float refractionAmount = (1.0f - 1.0f / ior) * 32.0f;
	float2 offset = tangentNormal.xy * refractionAmount / vpSize * texScale;
	float2 sceneCoord = clamp(
		q4m_current_render_coord(in.position.xy, material) + offset,
		float2(0.0f), min(texScale, potCorr));
	float3 refracted = currentRender.sample(currentRenderSmp, sceneCoord).rgb;

	float3 reflLocal = reflect(-toEye, localNormal);
	float3 reflWorld = q4m_safe_normalize(float3(
		dot(reflLocal, material.shaderParms[3].xyz),
		dot(reflLocal, material.shaderParms[4].xyz),
		dot(reflLocal, material.shaderParms[5].xyz)));
	float3 reflected = envImage.sample(envSmp, reflWorld).rgb;

	float4 result = float4(mix(refracted, reflected, fresnel), 1.0f) * draw.a;
	if (fc_alphaTest != Q4M_AT_OFF) {
		if (q4m_alpha_test_fails(result.a, draw.d.z, fc_alphaTest)) {
			discard_fragment();
		}
	}
	return result;
}

struct GlassWarpOut {
	float4 position  [[position, invariant]];
	float2 warpTC    [[user(loc0)]];
	float3 clipCoord [[user(loc1)]];
};

vertex GlassWarpOut glasswarp_vs(
	MatStIn in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]])
{
	GlassWarpOut out;
	out.position = draw.mvp * float4(in.position, 1.0f);
	float2 st = in.st;
	if (draw.d.w > 0.5f) {
		float4 stv = float4(in.st, 0.0f, 1.0f);
		st = float2(dot(stv, draw.b), dot(stv, draw.c));
	}
	out.warpTC = st;
	out.clipCoord = float3(out.position.xy, out.position.w);
	return out;
}

fragment float4 glasswarp_fs(
	GlassWarpOut in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	texture2d<float> warpMap [[texture(0)]],
	sampler warpSmp [[sampler(0)]],
	texture2d<float> scratchImage2 [[texture(1)]],
	sampler scratchSmp2 [[sampler(1)]])
{
	float2 warpTC = (in.warpTC - float2(0.5f)) * 2.0f;
	float4 warp = warpMap.sample(warpSmp, warpTC);
	float2 perturb = float2(1.0f) - 0.2f * warp.rg;
	float2 screenTC = in.clipCoord.xy / in.clipCoord.z;
	screenTC = (screenTC - float2(0.5f)) * perturb + float2(0.5f);
	float4 color = scratchImage2.sample(scratchSmp2, screenTC);
	if (fc_alphaTest != Q4M_AT_OFF) {
		if (q4m_alpha_test_fails(color.a, draw.d.z, fc_alphaTest)) {
			discard_fragment();
		}
	}
	return color;
}

struct MatStOut {
	float4 position [[position, invariant]];
	float2 texCoord [[user(loc0)]];
};

vertex MatStOut material_st_vs(
	MatStIn in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]])
{
	MatStOut out;
	out.position = draw.mvp * float4(in.position, 1.0f);
	out.texCoord = in.st;
	return out;
}

fragment float4 monochrome_fs(
	MatStOut in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	texture2d<float> image [[texture(0)]],
	sampler imageSmp [[sampler(0)]])
{
	float4 sampled = image.sample(imageSmp, in.texCoord);
	float luminance = dot(sampled.rgb, float3(0.33f));
	float4 color = float4(float3(luminance), sampled.a) * draw.a;
	if (fc_alphaTest != Q4M_AT_OFF) {
		if (q4m_alpha_test_fails(color.a, draw.d.z, fc_alphaTest)) {
			discard_fragment();
		}
	}
	return color;
}

struct MatColorOut {
	float4 position [[position, invariant]];
	float2 texCoord [[user(loc0)]];
	float4 color    [[user(loc1)]];
};

vertex MatColorOut material_color_vs(
	MatColorIn in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]])
{
	MatColorOut out;
	out.position = draw.mvp * float4(in.position, 1.0f);
	out.texCoord = in.st;
	out.color = q4m_apply_vertex_color(in.color, fc_vertexColor) * draw.a;
	return out;
}

static inline float q4m_linearize_depth(float depth, float zNear) {
	float ndcDepth = depth * 2.0f - 1.0f;
	float denom = max(0.999f - ndcDepth, 0.001f);
	return (2.0f * zNear) / denom;
}

fragment float4 material_al_fs(
	MatStOut in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	constant Q4MMaterialParms &material [[buffer(4)]],
	texture2d<float> rtTex [[texture(0)]],
	sampler rtSmp [[sampler(0)]],
	texture2d<float> lightImage [[texture(1)]],
	sampler lightSmp [[sampler(1)]])
{
	float2 vpOrigin = material.shaderParms[13].xy;
	float2 vpSize = max(material.shaderParms[14].xy, float2(1.0f));
	float fbHeight = max(material.shaderParms[12].x, vpSize.y);
	float2 glPixel = float2(in.position.x, q4m_canonical_window_y(in.position.y, fbHeight, fc_lowerOrigin));
	float2 screenTC = ((glPixel - vpOrigin) / vpSize) * material.shaderParms[1].xy;

	float distanceScale = max(material.shaderParms[0].x, 1.0f);
	float sceneDepth = rtTex.sample(rtSmp, screenTC).r;
	if (material.shaderParms[7].x > 0.5f) {
		float linearDepth = q4m_linearize_depth(sceneDepth, 0.25f);
		sceneDepth = clamp(linearDepth / distanceScale, 0.0f, 1.0f);
	} else if (sceneDepth <= 0.001f) {
		sceneDepth = 1.0f;
	}

	float4 lightColor = material.shaderParms[3];
	float lightSize = material.shaderParms[4].x;
	float lightMinDist = material.shaderParms[6].x;
	float sprite = lightImage.sample(lightSmp, in.texCoord).a;
	float normLightDepth = clamp(lightMinDist / distanceScale, 0.0f, 1.0f);
	float normLightRadius = max(lightSize / distanceScale, 0.0005f);
	float occlusion = smoothstep(normLightDepth - normLightRadius * 0.25f, normLightDepth + normLightRadius, sceneDepth);
	float intensity = sprite * occlusion * 0.35f;
	float4 color = float4(lightColor.rgb * intensity, lightColor.a * intensity);
	if (fc_alphaTest != Q4M_AT_OFF) {
		if (q4m_alpha_test_fails(color.a, draw.d.z, fc_alphaTest)) {
			discard_fragment();
		}
	}
	return color;
}

fragment float4 material_blur_fs(
	MatStOut in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	constant Q4MMaterialParms &material [[buffer(4)]],
	texture2d<float> image [[texture(0)]],
	sampler imageSmp [[sampler(0)]])
{
	float2 uv = in.texCoord * material.shaderParms[0].xy;
	float2 offset = float2(material.shaderParms[1].x);
	float4 color = image.sample(imageSmp, uv) * 0.227027f;
	color += image.sample(imageSmp, uv + float2(offset.x, 0.0f)) * 0.1945946f;
	color += image.sample(imageSmp, uv - float2(offset.x, 0.0f)) * 0.1945946f;
	color += image.sample(imageSmp, uv + float2(0.0f, offset.y)) * 0.1945946f;
	color += image.sample(imageSmp, uv - float2(0.0f, offset.y)) * 0.1945946f;
	color += image.sample(imageSmp, uv + offset) * 0.0945946f;
	color += image.sample(imageSmp, uv - offset) * 0.0945946f;
	color.a = 1.0f;
	if (fc_alphaTest != Q4M_AT_OFF) {
		if (q4m_alpha_test_fails(color.a, draw.d.z, fc_alphaTest)) {
			discard_fragment();
		}
	}
	return color;
}

static inline float q4m_view_dist_from_depth(float depth, float zNear) {
	return depth < 0.99999f ? q4m_linearize_depth(depth, zNear) : 4096.0f;
}

static inline void q4m_gather_depth_aware(
	texture2d<float> sceneTex, sampler sceneSmp,
	texture2d<float> depthTex, sampler depthSmp,
	float2 uv, float2 minUv, float2 maxUv, float2 kernelScale,
	float2 kernelPt, float radialWeight, float centerDist, float zNear,
	thread float4 &colorSum, thread float &weightSum)
{
	float2 sampleUv = clamp(uv + kernelPt * kernelScale, minUv, maxUv);
	float sampleDepth = depthTex.sample(depthSmp, sampleUv).x;
	float sampleDist = q4m_view_dist_from_depth(sampleDepth, zNear);
	float depthDelta = abs(sampleDist - centerDist);
	float depthTol = max(3.0f, min(centerDist, sampleDist) * 0.04f);
	float sameSurface = 1.0f - smoothstep(depthTol, depthTol * 4.0f, depthDelta);
	float w = radialWeight * mix(0.02f, 1.0f, sameSurface);
	colorSum += sceneTex.sample(sceneSmp, sampleUv) * w;
	weightSum += w;
}

fragment float4 material_depth_aware_blur_fs(
	MatStOut in [[stage_in]],
	constant Q4MMaterialParms &material [[buffer(4)]],
	texture2d<float> sceneTex [[texture(0)]],
	sampler sceneSmp [[sampler(0)]],
	texture2d<float> depthTex [[texture(1)]],
	sampler depthSmp [[sampler(1)]])
{
	float2 invTexSize = material.shaderParms[0].xy;
	float effectRange = material.shaderParms[1].x;
	float focus = material.shaderParms[2].x;
	float4 approachColor = material.shaderParms[3];
	float approachPercent = material.shaderParms[4].x;
	float distanceScale = material.shaderParms[5].x;

	float2 uv = in.texCoord;
	float4 scene = sceneTex.sample(sceneSmp, uv);
	float blurStrength = clamp(approachPercent, 0.0f, 1.0f);
	float zNear = max(distanceScale, 0.25f);
	float focusDist = max(focus, 0.0f);
	if (focusDist <= 0.0f) {
		float focusDepth = depthTex.sample(depthSmp, float2(0.5f)).x;
		focusDist = focusDepth < 0.99999f ? q4m_linearize_depth(focusDepth, zNear) : 16.0f;
	}
	float blurRange = max(effectRange, 0.0f);
	if (blurRange <= 0.0f) {
		blurRange = max(64.0f, focusDist * 0.25f);
	}

	float depth = depthTex.sample(depthSmp, uv).x;
	float viewDist = q4m_view_dist_from_depth(depth, zNear);
	float blurFactor = clamp(abs(viewDist - focusDist) / blurRange, 0.0f, 1.0f);
	float blurAmount = smoothstep(0.0f, 1.0f, blurFactor) * blurStrength;
	if (blurAmount <= 0.001f) {
		return scene;
	}

	float2 kernelScale = invTexSize * (24.0f * blurAmount);
	float2 minUv = invTexSize * 0.5f;
	float2 maxUv = float2(1.0f) - minUv;
	float4 blur = scene;
	float blurWeight = 1.0f;

	q4m_gather_depth_aware(sceneTex, sceneSmp, depthTex, depthSmp, uv, minUv, maxUv, kernelScale, float2( 0.197990f,  0.197990f), 0.86f, viewDist, zNear, blur, blurWeight);
	q4m_gather_depth_aware(sceneTex, sceneSmp, depthTex, depthSmp, uv, minUv, maxUv, kernelScale, float2(-0.197990f,  0.197990f), 0.86f, viewDist, zNear, blur, blurWeight);
	q4m_gather_depth_aware(sceneTex, sceneSmp, depthTex, depthSmp, uv, minUv, maxUv, kernelScale, float2(-0.197990f, -0.197990f), 0.86f, viewDist, zNear, blur, blurWeight);
	q4m_gather_depth_aware(sceneTex, sceneSmp, depthTex, depthSmp, uv, minUv, maxUv, kernelScale, float2( 0.197990f, -0.197990f), 0.86f, viewDist, zNear, blur, blurWeight);

	q4m_gather_depth_aware(sceneTex, sceneSmp, depthTex, depthSmp, uv, minUv, maxUv, kernelScale, float2( 0.620000f,  0.000000f), 0.46f, viewDist, zNear, blur, blurWeight);
	q4m_gather_depth_aware(sceneTex, sceneSmp, depthTex, depthSmp, uv, minUv, maxUv, kernelScale, float2( 0.310000f,  0.536936f), 0.46f, viewDist, zNear, blur, blurWeight);
	q4m_gather_depth_aware(sceneTex, sceneSmp, depthTex, depthSmp, uv, minUv, maxUv, kernelScale, float2(-0.310000f,  0.536936f), 0.46f, viewDist, zNear, blur, blurWeight);
	q4m_gather_depth_aware(sceneTex, sceneSmp, depthTex, depthSmp, uv, minUv, maxUv, kernelScale, float2(-0.620000f,  0.000000f), 0.46f, viewDist, zNear, blur, blurWeight);
	q4m_gather_depth_aware(sceneTex, sceneSmp, depthTex, depthSmp, uv, minUv, maxUv, kernelScale, float2(-0.310000f, -0.536936f), 0.46f, viewDist, zNear, blur, blurWeight);
	q4m_gather_depth_aware(sceneTex, sceneSmp, depthTex, depthSmp, uv, minUv, maxUv, kernelScale, float2( 0.310000f, -0.536936f), 0.46f, viewDist, zNear, blur, blurWeight);

	q4m_gather_depth_aware(sceneTex, sceneSmp, depthTex, depthSmp, uv, minUv, maxUv, kernelScale, float2( 0.923880f,  0.382683f), 0.14f, viewDist, zNear, blur, blurWeight);
	q4m_gather_depth_aware(sceneTex, sceneSmp, depthTex, depthSmp, uv, minUv, maxUv, kernelScale, float2( 0.382683f,  0.923880f), 0.14f, viewDist, zNear, blur, blurWeight);
	q4m_gather_depth_aware(sceneTex, sceneSmp, depthTex, depthSmp, uv, minUv, maxUv, kernelScale, float2(-0.382683f,  0.923880f), 0.14f, viewDist, zNear, blur, blurWeight);
	q4m_gather_depth_aware(sceneTex, sceneSmp, depthTex, depthSmp, uv, minUv, maxUv, kernelScale, float2(-0.923880f,  0.382683f), 0.14f, viewDist, zNear, blur, blurWeight);
	q4m_gather_depth_aware(sceneTex, sceneSmp, depthTex, depthSmp, uv, minUv, maxUv, kernelScale, float2(-0.923880f, -0.382683f), 0.14f, viewDist, zNear, blur, blurWeight);
	q4m_gather_depth_aware(sceneTex, sceneSmp, depthTex, depthSmp, uv, minUv, maxUv, kernelScale, float2(-0.382683f, -0.923880f), 0.14f, viewDist, zNear, blur, blurWeight);
	q4m_gather_depth_aware(sceneTex, sceneSmp, depthTex, depthSmp, uv, minUv, maxUv, kernelScale, float2( 0.382683f, -0.923880f), 0.14f, viewDist, zNear, blur, blurWeight);
	q4m_gather_depth_aware(sceneTex, sceneSmp, depthTex, depthSmp, uv, minUv, maxUv, kernelScale, float2( 0.923880f, -0.382683f), 0.14f, viewDist, zNear, blur, blurWeight);

	blur /= max(blurWeight, 0.0001f);
	float4 mixed = mix(scene, blur, blurAmount);
	float tintAmount = blurAmount * clamp(approachColor.a, 0.0f, 1.0f) * 0.04f;
	mixed.rgb = mix(mixed.rgb, approachColor.rgb, tintAmount);
	mixed.a = scene.a;
	return mixed;
}

static inline float4 q4m_depth_texture_eval(
	MatStOut in, constant Q4MDraw &draw, constant Q4MMaterialParms &material,
	texture2d<float> image, sampler imageSmp)
{
	float alpha = image.sample(imageSmp, in.texCoord).a;
	float linearDepth = q4m_linearize_depth(in.position.z, 0.25f);
	float normDepth = clamp(linearDepth / max(material.shaderParms[0].x, 1.0f), 0.0f, 1.0f);
	float4 color = float4(float3(normDepth), alpha);
	if (fc_alphaTest != Q4M_AT_OFF) {
		if (q4m_alpha_test_fails(color.a, draw.d.z, fc_alphaTest)) {
			discard_fragment();
		}
	}
	return color;
}

fragment float4 material_depth_texture_fs(
	MatStOut in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	constant Q4MMaterialParms &material [[buffer(4)]],
	texture2d<float> image [[texture(0)]],
	sampler imageSmp [[sampler(0)]])
{
	return q4m_depth_texture_eval(in, draw, material, image, imageSmp);
}

fragment float4 material_depth_texture2_fs(
	MatStOut in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	constant Q4MMaterialParms &material [[buffer(4)]],
	texture2d<float> image [[texture(0)]],
	sampler imageSmp [[sampler(0)]])
{
	return q4m_depth_texture_eval(in, draw, material, image, imageSmp);
}

static inline float2 q4m_displacement_coord(
	float2 tc, float scrollX, float scrollY, float sizeX, float sizeY)
{
	float2 newSize = float2(sizeX, sizeY) * 0.5f + float2(1.5f);
	float2 newScroll = float2(scrollX, scrollY) * 0.2f;
	return (tc - float2(0.5f)) * newSize + newScroll + float2(0.5f);
}

fragment float4 material_displacement_fs(
	MatColorOut in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	constant Q4MMaterialParms &material [[buffer(4)]],
	texture2d<float> image [[texture(0)]],
	sampler imageSmp [[sampler(0)]],
	texture2d<float> dispMap [[texture(1)]],
	sampler dispSmp [[sampler(1)]])
{
	float2 dispTC = q4m_displacement_coord(
		in.texCoord,
		material.shaderParms[0].x, material.shaderParms[1].x,
		material.shaderParms[2].x, material.shaderParms[3].x);
	float2 offset = dispMap.sample(dispSmp, dispTC).xy * material.shaderParms[4].x;
	float4 color = image.sample(imageSmp, in.texCoord + offset) * in.color;
	if (fc_alphaTest != Q4M_AT_OFF) {
		if (q4m_alpha_test_fails(color.a, draw.d.z, fc_alphaTest)) {
			discard_fragment();
		}
	}
	return color;
}

fragment float4 material_displacement2_fs(
	MatColorOut in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	constant Q4MMaterialParms &material [[buffer(4)]],
	texture2d<float> image [[texture(0)]],
	sampler imageSmp [[sampler(0)]],
	texture2d<float> dispMap [[texture(1)]],
	sampler dispSmp [[sampler(1)]],
	texture2d<float> effectA [[texture(2)]],
	sampler effectASmp [[sampler(2)]],
	texture2d<float> effectB [[texture(3)]],
	sampler effectBSmp [[sampler(3)]],
	texture2d<float> maskTex [[texture(4)]],
	sampler maskSmp [[sampler(4)]])
{
	float2 offsetTC = in.texCoord + float2(0.0f, material.shaderParms[0].x);
	float2 offset = dispMap.sample(dispSmp, offsetTC).xy * material.shaderParms[3].x;
	float2 dispTC = in.texCoord + offset;

	float4 base = image.sample(imageSmp, dispTC) * material.shaderParms[6].x;
	float2 eATC = float2(dispTC.x, dispTC.y * material.shaderParms[4].x + material.shaderParms[1].x);
	float2 eBTC = float2(dispTC.x, dispTC.y * material.shaderParms[5].x + material.shaderParms[2].x);
	float4 eA = effectA.sample(effectASmp, eATC) * material.shaderParms[7].x;
	float4 eB = effectB.sample(effectBSmp, eBTC) * material.shaderParms[8].x;
	float mask = maskTex.sample(maskSmp, in.texCoord).r;
	float4 color = (base + eA + eB) * mask * in.color;
	if (fc_alphaTest != Q4M_AT_OFF) {
		if (q4m_alpha_test_fails(color.a, draw.d.z, fc_alphaTest)) {
			discard_fragment();
		}
	}
	return color;
}

struct DispCubeOut {
	float4 position   [[position, invariant]];
	float2 texCoord   [[user(loc0)]];
	float2 dispTC     [[user(loc1)]];
	float4 color      [[user(loc2)]];
	float3 normal     [[user(loc3)]];
	float3 viewVector [[user(loc4)]];
};

vertex DispCubeOut material_displacement_cube_vs(
	MatFullIn in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	constant Q4MMaterialParms &material [[buffer(4)]])
{
	DispCubeOut out;
	out.position = draw.mvp * float4(in.position, 1.0f);
	out.texCoord = in.st;
	out.dispTC = q4m_displacement_coord(
		in.st,
		material.shaderParms[0].x, material.shaderParms[1].x,
		material.shaderParms[2].x, material.shaderParms[3].x);
	out.color = q4m_apply_vertex_color(in.color, fc_vertexColor) * draw.a;
	out.normal = in.normal;
	out.viewVector = material.shaderParms[5].xyz - in.position;
	return out;
}

fragment float4 material_displacement_cube_fs(
	DispCubeOut in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	constant Q4MMaterialParms &material [[buffer(4)]],
	texture2d<float> image [[texture(0)]],
	sampler imageSmp [[sampler(0)]],
	texture2d<float> dispMap [[texture(1)]],
	sampler dispSmp [[sampler(1)]],
	texturecube<float> cubeImage [[texture(2)]],
	sampler cubeSmp [[sampler(2)]])
{
	float2 offset = dispMap.sample(dispSmp, in.dispTC).xy * material.shaderParms[4].x;
	float3 normal = q4m_safe_normalize(in.normal);
	float3 reflVec = reflect(-in.viewVector, normal);
	float3 cubeOffset = float3(offset.x + offset.y, offset.x, offset.y) * 128.0f;
	float4 reflected = cubeImage.sample(cubeSmp, reflVec + cubeOffset);
	float4 straight = image.sample(imageSmp, in.texCoord + offset);
	float4 color = float4(reflected.rgb + straight.rgb, 1.0f) * in.color;
	if (fc_alphaTest != Q4M_AT_OFF) {
		if (q4m_alpha_test_fails(color.a, draw.d.z, fc_alphaTest)) {
			discard_fragment();
		}
	}
	return color;
}

fragment float4 material_displacement_two_stage_fs(
	MatColorOut in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	constant Q4MMaterialParms &material [[buffer(4)]],
	texture2d<float> image [[texture(0)]],
	sampler imageSmp [[sampler(0)]],
	texture2d<float> dispMap [[texture(1)]],
	sampler dispSmp [[sampler(1)]],
	texture2d<float> dispMap2 [[texture(2)]],
	sampler dispSmp2 [[sampler(2)]])
{
	float2 c1 = q4m_displacement_coord(
		in.texCoord,
		material.shaderParms[0].x, material.shaderParms[1].x,
		material.shaderParms[2].x, material.shaderParms[3].x);
	float2 c2 = q4m_displacement_coord(
		in.texCoord,
		material.shaderParms[5].x, material.shaderParms[6].x,
		material.shaderParms[7].x, material.shaderParms[8].x);
	float2 offset =
		dispMap.sample(dispSmp, c1).xy * material.shaderParms[4].x +
		dispMap2.sample(dispSmp2, c2).xy * material.shaderParms[9].x;
	float4 color = image.sample(imageSmp, in.texCoord + offset) * in.color;
	if (fc_alphaTest != Q4M_AT_OFF) {
		if (q4m_alpha_test_fails(color.a, draw.d.z, fc_alphaTest)) {
			discard_fragment();
		}
	}
	return color;
}

fragment float4 material_ghost_pulling_fs(
	MatColorOut in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	constant Q4MMaterialParms &material [[buffer(4)]],
	texture2d<float> image [[texture(0)]],
	sampler imageSmp [[sampler(0)]],
	texture2d<float> dispMap [[texture(1)]],
	sampler dispSmp [[sampler(1)]])
{
	float2 dispTC = q4m_displacement_coord(
		in.texCoord,
		material.shaderParms[0].x, material.shaderParms[1].x,
		material.shaderParms[2].x, material.shaderParms[3].x);
	float2 dir = dispMap.sample(dispSmp, dispTC).xy * 2.0f - float2(1.0f);
	float distLen = max(abs(material.shaderParms[4].x), 1.0e-4f);
	float4 color = image.sample(imageSmp, in.texCoord + dir / distLen) * in.color;
	if (fc_alphaTest != Q4M_AT_OFF) {
		if (q4m_alpha_test_fails(color.a, draw.d.z, fc_alphaTest)) {
			discard_fragment();
		}
	}
	return color;
}

fragment float4 material_medlabs_fs(
	MatStOut in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	constant Q4MMaterialParms &material [[buffer(4)]],
	texture2d<float> depthTex [[texture(0)]],
	sampler depthSmp [[sampler(0)]],
	texture2d<float> blurTex [[texture(1)]],
	sampler blurSmp [[sampler(1)]],
	texture2d<float> varianceTex [[texture(2)]],
	sampler varianceSmp [[sampler(2)]])
{
	float2 uv = in.texCoord;
	float depth = depthTex.sample(depthSmp, uv).r;
	float3 blurred = blurTex.sample(blurSmp, uv).rgb;
	float safeRange = max(material.shaderParms[0].x, 0.01f);
	float focus = material.shaderParms[1].x;
	float scroll = material.shaderParms[2].x;
	float4 approachColor = material.shaderParms[3];
	float tintAmount = clamp(material.shaderParms[4].x, 0.0f, 1.0f);

	float clearBand = max(0.015f, 1.0f / (safeRange * 6.0f));
	float blurFactor = smoothstep(clearBand, clearBand * (1.5f + safeRange * 0.5f), abs(depth - focus));
	float2 varTC = fract(uv + float2(scroll, scroll * 0.61803399f));
	float varMap = varianceTex.sample(varianceSmp, varTC).r;
	float procVar = sin((uv.x + uv.y + scroll) * 6.28318531f) * 0.5f + 0.5f;
	float3 overlay = mix(blurred, approachColor.rgb, tintAmount * procVar * varMap);
	float alpha = blurFactor * clamp(0.6f + tintAmount * 0.4f, 0.0f, 1.0f);
	float4 color = float4(overlay, alpha);
	if (fc_alphaTest != Q4M_AT_OFF) {
		if (q4m_alpha_test_fails(color.a, draw.d.z, fc_alphaTest)) {
			discard_fragment();
		}
	}
	return color;
}

fragment float4 material_multiply_blend_fs(
	MatColorOut in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	texture2d<float> image [[texture(0)]],
	sampler imageSmp [[sampler(0)]])
{
	float4 color = image.sample(imageSmp, in.texCoord) * in.color.a + float4(0.5f) * (1.0f - in.color.a);
	if (fc_alphaTest != Q4M_AT_OFF) {
		if (q4m_alpha_test_fails(color.a, draw.d.z, fc_alphaTest)) {
			discard_fragment();
		}
	}
	return color;
}

static inline float3 q4m_smaa_perceptual(float3 c, float4 sourceColorSpace) {
	c = clamp(c, float3(0.0f), float3(1.0f));
	if (abs(sourceColorSpace.x - 1.0f) < 0.5f) {
		float gamma = max(sourceColorSpace.y, 0.0001f);
		return pow(c, float3(1.0f / gamma));
	}
	return c;
}

static inline float q4m_smaa_color_delta(float3 a, float3 b) {
	float3 d = abs(a - b);
	return max(max(d.r, d.g), d.b);
}

fragment float4 material_smaa_edge_fs(
	MatStOut in [[stage_in]],
	constant Q4MMaterialParms &material [[buffer(4)]],
	texture2d<float> colorTex [[texture(0)]],
	sampler colorSmp [[sampler(0)]])
{
	const float3 kLuma = float3(0.2126f, 0.7152f, 0.0722f);
	float2 invTexSize = material.shaderParms[0].xy;
	float4 srcCS = material.shaderParms[1];
	float4 quality = material.shaderParms[2];
	uint flipMask = static_cast<uint>(material.shaderParms[12].y);

	float2 tc = in.texCoord;
	float4 off0 = invTexSize.xyxy * float4(-1.0f, 0.0f, 0.0f, -1.0f) + tc.xyxy;
	float threshold = max(quality.y, 0.0001f);
	bool colorMode = abs(quality.x - 1.0f) < 0.5f;

	float3 c = q4m_smaa_perceptual(colorTex.sample(colorSmp, q4m_material_image_coord(tc, flipMask, 0u), level(0.0f)).rgb, srcCS);
	float3 cL = q4m_smaa_perceptual(colorTex.sample(colorSmp, q4m_material_image_coord(off0.xy, flipMask, 0u), level(0.0f)).rgb, srcCS);
	float3 cT = q4m_smaa_perceptual(colorTex.sample(colorSmp, q4m_material_image_coord(off0.zw, flipMask, 0u), level(0.0f)).rgb, srcCS);

	float4 delta;
	if (colorMode) {
		delta.xy = float2(q4m_smaa_color_delta(c, cL), q4m_smaa_color_delta(c, cT));
	} else {
		float luma = dot(c, kLuma);
		delta.xy = abs(luma - float2(dot(cL, kLuma), dot(cT, kLuma)));
	}
	float2 edges = step(float2(threshold), delta.xy);
	if (dot(edges, float2(1.0f)) == 0.0f) {
		discard_fragment();
	}

	float4 off1 = invTexSize.xyxy * float4(1.0f, 0.0f, 0.0f, 1.0f) + tc.xyxy;
	float4 off2 = invTexSize.xyxy * float4(-2.0f, 0.0f, 0.0f, -2.0f) + tc.xyxy;
	float lcaf = max(quality.w, 0.0f);

	float3 cR = q4m_smaa_perceptual(colorTex.sample(colorSmp, q4m_material_image_coord(off1.xy, flipMask, 0u), level(0.0f)).rgb, srcCS);
	float3 cB = q4m_smaa_perceptual(colorTex.sample(colorSmp, q4m_material_image_coord(off1.zw, flipMask, 0u), level(0.0f)).rgb, srcCS);
	if (colorMode) {
		delta.zw = float2(q4m_smaa_color_delta(c, cR), q4m_smaa_color_delta(c, cB));
	} else {
		float luma = dot(c, kLuma);
		delta.zw = abs(luma - float2(dot(cR, kLuma), dot(cB, kLuma)));
	}
	float2 maxDelta = max(delta.xy, delta.zw);

	float3 cLL = q4m_smaa_perceptual(colorTex.sample(colorSmp, q4m_material_image_coord(off2.xy, flipMask, 0u), level(0.0f)).rgb, srcCS);
	float3 cTT = q4m_smaa_perceptual(colorTex.sample(colorSmp, q4m_material_image_coord(off2.zw, flipMask, 0u), level(0.0f)).rgb, srcCS);
	if (colorMode) {
		delta.zw = float2(q4m_smaa_color_delta(cL, cLL), q4m_smaa_color_delta(cT, cTT));
	} else {
		delta.zw = abs(float2(dot(cL, kLuma), dot(cT, kLuma)) - float2(dot(cLL, kLuma), dot(cTT, kLuma)));
	}
	maxDelta = max(maxDelta, delta.zw);
	float finalDelta = max(maxDelta.x, maxDelta.y);
	edges *= step(float2(finalDelta), float2(lcaf) * delta.xy);
	return float4(edges, 0.0f, 0.0f);
}

static inline float2 q4m_smaa_round2(float2 v) {
	return floor(v + float2(0.5f));
}

static inline float q4m_smaa_search_len(
	texture2d<float> searchTex, sampler searchSmp, uint flipMask, float2 e, float offsetVal)
{
	const float2 kSearchSize = float2(66.0f, 33.0f);
	const float2 kPackedSize = float2(64.0f, 16.0f);
	float2 scale = (kSearchSize * float2(0.5f, -1.0f) + float2(-1.0f, 1.0f)) / kPackedSize;
	float2 bias = (kSearchSize * float2(offsetVal, 1.0f) + float2(0.5f, -0.5f)) / kPackedSize;
	return searchTex.sample(searchSmp, q4m_material_image_coord(scale * e + bias, flipMask, 2u), level(0.0f)).r;
}

static inline float q4m_smaa_search_x_left(
	texture2d<float> edgesTex, sampler edgesSmp, texture2d<float> searchTex, sampler searchSmp,
	uint flipMask, float invX, float2 tc, float endVal)
{
	float stepX = 2.0f * invX;
	float2 sc = q4m_material_image_coord(tc, flipMask, 0u);
	float2 e = float2(0.0f, 1.0f);
	while (tc.x > endVal && e.g > 0.8281f && e.r == 0.0f) {
		e = edgesTex.sample(edgesSmp, sc, level(0.0f)).rg;
		tc.x -= stepX;
		sc.x -= stepX;
	}
	float offVal = -(255.0f / 127.0f) * q4m_smaa_search_len(searchTex, searchSmp, flipMask, e, 0.0f) + 3.25f;
	return invX * offVal + tc.x;
}

static inline float q4m_smaa_search_x_right(
	texture2d<float> edgesTex, sampler edgesSmp, texture2d<float> searchTex, sampler searchSmp,
	uint flipMask, float invX, float2 tc, float endVal)
{
	float stepX = 2.0f * invX;
	float2 sc = q4m_material_image_coord(tc, flipMask, 0u);
	float2 e = float2(0.0f, 1.0f);
	while (tc.x < endVal && e.g > 0.8281f && e.r == 0.0f) {
		e = edgesTex.sample(edgesSmp, sc, level(0.0f)).rg;
		tc.x += stepX;
		sc.x += stepX;
	}
	float offVal = -(255.0f / 127.0f) * q4m_smaa_search_len(searchTex, searchSmp, flipMask, e, 0.5f) + 3.25f;
	return -invX * offVal + tc.x;
}

static inline float q4m_smaa_search_y_up(
	texture2d<float> edgesTex, sampler edgesSmp, texture2d<float> searchTex, sampler searchSmp,
	uint flipMask, float invY, float2 tc, float endVal)
{
	bool flipEdges = (flipMask & 1u) != 0u;
	float stepY = 2.0f * invY;
	float2 sc = flipEdges ? float2(tc.x, 1.0f - tc.y) : tc;
	float sStepY = flipEdges ? stepY : -stepY;
	float2 e = float2(1.0f, 0.0f);
	while (tc.y > endVal && e.r > 0.8281f && e.g == 0.0f) {
		e = edgesTex.sample(edgesSmp, sc, level(0.0f)).rg;
		tc.y -= stepY;
		sc.y += sStepY;
	}
	float offVal = -(255.0f / 127.0f) * q4m_smaa_search_len(searchTex, searchSmp, flipMask, e.gr, 0.0f) + 3.25f;
	return invY * offVal + tc.y;
}

static inline float q4m_smaa_search_y_down(
	texture2d<float> edgesTex, sampler edgesSmp, texture2d<float> searchTex, sampler searchSmp,
	uint flipMask, float invY, float2 tc, float endVal)
{
	bool flipEdges = (flipMask & 1u) != 0u;
	float stepY = 2.0f * invY;
	float2 sc = flipEdges ? float2(tc.x, 1.0f - tc.y) : tc;
	float sStepY = flipEdges ? -stepY : stepY;
	float2 e = float2(1.0f, 0.0f);
	while (tc.y < endVal && e.r > 0.8281f && e.g == 0.0f) {
		e = edgesTex.sample(edgesSmp, sc, level(0.0f)).rg;
		tc.y += stepY;
		sc.y += sStepY;
	}
	float offVal = -(255.0f / 127.0f) * q4m_smaa_search_len(searchTex, searchSmp, flipMask, e.gr, 0.5f) + 3.25f;
	return -invY * offVal + tc.y;
}

static inline float2 q4m_smaa_sample_area(
	texture2d<float> areaTex, sampler areaSmp, uint flipMask,
	float2 dist, float e1, float e2, float offVal)
{
	const float2 kAreaPx = float2(1.0f / 160.0f, 1.0f / 560.0f);
	float2 tc = float2(16.0f) * q4m_smaa_round2(4.0f * float2(e1, e2)) + dist;
	tc = kAreaPx * tc + 0.5f * kAreaPx;
	tc.y = (1.0f / 7.0f) * offVal + tc.y;
	return areaTex.sample(areaSmp, q4m_material_image_coord(tc, flipMask, 1u), level(0.0f)).rg;
}

fragment float4 material_smaa_weights_fs(
	MatStOut in [[stage_in]],
	constant Q4MMaterialParms &material [[buffer(4)]],
	texture2d<float> edgesTex [[texture(0)]],
	sampler edgesSmp [[sampler(0)]],
	texture2d<float> areaTex [[texture(1)]],
	sampler areaSmp [[sampler(1)]],
	texture2d<float> searchTex [[texture(2)]],
	sampler searchSmp [[sampler(2)]])
{
	uint flipMask = static_cast<uint>(material.shaderParms[12].y);
	float2 tc = in.texCoord;
	float2 e = edgesTex.sample(edgesSmp, q4m_material_image_coord(tc, flipMask, 0u), level(0.0f)).rg;
	if (e.r == 0.0f && e.g == 0.0f) {
		discard_fragment();
	}

	float2 invTexSize = material.shaderParms[0].xy;
	float2 rtSize = max(material.shaderParms[1].xy, float2(1.0f));
	float2 pixcoord = tc * rtSize;
	float maxSteps = clamp(material.shaderParms[2].z, 1.0f, 32.0f);

	float4 off0 = invTexSize.xyxy * float4(-0.25f, -0.125f, 1.25f, -0.125f) + tc.xyxy;
	float4 off1 = invTexSize.xyxy * float4(-0.125f, -0.25f, -0.125f, 1.25f) + tc.xyxy;
	float4 off2 = float4(invTexSize.x, invTexSize.x, invTexSize.y, invTexSize.y)
		* (float4(-2.0f, 2.0f, -2.0f, 2.0f) * maxSteps)
		+ float4(off0.x, off0.z, off1.y, off1.w);

	float4 weights = float4(0.0f);
	if (e.g > 0.0f) {
		float3 coords;
		coords.x = q4m_smaa_search_x_left(edgesTex, edgesSmp, searchTex, searchSmp, flipMask, invTexSize.x, off0.xy, off2.x);
		coords.y = off1.y;
		float leftEdge = edgesTex.sample(edgesSmp, q4m_material_image_coord(coords.xy, flipMask, 0u), level(0.0f)).r;
		coords.z = q4m_smaa_search_x_right(edgesTex, edgesSmp, searchTex, searchSmp, flipMask, invTexSize.x, off0.zw, off2.y);
		float2 d = abs(q4m_smaa_round2(rtSize.xx * float2(coords.x, coords.z) - pixcoord.xx));
		float rightEdge = edgesTex.sample(edgesSmp, q4m_material_image_coord(coords.zy + float2(invTexSize.x, 0.0f), flipMask, 0u), level(0.0f)).r;
		weights.rg = q4m_smaa_sample_area(areaTex, areaSmp, flipMask, sqrt(d), leftEdge, rightEdge, 0.0f);
	}
	if (e.r > 0.0f) {
		float3 coords;
		coords.y = q4m_smaa_search_y_up(edgesTex, edgesSmp, searchTex, searchSmp, flipMask, invTexSize.y, off1.xy, off2.z);
		coords.x = off0.x;
		float topEdge = edgesTex.sample(edgesSmp, q4m_material_image_coord(coords.xy, flipMask, 0u), level(0.0f)).g;
		coords.z = q4m_smaa_search_y_down(edgesTex, edgesSmp, searchTex, searchSmp, flipMask, invTexSize.y, off1.zw, off2.w);
		float2 d = abs(q4m_smaa_round2(rtSize.yy * float2(coords.y, coords.z) - pixcoord.yy));
		float bottomEdge = edgesTex.sample(edgesSmp, q4m_material_image_coord(coords.xz + float2(0.0f, invTexSize.y), flipMask, 0u), level(0.0f)).g;
		weights.ba = q4m_smaa_sample_area(areaTex, areaSmp, flipMask, sqrt(d), topEdge, bottomEdge, 0.0f);
	}
	return weights;
}

fragment float4 material_smaa_blend_fs(
	MatStOut in [[stage_in]],
	constant Q4MMaterialParms &material [[buffer(4)]],
	texture2d<float> colorTex [[texture(0)]],
	sampler colorSmp [[sampler(0)]],
	texture2d<float> blendTex [[texture(1)]],
	sampler blendSmp [[sampler(1)]])
{
	float2 invTexSize = material.shaderParms[0].xy;
	uint flipMask = static_cast<uint>(material.shaderParms[12].y);
	float2 tc = in.texCoord;

	float4 a;
	a.x = blendTex.sample(blendSmp, q4m_material_image_coord(tc + float2(invTexSize.x, 0.0f), flipMask, 1u), level(0.0f)).a;
	a.y = blendTex.sample(blendSmp, q4m_material_image_coord(tc + float2(0.0f, invTexSize.y), flipMask, 1u), level(0.0f)).g;
	a.wz = blendTex.sample(blendSmp, q4m_material_image_coord(tc, flipMask, 1u), level(0.0f)).xz;
	if (dot(a, float4(1.0f)) < 0.00001f) {
		return colorTex.sample(colorSmp, q4m_material_image_coord(tc, flipMask, 0u), level(0.0f));
	}

	bool horizontal = max(a.x, a.z) > max(a.y, a.w);
	float4 blendOffset = horizontal ? float4(a.x, 0.0f, a.z, 0.0f) : float4(0.0f, a.y, 0.0f, a.w);
	float2 blendWeight = horizontal ? a.xz : a.yw;
	blendWeight /= max(dot(blendWeight, float2(1.0f)), 0.00001f);
	float4 blendCoord = blendOffset * float4(invTexSize, -invTexSize) + tc.xyxy;
	float4 c = blendWeight.x * colorTex.sample(colorSmp, q4m_material_image_coord(blendCoord.xy, flipMask, 0u), level(0.0f));
	c += blendWeight.y * colorTex.sample(colorSmp, q4m_material_image_coord(blendCoord.zw, flipMask, 0u), level(0.0f));
	return c;
}

struct SniperOut {
	float4 position [[position, invariant]];
	float2 texCoord [[user(loc0)]];
	float2 scopeTC  [[user(loc1)]];
};

vertex SniperOut material_sniper_stretch2_vs(
	MatStIn in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	constant Q4MMaterialParms &material [[buffer(4)]])
{
	SniperOut out;
	out.position = draw.mvp * float4(in.position, 1.0f);
	out.texCoord = in.st * material.shaderParms[0].xy;
	out.scopeTC = in.st;
	return out;
}

fragment float4 material_sniper_stretch2_fs(
	SniperOut in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	constant Q4MMaterialParms &material [[buffer(4)]],
	texture2d<float> bgImage [[texture(0)]],
	sampler bgSmp [[sampler(0)]],
	texture2d<float> scopeTex [[texture(1)]],
	sampler scopeSmp [[sampler(1)]])
{
	float4 scopeArea = scopeTex.sample(scopeSmp, in.scopeTC);
	bool hasVp = material.shaderParms[12].x > 0.0f
		&& all(material.shaderParms[14].xy > float2(0.0f))
		&& all(material.shaderParms[15].xy > float2(0.0f));

	float2 halfScale;
	float2 start;
	if (!hasVp) {
		halfScale = material.shaderParms[1].xy;
		start = in.texCoord;
	} else {
		start = q4m_current_render_coord(in.position.xy, material);
		halfScale = material.shaderParms[15].xy * 0.5f;
	}

	float2 blurDir = start - halfScale;
	float blurLen = length(blurDir);
	blurDir = blurLen > 0.0f ? (blurDir / blurLen) : float2(0.0f);

	float4 sceneColor = bgImage.sample(bgSmp, start);
	float4 color = sceneColor;
	if (scopeArea.r != 0.0f) {
		float2 amount = blurDir * scopeArea.r * 0.25f;
		float4 blurColor =
			bgImage.sample(bgSmp, start - amount * 1.5f) +
			bgImage.sample(bgSmp, start - amount * 1.4f) +
			bgImage.sample(bgSmp, start - amount * 1.3f) +
			bgImage.sample(bgSmp, start - amount * 1.2f) +
			bgImage.sample(bgSmp, start - amount * 1.1f) +
			bgImage.sample(bgSmp, start - amount * 1.0f);
		blurColor /= 6.0f;
		color = (blurColor + material.shaderParms[2]) * 0.5f;
	}

	float blurCoverage = smoothstep(0.0f, 8.0f / 255.0f, scopeArea.r);
	color = mix(sceneColor, color, blurCoverage);
	if (fc_alphaTest != Q4M_AT_OFF) {
		if (q4m_alpha_test_fails(color.a, draw.d.z, fc_alphaTest)) {
			discard_fragment();
		}
	}
	return color;
}

struct WaterOut {
	float4 position       [[position, invariant]];
	float2 normalTC0      [[user(loc0)]];
	float2 normalTC1      [[user(loc1)]];
	float3 localPosition  [[user(loc2)]];
	float3 localNormal    [[user(loc3)]];
	float3 localTangent   [[user(loc4)]];
	float3 localBitangent [[user(loc5)]];
};

vertex WaterOut material_water_vs(
	MatFullIn in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	constant Q4MMaterialParms &material [[buffer(4)]])
{
	WaterOut out;
	out.position = draw.mvp * float4(in.position, 1.0f);
	float4 ts0 = material.shaderParms[4];
	float4 ts1 = material.shaderParms[5];
	out.normalTC0 = in.st * ts0.zw + ts0.xy;
	out.normalTC1 = in.st * ts1.zw + ts1.xy;
	out.localPosition = in.position;
	out.localNormal = in.normal;
	out.localTangent = in.tangent0;
	out.localBitangent = in.tangent1;
	return out;
}

fragment float4 material_water_fs(
	WaterOut in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	constant Q4MMaterialParms &material [[buffer(4)]],
	texture2d<float> noiseNorm0 [[texture(0)]],
	sampler noiseSmp0 [[sampler(0)]],
	texture2d<float> noiseNorm1 [[texture(1)]],
	sampler noiseSmp1 [[sampler(1)]],
	texture2d<float> reflectTex [[texture(2)]],
	sampler reflectSmp [[sampler(2)]],
	texture2d<float> refractTex [[texture(3)]],
	sampler refractSmp [[sampler(3)]])
{
	float3 n0 = q4m_safe_normalize(q4m_decode_rxgb_normal(noiseNorm0.sample(noiseSmp0, in.normalTC0)));
	float3 n1 = q4m_safe_normalize(q4m_decode_rxgb_normal(noiseNorm1.sample(noiseSmp1, in.normalTC1)));
	float4 distScale = material.shaderParms[7];
	float3 tangentNormal = q4m_safe_normalize(float3(
		n0.xy * distScale.z + n1.xy * distScale.w,
		max(0.08f, n0.z * distScale.z + n1.z * distScale.w)));
	float3 objNormal = q4m_safe_normalize(
		tangentNormal.x * in.localTangent +
		tangentNormal.y * in.localBitangent +
		tangentNormal.z * in.localNormal);
	float3 toEye = q4m_safe_normalize(material.shaderParms[8].xyz - in.localPosition);

	float ior = max(material.shaderParms[0].x, 1.0001f);
	float fresnelPower = max(material.shaderParms[0].y, 0.001f);
	float f0 = (ior - 1.0f) / (ior + 1.0f);
	f0 *= f0;
	float fresnel = f0 + (1.0f - f0) * pow(1.0f - clamp(dot(toEye, objNormal), 0.0f, 1.0f), fresnelPower);

	float2 vpSize = max(material.shaderParms[14].xy, float2(1.0f));
	float2 texScale = max(material.shaderParms[15].xy, float2(1.0e-6f));
	float2 baseCoord = q4m_current_render_coord(in.position.xy, material);
	float2 refractOff = tangentNormal.xy * distScale.x / vpSize * texScale;
	float2 reflectOff = tangentNormal.xy * distScale.y / vpSize * texScale;

	float2 potCorr = material.shaderParms[3].xy;
	if (any(potCorr <= float2(0.0f))) {
		potCorr = float2(1.0f);
	}
	float2 maxCoord = min(texScale, potCorr);
	float2 refractCoord = clamp(baseCoord + refractOff, float2(0.0f), maxCoord);
	float2 reflectCoord = clamp(baseCoord - reflectOff, float2(0.0f), maxCoord);

	float3 refracted = refractTex.sample(refractSmp, refractCoord).rgb;
	float3 reflected = reflectTex.sample(reflectSmp, reflectCoord).rgb;
	float facing = clamp(abs(objNormal.z), 0.0f, 1.0f);
	float3 waterTint = mix(material.shaderParms[2].rgb, material.shaderParms[1].rgb, facing);
	float3 color = mix(refracted * waterTint, reflected, fresnel);
	float4 fog = material.shaderParms[6];
	color = mix(color, fog.rgb, clamp(fog.a * (1.0f - facing), 0.0f, 1.0f));

	float4 result = float4(color, 1.0f) * draw.a;
	if (fc_alphaTest != Q4M_AT_OFF) {
		if (q4m_alpha_test_fails(result.a, draw.d.z, fc_alphaTest)) {
			discard_fragment();
		}
	}
	return result;
}
