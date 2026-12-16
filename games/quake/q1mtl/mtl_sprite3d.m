/*
 * mtl_sprite3d.m - Metal 3D sprites, classic & QMB particles, coronas, chat icons, light bubbles, and simple items.
 * Provenance: ported from ezQuake src/glm_sprite3d.c, src/glm_sprite.c, and src/glm_particles.c.
 * License: GPL-2.0-or-later
 */

#include "mtl_local.h"
#include "r_sprite3d.h"
#include "r_sprite3d_internal.h"
#include "particles_classic.h"

extern texture_ref particletexture;
extern texture_ref particletexture_array;
extern int particletexture_array_index;
extern float particletexture_array_xpos_tr;
extern float particletexture_array_ypos_tr;
extern float particletexture_array_max_s;
extern float particletexture_array_max_t;
extern byte *Classic_CreateParticleTexture(int width, int height);
extern r_sprite3d_vert_t glvertices[ABSOLUTE_MAX_PARTICLES * 3];

_Static_assert(sizeof(r_sprite3d_vert_t) == sizeof(Q1M_SpriteVert), "r_sprite3d_vert_t / Q1M_SpriteVert size mismatch");

#define Q1M_SPRITE_VBO_MIN_BYTES (64u * 1024u)

static qbool s_quad_ib_created = false;

static void q1m_sprite_ensure_quad_ib(void)
{
	if (s_quad_ib_created && R_BufferReferenceIsValid(r_buffer_sprite_index_data)) {
		return;
	}
	uint32_t totalIdx = (uint32_t)INDEXES_MAX_QUADS * 5u;
	uint32_t *idx = (uint32_t *)Q_malloc((size_t)totalIdx * sizeof(uint32_t));
	uint32_t pos = 0;
	uint32_t vpos = 0;

	for (uint32_t i = 0; i < (uint32_t)INDEXES_MAX_QUADS; ++i) {
		if (i > 0) {
			idx[pos++] = 0xFFFFFFFFu;
		}
		for (uint32_t j = 0; j < 4u; ++j) {
			idx[pos++] = vpos++;
		}
	}
	buffers.Create(r_buffer_sprite_index_data, buffertype_index, "3dsprite-quad-indexes",
		(int)(pos * sizeof(uint32_t)), idx, bufferusage_reuse_many_frames);
	Q_free(idx);
	s_quad_ib_created = R_BufferReferenceIsValid(r_buffer_sprite_index_data);
}

void q1m_sprite3d_shutdown(void)
{
	@autoreleasepool {
		s_quad_ib_created = false;
	}
}

void q1m_part_flag_textures_for_array(texture_flag_t *texture_flags)
{
	if (texture_flags && R_TextureReferenceIsValid(particletexture)) {
		texture_flags[particletexture.index].flags |= (1 << TEXTURETYPES_SPRITES);
	}
}

void q1m_part_import_textures_for_array(texture_flag_t *texture_flags)
{
	@autoreleasepool {
		if (!texture_flags || !R_TextureReferenceIsValid(particletexture)) {
			return;
		}
		texture_array_ref_t *array_ref = &texture_flags[particletexture.index].array_ref[TEXTURETYPES_SPRITES];
		if (!R_TextureReferenceIsValid(array_ref->ref)) {
			return;
		}

		int width = R_TextureWidth(array_ref->ref);
		int height = R_TextureHeight(array_ref->ref);
		if (width <= 0 || height <= 0) {
			return;
		}

		if (!R_TexturesAreSameSize(array_ref->ref, particletexture)) {
			byte *data = Classic_CreateParticleTexture(width, height);
			q1m_texture_upload_slice_rgba(g_q1m, array_ref->ref, (uint32_t)array_ref->index,
				0u, 0u, (uint32_t)width, (uint32_t)height, data);
			Q_free(data);
		}

		particletexture_array = array_ref->ref;
		particletexture_array_xpos_tr = ((float)width - 1.0f) / (float)width;
		particletexture_array_ypos_tr = ((float)height - 1.0f) / (float)height;
		particletexture_array_max_s = (float)min(width, height) / (float)width;
		particletexture_array_max_t = (float)min(width, height) / (float)height;
		particletexture_array_index = array_ref->index;
	}
}

void MTL_LoadParticleTextures(void)
{
	@autoreleasepool {
		if (!R_TextureReferenceIsValid(particletexture_array)) {
			return;
		}
		int width = R_TextureWidth(particletexture_array);
		int height = R_TextureHeight(particletexture_array);
		if (width <= 0 || height <= 0) {
			return;
		}
		byte *data = Classic_CreateParticleTexture(width, height);
		q1m_texture_upload_slice_rgba(g_q1m, particletexture_array, (uint32_t)particletexture_array_index,
			0u, 0u, (uint32_t)width, (uint32_t)height, data);
		renderer.TextureMipmapGenerate(particletexture_array);
		Q_free(data);
	}
}

void MTL_DrawSimpleItem(model_t *m, int skin, vec3_t origin, float scale_, vec3_t up, vec3_t right)
{
	@autoreleasepool {
		if (!m || skin < 0 || skin >= MAX_SIMPLE_TEXTURES) {
			return;
		}
		texture_ref texture_array = m->simpletexture_array[skin];
		int texture_index = m->simpletexture_indexes[skin];
		float scale_s = m->simpletexture_scalingS[skin];
		float scale_t = m->simpletexture_scalingT[skin];
		r_sprite3d_vert_t *vert;

		vert = R_Sprite3DAddEntrySpecific(SPRITE3D_ENTITIES, 4, texture_array, texture_index);
		if (vert) {
			R_Sprite3DRender(vert, origin, up, right, scale_, -scale_, -scale_, scale_, scale_s, scale_t, texture_index);
		}
	}
}

void MTL_DrawSpriteModel(entity_t *e)
{
	@autoreleasepool {
		vec3_t right, up;
		mspriteframe_t *frame;
		msprite2_t *psprite;
		r_sprite3d_vert_t *vert;

		if (!e || !e->model) {
			return;
		}
		psprite = (msprite2_t *)Mod_Extradata(e->model);
		if (!psprite) {
			return;
		}
		frame = R_GetSpriteFrame(e, psprite);
		if (!frame || !R_TextureReferenceIsValid(frame->gl_arraynum)) {
			return;
		}

		if (psprite->type == SPR_ORIENTED) {
			AngleVectors(e->angles, NULL, right, up);
		}
		else if (psprite->type == SPR_FACING_UPRIGHT) {
			VectorSet(up, 0, 0, 1);
			right[0] = e->origin[1] - r_origin[1];
			right[1] = -(e->origin[0] - r_origin[0]);
			right[2] = 0;
			VectorNormalize(right);
		}
		else if (psprite->type == SPR_VP_PARALLEL_UPRIGHT) {
			VectorSet(up, 0, 0, 1);
			VectorCopy(vright, right);
		}
		else {
			VectorCopy(vup, up);
			VectorCopy(vright, right);
		}

		vert = R_Sprite3DAddEntrySpecific(SPRITE3D_ENTITIES, 4, frame->gl_arraynum, frame->gl_arrayindex);
		if (vert) {
			R_Sprite3DRender(vert, e->origin, up, right, frame->up, frame->down, frame->left, frame->right,
				frame->gl_scalingS, frame->gl_scalingT, frame->gl_arrayindex);
		}
	}
}

void MTL_DrawClassicParticles(int num_particles)
{
	@autoreleasepool {
		r_sprite3d_vert_t *vert;

		if (num_particles <= 0) {
			return;
		}
		if (num_particles > ABSOLUTE_MAX_PARTICLES) {
			num_particles = ABSOLUTE_MAX_PARTICLES;
		}
		R_Sprite3DInitialiseBatch(SPRITE3D_PARTICLES_CLASSIC, r_state_particles_classic,
			particletexture_array, particletexture_array_index, r_primitive_triangles);
		vert = R_Sprite3DAddEntry(SPRITE3D_PARTICLES_CLASSIC, 3 * num_particles);
		if (vert) {
			memcpy(vert, glvertices, (size_t)num_particles * 3u * sizeof(glvertices[0]));
		}
	}
}

void MTL_Prepare3DSprites(void)
{
	@autoreleasepool {
		size_t needed;

		if (!batchCount || !vertexCount) {
			return;
		}
		if (!R_VertexArrayCreated(vao_3dsprites)) {
			R_GenVertexArray(vao_3dsprites);
		}
		q1m_sprite_ensure_quad_ib();

		needed = (size_t)vertexCount * sizeof(verts[0]);
		if (!R_BufferReferenceIsValid(r_buffer_sprite_vertex_data)) {
			size_t initSize = Q1M_SPRITE_VBO_MIN_BYTES;
			while (initSize < needed && initSize < sizeof(verts)) {
				initSize <<= 1;
			}
			if (initSize > sizeof(verts)) {
				initSize = sizeof(verts);
			}
			buffers.Create(r_buffer_sprite_vertex_data, buffertype_vertex, "sprite3d-vbo",
				(int)initSize, NULL, bufferusage_once_per_frame);
		}
		else if (needed > buffers.Size(r_buffer_sprite_vertex_data)) {
			size_t curSize = buffers.Size(r_buffer_sprite_vertex_data);
			size_t newSize = curSize ? curSize : Q1M_SPRITE_VBO_MIN_BYTES;
			while (newSize < needed && newSize < sizeof(verts)) {
				newSize <<= 1;
			}
			if (newSize > sizeof(verts)) {
				newSize = sizeof(verts);
			}
			buffers.EnsureSize(r_buffer_sprite_vertex_data, (int)newSize);
		}

		if (R_BufferReferenceIsValid(r_buffer_sprite_vertex_data)) {
			buffers.Update(r_buffer_sprite_vertex_data, (int)needed, verts);
		}
	}
}

static uint8_t q1m_sprite_fog_mode(const rendering_state_t *st)
{
	if (!st || st->fog.mode != r_fogmode_enabled || !r_refdef2.fog_render) {
		return (uint8_t)Q1M_FOG_NONE;
	}
	switch (r_refdef2.fog_calculation) {
		case fogcalc_exp:
			return (uint8_t)Q1M_FOG_EXP;
		case fogcalc_exp2:
			return (uint8_t)Q1M_FOG_EXP2;
		case fogcalc_linear:
			return (uint8_t)Q1M_FOG_LINEAR;
		default:
			return (uint8_t)Q1M_FOG_NONE;
	}
}

static void q1m_sprite_bind_tex(Q1MRuntime *m, id<MTLRenderCommandEncoder> enc, texture_ref tex)
{
	id<MTLTexture> mtlTex = q1m_texture_get_mtl_array(tex);
	id<MTLSamplerState> samp = q1m_texture_get_sampler(m, tex, NO);

	if (!mtlTex && m) {
		mtlTex = m->fallbackWhiteArrayTex;
	}
	if (mtlTex) {
		[enc setFragmentTexture:mtlTex atIndex:Q1M_TEX_SPRITE_ARRAY];
	}
	if (samp) {
		[enc setFragmentSamplerState:samp atIndex:Q1M_SAMP_DEFAULT];
	}
}

static void q1m_sprite_draw_quad_run(Q1MRuntime *m, id<MTLRenderCommandEncoder> enc,
                                     id<MTLBuffer> quadIB, int firstVert, int quadCount)
{
	int remaining = quadCount;
	int vOff = firstVert;

	while (remaining > 0) {
		int chunk = remaining > INDEXES_MAX_QUADS ? INDEXES_MAX_QUADS : remaining;
		NSUInteger idxCount = (NSUInteger)(chunk * 4 + (chunk - 1));

		[enc drawIndexedPrimitives:MTLPrimitiveTypeTriangleStrip
		                indexCount:idxCount
		                 indexType:MTLIndexTypeUInt32
		               indexBuffer:quadIB
		         indexBufferOffset:0
		             instanceCount:1
		                baseVertex:(NSInteger)vOff
		              baseInstance:0];
		g_q1m_counters.sprite_draws++;
		g_q1m_counters.draws++;
		m->drawCalls++;
		m->statsDraws++;

		remaining -= chunk;
		vOff += chunk * 4;
	}
}

static void q1m_sprite_draw_fan_run(Q1MRuntime *m, id<MTLRenderCommandEncoder> enc,
                                    const gl_sprite3d_batch_t *batch, int start, int end)
{
	int k = start;

	while (k < end) {
		size_t totalIdx = 0;
		int runEnd = k;

		while (runEnd < end) {
			int n = batch->numVertices[runEnd];
			if (n >= 3) {
				size_t add = (size_t)(n - 2) * 3u;
				if ((totalIdx + add) * sizeof(uint32_t) > Q1M_TRANSIENT_VTX_MAX) {
					break;
				}
				totalIdx += add;
			}
			runEnd++;
		}

		if (totalIdx > 0) {
			id<MTLBuffer> idxBuf = nil;
			NSUInteger idxOff = 0;
			uint32_t *dst = (uint32_t *)q1m_alloc_transient_vtx(m, totalIdx * sizeof(uint32_t), &idxBuf, &idxOff);
			if (dst && idxBuf) {
				size_t pos = 0;
				for (int j = k; j < runEnd; ++j) {
					int n = batch->numVertices[j];
					uint32_t base = (uint32_t)batch->firstVertices[j];
					for (int t = 0; t < n - 2; ++t) {
						dst[pos++] = base;
						dst[pos++] = base + (uint32_t)(t + 1);
						dst[pos++] = base + (uint32_t)(t + 2);
					}
				}
				[enc drawIndexedPrimitives:MTLPrimitiveTypeTriangle
				                indexCount:(NSUInteger)pos
				                 indexType:MTLIndexTypeUInt32
				               indexBuffer:idxBuf
				         indexBufferOffset:idxOff];
				g_q1m_counters.sprite_draws++;
				g_q1m_counters.draws++;
				m->drawCalls++;
				m->statsDraws++;
			}
		}
		if (runEnd == k) {
			k++;
		}
		else {
			k = runEnd;
		}
	}
}

static void q1m_sprite_draw_range(Q1MRuntime *m, id<MTLRenderCommandEncoder> enc,
                                  id<MTLBuffer> quadIB, const gl_sprite3d_batch_t *batch,
                                  int start, int end)
{
	if (start >= end) {
		return;
	}

	if (batch->primitive_id == r_primitive_triangle_fan) {
		q1m_sprite_draw_fan_run(m, enc, batch, start, end);
		return;
	}

	if (batch->primitive_id == r_primitive_triangles) {
		int k = start;
		while (k < end) {
			int firstVert = batch->firstVertices[k];
			int totalVerts = batch->numVertices[k];
			int next = k + 1;

			while (next < end && batch->firstVertices[next] == firstVert + totalVerts) {
				totalVerts += batch->numVertices[next];
				next++;
			}
			if (totalVerts >= 3) {
				[enc drawPrimitives:MTLPrimitiveTypeTriangle
				        vertexStart:(NSUInteger)firstVert
				        vertexCount:(NSUInteger)totalVerts];
				g_q1m_counters.sprite_draws++;
				g_q1m_counters.draws++;
				m->drawCalls++;
				m->statsDraws++;
			}
			k = next;
		}
		return;
	}

	if (quadIB && batch->allSameNumber && batch->numVertices[0] == 4 && batch->primitive_id == r_primitive_triangle_strip) {
		int k = start;
		while (k < end) {
			int firstVert = batch->firstVertices[k];
			int runCount = 1;
			while (k + runCount < end && batch->firstVertices[k + runCount] == firstVert + runCount * 4) {
				runCount++;
			}
			q1m_sprite_draw_quad_run(m, enc, quadIB, firstVert, runCount);
			k += runCount;
		}
		return;
	}

	for (int k = start; k < end; ++k) {
		int n = batch->numVertices[k];
		if (n < 3) {
			continue;
		}
		[enc drawPrimitives:MTLPrimitiveTypeTriangleStrip
		        vertexStart:(NSUInteger)batch->firstVertices[k]
		        vertexCount:(NSUInteger)n];
		g_q1m_counters.sprite_draws++;
		g_q1m_counters.draws++;
		m->drawCalls++;
		m->statsDraws++;
	}
}

void MTL_Draw3DSprites(void)
{
	@autoreleasepool {
		Q1MRuntime *m = g_q1m;
		id<MTLBuffer> vtxBuf;
		id<MTLBuffer> fcBuf;
		id<MTLBuffer> quadIB;
		id<MTLRenderCommandEncoder> enc;
		unsigned int i;

		if (!batchCount || !vertexCount || (batchCount == 1 && !batches[0].count)) {
			return;
		}

		vtxBuf = q1m_buffer_mtl(r_buffer_sprite_vertex_data);
		fcBuf = q1m_buffer_mtl(r_buffer_frame_constants);
		quadIB = q1m_buffer_mtl(r_buffer_sprite_index_data);
		if (!m || !vtxBuf || !fcBuf) {
			R_Sprite3DClearBatches();
			return;
		}

		enc = q1m_device_ensure_render_pass(m);
		if (!enc) {
			R_Sprite3DClearBatches();
			return;
		}

		[enc setVertexBuffer:vtxBuf offset:q1m_buffer_slot_offset(r_buffer_sprite_vertex_data) atIndex:Q1M_BUF_VERTEX];
		[enc setVertexBuffer:fcBuf offset:q1m_buffer_slot_offset(r_buffer_frame_constants) atIndex:Q1M_BUF_FRAME_CONSTANTS];
		[enc setFragmentBuffer:fcBuf offset:q1m_buffer_slot_offset(r_buffer_frame_constants) atIndex:Q1M_BUF_FRAME_CONSTANTS];

		for (i = 0; i < batchCount; ++i) {
			gl_sprite3d_batch_t *batch = &batches[i];
			const rendering_state_t *st;
			q1m_pso_key_t key;
			id<MTLRenderPipelineState> pso;
			qbool alpha_test;

			if (!batch->count) {
				continue;
			}

			alpha_test = (batch->id == SPRITE3D_ENTITIES);
			R_ApplyRenderingState(batch->rendering_state);
			st = q1m_state_get(batch->rendering_state);
			q1m_state_apply_to_encoder(m, enc, st);

			memset(&key, 0, sizeof(key));
			key.program = (uint8_t)Q1M_PROG_SPRITE;
			q1m_fb_fill_pso_target(m, &key);
			key.color1Format = (uint32_t)MTLPixelFormatInvalid;
			key.fcAlphaTest = alpha_test ? 1u : 0u;
			key.fcFogMode = q1m_sprite_fog_mode(st);
			q1m_state_fill_pso_key(st, &key);

			pso = q1m_pipeline_get_pso(m, &key);
			if (!pso) {
				batch->count = 0;
				continue;
			}
			[enc setRenderPipelineState:pso];

			if (R_TextureReferenceIsValid(batch->texture)) {
				q1m_sprite_bind_tex(m, enc, batch->texture);
				q1m_sprite_draw_range(m, enc, quadIB, batch, 0, (int)batch->count);
			}
			else if (!R_TextureReferenceIsValid(batch->textures[0])) {
				batch->texture = particletexture_array;
				q1m_sprite_bind_tex(m, enc, batch->texture);
				q1m_sprite_draw_range(m, enc, quadIB, batch, 0, (int)batch->count);
			}
			else {
				int start = 0;
				int end = 1;
				q1m_sprite_bind_tex(m, enc, batch->textures[0]);
				while (end < (int)batch->count) {
					if (!R_TextureReferenceEqual(batch->textures[start], batch->textures[end])) {
						q1m_sprite_draw_range(m, enc, quadIB, batch, start, end);
						q1m_sprite_bind_tex(m, enc, batch->textures[end]);
						start = end;
					}
					end++;
				}
				q1m_sprite_draw_range(m, enc, quadIB, batch, start, end);
			}

			batch->count = 0;
		}

		R_Sprite3DClearBatches();
	}
}
