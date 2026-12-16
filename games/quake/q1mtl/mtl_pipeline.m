/*
 * mtl_pipeline.m - Process-wide PSO, DepthStencilState, and Sampler caches backed by prebuilt q1mtl.metallib.
 * License: GPL-2.0-or-later
 */

#include "mtl_local.h"
#include <CoreFoundation/CoreFoundation.h>

typedef struct {
	uint64_t      hash;
	q1m_pso_key_t key;
	CFTypeRef     val;
	uint8_t       used;
} q1m_pso_slot_t;

typedef struct {
	uint64_t      hash;
	q1m_dss_key_t key;
	CFTypeRef     val;
	uint8_t       used;
} q1m_dss_slot_t;

typedef struct {
	uint64_t          hash;
	q1m_sampler_key_t key;
	CFTypeRef         val;
	uint8_t           used;
} q1m_sampler_slot_t;

static os_unfair_lock               s_cacheLock = OS_UNFAIR_LOCK_INIT;
static id<MTLDevice>                s_cacheDevice = nil;
static id<MTLLibrary>               s_cacheLibrary = nil;
static q1m_pso_slot_t              *s_psoSlots = NULL;
static uint32_t                     s_psoCap = 0;
static uint32_t                     s_psoCount = 0;
static q1m_dss_slot_t              *s_dssSlots = NULL;
static uint32_t                     s_dssCap = 0;
static uint32_t                     s_dssCount = 0;
static q1m_sampler_slot_t          *s_samplerSlots = NULL;
static uint32_t                     s_samplerCap = 0;
static uint32_t                     s_samplerCount = 0;
static id<MTLComputePipelineState>  s_lightingCPS = nil;

static uint64_t q1m_hash_bytes(const void *data, size_t len)
{
	const uint8_t *p = (const uint8_t *)data;
	uint64_t h = 14695981039346656037ULL;
	size_t i;

	for (i = 0; i < len; ++i) {
		h ^= (uint64_t)p[i];
		h *= 1099511628211ULL;
	}
	return h;
}

static void q1m_clear_caches_locked(void)
{
	uint32_t i;

	if (s_psoSlots) {
		for (i = 0; i < s_psoCap; ++i) {
			if (s_psoSlots[i].used && s_psoSlots[i].val) {
				CFRelease(s_psoSlots[i].val);
			}
		}
		free(s_psoSlots);
		s_psoSlots = NULL;
	}
	s_psoCap = 0;
	s_psoCount = 0;

	if (s_dssSlots) {
		for (i = 0; i < s_dssCap; ++i) {
			if (s_dssSlots[i].used && s_dssSlots[i].val) {
				CFRelease(s_dssSlots[i].val);
			}
		}
		free(s_dssSlots);
		s_dssSlots = NULL;
	}
	s_dssCap = 0;
	s_dssCount = 0;

	if (s_samplerSlots) {
		for (i = 0; i < s_samplerCap; ++i) {
			if (s_samplerSlots[i].used && s_samplerSlots[i].val) {
				CFRelease(s_samplerSlots[i].val);
			}
		}
		free(s_samplerSlots);
		s_samplerSlots = NULL;
	}
	s_samplerCap = 0;
	s_samplerCount = 0;

	s_lightingCPS = nil;
}

static void q1m_ensure_caches_locked(id<MTLDevice> dev, id<MTLLibrary> lib)
{
	if (s_cacheDevice != dev || s_cacheLibrary != lib) {
		q1m_clear_caches_locked();
		s_cacheDevice = dev;
		s_cacheLibrary = lib;
	}
}

static CFTypeRef q1m_pso_lookup_locked(const q1m_pso_key_t *key, uint64_t h)
{
	uint32_t mask, idx;

	if (!s_psoSlots || s_psoCap == 0) {
		return NULL;
	}
	mask = s_psoCap - 1u;
	idx = (uint32_t)h & mask;
	while (s_psoSlots[idx].used) {
		if (s_psoSlots[idx].hash == h && memcmp(&s_psoSlots[idx].key, key, sizeof(*key)) == 0) {
			return s_psoSlots[idx].val;
		}
		idx = (idx + 1u) & mask;
	}
	return NULL;
}

static void q1m_pso_insert_locked(const q1m_pso_key_t *key, uint64_t h, id<MTLRenderPipelineState> obj)
{
	uint32_t mask, idx;

	if (!s_psoSlots || (s_psoCount + 1u) * 10u > s_psoCap * 6u) {
		uint32_t newCap = s_psoCap ? (s_psoCap * 2u) : 2048u;
		q1m_pso_slot_t *newSlots = (q1m_pso_slot_t *)calloc(newCap, sizeof(*newSlots));
		uint32_t i;

		if (!newSlots) {
			if (!s_psoSlots || s_psoCount + 1u >= s_psoCap) {
				return;
			}
		}
		else {
			mask = newCap - 1u;
			for (i = 0; i < s_psoCap; ++i) {
				if (!s_psoSlots[i].used) {
					continue;
				}
				idx = (uint32_t)s_psoSlots[i].hash & mask;
				while (newSlots[idx].used) {
					idx = (idx + 1u) & mask;
				}
				newSlots[idx] = s_psoSlots[i];
			}
			free(s_psoSlots);
			s_psoSlots = newSlots;
			s_psoCap = newCap;
		}
	}

	mask = s_psoCap - 1u;
	idx = (uint32_t)h & mask;
	while (s_psoSlots[idx].used) {
		if (s_psoSlots[idx].hash == h && memcmp(&s_psoSlots[idx].key, key, sizeof(*key)) == 0) {
			if (s_psoSlots[idx].val) {
				CFRelease(s_psoSlots[idx].val);
			}
			s_psoSlots[idx].val = (__bridge_retained CFTypeRef)obj;
			return;
		}
		idx = (idx + 1u) & mask;
	}
	s_psoSlots[idx].hash = h;
	s_psoSlots[idx].key = *key;
	s_psoSlots[idx].val = (__bridge_retained CFTypeRef)obj;
	s_psoSlots[idx].used = 1u;
	s_psoCount++;
}

static CFTypeRef q1m_dss_lookup_locked(const q1m_dss_key_t *key, uint64_t h)
{
	uint32_t mask, idx;

	if (!s_dssSlots || s_dssCap == 0) {
		return NULL;
	}
	mask = s_dssCap - 1u;
	idx = (uint32_t)h & mask;
	while (s_dssSlots[idx].used) {
		if (s_dssSlots[idx].hash == h && memcmp(&s_dssSlots[idx].key, key, sizeof(*key)) == 0) {
			return s_dssSlots[idx].val;
		}
		idx = (idx + 1u) & mask;
	}
	return NULL;
}

static void q1m_dss_insert_locked(const q1m_dss_key_t *key, uint64_t h, id<MTLDepthStencilState> obj)
{
	uint32_t mask, idx;

	if (!s_dssSlots || (s_dssCount + 1u) * 10u > s_dssCap * 6u) {
		uint32_t newCap = s_dssCap ? (s_dssCap * 2u) : 64u;
		q1m_dss_slot_t *newSlots = (q1m_dss_slot_t *)calloc(newCap, sizeof(*newSlots));
		uint32_t i;

		if (!newSlots) {
			if (!s_dssSlots || s_dssCount + 1u >= s_dssCap) {
				return;
			}
		}
		else {
			mask = newCap - 1u;
			for (i = 0; i < s_dssCap; ++i) {
				if (!s_dssSlots[i].used) {
					continue;
				}
				idx = (uint32_t)s_dssSlots[i].hash & mask;
				while (newSlots[idx].used) {
					idx = (idx + 1u) & mask;
				}
				newSlots[idx] = s_dssSlots[i];
			}
			free(s_dssSlots);
			s_dssSlots = newSlots;
			s_dssCap = newCap;
		}
	}

	mask = s_dssCap - 1u;
	idx = (uint32_t)h & mask;
	while (s_dssSlots[idx].used) {
		if (s_dssSlots[idx].hash == h && memcmp(&s_dssSlots[idx].key, key, sizeof(*key)) == 0) {
			if (s_dssSlots[idx].val) {
				CFRelease(s_dssSlots[idx].val);
			}
			s_dssSlots[idx].val = (__bridge_retained CFTypeRef)obj;
			return;
		}
		idx = (idx + 1u) & mask;
	}
	s_dssSlots[idx].hash = h;
	s_dssSlots[idx].key = *key;
	s_dssSlots[idx].val = (__bridge_retained CFTypeRef)obj;
	s_dssSlots[idx].used = 1u;
	s_dssCount++;
}

static CFTypeRef q1m_sampler_lookup_locked(const q1m_sampler_key_t *key, uint64_t h)
{
	uint32_t mask, idx;

	if (!s_samplerSlots || s_samplerCap == 0) {
		return NULL;
	}
	mask = s_samplerCap - 1u;
	idx = (uint32_t)h & mask;
	while (s_samplerSlots[idx].used) {
		if (s_samplerSlots[idx].hash == h && memcmp(&s_samplerSlots[idx].key, key, sizeof(*key)) == 0) {
			return s_samplerSlots[idx].val;
		}
		idx = (idx + 1u) & mask;
	}
	return NULL;
}

static void q1m_sampler_insert_locked(const q1m_sampler_key_t *key, uint64_t h, id<MTLSamplerState> obj)
{
	uint32_t mask, idx;

	if (!s_samplerSlots || (s_samplerCount + 1u) * 10u > s_samplerCap * 6u) {
		uint32_t newCap = s_samplerCap ? (s_samplerCap * 2u) : 256u;
		q1m_sampler_slot_t *newSlots = (q1m_sampler_slot_t *)calloc(newCap, sizeof(*newSlots));
		uint32_t i;

		if (!newSlots) {
			if (!s_samplerSlots || s_samplerCount + 1u >= s_samplerCap) {
				return;
			}
		}
		else {
			mask = newCap - 1u;
			for (i = 0; i < s_samplerCap; ++i) {
				if (!s_samplerSlots[i].used) {
					continue;
				}
				idx = (uint32_t)s_samplerSlots[i].hash & mask;
				while (newSlots[idx].used) {
					idx = (idx + 1u) & mask;
				}
				newSlots[idx] = s_samplerSlots[i];
			}
			free(s_samplerSlots);
			s_samplerSlots = newSlots;
			s_samplerCap = newCap;
		}
	}

	mask = s_samplerCap - 1u;
	idx = (uint32_t)h & mask;
	while (s_samplerSlots[idx].used) {
		if (s_samplerSlots[idx].hash == h && memcmp(&s_samplerSlots[idx].key, key, sizeof(*key)) == 0) {
			if (s_samplerSlots[idx].val) {
				CFRelease(s_samplerSlots[idx].val);
			}
			s_samplerSlots[idx].val = (__bridge_retained CFTypeRef)obj;
			return;
		}
		idx = (idx + 1u) & mask;
	}
	s_samplerSlots[idx].hash = h;
	s_samplerSlots[idx].key = *key;
	s_samplerSlots[idx].val = (__bridge_retained CFTypeRef)obj;
	s_samplerSlots[idx].used = 1u;
	s_samplerCount++;
}

static void q1m_map_blend_func(r_blendfunc_t bf, MTLBlendFactor *outSrc, MTLBlendFactor *outDst)
{
	MTLBlendFactor src = MTLBlendFactorOne;
	MTLBlendFactor dst = MTLBlendFactorZero;

	switch (bf) {
		case r_blendfunc_overwrite:
		case r_blendfunc_src_one_dest_zero:
			src = MTLBlendFactorOne;
			dst = MTLBlendFactorZero;
			break;
		case r_blendfunc_additive_blending:
			src = MTLBlendFactorOne;
			dst = MTLBlendFactorOne;
			break;
		case r_blendfunc_premultiplied_alpha:
			src = MTLBlendFactorOne;
			dst = MTLBlendFactorOneMinusSourceAlpha;
			break;
		case r_blendfunc_src_dst_color_dest_zero:
			src = MTLBlendFactorDestinationColor;
			dst = MTLBlendFactorZero;
			break;
		case r_blendfunc_src_dst_color_dest_one:
			src = MTLBlendFactorDestinationColor;
			dst = MTLBlendFactorOne;
			break;
		case r_blendfunc_src_dst_color_dest_src_color:
			src = MTLBlendFactorDestinationColor;
			dst = MTLBlendFactorSourceColor;
			break;
		case r_blendfunc_src_zero_dest_one_minus_src_color:
			src = MTLBlendFactorZero;
			dst = MTLBlendFactorOneMinusSourceColor;
			break;
		case r_blendfunc_src_zero_dest_src_color:
			src = MTLBlendFactorZero;
			dst = MTLBlendFactorSourceColor;
			break;
		case r_blendfunc_src_zero_dest_one:
			src = MTLBlendFactorZero;
			dst = MTLBlendFactorOne;
			break;
		case r_blendfunc_src_one_dest_one_minus_src_color:
			src = MTLBlendFactorOne;
			dst = MTLBlendFactorOneMinusSourceColor;
			break;
		default:
			break;
	}
	*outSrc = src;
	*outDst = dst;
}

static MTLVertexDescriptor *q1m_vertex_descriptor_for_program(q1m_pso_program_t prog)
{
	MTLVertexDescriptor *vd = [MTLVertexDescriptor vertexDescriptor];

	switch (prog) {
		case Q1M_PROG_HUD_IMAGE:
			vd.attributes[0].format = MTLVertexFormatFloat2;
			vd.attributes[0].offset = offsetof(Q1M_HudImageVert, pos);
			vd.attributes[0].bufferIndex = Q1M_BUF_VERTEX;

			vd.attributes[1].format = MTLVertexFormatFloat2;
			vd.attributes[1].offset = offsetof(Q1M_HudImageVert, tex);
			vd.attributes[1].bufferIndex = Q1M_BUF_VERTEX;

			vd.attributes[2].format = MTLVertexFormatUChar4Normalized;
			vd.attributes[2].offset = offsetof(Q1M_HudImageVert, colour);
			vd.attributes[2].bufferIndex = Q1M_BUF_VERTEX;

			vd.attributes[3].format = MTLVertexFormatInt;
			vd.attributes[3].offset = offsetof(Q1M_HudImageVert, flags);
			vd.attributes[3].bufferIndex = Q1M_BUF_VERTEX;

			vd.layouts[Q1M_BUF_VERTEX].stride = sizeof(Q1M_HudImageVert);
			vd.layouts[Q1M_BUF_VERTEX].stepFunction = MTLVertexStepFunctionPerVertex;
			vd.layouts[Q1M_BUF_VERTEX].stepRate = 1;
			return vd;

		case Q1M_PROG_HUD_CIRCLE:
		case Q1M_PROG_SIMPLE:
			vd.attributes[0].format = MTLVertexFormatFloat2;
			vd.attributes[0].offset = 0;
			vd.attributes[0].bufferIndex = Q1M_BUF_VERTEX;
			vd.layouts[Q1M_BUF_VERTEX].stride = sizeof(Q1M_HudCircleVert);
			vd.layouts[Q1M_BUF_VERTEX].stepFunction = MTLVertexStepFunctionPerVertex;
			vd.layouts[Q1M_BUF_VERTEX].stepRate = 1;
			return vd;

		case Q1M_PROG_SIMPLE3D:
			vd.attributes[0].format = MTLVertexFormatFloat3;
			vd.attributes[0].offset = offsetof(Q1M_WorldVert, position);
			vd.attributes[0].bufferIndex = Q1M_BUF_VERTEX;
			vd.layouts[Q1M_BUF_VERTEX].stride = sizeof(Q1M_WorldVert);
			vd.layouts[Q1M_BUF_VERTEX].stepFunction = MTLVertexStepFunctionPerVertex;
			vd.layouts[Q1M_BUF_VERTEX].stepRate = 1;
			return vd;

		case Q1M_PROG_SPRITE:
			vd.attributes[0].format = MTLVertexFormatFloat3;
			vd.attributes[0].offset = offsetof(Q1M_SpriteVert, position);
			vd.attributes[0].bufferIndex = Q1M_BUF_VERTEX;

			vd.attributes[1].format = MTLVertexFormatFloat3;
			vd.attributes[1].offset = offsetof(Q1M_SpriteVert, tex);
			vd.attributes[1].bufferIndex = Q1M_BUF_VERTEX;

			vd.attributes[2].format = MTLVertexFormatUChar4Normalized;
			vd.attributes[2].offset = offsetof(Q1M_SpriteVert, color);
			vd.attributes[2].bufferIndex = Q1M_BUF_VERTEX;

			vd.layouts[Q1M_BUF_VERTEX].stride = sizeof(Q1M_SpriteVert);
			vd.layouts[Q1M_BUF_VERTEX].stepFunction = MTLVertexStepFunctionPerVertex;
			vd.layouts[Q1M_BUF_VERTEX].stepRate = 1;
			return vd;

		case Q1M_PROG_WORLD:
			vd.attributes[0].format = MTLVertexFormatFloat3;
			vd.attributes[0].offset = offsetof(Q1M_WorldVert, position);
			vd.attributes[0].bufferIndex = Q1M_BUF_VERTEX;

			vd.attributes[1].format = MTLVertexFormatFloat3;
			vd.attributes[1].offset = offsetof(Q1M_WorldVert, material_coords);
			vd.attributes[1].bufferIndex = Q1M_BUF_VERTEX;

			vd.attributes[2].format = MTLVertexFormatFloat3;
			vd.attributes[2].offset = offsetof(Q1M_WorldVert, lightmap_coords);
			vd.attributes[2].bufferIndex = Q1M_BUF_VERTEX;

			vd.attributes[3].format = MTLVertexFormatFloat2;
			vd.attributes[3].offset = offsetof(Q1M_WorldVert, detail_coords);
			vd.attributes[3].bufferIndex = Q1M_BUF_VERTEX;

			vd.attributes[4].format = MTLVertexFormatFloat3;
			vd.attributes[4].offset = offsetof(Q1M_WorldVert, flatcolor);
			vd.attributes[4].bufferIndex = Q1M_BUF_VERTEX;

			vd.attributes[5].format = MTLVertexFormatInt;
			vd.attributes[5].offset = offsetof(Q1M_WorldVert, surface_num);
			vd.attributes[5].bufferIndex = Q1M_BUF_VERTEX;

			vd.attributes[6].format = MTLVertexFormatInt;
			vd.attributes[6].offset = offsetof(Q1M_WorldVert, flags);
			vd.attributes[6].bufferIndex = Q1M_BUF_VERTEX;

			vd.layouts[Q1M_BUF_VERTEX].stride = sizeof(Q1M_WorldVert);
			vd.layouts[Q1M_BUF_VERTEX].stepFunction = MTLVertexStepFunctionPerVertex;
			vd.layouts[Q1M_BUF_VERTEX].stepRate = 1;
			return vd;

		case Q1M_PROG_ALIAS:
			vd.attributes[0].format = MTLVertexFormatFloat3;
			vd.attributes[0].offset = offsetof(Q1M_AliasModelVert, position);
			vd.attributes[0].bufferIndex = Q1M_BUF_VERTEX;

			vd.attributes[1].format = MTLVertexFormatFloat2;
			vd.attributes[1].offset = offsetof(Q1M_AliasModelVert, texture_coords);
			vd.attributes[1].bufferIndex = Q1M_BUF_VERTEX;

			vd.attributes[2].format = MTLVertexFormatFloat3;
			vd.attributes[2].offset = offsetof(Q1M_AliasModelVert, normal);
			vd.attributes[2].bufferIndex = Q1M_BUF_VERTEX;

			vd.attributes[3].format = MTLVertexFormatFloat3;
			vd.attributes[3].offset = offsetof(Q1M_AliasModelVert, direction);
			vd.attributes[3].bufferIndex = Q1M_BUF_VERTEX;

			vd.attributes[4].format = MTLVertexFormatUInt;
			vd.attributes[4].offset = offsetof(Q1M_AliasModelVert, flags);
			vd.attributes[4].bufferIndex = Q1M_BUF_VERTEX;

			vd.layouts[Q1M_BUF_VERTEX].stride = sizeof(Q1M_AliasModelVert);
			vd.layouts[Q1M_BUF_VERTEX].stepFunction = MTLVertexStepFunctionPerVertex;
			vd.layouts[Q1M_BUF_VERTEX].stepRate = 1;
			return vd;

		case Q1M_PROG_OUTLINE:
		case Q1M_PROG_POST:
			vd.attributes[0].format = MTLVertexFormatFloat2;
			vd.attributes[0].offset = offsetof(Q1M_PostVert, pos);
			vd.attributes[0].bufferIndex = Q1M_BUF_VERTEX;

			vd.attributes[1].format = MTLVertexFormatFloat2;
			vd.attributes[1].offset = offsetof(Q1M_PostVert, tex);
			vd.attributes[1].bufferIndex = Q1M_BUF_VERTEX;

			vd.layouts[Q1M_BUF_VERTEX].stride = sizeof(Q1M_PostVert);
			vd.layouts[Q1M_BUF_VERTEX].stepFunction = MTLVertexStepFunctionPerVertex;
			vd.layouts[Q1M_BUF_VERTEX].stepRate = 1;
			return vd;

		case Q1M_PROG_GAMMA_INPLACE:
		case Q1M_PROG_FXAA:
		default:
			return nil;
	}
}

static void q1m_program_entry_names(const q1m_pso_key_t *key, NSString **outVS, NSString **outFS)
{
	switch ((q1m_pso_program_t)key->program) {
		case Q1M_PROG_HUD_IMAGE:
			*outVS = @"hud_image_vs";
			*outFS = @"hud_image_fs";
			break;
		case Q1M_PROG_HUD_CIRCLE:
			*outVS = @"hud_circle_vs";
			*outFS = @"hud_circle_fs";
			break;
		case Q1M_PROG_SIMPLE:
			*outVS = @"simple_vs";
			*outFS = @"simple_fs";
			break;
		case Q1M_PROG_SIMPLE3D:
			*outVS = @"simple3d_vs";
			*outFS = @"simple3d_fs";
			break;
		case Q1M_PROG_SPRITE:
			*outVS = @"sprite_vs";
			*outFS = @"sprite_fs";
			break;
		case Q1M_PROG_WORLD:
			*outVS = @"world_vs";
			*outFS = key->fcWorldGeometry ? @"world_geom_fs" : @"world_fs";
			break;
		case Q1M_PROG_ALIAS:
			*outVS = @"alias_vs";
			*outFS = @"alias_fs";
			break;
		case Q1M_PROG_OUTLINE:
			*outVS = @"outline_vs";
			*outFS = @"outline_fs";
			break;
		case Q1M_PROG_POST:
			*outVS = @"post_vs";
			*outFS = @"post_fs";
			break;
		case Q1M_PROG_GAMMA_INPLACE:
			*outVS = @"fullscreen_vs";
			*outFS = @"gamma_inplace_fs";
			break;
		case Q1M_PROG_FXAA:
			*outVS = @"fullscreen_vs";
			*outFS = @"fxaa_fs";
			break;
		default:
			*outVS = nil;
			*outFS = nil;
			break;
	}
}

static MTLFunctionConstantValues *q1m_function_constants_for_key(const q1m_pso_key_t *key)
{
	MTLFunctionConstantValues *fcv = [MTLFunctionConstantValues new];
	bool b;
	int v;

	switch ((q1m_pso_program_t)key->program) {
		case Q1M_PROG_HUD_IMAGE:
			b = key->fcMixedSampling != 0;
			[fcv setConstantValue:&b type:MTLDataTypeBool atIndex:Q1M_FC_HUD_MIXED_SAMPLING];
			b = key->fcPremultHack != 0;
			[fcv setConstantValue:&b type:MTLDataTypeBool atIndex:Q1M_FC_HUD_PREMULT_ALPHA_HACK];
			break;

		case Q1M_PROG_SIMPLE3D:
			v = (int)key->fcFogMode;
			[fcv setConstantValue:&v type:MTLDataTypeInt atIndex:Q1M_FC_FOG_MODE];
			break;

		case Q1M_PROG_SPRITE:
			b = key->fcAlphaTest != 0;
			[fcv setConstantValue:&b type:MTLDataTypeBool atIndex:Q1M_FC_ALPHATEST];
			v = (int)key->fcFogMode;
			[fcv setConstantValue:&v type:MTLDataTypeInt atIndex:Q1M_FC_FOG_MODE];
			break;

		case Q1M_PROG_WORLD:
			b = key->fcDetail != 0;
			[fcv setConstantValue:&b type:MTLDataTypeBool atIndex:Q1M_FC_DETAIL_TEXTURES];
			b = key->fcCaustics != 0;
			[fcv setConstantValue:&b type:MTLDataTypeBool atIndex:Q1M_FC_CAUSTIC_TEXTURES];
			b = key->fcLuma != 0;
			[fcv setConstantValue:&b type:MTLDataTypeBool atIndex:Q1M_FC_LUMA_TEXTURES];
			b = key->fcLumaFb != 0;
			[fcv setConstantValue:&b type:MTLDataTypeBool atIndex:Q1M_FC_LUMA_FB];
			v = (int)key->fcDrawflatMode;
			[fcv setConstantValue:&v type:MTLDataTypeInt atIndex:Q1M_FC_DRAWFLAT_MODE];
			b = key->fcAlphaTest != 0;
			[fcv setConstantValue:&b type:MTLDataTypeBool atIndex:Q1M_FC_ALPHATEST];
			v = (int)key->fcSkyMode;
			[fcv setConstantValue:&v type:MTLDataTypeInt atIndex:Q1M_FC_SKY_MODE];
			v = (int)key->fcFogMode;
			[fcv setConstantValue:&v type:MTLDataTypeInt atIndex:Q1M_FC_FOG_MODE];
			b = key->fcReversedDepth != 0;
			[fcv setConstantValue:&b type:MTLDataTypeBool atIndex:Q1M_FC_REVERSED_DEPTH];
			b = key->fcFlatFloors != 0;
			[fcv setConstantValue:&b type:MTLDataTypeBool atIndex:Q1M_FC_FLATFLOORS];
			b = key->fcFlatWalls != 0;
			[fcv setConstantValue:&b type:MTLDataTypeBool atIndex:Q1M_FC_FLATWALLS];
			b = key->fcTextureless != 0;
			[fcv setConstantValue:&b type:MTLDataTypeBool atIndex:Q1M_FC_TEXTURELESS];
			b = key->fcWorldGeometry != 0;
			[fcv setConstantValue:&b type:MTLDataTypeBool atIndex:Q1M_FC_WORLD_GEOMETRY];
			break;

		case Q1M_PROG_ALIAS:
			b = key->fcCaustics != 0;
			[fcv setConstantValue:&b type:MTLDataTypeBool atIndex:Q1M_FC_CAUSTIC_TEXTURES];
			v = (int)key->fcFogMode;
			[fcv setConstantValue:&v type:MTLDataTypeInt atIndex:Q1M_FC_FOG_MODE];
			b = key->fcReversedDepth != 0;
			[fcv setConstantValue:&b type:MTLDataTypeBool atIndex:Q1M_FC_REVERSED_DEPTH];
			v = (int)key->fcAliasMode;
			[fcv setConstantValue:&v type:MTLDataTypeInt atIndex:Q1M_FC_ALIAS_MODE];
			b = key->fcAliasFlat != 0;
			[fcv setConstantValue:&b type:MTLDataTypeBool atIndex:Q1M_FC_ALIAS_FLATSHADING];
			b = key->fcAliasMuzzle != 0;
			[fcv setConstantValue:&b type:MTLDataTypeBool atIndex:Q1M_FC_ALIAS_MUZZLEHACK];
			break;

		case Q1M_PROG_POST:
		case Q1M_PROG_GAMMA_INPLACE:
		case Q1M_PROG_FXAA:
			b = key->fcPostPalette != 0;
			[fcv setConstantValue:&b type:MTLDataTypeBool atIndex:Q1M_FC_POST_PALETTE];
			b = key->fcPostOverlay != 0;
			[fcv setConstantValue:&b type:MTLDataTypeBool atIndex:Q1M_FC_POST_OVERLAY];
			b = key->fcPostTonemap != 0;
			[fcv setConstantValue:&b type:MTLDataTypeBool atIndex:Q1M_FC_POST_TONEMAP];
			v = (int)key->fcPostFxaa;
			[fcv setConstantValue:&v type:MTLDataTypeInt atIndex:Q1M_FC_POST_FXAA];
			break;

		default:
			break;
	}
	return fcv;
}

id<MTLRenderPipelineState> q1m_pipeline_get_pso(Q1MRuntime *m, const q1m_pso_key_t *key)
{
	uint64_t h;
	id<MTLRenderPipelineState> cached = nil;

	if (!m || !m->device || !m->library || !key) {
		return nil;
	}

	h = q1m_hash_bytes(key, sizeof(*key));

	os_unfair_lock_lock(&s_cacheLock);
	q1m_ensure_caches_locked(m->device, m->library);
	{
		CFTypeRef ref = q1m_pso_lookup_locked(key, h);
		if (ref) {
			cached = (__bridge id<MTLRenderPipelineState>)ref;
		}
	}
	os_unfair_lock_unlock(&s_cacheLock);

	if (cached) {
		return cached;
	}

	@autoreleasepool {
		NSString *vsName = nil;
		NSString *fsName = nil;
		q1m_program_entry_names(key, &vsName, &fsName);
		if (!vsName || !fsName) {
			return nil;
		}

		MTLFunctionConstantValues *fcv = q1m_function_constants_for_key(key);
		NSError *err = nil;
		id<MTLFunction> vs = [m->library newFunctionWithName:vsName constantValues:fcv error:&err];
		if (!vs) {
			fprintf(stderr, "q1mtl: failed to specialize VS %s: %s\n",
				vsName.UTF8String, err ? err.localizedDescription.UTF8String : "unknown");
			return nil;
		}
		err = nil;
		id<MTLFunction> fs = [m->library newFunctionWithName:fsName constantValues:fcv error:&err];
		if (!fs) {
			fprintf(stderr, "q1mtl: failed to specialize FS %s: %s\n",
				fsName.UTF8String, err ? err.localizedDescription.UTF8String : "unknown");
			return nil;
		}

		MTLRenderPipelineDescriptor *desc = [MTLRenderPipelineDescriptor new];
		desc.label = [NSString stringWithFormat:@"q1m.%@.%@", vsName, fsName];
		desc.vertexFunction = vs;
		desc.fragmentFunction = fs;
		desc.vertexDescriptor = q1m_vertex_descriptor_for_program((q1m_pso_program_t)key->program);
		desc.rasterSampleCount = (key->sampleCount > 0) ? (NSUInteger)key->sampleCount : 1u;

		MTLRenderPipelineColorAttachmentDescriptor *ca0 = desc.colorAttachments[0];
		ca0.pixelFormat = (MTLPixelFormat)key->colorFormat;
		ca0.writeMask = MTLColorWriteMaskNone;
		if (key->colorMask & 1u) {
			ca0.writeMask |= MTLColorWriteMaskRed;
		}
		if (key->colorMask & 2u) {
			ca0.writeMask |= MTLColorWriteMaskGreen;
		}
		if (key->colorMask & 4u) {
			ca0.writeMask |= MTLColorWriteMaskBlue;
		}
		if (key->colorMask & 8u) {
			ca0.writeMask |= MTLColorWriteMaskAlpha;
		}
		if (key->blendEnabled) {
			MTLBlendFactor srcF, dstF;
			q1m_map_blend_func((r_blendfunc_t)key->blendFunc, &srcF, &dstF);
			ca0.blendingEnabled = YES;
			ca0.rgbBlendOperation = MTLBlendOperationAdd;
			ca0.alphaBlendOperation = MTLBlendOperationAdd;
			ca0.sourceRGBBlendFactor = srcF;
			ca0.destinationRGBBlendFactor = dstF;
			ca0.sourceAlphaBlendFactor = srcF;
			ca0.destinationAlphaBlendFactor = dstF;
		}

		if (key->color1Format != (uint32_t)MTLPixelFormatInvalid) {
			desc.colorAttachments[1].pixelFormat = (MTLPixelFormat)key->color1Format;
		}

		if (key->depthFormat != (uint32_t)MTLPixelFormatInvalid) {
			desc.depthAttachmentPixelFormat = (MTLPixelFormat)key->depthFormat;
			if (key->depthFormat == (uint32_t)MTLPixelFormatDepth32Float_Stencil8) {
				desc.stencilAttachmentPixelFormat = (MTLPixelFormat)key->depthFormat;
			}
		}

		err = nil;
		id<MTLRenderPipelineState> pso = [m->device newRenderPipelineStateWithDescriptor:desc error:&err];
		if (!pso) {
			fprintf(stderr, "q1mtl: failed creating PSO %s: %s\n",
				desc.label.UTF8String, err ? err.localizedDescription.UTF8String : "unknown");
			return nil;
		}

		if (m->framesRendered >= 1 && !m->inAllowedPsoPhase) {
			m->psoAfterFrame1++;
			fprintf(stderr, "q1mtl: mid-frame PSO creation (%s) pso_after_frame1=%llu\n",
				desc.label.UTF8String, (unsigned long long)m->psoAfterFrame1);
			fflush(stderr);
		}

		os_unfair_lock_lock(&s_cacheLock);
		q1m_ensure_caches_locked(m->device, m->library);
		q1m_pso_insert_locked(key, h, pso);
		os_unfair_lock_unlock(&s_cacheLock);
		return pso;
	}
}

id<MTLComputePipelineState> q1m_pipeline_get_lighting_cps(Q1MRuntime *m)
{
	if (!m || !m->device || !m->library) {
		return nil;
	}

	os_unfair_lock_lock(&s_cacheLock);
	q1m_ensure_caches_locked(m->device, m->library);
	id<MTLComputePipelineState> cached = s_lightingCPS;
	os_unfair_lock_unlock(&s_cacheLock);

	if (cached) {
		return cached;
	}

	@autoreleasepool {
		id<MTLFunction> fn = [m->library newFunctionWithName:@"lighting_cs"];
		if (!fn) {
			fprintf(stderr, "q1mtl: lighting_cs function missing from metallib\n");
			return nil;
		}
		NSError *err = nil;
		id<MTLComputePipelineState> cps = [m->device newComputePipelineStateWithFunction:fn error:&err];
		if (!cps) {
			fprintf(stderr, "q1mtl: failed creating compute PSO lighting_cs: %s\n",
				err ? err.localizedDescription.UTF8String : "unknown");
			return nil;
		}
		if (m->framesRendered >= 1 && !m->inAllowedPsoPhase) {
			m->psoAfterFrame1++;
			fprintf(stderr, "q1mtl: mid-frame compute PSO creation (lighting_cs) pso_after_frame1=%llu\n",
				(unsigned long long)m->psoAfterFrame1);
			fflush(stderr);
		}
		os_unfair_lock_lock(&s_cacheLock);
		q1m_ensure_caches_locked(m->device, m->library);
		s_lightingCPS = cps;
		os_unfair_lock_unlock(&s_cacheLock);
		return cps;
	}
}

id<MTLDepthStencilState> q1m_pipeline_get_dss(Q1MRuntime *m, const q1m_dss_key_t *key)
{
	uint64_t h;
	id<MTLDepthStencilState> cached = nil;

	if (!m || !m->device || !key) {
		return nil;
	}

	h = q1m_hash_bytes(key, sizeof(*key));

	os_unfair_lock_lock(&s_cacheLock);
	q1m_ensure_caches_locked(m->device, m->library);
	{
		CFTypeRef ref = q1m_dss_lookup_locked(key, h);
		if (ref) {
			cached = (__bridge id<MTLDepthStencilState>)ref;
		}
	}
	os_unfair_lock_unlock(&s_cacheLock);

	if (cached) {
		return cached;
	}

	@autoreleasepool {
		MTLDepthStencilDescriptor *desc = [MTLDepthStencilDescriptor new];
		desc.depthWriteEnabled = key->depthWrite ? YES : NO;

		if (!key->depthTest) {
			desc.depthCompareFunction = MTLCompareFunctionAlways;
		}
		else if (key->reversedDepth) {
			switch ((r_depthfunc_t)key->depthFunc) {
				case r_depthfunc_less:
					desc.depthCompareFunction = MTLCompareFunctionGreater;
					break;
				case r_depthfunc_equal:
					desc.depthCompareFunction = MTLCompareFunctionEqual;
					break;
				case r_depthfunc_lessorequal:
				default:
					desc.depthCompareFunction = MTLCompareFunctionGreaterEqual;
					break;
			}
		}
		else {
			switch ((r_depthfunc_t)key->depthFunc) {
				case r_depthfunc_less:
					desc.depthCompareFunction = MTLCompareFunctionLess;
					break;
				case r_depthfunc_equal:
					desc.depthCompareFunction = MTLCompareFunctionEqual;
					break;
				case r_depthfunc_lessorequal:
				default:
					desc.depthCompareFunction = MTLCompareFunctionLessEqual;
					break;
			}
		}

		id<MTLDepthStencilState> dss = [m->device newDepthStencilStateWithDescriptor:desc];
		if (!dss) {
			return nil;
		}

		os_unfair_lock_lock(&s_cacheLock);
		q1m_ensure_caches_locked(m->device, m->library);
		q1m_dss_insert_locked(key, h, dss);
		os_unfair_lock_unlock(&s_cacheLock);
		return dss;
	}
}

id<MTLSamplerState> q1m_pipeline_get_sampler(Q1MRuntime *m, const q1m_sampler_key_t *key)
{
	uint64_t h;
	id<MTLSamplerState> cached = nil;

	if (!m || !m->device || !key) {
		return nil;
	}

	h = q1m_hash_bytes(key, sizeof(*key));

	os_unfair_lock_lock(&s_cacheLock);
	q1m_ensure_caches_locked(m->device, m->library);
	{
		CFTypeRef ref = q1m_sampler_lookup_locked(key, h);
		if (ref) {
			cached = (__bridge id<MTLSamplerState>)ref;
		}
	}
	os_unfair_lock_unlock(&s_cacheLock);

	if (cached) {
		return cached;
	}

	@autoreleasepool {
		MTLSamplerDescriptor *desc = [MTLSamplerDescriptor new];
		desc.minFilter = (MTLSamplerMinMagFilter)key->minFilter;
		desc.magFilter = (MTLSamplerMinMagFilter)key->magFilter;
		desc.mipFilter = (MTLSamplerMipFilter)key->mipFilter;
		desc.maxAnisotropy = (key->maxAnisotropy >= 1u && key->maxAnisotropy <= 16u)
			? (NSUInteger)key->maxAnisotropy
			: 1u;
		MTLSamplerAddressMode addr = key->clamp ? MTLSamplerAddressModeClampToEdge : MTLSamplerAddressModeRepeat;
		desc.sAddressMode = addr;
		desc.tAddressMode = addr;
		desc.rAddressMode = addr;
		desc.normalizedCoordinates = YES;

		id<MTLSamplerState> samp = [m->device newSamplerStateWithDescriptor:desc];
		if (!samp) {
			return nil;
		}

		os_unfair_lock_lock(&s_cacheLock);
		q1m_ensure_caches_locked(m->device, m->library);
		q1m_sampler_insert_locked(key, h, samp);
		os_unfair_lock_unlock(&s_cacheLock);
		return samp;
	}
}

uint32_t q1m_pipeline_cached_pso_count(void)
{
	uint32_t count;

	os_unfair_lock_lock(&s_cacheLock);
	count = s_psoCount + (s_lightingCPS ? 1u : 0u);
	os_unfair_lock_unlock(&s_cacheLock);
	return count;
}

uint64_t q1m_pipeline_pso_after_frame1(Q1MRuntime *m)
{
	return m ? m->psoAfterFrame1 : 0ull;
}

static void q1m_precreate_2d_set_for(Q1MRuntime *m, MTLPixelFormat colorFmt, MTLPixelFormat depthFmt, uint32_t samples)
{
	static const r_state_id kHudStates[] = {
		r_state_hud_images_glm,
		r_state_hud_polygons_glm,
		r_state_line,
		r_state_default_2d,
		r_state_poly_blend
	};
	static const r_state_id kCircleStates[] = {
		r_state_hud_images_glm,
		r_state_default_2d,
		r_state_line
	};
	static const r_state_id kSimpleStates[] = {
		r_state_default_2d,
		r_state_brighten_screen,
		r_state_poly_blend
	};
	size_t i;

	for (i = 0; i < sizeof(kHudStates) / sizeof(kHudStates[0]); i++) {
		const rendering_state_t *st = q1m_state_get(kHudStates[i]);
		for (uint8_t mixed = 0; mixed < 2u; mixed++) {
			for (uint8_t premult = 0; premult < 2u; premult++) {
				q1m_pso_key_t key;
				memset(&key, 0, sizeof(key));
				key.program = (uint8_t)Q1M_PROG_HUD_IMAGE;
				key.colorFormat = (uint32_t)colorFmt;
				key.depthFormat = (uint32_t)depthFmt;
				key.sampleCount = (uint8_t)samples;
				key.fcMixedSampling = mixed;
				key.fcPremultHack = premult;
				q1m_state_fill_pso_key(st, &key);
				(void)q1m_pipeline_get_pso(m, &key);
			}
		}
		q1m_dss_key_t dssKey;
		q1m_state_fill_dss_key(st, &dssKey);
		(void)q1m_pipeline_get_dss(m, &dssKey);
	}

	for (i = 0; i < sizeof(kCircleStates) / sizeof(kCircleStates[0]); i++) {
		const rendering_state_t *st = q1m_state_get(kCircleStates[i]);
		q1m_pso_key_t key;
		memset(&key, 0, sizeof(key));
		key.program = (uint8_t)Q1M_PROG_HUD_CIRCLE;
		key.colorFormat = (uint32_t)colorFmt;
		key.depthFormat = (uint32_t)depthFmt;
		key.sampleCount = (uint8_t)samples;
		q1m_state_fill_pso_key(st, &key);
		(void)q1m_pipeline_get_pso(m, &key);
	}

	for (i = 0; i < sizeof(kSimpleStates) / sizeof(kSimpleStates[0]); i++) {
		const rendering_state_t *st = q1m_state_get(kSimpleStates[i]);
		q1m_pso_key_t key;
		memset(&key, 0, sizeof(key));
		key.program = (uint8_t)Q1M_PROG_SIMPLE;
		key.colorFormat = (uint32_t)colorFmt;
		key.depthFormat = (uint32_t)depthFmt;
		key.sampleCount = (uint8_t)samples;
		q1m_state_fill_pso_key(st, &key);
		(void)q1m_pipeline_get_pso(m, &key);
	}

	for (uint8_t clamp = 0; clamp < 2u; clamp++) {
		for (uint8_t lin = 0; lin < 2u; lin++) {
			q1m_sampler_key_t sk;
			memset(&sk, 0, sizeof(sk));
			sk.minFilter = lin ? (uint8_t)MTLSamplerMinMagFilterLinear : (uint8_t)MTLSamplerMinMagFilterNearest;
			sk.magFilter = lin ? (uint8_t)MTLSamplerMinMagFilterLinear : (uint8_t)MTLSamplerMinMagFilterNearest;
			sk.mipFilter = (uint8_t)MTLSamplerMipFilterNotMipmapped;
			sk.maxAnisotropy = 1u;
			sk.clamp = clamp;
			(void)q1m_pipeline_get_sampler(m, &sk);
		}
	}
}

static void q1m_precreate_world_variant(Q1MRuntime *m, const q1m_pso_key_t *baseKey)
{
	const rendering_state_t *opaqueSt = q1m_state_get(r_state_opaque_surfaces_glm);
	const rendering_state_t *alphaSt = q1m_state_get(r_state_alpha_surfaces_glm);
	q1m_pso_key_t key;

	key = *baseKey;
	key.fcAlphaTest = 0u;
	q1m_state_fill_pso_key(opaqueSt, &key);
	(void)q1m_pipeline_get_pso(m, &key);

	key = *baseKey;
	key.fcAlphaTest = 1u;
	q1m_state_fill_pso_key(opaqueSt, &key);
	(void)q1m_pipeline_get_pso(m, &key);

	key = *baseKey;
	key.fcAlphaTest = 1u;
	q1m_state_fill_pso_key(alphaSt, &key);
	(void)q1m_pipeline_get_pso(m, &key);
}

static void q1m_precreate_3d_set_for(Q1MRuntime *m, MTLPixelFormat colorFmt, MTLPixelFormat depthFmt, uint32_t samples)
{
	static const r_state_id kWorldStates[] = {
		r_state_opaque_surfaces_glm,
		r_state_opaque_surfaces_offset_glm,
		r_state_alpha_surfaces_glm,
		r_state_alpha_surfaces_offset_glm
	};
	q1m_pso_key_t curKey;
	q1m_pso_key_t baseKey;
	size_t i;

	for (i = 0; i < sizeof(kWorldStates) / sizeof(kWorldStates[0]); i++) {
		q1m_dss_key_t dssKey;
		q1m_state_fill_dss_key(q1m_state_get(kWorldStates[i]), &dssKey);
		(void)q1m_pipeline_get_dss(m, &dssKey);
	}

	q1m_world_fill_pso_key(m, false, false, &curKey);
	curKey.colorFormat = (uint32_t)colorFmt;
	curKey.color1Format = (uint32_t)MTLPixelFormatInvalid;
	curKey.depthFormat = (uint32_t)depthFmt;
	curKey.sampleCount = (uint8_t)samples;
	curKey.fcWorldGeometry = 0u;
	q1m_precreate_world_variant(m, &curKey);

	memset(&baseKey, 0, sizeof(baseKey));
	baseKey.program = (uint8_t)Q1M_PROG_WORLD;
	baseKey.colorFormat = (uint32_t)colorFmt;
	baseKey.color1Format = (uint32_t)MTLPixelFormatInvalid;
	baseKey.depthFormat = (uint32_t)depthFmt;
	baseKey.sampleCount = (uint8_t)samples;
	baseKey.fcReversedDepth = glConfig.reversed_depth ? 1u : 0u;
	baseKey.fcLuma = 1u;
	baseKey.fcLumaFb = 1u;

	for (uint8_t sky = 0; sky <= Q1M_SKY_BOX_WIND; sky++) {
		for (uint8_t fog = 0; fog <= Q1M_FOG_LINEAR; fog++) {
			q1m_pso_key_t k = baseKey;
			k.fcSkyMode = sky;
			k.fcFogMode = fog;
			q1m_precreate_world_variant(m, &k);
		}
	}

	if (q1m_fb_world_normals_wanted()) {
		q1m_pso_key_t gk = curKey;
		gk.fcWorldGeometry = 1u;
		gk.color1Format = (uint32_t)MTLPixelFormatRGBA16Float;
		q1m_precreate_world_variant(m, &gk);

		for (uint8_t sky = 0; sky <= Q1M_SKY_BOX_WIND; sky++) {
			for (uint8_t fog = 0; fog <= Q1M_FOG_LINEAR; fog++) {
				q1m_pso_key_t k = baseKey;
				k.fcSkyMode = sky;
				k.fcFogMode = fog;
				k.fcWorldGeometry = 1u;
				k.color1Format = (uint32_t)MTLPixelFormatRGBA16Float;
				q1m_precreate_world_variant(m, &k);
			}
		}
	}

	{
		q1m_pso_key_t ok;
		const rendering_state_t *st = q1m_state_get(r_state_fx_world_geometry);
		q1m_dss_key_t dssKey;

		q1m_state_fill_dss_key(st, &dssKey);
		(void)q1m_pipeline_get_dss(m, &dssKey);

		memset(&ok, 0, sizeof(ok));
		ok.program = (uint8_t)Q1M_PROG_OUTLINE;
		ok.colorFormat = (uint32_t)colorFmt;
		ok.color1Format = (uint32_t)MTLPixelFormatInvalid;
		ok.depthFormat = (uint32_t)depthFmt;
		ok.sampleCount = (uint8_t)samples;
		q1m_state_fill_pso_key(st, &ok);
		(void)q1m_pipeline_get_pso(m, &ok);
	}

	for (uint8_t sky = 0; sky <= Q1M_SKY_BOX; sky++) {
		static const uint8_t kDrawflatModes[] = {
			(uint8_t)Q1M_DRAWFLAT_NORMAL,
			(uint8_t)Q1M_DRAWFLAT_TINTED,
			(uint8_t)Q1M_DRAWFLAT_BRIGHT
		};
		q1m_pso_key_t k;

		k = baseKey;
		k.fcSkyMode = sky;
		k.fcCaustics = 1u;
		q1m_precreate_world_variant(m, &k);

		k = baseKey;
		k.fcSkyMode = sky;
		k.fcDetail = 1u;
		q1m_precreate_world_variant(m, &k);

		k = baseKey;
		k.fcSkyMode = sky;
		k.fcCaustics = 1u;
		k.fcDetail = 1u;
		q1m_precreate_world_variant(m, &k);

		k = baseKey;
		k.fcSkyMode = sky;
		k.fcTextureless = 1u;
		q1m_precreate_world_variant(m, &k);

		k = baseKey;
		k.fcSkyMode = sky;
		k.fcLuma = 0u;
		k.fcLumaFb = 1u;
		q1m_precreate_world_variant(m, &k);

		k = baseKey;
		k.fcSkyMode = sky;
		k.fcLuma = 0u;
		k.fcLumaFb = 0u;
		q1m_precreate_world_variant(m, &k);

		for (size_t dm = 0; dm < sizeof(kDrawflatModes) / sizeof(kDrawflatModes[0]); dm++) {
			uint8_t dfMode = kDrawflatModes[dm];
			uint8_t dfLuma = (dfMode == (uint8_t)Q1M_DRAWFLAT_NORMAL) ? 0u : 1u;

			for (uint8_t fog = 0; fog <= Q1M_FOG_LINEAR; fog++) {
				k = baseKey;
				k.fcSkyMode = sky;
				k.fcFogMode = fog;
				k.fcLuma = dfLuma;
				k.fcLumaFb = dfLuma;
				k.fcDrawflatMode = dfMode;
				k.fcFlatFloors = 1u;
				k.fcFlatWalls = 1u;
				q1m_precreate_world_variant(m, &k);
			}

			k = baseKey;
			k.fcSkyMode = sky;
			k.fcDrawflatMode = dfMode;
			k.fcFlatFloors = 1u;
			k.fcFlatWalls = 0u;
			q1m_precreate_world_variant(m, &k);

			k = baseKey;
			k.fcSkyMode = sky;
			k.fcDrawflatMode = dfMode;
			k.fcFlatFloors = 0u;
			k.fcFlatWalls = 1u;
			q1m_precreate_world_variant(m, &k);
		}
	}

	for (uint8_t fog = 0; fog <= Q1M_FOG_LINEAR; fog++) {
		q1m_pso_key_t k;
		memset(&k, 0, sizeof(k));
		k.program = (uint8_t)Q1M_PROG_SIMPLE3D;
		k.colorFormat = (uint32_t)colorFmt;
		k.depthFormat = (uint32_t)depthFmt;
		k.sampleCount = (uint8_t)samples;
		k.fcFogMode = fog;
		q1m_state_fill_pso_key(q1m_state_get(r_state_opaque_surfaces_glm), &k);
		(void)q1m_pipeline_get_pso(m, &k);
	}

	for (uint8_t mip = 0; mip <= (uint8_t)MTLSamplerMipFilterLinear; mip++) {
		q1m_sampler_key_t sk;
		memset(&sk, 0, sizeof(sk));
		sk.minFilter = (uint8_t)MTLSamplerMinMagFilterLinear;
		sk.magFilter = (uint8_t)MTLSamplerMinMagFilterLinear;
		sk.mipFilter = mip;
		sk.maxAnisotropy = 1u;
		sk.clamp = 0u;
		(void)q1m_pipeline_get_sampler(m, &sk);
	}

	{
		static const r_state_id kAliasNormalStates[] = {
			r_state_aliasmodel_opaque_batch,
			r_state_aliasmodel_translucent_batch,
			r_state_aliasmodel_translucent_batch_zpass,
			r_state_aliasmodel_additive_batch
		};
		static const r_state_id kAliasAllStates[] = {
			r_state_aliasmodel_opaque_batch,
			r_state_aliasmodel_translucent_batch,
			r_state_aliasmodel_translucent_batch_zpass,
			r_state_aliasmodel_additive_batch,
			r_state_aliasmodel_outline,
			r_state_aliasmodel_outline_spec
		};
		static const r_state_id kSpriteStates[] = {
			r_state_sprites_textured,
			r_state_particles_classic,
			r_state_particles_qmb_textured_blood,
			r_state_particles_qmb_textured,
			r_state_particles_qmb_untextured,
			r_state_light_bubble,
			r_state_chaticon,
			r_state_coronas
		};

		for (i = 0; i < sizeof(kAliasAllStates) / sizeof(kAliasAllStates[0]); i++) {
			q1m_dss_key_t dssKey;
			q1m_state_fill_dss_key(q1m_state_get(kAliasAllStates[i]), &dssKey);
			(void)q1m_pipeline_get_dss(m, &dssKey);
		}

		for (i = 0; i < sizeof(kAliasNormalStates) / sizeof(kAliasNormalStates[0]); i++) {
			const rendering_state_t *st = q1m_state_get(kAliasNormalStates[i]);
			for (uint8_t flat = 0; flat < 2u; flat++) {
				for (uint8_t muzzle = 0; muzzle < 2u; muzzle++) {
					for (uint8_t caust = 0; caust < 2u; caust++) {
						for (uint8_t fog = 0; fog <= Q1M_FOG_LINEAR; fog++) {
							q1m_pso_key_t k;
							memset(&k, 0, sizeof(k));
							k.program = (uint8_t)Q1M_PROG_ALIAS;
							k.colorFormat = (uint32_t)colorFmt;
							k.depthFormat = (uint32_t)depthFmt;
							k.sampleCount = (uint8_t)samples;
							k.fcReversedDepth = glConfig.reversed_depth ? 1u : 0u;
							k.fcAliasMode = (uint8_t)Q1M_ALIAS_MODE_NORMAL;
							k.fcAliasFlat = flat;
							k.fcAliasMuzzle = muzzle;
							k.fcCaustics = caust;
							k.fcFogMode = fog;
							q1m_state_fill_pso_key(st, &k);
							(void)q1m_pipeline_get_pso(m, &k);
						}
					}
				}
			}
		}

		for (uint8_t muzzle = 0; muzzle < 2u; muzzle++) {
			for (uint8_t fog = 0; fog <= Q1M_FOG_LINEAR; fog++) {
				q1m_pso_key_t k;
				memset(&k, 0, sizeof(k));
				k.program = (uint8_t)Q1M_PROG_ALIAS;
				k.colorFormat = (uint32_t)colorFmt;
				k.depthFormat = (uint32_t)depthFmt;
				k.sampleCount = (uint8_t)samples;
				k.fcReversedDepth = glConfig.reversed_depth ? 1u : 0u;
				k.fcAliasMuzzle = muzzle;
				k.fcFogMode = fog;

				k.fcAliasMode = (uint8_t)Q1M_ALIAS_MODE_SHELLS;
				q1m_state_fill_pso_key(q1m_state_get(r_state_aliasmodel_translucent_batch), &k);
				(void)q1m_pipeline_get_pso(m, &k);

				k.fcAliasMode = (uint8_t)Q1M_ALIAS_MODE_OUTLINES;
				q1m_state_fill_pso_key(q1m_state_get(r_state_aliasmodel_outline), &k);
				(void)q1m_pipeline_get_pso(m, &k);

				k.fcAliasMode = (uint8_t)Q1M_ALIAS_MODE_OUTLINES_SPEC;
				q1m_state_fill_pso_key(q1m_state_get(r_state_aliasmodel_outline_spec), &k);
				(void)q1m_pipeline_get_pso(m, &k);
			}
		}

		for (i = 0; i < sizeof(kSpriteStates) / sizeof(kSpriteStates[0]); i++) {
			const rendering_state_t *st = q1m_state_get(kSpriteStates[i]);
			q1m_dss_key_t dssKey;
			q1m_state_fill_dss_key(st, &dssKey);
			(void)q1m_pipeline_get_dss(m, &dssKey);

			for (uint8_t at = 0; at < 2u; at++) {
				for (uint8_t fog = 0; fog <= Q1M_FOG_LINEAR; fog++) {
					q1m_pso_key_t k;
					memset(&k, 0, sizeof(k));
					k.program = (uint8_t)Q1M_PROG_SPRITE;
					k.colorFormat = (uint32_t)colorFmt;
					k.depthFormat = (uint32_t)depthFmt;
					k.sampleCount = (uint8_t)samples;
					k.fcAlphaTest = at;
					k.fcFogMode = fog;
					q1m_state_fill_pso_key(st, &k);
					(void)q1m_pipeline_get_pso(m, &k);
				}
			}
		}

		(void)q1m_pipeline_get_lighting_cps(m);
	}
}

static void q1m_precreate_post_set(Q1MRuntime *m)
{
	int fxaaPreset = q1m_fb_fxaa_preset();
	int fxaaList[2];
	int fxaaCount = 1;

	fxaaList[0] = 0;
	if (fxaaPreset > 0) {
		fxaaList[fxaaCount++] = fxaaPreset;
	}

	if (m->inplaceGammaSupported) {
		q1m_pso_key_t k;
		q1m_dss_key_t dssKey;

		memset(&k, 0, sizeof(k));
		k.program = (uint8_t)Q1M_PROG_GAMMA_INPLACE;
		k.colorFormat = (uint32_t)m->colorFormat;
		k.color1Format = (uint32_t)MTLPixelFormatInvalid;
		k.depthFormat = (uint32_t)m->depthFormat;
		k.sampleCount = 1u;
		k.colorMask = 0xFu;
		k.fcPostPalette = 1u;
		k.fcPostTonemap = 0u;
		(void)q1m_pipeline_get_pso(m, &k);

		memset(&dssKey, 0, sizeof(dssKey));
		dssKey.depthTest = 0u;
		dssKey.depthWrite = 0u;
		dssKey.depthFunc = (uint8_t)r_depthfunc_lessorequal;
		dssKey.reversedDepth = glConfig.reversed_depth ? 1u : 0u;
		(void)q1m_pipeline_get_dss(m, &dssKey);
	}

	for (int f = 0; f < fxaaCount; f++) {
		for (uint8_t pal = 0; pal < 2u; pal++) {
			for (uint8_t ovl = 0; ovl < 2u; ovl++) {
				for (uint8_t tone = 0; tone < 2u; tone++) {
					q1m_pso_key_t k;
					memset(&k, 0, sizeof(k));
					k.program = (uint8_t)Q1M_PROG_POST;
					k.colorFormat = (uint32_t)MTLPixelFormatBGRA8Unorm;
					k.color1Format = (uint32_t)MTLPixelFormatInvalid;
					k.depthFormat = (uint32_t)MTLPixelFormatInvalid;
					k.sampleCount = 1u;
					k.colorMask = 0xFu;
					k.fcPostPalette = pal;
					k.fcPostOverlay = ovl;
					k.fcPostTonemap = tone;
					k.fcPostFxaa = (uint8_t)fxaaList[f];
					(void)q1m_pipeline_get_pso(m, &k);
				}
			}
		}
	}
}

static void q1m_precreate_all(Q1MRuntime *m)
{
	MTLPixelFormat c2d, d2d, c3d, d3d;
	uint32_t s2d, s3d;

	q1m_fb_get_2d_target_format(m, &c2d, &d2d, &s2d);
	q1m_fb_get_3d_target_format(m, &c3d, &d3d, &s3d);
	q1m_precreate_2d_set_for(m, c2d, d2d, s2d);
	q1m_precreate_3d_set_for(m, c3d, d3d, s3d);
	q1m_precreate_post_set(m);
}

void q1m_pipeline_init(Q1MRuntime *m)
{
	if (!m) {
		return;
	}
	@autoreleasepool {
		m->inAllowedPsoPhase = YES;
		m->pendingCvarRecompile = NO;
		m->psoAfterFrame1 = 0;
		m->psoCvarRebuilds = 0;
		q1m_precreate_all(m);
		m->inAllowedPsoPhase = NO;
	}
}

void q1m_pipeline_shutdown(r_shutdown_mode_t mode)
{
	if (mode == r_shutdown_full) {
		os_unfair_lock_lock(&s_cacheLock);
		q1m_clear_caches_locked();
		s_cacheDevice = nil;
		s_cacheLibrary = nil;
		os_unfair_lock_unlock(&s_cacheLock);
	}
}

void q1m_pipeline_flush_pending_recompile(Q1MRuntime *m)
{
	if (!m || !m->pendingCvarRecompile) {
		return;
	}
	@autoreleasepool {
		m->pendingCvarRecompile = NO;
		m->inAllowedPsoPhase = YES;
		q1m_precreate_all(m);
		m->inAllowedPsoPhase = NO;
		m->psoCvarRebuilds++;
		fprintf(stderr, "q1mtl: pso_cvar_rebuild=%llu pso_count=%u\n",
			(unsigned long long)m->psoCvarRebuilds, q1m_pipeline_cached_pso_count());
		fflush(stderr);
	}
}

void MTL_ProgramsPrecreate(void)
{
	@autoreleasepool {
		Q1MRuntime *m = g_q1m;

		if (m) {
			m->inAllowedPsoPhase = YES;
			q1m_precreate_all(m);
			m->inAllowedPsoPhase = NO;
		}
		g_q1m_counters.programs_precreated++;
	}
}

void MTL_ProgramsInitialise(void)
{
	MTL_ProgramsPrecreate();
}

void MTL_ProgramsShutdown(qbool restarting)
{
	if (!restarting) {
		q1m_pipeline_shutdown(r_shutdown_full);
	}
}

void MTL_CvarForceRecompile(cvar_t *cvar)
{
	Q1MRuntime *m = g_q1m;

	(void)cvar;
	if (!m) {
		return;
	}
	if (!m->frameActive && !m->activeEncoder) {
		m->pendingCvarRecompile = YES;
		q1m_pipeline_flush_pending_recompile(m);
	}
	else {
		m->pendingCvarRecompile = YES;
	}
}
