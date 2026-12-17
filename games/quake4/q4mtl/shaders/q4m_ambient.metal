// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#include "q4m_common.h"

struct StageIn {
	float3 position [[attribute(0)]];
	float4 color    [[attribute(1)]];
	float3 normal   [[attribute(2)]];
	float2 st       [[attribute(5)]];
};

struct StageOut {
	float4 position [[position, invariant]];
	float4 texCoord [[user(loc0)]];
	float4 color    [[user(loc1)]];
	float3 normal   [[user(loc2)]];
	float3 toEye    [[user(loc3)]];
};

vertex StageOut stage_vs(
	StageIn in [[stage_in]],
	constant Q4MDraw &draw [[buffer(2)]],
	constant Q4MStage &stage [[buffer(4)]])
{
	StageOut out;
	float4 clipPos = draw.mvp * float4(in.position, 1.0f);
	out.position = clipPos;
	out.normal = in.normal;
	out.toEye = stage.texgenOrigin.xyz - in.position;

	if (fc_texgen == Q4M_TEXGEN_SCREEN) {
		float3 stq = float3(clipPos.x, clipPos.y, clipPos.w);
		if (stage.stageParams.z > 0.5f) {
			float4 projCoord = float4(stq.xy, 0.0f, stq.z);
			stq.xy = float2(dot(projCoord, stage.texMatrixS), dot(projCoord, stage.texMatrixT));
		}
		out.texCoord = float4(stq.xy, 0.0f, stq.z);
	} else if (fc_texgen == Q4M_TEXGEN_SKYBOX
			|| fc_texgen == Q4M_TEXGEN_WOBBLESKY
			|| fc_texgen == Q4M_TEXGEN_DIFFUSE_CUBE) {
		out.texCoord = float4(in.normal, 1.0f);
	} else {
		float2 st = in.st;
		if (stage.stageParams.z > 0.5f) {
			float4 stv = float4(in.st, 0.0f, 1.0f);
			st = float2(dot(stv, stage.texMatrixS), dot(stv, stage.texMatrixT));
		}
		out.texCoord = float4(st, 0.0f, 1.0f);
	}

	if (fc_texgen == Q4M_TEXGEN_REFLECT_CUBE) {
		out.color = (fc_vertexColor == Q4M_VC_NONE) ? stage.stageColor : in.color;
	} else if (fc_texgen == Q4M_TEXGEN_SKYBOX || fc_texgen == Q4M_TEXGEN_WOBBLESKY) {
		out.color = stage.stageColor;
	} else {
		float4 vc = q4m_apply_vertex_color(in.color, fc_vertexColor);
		out.color = vc * stage.stageColor;
	}
	return out;
}

fragment float4 stage_fs(
	StageOut in [[stage_in]],
	constant Q4MStage &stage [[buffer(4)]],
	texture2d<float> tex0 [[texture(0)]],
	sampler smp0 [[sampler(0)]],
	texturecube<float> cube0 [[texture(1)]],
	sampler cubeSmp0 [[sampler(1)]])
{
	float4 texel;
	if (fc_cube) {
		float3 dir;
		if (fc_texgen == Q4M_TEXGEN_REFLECT_CUBE) {
			float3 n = q4m_safe_normalize(in.normal);
			float3 e = q4m_safe_normalize(in.toEye);
			dir = 2.0f * dot(e, n) * n - e;
		} else {
			dir = in.texCoord.xyz;
		}
		texel = cube0.sample(cubeSmp0, dir);
	} else {
		float2 uv = (fc_texgen == Q4M_TEXGEN_SCREEN)
			? (in.texCoord.xy / in.texCoord.w)
			: in.texCoord.xy;
		texel = tex0.sample(smp0, uv);
	}

	float4 color = texel * in.color;
	if (fc_alphaTest != Q4M_AT_OFF) {
		if (q4m_alpha_test_fails(color.a, stage.stageParams.x, fc_alphaTest)) {
			discard_fragment();
		}
	}
	return color;
}
