/*
 * mtl_lightmaps.m - Metal BGRA8Unorm texture2d_array lightmaps (CPU dirty-rect blits + r_dynamic 2 lighting_cs compute).
 * Provenance: ported from ezQuake src/glm_lightmaps.c.
 * License: GPL-2.0-or-later
 */

#include "mtl_local.h"
#include "r_lightmaps.h"
#include "r_lighting.h"
#include "r_lightmaps_internal.h"

cvar_t r_lightmap = { .name = "r_lightmap", .string = "0" };

static texture_ref   s_lightmap_texture_array;
static texture_ref   s_lightmap_source_array;
static texture_ref   s_lightmap_data_array;
static unsigned int  s_lightmap_depth = 0;
static unsigned int *s_surface_todo_data = NULL;
static unsigned int *s_lit_surfaces;
static unsigned int  s_lit_styles[256];
static Q1M_FrameConstants s_lit_frame;
static qbool         s_lighting_valid;
static int           s_surface_todo_length = 0;
static int           s_max_surface_number = 0;
static qbool         s_cvars_registered = false;

void q1m_lightmaps_register_cvars(void)
{
	if (!s_cvars_registered) {
		Cvar_Register(&r_lightmap);
		s_cvars_registered = true;
	}
}

texture_ref q1m_lightmap_array(void)
{
	return s_lightmap_texture_array;
}

qbool q1m_lightmap_only_enabled(void)
{
	return r_lightmap.integer != 0 ? true : false;
}

void MTL_ComputeLightmaps(void)
{
	@autoreleasepool {
		Q1MRuntime *m = g_q1m;
		unsigned int i;
		int start;
		qbool any_modified = false;

		if (!m || !m->activeCB || lightmap_array_size == 0 || !s_surface_todo_data || s_surface_todo_length <= 0) {
			return;
		}
		if (!R_TextureReferenceIsValid(s_lightmap_texture_array) ||
		    !R_TextureReferenceIsValid(s_lightmap_source_array) ||
		    !R_TextureReferenceIsValid(s_lightmap_data_array)) {
			return;
		}

		for (i = 0; i < lightmap_array_size; ++i) {
			if (lightmaps[i].modified) {
				any_modified = true;
				break;
			}
		}
		if (!any_modified) {
			return;
		}

		Q1M_FrameConstants fc;
		q1m_draw_get_frame_constants(&fc);
		size_t bytes = (size_t)fc.lightsActive * sizeof(fc.lightPositions[0]);
		if (s_lighting_valid && fc.lightScale == s_lit_frame.lightScale &&
		    fc.lightsActive == s_lit_frame.lightsActive &&
		    !memcmp(fc.lightPositions, s_lit_frame.lightPositions, bytes) &&
		    !memcmp(fc.lightColors, s_lit_frame.lightColors, bytes) &&
		    !memcmp(d_lightstylevalue, s_lit_styles, sizeof(s_lit_styles)) &&
		    !memcmp(s_surface_todo_data, s_lit_surfaces, s_surface_todo_length)) {
			for (i = 0; i < lightmap_array_size; ++i) {
				lightmaps[i].modified = false;
			}
			return;
		}

		id<MTLComputePipelineState> cps = q1m_pipeline_get_lighting_cps(m);
		if (!cps) {
			return;
		}

		if (!R_BufferReferenceIsValid(r_buffer_brushmodel_lightstyles_ssbo)) {
			buffers.Create(r_buffer_brushmodel_lightstyles_ssbo, buffertype_storage, "lightstyles",
				(int)sizeof(d_lightstylevalue), d_lightstylevalue, bufferusage_once_per_frame);
		}
		else {
			buffers.Update(r_buffer_brushmodel_lightstyles_ssbo, (int)sizeof(d_lightstylevalue), d_lightstylevalue);
		}

		if (!R_BufferReferenceIsValid(r_buffer_brushmodel_surfacestolight_ssbo)) {
			buffers.Create(r_buffer_brushmodel_surfacestolight_ssbo, buffertype_storage, "surfaces-to-light",
				s_surface_todo_length, s_surface_todo_data, bufferusage_once_per_frame);
		}
		else {
			buffers.EnsureSize(r_buffer_brushmodel_surfacestolight_ssbo, s_surface_todo_length);
			buffers.Update(r_buffer_brushmodel_surfacestolight_ssbo, s_surface_todo_length, s_surface_todo_data);
		}

		id<MTLBuffer> fcBuf = q1m_buffer_mtl(r_buffer_frame_constants);
		id<MTLBuffer> surfacesBuf = q1m_buffer_mtl(r_buffer_brushmodel_surface_data);
		id<MTLBuffer> lightstylesBuf = q1m_buffer_mtl(r_buffer_brushmodel_lightstyles_ssbo);
		id<MTLBuffer> todoBuf = q1m_buffer_mtl(r_buffer_brushmodel_surfacestolight_ssbo);
		id<MTLTexture> srcBlockTex = q1m_texture_get_mtl_array(s_lightmap_source_array);
		id<MTLTexture> dstLmTex = q1m_texture_get_mtl_array(s_lightmap_texture_array);
		id<MTLTexture> srcDataTex = q1m_texture_get_mtl_array(s_lightmap_data_array);

		if (!surfacesBuf) {
			surfacesBuf = m->fallbackSurfacesBuf;
		}
		if (!fcBuf || !surfacesBuf || !lightstylesBuf || !todoBuf || !srcBlockTex || !dstLmTex || !srcDataTex) {
			return;
		}

		q1m_device_end_render_pass(m, YES, YES);
		q1m_device_end_blit_pass(m);

		id<MTLComputeCommandEncoder> comp = [m->activeCB computeCommandEncoder];
		if (!comp) {
			return;
		}
		m->cbDirty = YES;
		comp.label = @"q1m.lightingCompute";
		[comp setComputePipelineState:cps];
		[comp setBuffer:fcBuf offset:q1m_buffer_slot_offset(r_buffer_frame_constants) atIndex:Q1M_BUF_FRAME_CONSTANTS];
		[comp setBuffer:surfacesBuf offset:0 atIndex:Q1M_BUF_SURFACES];
		[comp setBuffer:lightstylesBuf offset:q1m_buffer_slot_offset(r_buffer_brushmodel_lightstyles_ssbo) atIndex:Q1M_BUF_LIGHTSTYLES];
		[comp setBuffer:todoBuf offset:q1m_buffer_slot_offset(r_buffer_brushmodel_surfacestolight_ssbo) atIndex:Q1M_BUF_SURFACES_LIGHT];
		[comp setTexture:srcBlockTex atIndex:Q1M_TEX_LIGHT_SRC_BLOCKLIGHTS];
		[comp setTexture:dstLmTex atIndex:Q1M_TEX_LIGHT_DST_LIGHTMAP];
		[comp setTexture:srcDataTex atIndex:Q1M_TEX_LIGHT_SRC_DATA];

		MTLSize tpg = MTLSizeMake(Q1M_HW_LIGHTING_BLOCK_SIZE, Q1M_HW_LIGHTING_BLOCK_SIZE, 1);
		NSUInteger gx = (NSUInteger)(LIGHTMAP_WIDTH / Q1M_HW_LIGHTING_BLOCK_SIZE);
		NSUInteger gy = (NSUInteger)(LIGHTMAP_HEIGHT / Q1M_HW_LIGHTING_BLOCK_SIZE);

		start = -1;
		for (i = 0; i < lightmap_array_size; ++i) {
			if (lightmaps[i].modified) {
				if (start < 0) {
					start = (int)i;
				}
				lightmaps[i].modified = false;
			}
			else if (start >= 0) {
				Q1M_LightingUniforms u = { .firstLightmap = start, .pad = { 0, 0, 0 } };
				[comp setBytes:&u length:sizeof(u) atIndex:Q1M_BUF_PUSH_CONSTANTS];
				[comp dispatchThreadgroups:MTLSizeMake(gx, gy, (NSUInteger)((int)i - start))
				     threadsPerThreadgroup:tpg];
				g_q1m_counters.lightmap_compute_dispatches++;
				start = -1;
			}
		}

		if (start >= 0) {
			Q1M_LightingUniforms u = { .firstLightmap = start, .pad = { 0, 0, 0 } };
			[comp setBytes:&u length:sizeof(u) atIndex:Q1M_BUF_PUSH_CONSTANTS];
			[comp dispatchThreadgroups:MTLSizeMake(gx, gy, (NSUInteger)((int)lightmap_array_size - start))
			     threadsPerThreadgroup:tpg];
			g_q1m_counters.lightmap_compute_dispatches++;
		}

		[comp endEncoding];
		s_lit_frame = fc;
		memcpy(s_lit_styles, d_lightstylevalue, sizeof(s_lit_styles));
		memcpy(s_lit_surfaces, s_surface_todo_data, s_surface_todo_length);
		s_lighting_valid = true;
		m->hasBlitWork = YES;
	}
}

void MTL_CreateLightmapTextures(void)
{
	@autoreleasepool {
		unsigned int i;
		int j;

		s_max_surface_number = 0;
		for (j = 1; j < MAX_MODELS; j++) {
			model_t *m = cl.model_precache[j];
			if (!m) {
				break;
			}
			if (m->name[0] == '*') {
				continue;
			}
			if (m->isworldmodel) {
				s_max_surface_number = max(s_max_surface_number, m->numsurfaces);
			}
		}

		s_surface_todo_length = ((s_max_surface_number + 31) / 32) * (int)sizeof(unsigned int);
		s_lighting_valid = false;
		Q_free(s_lit_surfaces);
		Q_free(s_surface_todo_data);
		s_surface_todo_data = s_surface_todo_length > 0 ? (unsigned int *)Q_malloc((size_t)s_surface_todo_length) : NULL;
		if (s_surface_todo_length > 0) {
			s_lit_surfaces = Q_malloc((size_t)s_surface_todo_length);
			if (!R_BufferReferenceIsValid(r_buffer_brushmodel_surfacestolight_ssbo)) {
				buffers.Create(r_buffer_brushmodel_surfacestolight_ssbo, buffertype_storage, "surfaces-to-light",
					s_surface_todo_length, NULL, bufferusage_once_per_frame);
			}
			else {
				buffers.EnsureSize(r_buffer_brushmodel_surfacestolight_ssbo, s_surface_todo_length);
			}
		}

		if (lightmap_array_size == 0) {
			return;
		}

		if (R_TextureReferenceIsValid(s_lightmap_texture_array) &&
		    R_TextureReferenceIsValid(s_lightmap_source_array) &&
		    R_TextureReferenceIsValid(s_lightmap_data_array) &&
		    s_lightmap_depth >= lightmap_array_size) {
			for (i = 0; i < lightmap_array_size; ++i) {
				lightmaps[i].gl_texref = s_lightmap_texture_array;
			}
			return;
		}

		if (R_TextureReferenceIsValid(s_lightmap_texture_array)) {
			R_DeleteTextureArray(&s_lightmap_texture_array);
		}
		if (R_TextureReferenceIsValid(s_lightmap_source_array)) {
			R_DeleteTextureArray(&s_lightmap_source_array);
		}
		if (R_TextureReferenceIsValid(s_lightmap_data_array)) {
			R_DeleteTextureArray(&s_lightmap_data_array);
		}

		renderer.TexturesCreate(texture_type_2d_array, 1, &s_lightmap_texture_array);
		if (!R_TextureReferenceIsValid(s_lightmap_texture_array)) {
			s_lightmap_depth = 0;
			return;
		}
		renderer.TextureLabelSet(s_lightmap_texture_array, "lightmap_texture_array");

		{
			gltexture_t *glt = &gltextures[s_lightmap_texture_array.index];
			glt->reference = s_lightmap_texture_array;
			glt->image_width = glt->texture_width = LIGHTMAP_WIDTH;
			glt->image_height = glt->texture_height = LIGHTMAP_HEIGHT;
			glt->depth = (int)lightmap_array_size;
			glt->is_array = true;
			if (!q1m_texture_alloc_lightmap_array(glt, LIGHTMAP_WIDTH, LIGHTMAP_HEIGHT, (uint32_t)lightmap_array_size)) {
				R_DeleteTextureArray(&s_lightmap_texture_array);
				s_lightmap_depth = 0;
				return;
			}
		}

		R_SetTextureArraySize(s_lightmap_texture_array, LIGHTMAP_WIDTH, LIGHTMAP_HEIGHT, (int)lightmap_array_size, 4);
		renderer.TextureSetFiltering(s_lightmap_texture_array, texture_minification_linear, texture_magnification_linear);
		renderer.TextureWrapModeClamp(s_lightmap_texture_array);

		renderer.TexturesCreate(texture_type_2d_array, 1, &s_lightmap_source_array);
		if (R_TextureReferenceIsValid(s_lightmap_source_array)) {
			gltexture_t *glt = &gltextures[s_lightmap_source_array.index];
			renderer.TextureLabelSet(s_lightmap_source_array, "lightmap_source_array");
			glt->reference = s_lightmap_source_array;
			if (q1m_texture_alloc_lightmap_compute_array(glt, LIGHTMAP_WIDTH, LIGHTMAP_HEIGHT, (uint32_t)lightmap_array_size, false)) {
				R_SetTextureArraySize(s_lightmap_source_array, LIGHTMAP_WIDTH, LIGHTMAP_HEIGHT, (int)lightmap_array_size, 16);
			}
			else {
				R_DeleteTextureArray(&s_lightmap_source_array);
			}
		}

		renderer.TexturesCreate(texture_type_2d_array, 1, &s_lightmap_data_array);
		if (R_TextureReferenceIsValid(s_lightmap_data_array)) {
			gltexture_t *glt = &gltextures[s_lightmap_data_array.index];
			renderer.TextureLabelSet(s_lightmap_data_array, "lightmap_data_array");
			glt->reference = s_lightmap_data_array;
			if (q1m_texture_alloc_lightmap_compute_array(glt, LIGHTMAP_WIDTH, LIGHTMAP_HEIGHT, (uint32_t)lightmap_array_size, true)) {
				R_SetTextureArraySize(s_lightmap_data_array, LIGHTMAP_WIDTH, LIGHTMAP_HEIGHT, (int)lightmap_array_size, 16);
			}
			else {
				R_DeleteTextureArray(&s_lightmap_data_array);
			}
		}

		s_lightmap_depth = lightmap_array_size;
		for (i = 0; i < lightmap_array_size; ++i) {
			lightmaps[i].gl_texref = s_lightmap_texture_array;
		}
	}
}

void MTL_InvalidateLightmapTextures(void)
{
	@autoreleasepool {
		s_lighting_valid = false;
		R_TextureReferenceInvalidate(s_lightmap_texture_array);
		R_TextureReferenceInvalidate(s_lightmap_source_array);
		R_TextureReferenceInvalidate(s_lightmap_data_array);
		s_lightmap_depth = 0;
	}
}

void MTL_LightmapFrameInit(void)
{
	if (s_surface_todo_data && s_surface_todo_length > 0) {
		memset(s_surface_todo_data, 0, (size_t)s_surface_todo_length);
	}
}

void MTL_LightmapShutdown(void)
{
	@autoreleasepool {
		s_lighting_valid = false;
		Q_free(s_lit_surfaces);
		Q_free(s_surface_todo_data);
		s_surface_todo_data = NULL;
		s_surface_todo_length = 0;
		s_max_surface_number = 0;
		R_TextureReferenceInvalidate(s_lightmap_texture_array);
		R_TextureReferenceInvalidate(s_lightmap_source_array);
		R_TextureReferenceInvalidate(s_lightmap_data_array);
		s_lightmap_depth = 0;
	}
}

void MTL_RenderDynamicLightmaps(msurface_t *surf, qbool world)
{
	R_RenderDynamicLightmaps(surf, world);

	if (world && s_surface_todo_data && surf && surf->surfacenum >= 0 && surf->surfacenum < s_max_surface_number) {
		s_surface_todo_data[surf->surfacenum / 32] |= (1u << (surf->surfacenum % 32));
		if (R_HardwareLighting() && surf->lightmaptexturenum >= 0 && (unsigned int)surf->lightmaptexturenum < lightmap_array_size) {
			lightmaps[surf->lightmaptexturenum].modified = true;
		}
	}
}

void MTL_BuildLightmap(int lightmapnum)
{
	@autoreleasepool {
		s_lighting_valid = false;
		if (lightmapnum < 0 || (unsigned int)lightmapnum >= lightmap_array_size || !R_TextureReferenceIsValid(s_lightmap_texture_array)) {
			return;
		}
		q1m_texture_upload_slice_bgra(
			g_q1m,
			s_lightmap_texture_array,
			(uint32_t)lightmapnum,
			0u,
			0u,
			(uint32_t)LIGHTMAP_WIDTH,
			(uint32_t)LIGHTMAP_HEIGHT,
			lightmaps[lightmapnum].rawdata
		);
		if (R_TextureReferenceIsValid(s_lightmap_source_array)) {
			q1m_texture_upload_slice_16bpp(
				g_q1m,
				s_lightmap_source_array,
				(uint32_t)lightmapnum,
				0u,
				0u,
				(uint32_t)LIGHTMAP_WIDTH,
				(uint32_t)LIGHTMAP_HEIGHT,
				lightmaps[lightmapnum].sourcedata
			);
		}
		if (R_TextureReferenceIsValid(s_lightmap_data_array)) {
			q1m_texture_upload_slice_16bpp(
				g_q1m,
				s_lightmap_data_array,
				(uint32_t)lightmapnum,
				0u,
				0u,
				(uint32_t)LIGHTMAP_WIDTH,
				(uint32_t)LIGHTMAP_HEIGHT,
				lightmaps[lightmapnum].computeData
			);
		}
	}
}

void MTL_UploadLightmap(int textureUnit, int lightmapnum)
{
	@autoreleasepool {
		s_lighting_valid = false;
		const lightmap_data_t *lm;
		const byte *data_source;
		unsigned int y, h;

		(void)textureUnit;
		if (lightmapnum < 0 || (unsigned int)lightmapnum >= lightmap_array_size || !R_TextureReferenceIsValid(s_lightmap_texture_array)) {
			return;
		}
		lm = &lightmaps[lightmapnum];
		y = lm->change_area.t;
		h = lm->change_area.h;
		if (y >= (unsigned int)LIGHTMAP_HEIGHT || h == 0) {
			return;
		}
		if (y + h > (unsigned int)LIGHTMAP_HEIGHT) {
			h = (unsigned int)LIGHTMAP_HEIGHT - y;
		}
		data_source = lm->rawdata + (size_t)y * (size_t)LIGHTMAP_WIDTH * 4u;
		q1m_texture_upload_slice_bgra(
			g_q1m,
			s_lightmap_texture_array,
			(uint32_t)lightmapnum,
			0u,
			(uint32_t)y,
			(uint32_t)LIGHTMAP_WIDTH,
			(uint32_t)h,
			data_source
		);
		g_q1m_counters.lightmap_dirty_uploads++;
	}
}
