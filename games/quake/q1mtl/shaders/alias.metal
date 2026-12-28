/*
 * alias.metal - MDL/MD3 alias model MSL shaders (mirrors ezQuake draw_aliasmodel.{vertex,fragment}.glsl).
 * License: GPL-2.0-or-later
 */

#include "q1_common.h"

Q1M_FC_DECL(bool, caustic_textures, Q1M_FC_CAUSTIC_TEXTURES);
Q1M_FC_DECL(int, fog_mode, Q1M_FC_FOG_MODE);
Q1M_FC_DECL(bool, reversed_depth, Q1M_FC_REVERSED_DEPTH);
Q1M_FC_DECL(int, alias_mode, Q1M_FC_ALIAS_MODE);
Q1M_FC_DECL(bool, alias_flatshading, Q1M_FC_ALIAS_FLATSHADING);
Q1M_FC_DECL(bool, alias_muzzlehack, Q1M_FC_ALIAS_MUZZLEHACK);

struct AliasVertIn {
	float3 position  [[attribute(0)]];
	float2 tex       [[attribute(1)]];
	float3 normal    [[attribute(2)]];
	float3 direction [[attribute(3)]];
	uint   flags     [[attribute(4)]];
};

struct AliasVaryings {
	float4 position        [[position]];
	float2 texCoord        [[user(loc0)]];
	float2 altTexCoord     [[user(loc1)]];
	float4 baseColor       [[user(loc2)]];
	float4 baseColorFlat   [[user(loc3), flat]];
	int    flags           [[user(loc4), flat]];
	int    textureEnabled  [[user(loc5), flat]];
	int    materialSampler [[user(loc6), flat]];
	float  minLumaMix      [[user(loc7), flat]];
	float4 plrtopcolor     [[user(loc8), flat]];
	float4 plrbotcolor     [[user(loc9), flat]];
};

static inline bool q1m_texture_coord_is_on_legs(float2 uv)
{
	if (uv.y >= 0.42f && uv.y <= 1.0f) {
		return (uv.x >= 0.19f && uv.x <= 0.4f) || (uv.x >= 0.69f && uv.x <= 0.9f);
	}
	return false;
}

vertex AliasVaryings alias_vs(
	AliasVertIn in                          [[stage_in]],
	uint instance_id                        [[instance_id]],
	constant Q1M_FrameConstants &fc         [[buffer(Q1M_BUF_FRAME_CONSTANTS)]],
	device const Q1M_AliasModel *models     [[buffer(Q1M_BUF_ALIAS_MODELS)]],
	constant Q1M_AliasUniforms &u           [[buffer(Q1M_BUF_PUSH_CONSTANTS)]])
{
	const int mode = Q1M_FC_VAL(alias_mode, Q1M_ALIAS_MODE_NORMAL);
	const bool muzzleHack = Q1M_FC_VAL(alias_muzzlehack, false);
	const bool revDepth = Q1M_FC_VAL(reversed_depth, false);

	Q1M_AliasModel model = models[instance_id];
	float lerpFrac = model.lerpFraction;
	if (muzzleHack) {
		float noLerp = float(in.flags & uint(Q1M_AM_VERTEX_NOLERP));
		lerpFrac = sign(lerpFrac) * max(lerpFrac, noLerp);
	}

	float3 position = in.position + in.direction * lerpFrac;

	AliasVaryings out;
	out.flags = model.flags;
	out.minLumaMix = model.minLumaMix;
	out.plrtopcolor = model.topcolor;
	out.plrbotcolor = model.bottomcolor;
	out.materialSampler = model.materialTextureMapping;
	out.textureEnabled = 0;
	out.baseColor = model.color;
	out.altTexCoord = in.tex;

	if (mode == Q1M_ALIAS_MODE_NORMAL) {
		out.position = fc.projectionMatrix * model.modelView * float4(position, 1.0f);
		out.texCoord = in.tex;
		out.altTexCoord = in.tex;
		out.textureEnabled = model.flags & Q1M_AMF_TEXTURE_MATERIAL;

		if (model.shadelight < 1000.0f) {
			float3 angleVector = normalize(float3(cos(-model.yaw_angle_rad), sin(-model.yaw_angle_rad), 1.0f));
			float l = floor((dot(in.normal, angleVector) + 1.0f) * 127.0f) / 127.0f;
			l = min((l * model.shadelight + model.ambientlight) / 256.0f, 1.0f);
			out.baseColor = float4(model.color.rgb * l, model.color.a);
		} else {
			out.baseColor = model.color;
		}
	} else if (mode == Q1M_ALIAS_MODE_OUTLINES || mode == Q1M_ALIAS_MODE_OUTLINES_SPEC) {
		out.position = fc.projectionMatrix * model.modelView * float4(position + in.normal * u.outline_scale, 1.0f);
		out.texCoord = in.tex;
	} else {
		out.position = fc.projectionMatrix * model.modelView * float4(position + in.normal * 0.5f, 1.0f);
		out.texCoord = float2(in.tex.x * 2.0f + cos(fc.time * 1.5f), in.tex.y * 2.0f + sin(fc.time * 1.1f));
		out.altTexCoord = float2(in.tex.x * 2.0f + cos(fc.time * -0.5f), in.tex.y * 2.0f + sin(fc.time * -0.5f));
		out.textureEnabled = 1;
		out.materialSampler = 0;
	}

	out.baseColorFlat = out.baseColor;

	if ((model.flags & Q1M_AMF_WEAPONMODEL) != 0) {
		if (revDepth) {
			out.position.z = out.position.z * 0.3f + out.position.w * 0.7f;
		} else {
			out.position.z *= 0.3f;
		}
	}

	return out;
}

fragment float4 alias_fs(
	AliasVaryings in                                              [[stage_in]],
	constant Q1M_FrameConstants &fc                               [[buffer(Q1M_BUF_FRAME_CONSTANTS)]],
	constant Q1M_AliasUniforms &u                                 [[buffer(Q1M_BUF_PUSH_CONSTANTS)]],
	array<texture2d<half>, Q1M_MAX_MATERIAL_SAMPLERS> samplers    [[texture(Q1M_TEX_MATERIAL_BASE)]],
	texture2d<float> causticsTex                                  [[texture(Q1M_TEX_CAUSTICS)]],
	sampler materialSamp                                          [[sampler(Q1M_SAMP_DEFAULT)]],
	sampler detailSamp                                            [[sampler(Q1M_SAMP_DETAIL)]])
{
	const int mode = Q1M_FC_VAL(alias_mode, Q1M_ALIAS_MODE_NORMAL);
	const bool useCaustics = Q1M_FC_VAL(caustic_textures, false);
	const int fogMode = Q1M_FC_VAL(fog_mode, Q1M_FOG_NONE);
	const bool flatShading = Q1M_FC_VAL(alias_flatshading, false);

	float4 baseColor = flatShading ? in.baseColorFlat : in.baseColor;
	float fogZ = in.position.z / in.position.w;
	float4 frag_colour;

	if (mode == Q1M_ALIAS_MODE_OUTLINES || mode == Q1M_ALIAS_MODE_OUTLINES_SPEC) {
		if ((in.flags & Q1M_AMF_PLAYERMODEL) != 0) {
			if (u.outline_use_player_color != 0) {
				if ((in.flags & Q1M_AMF_VWEPMODEL) != 0) {
					frag_colour = float4(in.plrtopcolor.rgb, 1.0f);
				} else if (q1m_texture_coord_is_on_legs(in.texCoord)) {
					frag_colour = float4(in.plrbotcolor.rgb, 1.0f);
				} else {
					frag_colour = float4(in.plrtopcolor.rgb, 1.0f);
				}
			} else if ((in.flags & Q1M_AMF_TEAMMATE) != 0) {
				frag_colour = float4(float3(u.outline_color_team), 1.0f);
			} else {
				frag_colour = float4(float3(u.outline_color_enemy), 1.0f);
			}
		} else {
			frag_colour = float4(float3(u.outline_color), 1.0f);
		}
		if (fogMode != Q1M_FOG_NONE) {
			frag_colour = q1m_apply_fog(frag_colour, fogZ, fc, fogMode);
		}
		return frag_colour;
	}

	uint matIdx = min(uint(max(in.materialSampler, 0)), uint(Q1M_MAX_MATERIAL_SAMPLERS - 1));
	float4 tex = float4(samplers[matIdx].sample(materialSamp, in.texCoord));
	float4 altTex = float4(samplers[matIdx].sample(materialSamp, in.altTexCoord));

	float4 caustic = float4(0.5f);
	if (useCaustics) {
		float2 causticUV = float2(
			(in.texCoord.x + sin(0.465f * (fc.time + in.texCoord.y))) * 3.0f * -0.1234375f,
			(in.texCoord.y + sin(0.465f * (fc.time + in.texCoord.x))) * 3.0f * -0.1234375f
		);
		caustic = causticsTex.sample(detailSamp, causticUV);
	}

	if (mode == Q1M_ALIAS_MODE_SHELLS) {
		float4 color1 = float4(
			fc.shell_base_level1 + ((in.flags & Q1M_AMF_SHELLMODEL_RED) != 0 ? fc.shell_effect_level1 : 0.0f),
			fc.shell_base_level1 + ((in.flags & Q1M_AMF_SHELLMODEL_GREEN) != 0 ? fc.shell_effect_level1 : 0.0f),
			fc.shell_base_level1 + ((in.flags & Q1M_AMF_SHELLMODEL_BLUE) != 0 ? fc.shell_effect_level1 : 0.0f),
			0.0f
		);
		float4 color2 = float4(
			fc.shell_base_level2 + ((in.flags & Q1M_AMF_SHELLMODEL_RED) != 0 ? fc.shell_effect_level2 : 0.0f),
			fc.shell_base_level2 + ((in.flags & Q1M_AMF_SHELLMODEL_GREEN) != 0 ? fc.shell_effect_level2 : 0.0f),
			fc.shell_base_level2 + ((in.flags & Q1M_AMF_SHELLMODEL_BLUE) != 0 ? fc.shell_effect_level2 : 0.0f),
			0.0f
		);
		frag_colour = color1 * tex + color2 * altTex;
		if (fogMode != Q1M_FOG_NONE) {
			frag_colour = q1m_apply_fog_blend(frag_colour, fogZ, fc, fogMode);
		}
		frag_colour *= fc.shell_alpha;
		return frag_colour;
	}

	frag_colour = float4(baseColor.rgb, 1.0f);
	if (in.textureEnabled != 0) {
		frag_colour = float4(mix(tex.rgb, tex.rgb * baseColor.rgb, max(in.minLumaMix, tex.a)), 1.0f);
	}
	if (useCaustics && (in.flags & Q1M_AMF_CAUSTICS) == Q1M_AMF_CAUSTICS) {
		frag_colour = float4(caustic.rgb * frag_colour.rgb * 1.8f, 1.0f);
	}
	if (fogMode != Q1M_FOG_NONE) {
		frag_colour = q1m_apply_fog(frag_colour, fogZ, fc, fogMode);
	}
	frag_colour *= baseColor.a;
	return frag_colour;
}
