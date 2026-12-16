/*
 * mtl_aliasmodel.m - Metal MDL/MD3 alias model rendering (batched AliasModel ring, shells, outlines, viewmodel).
 * Provenance: ported from ezQuake src/glm_aliasmodel.c.
 * License: GPL-2.0-or-later
 */

#include "mtl_local.h"
#include "r_brushmodel.h"
#include "rulesets.h"

extern cvar_t gl_outline_use_player_color;
extern cvar_t gl_outline_color_model;
extern cvar_t gl_outline_color_team;
extern cvar_t gl_outline_color_enemy;
extern cvar_t gl_smoothmodels;
extern cvar_t r_lerpmuzzlehack;
extern cvar_t gl_spec_xray;

#define Q1M_MAX_ALIASMODEL_DRAWCALLS 512

typedef enum {
	q1m_alias_draw_std = 0,
	q1m_alias_draw_alpha,
	q1m_alias_draw_outlines,
	q1m_alias_draw_outlines_spec,
	q1m_alias_draw_shells,
	q1m_alias_draw_postscene,
	q1m_alias_draw_postscene_additive,
	q1m_alias_draw_postscene_shells,
	q1m_alias_draw_max
} q1m_alias_draw_type_t;

typedef struct {
	uint32_t count;
	uint32_t first;
	uint32_t baseInstance;
} q1m_alias_cmd_t;

typedef struct {
	q1m_alias_cmd_t cmds[Q1M_MAX_ALIASMODEL_DRAWCALLS];
	int             total_cmds;
	texture_ref     bound_textures[Q1M_MAX_ALIASMODEL_DRAWCALLS][Q1M_MAX_MATERIAL_SAMPLERS];
	int             num_textures[Q1M_MAX_ALIASMODEL_DRAWCALLS];
	int             cmd_start[Q1M_MAX_ALIASMODEL_DRAWCALLS];
	int             cmd_count[Q1M_MAX_ALIASMODEL_DRAWCALLS];
	int             num_calls;
	int             current_call;
} q1m_alias_instructions_t;

static q1m_alias_instructions_t s_instructions[q1m_alias_draw_max];
static Q1M_AliasModel           s_models[Q1M_MAX_ALIASMODEL_DRAWCALLS];
static int                      s_alias_draw_count = 0;

static uint8_t q1m_alias_fog_mode(void)
{
	if (!r_refdef2.fog_render) {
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

void q1m_alias_fill_pso_key(Q1MRuntime *m, int mode, q1m_pso_key_t *key)
{
	memset(key, 0, sizeof(*key));
	key->program = (uint8_t)Q1M_PROG_ALIAS;
	q1m_fb_fill_pso_target(m, key);
	key->color1Format = (uint32_t)MTLPixelFormatInvalid;
	key->fcReversedDepth = glConfig.reversed_depth ? 1u : 0u;
	key->fcAliasMode = (uint8_t)mode;
	key->fcFogMode = q1m_alias_fog_mode();
	key->fcAliasMuzzle = r_lerpmuzzlehack.integer ? 1u : 0u;
	if (mode == Q1M_ALIAS_MODE_NORMAL) {
		key->fcCaustics = r_refdef2.drawCaustics ? 1u : 0u;
		key->fcAliasFlat = gl_smoothmodels.integer ? 0u : 1u;
	}
}

static void q1m_alias_fill_uniforms(Q1M_AliasUniforms *u)
{
	const byte *cm = gl_outline_color_model.color;
	const byte *ce = gl_outline_color_enemy.string[0] ? gl_outline_color_enemy.color : cm;
	const byte *ct = gl_outline_color_team.string[0] ? gl_outline_color_team.color : cm;

	memset(u, 0, sizeof(*u));
	u->outline_color.x = (float)cm[0] / 255.0f;
	u->outline_color.y = (float)cm[1] / 255.0f;
	u->outline_color.z = (float)cm[2] / 255.0f;
	u->outline_scale = RuleSets_ModelOutlineScale();
	u->outline_color_team.x = (float)ct[0] / 255.0f;
	u->outline_color_team.y = (float)ct[1] / 255.0f;
	u->outline_color_team.z = (float)ct[2] / 255.0f;
	u->outline_use_player_color = gl_outline_use_player_color.integer;
	u->outline_color_enemy.x = (float)ce[0] / 255.0f;
	u->outline_color_enemy.y = (float)ce[1] / 255.0f;
	u->outline_color_enemy.z = (float)ce[2] / 255.0f;
}

static id<MTLSamplerState> q1m_alias_detail_sampler(Q1MRuntime *m)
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

static qbool q1m_alias_next_call(q1m_alias_instructions_t *instr)
{
	if (instr->num_calls >= Q1M_MAX_ALIASMODEL_DRAWCALLS) {
		return false;
	}
	instr->current_call = instr->num_calls;
	instr->num_calls++;
	instr->num_textures[instr->current_call] = 0;
	instr->cmd_start[instr->current_call] = instr->total_cmds;
	instr->cmd_count[instr->current_call] = 0;
	return true;
}

static int q1m_alias_assign_sampler(q1m_alias_instructions_t *instr, texture_ref texture)
{
	int i;
	texture_ref *allocated;

	if (!R_TextureReferenceIsValid(texture)) {
		return 0;
	}
	if (instr->current_call >= Q1M_MAX_ALIASMODEL_DRAWCALLS) {
		return -1;
	}
	allocated = instr->bound_textures[instr->current_call];
	for (i = 0; i < instr->num_textures[instr->current_call]; ++i) {
		if (R_TextureReferenceEqual(texture, allocated[i])) {
			return i;
		}
	}
	if (instr->num_textures[instr->current_call] < Q1M_MAX_MATERIAL_SAMPLERS) {
		allocated[instr->num_textures[instr->current_call]] = texture;
		return instr->num_textures[instr->current_call]++;
	}
	return -1;
}

static void q1m_alias_queue_cmd(q1m_alias_draw_type_t type, int vbo_start, int vbo_count, int instance)
{
	q1m_alias_instructions_t *instr = &s_instructions[type];
	q1m_alias_cmd_t *cmd;

	if (!instr->num_calls && !q1m_alias_next_call(instr)) {
		return;
	}
	if (instr->total_cmds >= Q1M_MAX_ALIASMODEL_DRAWCALLS) {
		return;
	}
	cmd = &instr->cmds[instr->total_cmds++];
	cmd->count = (uint32_t)vbo_count;
	cmd->first = (uint32_t)vbo_start;
	cmd->baseInstance = (uint32_t)instance;
	instr->cmd_count[instr->current_call]++;
}

static void q1m_alias_queue_draw(entity_t *ent, model_t *model, const float *color,
                                 int vbo_start, int vbo_count, texture_ref texture,
                                 int effects, float lerpFraction, qbool outline, int render_effects)
{
	qbool shell = (effects & (EF_RED | EF_BLUE | EF_GREEN)) && R_TextureReferenceIsValid(shelltexture) && Ruleset_AllowPowerupShell(model);
	q1m_alias_draw_type_t type = q1m_alias_draw_std;
	q1m_alias_draw_type_t shelltype = q1m_alias_draw_shells;
	q1m_alias_instructions_t *instr;
	Q1M_AliasModel *uniform;
	int textureSampler;

	if (vbo_count <= 0 || vbo_start < 0) {
		return;
	}
	if (render_effects & RF_ADDITIVEBLEND) {
		type = q1m_alias_draw_postscene_additive;
		shell = false;
		outline = false;
	}
	else if ((render_effects & RF_WEAPONMODEL) && color[3] < 1.0f) {
		type = q1m_alias_draw_postscene;
		shelltype = q1m_alias_draw_postscene_shells;
		outline = false;
	}
	else if (color[3] < 1.0f) {
		type = q1m_alias_draw_alpha;
		outline = false;
	}

	if (s_alias_draw_count >= Q1M_MAX_ALIASMODEL_DRAWCALLS) {
		return;
	}

	instr = &s_instructions[type];
	if (!instr->num_calls && !q1m_alias_next_call(instr)) {
		return;
	}

	textureSampler = q1m_alias_assign_sampler(instr, texture);
	if (textureSampler < 0) {
		if (!q1m_alias_next_call(instr)) {
			return;
		}
		textureSampler = q1m_alias_assign_sampler(instr, texture);
		if (textureSampler < 0) {
			return;
		}
	}

	uniform = &s_models[s_alias_draw_count];
	memset(uniform, 0, sizeof(*uniform));
	R_GetModelviewMatrix(uniform->modelView.m);
	uniform->flags =
		((effects & EF_RED) ? Q1M_AMF_SHELLMODEL_RED : 0) |
		((effects & EF_GREEN) ? Q1M_AMF_SHELLMODEL_GREEN : 0) |
		((effects & EF_BLUE) ? Q1M_AMF_SHELLMODEL_BLUE : 0) |
		(R_TextureReferenceIsValid(texture) ? Q1M_AMF_TEXTURE_MATERIAL : 0) |
		((render_effects & RF_CAUSTICS) ? Q1M_AMF_CAUSTICS : 0) |
		((render_effects & RF_WEAPONMODEL) ? Q1M_AMF_WEAPONMODEL : 0) |
		((ent->scoreboard != NULL && ent->scoreboard->teammate) ? Q1M_AMF_TEAMMATE : 0) |
		((ent->renderfx & RF_BEHINDWALL) ? Q1M_AMF_BEHINDWALL : 0) |
		((ent->renderfx & RF_PLAYERMODEL) ? Q1M_AMF_PLAYERMODEL : 0) |
		((ent->renderfx & RF_VWEPMODEL) ? Q1M_AMF_VWEPMODEL : 0);
	uniform->yaw_angle_rad = (float)(ent->angles[YAW] * M_PI / 180.0);
	uniform->shadelight = ent->shadelight;
	uniform->ambientlight = ent->ambientlight;
	uniform->lerpFraction = lerpFraction;
	uniform->color.x = color[0];
	uniform->color.y = color[1];
	uniform->color.z = color[2];
	uniform->color.w = color[3];
	uniform->materialTextureMapping = textureSampler;
	uniform->minLumaMix = 1.0f - (ent->full_light ? (float)bound(0, gl_fb_models.integer, 1) : 0.0f);
	uniform->outlineNormalScale = ent->outlineScale;

	if (ent->scoreboard != NULL) {
		int tc = 16 * bound(0, ent->scoreboard->topcolor, 13) + 8;
		int bc = 16 * bound(0, ent->scoreboard->bottomcolor, 13) + 8;
		uniform->topcolor.x = (float)host_basepal[tc * 3 + 0] / 256.0f;
		uniform->topcolor.y = (float)host_basepal[tc * 3 + 1] / 256.0f;
		uniform->topcolor.z = (float)host_basepal[tc * 3 + 2] / 256.0f;
		uniform->topcolor.w = 1.0f;
		uniform->bottomcolor.x = (float)host_basepal[bc * 3 + 0] / 256.0f;
		uniform->bottomcolor.y = (float)host_basepal[bc * 3 + 1] / 256.0f;
		uniform->bottomcolor.z = (float)host_basepal[bc * 3 + 2] / 256.0f;
		uniform->bottomcolor.w = 1.0f;
	}

	q1m_alias_queue_cmd(type, vbo_start, vbo_count, s_alias_draw_count);
	if (outline) {
		q1m_alias_queue_cmd(q1m_alias_draw_outlines, vbo_start, vbo_count, s_alias_draw_count);
	}
	if (shell) {
		q1m_alias_queue_cmd(shelltype, vbo_start, vbo_count, s_alias_draw_count);
	}
	if ((render_effects & RF_PLAYERMODEL) && (render_effects & RF_BEHINDWALL) &&
	    (cls.demoplayback || cls.mvdplayback) && gl_spec_xray.value) {
		q1m_alias_queue_cmd(q1m_alias_draw_outlines_spec, vbo_start, vbo_count, s_alias_draw_count);
	}

	s_alias_draw_count++;
}

void q1m_alias_draw_model_frame(entity_t *ent, model_t *model, int poseVertIndex, int poseVertIndex2,
                                int vertsPerPose, texture_ref texture, qbool outline,
                                int effects, int render_effects, float lerp_fraction)
{
	@autoreleasepool {
		float color[4];
		qbool invalidate_texture = false;

		if (!ent || !model || vertsPerPose <= 0) {
			return;
		}
		if (lerp_fraction == 1.0f) {
			poseVertIndex = poseVertIndex2;
			lerp_fraction = 0.0f;
		}

		R_AliasModelColor(ent, color, &invalidate_texture);
		if (invalidate_texture) {
			R_TextureReferenceInvalidate(texture);
		}
		if (r_refdef2.drawCaustics && R_PointIsUnderwater(ent->origin)) {
			render_effects |= RF_CAUSTICS;
		}

		q1m_alias_queue_draw(ent, model, color, poseVertIndex, vertsPerPose,
			texture, effects, lerp_fraction, outline, render_effects);
	}
}

void MTL_DrawAliasFrame(entity_t *ent, model_t *model, int pose1, int pose2,
                        texture_ref texture, texture_ref fb_texture,
                        qbool outline, int effects, int render_effects, float lerpfrac)
{
	@autoreleasepool {
		aliashdr_t *paliashdr;
		int vertIndex;
		int nextVertIndex;

		(void)fb_texture;
		if (!ent || !model) {
			return;
		}
		paliashdr = (aliashdr_t *)Mod_Extradata(model);
		if (!paliashdr || paliashdr->vertsPerPose <= 0) {
			return;
		}
		vertIndex = model->vbo_start + pose1 * paliashdr->vertsPerPose;
		nextVertIndex = model->vbo_start + pose2 * paliashdr->vertsPerPose;
		q1m_alias_draw_model_frame(ent, model, vertIndex, nextVertIndex, paliashdr->vertsPerPose,
			texture, outline, effects, render_effects, lerpfrac);
	}
}

void MTL_InitialiseAliasModelBatches(void)
{
	int i;

	s_alias_draw_count = 0;
	for (i = 0; i < q1m_alias_draw_max; ++i) {
		s_instructions[i].total_cmds = 0;
		s_instructions[i].num_calls = 0;
		s_instructions[i].current_call = 0;
	}
}

void MTL_CreateAliasModelVAO(void)
{
	@autoreleasepool {
		R_GenVertexArray(vao_aliasmodel);
	}
}

void q1m_alias_shutdown(void)
{
	@autoreleasepool {
		s_alias_draw_count = 0;
		memset(s_instructions, 0, sizeof(s_instructions));
	}
}

void q1m_alias_prepare_batches(void)
{
	@autoreleasepool {
		if (s_alias_draw_count <= 0) {
			return;
		}
		if (!R_BufferReferenceIsValid(r_buffer_aliasmodel_model_data)) {
			buffers.Create(r_buffer_aliasmodel_model_data, buffertype_storage, "alias-data",
				(int)sizeof(s_models), NULL, bufferusage_once_per_frame);
		}
		buffers.Update(r_buffer_aliasmodel_model_data,
			(int)(sizeof(s_models[0]) * (size_t)s_alias_draw_count), s_models);
	}
}

static void q1m_alias_bind_materials(Q1MRuntime *m, id<MTLRenderCommandEncoder> enc,
                                     const texture_ref *textures, int numTextures)
{
	id<MTLTexture> __unsafe_unretained matTex[Q1M_MAX_MATERIAL_SAMPLERS];
	id<MTLSamplerState> matSamp = nil;
	int i;

	for (i = 0; i < Q1M_MAX_MATERIAL_SAMPLERS; ++i) {
		if (textures && i < numTextures && R_TextureReferenceIsValid(textures[i])) {
			matTex[i] = q1m_texture_get_mtl(textures[i]);
			if (!matSamp) {
				matSamp = q1m_texture_get_sampler(m, textures[i], NO);
			}
		}
		else {
			matTex[i] = m->fallbackWhiteTex;
		}
	}

	[enc setFragmentTextures:matTex withRange:NSMakeRange(Q1M_TEX_MATERIAL_BASE, Q1M_MAX_MATERIAL_SAMPLERS)];
	if (!matSamp) {
		matSamp = q1m_alias_detail_sampler(m);
	}
	if (matSamp) {
		[enc setFragmentSamplerState:matSamp atIndex:Q1M_SAMP_DEFAULT];
	}
}

static void q1m_alias_emit_cmds(Q1MRuntime *m, id<MTLRenderCommandEncoder> enc,
                                const q1m_alias_instructions_t *instr, int callIndex)
{
	int start = instr->cmd_start[callIndex];
	int count = instr->cmd_count[callIndex];
	int c;

	for (c = start; c < start + count; ++c) {
		const q1m_alias_cmd_t *cmd = &instr->cmds[c];
		if (cmd->count == 0) {
			continue;
		}
		int first = c;
		while (c + 1 < start + count) {
			const q1m_alias_cmd_t *next = &instr->cmds[c + 1];
			if (next->first != cmd->first || next->count != cmd->count ||
			    next->baseInstance != cmd->baseInstance + (uint32_t)(c + 1 - first)) {
				break;
			}
			++c;
		}
		NSUInteger instances = (NSUInteger)(c - first + 1);
		[enc drawPrimitives:MTLPrimitiveTypeTriangle
		        vertexStart:(NSUInteger)cmd->first
		        vertexCount:(NSUInteger)cmd->count
		      instanceCount:instances
		       baseInstance:(NSUInteger)cmd->baseInstance];
		g_q1m_counters.alias_draws++;
		g_q1m_counters.alias_instances += instances;
		g_q1m_counters.draws++;
		m->drawCalls++;
		m->statsDraws++;
	}
}

static void q1m_alias_render_type(Q1MRuntime *m, id<MTLRenderCommandEncoder> enc,
                                  const Q1M_AliasUniforms *uniforms, q1m_alias_draw_type_t type)
{
	q1m_alias_instructions_t *instr = &s_instructions[type];
	qbool translucent = (type != q1m_alias_draw_std && type != q1m_alias_draw_postscene_additive);
	qbool additive = (type == q1m_alias_draw_postscene_additive);
	qbool shells = (type == q1m_alias_draw_shells || type == q1m_alias_draw_postscene_shells);
	int mode = shells ? Q1M_ALIAS_MODE_SHELLS : Q1M_ALIAS_MODE_NORMAL;
	int i;

	if (instr->num_calls > 0) {
		r_state_id stateId = additive
			? r_state_aliasmodel_additive_batch
			: (translucent ? r_state_aliasmodel_translucent_batch : r_state_aliasmodel_opaque_batch);
		const rendering_state_t *st;
		q1m_pso_key_t key;
		id<MTLRenderPipelineState> pso;

		if (type == q1m_alias_draw_postscene) {
			const rendering_state_t *zst = q1m_state_get(r_state_aliasmodel_translucent_batch_zpass);
			R_ApplyRenderingState(r_state_aliasmodel_translucent_batch_zpass);
			q1m_state_apply_to_encoder(m, enc, zst);
			q1m_alias_fill_pso_key(m, Q1M_ALIAS_MODE_NORMAL, &key);
			q1m_state_fill_pso_key(zst, &key);
			pso = q1m_pipeline_get_pso(m, &key);
			if (pso) {
				[enc setRenderPipelineState:pso];
				q1m_alias_bind_materials(m, enc, NULL, 0);
				for (i = 0; i < instr->num_calls; ++i) {
					q1m_alias_emit_cmds(m, enc, instr, i);
				}
			}
		}

		R_ApplyRenderingState(stateId);
		st = q1m_state_get(stateId);
		q1m_state_apply_to_encoder(m, enc, st);
		q1m_alias_fill_pso_key(m, mode, &key);
		q1m_state_fill_pso_key(st, &key);
		pso = q1m_pipeline_get_pso(m, &key);
		if (pso) {
			[enc setRenderPipelineState:pso];
			if (shells) {
				texture_ref shellRefs[1] = { shelltexture };
				q1m_alias_bind_materials(m, enc, shellRefs, 1);
			}
			for (i = 0; i < instr->num_calls; ++i) {
				if (!shells) {
					q1m_alias_bind_materials(m, enc, instr->bound_textures[i], instr->num_textures[i]);
				}
				q1m_alias_emit_cmds(m, enc, instr, i);
			}
		}
	}

	if (type == q1m_alias_draw_std && s_instructions[q1m_alias_draw_outlines_spec].num_calls > 0) {
		q1m_alias_instructions_t *specInstr = &s_instructions[q1m_alias_draw_outlines_spec];
		const rendering_state_t *st = q1m_state_get(r_state_aliasmodel_outline_spec);
		q1m_pso_key_t key;
		id<MTLRenderPipelineState> pso;

		R_ApplyRenderingState(r_state_aliasmodel_outline_spec);
		q1m_state_apply_to_encoder(m, enc, st);
		q1m_alias_fill_pso_key(m, Q1M_ALIAS_MODE_OUTLINES_SPEC, &key);
		q1m_state_fill_pso_key(st, &key);
		pso = q1m_pipeline_get_pso(m, &key);
		if (pso) {
			[enc setRenderPipelineState:pso];
			[enc setVertexBytes:uniforms length:sizeof(*uniforms) atIndex:Q1M_BUF_PUSH_CONSTANTS];
			[enc setFragmentBytes:uniforms length:sizeof(*uniforms) atIndex:Q1M_BUF_PUSH_CONSTANTS];
			q1m_alias_bind_materials(m, enc, NULL, 0);
			for (i = 0; i < specInstr->num_calls; ++i) {
				q1m_alias_emit_cmds(m, enc, specInstr, i);
			}
		}
	}

	if (type == q1m_alias_draw_std && s_instructions[q1m_alias_draw_outlines].num_calls > 0) {
		q1m_alias_instructions_t *outInstr = &s_instructions[q1m_alias_draw_outlines];
		const rendering_state_t *st = q1m_state_get(r_state_aliasmodel_outline);
		q1m_pso_key_t key;
		id<MTLRenderPipelineState> pso;

		R_ApplyRenderingState(r_state_aliasmodel_outline);
		q1m_state_apply_to_encoder(m, enc, st);
		q1m_alias_fill_pso_key(m, Q1M_ALIAS_MODE_OUTLINES, &key);
		q1m_state_fill_pso_key(st, &key);
		pso = q1m_pipeline_get_pso(m, &key);
		if (pso) {
			[enc setRenderPipelineState:pso];
			[enc setVertexBytes:uniforms length:sizeof(*uniforms) atIndex:Q1M_BUF_PUSH_CONSTANTS];
			[enc setFragmentBytes:uniforms length:sizeof(*uniforms) atIndex:Q1M_BUF_PUSH_CONSTANTS];
			q1m_alias_bind_materials(m, enc, NULL, 0);
			for (i = 0; i < outInstr->num_calls; ++i) {
				q1m_alias_emit_cmds(m, enc, outInstr, i);
			}
		}
	}
}

static id<MTLRenderCommandEncoder> q1m_alias_begin_pass(Q1MRuntime *m, Q1M_AliasUniforms *uniforms)
{
	id<MTLBuffer> vtxBuf = q1m_buffer_mtl(r_buffer_aliasmodel_vertex_data);
	id<MTLBuffer> fcBuf = q1m_buffer_mtl(r_buffer_frame_constants);
	id<MTLBuffer> modelsBuf = q1m_buffer_mtl(r_buffer_aliasmodel_model_data);
	id<MTLRenderCommandEncoder> enc;
	id<MTLSamplerState> detailSamp;

	if (!m || !vtxBuf || !fcBuf || !modelsBuf) {
		return nil;
	}
	enc = q1m_device_ensure_render_pass(m);
	if (!enc) {
		return nil;
	}

	q1m_alias_fill_uniforms(uniforms);
	[enc setVertexBuffer:vtxBuf offset:0 atIndex:Q1M_BUF_VERTEX];
	[enc setVertexBuffer:fcBuf offset:q1m_buffer_slot_offset(r_buffer_frame_constants) atIndex:Q1M_BUF_FRAME_CONSTANTS];
	[enc setVertexBuffer:modelsBuf offset:q1m_buffer_slot_offset(r_buffer_aliasmodel_model_data) atIndex:Q1M_BUF_ALIAS_MODELS];
	[enc setVertexBytes:uniforms length:sizeof(*uniforms) atIndex:Q1M_BUF_PUSH_CONSTANTS];

	[enc setFragmentBuffer:fcBuf offset:q1m_buffer_slot_offset(r_buffer_frame_constants) atIndex:Q1M_BUF_FRAME_CONSTANTS];
	[enc setFragmentBytes:uniforms length:sizeof(*uniforms) atIndex:Q1M_BUF_PUSH_CONSTANTS];
	[enc setFragmentTexture:q1m_texture_get_mtl(underwatertexture) atIndex:Q1M_TEX_CAUSTICS];
	detailSamp = q1m_alias_detail_sampler(m);
	if (detailSamp) {
		[enc setFragmentSamplerState:detailSamp atIndex:Q1M_SAMP_DETAIL];
	}
	return enc;
}

void q1m_alias_draw_batches(void)
{
	@autoreleasepool {
		Q1MRuntime *m = g_q1m;
		Q1M_AliasUniforms uniforms;
		id<MTLRenderCommandEncoder> enc;

		if (s_alias_draw_count <= 0) {
			return;
		}
		if (s_instructions[q1m_alias_draw_std].num_calls == 0 &&
		    s_instructions[q1m_alias_draw_alpha].num_calls == 0 &&
		    s_instructions[q1m_alias_draw_shells].num_calls == 0 &&
		    s_instructions[q1m_alias_draw_outlines].num_calls == 0 &&
		    s_instructions[q1m_alias_draw_outlines_spec].num_calls == 0) {
			return;
		}

		enc = q1m_alias_begin_pass(m, &uniforms);
		if (!enc) {
			return;
		}
		q1m_alias_render_type(m, enc, &uniforms, q1m_alias_draw_std);
		q1m_alias_render_type(m, enc, &uniforms, q1m_alias_draw_alpha);
		q1m_alias_render_type(m, enc, &uniforms, q1m_alias_draw_shells);
	}
}

void q1m_alias_draw_postscene_batches(void)
{
	@autoreleasepool {
		Q1MRuntime *m = g_q1m;
		Q1M_AliasUniforms uniforms;
		id<MTLRenderCommandEncoder> enc;

		if (s_alias_draw_count <= 0) {
			return;
		}
		if (s_instructions[q1m_alias_draw_postscene].num_calls == 0 &&
		    s_instructions[q1m_alias_draw_postscene_additive].num_calls == 0 &&
		    s_instructions[q1m_alias_draw_postscene_shells].num_calls == 0) {
			return;
		}

		enc = q1m_alias_begin_pass(m, &uniforms);
		if (!enc) {
			return;
		}
		q1m_alias_render_type(m, enc, &uniforms, q1m_alias_draw_postscene);
		q1m_alias_render_type(m, enc, &uniforms, q1m_alias_draw_postscene_additive);
		q1m_alias_render_type(m, enc, &uniforms, q1m_alias_draw_postscene_shells);
	}
}
