/*
 * mtl_world.m - Metal 3D brush-model & world rendering (batched WorldDrawInfo + SamplerMapping rings).
 * Provenance: ported from ezQuake src/glm_rsurf.c, src/glm_brushmodel.c, and src/glm_rmain.c.
 * License: GPL-2.0-or-later
 */

#include "mtl_local.h"
#include "r_brushmodel.h"
#include "r_brushmodel_sky.h"
#include "r_lightmaps.h"

extern cvar_t gl_lumatextures;
extern cvar_t gl_textureless;
extern cvar_t gl_fb_bmodels;
extern cvar_t r_fastturb;
extern texture_ref skybox_cubeMap;
extern texture_ref solidskytexture;
extern texture_ref alphaskytexture;
extern msurface_t *waterchain;

_Static_assert(sizeof(vbo_world_vert_t) == sizeof(Q1M_WorldVert), "vbo_world_vert_t / Q1M_WorldVert size mismatch");

#define Q1M_DRAWCALL_INCREMENT 8

typedef enum {
	q1m_world_opaque = 0,
	q1m_world_alpha
} q1m_world_drawcall_type_t;

typedef struct {
	uint32_t count;
	uint32_t instanceCount;
	uint32_t firstIndex;
	uint32_t baseVertex;
	uint32_t baseInstance;

	float    mvMatrix[16];
	int      flags;
	int      samplerMappingBase;
	int      samplerMappingCount;
	int      firstTexture;
	qbool    isAlphaTested;
	float    alpha;
	qbool    polygonOffset;
	qbool    worldmodel;
	model_t *model;
	int      nonDynamicSampler;
} q1m_worldmodel_req_t;

typedef struct {
	Q1M_WorldDrawInfo          calls[Q1M_MAX_WORLDMODEL_BATCH];
	Q1M_SamplerMapping         mappings[Q1M_MAX_SAMPLER_MAPPINGS];
	q1m_worldmodel_req_t       worldmodel_requests[Q1M_MAX_WORLDMODEL_BATCH];
	texture_ref                allocated_samplers[Q1M_MAX_MATERIAL_SAMPLERS];
	int                        material_samplers;
	int                        sampler_mappings;
	int                        batch_count;
	int                        polygonOffsetSplit;
	q1m_world_drawcall_type_t  type;
} q1m_brushmodel_drawcall_t;

static q1m_brushmodel_drawcall_t *s_drawcalls = NULL;
static int                        s_maximum_drawcalls = 0;
static int                        s_current_drawcall = 0;
static uint32_t                   s_index_count = 0;

static q1m_brushmodel_drawcall_t *q1m_prepare_next_drawcall(q1m_world_drawcall_type_t type);

static void q1m_check_drawcall_size(void)
{
	if (s_current_drawcall >= s_maximum_drawcalls) {
		s_maximum_drawcalls += Q1M_DRAWCALL_INCREMENT;
		s_drawcalls = (q1m_brushmodel_drawcall_t *)Q_realloc(s_drawcalls, sizeof(q1m_brushmodel_drawcall_t) * (size_t)s_maximum_drawcalls);
	}
}

static q1m_worldmodel_req_t *q1m_current_request(void)
{
	q1m_brushmodel_drawcall_t *call = &s_drawcalls[s_current_drawcall];
	return &call->worldmodel_requests[call->batch_count - 1];
}

void q1m_world_init(Q1MRuntime *m)
{
	if (!m || !m->device) {
		return;
	}
	@autoreleasepool {
		Q1M_ModelSurface zeroSurf;
		memset(&zeroSurf, 0, sizeof(zeroSurf));
		zeroSurf.normal.z = 1.0f;
		m->fallbackSurfacesBuf = [m->device newBufferWithBytes:&zeroSurf
		                                                length:sizeof(zeroSurf)
		                                               options:MTLResourceStorageModeShared];
		if (m->fallbackSurfacesBuf) {
			m->fallbackSurfacesBuf.label = @"q1m.fallbackSurfaces";
		}
	}
}

void q1m_world_shutdown(Q1MRuntime *m)
{
	@autoreleasepool {
		Q_free(s_drawcalls);
		s_drawcalls = NULL;
		s_maximum_drawcalls = 0;
		s_current_drawcall = 0;
		s_index_count = 0;
		if (m) {
			m->fallbackSurfacesBuf = nil;
		}
	}
}

void q1m_world_fill_pso_key(Q1MRuntime *m, qbool alphablended, qbool alphatested, q1m_pso_key_t *key)
{
	qbool detail_textures = gl_detail.integer && R_TextureReferenceIsValid(detailtexture);
	qbool caustic_textures = r_refdef2.drawCaustics;
	qbool luma_textures = gl_lumatextures.integer && r_refdef2.allow_lumas;
	qbool skybox = r_skyboxloaded && !r_fastsky.integer && R_TextureReferenceIsValid(skybox_cubeMap);
	qbool skydome = !skybox && !r_fastsky.integer && R_TextureReferenceIsValid(solidskytexture);
	qbool skywind = skybox && Skywind_Active();
	qbool suppress_luma = (r_drawflat.integer == 1 && r_drawflat_mode.integer == 0);
	int sky_mode = Q1M_SKY_NONE;
	int drawflat_mode = Q1M_DRAWFLAT_NONE;
	int fog_mode = Q1M_FOG_NONE;

	if (skybox) {
		sky_mode = skywind ? Q1M_SKY_BOX_WIND : Q1M_SKY_BOX;
	}
	else if (skydome) {
		sky_mode = Q1M_SKY_DOME;
	}

	if (r_drawflat.integer != 0) {
		if (r_drawflat_mode.integer == 0) {
			drawflat_mode = Q1M_DRAWFLAT_NORMAL;
		}
		else if (r_drawflat_mode.integer == 1) {
			drawflat_mode = Q1M_DRAWFLAT_TINTED;
		}
		else if (r_drawflat_mode.integer == 2) {
			drawflat_mode = Q1M_DRAWFLAT_BRIGHT;
		}
	}

	if (r_refdef2.fog_render) {
		switch (r_refdef2.fog_calculation) {
			case fogcalc_exp:
				fog_mode = Q1M_FOG_EXP;
				break;
			case fogcalc_exp2:
				fog_mode = Q1M_FOG_EXP2;
				break;
			case fogcalc_linear:
				fog_mode = Q1M_FOG_LINEAR;
				break;
			default:
				fog_mode = Q1M_FOG_NONE;
				break;
		}
	}

	memset(key, 0, sizeof(*key));
	key->program = (uint8_t)Q1M_PROG_WORLD;
	q1m_fb_fill_pso_target(m, key);
	key->fcDetail = detail_textures ? 1u : 0u;
	key->fcCaustics = caustic_textures ? 1u : 0u;
	key->fcLuma = (!suppress_luma && luma_textures) ? 1u : 0u;
	key->fcLumaFb = (!suppress_luma && gl_fb_bmodels.integer) ? 1u : 0u;
	key->fcDrawflatMode = (uint8_t)drawflat_mode;
	key->fcAlphaTest = (alphablended || alphatested) ? 1u : 0u;
	key->fcSkyMode = (uint8_t)sky_mode;
	key->fcFogMode = (uint8_t)fog_mode;
	key->fcReversedDepth = glConfig.reversed_depth ? 1u : 0u;
	key->fcFlatFloors = (r_drawflat.integer == 1 || r_drawflat.integer == 2) ? 1u : 0u;
	key->fcFlatWalls = (r_drawflat.integer == 1 || r_drawflat.integer == 3) ? 1u : 0u;
	key->fcTextureless = gl_textureless.integer ? 1u : 0u;
	key->fcWorldGeometry = (m && m->worldNormalsActive) ? 1u : 0u;
	if (!key->fcWorldGeometry) {
		key->color1Format = (uint32_t)MTLPixelFormatInvalid;
	}
}

void MTL_CreateBrushModelVAO(void)
{
	@autoreleasepool {
		int i;

		if (!R_BufferReferenceIsValid(r_buffer_brushmodel_vertex_data) || !R_BufferReferenceIsValid(r_buffer_brushmodel_index_data)) {
			return;
		}

		R_GenVertexArray(vao_brushmodel);
		buffers.Bind(r_buffer_brushmodel_index_data);
		R_BindVertexArray(vao_none);

		if (cl.worldmodel && cl.worldmodel->numsurfaces > 0) {
			Q1M_ModelSurface *surfaces = (Q1M_ModelSurface *)Q_malloc((size_t)cl.worldmodel->numsurfaces * sizeof(Q1M_ModelSurface));
			for (i = 0; i < cl.worldmodel->numsurfaces; ++i) {
				msurface_t *surf = cl.worldmodel->surfaces + i;
				surfaces[i].normal.x = surf->plane->normal[0];
				surfaces[i].normal.y = surf->plane->normal[1];
				surfaces[i].normal.z = surf->plane->normal[2];
				surfaces[i].normal.w = surf->plane->dist;
				surfaces[i].vecs0.x = surf->lmvecs[0][0];
				surfaces[i].vecs0.y = surf->lmvecs[0][1];
				surfaces[i].vecs0.z = surf->lmvecs[0][2];
				surfaces[i].vecs0.w = surf->lmvlen[0];
				surfaces[i].vecs1.x = surf->lmvecs[1][0];
				surfaces[i].vecs1.y = surf->lmvecs[1][1];
				surfaces[i].vecs1.z = surf->lmvecs[1][2];
				surfaces[i].vecs1.w = surf->lmvlen[1];
			}
			buffers.Create(r_buffer_brushmodel_surface_data, buffertype_storage, "brushmodel-surfs",
				(int)((size_t)cl.worldmodel->numsurfaces * sizeof(Q1M_ModelSurface)), surfaces, bufferusage_constant_data);
			Q_free(surfaces);
		}
	}
}

int MTL_BrushModelCopyVertToBuffer(model_t *mod, void *vbo_buffer_, int position, float *source, int lightmap, int material, float scaleS, float scaleT, msurface_t *surf, qbool has_fb_texture, qbool has_luma_texture)
{
	vbo_world_vert_t *target = (vbo_world_vert_t *)vbo_buffer_ + position;
	byte rgba[4];

	(void)has_fb_texture;
	(void)has_luma_texture;

	VectorCopy(source, target->position);
	target->material_coords[0] = source[3] * (scaleS ? scaleS : 1.0f);
	target->material_coords[1] = source[4] * (scaleT ? scaleT : 1.0f);
	target->material_coords[2] = (float)material;
	target->lightmap_coords[0] = source[5];
	target->lightmap_coords[1] = source[6];
	target->lightmap_coords[2] = (float)lightmap;
	target->detail_coords[0] = source[7];
	target->detail_coords[1] = source[8];

	if (surf->flags & SURF_DRAWSKY) {
		target->flags = Q1M_TEXTURE_TURB_SKY;
	}
	else if (surf->flags & SURF_DRAWTURB) {
		target->flags = (surf->texinfo->texture->turbType & Q1M_EZQ_SURFACE_TYPE);
		if (!target->flags) {
			target->flags = Q1M_TEXTURE_TURB_OTHER;
		}
	}
	else if (mod->isworldmodel) {
		target->flags = Q1M_EZQ_SURFACE_WORLD;
		target->flags += (surf->flags & SURF_DRAWFLAT_FLOOR ? Q1M_EZQ_SURFACE_IS_FLOOR : 0);
		target->flags += (surf->flags & SURF_UNDERWATER ? Q1M_EZQ_SURFACE_UNDERWATER : 0);
	}
	else {
		target->flags = 0;
	}
	target->flags += (surf->flags & SURF_DRAWALPHA ? Q1M_EZQ_SURFACE_ALPHATEST : 0);

	COLOR_TO_RGBA(surf->texinfo->texture->flatcolor3ub, rgba);
	VectorScale(rgba, 1.0f / 255.0f, target->flatcolor);
	target->surface_num = mod->isworldmodel ? (int)(surf - mod->surfaces) : 0;

	return position + 1;
}

void MTL_ChainBrushModelSurfaces(model_t *clmodel, entity_t *ent)
{
	int i;
	msurface_t *psurf;
	qbool drawFlatFloors = r_drawflat_mode.integer == 0 && (r_drawflat.integer == 2 || r_drawflat.integer == 1) && clmodel->isworldmodel;
	qbool drawFlatWalls = r_drawflat_mode.integer == 0 && (r_drawflat.integer == 3 || r_drawflat.integer == 1) && clmodel->isworldmodel;

	(void)ent;
	psurf = &clmodel->surfaces[clmodel->firstmodelsurface];
	for (i = 0; i < clmodel->nummodelsurfaces; i++, psurf++) {
		if (psurf->flags & SURF_DRAWSKY) {
			CHAIN_SURF_B2F(psurf, clmodel->drawflat_chain);
			clmodel->drawflat_todo = true;
			clmodel->first_texture_chained = min(clmodel->first_texture_chained, psurf->texinfo->miptex);
			clmodel->last_texture_chained = max(clmodel->last_texture_chained, psurf->texinfo->miptex);
		}
		else if (psurf->flags & SURF_DRAWTURB) {
			if (r_fastturb.integer) {
				CHAIN_SURF_B2F(psurf, clmodel->drawflat_chain);
				clmodel->drawflat_todo = true;
			}
			else {
				CHAIN_SURF_B2F(psurf, psurf->texinfo->texture->texturechain);
			}
			clmodel->first_texture_chained = min(clmodel->first_texture_chained, psurf->texinfo->miptex);
			clmodel->last_texture_chained = max(clmodel->last_texture_chained, psurf->texinfo->miptex);
		}
		else if (drawFlatFloors && (psurf->flags & SURF_DRAWFLAT_FLOOR)) {
			chain_surfaces_simple_drawflat(&clmodel->drawflat_chain, psurf);
			clmodel->drawflat_todo = true;
		}
		else if (drawFlatWalls && !(psurf->flags & SURF_DRAWFLAT_FLOOR)) {
			chain_surfaces_simple_drawflat(&clmodel->drawflat_chain, psurf);
			clmodel->drawflat_todo = true;
		}
		else {
			chain_surfaces_simple(&psurf->texinfo->texture->texturechain, psurf);
			clmodel->first_texture_chained = min(clmodel->first_texture_chained, psurf->texinfo->miptex);
			clmodel->last_texture_chained = max(clmodel->last_texture_chained, psurf->texinfo->miptex);
		}
	}
}

static void q1m_ensure_world_buffers(void)
{
	if (!R_BufferReferenceIsValid(r_buffer_brushmodel_drawcall_data)) {
		buffers.Create(r_buffer_brushmodel_drawcall_data, buffertype_storage, "ssbo_worldcvars",
			(int)(sizeof(s_drawcalls[0].calls) * Q1M_DRAWCALL_INCREMENT), NULL, bufferusage_once_per_frame);
	}
	if (!R_BufferReferenceIsValid(r_buffer_brushmodel_worldsamplers_ssbo)) {
		buffers.Create(r_buffer_brushmodel_worldsamplers_ssbo, buffertype_storage, "ssbo_worldsamplers",
			(int)(sizeof(s_drawcalls[0].mappings) * Q1M_DRAWCALL_INCREMENT), NULL, bufferusage_once_per_frame);
	}
}

static void q1m_enter_batched_world_region(void)
{
	q1m_ensure_world_buffers();
	s_current_drawcall = 0;
	s_index_count = 0;
	q1m_check_drawcall_size();
	memset(&s_drawcalls[0], 0, sizeof(s_drawcalls[0]));
}

static q1m_brushmodel_drawcall_t *q1m_prepare_next_drawcall(q1m_world_drawcall_type_t type)
{
	q1m_brushmodel_drawcall_t *prev = &s_drawcalls[s_current_drawcall];
	q1m_brushmodel_drawcall_t *current;

	if (prev->batch_count == 0) {
		prev->type = type;
		return prev;
	}

	s_current_drawcall++;
	q1m_check_drawcall_size();
	current = &s_drawcalls[s_current_drawcall];
	memset(current, 0, sizeof(*current));
	current->type = type;
	return current;
}

static qbool q1m_assign_texture(int texture_num, texture_t *texture)
{
	q1m_worldmodel_req_t *req = q1m_current_request();
	int index = req->samplerMappingBase + texture_num;
	int i;
	int sampler = -1;
	q1m_brushmodel_drawcall_t *drawcall = &s_drawcalls[s_current_drawcall];

	if (index < 0 || index >= Q1M_MAX_SAMPLER_MAPPINGS) {
		return false;
	}

	for (i = 0; i < drawcall->material_samplers; ++i) {
		if (R_TextureReferenceEqual(texture->gl_texture_array, drawcall->allocated_samplers[i])) {
			sampler = i;
			break;
		}
	}

	if (sampler < 0) {
		if (drawcall->material_samplers >= Q1M_MAX_MATERIAL_SAMPLERS) {
			drawcall = q1m_prepare_next_drawcall(drawcall->type);
			return false;
		}
		sampler = drawcall->material_samplers++;
		drawcall->allocated_samplers[sampler] = texture->gl_texture_array;
	}

	drawcall->mappings[index].sampler = sampler;
	drawcall->mappings[index].layer = (float)texture->gl_texture_index;
	drawcall->mappings[index].flags = (R_TextureReferenceIsValid(texture->fb_texturenum) && texture->isLumaTexture) ? Q1M_EZQ_SURFACE_HAS_LUMA : 0;
	drawcall->mappings[index].flags |= (R_TextureReferenceIsValid(texture->fb_texturenum) && !texture->isLumaTexture) ? Q1M_EZQ_SURFACE_HAS_FB : 0;
	drawcall->mappings[index].flags |= (R_TextureReferenceIsValid(texture->fb_texturenum) && texture->isAlphaTested) ? Q1M_EZQ_SURFACE_ALPHATEST : 0;
	drawcall->mappings[index].flags |= texture->isLitTurb ? Q1M_EZQ_SURFACE_LIT_TURB : 0;
	drawcall->mappings[index].padding = 0;
	return true;
}

static qbool q1m_duplicate_previous_request(model_t *model, float alpha, int num_textures, int first_texture, qbool polygonOffset, qbool caustics)
{
	q1m_worldmodel_req_t *req;
	qbool worldmodel = model ? model->isworldmodel : false;
	qbool use_caustics = caustics && r_refdef2.drawCaustics;
	int flags = use_caustics ? Q1M_EZQ_SURFACE_UNDERWATER : 0;
	q1m_brushmodel_drawcall_t *drawcall = &s_drawcalls[s_current_drawcall];

	if (drawcall->batch_count > 0) {
		req = &drawcall->worldmodel_requests[drawcall->batch_count - 1];
		if (model == req->model && req->samplerMappingCount == num_textures &&
		    req->firstTexture == first_texture && drawcall->batch_count < Q1M_MAX_WORLDMODEL_BATCH &&
		    drawcall->type == (alpha == 0.0f ? q1m_world_opaque : q1m_world_alpha)) {
			q1m_worldmodel_req_t *newreq = &drawcall->worldmodel_requests[drawcall->batch_count];
			memcpy(newreq, req, sizeof(*newreq));
			R_GetModelviewMatrix(newreq->mvMatrix);
			newreq->alpha = alpha;
			newreq->flags = flags;
			newreq->polygonOffset = polygonOffset;
			newreq->worldmodel = worldmodel;
			newreq->baseInstance = (uint32_t)drawcall->batch_count;
			++drawcall->batch_count;
			return true;
		}
	}
	return false;
}

static q1m_worldmodel_req_t *q1m_next_batch_request(model_t *model, float alpha, int num_textures, int first_texture, qbool polygonOffset, qbool caustics, qbool allow_duplicate, qbool isAlphaTested)
{
	q1m_worldmodel_req_t *req;
	qbool worldmodel = model ? model->isworldmodel : false;
	qbool use_caustics = caustics && r_refdef2.drawCaustics;
	int flags = use_caustics ? Q1M_EZQ_SURFACE_UNDERWATER : 0;
	q1m_brushmodel_drawcall_t *drawcall = &s_drawcalls[s_current_drawcall];
	float mvMatrix[16];
	q1m_world_drawcall_type_t desired_type = (alpha == 0.0f) ? q1m_world_opaque : q1m_world_alpha;

	R_GetModelviewMatrix(mvMatrix);

	if (drawcall->type != desired_type) {
		drawcall = q1m_prepare_next_drawcall(desired_type);
	}
	else if (drawcall->batch_count > 0 && drawcall->type == q1m_world_opaque) {
		req = &drawcall->worldmodel_requests[drawcall->batch_count - 1];

		if (allow_duplicate && model == req->model && req->samplerMappingCount == num_textures &&
		    req->firstTexture == first_texture && drawcall->batch_count < Q1M_MAX_WORLDMODEL_BATCH &&
		    isAlphaTested == req->isAlphaTested) {
			q1m_worldmodel_req_t *newreq = &drawcall->worldmodel_requests[drawcall->batch_count];
			memcpy(newreq, req, sizeof(*newreq));
			R_GetModelviewMatrix(newreq->mvMatrix);
			newreq->alpha = alpha;
			newreq->flags = flags;
			newreq->polygonOffset = polygonOffset;
			newreq->worldmodel = worldmodel;
			newreq->baseInstance = (uint32_t)drawcall->batch_count;
			++drawcall->batch_count;
			return NULL;
		}

		if (worldmodel == req->worldmodel && memcmp(req->mvMatrix, mvMatrix, sizeof(req->mvMatrix)) == 0 &&
		    polygonOffset == req->polygonOffset && req->flags == flags && req->isAlphaTested == isAlphaTested) {
			if (num_textures == 0) {
				return req;
			}
			else if (req->samplerMappingCount == 0 && drawcall->sampler_mappings < Q1M_MAX_SAMPLER_MAPPINGS) {
				req->samplerMappingBase = drawcall->sampler_mappings - first_texture;
				req->samplerMappingCount = min(num_textures, Q1M_MAX_SAMPLER_MAPPINGS - drawcall->sampler_mappings);
				req->firstTexture = first_texture;
				drawcall->sampler_mappings += req->samplerMappingCount;
				return req;
			}
		}
	}

	if (drawcall->sampler_mappings >= Q1M_MAX_SAMPLER_MAPPINGS || drawcall->batch_count >= Q1M_MAX_WORLDMODEL_BATCH) {
		drawcall = q1m_prepare_next_drawcall(drawcall->type);
	}

	req = &drawcall->worldmodel_requests[drawcall->batch_count];
	memcpy(req->mvMatrix, mvMatrix, sizeof(req->mvMatrix));
	req->alpha = alpha;
	req->samplerMappingBase = drawcall->sampler_mappings - first_texture;
	req->samplerMappingCount = min(num_textures, Q1M_MAX_SAMPLER_MAPPINGS - drawcall->sampler_mappings);
	req->flags = flags;
	req->polygonOffset = polygonOffset;
	req->worldmodel = worldmodel;
	req->model = model;
	req->firstTexture = first_texture;
	req->isAlphaTested = isAlphaTested;

	req->count = 0;
	req->instanceCount = 1;
	req->firstIndex = s_index_count;
	req->baseVertex = 0;
	req->baseInstance = (uint32_t)drawcall->batch_count;

	drawcall->sampler_mappings += req->samplerMappingCount;
	++drawcall->batch_count;
	return req;
}

static void q1m_append_poly_indices(q1m_worldmodel_req_t *req, glpoly_t *poly)
{
	int v;

	for (; poly; poly = poly->next) {
		int newVerts = poly->numverts;
		if (s_index_count + 1u + (uint32_t)newVerts > (uint32_t)modelIndexMaximum) {
			continue;
		}
		if (req->count) {
			modelIndexes[s_index_count++] = 0xFFFFFFFFu;
			req->count++;
		}
		for (v = 0; v < newVerts; ++v) {
			modelIndexes[s_index_count++] = poly->vbo_start + (GLuint)v;
			req->count++;
		}
	}
}

void MTL_DrawWaterSurfaces(void)
{
	msurface_t *surf;
	float alpha;

	if (!waterchain || !s_drawcalls) {
		waterchain = NULL;
		return;
	}

	alpha = r_refdef2.wateralpha;
	for (surf = waterchain; surf; surf = surf->texturechain) {
		texture_t *tex = R_TextureAnimation(NULL, surf->texinfo->texture);
		q1m_worldmodel_req_t *req;

		if (!tex || !R_TextureReferenceIsValid(tex->gl_texture_array)) {
			continue;
		}
		req = q1m_next_batch_request(NULL, alpha, 1, surf->texinfo->miptex, false, false, false, tex->isAlphaTested);
		if (!q1m_assign_texture(surf->texinfo->miptex, tex)) {
			req = q1m_next_batch_request(NULL, alpha, 1, surf->texinfo->miptex, false, false, false, tex->isAlphaTested);
			q1m_assign_texture(surf->texinfo->miptex, tex);
		}
		q1m_append_poly_indices(req, surf->polys);
	}
	waterchain = NULL;
}

void MTL_DrawBrushModel(entity_t *ent, qbool polygonOffset, qbool caustics)
{
	int i;
	q1m_worldmodel_req_t *req = NULL;
	model_t *model = ent ? ent->model : NULL;

	if (!model || !s_drawcalls) {
		return;
	}

	if (q1m_duplicate_previous_request(model, ent->alpha, model->last_texture_chained - model->first_texture_chained + 1, model->first_texture_chained, polygonOffset, caustics)) {
		return;
	}

	if (model->drawflat_chain) {
		msurface_t *surf = model->drawflat_chain;
		req = q1m_next_batch_request(model, ent->alpha, 0, 0, false, false, false, false);
		while (surf) {
			q1m_append_poly_indices(req, surf->polys);
			surf = surf->drawflatchain;
		}
		model->drawflat_chain = NULL;
	}

	if (model->last_texture_chained < 0) {
		return;
	}

	for (i = model->first_texture_chained; i <= model->last_texture_chained; ++i) {
		texture_t *tex = model->textures[i];
		msurface_t *surf;

		if (!tex || !tex->loaded || !tex->texturechain || !R_TextureReferenceIsValid(tex->gl_texture_array)) {
			continue;
		}

		req = q1m_next_batch_request(model, ent->alpha, 1, i, polygonOffset, caustics, false, tex->isAlphaTested);
		tex = R_TextureAnimation(ent, tex);
		if (!q1m_assign_texture(i, tex)) {
			req = q1m_next_batch_request(model, ent->alpha, 1, i, polygonOffset, caustics, false, tex->isAlphaTested);
			q1m_assign_texture(i, tex);
		}

		surf = model->textures[i]->texturechain;
		while (surf) {
			q1m_append_poly_indices(req, surf->polys);
			surf = surf->texturechain;
		}
	}
}

void MTL_DrawWorld(void)
{
	@autoreleasepool {
		entity_t ent;

		if (!cl.worldmodel) {
			return;
		}
		memset(&ent, 0, sizeof(ent));
		ent.model = cl.worldmodel;
		q1m_enter_batched_world_region();
		MTL_DrawBrushModel(&ent, false, false);
	}
}

static int q1m_drawcall_comparison(const void *lhs_, const void *rhs_)
{
	const q1m_worldmodel_req_t *lhs = (const q1m_worldmodel_req_t *)lhs_;
	const q1m_worldmodel_req_t *rhs = (const q1m_worldmodel_req_t *)rhs_;

	if (lhs->polygonOffset && !rhs->polygonOffset) {
		return 1;
	}
	if (!lhs->polygonOffset && rhs->polygonOffset) {
		return -1;
	}
	if (lhs->isAlphaTested && !rhs->isAlphaTested) {
		return 1;
	}
	if (!lhs->isAlphaTested && rhs->isAlphaTested) {
		return -1;
	}
	return lhs->nonDynamicSampler - rhs->nonDynamicSampler;
}

static void q1m_sort_drawcalls(q1m_brushmodel_drawcall_t *drawcall)
{
	int i;

	drawcall->polygonOffsetSplit = drawcall->batch_count;
	if (drawcall->batch_count == 0) {
		return;
	}

	for (i = 0; i < drawcall->batch_count; ++i) {
		q1m_worldmodel_req_t *thisReq = &drawcall->worldmodel_requests[i];
		if (thisReq->samplerMappingCount > 0) {
			int mappingIndex = bound(0, thisReq->samplerMappingBase + thisReq->firstTexture, Q1M_MAX_SAMPLER_MAPPINGS - 1);
			thisReq->nonDynamicSampler = drawcall->mappings[mappingIndex].sampler;
		}
		else {
			thisReq->nonDynamicSampler = -1;
		}
	}

	if (drawcall->type == q1m_world_opaque) {
		qsort(drawcall->worldmodel_requests, (size_t)drawcall->batch_count, sizeof(drawcall->worldmodel_requests[0]), q1m_drawcall_comparison);
	}

	for (i = 0; i < drawcall->batch_count; ++i) {
		q1m_worldmodel_req_t *thisReq = &drawcall->worldmodel_requests[i];

		if (thisReq->polygonOffset && drawcall->polygonOffsetSplit > i) {
			drawcall->polygonOffsetSplit = i;
		}
		drawcall->calls[i].alpha = (thisReq->alpha == 0.0f) ? 1.0f : thisReq->alpha;
		drawcall->calls[i].drawFlags = thisReq->flags;
		memcpy(drawcall->calls[i].mvMatrix.m, thisReq->mvMatrix, sizeof(drawcall->calls[i].mvMatrix.m));
		drawcall->calls[i].samplerBase = thisReq->samplerMappingBase;
		drawcall->calls[i].sampler = thisReq->nonDynamicSampler;
		thisReq->baseInstance = (uint32_t)i;
	}
}

static void q1m_prepare_world_model_batch(void)
{
	int samplerMappingOffset = 0;
	int batchOffset = 0;
	int draw, i;

	if (!s_drawcalls || s_index_count == 0) {
		return;
	}

	buffers.Update(r_buffer_brushmodel_index_data, (int)(sizeof(modelIndexes[0]) * s_index_count), modelIndexes);
	buffers.EnsureSize(r_buffer_brushmodel_drawcall_data, (int)(sizeof(s_drawcalls[0].calls) * (size_t)s_maximum_drawcalls));
	buffers.EnsureSize(r_buffer_brushmodel_worldsamplers_ssbo, (int)(sizeof(s_drawcalls[0].mappings) * (size_t)s_maximum_drawcalls));

	for (draw = 0; draw <= s_current_drawcall; ++draw) {
		q1m_brushmodel_drawcall_t *drawcall = &s_drawcalls[draw];

		if (!drawcall->batch_count) {
			break;
		}

		q1m_sort_drawcalls(drawcall);

		for (i = 0; i < drawcall->batch_count; ++i) {
			if (drawcall->calls[i].sampler >= 0) {
				drawcall->calls[i].samplerBase += samplerMappingOffset;
			}
			drawcall->worldmodel_requests[i].baseInstance += (uint32_t)batchOffset;
		}

		buffers.UpdateSection(r_buffer_brushmodel_drawcall_data,
			(ptrdiff_t)(sizeof(drawcall->calls[0]) * (size_t)batchOffset),
			(int)(sizeof(drawcall->calls[0]) * (size_t)drawcall->batch_count),
			&drawcall->calls);
		if (drawcall->sampler_mappings > 0) {
			buffers.UpdateSection(r_buffer_brushmodel_worldsamplers_ssbo,
				(ptrdiff_t)(sizeof(drawcall->mappings[0]) * (size_t)samplerMappingOffset),
				(int)(sizeof(drawcall->mappings[0]) * (size_t)drawcall->sampler_mappings),
				&drawcall->mappings);
		}

		batchOffset += drawcall->batch_count;
		samplerMappingOffset += drawcall->sampler_mappings;
	}
}

static r_state_id q1m_world_state_id(qbool alpha_surfaces, qbool polygon_offset)
{
	if (alpha_surfaces && polygon_offset) {
		return r_state_alpha_surfaces_offset_glm;
	}
	if (alpha_surfaces) {
		return r_state_alpha_surfaces_glm;
	}
	if (polygon_offset) {
		return r_state_opaque_surfaces_offset_glm;
	}
	return r_state_opaque_surfaces_glm;
}

static id<MTLSamplerState> q1m_world_linear_clamp_sampler(Q1MRuntime *m)
{
	q1m_sampler_key_t sk;
	memset(&sk, 0, sizeof(sk));
	sk.minFilter = (uint8_t)MTLSamplerMinMagFilterLinear;
	sk.magFilter = (uint8_t)MTLSamplerMinMagFilterLinear;
	sk.mipFilter = (uint8_t)MTLSamplerMipFilterNotMipmapped;
	sk.maxAnisotropy = 1u;
	sk.clamp = 1u;
	return q1m_pipeline_get_sampler(m, &sk);
}

static id<MTLSamplerState> q1m_world_detail_sampler(Q1MRuntime *m)
{
	q1m_sampler_key_t sk;
	memset(&sk, 0, sizeof(sk));
	sk.minFilter = (uint8_t)MTLSamplerMinMagFilterLinear;
	sk.magFilter = (uint8_t)MTLSamplerMinMagFilterLinear;
	sk.mipFilter = (uint8_t)MTLSamplerMipFilterLinear;
	sk.maxAnisotropy = 1u;
	sk.clamp = 0u;
	return q1m_pipeline_get_sampler(m, &sk);
}

static void q1m_bind_world_common_resources(Q1MRuntime *m, id<MTLRenderCommandEncoder> enc)
{
	id<MTLBuffer> vtxBuf = q1m_buffer_mtl(r_buffer_brushmodel_vertex_data);
	id<MTLBuffer> fcBuf = q1m_buffer_mtl(r_buffer_frame_constants);
	id<MTLBuffer> drawInfoBuf = q1m_buffer_mtl(r_buffer_brushmodel_drawcall_data);
	id<MTLBuffer> samplerMapBuf = q1m_buffer_mtl(r_buffer_brushmodel_worldsamplers_ssbo);
	id<MTLBuffer> surfacesBuf = q1m_buffer_mtl(r_buffer_brushmodel_surface_data);
	Q1M_WorldDrawUniforms uniforms;

	if (!surfacesBuf) {
		surfacesBuf = m->fallbackSurfacesBuf;
	}

	[enc setVertexBuffer:vtxBuf offset:q1m_buffer_slot_offset(r_buffer_brushmodel_vertex_data) atIndex:Q1M_BUF_VERTEX];
	[enc setVertexBuffer:fcBuf offset:q1m_buffer_slot_offset(r_buffer_frame_constants) atIndex:Q1M_BUF_FRAME_CONSTANTS];
	[enc setVertexBuffer:drawInfoBuf offset:q1m_buffer_slot_offset(r_buffer_brushmodel_drawcall_data) atIndex:Q1M_BUF_WORLD_DRAW_INFO];
	[enc setVertexBuffer:samplerMapBuf offset:q1m_buffer_slot_offset(r_buffer_brushmodel_worldsamplers_ssbo) atIndex:Q1M_BUF_SAMPLER_MAP];
	[enc setVertexBuffer:surfacesBuf offset:0 atIndex:Q1M_BUF_SURFACES];

	[enc setFragmentBuffer:fcBuf offset:q1m_buffer_slot_offset(r_buffer_frame_constants) atIndex:Q1M_BUF_FRAME_CONSTANTS];

	memset(&uniforms, 0, sizeof(uniforms));
	uniforms.draw_outlines = 0;
	uniforms.lightmap_only = q1m_lightmap_only_enabled() ? 1 : 0;
	[enc setFragmentBytes:&uniforms length:sizeof(uniforms) atIndex:Q1M_BUF_PUSH_CONSTANTS];

	[enc setFragmentTexture:q1m_texture_get_mtl_array(q1m_lightmap_array()) atIndex:Q1M_TEX_LIGHTMAPS];
	[enc setFragmentTexture:q1m_texture_get_mtl(detailtexture) atIndex:Q1M_TEX_DETAIL];
	[enc setFragmentTexture:q1m_texture_get_mtl(underwatertexture) atIndex:Q1M_TEX_CAUSTICS];
	[enc setFragmentTexture:q1m_texture_get_mtl_cube(skybox_cubeMap) atIndex:Q1M_TEX_SKYBOX];
	[enc setFragmentTexture:q1m_texture_get_mtl(solidskytexture) atIndex:Q1M_TEX_SKYDOME_BG];
	[enc setFragmentTexture:q1m_texture_get_mtl(alphaskytexture) atIndex:Q1M_TEX_SKYDOME_CLOUDS];

	id<MTLSamplerState> clampSamp = q1m_world_linear_clamp_sampler(m);
	id<MTLSamplerState> detailSamp = q1m_world_detail_sampler(m);
	if (clampSamp) {
		[enc setFragmentSamplerState:clampSamp atIndex:Q1M_SAMP_LINEAR_CLAMP];
	}
	if (detailSamp) {
		[enc setFragmentSamplerState:detailSamp atIndex:Q1M_SAMP_DETAIL];
	}
}

static void q1m_bind_world_materials(Q1MRuntime *m, id<MTLRenderCommandEncoder> enc, const q1m_brushmodel_drawcall_t *drawcall)
{
	id<MTLTexture> __unsafe_unretained matTex[Q1M_MAX_MATERIAL_SAMPLERS];
	id<MTLSamplerState> matSamp = nil;
	int i;

	for (i = 0; i < Q1M_MAX_MATERIAL_SAMPLERS; ++i) {
		if (i < drawcall->material_samplers && R_TextureReferenceIsValid(drawcall->allocated_samplers[i])) {
			matTex[i] = q1m_texture_get_mtl_array(drawcall->allocated_samplers[i]);
			if (!matSamp) {
				matSamp = q1m_texture_get_sampler(m, drawcall->allocated_samplers[i], NO);
			}
		}
		else {
			matTex[i] = m->fallbackWhiteArrayTex;
		}
	}

	[enc setFragmentTextures:matTex withRange:NSMakeRange(Q1M_TEX_MATERIAL_BASE, Q1M_MAX_MATERIAL_SAMPLERS)];
	if (!matSamp) {
		matSamp = q1m_world_detail_sampler(m);
	}
	if (matSamp) {
		[enc setFragmentSamplerState:matSamp atIndex:Q1M_SAMP_DEFAULT];
	}
}

static void q1m_execute_world_calls(Q1MRuntime *m, id<MTLRenderCommandEncoder> enc,
                                    q1m_brushmodel_drawcall_t *drawcall,
                                    qbool alphablended, qbool polygonOffset,
                                    int begin, int count)
{
	id<MTLBuffer> idxBuf = q1m_buffer_mtl(r_buffer_brushmodel_index_data);
	size_t idxSlotOff = q1m_buffer_slot_offset(r_buffer_brushmodel_index_data);
	r_state_id stateId = q1m_world_state_id(alphablended, polygonOffset);
	const rendering_state_t *st;
	int i;
	int prevAlpha = -1;

	if (!idxBuf || count <= 0) {
		return;
	}

	R_ApplyRenderingState(stateId);
	st = q1m_state_get(stateId);
	q1m_state_apply_to_encoder(m, enc, st);

	for (i = begin; i < begin + count; ++i) {
		const q1m_worldmodel_req_t *req = &drawcall->worldmodel_requests[i];
		int wantAlpha = (alphablended || req->isAlphaTested) ? 1 : 0;

		if (req->count == 0) {
			continue;
		}

		if (wantAlpha != prevAlpha) {
			q1m_pso_key_t key;
			id<MTLRenderPipelineState> pso;
			q1m_world_fill_pso_key(m, alphablended, req->isAlphaTested, &key);
			q1m_state_fill_pso_key(st, &key);
			pso = q1m_pipeline_get_pso(m, &key);
			if (!pso) {
				continue;
			}
			[enc setRenderPipelineState:pso];
			prevAlpha = wantAlpha;
		}

		[enc drawIndexedPrimitives:MTLPrimitiveTypeTriangleStrip
		                indexCount:(NSUInteger)req->count
		                 indexType:MTLIndexTypeUInt32
		               indexBuffer:idxBuf
		         indexBufferOffset:(NSUInteger)(idxSlotOff + (size_t)req->firstIndex * sizeof(uint32_t))
		             instanceCount:(NSUInteger)req->instanceCount
		                baseVertex:(NSInteger)req->baseVertex
		              baseInstance:(NSUInteger)req->baseInstance];

		g_q1m_counters.world_draws++;
		g_q1m_counters.draws++;
		m->drawCalls++;
		m->statsDraws++;
	}
}

static void q1m_draw_world_model_batch(q1m_world_drawcall_type_t type)
{
	Q1MRuntime *m = g_q1m;
	id<MTLRenderCommandEncoder> enc = nil;
	int draw;
	qbool first = true;
	qbool alphablended = (type == q1m_world_alpha);

	if (!m || !s_drawcalls || s_index_count == 0) {
		return;
	}
	if (!q1m_buffer_mtl(r_buffer_brushmodel_vertex_data) ||
	    !q1m_buffer_mtl(r_buffer_brushmodel_index_data) ||
	    !q1m_buffer_mtl(r_buffer_frame_constants) ||
	    !q1m_buffer_mtl(r_buffer_brushmodel_drawcall_data) ||
	    !q1m_buffer_mtl(r_buffer_brushmodel_worldsamplers_ssbo)) {
		return;
	}

	for (draw = 0; draw <= s_current_drawcall; ++draw) {
		q1m_brushmodel_drawcall_t *drawcall = &s_drawcalls[draw];

		if (!drawcall->batch_count || drawcall->type != type) {
			continue;
		}

		if (first) {
			enc = q1m_device_ensure_render_pass(m);
			if (!enc) {
				return;
			}
			q1m_bind_world_common_resources(m, enc);
			first = false;
		}

		q1m_bind_world_materials(m, enc, drawcall);

		if (drawcall->polygonOffsetSplit >= 0 && drawcall->polygonOffsetSplit < drawcall->batch_count) {
			if (drawcall->polygonOffsetSplit > 0) {
				q1m_execute_world_calls(m, enc, drawcall, alphablended, false, 0, drawcall->polygonOffsetSplit);
			}
			q1m_execute_world_calls(m, enc, drawcall, alphablended, true,
				drawcall->polygonOffsetSplit, drawcall->batch_count - drawcall->polygonOffsetSplit);
		}
		else {
			q1m_execute_world_calls(m, enc, drawcall, alphablended, false, 0, drawcall->batch_count);
		}

		frameStats.subdraw_calls += drawcall->batch_count;
		drawcall->batch_count = 0;
		drawcall->material_samplers = 0;
		drawcall->sampler_mappings = 0;
	}
}

void MTL_RenderView(void)
{
	@autoreleasepool {
		q1m_draw_upload_frame_constants();
		R_UploadChangedLightmaps();
		q1m_prepare_world_model_batch();
		q1m_alias_prepare_batches();
		renderer.Prepare3DSprites();

		if (q1m_fb_start_world_normals(g_q1m)) {
			q1m_draw_world_model_batch(q1m_world_opaque);
			q1m_fb_end_world_normals(g_q1m);
			q1m_fb_draw_world_outlines(g_q1m);
		}
		else {
			q1m_draw_world_model_batch(q1m_world_opaque);
		}

		q1m_alias_draw_batches();

		renderer.Draw3DSprites();

		q1m_draw_world_model_batch(q1m_world_alpha);

		q1m_alias_draw_postscene_batches();
		g_q1m_counters.passes++;
	}
}

void MTL_PrepareModelRendering(qbool vid_restart)
{
	@autoreleasepool {
		MTL_BuildCommonTextureArrays(vid_restart);

		if (cls.state != ca_disconnected) {
			R_CreateInstanceVBO();
			R_CreateAliasModelVBO();
			R_BrushModelCreateVBO();
			MTL_CreateBrushModelVAO();
		}
		renderer.ProgramsInitialise();
	}
}
