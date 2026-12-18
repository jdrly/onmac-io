/*
 * world.metal - Brush model / world geometry MSL shaders (mirrors ezQuake draw_world.{vertex,fragment}.glsl).
 * License: GPL-2.0-or-later
 */

#include "q1_common.h"

Q1M_FC_DECL(bool, detail_textures, Q1M_FC_DETAIL_TEXTURES);
Q1M_FC_DECL(bool, caustic_textures, Q1M_FC_CAUSTIC_TEXTURES);
Q1M_FC_DECL(bool, luma_textures, Q1M_FC_LUMA_TEXTURES);
Q1M_FC_DECL(bool, luma_fb, Q1M_FC_LUMA_FB);
Q1M_FC_DECL(int, drawflat_mode, Q1M_FC_DRAWFLAT_MODE);
Q1M_FC_DECL(bool, alphatest, Q1M_FC_ALPHATEST);
Q1M_FC_DECL(int, sky_mode, Q1M_FC_SKY_MODE);
Q1M_FC_DECL(int, fog_mode, Q1M_FC_FOG_MODE);
Q1M_FC_DECL(bool, flatfloors, Q1M_FC_FLATFLOORS);
Q1M_FC_DECL(bool, flatwalls, Q1M_FC_FLATWALLS);
Q1M_FC_DECL(bool, textureless, Q1M_FC_TEXTURELESS);
Q1M_FC_DECL(bool, world_geometry, Q1M_FC_WORLD_GEOMETRY);

struct WorldVertIn {
	float3 position      [[attribute(0)]];
	float3 tex           [[attribute(1)]];
	float3 lightmapCoord [[attribute(2)]];
	float2 detailCoord   [[attribute(3)]];
	float3 flatColor     [[attribute(4)]];
	int    surfaceNumber [[attribute(5)]];
	int    vboFlags      [[attribute(6)]];
};

struct WorldVaryings {
	float4 position         [[position]];
	float3 texCoordLightmap [[user(loc0), centroid_perspective]];
	float3 textureCoord     [[user(loc1)]];
	float3 textureLessCoord [[user(loc2)]];
	float3 lumaCoord        [[user(loc3)]];
	float2 detailCoord      [[user(loc4)]];
	float3 flatColor        [[user(loc5)]];
	int    flags            [[user(loc6), flat]];
	float3 direction        [[user(loc7)]];
	float3 normal           [[user(loc8)]];
	float4 unclipped        [[user(loc9)]];
	float  mix_floor        [[user(loc10)]];
	float  mix_wall         [[user(loc11)]];
	float  alpha            [[user(loc12)]];
	int    samplerNumber    [[user(loc13), flat]];
};

struct WorldGeomOut {
	float4 frag_colour    [[color(0)]];
	float4 normal_texture [[color(1)]];
};

static inline float4 q1m_apply_color_tinting(
	float4 frag_colour,
	constant Q1M_FrameConstants &fc,
	float mix_floor,
	float mix_wall,
	int drawflatMode,
	bool flatFloors,
	bool flatWalls)
{
	if (drawflatMode == Q1M_DRAWFLAT_TINTED) {
		if (flatFloors && flatWalls) {
			float3 inter = mix(frag_colour.rgb, frag_colour.rgb * fc.r_floorcolor.rgb, mix_floor);
			frag_colour = float4(mix(inter, inter * fc.r_wallcolor.rgb, mix_wall), frag_colour.a);
		} else if (flatWalls) {
			frag_colour = float4(mix(frag_colour.rgb, frag_colour.rgb * fc.r_wallcolor.rgb, mix_wall), frag_colour.a);
		} else if (flatFloors) {
			frag_colour = float4(mix(frag_colour.rgb, frag_colour.rgb * fc.r_floorcolor.rgb, mix_floor), frag_colour.a);
		}
	} else if (drawflatMode == Q1M_DRAWFLAT_BRIGHT) {
		float brightness = sqrt(
			frag_colour.r * frag_colour.r * 0.241f +
			frag_colour.g * frag_colour.g * 0.691f +
			frag_colour.b * frag_colour.b * 0.068f
		);
		if (flatWalls) {
			frag_colour = float4(mix(frag_colour.rgb, fc.r_wallcolor.rgb * brightness, mix_wall), frag_colour.a);
		}
		if (flatFloors) {
			frag_colour = float4(mix(frag_colour.rgb, fc.r_floorcolor.rgb * brightness, mix_floor), frag_colour.a);
		}
	}
	return frag_colour;
}

vertex WorldVaryings world_vs(
	WorldVertIn in                                     [[stage_in]],
	uint instance_id                                   [[instance_id]],
	constant Q1M_FrameConstants &fc                    [[buffer(Q1M_BUF_FRAME_CONSTANTS)]],
	device const Q1M_WorldDrawInfo *drawInfo           [[buffer(Q1M_BUF_WORLD_DRAW_INFO)]],
	device const Q1M_SamplerMapping *samplerMapping    [[buffer(Q1M_BUF_SAMPLER_MAP)]],
	device const Q1M_ModelSurface *surfaces            [[buffer(Q1M_BUF_SURFACES)]])
{
	const bool useDetail = Q1M_FC_VAL(detail_textures, false);
	const bool useLuma = Q1M_FC_VAL(luma_textures, false);
	const bool useLumaFb = Q1M_FC_VAL(luma_fb, false);
	const bool useAlphaTest = Q1M_FC_VAL(alphatest, false);
	const int skyMode = Q1M_FC_VAL(sky_mode, Q1M_SKY_NONE);
	const bool useTextureless = Q1M_FC_VAL(textureless, false);
	const bool useGeometry = Q1M_FC_VAL(world_geometry, false);

	WorldVaryings out;
	int materialNumber = int(in.tex.z);
	Q1M_WorldDrawInfo info = drawInfo[instance_id];
	Q1M_SamplerMapping mapping = { 0, 0.0f, 0, 0 };
	if (info.sampler >= 0) {
		int mapIdx = info.samplerBase + materialNumber;
		if (mapIdx >= 0) {
			mapping = samplerMapping[mapIdx];
		}
	}

	float materialArrayIndex = mapping.layer;
	int flags = in.vboFlags | info.drawFlags | mapping.flags;
	float4 mvPos = info.mvMatrix * float4(in.position, 1.0f);

	out.position = fc.projectionMatrix * mvPos;
	out.alpha = info.alpha;
	out.samplerNumber = max(info.sampler, 0);
	out.flatColor = in.flatColor;
	out.flags = flags;

	if (useGeometry) {
		out.normal = surfaces[in.surfaceNumber].normal.xyz;
		out.unclipped = mvPos;
	} else {
		out.normal = float3(0.0f);
		out.unclipped = float4(0.0f);
	}

	if (in.lightmapCoord.z < 0.0f) {
		out.textureCoord = float3(in.tex.xy, materialArrayIndex);
		out.textureLessCoord = out.textureCoord;
		out.texCoordLightmap = float3(0.0f);
		float3 dir = in.position - float3(fc.cameraPosition);
		if (skyMode >= Q1M_SKY_BOX) {
			dir = float3(-dir.y, dir.z, dir.x);
		}
		out.direction = dir;
		out.detailCoord = float2(0.0f);
		out.lumaCoord = out.textureCoord;
		out.mix_floor = 0.0f;
		out.mix_wall = 0.0f;
	} else {
		float worldFactor = (flags & Q1M_EZQ_SURFACE_WORLD) != 0 ? 1.0f : 0.0f;
		if (useTextureless && !useAlphaTest) {
			out.textureCoord = float3(mix(in.tex.xy, float2(0.0f), worldFactor), materialArrayIndex);
			out.textureLessCoord = out.textureCoord;
		} else if (useTextureless) {
			out.textureLessCoord = float3(mix(in.tex.xy, float2(0.0f), worldFactor), materialArrayIndex);
			out.textureCoord = float3(in.tex.xy, materialArrayIndex);
		} else {
			out.textureCoord = float3(in.tex.xy, materialArrayIndex);
			out.textureLessCoord = out.textureCoord;
		}

		if (useLuma || useLumaFb) {
			bool hasLumaOrFb = (flags & (Q1M_EZQ_SURFACE_HAS_LUMA | Q1M_EZQ_SURFACE_HAS_FB)) != 0;
			out.lumaCoord = hasLumaOrFb
				? float3(out.textureCoord.xy, out.textureCoord.z + 1.0f)
				: out.textureCoord;
		} else {
			out.lumaCoord = out.textureCoord;
		}

		out.texCoordLightmap = in.lightmapCoord;
		out.detailCoord = useDetail ? in.detailCoord : float2(0.0f);
		out.direction = float3(0.0f);

		float floorBit = (flags & Q1M_EZQ_SURFACE_IS_FLOOR) != 0 ? 1.0f : 0.0f;
		out.mix_floor = worldFactor * floorBit;
		out.mix_wall = worldFactor * (1.0f - out.mix_floor);
	}

	return out;
}

static inline float4 world_fs_core(
	WorldVaryings in,
	constant Q1M_FrameConstants &fc,
	constant Q1M_WorldDrawUniforms &u,
	texture2d_array<float> lightmapTex,
	texture2d_array<half> matTex,
	texture2d<float> detailTex,
	texture2d<float> causticsTex,
	texturecube<float> skyTex,
	texture2d<float> skyDomeTex,
	texture2d<float> skyDomeCloudTex,
	sampler materialSamp,
	sampler linearClampSamp,
	sampler detailSamp)
{
	const bool useDetail = Q1M_FC_VAL(detail_textures, false);
	const bool useCaustics = Q1M_FC_VAL(caustic_textures, false);
	const bool useLuma = Q1M_FC_VAL(luma_textures, false);
	const bool useLumaFb = Q1M_FC_VAL(luma_fb, false);
	const int drawflatMode = Q1M_FC_VAL(drawflat_mode, Q1M_DRAWFLAT_NONE);
	const bool useAlphaTest = Q1M_FC_VAL(alphatest, false);
	const int skyMode = Q1M_FC_VAL(sky_mode, Q1M_SKY_NONE);
	const int fogMode = Q1M_FC_VAL(fog_mode, Q1M_FOG_NONE);
	const bool flatFloors = Q1M_FC_VAL(flatfloors, false);
	const bool flatWalls = Q1M_FC_VAL(flatwalls, false);
	const bool useTextureless = Q1M_FC_VAL(textureless, false);

	if (u.draw_outlines == 1) {
		return float4(0.5f, 0.5f, 0.5f, 1.0f);
	}

	float4 detail = useDetail ? detailTex.sample(detailSamp, in.detailCoord) : float4(0.5f);
	float4 caustic = float4(0.5f);
	if (useCaustics) {
		float2 causticUV = float2(
			(in.textureCoord.x + sin(0.465f * (fc.time + in.textureCoord.y))) * -0.1234375f,
			(in.textureCoord.y + sin(0.465f * (fc.time + in.textureCoord.x))) * -0.1234375f
		);
		caustic = causticsTex.sample(detailSamp, causticUV);
	}

	float4 lumaColor = float4(0.0f);
	if (useLuma || useLumaFb) {
		lumaColor = float4(matTex.sample(materialSamp, in.lumaCoord.xy, q1m_array_layer(in.lumaCoord.z, matTex.get_array_size())));
	}

	int turbType = in.flags & Q1M_EZQ_SURFACE_TYPE;
	float isTurb = (turbType != 0) ? 1.0f : 0.0f;
	float3 tex = in.textureCoord;
	tex.x = mix(in.textureCoord.x, in.textureCoord.x + sin((in.textureCoord.y + fc.time) * 1.5f) * 0.125f, isTurb);
	tex.y = mix(in.textureCoord.y, in.textureCoord.y + sin((in.textureCoord.x + fc.time) * 1.5f) * 0.125f, isTurb);

	float4 lmColor = lightmapTex.sample(linearClampSamp, in.texCoordLightmap.xy, q1m_array_layer(in.texCoordLightmap.z, lightmapTex.get_array_size()));
	float4 texColor = float4(matTex.sample(materialSamp, tex.xy, q1m_array_layer(tex.z, matTex.get_array_size())));

	if (useAlphaTest) {
		if (useTextureless) {
			float4 tl = float4(matTex.sample(materialSamp, in.textureLessCoord.xy, q1m_array_layer(in.textureLessCoord.z, matTex.get_array_size())));
			texColor = float4(tl.rgb, texColor.a);
		}
		if ((in.flags & Q1M_EZQ_SURFACE_ALPHATEST) == Q1M_EZQ_SURFACE_ALPHATEST && texColor.a < 0.5f) {
			discard_fragment();
		}
	}

	if (useAlphaTest || fogMode != Q1M_FOG_NONE) {
		texColor = float4(texColor.rgb, 1.0f);
	}

	float fogZ = in.position.z / in.position.w;
	float4 frag_colour;

	if (turbType != 0) {
		if (turbType != Q1M_TEXTURE_TURB_SKY && fc.r_fastturb != 0) {
			if (turbType == Q1M_TEXTURE_TURB_WATER) {
				frag_colour = fc.r_watercolor;
			} else if (turbType == Q1M_TEXTURE_TURB_SLIME) {
				frag_colour = fc.r_slimecolor;
			} else if (turbType == Q1M_TEXTURE_TURB_LAVA) {
				frag_colour = fc.r_lavacolor;
			} else if (turbType == Q1M_TEXTURE_TURB_TELE) {
				frag_colour = fc.r_telecolor;
			} else {
				frag_colour = float4(in.flatColor, 1.0f);
			}
			if (fogMode != Q1M_FOG_NONE) {
				frag_colour = q1m_apply_fog(frag_colour, fogZ, fc, fogMode);
			}
			if (useAlphaTest) {
				frag_colour *= in.alpha;
			}
		} else if (turbType == Q1M_TEXTURE_TURB_SKY) {
			if (skyMode == Q1M_SKY_BOX || skyMode == Q1M_SKY_BOX_WIND) {
				frag_colour = skyTex.sample(linearClampSamp, in.direction);
				if (skyMode == Q1M_SKY_BOX_WIND) {
					float t1 = fc.skyWind.w;
					float t2 = fract(t1) - 0.5f;
					float blend = abs(t1 * 2.0f);
					float3 dir = normalize(in.direction);
					float4 layer1 = skyTex.sample(linearClampSamp, dir + t1 * fc.skyWind.xyz);
					float4 layer2 = skyTex.sample(linearClampSamp, dir + t2 * fc.skyWind.xyz);
					layer1.a *= (1.0f - blend);
					layer2.a *= blend;
					layer1.rgb *= layer1.a;
					layer2.rgb *= layer2.a;
					float4 combined = layer1 + layer2;
					frag_colour = float4(frag_colour.rgb * (1.0f - combined.a) + combined.rgb, 1.0f);
				}
			} else if (skyMode == Q1M_SKY_DOME) {
				constexpr float kLen = 3.09375f;
				float3 dir = normalize(float3(in.direction.x, in.direction.y, 3.0f * in.direction.z));
				float4 skyColor = skyDomeTex.sample(detailSamp, float2(fc.skySpeedscale + dir.x * kLen, fc.skySpeedscale + dir.y * kLen));
				float4 cloudColor = skyDomeCloudTex.sample(detailSamp, float2(fc.skySpeedscale2 + dir.x * kLen, fc.skySpeedscale2 + dir.y * kLen));
				frag_colour = mix(skyColor, cloudColor, cloudColor.a);
			} else {
				frag_colour = fc.r_skycolor;
			}
			if (fogMode != Q1M_FOG_NONE) {
				frag_colour = float4(mix(frag_colour.rgb, float3(fc.fogColor), fc.skyFogMix), frag_colour.a);
			}
		} else {
			frag_colour = texColor;
			if ((in.flags & Q1M_EZQ_SURFACE_LIT_TURB) != 0) {
				frag_colour = float4(lmColor.rgb, 1.0f) * frag_colour;
			}
			if (fogMode != Q1M_FOG_NONE) {
				frag_colour = q1m_apply_fog(frag_colour, fogZ, fc, fogMode);
			}
			if (useAlphaTest) {
				frag_colour *= in.alpha;
			}
		}
	} else if (u.lightmap_only != 0) {
		frag_colour = float4(lmColor.rgb, 1.0f);
		if (fogMode != Q1M_FOG_NONE) {
			frag_colour = q1m_apply_fog(frag_colour, fogZ, fc, fogMode);
		}
		if (useAlphaTest) {
			frag_colour *= in.alpha;
		}
	} else {
		if (drawflatMode == Q1M_DRAWFLAT_NORMAL) {
			if (flatFloors && flatWalls) {
				texColor = float4(mix(mix(texColor.rgb, fc.r_floorcolor.rgb, in.mix_floor), fc.r_wallcolor.rgb, in.mix_wall), texColor.a);
				if (useLuma) {
					lumaColor = float4(0.0f);
				}
			} else if (flatFloors) {
				texColor = float4(mix(texColor.rgb, fc.r_floorcolor.rgb, in.mix_floor), texColor.a);
				if (useLuma) {
					lumaColor = mix(lumaColor, float4(0.0f), in.mix_floor);
				}
			} else if (flatWalls) {
				texColor = float4(mix(texColor.rgb, fc.r_wallcolor.rgb, in.mix_wall), texColor.a);
				if (useLuma) {
					lumaColor = mix(lumaColor, float4(0.0f), in.mix_wall);
				}
			}
		}

		float hasLumaBit = (in.flags & Q1M_EZQ_SURFACE_HAS_LUMA) != 0 ? 1.0f : 0.0f;
		float hasFbBit = (in.flags & Q1M_EZQ_SURFACE_HAS_FB) != 0 ? 1.0f : 0.0f;

		if (useLuma && !useLumaFb) {
			texColor = float4(mix(texColor.rgb, texColor.rgb + lumaColor.rgb, hasLumaBit), texColor.a);
		}
		texColor = q1m_apply_color_tinting(texColor, fc, in.mix_floor, in.mix_wall, drawflatMode, flatFloors, flatWalls);
		frag_colour = float4(lmColor.rgb, 1.0f) * texColor;

		if (useLuma && useLumaFb) {
			lumaColor = q1m_apply_color_tinting(lumaColor, fc, in.mix_floor, in.mix_wall, drawflatMode, flatFloors, flatWalls);
			frag_colour = float4(mix(frag_colour.rgb, frag_colour.rgb + lumaColor.rgb, hasLumaBit), frag_colour.a);
			frag_colour = float4(mix(frag_colour.rgb, lumaColor.rgb, hasFbBit * lumaColor.a), frag_colour.a);
		} else if (!useLuma && useLumaFb) {
			lumaColor = q1m_apply_color_tinting(lumaColor, fc, in.mix_floor, in.mix_wall, drawflatMode, flatFloors, flatWalls);
			frag_colour = float4(mix(frag_colour.rgb, lumaColor.rgb, hasFbBit * lumaColor.a), frag_colour.a);
		}

		if (useCaustics) {
			float underwater = (in.flags & Q1M_EZQ_SURFACE_UNDERWATER) != 0 ? 1.0f : 0.0f;
			frag_colour = float4(mix(frag_colour.rgb, caustic.rgb * frag_colour.rgb * 2.0f, underwater), frag_colour.a);
		}

		if (useDetail) {
			float isWorld = (in.flags & Q1M_EZQ_SURFACE_WORLD) != 0 ? 1.0f : 0.0f;
			frag_colour = float4(mix(frag_colour.rgb, detail.rgb * frag_colour.rgb * 2.0f, isWorld), frag_colour.a);
		}

		if (fogMode != Q1M_FOG_NONE) {
			frag_colour = q1m_apply_fog(frag_colour, fogZ, fc, fogMode);
		}

		if (useAlphaTest) {
			frag_colour *= in.alpha;
		}
	}

	return frag_colour;
}

fragment float4 world_fs(
	WorldVaryings in                                                    [[stage_in]],
	constant Q1M_FrameConstants &fc                                     [[buffer(Q1M_BUF_FRAME_CONSTANTS)]],
	constant Q1M_WorldDrawUniforms &u                                   [[buffer(Q1M_BUF_PUSH_CONSTANTS)]],
	texture2d_array<float> lightmapTex                                  [[texture(Q1M_TEX_LIGHTMAPS)]],
	array<texture2d_array<half>, Q1M_MAX_MATERIAL_SAMPLERS> materialTex [[texture(Q1M_TEX_MATERIAL_BASE)]],
	texture2d<float> detailTex                                          [[texture(Q1M_TEX_DETAIL)]],
	texture2d<float> causticsTex                                        [[texture(Q1M_TEX_CAUSTICS)]],
	texturecube<float> skyTex                                           [[texture(Q1M_TEX_SKYBOX)]],
	texture2d<float> skyDomeTex                                         [[texture(Q1M_TEX_SKYDOME_BG)]],
	texture2d<float> skyDomeCloudTex                                    [[texture(Q1M_TEX_SKYDOME_CLOUDS)]],
	sampler materialSamp                                                [[sampler(Q1M_SAMP_DEFAULT)]],
	sampler linearClampSamp                                             [[sampler(Q1M_SAMP_LINEAR_CLAMP)]],
	sampler detailSamp                                                  [[sampler(Q1M_SAMP_DETAIL)]])
{
	uint matIdx = min(uint(max(in.samplerNumber, 0)), uint(Q1M_MAX_MATERIAL_SAMPLERS - 1));
	return world_fs_core(
		in, fc, u, lightmapTex, materialTex[matIdx], detailTex, causticsTex,
		skyTex, skyDomeTex, skyDomeCloudTex, materialSamp, linearClampSamp, detailSamp
	);
}

fragment WorldGeomOut world_geom_fs(
	WorldVaryings in                                                    [[stage_in]],
	constant Q1M_FrameConstants &fc                                     [[buffer(Q1M_BUF_FRAME_CONSTANTS)]],
	constant Q1M_WorldDrawUniforms &u                                   [[buffer(Q1M_BUF_PUSH_CONSTANTS)]],
	texture2d_array<float> lightmapTex                                  [[texture(Q1M_TEX_LIGHTMAPS)]],
	array<texture2d_array<half>, Q1M_MAX_MATERIAL_SAMPLERS> materialTex [[texture(Q1M_TEX_MATERIAL_BASE)]],
	texture2d<float> detailTex                                          [[texture(Q1M_TEX_DETAIL)]],
	texture2d<float> causticsTex                                        [[texture(Q1M_TEX_CAUSTICS)]],
	texturecube<float> skyTex                                           [[texture(Q1M_TEX_SKYBOX)]],
	texture2d<float> skyDomeTex                                         [[texture(Q1M_TEX_SKYDOME_BG)]],
	texture2d<float> skyDomeCloudTex                                    [[texture(Q1M_TEX_SKYDOME_CLOUDS)]],
	sampler materialSamp                                                [[sampler(Q1M_SAMP_DEFAULT)]],
	sampler linearClampSamp                                             [[sampler(Q1M_SAMP_LINEAR_CLAMP)]],
	sampler detailSamp                                                  [[sampler(Q1M_SAMP_DETAIL)]])
{
	WorldGeomOut out;
	int surface = in.flags & Q1M_EZQ_SURFACE_TYPE;
	float depth = (surface != 0) ? -float(surface) : abs(in.unclipped.z / fc.r_zFar);
	uint matIdx = min(uint(max(in.samplerNumber, 0)), uint(Q1M_MAX_MATERIAL_SAMPLERS - 1));
	out.normal_texture = float4(in.normal, depth);
	out.frag_colour = world_fs_core(
		in, fc, u, lightmapTex, materialTex[matIdx], detailTex, causticsTex,
		skyTex, skyDomeTex, skyDomeCloudTex, materialSamp, linearClampSamp, detailSamp
	);
	return out;
}
