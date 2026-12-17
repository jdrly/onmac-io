// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#include "q4m_common.h"

struct SoftParticleIn {
	float4 position [[position]];
	float2 texCoord [[user(loc0)]];
	float4 color    [[user(loc1)]];
};

static inline float q4m_view_space_z_from_depth(float depth, float2 depthProj) {
	float ndcDepth = depth * 2.0f - 1.0f;
	float denom = ndcDepth + depthProj.x;
	if (abs(denom) < 0.00001f) {
		denom = (denom < 0.0f) ? -0.00001f : 0.00001f;
	}
	return (-depthProj.y) / denom;
}

[[early_fragment_tests]]
fragment float4 softparticle_fs(
	SoftParticleIn in [[stage_in]],
	constant Q4MStage &stage [[buffer(4)]],
	texture2d<float> particleTex [[texture(0)]],
	sampler particleSmp [[sampler(0)]],
	depth2d<float> sceneDepthTex [[texture(1)]],
	sampler sceneDepthSmp [[sampler(1)]])
{
	float4 particle = particleTex.sample(particleSmp, in.texCoord) * in.color;
	const bool isAdd = (stage.stageParams.w > 0.5f);
	const float coverage = isAdd
		? max(particle.r, max(particle.g, particle.b))
		: particle.a;
	if (coverage <= 0.00001f) {
		return float4(0.0f);
	}

	float2 depthUv = (in.position.xy - stage.screenParams.xy) * stage.screenParams.zw;
	float fade = 1.0f;

	if (depthUv.x >= 0.0f && depthUv.y >= 0.0f && depthUv.x <= 1.0f && depthUv.y <= 1.0f) {
		float sceneDepth = sceneDepthTex.sample(sceneDepthSmp, depthUv);
		float rawSep = sceneDepth - in.position.z;
		if (sceneDepth < 0.99999f && rawSep > 0.0f) {
			float sceneViewDepth = abs(q4m_view_space_z_from_depth(sceneDepth, stage.stageParams.xy));
			float partViewDepth = abs(q4m_view_space_z_from_depth(in.position.z, stage.stageParams.xy));
			float sep = max(sceneViewDepth - partViewDepth, 0.0f);
			if (sep <= 0.0001f && rawSep > 0.0f) {
				float depthToWorld = (2.0f * partViewDepth * partViewDepth) / max(abs(stage.stageParams.y), 0.0001f);
				sep = rawSep * max(depthToWorld, 1.0f);
			}
			fade = smoothstep(0.0f, max(stage.stageParams.z, 1.0f), sep);
		}
	}

	if (isAdd) {
		particle.rgb *= fade;
		particle.a *= fade;
	} else {
		particle.a *= fade;
	}

	return particle;
}
