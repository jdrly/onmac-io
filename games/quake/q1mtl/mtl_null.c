/*
 * mtl_null.c - Linux recording null backend for q1mtl (RENDERER_OPTION_METAL).
 * License: GPL-2.0-or-later
 */

#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include <SDL.h>

#include "quakedef.h"
#include "keys.h"
#include "gl_model.h"
#include "gl_local.h"
#include "gl_framebuffer.h"
#include "glm_draw.h"
#include "r_aliasmodel.h"
#include "r_aliasmodel_md3.h"
#include "r_brushmodel.h"
#include "r_brushmodel_sky.h"
#include "r_buffers.h"
#include "r_chaticons.h"
#include "r_lightmaps.h"
#include "r_lightmaps_internal.h"
#include "r_lighting.h"
#include "r_local.h"
#include "r_matrix.h"
#include "r_renderer.h"
#include "r_sprite3d.h"
#include "r_sprite3d_internal.h"
#include "r_state.h"
#include "r_texture.h"
#include "r_texture_internal.h"
#include "r_trace.h"
#include "r_vao.h"
#include "particles_classic.h"
#include "rulesets.h"
#include "glm_texture_arrays.h"
#include "tr_types.h"
#include "q1mtl_shared.h"

extern void Atlas_SolidTextureCoordinates(texture_ref *ref, float *s, float *t);
extern void R_InitialiseStates(void);
extern float overall_alpha;
extern float cachedMatrix[16];
extern cvar_t r_smoothtext, r_smoothcrosshair, r_smoothimages, r_smoothalphahack;
extern cvar_t gl_alphafont;
extern cvar_t gl_lumatextures, gl_textureless, gl_fb_bmodels, r_fastturb;
extern cvar_t gl_smoothmodels, r_lerpmuzzlehack, gl_spec_xray;
extern cvar_t vid_framebuffer, vid_framebuffer_hdr, vid_framebuffer_hdr_tonemap;
extern cvar_t vid_framebuffer_smooth, vid_framebuffer_sshotmode;
extern cvar_t vid_framebuffer_multisample, vid_framebuffer_fxaa, vid_software_palette;
extern cvar_t gl_outline, gl_hwblend;
extern float  vid_gamma;
extern texture_ref skybox_cubeMap, solidskytexture, alphaskytexture;
extern texture_ref particletexture;
extern int particletexture_array_index;
extern float particletexture_array_xpos_tr;
extern float particletexture_array_ypos_tr;
extern float particletexture_array_max_s;
extern float particletexture_array_max_t;
extern byte *Classic_CreateParticleTexture(int width, int height);
extern r_sprite3d_vert_t glvertices[ABSOLUTE_MAX_PARTICLES * 3];
extern msurface_t *waterchain;

cvar_t r_lightmap = { .name = "r_lightmap", .string = "0" };

_Static_assert(sizeof(vbo_world_vert_t) == sizeof(Q1M_WorldVert), "vbo_world_vert_t / Q1M_WorldVert size mismatch");
_Static_assert(sizeof(vbo_model_vert_t) == sizeof(Q1M_AliasModelVert), "vbo_model_vert_t / Q1M_AliasModelVert size mismatch");
_Static_assert(sizeof(r_sprite3d_vert_t) == sizeof(Q1M_SpriteVert), "r_sprite3d_vert_t / Q1M_SpriteVert size mismatch");

#define Q1M_NULL_SLOTS               3u
#define Q1M_NULL_MAX_PSOS            2048u
#define Q1M_NULL_DRAWCALL_INC        8
#define Q1M_NULL_MAX_ALIAS_CALLS     512
#define Q1M_NULL_SPRITE_VBO_MIN_BYTES (64u * 1024u)
#define Q1M_HUD_SMOOTHTEXT       1
#define Q1M_HUD_SMOOTHCROSSHAIR  2
#define Q1M_HUD_SMOOTHIMAGES     4
#define Q1M_HUD_ALPHAHACK        8
#define Q1M_HUD_SMOOTHEVERYTHING (Q1M_HUD_SMOOTHTEXT | Q1M_HUD_SMOOTHCROSSHAIR | Q1M_HUD_SMOOTHIMAGES)

typedef struct {
	qbool         valid;
	qbool         is_ring;
	buffertype_t  type;
	bufferusage_t usage;
	size_t        slot_size;
	size_t        alloc_size;
	uint64_t      last_write_frame[Q1M_NULL_SLOTS];
	qbool         slot_updated[Q1M_NULL_SLOTS];
} q1m_null_buffer_t;

typedef struct {
	uint8_t prog;
	uint8_t state_id;
	uint8_t mixed_sampling;
	uint8_t premult_hack;
	uint8_t alpha_test;
	uint8_t sky_mode;
	uint8_t fog_mode;
	uint8_t feature_bits;
	uint8_t target_bits;
	uint8_t post_fxaa;
} q1m_null_pso_key_t;

typedef struct {
	uint64_t frames;
	uint64_t draws;
	uint64_t hud_draws;
	uint64_t console_draws;
	uint64_t menu_draws;
	uint64_t world_draws;
	uint64_t world_outline_draws;
	uint64_t sky_draws;
	uint64_t turb_draws;
	uint64_t alpha_draws;
	uint64_t bmodel_draws;
	uint64_t alias_draws;
	uint64_t alias_outline_draws;
	uint64_t alias_shell_draws;
	uint64_t alias_max_calls;
	uint64_t sprite_draws;
	uint64_t lightmap_slices;
	uint64_t lightmap_builds;
	uint64_t lightmap_dirty_uploads;
	uint64_t lightmap_compute_dispatches;
	uint64_t texture_arrays_created;
	uint64_t hud_vertices;
	uint64_t hud_indices;
	uint64_t passes;
	uint64_t render_encoders;
	uint64_t present_inplace;
	uint64_t present_post;
	uint64_t clears;
	uint64_t textures_created;
	uint64_t texture_uploads;
	uint64_t buffers_created;
	uint64_t buffer_updates;
	uint64_t state_applies;
	uint64_t programs_precreated;
	uint64_t restarts;
	uint64_t pso_after_frame1;
	uint64_t pso_cvar_rebuilds;
	uint64_t ring_violations;
	uint64_t draw_violations;
	uint64_t max_ring_slot_bytes;
} q1m_null_stats_t;

byte color_white[4] = { 255, 255, 255, 255 };
byte color_black[4] = { 0, 0, 0, 255 };
const texture_ref null_texture_reference = { 0 };
texture_ref particletexture_array = { 0 };

static rendering_state_t s_states[r_state_count];
static r_state_id s_current_state = r_state_null;
static q1m_null_buffer_t s_buffers[r_buffer_count];
static qbool s_vaos[vao_count];
static r_vao_id s_bound_vao = vao_none;
static texture_ref s_bound_units[32];
static unsigned int s_next_texnum = 1;
static int s_viewport[4] = { 0, 0, 640, 480 };
static int s_fullscreen_viewport[4] = { 0, 0, 640, 480 };
static float s_clear_color[4] = { 0.0f, 0.0f, 0.0f, 1.0f };
static int s_swap_interval = 0;
static uint64_t s_max_frames = 0;
static qbool s_exec_frame1_done = false;
static uint64_t s_restart_target = 0;
static uint64_t s_restart_done = 0;
static uint64_t s_restart_frame_phase = 0;
static uint64_t s_stats_interval = 0;
static uint64_t s_stats_frames = 0;
static double s_stats_window_start = 0.0;
static FILE *s_trace_file = NULL;
static int s_trace_opened = 0;
static int s_trace_ever_opened = 0;
static uint32_t s_active_textures = 0;
static uint32_t s_active_buffers = 0;
static uint32_t s_active_vaos = 0;
static uint32_t s_active_fb_textures = 0;
static qbool s_fb_std_valid = false;
static uint32_t s_fb_std_width = 0;
static uint32_t s_fb_std_height = 0;
static uint32_t s_fb_std_samples = 1u;
static qbool s_fb_std_hdr = false;
static qbool s_fb_hud_valid = false;
static qbool s_fb_smooth = true;
static qbool s_fb_world_normals_alloc = false;
static qbool s_fb_world_normals_active = false;
static qbool s_fb_present_color_alloc = false;
static qbool s_fused_polyblend = false;
static qbool s_env_disable_inplace = false;
static qbool s_env_force_present = false;
static qbool s_tonemap_used = false;
static qbool s_fb_hud_used = false;
static int s_last_fxaa_preset = 0;
static int s_null_target = 0;
static qbool s_encoder_open = false;
static uint64_t s_stats_present_inplace = 0;
static uint64_t s_stats_present_post = 0;
static uint64_t s_stats_render_encoders = 0;
static int s_last_cfg_fb = 0;
static int s_last_cfg_hdr = 0;
static int s_last_cfg_samples = 1;
static int s_last_cfg_fxaa = 0;
static int s_last_cfg_tonemap = 0;
static int s_last_cfg_outline2 = 0;
static int s_last_cfg_swpal = 0;
static qbool s_active = false;
static qbool s_context_sentinel = true;
static q1m_null_stats_t s_stats;

static uint32_t s_frame_slot = 0;
static qbool s_frame_active = false;
static qbool s_frame_drawn = false;
static qbool s_explicit_clear_color = false;
static uint64_t s_slot_in_flight[Q1M_NULL_SLOTS] = { 0, 0, 0 };
static int s_hud_program_flags = Q1M_HUD_SMOOTHEVERYTHING;
static q1m_null_pso_key_t s_pso_cache[Q1M_NULL_MAX_PSOS];
static uint32_t s_pso_count = 0;
static qbool s_allowed_pso_phase = false;
static qbool s_pending_cvar_recompile = false;
static qbool s_cvars_registered = false;

static texture_ref s_lightmap_array;
static texture_ref s_lightmap_source_array;
static texture_ref s_lightmap_data_array;
static unsigned int s_lightmap_depth = 0;
static unsigned int *s_surface_todo_data = NULL;
static int s_surface_todo_length = 0;
static int s_max_surface_number = 0;
static const texture_array_ref_t s_zero_array_ref[TEXTURETYPES_COUNT];
static texture_flag_t s_texture_flags[MAX_GLTEXTURES];
static int s_flagged_type = 0;

static Q1M_AliasModel s_alias_models[Q1M_NULL_MAX_ALIAS_CALLS];
static int s_alias_frame_calls = 0;
static int s_alias_pending_std = 0;
static int s_alias_pending_alpha = 0;
static int s_alias_pending_outlines = 0;
static int s_alias_pending_outlines_spec = 0;
static int s_alias_pending_shells = 0;
static int s_alias_pending_postscene = 0;
static int s_alias_pending_postscene_add = 0;
static int s_alias_pending_postscene_shells = 0;
static qbool s_sprite_quad_ib_created = false;

typedef enum {
	q1m_null_world_opaque = 0,
	q1m_null_world_alpha
} q1m_null_world_type_t;

typedef struct {
	uint32_t count;
	uint32_t first_index;
	uint32_t base_instance;
	float    mv_matrix[16];
	int      flags;
	int      sampler_base;
	int      sampler_count;
	int      first_texture;
	qbool    is_alpha_tested;
	float    alpha;
	qbool    polygon_offset;
	qbool    worldmodel;
	model_t *model;
	int      non_dynamic_sampler;
	uint64_t sky_surfs;
	uint64_t turb_surfs;
} q1m_null_world_req_t;

typedef struct {
	Q1M_WorldDrawInfo        calls[Q1M_MAX_WORLDMODEL_BATCH];
	Q1M_SamplerMapping       mappings[Q1M_MAX_SAMPLER_MAPPINGS];
	q1m_null_world_req_t     reqs[Q1M_MAX_WORLDMODEL_BATCH];
	texture_ref              allocated_samplers[Q1M_MAX_MATERIAL_SAMPLERS];
	int                      material_samplers;
	int                      sampler_mappings;
	int                      batch_count;
	int                      polygon_offset_split;
	q1m_null_world_type_t    type;
} q1m_null_world_drawcall_t;

static q1m_null_world_drawcall_t *s_world_drawcalls = NULL;
static int s_world_max_drawcalls = 0;
static int s_world_cur_drawcall = 0;
static uint32_t s_world_index_count = 0;

static double q1m_null_now(void)
{
	struct timespec ts;

	clock_gettime(CLOCK_MONOTONIC, &ts);
	return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
}

static size_t q1m_null_align_slot(buffertype_t type, size_t size)
{
	size_t align = 4u;

	if (size == 0) {
		size = 4u;
	}
	if (type == buffertype_uniform) {
		align = glConfig.uniformBufferOffsetAlignment > 0 ? (size_t)glConfig.uniformBufferOffsetAlignment : 256u;
	}
	else if (type == buffertype_storage) {
		align = glConfig.shaderStorageBufferOffsetAlignment > 0 ? (size_t)glConfig.shaderStorageBufferOffsetAlignment : 256u;
	}
	return ((size + align - 1u) / align) * align;
}

static uint64_t q1m_null_ring_slot_bytes(void)
{
	uint64_t total = 0;
	int i;

	for (i = r_buffer_none + 1; i < r_buffer_count; i++) {
		if (s_buffers[i].valid && s_buffers[i].is_ring) {
			total += (uint64_t)s_buffers[i].slot_size;
		}
	}
	if (total > s_stats.max_ring_slot_bytes) {
		s_stats.max_ring_slot_bytes = total;
	}
	return total;
}

static void q1m_null_pso_touch_key(const q1m_null_pso_key_t *key)
{
	uint32_t i;

	for (i = 0; i < s_pso_count; i++) {
		if (memcmp(&s_pso_cache[i], key, sizeof(*key)) == 0) {
			return;
		}
	}
	if (s_pso_count < Q1M_NULL_MAX_PSOS) {
		s_pso_cache[s_pso_count++] = *key;
	}
	if (s_stats.frames >= 1 && !s_allowed_pso_phase) {
		s_stats.pso_after_frame1++;
	}
}

static int q1m_null_fxaa_preset(void)
{
	static const int kFxaa[18] = {
		0, 10, 11, 12, 13, 14, 15, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 39
	};
	return kFxaa[bound(0, vid_framebuffer_fxaa.integer, 17)];
}

static uint32_t q1m_null_resolve_samples(int requested)
{
	int s;

	if (requested <= 1) {
		return 1u;
	}
	Q_ROUND_POWER2(requested, s);
	s = bound(1, s, glConfig.max_multisampling_level > 0 ? glConfig.max_multisampling_level : 4);
	return (uint32_t)(s > 1 ? s : 1);
}

static qbool q1m_null_world_normals_wanted(void)
{
	return ((gl_outline.integer & 2) != 0 && RuleSets_AllowEdgeOutline()) ? true : false;
}

static uint8_t q1m_null_3d_target_bits(void)
{
	uint8_t bits = 0u;
	if (vid_framebuffer.integer != 0) {
		if (vid_framebuffer_hdr.integer) {
			bits |= 1u;
		}
		if (q1m_null_resolve_samples(vid_framebuffer_multisample.integer) > 1u) {
			bits |= 2u;
		}
	}
	return bits;
}

static uint8_t q1m_null_2d_target_bits(void)
{
	if (vid_framebuffer.integer == USE_FRAMEBUFFER_3DONLY) {
		return 4u;
	}
	return q1m_null_3d_target_bits();
}

static uint8_t q1m_null_active_target_bits(void)
{
	uint8_t bits = 0u;

	if (s_null_target == 2 && s_fb_hud_valid) {
		bits = 4u;
	}
	else if (s_null_target == 1 && s_fb_std_valid) {
		if (s_fb_std_hdr) {
			bits |= 1u;
		}
		if (s_fb_std_samples > 1u) {
			bits |= 2u;
		}
	}
	if (s_fb_world_normals_active) {
		bits |= 8u;
	}
	return bits;
}

static void q1m_null_ensure_encoder(void)
{
	if (!s_encoder_open) {
		s_encoder_open = true;
		s_stats.render_encoders++;
		s_stats_render_encoders++;
	}
}

static void q1m_null_end_encoder(void)
{
	s_encoder_open = false;
}

static void q1m_null_fb_teardown(void)
{
	if (s_fb_std_valid) {
		uint32_t n = Q1M_NULL_SLOTS + 1u + (s_fb_std_samples > 1u ? 1u : 0u);
		s_active_fb_textures = (s_active_fb_textures >= n) ? (s_active_fb_textures - n) : 0u;
		s_fb_std_valid = false;
		s_fb_std_width = 0;
		s_fb_std_height = 0;
		s_fb_std_samples = 1u;
		s_fb_std_hdr = false;
	}
	if (s_fb_hud_valid) {
		s_active_fb_textures = (s_active_fb_textures >= Q1M_NULL_SLOTS) ? (s_active_fb_textures - Q1M_NULL_SLOTS) : 0u;
		s_fb_hud_valid = false;
	}
	if (s_fb_world_normals_alloc) {
		s_active_fb_textures = (s_active_fb_textures >= 1u) ? (s_active_fb_textures - 1u) : 0u;
		s_fb_world_normals_alloc = false;
	}
	if (s_fb_present_color_alloc) {
		s_active_fb_textures = (s_active_fb_textures >= Q1M_NULL_SLOTS) ? (s_active_fb_textures - Q1M_NULL_SLOTS) : 0u;
		s_fb_present_color_alloc = false;
	}
	s_fb_world_normals_active = false;
	s_null_target = 0;
}

static void q1m_null_fb_ensure_std(uint32_t w, uint32_t h)
{
	uint32_t samples = q1m_null_resolve_samples(vid_framebuffer_multisample.integer);
	qbool hdr = vid_framebuffer_hdr.integer ? true : false;

	if (w == 0 || h == 0) {
		return;
	}
	if (s_fb_std_valid && s_fb_std_width == w && s_fb_std_height == h &&
	    s_fb_std_samples == samples && s_fb_std_hdr == hdr) {
		return;
	}
	if (s_fb_std_valid) {
		uint32_t old_n = Q1M_NULL_SLOTS + 1u + (s_fb_std_samples > 1u ? 1u : 0u);
		s_active_fb_textures = (s_active_fb_textures >= old_n) ? (s_active_fb_textures - old_n) : 0u;
	}
	s_fb_std_valid = true;
	s_fb_std_width = w;
	s_fb_std_height = h;
	s_fb_std_samples = samples;
	s_fb_std_hdr = hdr;
	s_active_fb_textures += Q1M_NULL_SLOTS + 1u + (samples > 1u ? 1u : 0u);
}

static void q1m_null_fb_ensure_hud(void)
{
	if (!s_fb_hud_valid) {
		s_fb_hud_valid = true;
		s_active_fb_textures += Q1M_NULL_SLOTS;
	}
}

static void q1m_null_fb_ensure_present_color(void)
{
	if (!s_fb_present_color_alloc) {
		s_fb_present_color_alloc = true;
		s_active_fb_textures += Q1M_NULL_SLOTS;
	}
}

static void q1m_null_pso_touch(uint8_t prog, r_state_id state_id, uint8_t mixed, uint8_t premult)
{
	q1m_null_pso_key_t key;

	memset(&key, 0, sizeof(key));
	key.prog = prog;
	key.state_id = (uint8_t)state_id;
	key.mixed_sampling = mixed;
	key.premult_hack = premult;
	key.target_bits = (uint8_t)(q1m_null_active_target_bits() & ~8u);
	q1m_null_pso_touch_key(&key);
}

static void q1m_null_fill_world_pso_key(r_state_id state_id, qbool alphablended, qbool alphatested, q1m_null_pso_key_t *key)
{
	qbool detail_textures = gl_detail.integer && R_TextureReferenceIsValid(detailtexture);
	qbool caustic_textures = r_refdef2.drawCaustics;
	qbool skybox = r_skyboxloaded && !r_fastsky.integer && R_TextureReferenceIsValid(skybox_cubeMap);
	qbool skydome = !skybox && !r_fastsky.integer && R_TextureReferenceIsValid(solidskytexture);
	qbool skywind = skybox && Skywind_Active();
	uint8_t sky_mode = Q1M_SKY_NONE;
	uint8_t fog_mode = Q1M_FOG_NONE;
	uint8_t feat = 0;

	if (skybox) {
		sky_mode = skywind ? Q1M_SKY_BOX_WIND : Q1M_SKY_BOX;
	}
	else if (skydome) {
		sky_mode = Q1M_SKY_DOME;
	}
	if (r_refdef2.fog_render) {
		switch (r_refdef2.fog_calculation) {
			case fogcalc_exp: fog_mode = Q1M_FOG_EXP; break;
			case fogcalc_exp2: fog_mode = Q1M_FOG_EXP2; break;
			case fogcalc_linear: fog_mode = Q1M_FOG_LINEAR; break;
			default: fog_mode = Q1M_FOG_NONE; break;
		}
	}
	if (detail_textures) {
		feat |= 1u;
	}
	if (caustic_textures) {
		feat |= 2u;
	}
	if (r_drawflat.integer != 0) {
		uint8_t df_mode = (r_drawflat_mode.integer == 1) ? (uint8_t)Q1M_DRAWFLAT_TINTED
			: ((r_drawflat_mode.integer == 2) ? (uint8_t)Q1M_DRAWFLAT_BRIGHT : (uint8_t)Q1M_DRAWFLAT_NORMAL);
		feat |= (uint8_t)(4u | (df_mode << 4));
	}
	if (gl_textureless.integer != 0) {
		feat |= 8u;
	}

	memset(key, 0, sizeof(*key));
	key->prog = 3;
	key->state_id = (uint8_t)state_id;
	key->alpha_test = (alphablended || alphatested) ? 1u : 0u;
	key->sky_mode = sky_mode;
	key->fog_mode = fog_mode;
	key->feature_bits = feat;
	key->target_bits = q1m_null_active_target_bits();
}

static uint8_t q1m_null_fog_mode(void)
{
	if (!r_refdef2.fog_render) {
		return Q1M_FOG_NONE;
	}
	switch (r_refdef2.fog_calculation) {
		case fogcalc_exp: return Q1M_FOG_EXP;
		case fogcalc_exp2: return Q1M_FOG_EXP2;
		case fogcalc_linear: return Q1M_FOG_LINEAR;
		default: return Q1M_FOG_NONE;
	}
}

static void q1m_null_fill_alias_pso_key(r_state_id state_id, int mode, q1m_null_pso_key_t *key)
{
	uint8_t feat = r_lerpmuzzlehack.integer ? 2u : 0u;
	if (mode == Q1M_ALIAS_MODE_NORMAL) {
		if (!gl_smoothmodels.integer) {
			feat |= 1u;
		}
		if (r_refdef2.drawCaustics) {
			feat |= 4u;
		}
	}
	memset(key, 0, sizeof(*key));
	key->prog = 4;
	key->state_id = (uint8_t)state_id;
	key->sky_mode = (uint8_t)mode;
	key->fog_mode = q1m_null_fog_mode();
	key->feature_bits = feat;
	key->target_bits = (uint8_t)(q1m_null_active_target_bits() & ~8u);
}

static void q1m_null_fill_sprite_pso_key(r_state_id state_id, qbool alpha_test, q1m_null_pso_key_t *key)
{
	memset(key, 0, sizeof(*key));
	key->prog = 5;
	key->state_id = (uint8_t)state_id;
	key->alpha_test = alpha_test ? 1u : 0u;
	key->fog_mode = q1m_null_fog_mode();
	key->target_bits = (uint8_t)(q1m_null_active_target_bits() & ~8u);
}

static void q1m_null_precreate_3d(void)
{
	static const r_state_id kWorldStates[] = {
		r_state_opaque_surfaces_glm,
		r_state_opaque_surfaces_offset_glm,
		r_state_alpha_surfaces_glm,
		r_state_alpha_surfaces_offset_glm
	};
	static const r_state_id kAliasNormalStates[] = {
		r_state_aliasmodel_opaque_batch,
		r_state_aliasmodel_translucent_batch,
		r_state_aliasmodel_translucent_batch_zpass,
		r_state_aliasmodel_additive_batch
	};
	static const r_state_id kAliasShellStates[] = {
		r_state_aliasmodel_opaque_batch,
		r_state_aliasmodel_translucent_batch,
		r_state_aliasmodel_translucent_batch_zpass,
		r_state_aliasmodel_additive_batch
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
	static const uint8_t kFeatCombos[] = {
		0u, 1u, 2u, 3u, 8u,
		(uint8_t)(4u | (Q1M_DRAWFLAT_NORMAL << 4)),
		(uint8_t)(4u | (Q1M_DRAWFLAT_TINTED << 4)),
		(uint8_t)(4u | (Q1M_DRAWFLAT_BRIGHT << 4))
	};
	size_t i, f;
	uint8_t sky, fog, at, feat;
	uint8_t tbits = q1m_null_3d_target_bits();
	qbool outline2 = q1m_null_world_normals_wanted();
	q1m_null_pso_key_t cur;

	s_allowed_pso_phase = true;
	for (i = 0; i < sizeof(kWorldStates) / sizeof(kWorldStates[0]); i++) {
		qbool is_alpha = (kWorldStates[i] == r_state_alpha_surfaces_glm || kWorldStates[i] == r_state_alpha_surfaces_offset_glm);
		q1m_null_fill_world_pso_key(kWorldStates[i], is_alpha, false, &cur);
		cur.target_bits = tbits;
		q1m_null_pso_touch_key(&cur);
		q1m_null_fill_world_pso_key(kWorldStates[i], is_alpha, true, &cur);
		cur.target_bits = tbits;
		q1m_null_pso_touch_key(&cur);
		if (outline2) {
			cur.target_bits = (uint8_t)(tbits | 8u);
			q1m_null_pso_touch_key(&cur);
			q1m_null_fill_world_pso_key(kWorldStates[i], is_alpha, false, &cur);
			cur.target_bits = (uint8_t)(tbits | 8u);
			q1m_null_pso_touch_key(&cur);
		}

		for (sky = 0; sky <= Q1M_SKY_BOX_WIND; sky++) {
			for (fog = 0; fog <= Q1M_FOG_LINEAR; fog++) {
				for (at = is_alpha ? 1u : 0u; at <= 1u; at++) {
					q1m_null_pso_key_t k;
					memset(&k, 0, sizeof(k));
					k.prog = 3;
					k.state_id = (uint8_t)kWorldStates[i];
					k.alpha_test = at;
					k.sky_mode = sky;
					k.fog_mode = fog;
					k.feature_bits = 0u;
					k.target_bits = tbits;
					q1m_null_pso_touch_key(&k);
					if (outline2) {
						k.target_bits = (uint8_t)(tbits | 8u);
						q1m_null_pso_touch_key(&k);
					}
				}
			}
		}
		for (sky = 0; sky <= Q1M_SKY_BOX; sky++) {
			for (f = 0; f < sizeof(kFeatCombos) / sizeof(kFeatCombos[0]); f++) {
				uint8_t max_fog = (kFeatCombos[f] & 4u) ? (uint8_t)Q1M_FOG_LINEAR : 0u;
				for (fog = 0; fog <= max_fog; fog++) {
					for (at = is_alpha ? 1u : 0u; at <= 1u; at++) {
						q1m_null_pso_key_t k;
						memset(&k, 0, sizeof(k));
						k.prog = 3;
						k.state_id = (uint8_t)kWorldStates[i];
						k.alpha_test = at;
						k.sky_mode = sky;
						k.fog_mode = fog;
						k.feature_bits = kFeatCombos[f];
						k.target_bits = tbits;
						q1m_null_pso_touch_key(&k);
					}
				}
			}
		}
	}

	for (i = 0; i < sizeof(kAliasNormalStates) / sizeof(kAliasNormalStates[0]); i++) {
		for (fog = 0; fog <= Q1M_FOG_LINEAR; fog++) {
			for (feat = 0; feat < 8u; feat++) {
				q1m_null_pso_key_t k;
				memset(&k, 0, sizeof(k));
				k.prog = 4;
				k.state_id = (uint8_t)kAliasNormalStates[i];
				k.sky_mode = (uint8_t)Q1M_ALIAS_MODE_NORMAL;
				k.fog_mode = fog;
				k.feature_bits = feat;
				k.target_bits = tbits;
				q1m_null_pso_touch_key(&k);
			}
		}
	}
	for (i = 0; i < sizeof(kAliasShellStates) / sizeof(kAliasShellStates[0]); i++) {
		for (fog = 0; fog <= Q1M_FOG_LINEAR; fog++) {
			for (feat = 0; feat <= 2u; feat += 2u) {
				q1m_null_pso_key_t k;
				memset(&k, 0, sizeof(k));
				k.prog = 4;
				k.state_id = (uint8_t)kAliasShellStates[i];
				k.sky_mode = (uint8_t)Q1M_ALIAS_MODE_SHELLS;
				k.fog_mode = fog;
				k.feature_bits = feat;
				k.target_bits = tbits;
				q1m_null_pso_touch_key(&k);
			}
		}
	}
	for (fog = 0; fog <= Q1M_FOG_LINEAR; fog++) {
		for (feat = 0; feat <= 2u; feat += 2u) {
			q1m_null_pso_key_t k;
			memset(&k, 0, sizeof(k));
			k.prog = 4;
			k.state_id = (uint8_t)r_state_aliasmodel_outline;
			k.sky_mode = (uint8_t)Q1M_ALIAS_MODE_OUTLINES;
			k.fog_mode = fog;
			k.feature_bits = feat;
			k.target_bits = tbits;
			q1m_null_pso_touch_key(&k);

			k.state_id = (uint8_t)r_state_aliasmodel_outline_spec;
			k.sky_mode = (uint8_t)Q1M_ALIAS_MODE_OUTLINES_SPEC;
			q1m_null_pso_touch_key(&k);
		}
	}
	for (i = 0; i < sizeof(kSpriteStates) / sizeof(kSpriteStates[0]); i++) {
		for (fog = 0; fog <= Q1M_FOG_LINEAR; fog++) {
			for (at = 0; at <= 1u; at++) {
				q1m_null_pso_key_t k;
				memset(&k, 0, sizeof(k));
				k.prog = 5;
				k.state_id = (uint8_t)kSpriteStates[i];
				k.alpha_test = at;
				k.fog_mode = fog;
				k.target_bits = tbits;
				q1m_null_pso_touch_key(&k);
			}
		}
	}
	{
		q1m_null_pso_key_t k;
		memset(&k, 0, sizeof(k));
		k.prog = 6;
		q1m_null_pso_touch_key(&k);

		memset(&k, 0, sizeof(k));
		k.prog = 7;
		k.state_id = (uint8_t)r_state_fx_world_geometry;
		k.target_bits = tbits;
		q1m_null_pso_touch_key(&k);
	}
	s_allowed_pso_phase = false;
}

static void q1m_null_precreate_post(void)
{
	int fxaa = q1m_null_fxaa_preset();
	int fxaa_list[2];
	int fxaa_cnt = 1;
	int f;
	uint8_t pal, ovl, tone;

	fxaa_list[0] = 0;
	if (fxaa > 0) {
		fxaa_list[fxaa_cnt++] = fxaa;
	}
	s_allowed_pso_phase = true;
	{
		q1m_null_pso_key_t k;
		memset(&k, 0, sizeof(k));
		k.prog = 8;
		k.feature_bits = 1u;
		q1m_null_pso_touch_key(&k);
	}
	for (f = 0; f < fxaa_cnt; f++) {
		for (pal = 0; pal < 2u; pal++) {
			for (ovl = 0; ovl < 2u; ovl++) {
				for (tone = 0; tone < 2u; tone++) {
					q1m_null_pso_key_t k;
					memset(&k, 0, sizeof(k));
					k.prog = 9;
					k.feature_bits = (uint8_t)(pal | (ovl << 1) | (tone << 2));
					k.post_fxaa = (uint8_t)fxaa_list[f];
					q1m_null_pso_touch_key(&k);
				}
			}
		}
	}
	s_allowed_pso_phase = false;
}

static void q1m_null_precreate_2d(void)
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
	uint8_t tbits = q1m_null_2d_target_bits();
	size_t i;

	s_allowed_pso_phase = true;
	for (i = 0; i < sizeof(kHudStates) / sizeof(kHudStates[0]); i++) {
		uint8_t m, p;
		for (m = 0; m < 2u; m++) {
			for (p = 0; p < 2u; p++) {
				q1m_null_pso_key_t k;
				memset(&k, 0, sizeof(k));
				k.prog = 1;
				k.state_id = (uint8_t)kHudStates[i];
				k.mixed_sampling = m;
				k.premult_hack = p;
				k.target_bits = tbits;
				q1m_null_pso_touch_key(&k);
			}
		}
	}
	for (i = 0; i < sizeof(kCircleStates) / sizeof(kCircleStates[0]); i++) {
		q1m_null_pso_key_t k;
		memset(&k, 0, sizeof(k));
		k.prog = 2;
		k.state_id = (uint8_t)kCircleStates[i];
		k.target_bits = tbits;
		q1m_null_pso_touch_key(&k);
	}
	for (i = 0; i < sizeof(kSimpleStates) / sizeof(kSimpleStates[0]); i++) {
		q1m_null_pso_key_t k;
		memset(&k, 0, sizeof(k));
		k.prog = 10;
		k.state_id = (uint8_t)kSimpleStates[i];
		k.target_bits = tbits;
		q1m_null_pso_touch_key(&k);
	}
	s_allowed_pso_phase = false;
}

static void q1m_null_fb_record_cfg(void)
{
	s_last_cfg_fb = vid_framebuffer.integer;
	s_last_cfg_hdr = vid_framebuffer_hdr.integer ? 1 : 0;
	s_last_cfg_samples = (int)q1m_null_resolve_samples(vid_framebuffer_multisample.integer);
	s_last_cfg_fxaa = q1m_null_fxaa_preset();
	s_last_cfg_tonemap = vid_framebuffer_hdr_tonemap.integer ? 1 : 0;
	s_last_cfg_outline2 = q1m_null_world_normals_wanted() ? 1 : 0;
	s_last_cfg_swpal = vid_software_palette.integer ? 1 : 0;
}

static void q1m_null_fb_sync_config(void)
{
	int fb = vid_framebuffer.integer;
	int hdr = vid_framebuffer_hdr.integer ? 1 : 0;
	int samples = (int)q1m_null_resolve_samples(vid_framebuffer_multisample.integer);
	int fxaa = q1m_null_fxaa_preset();
	int tonemap = vid_framebuffer_hdr_tonemap.integer ? 1 : 0;
	int outline2 = q1m_null_world_normals_wanted() ? 1 : 0;
	int swpal = vid_software_palette.integer ? 1 : 0;

	if (fb != s_last_cfg_fb || hdr != s_last_cfg_hdr || samples != s_last_cfg_samples ||
	    fxaa != s_last_cfg_fxaa || tonemap != s_last_cfg_tonemap ||
	    outline2 != s_last_cfg_outline2 || swpal != s_last_cfg_swpal) {
		q1m_null_fb_record_cfg();
		q1m_null_precreate_2d();
		q1m_null_precreate_3d();
		q1m_null_precreate_post();
		s_stats.pso_cvar_rebuilds++;
	}
}

static void q1m_null_write_record(void)
{
	const char *path = getenv("Q1M_RECORD");
	FILE *f;

	if (!path || !path[0]) {
		return;
	}
	f = fopen(path, "w");
	if (!f) {
		return;
	}
	double enc_per_frame = s_stats.frames > 0 ? ((double)s_stats.render_encoders / (double)s_stats.frames) : 0.0;
	fprintf(f,
		"{\n"
		"  \"backend\": \"null\",\n"
		"  \"frames\": %llu,\n"
		"  \"draws\": %llu,\n"
		"  \"hud_draws\": %llu,\n"
		"  \"console_draws\": %llu,\n"
		"  \"menu_draws\": %llu,\n"
		"  \"world_draws\": %llu,\n"
		"  \"world_outline_draws\": %llu,\n"
		"  \"sky_draws\": %llu,\n"
		"  \"turb_draws\": %llu,\n"
		"  \"alpha_draws\": %llu,\n"
		"  \"bmodel_draws\": %llu,\n"
		"  \"alias_draws\": %llu,\n"
		"  \"alias_outline_draws\": %llu,\n"
		"  \"alias_shell_draws\": %llu,\n"
		"  \"alias_max_calls\": %llu,\n"
		"  \"sprite_draws\": %llu,\n"
		"  \"lightmap_slices\": %llu,\n"
		"  \"lightmap_builds\": %llu,\n"
		"  \"lightmap_dirty_uploads\": %llu,\n"
		"  \"lightmap_compute_dispatches\": %llu,\n"
		"  \"texture_arrays_created\": %llu,\n"
		"  \"hud_vertices\": %llu,\n"
		"  \"hud_indices\": %llu,\n"
		"  \"passes\": %llu,\n"
		"  \"render_encoders\": %llu,\n"
		"  \"enc_per_frame\": %.2f,\n"
		"  \"present_inplace\": %llu,\n"
		"  \"present_post\": %llu,\n"
		"  \"fb_std_width\": %u,\n"
		"  \"fb_std_height\": %u,\n"
		"  \"fb_std_samples\": %u,\n"
		"  \"fb_std_hdr\": %d,\n"
		"  \"fb_hud_used\": %d,\n"
		"  \"fxaa_preset\": %d,\n"
		"  \"tonemap_used\": %d,\n"
		"  \"world_normals_allocated\": %d,\n"
		"  \"active_fb_textures\": %u,\n"
		"  \"clears\": %llu,\n"
		"  \"textures_created\": %llu,\n"
		"  \"texture_uploads\": %llu,\n"
		"  \"buffers_created\": %llu,\n"
		"  \"buffer_updates\": %llu,\n"
		"  \"state_applies\": %llu,\n"
		"  \"programs_precreated\": %llu,\n"
		"  \"pso_count\": %u,\n"
		"  \"pso_after_frame1\": %llu,\n"
		"  \"pso_cvar_rebuild\": %llu,\n"
		"  \"ring_slot_bytes\": %llu,\n"
		"  \"ring_violations\": %llu,\n"
		"  \"draw_violations\": %llu\n"
		"}\n",
		(unsigned long long)s_stats.frames,
		(unsigned long long)s_stats.draws,
		(unsigned long long)s_stats.hud_draws,
		(unsigned long long)s_stats.console_draws,
		(unsigned long long)s_stats.menu_draws,
		(unsigned long long)s_stats.world_draws,
		(unsigned long long)s_stats.world_outline_draws,
		(unsigned long long)s_stats.sky_draws,
		(unsigned long long)s_stats.turb_draws,
		(unsigned long long)s_stats.alpha_draws,
		(unsigned long long)s_stats.bmodel_draws,
		(unsigned long long)s_stats.alias_draws,
		(unsigned long long)s_stats.alias_outline_draws,
		(unsigned long long)s_stats.alias_shell_draws,
		(unsigned long long)s_stats.alias_max_calls,
		(unsigned long long)s_stats.sprite_draws,
		(unsigned long long)s_stats.lightmap_slices,
		(unsigned long long)s_stats.lightmap_builds,
		(unsigned long long)s_stats.lightmap_dirty_uploads,
		(unsigned long long)s_stats.lightmap_compute_dispatches,
		(unsigned long long)s_stats.texture_arrays_created,
		(unsigned long long)s_stats.hud_vertices,
		(unsigned long long)s_stats.hud_indices,
		(unsigned long long)s_stats.passes,
		(unsigned long long)s_stats.render_encoders,
		enc_per_frame,
		(unsigned long long)s_stats.present_inplace,
		(unsigned long long)s_stats.present_post,
		s_fb_std_width,
		s_fb_std_height,
		s_fb_std_samples,
		s_fb_std_hdr ? 1 : 0,
		s_fb_hud_used ? 1 : 0,
		s_last_fxaa_preset,
		s_tonemap_used ? 1 : 0,
		s_fb_world_normals_alloc ? 1 : 0,
		s_active_fb_textures,
		(unsigned long long)s_stats.clears,
		(unsigned long long)s_stats.textures_created,
		(unsigned long long)s_stats.texture_uploads,
		(unsigned long long)s_stats.buffers_created,
		(unsigned long long)s_stats.buffer_updates,
		(unsigned long long)s_stats.state_applies,
		(unsigned long long)s_stats.programs_precreated,
		s_pso_count,
		(unsigned long long)s_stats.pso_after_frame1,
		(unsigned long long)s_stats.pso_cvar_rebuilds,
		(unsigned long long)s_stats.max_ring_slot_bytes,
		(unsigned long long)s_stats.ring_violations,
		(unsigned long long)s_stats.draw_violations);
	fclose(f);
}

static void q1m_null_trace_line(const char *fmt, ...)
{
	va_list ap;

	if (!s_trace_opened) {
		const char *path = getenv("Q1M_FLIP_TRACE");
		s_trace_opened = 1;
		if (path && *path) {
			s_trace_file = fopen(path, s_trace_ever_opened ? "a" : "w");
			if (s_trace_file) {
				s_trace_ever_opened = 1;
			}
		}
	}
	if (s_trace_file) {
		va_start(ap, fmt);
		vfprintf(s_trace_file, fmt, ap);
		va_end(ap);
	}
}

static void q1m_null_trace_close(void)
{
	if (s_trace_file) {
		fflush(s_trace_file);
		fclose(s_trace_file);
		s_trace_file = NULL;
	}
	s_trace_opened = 0;
}

static void q1m_null_log_stats(qbool force)
{
	double now, elapsed, fps;
	uint64_t frames;

	if (s_stats_interval == 0) {
		return;
	}
	if (!force && s_stats_frames < s_stats_interval) {
		return;
	}
	if (force && s_stats_frames == 0) {
		return;
	}
	uint64_t win_inplace = s_stats_present_inplace;
	uint64_t win_post = s_stats_present_post;
	uint64_t win_enc = s_stats_render_encoders;
	double enc_per_frame;

	now = q1m_null_now();
	frames = s_stats_frames;
	elapsed = now - s_stats_window_start;
	fps = (elapsed > 1e-6) ? ((double)frames / elapsed) : 0.0;
	enc_per_frame = frames > 0 ? ((double)win_enc / (double)frames) : 0.0;
	s_stats_frames = 0;
	s_stats_present_inplace = 0;
	s_stats_present_post = 0;
	s_stats_render_encoders = 0;
	s_stats_window_start = now;
	if (s_trace_file) {
		fflush(s_trace_file);
	}
	fprintf(stderr,
		"q1mtl: stats frames=%llu fps=%.1f gpu_avg=0.00ms gpu_p99=0.00ms gpu_worst=0.00ms "
		"flip_p50=0.00ms flip_p99=0.00ms shown=%llu dropped=0 late=0 "
		"phase=0.00ms/0%% [0 0 0 0 0 0 0 0 0 0] alloc=0.00MB (0) "
		"draws=%llu frame_p50=0.00ms frame_p99=0.00ms submit_avg=0.00ms submit_p99=0.00ms "
		"present_gpu_avg=0.00ms present_gpu_worst=0.00ms "
		"present_inplace=%llu present_post=%llu enc_per_frame=%.2f\n",
		(unsigned long long)frames,
		fps,
		(unsigned long long)frames,
		(unsigned long long)s_stats.draws,
		(unsigned long long)win_inplace,
		(unsigned long long)win_post,
		enc_per_frame);
	fflush(stderr);
}

static void q1m_log_summary(const char *mode_str)
{
	uint64_t ring_bytes = q1m_null_ring_slot_bytes();
	if (ring_bytes < s_stats.max_ring_slot_bytes) {
		ring_bytes = s_stats.max_ring_slot_bytes;
	}
	double enc_per_frame = s_stats.frames > 0 ? ((double)s_stats.render_encoders / (double)s_stats.frames) : 0.0;
	fprintf(stderr,
		"q1mtl: shutdown complete mode=%s backend=null alloc_bytes=0 presenter_threads=0 "
		"pso_count=%u pso_after_frame1=%llu pso_cvar_rebuild=%llu ring_slot_bytes=%llu "
		"ring_violations=%llu draw_violations=%llu console_draws=%llu menu_draws=%llu "
		"world_draws=%llu sky_draws=%llu turb_draws=%llu alpha_draws=%llu bmodel_draws=%llu "
		"alias_draws=%llu alias_outlines=%llu alias_shells=%llu alias_max_calls=%llu sprite_draws=%llu "
		"lm_slices=%llu lm_dirty=%llu lm_compute=%llu "
		"frames=%llu draws=%llu hud_draws=%llu passes=%llu clears=%llu textures=%llu uploads=%llu "
		"buffers=%llu buf_updates=%llu states=%llu programs=%llu restarts=%llu "
		"present_inplace=%llu present_post=%llu render_encoders=%llu enc_per_frame=%.2f world_outlines=%llu\n",
		mode_str,
		s_pso_count,
		(unsigned long long)s_stats.pso_after_frame1,
		(unsigned long long)s_stats.pso_cvar_rebuilds,
		(unsigned long long)ring_bytes,
		(unsigned long long)s_stats.ring_violations,
		(unsigned long long)s_stats.draw_violations,
		(unsigned long long)s_stats.console_draws,
		(unsigned long long)s_stats.menu_draws,
		(unsigned long long)s_stats.world_draws,
		(unsigned long long)s_stats.sky_draws,
		(unsigned long long)s_stats.turb_draws,
		(unsigned long long)s_stats.alpha_draws,
		(unsigned long long)s_stats.bmodel_draws,
		(unsigned long long)s_stats.alias_draws,
		(unsigned long long)s_stats.alias_outline_draws,
		(unsigned long long)s_stats.alias_shell_draws,
		(unsigned long long)s_stats.alias_max_calls,
		(unsigned long long)s_stats.sprite_draws,
		(unsigned long long)s_stats.lightmap_slices,
		(unsigned long long)s_stats.lightmap_dirty_uploads,
		(unsigned long long)s_stats.lightmap_compute_dispatches,
		(unsigned long long)s_stats.frames,
		(unsigned long long)s_stats.draws,
		(unsigned long long)s_stats.hud_draws,
		(unsigned long long)s_stats.passes,
		(unsigned long long)s_stats.clears,
		(unsigned long long)s_stats.textures_created,
		(unsigned long long)s_stats.texture_uploads,
		(unsigned long long)s_stats.buffers_created,
		(unsigned long long)s_stats.buffer_updates,
		(unsigned long long)s_stats.state_applies,
		(unsigned long long)s_stats.programs_precreated,
		(unsigned long long)s_stats.restarts,
		(unsigned long long)s_stats.present_inplace,
		(unsigned long long)s_stats.present_post,
		(unsigned long long)s_stats.render_encoders,
		enc_per_frame,
		(unsigned long long)s_stats.world_outline_draws);
	fflush(stderr);
}

int MTL_SDL_WindowFlags(void)
{
	return 0;
}

void *MTL_SDL_CreateContext(SDL_Window *window)
{
	int w = 0, h = 0;

	if (!window) {
		return NULL;
	}
	SDL_GetWindowSize(window, &w, &h);
	if (w > 0 && h > 0) {
		glConfig.vidWidth = w;
		glConfig.vidHeight = h;
		s_viewport[2] = w;
		s_viewport[3] = h;
		s_fullscreen_viewport[2] = w;
		s_fullscreen_viewport[3] = h;
	}
	return &s_context_sentinel;
}

void MTL_SDL_DestroyContext(void *ctx)
{
	(void)ctx;
	fprintf(stderr,
		"q1mtl: context destroyed backend=null active_textures=%u active_buffers=%u active_vaos=%u active_fb_textures=%u\n",
		s_active_textures, s_active_buffers, s_active_vaos, s_active_fb_textures);
	fflush(stderr);
}

void MTL_SDL_GetDrawableSize(SDL_Window *window, int *w, int *h)
{
	int ww = glConfig.vidWidth > 0 ? glConfig.vidWidth : 640;
	int hh = glConfig.vidHeight > 0 ? glConfig.vidHeight : 480;

	if (window) {
		SDL_GetWindowSize(window, &ww, &hh);
	}
	if (w) {
		*w = ww;
	}
	if (h) {
		*h = hh;
	}
}

void MTL_SDL_Resize(SDL_Window *window)
{
	int w = 0, h = 0;

	MTL_SDL_GetDrawableSize(window, &w, &h);
	if (w > 0 && h > 0) {
		glConfig.vidWidth = w;
		glConfig.vidHeight = h;
	}
}

void MTL_Present(void)
{
	double now;

	if (!s_frame_drawn && !s_explicit_clear_color) {
		q1m_null_end_encoder();
		s_frame_active = false;
		return;
	}
	if (!s_encoder_open && !s_frame_drawn && s_explicit_clear_color) {
		q1m_null_ensure_encoder();
	}
	q1m_null_end_encoder();

	now = q1m_null_now();
	q1m_null_trace_line("S %.6f %d 0\n", now, s_swap_interval > 0 ? 1 : 0);
	q1m_null_trace_line("F t %.6f %.6f %.6f 0.000000 1 0.000000\n", now, now + 0.0001, now + 0.00012);
	s_stats.frames++;
	s_stats_frames++;
	q1m_null_log_stats(false);

	s_slot_in_flight[s_frame_slot] = s_stats.frames;
	s_frame_slot = (s_frame_slot + 1u) % Q1M_NULL_SLOTS;
	glConfig.tripleBufferIndex = (int)s_frame_slot;
	s_frame_active = false;
	s_frame_drawn = false;
	s_explicit_clear_color = false;

	if (!s_exec_frame1_done && s_stats.frames == 1) {
		const char *exec_cmd = getenv("Q1M_EXEC_ON_FRAME1");
		const char *restart_env = getenv("Q1M_RESTART_COUNT");
		s_exec_frame1_done = true;
		if (restart_env && restart_env[0]) {
			s_restart_target = (uint64_t)strtoull(restart_env, NULL, 10);
		}
		if (exec_cmd && exec_cmd[0]) {
			Cbuf_AddText(exec_cmd);
			Cbuf_AddText("\n");
		}
	}
	if (s_restart_target > 0) {
		s_restart_frame_phase++;
		if (s_restart_frame_phase >= 2) {
			s_restart_frame_phase = 0;
			if (s_restart_done < s_restart_target) {
				s_restart_done++;
				Cbuf_AddText("vid_restart\n");
			}
			else {
				s_restart_target = 0;
				Cbuf_AddText("quit\n");
			}
		}
	}
	if (s_max_frames > 0 && s_stats.frames == s_max_frames) {
		Cbuf_AddText("quit\n");
	}
}

int MTL_SetSwapInterval(int interval)
{
	s_swap_interval = interval;
	return 0;
}

static void MTL_Buf_InitialiseState(void)
{
	memset(s_buffers, 0, sizeof(s_buffers));
	s_active_buffers = 0;
}

static void MTL_Buf_StartFrame(void)
{
	q1m_null_fb_sync_config();
	if (s_pending_cvar_recompile) {
		s_pending_cvar_recompile = false;
		q1m_null_precreate_2d();
		q1m_null_precreate_3d();
		q1m_null_precreate_post();
		s_stats.pso_cvar_rebuilds++;
	}
	if (!s_frame_active) {
		s_slot_in_flight[s_frame_slot] = 0;
		s_frame_active = true;
		s_frame_drawn = false;
		s_explicit_clear_color = false;
		s_encoder_open = false;
		s_fused_polyblend = false;
		s_fb_world_normals_active = false;
		s_null_target = 0;
	}
	s_stats.passes++;
}

static void MTL_Buf_EndFrame(void)
{
	if (s_frame_active && (s_frame_drawn || s_explicit_clear_color)) {
		s_slot_in_flight[s_frame_slot] = s_stats.frames + 1;
		s_frame_slot = (s_frame_slot + 1u) % Q1M_NULL_SLOTS;
		glConfig.tripleBufferIndex = (int)s_frame_slot;
	}
	s_frame_active = false;
	s_frame_drawn = false;
	s_explicit_clear_color = false;
}

static qbool MTL_Buf_FrameReady(void)
{
	return true;
}

static size_t MTL_Buf_Size(r_buffer_id buf_id)
{
	if (buf_id <= r_buffer_none || buf_id >= r_buffer_count || !s_buffers[buf_id].valid) {
		return 0;
	}
	return s_buffers[buf_id].slot_size;
}

static qbool MTL_Buf_Create(r_buffer_id buf_id, buffertype_t type, const char *name, int size, void *data, bufferusage_t usage)
{
	qbool is_ring;
	size_t slot_size;

	(void)name;
	if (buf_id <= r_buffer_none || buf_id >= r_buffer_count || size <= 0) {
		return false;
	}
	if (!s_buffers[buf_id].valid) {
		s_active_buffers++;
	}
	is_ring = (usage == bufferusage_once_per_frame || usage == bufferusage_reuse_per_frame);
	slot_size = q1m_null_align_slot(type, (size_t)size);
	memset(&s_buffers[buf_id], 0, sizeof(s_buffers[buf_id]));
	s_buffers[buf_id].valid = true;
	s_buffers[buf_id].is_ring = is_ring;
	s_buffers[buf_id].type = type;
	s_buffers[buf_id].usage = usage;
	s_buffers[buf_id].slot_size = slot_size;
	s_buffers[buf_id].alloc_size = is_ring ? (slot_size * Q1M_NULL_SLOTS) : slot_size;
	if (data) {
		s_buffers[buf_id].slot_updated[s_frame_slot] = true;
		s_buffers[buf_id].last_write_frame[s_frame_slot] = s_stats.frames + 1;
	}
	s_stats.buffers_created++;
	(void)q1m_null_ring_slot_bytes();
	return true;
}

static uintptr_t MTL_Buf_BufferOffset(r_buffer_id buf_id)
{
	if (buf_id <= r_buffer_none || buf_id >= r_buffer_count || !s_buffers[buf_id].valid) {
		return 0;
	}
	return s_buffers[buf_id].is_ring ? (uintptr_t)(s_buffers[buf_id].slot_size * s_frame_slot) : 0;
}

static void MTL_Buf_Bind(r_buffer_id buf_id)
{
	(void)buf_id;
}

static void MTL_Buf_BindBase(r_buffer_id buf_id, unsigned int index)
{
	(void)buf_id;
	(void)index;
}

static void MTL_Buf_BindRange(r_buffer_id buf_id, unsigned int index, ptrdiff_t offset, int size)
{
	(void)index;
	if (buf_id <= r_buffer_none || buf_id >= r_buffer_count || !s_buffers[buf_id].valid) {
		s_stats.ring_violations++;
		return;
	}
	if (offset < 0 || size < 0 || (size_t)offset + (size_t)size > s_buffers[buf_id].alloc_size) {
		s_stats.ring_violations++;
	}
}

static void MTL_Buf_UnBind(buffertype_t type)
{
	(void)type;
}

static void MTL_Buf_Update(r_buffer_id buf_id, int size, void *data)
{
	if (buf_id <= r_buffer_none || buf_id >= r_buffer_count || !s_buffers[buf_id].valid || !data || size < 0) {
		s_stats.ring_violations++;
		return;
	}
	if ((size_t)size > s_buffers[buf_id].slot_size) {
		s_stats.ring_violations++;
		return;
	}
	if (s_buffers[buf_id].is_ring && s_slot_in_flight[s_frame_slot] != 0) {
		s_stats.ring_violations++;
	}
	s_buffers[buf_id].slot_updated[s_frame_slot] = true;
	s_buffers[buf_id].last_write_frame[s_frame_slot] = s_stats.frames + 1;
	s_stats.buffer_updates++;
}

static void MTL_Buf_UpdateSection(r_buffer_id buf_id, ptrdiff_t offset, int size, const void *data)
{
	if (buf_id <= r_buffer_none || buf_id >= r_buffer_count || !s_buffers[buf_id].valid || !data || offset < 0 || size < 0) {
		s_stats.ring_violations++;
		return;
	}
	if ((size_t)offset + (size_t)size > s_buffers[buf_id].slot_size) {
		s_stats.ring_violations++;
		return;
	}
	if (s_buffers[buf_id].is_ring && s_slot_in_flight[s_frame_slot] != 0) {
		s_stats.ring_violations++;
	}
	s_buffers[buf_id].slot_updated[s_frame_slot] = true;
	s_buffers[buf_id].last_write_frame[s_frame_slot] = s_stats.frames + 1;
	s_stats.buffer_updates++;
}

static void MTL_Buf_Resize(r_buffer_id buf_id, int size, void *data)
{
	if (buf_id <= r_buffer_none || buf_id >= r_buffer_count || size <= 0) {
		return;
	}
	(void)MTL_Buf_Create(buf_id, s_buffers[buf_id].type, "resized", size, data, s_buffers[buf_id].usage);
	s_stats.buffer_updates++;
}

static void MTL_Buf_EnsureSize(r_buffer_id buf_id, int size)
{
	if (buf_id <= r_buffer_none || buf_id >= r_buffer_count || size <= 0) {
		return;
	}
	if ((size_t)size > s_buffers[buf_id].slot_size) {
		MTL_Buf_Resize(buf_id, size, NULL);
	}
}

static qbool MTL_Buf_IsValid(r_buffer_id buf_id)
{
	if (buf_id <= r_buffer_none || buf_id >= r_buffer_count) {
		return false;
	}
	return s_buffers[buf_id].valid;
}

static void MTL_Buf_SetElementArray(r_buffer_id buf_id)
{
	(void)buf_id;
}

static void MTL_Buf_Shutdown(void)
{
	memset(s_buffers, 0, sizeof(s_buffers));
	s_active_buffers = 0;
}

#ifdef WITH_RENDERING_TRACE
static void MTL_Buf_PrintState(FILE *debug_frame_out, int debug_frame_depth)
{
	(void)debug_frame_out;
	(void)debug_frame_depth;
}
#endif

static void MTL_InitialiseBufferHandling(api_buffers_t *api)
{
	memset(api, 0, sizeof(*api));
	api->InitialiseState = MTL_Buf_InitialiseState;
	api->StartFrame = MTL_Buf_StartFrame;
	api->EndFrame = MTL_Buf_EndFrame;
	api->FrameReady = MTL_Buf_FrameReady;
	api->Size = MTL_Buf_Size;
	api->Create = MTL_Buf_Create;
	api->BufferOffset = MTL_Buf_BufferOffset;
	api->Bind = MTL_Buf_Bind;
	api->BindBase = MTL_Buf_BindBase;
	api->BindRange = MTL_Buf_BindRange;
	api->UnBind = MTL_Buf_UnBind;
	api->Update = MTL_Buf_Update;
	api->UpdateSection = MTL_Buf_UpdateSection;
	api->Resize = MTL_Buf_Resize;
	api->EnsureSize = MTL_Buf_EnsureSize;
	api->IsValid = MTL_Buf_IsValid;
	api->SetElementArray = MTL_Buf_SetElementArray;
	api->Shutdown = MTL_Buf_Shutdown;
#ifdef WITH_RENDERING_TRACE
	api->PrintState = MTL_Buf_PrintState;
#endif
	api->supported = true;
}

rendering_state_t *R_InitRenderingState(r_state_id state_id, qbool default_state, const char *name, r_vao_id vao)
{
	rendering_state_t *state = &s_states[state_id];

	memset(state, 0, sizeof(*state));
	if (name) {
		strlcpy(state->name, name, sizeof(state->name));
	}
	state->depth.func = r_depthfunc_less;
	state->depth.nearRange = 0;
	state->depth.farRange = 1;
	state->depth.test_enabled = false;
	state->depth.mask_enabled = false;
	state->blendFunc = r_blendfunc_overwrite;
	state->blendingEnabled = false;
	state->currentViewportX = 0;
	state->currentViewportY = 0;
	state->currentViewportWidth = glConfig.vidWidth > 0 ? glConfig.vidWidth : 640;
	state->currentViewportHeight = glConfig.vidHeight > 0 ? glConfig.vidHeight : 480;
	state->cullface.enabled = false;
	state->cullface.mode = r_cullface_back;
	state->line.width = 1.0f;
	state->fog.mode = r_fogmode_disabled;
	state->polygonOffset.option = r_polygonoffset_disabled;
	state->polygonMode = r_polygonmode_fill;
	state->color[0] = state->color[1] = state->color[2] = state->color[3] = 1.0f;
	state->colorMask[0] = state->colorMask[1] = state->colorMask[2] = state->colorMask[3] = true;
	state->pack_alignment = 4;
	state->vao_id = vao;

	if (default_state) {
		state->cullface.mode = r_cullface_front;
		state->cullface.enabled = true;
		state->depth.func = r_depthfunc_lessorequal;
		state->depth.test_enabled = true;
		state->depth.mask_enabled = true;
		state->clearColor[3] = 1.0f;
		state->blendFunc = r_blendfunc_premultiplied_alpha;
		state->framebuffer_srgb = true;
		state->pack_alignment = 1;
	}

	state->initialized = true;
	return state;
}

rendering_state_t *R_CopyRenderingState(r_state_id dest_id, r_state_id original_id, const char *name)
{
	rendering_state_t *dest = &s_states[dest_id];

	*dest = s_states[original_id];
	if (name) {
		strlcpy(dest->name, name, sizeof(dest->name));
	}
	dest->initialized = true;
	return dest;
}

rendering_state_t *R_Init3DSpriteRenderingState(r_state_id state_id, const char *name)
{
	rendering_state_t *state = R_InitRenderingState(state_id, true, name, vao_3dsprites);

	state->fog.mode = r_fogmode_enabled;
	state->blendingEnabled = true;
	state->blendFunc = r_blendfunc_premultiplied_alpha;
	state->cullface.enabled = false;
	return state;
}

void R_ApplyRenderingState(r_state_id state_id)
{
	s_current_state = state_id;
	s_stats.state_applies++;
}

void R_BufferInvalidateBoundState(r_buffer_id ref)
{
	(void)ref;
}

void R_CustomColor(float r, float g, float b, float a)
{
	(void)r;
	(void)g;
	(void)b;
	(void)a;
}

void R_CustomColor4ubv(const byte *color)
{
	(void)color;
}

void R_CustomLineWidth(float width)
{
	(void)width;
}

void R_EnableScissorTest(int x, int y, int width, int height)
{
	(void)x;
	(void)y;
	(void)width;
	(void)height;
}

void R_DisableScissorTest(void)
{
}

void R_ClearColor(float r, float g, float b, float a)
{
	s_clear_color[0] = r;
	s_clear_color[1] = g;
	s_clear_color[2] = b;
	s_clear_color[3] = a;
}

void R_CustomPolygonOffset(r_polygonoffset_t mode)
{
	(void)mode;
}

void R_Viewport(int x, int y, int width, int height)
{
	s_viewport[0] = x;
	s_viewport[1] = y;
	s_viewport[2] = width;
	s_viewport[3] = height;
}

void R_GetViewport(int *view)
{
	if (!view) {
		return;
	}
	memcpy(view, s_viewport, sizeof(s_viewport));
}

void R_SetFullScreenViewport(int x, int y, int width, int height)
{
	s_fullscreen_viewport[0] = x;
	s_fullscreen_viewport[1] = y;
	s_fullscreen_viewport[2] = width;
	s_fullscreen_viewport[3] = height;
}

void R_GetFullScreenViewport(int *viewport)
{
	if (!viewport) {
		return;
	}
	memcpy(viewport, s_fullscreen_viewport, sizeof(s_fullscreen_viewport));
}

void R_InitialiseVAOState(void)
{
	memset(s_vaos, 0, sizeof(s_vaos));
	s_active_vaos = 0;
	s_bound_vao = vao_none;
}

void R_BindVertexArray(r_vao_id vao)
{
	s_bound_vao = vao;
}

void R_GenVertexArray(r_vao_id vao)
{
	if (vao > vao_none && vao < vao_count) {
		if (!s_vaos[vao]) {
			s_active_vaos++;
		}
		s_vaos[vao] = true;
	}
}

qbool R_VertexArrayCreated(r_vao_id vao)
{
	if (vao <= vao_none || vao >= vao_count) {
		return false;
	}
	return s_vaos[vao];
}

qbool R_VAOBound(void)
{
	return s_bound_vao != vao_none;
}

void R_BindVertexArrayElementBuffer(r_buffer_id ref)
{
	(void)ref;
}

void MTL_AllocateStorage(gltexture_t *glt)
{
	if (glt) {
		glt->storage_allocated = true;
	}
}

void MTL_AllocateTextureNames(gltexture_t *glt)
{
	if (glt) {
		if (glt->texnum == 0) {
			s_active_textures++;
		}
		glt->texnum = ++s_next_texnum;
		s_stats.textures_created++;
	}
}

void MTL_UploadTexture(texture_ref ref, int mode, int width, int height, byte *data)
{
	(void)ref;
	(void)mode;
	(void)width;
	(void)height;
	(void)data;
	s_stats.texture_uploads++;
}

qbool MTL_TextureAllocateArrayStorage(gltexture_t *glt)
{
	if (!glt) {
		return false;
	}
	glt->storage_allocated = true;
	glt->is_array = true;
	s_stats.texture_arrays_created++;
	return true;
}

void MTL_ComputeLightmaps(void)
{
	unsigned int i;
	int start;
	qbool any_modified = false;
	q1m_null_pso_key_t ckey;

	if (lightmap_array_size == 0 || !s_surface_todo_data || s_surface_todo_length <= 0) {
		return;
	}
	if (!R_TextureReferenceIsValid(s_lightmap_array) ||
	    !R_TextureReferenceIsValid(s_lightmap_source_array) ||
	    !R_TextureReferenceIsValid(s_lightmap_data_array)) {
		s_stats.draw_violations++;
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

	memset(&ckey, 0, sizeof(ckey));
	ckey.prog = 6;
	q1m_null_pso_touch_key(&ckey);

	if (!buffers.IsValid(r_buffer_frame_constants) ||
	    !buffers.IsValid(r_buffer_brushmodel_lightstyles_ssbo) ||
	    !buffers.IsValid(r_buffer_brushmodel_surfacestolight_ssbo)) {
		s_stats.draw_violations++;
	}

	start = -1;
	for (i = 0; i < lightmap_array_size; ++i) {
		if (lightmaps[i].modified) {
			if (start < 0) {
				start = (int)i;
			}
			lightmaps[i].modified = false;
		}
		else if (start >= 0) {
			s_stats.lightmap_compute_dispatches++;
			start = -1;
		}
	}
	if (start >= 0) {
		s_stats.lightmap_compute_dispatches++;
	}
}

void MTL_LoadParticleTextures(void)
{
	if (R_TextureReferenceIsValid(particletexture_array)) {
		int width = R_TextureWidth(particletexture_array);
		int height = R_TextureHeight(particletexture_array);
		if (width > 0 && height > 0) {
			byte *data = Classic_CreateParticleTexture(width, height);
			s_stats.texture_uploads++;
			renderer.TextureMipmapGenerate(particletexture_array);
			Q_free(data);
		}
	}
}

void MTL_InitialiseAliasModelBatches(void)
{
	s_alias_frame_calls = 0;
	s_alias_pending_std = 0;
	s_alias_pending_alpha = 0;
	s_alias_pending_outlines = 0;
	s_alias_pending_outlines_spec = 0;
	s_alias_pending_shells = 0;
	s_alias_pending_postscene = 0;
	s_alias_pending_postscene_add = 0;
	s_alias_pending_postscene_shells = 0;
}

void MTL_CreateAliasModelVAO(void)
{
	R_GenVertexArray(vao_aliasmodel);
}

void MTL_MakeAlias3DisplayLists(model_t *model)
{
	md3model_t *md3Model;
	md3Header_t *pheader;
	md3Surface_t *surf;
	int surfnum, framenum, v;
	vbo_model_vert_t *vbo;

	if (!model) {
		return;
	}
	md3Model = (md3model_t *)Mod_Extradata(model);
	if (!md3Model) {
		return;
	}
	pheader = MD3_HeaderForModel(md3Model);
	if (!pheader || pheader->numFrames <= 0) {
		return;
	}

	model->vertsInVBO = 0;
	MD3_ForEachSurface(pheader, surf, surfnum) {
		model->vertsInVBO += 3 * surf->numTriangles;
	}
	model->vertsInVBO *= pheader->numFrames;
	if (model->vertsInVBO <= 0) {
		return;
	}
	model->temp_vbo_buffer = vbo = (vbo_model_vert_t *)Q_malloc(sizeof(vbo_model_vert_t) * (size_t)model->vertsInVBO);

	for (framenum = 0, v = 0; framenum < pheader->numFrames; ++framenum) {
		MD3_ForEachSurface(pheader, surf, surfnum) {
			md3St_t *texCoords = MD3_SurfaceTextureCoords(surf);
			ezMd3XyzNormal_t *vertices = MD3_SurfaceVertices(surf);
			md3Triangle_t *triangles = MD3_SurfaceTriangles(surf);
			int triangle, i;

			for (triangle = 0; triangle < surf->numTriangles; ++triangle) {
				for (i = 0; i < 3; ++i, ++v) {
					int idx = triangles[triangle].indexes[i];
					int vertexNumber = framenum * surf->numVerts + idx;
					ezMd3XyzNormal_t *vert = &vertices[vertexNumber];
					memset(&vbo[v], 0, sizeof(vbo[v]));
					VectorCopy(vert->xyz, vbo[v].position);
					VectorCopy(vert->normal, vbo[v].normal);
					vbo[v].texture_coords[0] = texCoords[idx].s;
					vbo[v].texture_coords[1] = texCoords[idx].t;
				}
			}
		}
	}
}

qbool MTL_FramebufferEnabled2D(void)
{
	return (vid_framebuffer.integer == USE_FRAMEBUFFER_3DONLY && s_fb_hud_valid) ? true : false;
}

void MTL_FramebufferSetFiltering(qbool linear)
{
	s_fb_smooth = linear ? true : false;
}

void MTL_ProgramsPrecreate(void)
{
	q1m_null_precreate_2d();
	q1m_null_precreate_3d();
	q1m_null_precreate_post();
	s_stats.programs_precreated++;
}

static void q1m_null_record_hud_draw(uint64_t verts, uint64_t indices)
{
	q1m_null_ensure_encoder();
	s_frame_drawn = true;
	s_stats.hud_draws++;
	s_stats.draws++;
	s_stats.hud_vertices += verts;
	s_stats.hud_indices += indices;
	if (key_dest == key_menu) {
		s_stats.menu_draws++;
	}
	else {
		s_stats.console_draws++;
	}
}

void MTL_HudPrepareImages(void)
{
	Q1M_FrameConstants fc;

	s_hud_program_flags =
		(r_smoothtext.integer ? Q1M_HUD_SMOOTHTEXT : 0) |
		(r_smoothcrosshair.integer ? Q1M_HUD_SMOOTHCROSSHAIR : 0) |
		(r_smoothimages.integer ? Q1M_HUD_SMOOTHIMAGES : 0) |
		(r_smoothalphahack.integer ? Q1M_HUD_ALPHAHACK : 0);

	if (!R_BufferReferenceIsValid(r_buffer_hud_image_vertex_data)) {
		buffers.Create(r_buffer_hud_image_vertex_data, buffertype_vertex, "image-vbo",
			(int)sizeof(imageData.images), imageData.images, bufferusage_once_per_frame);
	}
	if (!R_VertexArrayCreated(vao_hud_images)) {
		R_GenVertexArray(vao_hud_images);
		if (!R_BufferReferenceIsValid(r_buffer_hud_image_index_data)) {
			uint32_t i;
			int len = (int)(MAX_MULTI_IMAGE_BATCH * 5u * sizeof(uint32_t));
			uint32_t *idx = (uint32_t *)Q_malloc((size_t)len);
			for (i = 0; i < MAX_MULTI_IMAGE_BATCH; i++) {
				idx[i * 5u + 0u] = i * 4u + 0u;
				idx[i * 5u + 1u] = i * 4u + 1u;
				idx[i * 5u + 2u] = i * 4u + 2u;
				idx[i * 5u + 3u] = i * 4u + 3u;
				idx[i * 5u + 4u] = 0xFFFFFFFFu;
			}
			buffers.Create(r_buffer_hud_image_index_data, buffertype_index, "image-indexes",
				len, idx, bufferusage_reuse_many_frames);
			Q_free(idx);
		}
	}
	if (imageData.imageCount > 0) {
		buffers.Update(r_buffer_hud_image_vertex_data,
			(int)(sizeof(imageData.images[0]) * (size_t)imageData.imageCount * 4u),
			imageData.images);
	}

	memset(&fc, 0, sizeof(fc));
	fc.r_alphatestfont = gl_alphafont.integer ? 0 : 1;
	if (!R_BufferReferenceIsValid(r_buffer_frame_constants)) {
		buffers.Create(r_buffer_frame_constants, buffertype_uniform, "frameConstants",
			(int)sizeof(fc), &fc, bufferusage_once_per_frame);
	}
	else {
		buffers.Update(r_buffer_frame_constants, (int)sizeof(fc), &fc);
	}
}

void MTL_HudPrepareCircles(void)
{
	if (!R_BufferReferenceIsValid(r_buffer_hud_circle_vertex_data)) {
		buffers.Create(r_buffer_hud_circle_vertex_data, buffertype_vertex, "circle-vbo",
			(int)sizeof(circleData.drawCirclePointData), circleData.drawCirclePointData, bufferusage_once_per_frame);
	}
	else if (circleData.circleCount > 0) {
		buffers.Update(r_buffer_hud_circle_vertex_data,
			(int)((size_t)circleData.circleCount * FLOATS_PER_CIRCLE * sizeof(circleData.drawCirclePointData[0])),
			circleData.drawCirclePointData);
	}
	if (!R_VertexArrayCreated(vao_hud_circles)) {
		R_GenVertexArray(vao_hud_circles);
	}
}

void MTL_HudDrawImages(texture_ref texture, int start, int end)
{
	int smooth = s_hud_program_flags & Q1M_HUD_SMOOTHEVERYTHING;
	uint8_t mixed = (smooth != 0 && smooth != Q1M_HUD_SMOOTHEVERYTHING) ? 1u : 0u;
	uint8_t premult = (s_hud_program_flags & Q1M_HUD_ALPHAHACK) ? 1u : 0u;

	if (start < 0 || end < start || end >= MAX_MULTI_IMAGE_BATCH) {
		s_stats.draw_violations++;
		return;
	}
	R_ApplyRenderingState(r_state_hud_images_glm);
	renderer.TextureUnitBind(0, texture);
	q1m_null_pso_touch(1, r_state_hud_images_glm, mixed, premult);

	if (!buffers.IsValid(r_buffer_hud_image_vertex_data) ||
	    !buffers.IsValid(r_buffer_hud_image_index_data) ||
	    !buffers.IsValid(r_buffer_frame_constants) ||
	    !R_TextureReferenceIsValid(texture)) {
		s_stats.draw_violations++;
	}
	if ((size_t)(end + 1) * 5u * sizeof(uint32_t) > buffers.Size(r_buffer_hud_image_index_data)) {
		s_stats.draw_violations++;
	}
	q1m_null_record_hud_draw((uint64_t)(end - start + 1) * 4u, (uint64_t)(end - start + 1) * 5u);
}

void MTL_HudDrawLines(texture_ref texture, int start, int end)
{
	int smooth = s_hud_program_flags & Q1M_HUD_SMOOTHEVERYTHING;
	uint8_t mixed = (smooth != 0 && smooth != Q1M_HUD_SMOOTHEVERYTHING) ? 1u : 0u;
	uint8_t premult = (s_hud_program_flags & Q1M_HUD_ALPHAHACK) ? 1u : 0u;

	if (start < 0 || end < start) {
		s_stats.draw_violations++;
		return;
	}
	R_ApplyRenderingState(r_state_hud_images_glm);
	renderer.TextureUnitBind(0, texture);
	q1m_null_pso_touch(1, r_state_hud_images_glm, mixed, premult);

	if (!buffers.IsValid(r_buffer_frame_constants) || !R_TextureReferenceIsValid(texture)) {
		s_stats.draw_violations++;
	}
	q1m_null_record_hud_draw((uint64_t)(end - start + 1) * 6u, 0);
}

void MTL_HudDrawPolygons(texture_ref texture, int start, int end)
{
	int smooth = s_hud_program_flags & Q1M_HUD_SMOOTHEVERYTHING;
	uint8_t mixed = (smooth != 0 && smooth != Q1M_HUD_SMOOTHEVERYTHING) ? 1u : 0u;
	uint8_t premult = (s_hud_program_flags & Q1M_HUD_ALPHAHACK) ? 1u : 0u;
	uint64_t verts = 0;
	int i;

	if (start < 0 || end < start || end >= polygonData.polygonCount) {
		s_stats.draw_violations++;
		return;
	}
	R_ApplyRenderingState(r_state_hud_polygons_glm);
	renderer.TextureUnitBind(0, texture);
	q1m_null_pso_touch(1, r_state_hud_polygons_glm, mixed, premult);

	for (i = start; i <= end; i++) {
		verts += (uint64_t)polygonData.polygonVerts[i];
	}
	if (!buffers.IsValid(r_buffer_frame_constants) || !R_TextureReferenceIsValid(texture)) {
		s_stats.draw_violations++;
	}
	q1m_null_record_hud_draw(verts, 0);
}

void MTL_HudDrawCircles(texture_ref texture, int start, int end)
{
	(void)texture;
	if (start < 0) {
		start = 0;
	}
	if (end >= circleData.circleCount) {
		end = circleData.circleCount - 1;
	}
	if (end < start) {
		return;
	}
	R_ApplyRenderingState(r_state_hud_images_glm);
	q1m_null_pso_touch(2, r_state_hud_images_glm, 0, 0);
	if (!buffers.IsValid(r_buffer_hud_circle_vertex_data)) {
		s_stats.draw_violations++;
	}
	q1m_null_record_hud_draw((uint64_t)(end - start + 1) * 40u, 0);
}

void MTL_HudDrawComplete(void)
{
}

void MTL_Shutdown(r_shutdown_mode_t mode)
{
	if (mode == r_shutdown_restart) {
		s_stats.restarts++;
	}
	if (mode != r_shutdown_reload) {
		Q_free(s_world_drawcalls);
		s_world_drawcalls = NULL;
		s_world_max_drawcalls = 0;
		s_world_cur_drawcall = 0;
		s_world_index_count = 0;
		Q_free(s_surface_todo_data);
		s_surface_todo_data = NULL;
		s_surface_todo_length = 0;
		s_max_surface_number = 0;
		R_TextureReferenceInvalidate(s_lightmap_array);
		R_TextureReferenceInvalidate(s_lightmap_source_array);
		R_TextureReferenceInvalidate(s_lightmap_data_array);
		s_lightmap_depth = 0;
		s_sprite_quad_ib_created = false;
		MTL_InitialiseAliasModelBatches();
		memset(s_texture_flags, 0, sizeof(s_texture_flags));
		q1m_null_end_encoder();
	}
	if (s_active && mode != r_shutdown_reload) {
		q1m_null_log_stats(true);
		q1m_null_trace_close();
		q1m_log_summary(mode == r_shutdown_restart ? "restart" : "full");
		if (mode == r_shutdown_full) {
			q1m_null_write_record();
			s_active = false;
		}
	}
	if (mode != r_shutdown_reload) {
		q1m_null_fb_teardown();
	}
}

void MTL_CvarForceRecompile(cvar_t *cvar)
{
	(void)cvar;
	if (!s_frame_active) {
		q1m_null_precreate_2d();
		q1m_null_precreate_3d();
		q1m_null_precreate_post();
		s_stats.pso_cvar_rebuilds++;
	}
	else {
		s_pending_cvar_recompile = true;
	}
}

void MTL_PrintGfxInfo(void)
{
	Com_Printf_State(PRINT_ALL, "q1mtl: %s (%dx%d, swap=%d, pso=%u, pso_after_frame1=%llu)\n",
		(const char *)glConfig.renderer_string,
		glConfig.vidWidth,
		glConfig.vidHeight,
		s_swap_interval,
		s_pso_count,
		(unsigned long long)s_stats.pso_after_frame1);
}

const char *MTL_DescriptiveString(void)
{
	return "Metal (null)";
}

void MTL_Viewport(int x, int y, int width, int height)
{
	R_Viewport(x, y, width, height);
}

void MTL_InvalidateViewport(void)
{
}

void MTL_ApplyRenderingState(r_state_id state)
{
	R_ApplyRenderingState(state);
}

static int q1m_null_sort_flagged(const void *lhs_, const void *rhs_)
{
	const texture_flag_t *t1 = (const texture_flag_t *)lhs_;
	const texture_flag_t *t2 = (const texture_flag_t *)rhs_;
	qbool inc1 = (t1->flags & (1 << s_flagged_type)) != 0;
	qbool inc2 = (t2->flags & (1 << s_flagged_type)) != 0;
	int wd, hd;

	if (inc1 && !inc2) {
		return -1;
	}
	if (!inc1 && inc2) {
		return 1;
	}
	if (!R_TextureReferenceIsValid(t1->ref)) {
		return R_TextureReferenceIsValid(t2->ref) ? 1 : 0;
	}
	if (!R_TextureReferenceIsValid(t2->ref)) {
		return -1;
	}
	wd = R_TextureWidth(t1->ref) - R_TextureWidth(t2->ref);
	if (wd) {
		return wd;
	}
	hd = R_TextureHeight(t1->ref) - R_TextureHeight(t2->ref);
	return hd;
}

static int q1m_null_sort_by_ref(const void *lhs_, const void *rhs_)
{
	const texture_flag_t *t1 = (const texture_flag_t *)lhs_;
	const texture_flag_t *t2 = (const texture_flag_t *)rhs_;
	if (t1->ref.index < t2->ref.index) {
		return -1;
	}
	if (t1->ref.index > t2->ref.index) {
		return 1;
	}
	return 0;
}

static int q1m_null_sort_by_array_ref(const void *lhs_, const void *rhs_)
{
	const texture_flag_t *t1 = (const texture_flag_t *)lhs_;
	const texture_flag_t *t2 = (const texture_flag_t *)rhs_;
	int z1 = memcmp(t1->array_ref, s_zero_array_ref, sizeof(s_zero_array_ref)) == 0;
	int z2 = memcmp(t2->array_ref, s_zero_array_ref, sizeof(s_zero_array_ref)) == 0;
	if (z1 && !z2) {
		return 1;
	}
	if (!z1 && z2) {
		return -1;
	}
	return 0;
}

static qbool q1m_null_skip_tex(model_t *mod, texture_t *tx)
{
	int j;
	if (!tx || !tx->loaded) {
		return true;
	}
	if (tx->anim_next) {
		return false;
	}
	for (j = 0; j < mod->numtexinfo; ++j) {
		if (mod->texinfo[j].texture == tx && mod->texinfo[j].surfaces && !mod->texinfo[j].skippable) {
			return false;
		}
	}
	return true;
}

static void q1m_null_flag_model_textures(model_t *mod)
{
	int i, j;

	if (mod->type == mod_brush) {
		texture_type type = mod->isworldmodel ? TEXTURETYPES_WORLDMODEL : TEXTURETYPES_BRUSHMODEL;
		for (j = 0; j < MAX_SIMPLE_TEXTURES; ++j) {
			if (R_TextureReferenceIsValid(mod->simpletexture[j])) {
				s_texture_flags[mod->simpletexture[j].index].flags |= (1 << TEXTURETYPES_SPRITES);
			}
		}
		for (i = 0; i < mod->numtextures; ++i) {
			texture_t *tx = mod->textures[i];
			if (q1m_null_skip_tex(mod, tx) || !R_TextureReferenceIsValid(tx->gl_texturenum)) {
				continue;
			}
			s_texture_flags[tx->gl_texturenum.index].flags |= (1 << type);
			if (R_TextureReferenceIsValid(tx->fb_texturenum) && R_TexturesAreSameSize(tx->gl_texturenum, tx->fb_texturenum)) {
				s_texture_flags[tx->gl_texturenum.index].subsequent = 1;
			}
		}
	}
	else if (mod->type == mod_sprite) {
		msprite2_t *psprite = (msprite2_t *)Mod_Extradata(mod);
		if (!psprite) {
			return;
		}
		for (j = 0; j < psprite->numframes; ++j) {
			int offset = psprite->frames[j].offset;
			if (offset >= (int)sizeof(msprite2_t) && psprite->frames[j].numframes >= 1) {
				mspriteframe_t *frame = (mspriteframe_t *)((byte *)psprite + offset);
				if (R_TextureReferenceIsValid(frame->gl_texturenum)) {
					s_texture_flags[frame->gl_texturenum.index].flags |= (1 << TEXTURETYPES_SPRITES);
				}
			}
		}
	}
}

static void q1m_null_import_model_textures(model_t *mod)
{
	int i, j;

	for (j = 0; j < MAX_SIMPLE_TEXTURES; ++j) {
		if (R_TextureReferenceIsValid(mod->simpletexture[j])) {
			texture_array_ref_t *ar = &s_texture_flags[mod->simpletexture[j].index].array_ref[TEXTURETYPES_SPRITES];
			mod->simpletexture_array[j] = ar->ref;
			mod->simpletexture_indexes[j] = ar->index;
			mod->simpletexture_scalingS[j] = ar->scale_s;
			mod->simpletexture_scalingT[j] = ar->scale_t;
		}
	}

	if (mod->type == mod_sprite) {
		msprite2_t *psprite = (msprite2_t *)Mod_Extradata(mod);
		if (!psprite) {
			return;
		}
		for (j = 0; j < psprite->numframes; ++j) {
			int offset = psprite->frames[j].offset;
			if (offset >= (int)sizeof(msprite2_t) && psprite->frames[j].numframes >= 1) {
				mspriteframe_t *frame = (mspriteframe_t *)((byte *)psprite + offset);
				if (R_TextureReferenceIsValid(frame->gl_texturenum)) {
					texture_array_ref_t *ar = &s_texture_flags[frame->gl_texturenum.index].array_ref[TEXTURETYPES_SPRITES];
					frame->gl_arraynum = ar->ref;
					frame->gl_arrayindex = ar->index;
					frame->gl_scalingS = ar->scale_s;
					frame->gl_scalingT = ar->scale_t;
				}
			}
		}
	}
	else if (mod->type == mod_brush) {
		texture_type type = mod->isworldmodel ? TEXTURETYPES_WORLDMODEL : TEXTURETYPES_BRUSHMODEL;
		int num_arrays = 0;

		for (i = 0; i < mod->numtextures; ++i) {
			texture_t *tx = mod->textures[i];
			texture_array_ref_t *ar;
			if (q1m_null_skip_tex(mod, tx) || !R_TextureReferenceIsValid(tx->gl_texturenum)) {
				continue;
			}
			ar = &s_texture_flags[tx->gl_texturenum.index].array_ref[type];
			tx->gl_texture_array = ar->ref;
			tx->gl_texture_index = ar->index;
			tx->gl_texture_scaleS = ar->scale_s;
			tx->gl_texture_scaleT = ar->scale_t;
			if (R_TextureReferenceIsValid(tx->fb_texturenum)) {
				s_texture_flags[tx->fb_texturenum.index].flags |= (1 << type);
			}
		}

		for (i = 0; i < mod->numtextures; ++i) {
			texture_t *tex = mod->textures[i];
			qbool seen = false;
			if (!tex) {
				continue;
			}
			tex->next_same_size = -1;
			if (!tex->loaded || !R_TextureReferenceIsValid(tex->gl_texture_array)) {
				continue;
			}
			for (j = i - 1; j >= 0; --j) {
				texture_t *prev = mod->textures[j];
				if (prev && R_TextureReferenceEqual(prev->gl_texture_array, tex->gl_texture_array)) {
					seen = true;
					prev->next_same_size = i;
					break;
				}
			}
			if (!seen && num_arrays < MAX_TEXTURE_ARRAYS_PER_MODEL) {
				mod->texture_array_first[num_arrays] = i;
				mod->texture_arrays[num_arrays] = tex->gl_texture_array;
				tex->size_start = true;
				num_arrays++;
			}
		}
		mod->texture_array_count = num_arrays;
	}
}

static void q1m_null_build_texture_arrays(qbool vid_restart)
{
	int i, j;

	if (!vid_restart) {
		for (i = 0; i < MAX_GLTEXTURES; ++i) {
			if (memcmp(s_zero_array_ref, s_texture_flags[i].array_ref, sizeof(s_zero_array_ref)) == 0) {
				break;
			}
			for (j = 0; j < TEXTURETYPES_COUNT; ++j) {
				if (R_TextureReferenceIsValid(s_texture_flags[i].array_ref[j].ref)) {
					R_DeleteTextureArray(&s_texture_flags[i].array_ref[j].ref);
				}
			}
		}
	}
	memset(s_texture_flags, 0, sizeof(s_texture_flags));
	for (i = 0; i < MAX_GLTEXTURES; ++i) {
		s_texture_flags[i].ref.index = (unsigned int)i;
	}
	R_ClearModelTextureData();

	if (cls.state == ca_disconnected) {
		return;
	}

	for (i = 1; i < MAX_MODELS; ++i) {
		model_t *mod = cl.model_precache[i];
		if (mod && (mod == cl.worldmodel || !mod->isworldmodel)) {
			q1m_null_flag_model_textures(mod);
		}
	}
	QMB_FlagTexturesForArray(s_texture_flags);
	R_FlagChatIconTexturesForArray(s_texture_flags);
	VX_FlagTexturesForArray(s_texture_flags);
	if (R_TextureReferenceIsValid(particletexture)) {
		s_texture_flags[particletexture.index].flags |= (1 << TEXTURETYPES_SPRITES);
	}

	for (s_flagged_type = 0; s_flagged_type < TEXTURETYPES_COUNT; ++s_flagged_type) {
		qsort(s_texture_flags, MAX_GLTEXTURES, sizeof(s_texture_flags[0]), q1m_null_sort_flagged);
		for (i = 0; i < MAX_GLTEXTURES; ++i) {
			int w, h, end, depth, k, slice;
			char name[64];
			texture_ref array_ref;

			if (!(s_texture_flags[i].flags & (1 << s_flagged_type))) {
				continue;
			}
			w = R_TextureWidth(s_texture_flags[i].ref);
			h = R_TextureHeight(s_texture_flags[i].ref);
			depth = 1 + s_texture_flags[i].subsequent;
			end = i;
			for (k = i + 1; k < MAX_GLTEXTURES; ++k) {
				if (!(s_texture_flags[k].flags & (1 << s_flagged_type))) {
					break;
				}
				if (s_flagged_type != TEXTURETYPES_SPRITES &&
				    (R_TextureWidth(s_texture_flags[k].ref) != w || R_TextureHeight(s_texture_flags[k].ref) != h)) {
					break;
				}
				if (s_flagged_type == TEXTURETYPES_SPRITES) {
					w = max(w, R_TextureWidth(s_texture_flags[k].ref));
					h = max(h, R_TextureHeight(s_texture_flags[k].ref));
				}
				depth += 1 + s_texture_flags[k].subsequent;
				end = k;
			}
			snprintf(name, sizeof(name), "null_arr_%d_%d[%dx%dx%d]", s_flagged_type, i, w, h, depth);
			array_ref = R_CreateTextureArray(name, w > 0 ? w : 1, h > 0 ? h : 1, depth, TEX_MIPMAP | TEX_ALPHA);
			slice = 0;
			for (k = i; k <= end; ++k) {
				s_texture_flags[k].array_ref[s_flagged_type].ref = array_ref;
				s_texture_flags[k].array_ref[s_flagged_type].index = slice;
				s_texture_flags[k].array_ref[s_flagged_type].scale_s = w > 0 ? (float)R_TextureWidth(s_texture_flags[k].ref) / (float)w : 1.0f;
				s_texture_flags[k].array_ref[s_flagged_type].scale_t = h > 0 ? (float)R_TextureHeight(s_texture_flags[k].ref) / (float)h : 1.0f;
				slice += 1 + s_texture_flags[k].subsequent;
				s_stats.texture_uploads++;
			}
			i = end;
		}
	}

	qsort(s_texture_flags, MAX_GLTEXTURES, sizeof(s_texture_flags[0]), q1m_null_sort_by_ref);
	QMB_ImportTextureArrayReferences(s_texture_flags);
	R_ImportChatIconTextureArrayReferences(s_texture_flags);
	VX_ImportTextureArrayReferences(s_texture_flags);
	if (R_TextureReferenceIsValid(particletexture)) {
		texture_array_ref_t *ar = &s_texture_flags[particletexture.index].array_ref[TEXTURETYPES_SPRITES];
		if (R_TextureReferenceIsValid(ar->ref)) {
			int w = R_TextureWidth(ar->ref);
			int h = R_TextureHeight(ar->ref);
			if (w > 0 && h > 0) {
				particletexture_array = ar->ref;
				particletexture_array_xpos_tr = ((float)w - 1.0f) / (float)w;
				particletexture_array_ypos_tr = ((float)h - 1.0f) / (float)h;
				particletexture_array_max_s = (float)min(w, h) / (float)w;
				particletexture_array_max_t = (float)min(w, h) / (float)h;
				particletexture_array_index = ar->index;
			}
		}
	}
	for (i = 1; i < MAX_MODELS; ++i) {
		if (cl.model_precache[i]) {
			q1m_null_import_model_textures(cl.model_precache[i]);
		}
	}

	qsort(s_texture_flags, MAX_GLTEXTURES, sizeof(s_texture_flags[0]), q1m_null_sort_by_array_ref);
	for (i = 0; i < MAX_GLTEXTURES; ++i) {
		qbool any = false;
		for (j = 0; j < TEXTURETYPES_COUNT; ++j) {
			if (R_TextureReferenceIsValid(s_texture_flags[i].array_ref[j].ref)) {
				R_GenerateMipmapsIfNeeded(s_texture_flags[i].array_ref[j].ref);
				if (j == TEXTURETYPES_BRUSHMODEL) {
					R_DeleteTexture(&s_texture_flags[i].ref);
				}
				any = true;
			}
		}
		if (!any) {
			break;
		}
	}
}

void MTL_PrepareModelRendering(qbool vid_restart)
{
	q1m_null_build_texture_arrays(vid_restart);
	if (cls.state != ca_disconnected) {
		R_CreateInstanceVBO();
		R_CreateAliasModelVBO();
		R_BrushModelCreateVBO();
		if (R_BufferReferenceIsValid(r_buffer_brushmodel_vertex_data) && R_BufferReferenceIsValid(r_buffer_brushmodel_index_data)) {
			R_GenVertexArray(vao_brushmodel);
			if (cl.worldmodel && cl.worldmodel->numsurfaces > 0) {
				Q1M_ModelSurface *surfs = (Q1M_ModelSurface *)Q_malloc((size_t)cl.worldmodel->numsurfaces * sizeof(Q1M_ModelSurface));
				buffers.Create(r_buffer_brushmodel_surface_data, buffertype_storage, "brushmodel-surfs",
					(int)((size_t)cl.worldmodel->numsurfaces * sizeof(Q1M_ModelSurface)), surfs, bufferusage_constant_data);
				Q_free(surfs);
			}
		}
	}
	renderer.ProgramsInitialise();
}

void MTL_PrepareAliasModel(model_t *model, aliashdr_t *hdr)
{
	GL_PrepareAliasModel(model, hdr);
}

void MTL_DrawSky(void)
{
}

static void q1m_null_check_world_drawcalls(void)
{
	if (s_world_cur_drawcall >= s_world_max_drawcalls) {
		s_world_max_drawcalls += Q1M_NULL_DRAWCALL_INC;
		s_world_drawcalls = (q1m_null_world_drawcall_t *)Q_realloc(
			s_world_drawcalls, sizeof(q1m_null_world_drawcall_t) * (size_t)s_world_max_drawcalls);
	}
}

static q1m_null_world_drawcall_t *q1m_null_next_world_drawcall(q1m_null_world_type_t type)
{
	q1m_null_world_drawcall_t *prev = &s_world_drawcalls[s_world_cur_drawcall];
	q1m_null_world_drawcall_t *cur;

	if (prev->batch_count == 0) {
		prev->type = type;
		return prev;
	}
	s_world_cur_drawcall++;
	q1m_null_check_world_drawcalls();
	cur = &s_world_drawcalls[s_world_cur_drawcall];
	memset(cur, 0, sizeof(*cur));
	cur->type = type;
	return cur;
}

static q1m_null_world_req_t *q1m_null_next_world_req(model_t *model, float alpha, int num_textures, int first_texture, qbool poly_offset, qbool caustics, qbool is_alpha_tested)
{
	q1m_null_world_drawcall_t *dc = &s_world_drawcalls[s_world_cur_drawcall];
	q1m_null_world_type_t want = (alpha == 0.0f) ? q1m_null_world_opaque : q1m_null_world_alpha;
	q1m_null_world_req_t *req;
	float mv[16];

	R_GetModelviewMatrix(mv);
	if (dc->type != want) {
		dc = q1m_null_next_world_drawcall(want);
	}
	if (dc->sampler_mappings >= Q1M_MAX_SAMPLER_MAPPINGS || dc->batch_count >= Q1M_MAX_WORLDMODEL_BATCH) {
		dc = q1m_null_next_world_drawcall(dc->type);
	}
	req = &dc->reqs[dc->batch_count];
	memset(req, 0, sizeof(*req));
	memcpy(req->mv_matrix, mv, sizeof(req->mv_matrix));
	req->alpha = alpha;
	req->sampler_base = dc->sampler_mappings - first_texture;
	req->sampler_count = min(num_textures, Q1M_MAX_SAMPLER_MAPPINGS - dc->sampler_mappings);
	req->flags = (caustics && r_refdef2.drawCaustics) ? Q1M_EZQ_SURFACE_UNDERWATER : 0;
	req->polygon_offset = poly_offset;
	req->worldmodel = model ? model->isworldmodel : false;
	req->model = model;
	req->first_texture = first_texture;
	req->is_alpha_tested = is_alpha_tested;
	req->first_index = s_world_index_count;
	req->base_instance = (uint32_t)dc->batch_count;
	dc->sampler_mappings += req->sampler_count;
	dc->batch_count++;
	return req;
}

static qbool q1m_null_assign_world_tex(int texture_num, texture_t *tex)
{
	q1m_null_world_drawcall_t *dc = &s_world_drawcalls[s_world_cur_drawcall];
	q1m_null_world_req_t *req = &dc->reqs[dc->batch_count - 1];
	int idx = req->sampler_base + texture_num;
	int i, samp = -1;

	if (idx < 0 || idx >= Q1M_MAX_SAMPLER_MAPPINGS) {
		return false;
	}
	for (i = 0; i < dc->material_samplers; ++i) {
		if (R_TextureReferenceEqual(tex->gl_texture_array, dc->allocated_samplers[i])) {
			samp = i;
			break;
		}
	}
	if (samp < 0) {
		if (dc->material_samplers >= Q1M_MAX_MATERIAL_SAMPLERS) {
			(void)q1m_null_next_world_drawcall(dc->type);
			return false;
		}
		samp = dc->material_samplers++;
		dc->allocated_samplers[samp] = tex->gl_texture_array;
	}
	dc->mappings[idx].sampler = samp;
	dc->mappings[idx].layer = (float)tex->gl_texture_index;
	dc->mappings[idx].flags = (R_TextureReferenceIsValid(tex->fb_texturenum) && tex->isLumaTexture) ? Q1M_EZQ_SURFACE_HAS_LUMA : 0;
	dc->mappings[idx].flags |= (R_TextureReferenceIsValid(tex->fb_texturenum) && !tex->isLumaTexture) ? Q1M_EZQ_SURFACE_HAS_FB : 0;
	dc->mappings[idx].flags |= (R_TextureReferenceIsValid(tex->fb_texturenum) && tex->isAlphaTested) ? Q1M_EZQ_SURFACE_ALPHATEST : 0;
	dc->mappings[idx].flags |= tex->isLitTurb ? Q1M_EZQ_SURFACE_LIT_TURB : 0;
	dc->mappings[idx].padding = 0;
	return true;
}

static void q1m_null_append_surf_indices(q1m_null_world_req_t *req, msurface_t *surf)
{
	glpoly_t *poly;
	int v;

	if (surf->flags & SURF_DRAWSKY) {
		req->sky_surfs++;
	}
	if (surf->flags & SURF_DRAWTURB) {
		req->turb_surfs++;
	}
	for (poly = surf->polys; poly; poly = poly->next) {
		int n = poly->numverts;
		if (s_world_index_count + 1u + (uint32_t)n > (uint32_t)modelIndexMaximum) {
			continue;
		}
		if (req->count) {
			modelIndexes[s_world_index_count++] = 0xFFFFFFFFu;
			req->count++;
		}
		for (v = 0; v < n; ++v) {
			modelIndexes[s_world_index_count++] = poly->vbo_start + (GLuint)v;
			req->count++;
		}
	}
}

void MTL_DrawBrushModel(entity_t *ent, qbool polygonOffset, qbool caustics);

void MTL_DrawWorld(void)
{
	entity_t ent;

	if (!cl.worldmodel) {
		return;
	}
	if (!R_BufferReferenceIsValid(r_buffer_brushmodel_drawcall_data)) {
		buffers.Create(r_buffer_brushmodel_drawcall_data, buffertype_storage, "ssbo_worldcvars",
			(int)(sizeof(s_world_drawcalls[0].calls) * Q1M_NULL_DRAWCALL_INC), NULL, bufferusage_once_per_frame);
	}
	if (!R_BufferReferenceIsValid(r_buffer_brushmodel_worldsamplers_ssbo)) {
		buffers.Create(r_buffer_brushmodel_worldsamplers_ssbo, buffertype_storage, "ssbo_worldsamplers",
			(int)(sizeof(s_world_drawcalls[0].mappings) * Q1M_NULL_DRAWCALL_INC), NULL, bufferusage_once_per_frame);
	}
	s_world_cur_drawcall = 0;
	s_world_index_count = 0;
	q1m_null_check_world_drawcalls();
	memset(s_world_drawcalls, 0, sizeof(s_world_drawcalls[0]) * (size_t)s_world_max_drawcalls);

	memset(&ent, 0, sizeof(ent));
	ent.model = cl.worldmodel;
	MTL_DrawBrushModel(&ent, false, false);
}

void MTL_DrawAliasFrame(entity_t *ent, model_t *model, int pose1, int pose2, texture_ref texture, texture_ref fb_texture, qbool outline, int effects, int render_effects, float lerpfrac)
{
	qbool alpha_blend = ent && ent->alpha > 0.0f && ent->alpha < 1.0f;
	qbool additive = (render_effects & RF_ADDITIVEBLEND) != 0;
	qbool postscene = additive || ((render_effects & RF_WEAPONMODEL) != 0 && alpha_blend);
	qbool shell = (effects & (EF_BLUE | EF_RED | EF_GREEN)) != 0 &&
		R_TextureReferenceIsValid(shelltexture) &&
		Ruleset_AllowPowerupShell(model);

	(void)pose1;
	(void)pose2;
	(void)texture;
	(void)fb_texture;
	(void)lerpfrac;

	if (s_alias_frame_calls >= Q1M_NULL_MAX_ALIAS_CALLS) {
		s_stats.draw_violations++;
		return;
	}
	memset(&s_alias_models[s_alias_frame_calls], 0, sizeof(s_alias_models[0]));
	s_alias_frame_calls++;
	if ((uint64_t)s_alias_frame_calls > s_stats.alias_max_calls) {
		s_stats.alias_max_calls = (uint64_t)s_alias_frame_calls;
	}

	if (additive) {
		s_alias_pending_postscene_add++;
		shell = false;
		outline = false;
	}
	else if (postscene) {
		s_alias_pending_postscene++;
		outline = false;
	}
	else if (alpha_blend) {
		s_alias_pending_alpha++;
		outline = false;
	}
	else {
		s_alias_pending_std++;
	}

	if (shell) {
		if (postscene) {
			s_alias_pending_postscene_shells++;
		}
		else {
			s_alias_pending_shells++;
		}
	}

	if (outline) {
		s_alias_pending_outlines++;
	}
	if ((render_effects & RF_PLAYERMODEL) && (render_effects & RF_BEHINDWALL) &&
	    (cls.demoplayback || cls.mvdplayback) && gl_spec_xray.value) {
		s_alias_pending_outlines_spec++;
	}
}

void MTL_DrawAlias3Model(entity_t *ent, qbool outline, qbool additive_pass)
{
	if (!ent || !ent->model) {
		return;
	}
	MTL_DrawAliasFrame(ent, ent->model, 0, 0, null_texture_reference, null_texture_reference,
		outline, ent->effects, ent->renderfx | (additive_pass ? RF_ADDITIVEBLEND : 0), 0.0f);
}

void MTL_DrawAliasModelShadow(entity_t *ent)
{
	(void)ent;
}

void MTL_DrawAliasModelPowerupShell(entity_t *ent)
{
	(void)ent;
}

void MTL_DrawAlias3ModelPowerupShell(entity_t *ent)
{
	(void)ent;
}

void MTL_DrawSpriteModel(entity_t *ent)
{
	vec3_t right, up;
	mspriteframe_t *frame;
	msprite2_t *psprite;
	r_sprite3d_vert_t *vert;

	if (!ent || !ent->model) {
		return;
	}
	psprite = (msprite2_t *)Mod_Extradata(ent->model);
	if (!psprite) {
		return;
	}
	frame = R_GetSpriteFrame(ent, psprite);
	if (!frame || !R_TextureReferenceIsValid(frame->gl_arraynum)) {
		return;
	}
	if (psprite->type == SPR_ORIENTED) {
		AngleVectors(ent->angles, NULL, right, up);
	}
	else if (psprite->type == SPR_FACING_UPRIGHT) {
		vec3_t forward;
		VectorSubtract(ent->origin, r_origin, forward);
		forward[2] = 0.0f;
		VectorNormalize(forward);
		right[0] = forward[1];
		right[1] = -forward[0];
		right[2] = 0.0f;
		up[0] = 0.0f;
		up[1] = 0.0f;
		up[2] = 1.0f;
	}
	else {
		VectorCopy(vup, up);
		VectorCopy(vright, right);
	}
	vert = R_Sprite3DAddEntrySpecific(SPRITE3D_ENTITIES, 4, frame->gl_arraynum, frame->gl_arrayindex);
	if (vert) {
		R_Sprite3DRender(vert, ent->origin, up, right, frame->up, frame->down, frame->left, frame->right,
			frame->gl_scalingS, frame->gl_scalingT, frame->gl_arrayindex);
	}
}

void MTL_DrawSimpleItem(model_t *model, int skin, vec3_t origin, float scale, vec3_t up, vec3_t right)
{
	r_sprite3d_vert_t *vert;

	if (!model || skin < 0 || skin >= MAX_SIMPLE_TEXTURES) {
		return;
	}
	vert = R_Sprite3DAddEntrySpecific(SPRITE3D_ENTITIES, 4, model->simpletexture_array[skin], model->simpletexture_indexes[skin]);
	if (vert) {
		R_Sprite3DRender(vert, origin, up, right, scale, -scale, -scale, scale,
			model->simpletexture_scalingS[skin], model->simpletexture_scalingT[skin], model->simpletexture_indexes[skin]);
	}
}

void MTL_DrawClassicParticles(int num_particles)
{
	r_sprite3d_vert_t *vert;

	if (num_particles <= 0) {
		return;
	}
	if (num_particles > ABSOLUTE_MAX_PARTICLES) {
		num_particles = ABSOLUTE_MAX_PARTICLES;
	}
	R_Sprite3DInitialiseBatch(SPRITE3D_PARTICLES_CLASSIC, r_state_particles_classic,
		particletexture_array, particletexture_array_index, r_primitive_triangles);
	vert = R_Sprite3DAddEntry(SPRITE3D_PARTICLES_CLASSIC, num_particles * 3);
	if (vert) {
		memcpy(vert, glvertices, (size_t)num_particles * 3u * sizeof(glvertices[0]));
	}
}

static void q1m_null_set_coords(glm_image_t *targ, float x1, float y1, float x2, float y2,
                                float s, float s_width, float t, float t_height, int flags)
{
	float v1[4] = { x1, y1, 0.0f, 1.0f };
	float v2[4] = { x2, y2, 0.0f, 1.0f };

	R_MultiplyVector(cachedMatrix, v1, v1);
	R_MultiplyVector(cachedMatrix, v2, v2);

	targ[0].pos[0] = v1[0]; targ[0].tex[0] = s;
	targ[1].pos[0] = v1[0]; targ[1].tex[0] = s;
	targ[2].pos[0] = v2[0]; targ[2].tex[0] = s + s_width;
	targ[3].pos[0] = v2[0]; targ[3].tex[0] = s + s_width;

	targ[0].pos[1] = v1[1]; targ[0].tex[1] = t;
	targ[1].pos[1] = v2[1]; targ[1].tex[1] = t + t_height;
	targ[2].pos[1] = v1[1]; targ[2].tex[1] = t;
	targ[3].pos[1] = v2[1]; targ[3].tex[1] = t + t_height;

	targ[0].flags = targ[1].flags = targ[2].flags = targ[3].flags = flags;
}

void MTL_DrawImage(float x, float y, float width, float height, float tex_s, float tex_t, float tex_width, float tex_height, byte *color, int flags)
{
	float alpha;
	glm_image_t *img;

	if (!color || imageData.imageCount >= MAX_MULTI_IMAGE_BATCH) {
		return;
	}
	img = &imageData.images[imageData.imageCount * 4];
	alpha = ((float)color[3] * overall_alpha) / 255.0f;
	img[0].colour[0] = img[1].colour[0] = img[2].colour[0] = img[3].colour[0] = (byte)((float)color[0] * alpha);
	img[0].colour[1] = img[1].colour[1] = img[2].colour[1] = img[3].colour[1] = (byte)((float)color[1] * alpha);
	img[0].colour[2] = img[1].colour[2] = img[2].colour[2] = img[3].colour[2] = (byte)((float)color[2] * alpha);
	img[0].colour[3] = img[1].colour[3] = img[2].colour[3] = img[3].colour[3] = (byte)((float)color[3] * overall_alpha);
	q1m_null_set_coords(img, x, y, x + width, y + height, tex_s, tex_width, tex_t, tex_height, flags);
	imageData.imageCount++;
}

void MTL_DrawRectangle(float x, float y, float width, float height, byte *color)
{
	texture_ref solid_texture;
	float s, t, alpha;
	glm_image_t *img;

	if (!color || imageData.imageCount >= MAX_MULTI_IMAGE_BATCH) {
		return;
	}
	Atlas_SolidTextureCoordinates(&solid_texture, &s, &t);
	if (!R_LogCustomImageTypeWithTexture(imagetype_image, imageData.imageCount, solid_texture)) {
		return;
	}
	img = &imageData.images[imageData.imageCount * 4];
	alpha = ((float)color[3] * overall_alpha) / 255.0f;
	img[0].colour[0] = img[1].colour[0] = img[2].colour[0] = img[3].colour[0] = (byte)((float)color[0] * alpha);
	img[0].colour[1] = img[1].colour[1] = img[2].colour[1] = img[3].colour[1] = (byte)((float)color[1] * alpha);
	img[0].colour[2] = img[1].colour[2] = img[2].colour[2] = img[3].colour[2] = (byte)((float)color[2] * alpha);
	img[0].colour[3] = img[1].colour[3] = img[2].colour[3] = img[3].colour[3] = (byte)((float)color[3] * overall_alpha);
	q1m_null_set_coords(img, x, y, x + width, y + height, s, 0.0f, t, 0.0f, Q1M_IMAGEPROG_FLAGS_TEXTURE);
	imageData.imageCount++;
}

void MTL_AdjustImages(int first, int last, float x_offset)
{
	int i;

	if (first < 0) {
		first = 0;
	}
	if (last > imageData.imageCount) {
		last = imageData.imageCount;
	}
	for (i = first; i < last; i++) {
		imageData.images[i * 4 + 0].pos[0] += x_offset;
		imageData.images[i * 4 + 1].pos[0] += x_offset;
		imageData.images[i * 4 + 2].pos[0] += x_offset;
		imageData.images[i * 4 + 3].pos[0] += x_offset;
	}
}

void MTL_DrawDisc(void)
{
}

void MTL_UploadLightmap(int textureUnit, int lightmapnum)
{
	const lightmap_data_t *lm;

	(void)textureUnit;
	if (lightmapnum < 0 || (unsigned int)lightmapnum >= lightmap_array_size || !R_TextureReferenceIsValid(s_lightmap_array)) {
		s_stats.draw_violations++;
		return;
	}
	lm = &lightmaps[lightmapnum];
	if (lm->change_area.h == 0 || lm->change_area.t + lm->change_area.h > (unsigned int)LIGHTMAP_HEIGHT) {
		s_stats.draw_violations++;
		return;
	}
	s_stats.lightmap_dirty_uploads++;
	s_stats.texture_uploads++;
}

void MTL_LightmapFrameInit(void)
{
	if (s_surface_todo_data && s_surface_todo_length > 0) {
		memset(s_surface_todo_data, 0, (size_t)s_surface_todo_length);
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

void MTL_CreateLightmapTextures(void)
{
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
	Q_free(s_surface_todo_data);
	s_surface_todo_data = s_surface_todo_length > 0 ? (unsigned int *)Q_malloc((size_t)s_surface_todo_length) : NULL;
	if (s_surface_todo_length > 0) {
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
	if (R_TextureReferenceIsValid(s_lightmap_array) &&
	    R_TextureReferenceIsValid(s_lightmap_source_array) &&
	    R_TextureReferenceIsValid(s_lightmap_data_array) &&
	    s_lightmap_depth >= lightmap_array_size) {
		for (i = 0; i < lightmap_array_size; ++i) {
			lightmaps[i].gl_texref = s_lightmap_array;
		}
		return;
	}
	if (R_TextureReferenceIsValid(s_lightmap_array)) {
		R_DeleteTextureArray(&s_lightmap_array);
	}
	if (R_TextureReferenceIsValid(s_lightmap_source_array)) {
		R_DeleteTextureArray(&s_lightmap_source_array);
	}
	if (R_TextureReferenceIsValid(s_lightmap_data_array)) {
		R_DeleteTextureArray(&s_lightmap_data_array);
	}
	renderer.TexturesCreate(texture_type_2d_array, 1, &s_lightmap_array);
	if (!R_TextureReferenceIsValid(s_lightmap_array)) {
		return;
	}
	R_SetTextureArraySize(s_lightmap_array, LIGHTMAP_WIDTH, LIGHTMAP_HEIGHT, (int)lightmap_array_size, 4);
	gltextures[s_lightmap_array.index].storage_allocated = true;

	renderer.TexturesCreate(texture_type_2d_array, 1, &s_lightmap_source_array);
	if (R_TextureReferenceIsValid(s_lightmap_source_array)) {
		R_SetTextureArraySize(s_lightmap_source_array, LIGHTMAP_WIDTH, LIGHTMAP_HEIGHT, (int)lightmap_array_size, 16);
		gltextures[s_lightmap_source_array.index].storage_allocated = true;
	}
	renderer.TexturesCreate(texture_type_2d_array, 1, &s_lightmap_data_array);
	if (R_TextureReferenceIsValid(s_lightmap_data_array)) {
		R_SetTextureArraySize(s_lightmap_data_array, LIGHTMAP_WIDTH, LIGHTMAP_HEIGHT, (int)lightmap_array_size, 16);
		gltextures[s_lightmap_data_array.index].storage_allocated = true;
	}

	s_lightmap_depth = lightmap_array_size;
	s_stats.lightmap_slices = (uint64_t)lightmap_array_size;
	for (i = 0; i < lightmap_array_size; ++i) {
		lightmaps[i].gl_texref = s_lightmap_array;
	}
}

void MTL_BuildLightmap(int lightmapnum)
{
	if (lightmapnum < 0 || (unsigned int)lightmapnum >= lightmap_array_size) {
		s_stats.draw_violations++;
		return;
	}
	s_stats.lightmap_builds++;
	s_stats.texture_uploads += 3;
}

void MTL_InvalidateLightmapTextures(void)
{
	R_TextureReferenceInvalidate(s_lightmap_array);
	R_TextureReferenceInvalidate(s_lightmap_source_array);
	R_TextureReferenceInvalidate(s_lightmap_data_array);
	s_lightmap_depth = 0;
}

void MTL_LightmapShutdown(void)
{
	Q_free(s_surface_todo_data);
	s_surface_todo_data = NULL;
	s_surface_todo_length = 0;
	s_max_surface_number = 0;
	R_TextureReferenceInvalidate(s_lightmap_array);
	R_TextureReferenceInvalidate(s_lightmap_source_array);
	R_TextureReferenceInvalidate(s_lightmap_data_array);
	s_lightmap_depth = 0;
}

void MTL_SetupGL(void)
{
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

void MTL_DrawBrushModel(entity_t *ent, qbool polygonOffset, qbool caustics)
{
	model_t *model = ent ? ent->model : NULL;
	q1m_null_world_req_t *req;
	int i;

	if (!model || !s_world_drawcalls) {
		return;
	}
	if (model->drawflat_chain) {
		msurface_t *surf = model->drawflat_chain;
		req = q1m_null_next_world_req(model, ent->alpha, 0, 0, false, false, false);
		while (surf) {
			q1m_null_append_surf_indices(req, surf);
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
		req = q1m_null_next_world_req(model, ent->alpha, 1, i, polygonOffset, caustics, tex->isAlphaTested);
		tex = R_TextureAnimation(ent, tex);
		if (!q1m_null_assign_world_tex(i, tex)) {
			req = q1m_null_next_world_req(model, ent->alpha, 1, i, polygonOffset, caustics, tex->isAlphaTested);
			q1m_null_assign_world_tex(i, tex);
		}
		surf = model->textures[i]->texturechain;
		while (surf) {
			q1m_null_append_surf_indices(req, surf);
			surf = surf->texturechain;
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

void MTL_ClearRenderingSurface(qbool clear_color)
{
	if (clear_color) {
		s_explicit_clear_color = true;
	}
	s_stats.clears++;
}

void MTL_DrawWaterSurfaces(void)
{
	msurface_t *surf;
	float alpha;

	if (!waterchain || !s_world_drawcalls) {
		waterchain = NULL;
		return;
	}
	alpha = r_refdef2.wateralpha;
	for (surf = waterchain; surf; surf = surf->texturechain) {
		texture_t *tex = R_TextureAnimation(NULL, surf->texinfo->texture);
		q1m_null_world_req_t *req;
		if (!tex || !R_TextureReferenceIsValid(tex->gl_texture_array)) {
			continue;
		}
		req = q1m_null_next_world_req(NULL, alpha, 1, surf->texinfo->miptex, false, false, tex->isAlphaTested);
		if (!q1m_null_assign_world_tex(surf->texinfo->miptex, tex)) {
			req = q1m_null_next_world_req(NULL, alpha, 1, surf->texinfo->miptex, false, false, tex->isAlphaTested);
			q1m_null_assign_world_tex(surf->texinfo->miptex, tex);
		}
		q1m_null_append_surf_indices(req, surf);
	}
	waterchain = NULL;
}

void MTL_ScreenDrawStart(void)
{
	q1m_null_end_encoder();
	if (vid_framebuffer.integer != 0) {
		int w = VID_ScaledWidth3D();
		int h = VID_ScaledHeight3D();
		if (w <= 0) {
			w = glConfig.vidWidth > 0 ? glConfig.vidWidth : 640;
		}
		if (h <= 0) {
			h = glConfig.vidHeight > 0 ? glConfig.vidHeight : 480;
		}
		q1m_null_fb_ensure_std((uint32_t)w, (uint32_t)h);
		if (vid_framebuffer.integer == USE_FRAMEBUFFER_3DONLY) {
			q1m_null_fb_ensure_hud();
		}
		s_null_target = s_fb_std_valid ? 1 : 0;
	}
	else {
		s_null_target = 0;
	}
	s_stats.passes++;
}

void MTL_EnsureFinished(void)
{
}

void MTL_Begin2DRendering(void)
{
	if (vid_framebuffer.integer == USE_FRAMEBUFFER_3DONLY) {
		q1m_null_end_encoder();
		q1m_null_fb_ensure_hud();
		if (s_fb_hud_valid) {
			s_null_target = 2;
			s_fb_hud_used = true;
		}
	}
}

qbool MTL_IsFramebufferEnabled3D(void)
{
	return (vid_framebuffer.integer != 0 && s_fb_std_valid) ? true : false;
}

static void q1m_null_draw_world_type(q1m_null_world_type_t type)
{
	int draw, i;
	qbool alphablended = (type == q1m_null_world_alpha);

	if (!s_world_drawcalls || s_world_index_count == 0) {
		return;
	}
	for (draw = 0; draw <= s_world_cur_drawcall; ++draw) {
		q1m_null_world_drawcall_t *dc = &s_world_drawcalls[draw];
		if (!dc->batch_count || dc->type != type) {
			continue;
		}
		for (i = 0; i < dc->batch_count; ++i) {
			const q1m_null_world_req_t *req = &dc->reqs[i];
			r_state_id state_id;
			q1m_null_pso_key_t pkey;

			if (req->count == 0) {
				continue;
			}
			if (alphablended && req->polygon_offset) {
				state_id = r_state_alpha_surfaces_offset_glm;
			}
			else if (alphablended) {
				state_id = r_state_alpha_surfaces_glm;
			}
			else if (req->polygon_offset) {
				state_id = r_state_opaque_surfaces_offset_glm;
			}
			else {
				state_id = r_state_opaque_surfaces_glm;
			}
			R_ApplyRenderingState(state_id);
			q1m_null_fill_world_pso_key(state_id, alphablended, req->is_alpha_tested, &pkey);
			q1m_null_pso_touch_key(&pkey);

			if (!buffers.IsValid(r_buffer_brushmodel_vertex_data) ||
			    !buffers.IsValid(r_buffer_brushmodel_index_data) ||
			    !buffers.IsValid(r_buffer_frame_constants) ||
			    !buffers.IsValid(r_buffer_brushmodel_drawcall_data) ||
			    !buffers.IsValid(r_buffer_brushmodel_worldsamplers_ssbo) ||
			    ((size_t)(req->first_index + req->count) * sizeof(uint32_t) > buffers.Size(r_buffer_brushmodel_index_data))) {
				s_stats.draw_violations++;
			}

			q1m_null_ensure_encoder();
			s_frame_drawn = true;
			s_stats.world_draws++;
			s_stats.draws++;
			if (req->sky_surfs > 0) {
				s_stats.sky_draws += req->sky_surfs;
			}
			if (req->turb_surfs > 0) {
				s_stats.turb_draws += req->turb_surfs;
			}
			if (alphablended || req->is_alpha_tested) {
				s_stats.alpha_draws++;
			}
			if (req->model && req->model != cl.worldmodel) {
				s_stats.bmodel_draws++;
			}
		}
		dc->batch_count = 0;
		dc->material_samplers = 0;
		dc->sampler_mappings = 0;
	}
}

static void q1m_null_prepare_alias_batches(void)
{
	if (s_alias_frame_calls <= 0) {
		return;
	}
	if (!R_BufferReferenceIsValid(r_buffer_aliasmodel_model_data)) {
		buffers.Create(r_buffer_aliasmodel_model_data, buffertype_storage, "aliasmodel-modeldata",
			(int)sizeof(s_alias_models), s_alias_models, bufferusage_once_per_frame);
	}
	else {
		buffers.Update(r_buffer_aliasmodel_model_data,
			(int)((size_t)s_alias_frame_calls * sizeof(s_alias_models[0])), s_alias_models);
	}
}

static void q1m_null_record_alias_group(r_state_id state_id, int mode, int count, qbool is_outline, qbool is_shell)
{
	q1m_null_pso_key_t pkey;

	if (count <= 0) {
		return;
	}
	R_ApplyRenderingState(state_id);
	q1m_null_fill_alias_pso_key(state_id, mode, &pkey);
	q1m_null_pso_touch_key(&pkey);
	if (!buffers.IsValid(r_buffer_aliasmodel_vertex_data) ||
	    !buffers.IsValid(r_buffer_aliasmodel_model_data) ||
	    !buffers.IsValid(r_buffer_frame_constants)) {
		s_stats.draw_violations++;
	}
	q1m_null_ensure_encoder();
	s_frame_drawn = true;
	s_stats.alias_draws += (uint64_t)count;
	s_stats.draws += (uint64_t)count;
	if (is_outline) {
		s_stats.alias_outline_draws += (uint64_t)count;
	}
	if (is_shell) {
		s_stats.alias_shell_draws += (uint64_t)count;
	}
}

static void q1m_null_draw_alias_batches(void)
{
	q1m_null_record_alias_group(r_state_aliasmodel_opaque_batch, Q1M_ALIAS_MODE_NORMAL, s_alias_pending_std, false, false);
	q1m_null_record_alias_group(r_state_aliasmodel_translucent_batch, Q1M_ALIAS_MODE_NORMAL, s_alias_pending_alpha, false, false);
	q1m_null_record_alias_group(r_state_aliasmodel_outline, Q1M_ALIAS_MODE_OUTLINES, s_alias_pending_outlines, true, false);
	q1m_null_record_alias_group(r_state_aliasmodel_outline_spec, Q1M_ALIAS_MODE_OUTLINES_SPEC, s_alias_pending_outlines_spec, true, false);
	q1m_null_record_alias_group(r_state_aliasmodel_translucent_batch, Q1M_ALIAS_MODE_SHELLS, s_alias_pending_shells, false, true);
	s_alias_pending_std = 0;
	s_alias_pending_alpha = 0;
	s_alias_pending_outlines = 0;
	s_alias_pending_outlines_spec = 0;
	s_alias_pending_shells = 0;
}

static void q1m_null_draw_alias_postscene_batches(void)
{
	if (s_alias_pending_postscene > 0) {
		q1m_null_record_alias_group(r_state_aliasmodel_translucent_batch_zpass, Q1M_ALIAS_MODE_NORMAL, s_alias_pending_postscene, false, false);
		q1m_null_record_alias_group(r_state_aliasmodel_translucent_batch, Q1M_ALIAS_MODE_NORMAL, s_alias_pending_postscene, false, false);
	}
	q1m_null_record_alias_group(r_state_aliasmodel_additive_batch, Q1M_ALIAS_MODE_NORMAL, s_alias_pending_postscene_add, false, false);
	q1m_null_record_alias_group(r_state_aliasmodel_translucent_batch, Q1M_ALIAS_MODE_SHELLS, s_alias_pending_postscene_shells, false, true);
	s_alias_pending_postscene = 0;
	s_alias_pending_postscene_add = 0;
	s_alias_pending_postscene_shells = 0;
}

static void q1m_null_ensure_post_quad(void)
{
	if (!R_BufferReferenceIsValid(r_buffer_postprocess_vertex_data)) {
		Q1M_PostVert verts[4];
		memset(verts, 0, sizeof(verts));
		verts[0].pos.x = -1.0f; verts[0].pos.y = -1.0f; verts[0].tex.x = 0.0f; verts[0].tex.y = 1.0f;
		verts[1].pos.x = -1.0f; verts[1].pos.y =  1.0f; verts[1].tex.x = 0.0f; verts[1].tex.y = 0.0f;
		verts[2].pos.x =  1.0f; verts[2].pos.y = -1.0f; verts[2].tex.x = 1.0f; verts[2].tex.y = 1.0f;
		verts[3].pos.x =  1.0f; verts[3].pos.y =  1.0f; verts[3].tex.x = 1.0f; verts[3].tex.y = 0.0f;
		buffers.Create(r_buffer_postprocess_vertex_data, buffertype_vertex, "post-process-screen",
			(int)sizeof(verts), verts, bufferusage_reuse_many_frames);
	}
	if (R_BufferReferenceIsValid(r_buffer_postprocess_vertex_data) && !R_VertexArrayCreated(vao_postprocess)) {
		R_GenVertexArray(vao_postprocess);
	}
}

static float q1m_null_brighten_factor(void)
{
	float f;

	if (vid_hwgamma_enabled || v_contrast.value <= 1.0f) {
		return 1.0f;
	}
	f = min(v_contrast.value, 3.0f);
	if (R_OldGammaBehaviour() && vid_gamma != 1.0f) {
		f = powf(f, vid_gamma);
	}
	return f > 1.0f ? f : 1.0f;
}

static qbool q1m_null_inplace_ok(void)
{
	if (s_env_disable_inplace || s_env_force_present) {
		return false;
	}
	if (vid_framebuffer.integer != 0 || q1m_null_fxaa_preset() > 0) {
		return false;
	}
	if (s_null_target != 0 || s_fb_world_normals_active) {
		return false;
	}
	return true;
}

void MTL_RenderView(void)
{
	Q1M_FrameConstants fc;
	int draw, i;
	int batch_off = 0;
	int samp_off = 0;
	qbool outline2;

	memset(&fc, 0, sizeof(fc));
	if (!R_BufferReferenceIsValid(r_buffer_frame_constants)) {
		buffers.Create(r_buffer_frame_constants, buffertype_uniform, "frameConstants",
			(int)sizeof(fc), &fc, bufferusage_once_per_frame);
	}
	else {
		buffers.Update(r_buffer_frame_constants, (int)sizeof(fc), &fc);
	}

	R_UploadChangedLightmaps();

	if (s_world_drawcalls && s_world_index_count > 0) {
		buffers.Update(r_buffer_brushmodel_index_data, (int)(sizeof(modelIndexes[0]) * s_world_index_count), modelIndexes);
		buffers.EnsureSize(r_buffer_brushmodel_drawcall_data, (int)(sizeof(s_world_drawcalls[0].calls) * (size_t)s_world_max_drawcalls));
		buffers.EnsureSize(r_buffer_brushmodel_worldsamplers_ssbo, (int)(sizeof(s_world_drawcalls[0].mappings) * (size_t)s_world_max_drawcalls));
		for (draw = 0; draw <= s_world_cur_drawcall; ++draw) {
			q1m_null_world_drawcall_t *dc = &s_world_drawcalls[draw];
			if (!dc->batch_count) {
				break;
			}
			for (i = 0; i < dc->batch_count; ++i) {
				dc->calls[i].alpha = dc->reqs[i].alpha == 0.0f ? 1.0f : dc->reqs[i].alpha;
				dc->calls[i].drawFlags = dc->reqs[i].flags;
				memcpy(dc->calls[i].mvMatrix.m, dc->reqs[i].mv_matrix, sizeof(dc->calls[i].mvMatrix.m));
				dc->calls[i].samplerBase = dc->reqs[i].sampler_count > 0 ? (dc->reqs[i].sampler_base + samp_off) : 0;
				dc->calls[i].sampler = dc->reqs[i].sampler_count > 0 ? 0 : -1;
			}
			buffers.UpdateSection(r_buffer_brushmodel_drawcall_data,
				(ptrdiff_t)(sizeof(dc->calls[0]) * (size_t)batch_off),
				(int)(sizeof(dc->calls[0]) * (size_t)dc->batch_count),
				&dc->calls);
			if (dc->sampler_mappings > 0) {
				buffers.UpdateSection(r_buffer_brushmodel_worldsamplers_ssbo,
					(ptrdiff_t)(sizeof(dc->mappings[0]) * (size_t)samp_off),
					(int)(sizeof(dc->mappings[0]) * (size_t)dc->sampler_mappings),
					&dc->mappings);
			}
			batch_off += dc->batch_count;
			samp_off += dc->sampler_mappings;
		}
	}

	q1m_null_prepare_alias_batches();
	renderer.Prepare3DSprites();

	outline2 = q1m_null_world_normals_wanted();
	if (outline2) {
		q1m_null_pso_key_t okey;

		q1m_null_end_encoder();
		if (!s_fb_world_normals_alloc) {
			s_fb_world_normals_alloc = true;
			s_active_fb_textures += 1u;
		}
		s_fb_world_normals_active = true;
		q1m_null_ensure_encoder();
		q1m_null_draw_world_type(q1m_null_world_opaque);
		q1m_null_end_encoder();
		s_fb_world_normals_active = false;

		q1m_null_ensure_post_quad();
		q1m_null_ensure_encoder();
		R_ApplyRenderingState(r_state_fx_world_geometry);
		memset(&okey, 0, sizeof(okey));
		okey.prog = 7;
		okey.state_id = (uint8_t)r_state_fx_world_geometry;
		okey.target_bits = q1m_null_active_target_bits();
		q1m_null_pso_touch_key(&okey);
		s_frame_drawn = true;
		s_stats.world_outline_draws++;
		s_stats.draws++;
	}
	else {
		q1m_null_draw_world_type(q1m_null_world_opaque);
	}

	q1m_null_draw_alias_batches();
	renderer.Draw3DSprites();
	q1m_null_draw_world_type(q1m_null_world_alpha);
	q1m_null_draw_alias_postscene_batches();
	s_stats.passes++;
}

void MTL_PreRenderView(void)
{
}

void MTL_RenderFramebuffers(void);

void MTL_PostProcessScreen(void)
{
	qbool fb_active, need_palette, need_brighten, need_polyblend, need_fxaa, need_post;

	if (!s_frame_active && !s_explicit_clear_color) {
		return;
	}
	fb_active = (MTL_IsFramebufferEnabled3D() || MTL_FramebufferEnabled2D()) ? true : false;
	need_palette = vid_software_palette.integer ? true : false;
	need_brighten = (!need_palette && q1m_null_brighten_factor() > 1.0f) ? true : false;
	need_polyblend = (!need_palette && s_fused_polyblend) ? true : false;
	need_fxaa = (q1m_null_fxaa_preset() > 0) ? true : false;
	need_post = (fb_active || need_palette || need_brighten || need_polyblend || need_fxaa || s_env_force_present) ? true : false;

	if (need_post) {
		MTL_RenderFramebuffers();
	}
	if (!vid_software_palette.integer) {
		V_UpdatePalette();
	}
}

void MTL_BrightenScreen(void)
{
}

void MTL_PolyBlend(float blend[4])
{
	qbool full_view = (r_refdef.vrect.x == 0 && r_refdef.vrect.y == 0 &&
	                   r_refdef.vrect.width >= vid.width && r_refdef.vrect.height >= vid.height);

	if (full_view && !cl.teamfortress && (gl_hwblend.integer || vid_software_palette.integer)) {
		s_fused_polyblend = (blend && blend[3] > 0.0f) ? true : false;
		return;
	}
	R_ApplyRenderingState(r_state_poly_blend);
	q1m_null_pso_touch(1, r_state_poly_blend, 0, 0);
	q1m_null_record_hud_draw(4, 5);
}

void MTL_TimeRefresh(void)
{
}

static byte q1m_null_float_to_u8(float v)
{
	if (v <= 0.0f) {
		return 0;
	}
	if (v >= 1.0f) {
		return 255;
	}
	return (byte)(v * 255.0f + 0.5f);
}

void MTL_Screenshot(byte *buffer, size_t size)
{
	byte r, g, b;
	size_t i;

	if (!buffer || !size) {
		return;
	}
	r = q1m_null_float_to_u8(s_clear_color[0]);
	g = q1m_null_float_to_u8(s_clear_color[1]);
	b = q1m_null_float_to_u8(s_clear_color[2]);
	for (i = 0; i + 2 < size; i += 3) {
		buffer[i + 0] = r;
		buffer[i + 1] = g;
		buffer[i + 2] = b;
	}
}

size_t MTL_ScreenshotWidth(void)
{
	if (vid_framebuffer_sshotmode.integer && vid_framebuffer.integer == USE_FRAMEBUFFER_SCREEN && s_fb_std_valid && s_fb_std_width > 0) {
		return (size_t)s_fb_std_width;
	}
	return glConfig.vidWidth > 0 ? (size_t)glConfig.vidWidth : 0;
}

size_t MTL_ScreenshotHeight(void)
{
	if (vid_framebuffer_sshotmode.integer && vid_framebuffer.integer == USE_FRAMEBUFFER_SCREEN && s_fb_std_valid && s_fb_std_height > 0) {
		return (size_t)s_fb_std_height;
	}
	return glConfig.vidHeight > 0 ? (size_t)glConfig.vidHeight : 0;
}

void MTL_TextureInitialiseState(void)
{
	memset(s_bound_units, 0, sizeof(s_bound_units));
}

void MTL_TextureDelete(texture_ref texture)
{
	if (texture.index < MAX_GLTEXTURES) {
		if (gltextures[texture.index].texnum != 0 && s_active_textures > 0) {
			s_active_textures--;
		}
		gltextures[texture.index].texnum = 0;
		gltextures[texture.index].storage_allocated = false;
	}
}

void MTL_TextureMipmapGenerate(texture_ref texture)
{
	if (texture.index < MAX_GLTEXTURES) {
		gltextures[texture.index].mipmaps_generated = true;
	}
}

void MTL_TextureWrapModeClamp(texture_ref tex)
{
	(void)tex;
}

void MTL_TextureLabelSet(texture_ref texnum, const char *identifier)
{
	(void)texnum;
	(void)identifier;
}

qbool MTL_TextureUnitBind(int unit, texture_ref texture)
{
	if (unit >= 0 && unit < 32) {
		s_bound_units[unit] = texture;
	}
	return true;
}

qbool MTL_TextureIsUnitBound(int unit, texture_ref texture)
{
	if (unit < 0 || unit >= 32) {
		return false;
	}
	return s_bound_units[unit].index == texture.index;
}

void MTL_TextureUnitMultiBind(int first_unit, int num_textures, texture_ref *textures)
{
	int i;

	if (!textures) {
		return;
	}
	for (i = 0; i < num_textures; ++i) {
		if (first_unit + i >= 0 && first_unit + i < 32) {
			s_bound_units[first_unit + i] = textures[i];
		}
	}
}

void MTL_TextureGet(texture_ref tex, int buffer_size, byte *buffer, int bpp)
{
	(void)tex;
	(void)bpp;
	if (buffer && buffer_size > 0) {
		memset(buffer, 0, (size_t)buffer_size);
	}
}

void MTL_TextureCompressionSet(qbool enabled)
{
	(void)enabled;
}

void MTL_TexturesCreate(r_texture_type_id type, int count, texture_ref *texture)
{
	int i;

	if (!texture) {
		return;
	}
	for (i = 0; i < count; ++i) {
		gltexture_t *glt = R_NextTextureSlot(type);
		if (!glt) {
			texture[i] = null_texture_reference;
			continue;
		}
		if (glt->texnum == 0) {
			s_active_textures++;
		}
		glt->texnum = ++s_next_texnum;
		glt->type = type;
		texture[i] = glt->reference;
		s_stats.textures_created++;
	}
}

void MTL_TextureCreate2D(texture_ref *reference, int width, int height, const char *name, qbool is_lightmap)
{
	gltexture_t *glt;

	(void)is_lightmap;
	if (!reference) {
		return;
	}
	MTL_TexturesCreate(texture_type_2d, 1, reference);
	if (reference->index < MAX_GLTEXTURES) {
		glt = &gltextures[reference->index];
		glt->image_width = glt->texture_width = width;
		glt->image_height = glt->texture_height = height;
		glt->bpp = 4;
		glt->storage_allocated = true;
		if (name) {
			strlcpy(glt->identifier, name, sizeof(glt->identifier));
		}
	}
}

void MTL_TextureReplaceSubImageRGBA(texture_ref ref, int offsetx, int offsety, int width, int height, byte *buffer)
{
	(void)ref;
	(void)offsetx;
	(void)offsety;
	(void)width;
	(void)height;
	(void)buffer;
	s_stats.texture_uploads++;
}

void MTL_TextureSetFiltering(texture_ref texture, texture_minification_id minification_filter, texture_magnification_id magnification_filter)
{
	if (texture.index < MAX_GLTEXTURES) {
		gltextures[texture.index].minification_filter = minification_filter;
		gltextures[texture.index].magnification_filter = magnification_filter;
	}
}

void MTL_TextureSetAnisotropy(texture_ref texture, int anisotropy)
{
	(void)texture;
	(void)anisotropy;
}

void MTL_TextureLoadCubemapFace(texture_ref cubemap, r_cubemap_direction_id direction, const byte *data, int width, int height)
{
	(void)cubemap;
	(void)direction;
	(void)data;
	(void)width;
	(void)height;
	s_stats.texture_uploads++;
}

void MTL_DeleteVAOs(void)
{
	R_InitialiseVAOState();
}

void MTL_GenVertexArray(r_vao_id vao, const char *name)
{
	(void)name;
	R_GenVertexArray(vao);
}

void MTL_BindVertexArray(r_vao_id vao)
{
	R_BindVertexArray(vao);
}

void MTL_BindVertexArrayElementBuffer(r_vao_id vao, r_buffer_id ref)
{
	(void)vao;
	(void)ref;
}

qbool MTL_VertexArrayCreated(r_vao_id vao)
{
	return R_VertexArrayCreated(vao);
}

void MTL_Prepare3DSprites(void)
{
	size_t needed_bytes;
	size_t alloc_bytes;

	if (!batchCount || !vertexCount) {
		return;
	}
	needed_bytes = (size_t)vertexCount * sizeof(verts[0]);
	alloc_bytes = needed_bytes > Q1M_NULL_SPRITE_VBO_MIN_BYTES ? needed_bytes : Q1M_NULL_SPRITE_VBO_MIN_BYTES;

	if (!R_VertexArrayCreated(vao_3dsprites)) {
		R_GenVertexArray(vao_3dsprites);
	}
	if (!s_sprite_quad_ib_created || !R_BufferReferenceIsValid(r_buffer_sprite_index_data)) {
		uint32_t total = (uint32_t)INDEXES_MAX_QUADS * 5u;
		uint32_t *idx = (uint32_t *)Q_malloc((size_t)total * sizeof(uint32_t));
		uint32_t pos = 0, vpos = 0, i, j;
		for (i = 0; i < (uint32_t)INDEXES_MAX_QUADS; ++i) {
			if (i > 0) {
				idx[pos++] = 0xFFFFFFFFu;
			}
			for (j = 0; j < 4u; ++j) {
				idx[pos++] = vpos++;
			}
		}
		buffers.Create(r_buffer_sprite_index_data, buffertype_index, "3dsprite-quad-indexes",
			(int)(pos * sizeof(uint32_t)), idx, bufferusage_reuse_many_frames);
		Q_free(idx);
		s_sprite_quad_ib_created = R_BufferReferenceIsValid(r_buffer_sprite_index_data);
	}
	if (!R_BufferReferenceIsValid(r_buffer_sprite_vertex_data)) {
		buffers.Create(r_buffer_sprite_vertex_data, buffertype_vertex, "sprite3d-vbo",
			(int)alloc_bytes, NULL, bufferusage_once_per_frame);
	}
	else if (needed_bytes > buffers.Size(r_buffer_sprite_vertex_data)) {
		buffers.EnsureSize(r_buffer_sprite_vertex_data, (int)needed_bytes);
	}
	if (needed_bytes > 0 && R_BufferReferenceIsValid(r_buffer_sprite_vertex_data)) {
		buffers.Update(r_buffer_sprite_vertex_data, (int)needed_bytes, verts);
	}
}

void MTL_Draw3DSprites(void)
{
	unsigned int i;

	if (!batchCount) {
		return;
	}
	for (i = 0; i < batchCount; ++i) {
		gl_sprite3d_batch_t *batch = &batches[i];
		q1m_null_pso_key_t pkey;
		qbool alpha_test = (batch->id == SPRITE3D_ENTITIES);

		if (!batch->count) {
			continue;
		}
		if (!R_TextureReferenceIsValid(batch->texture) && R_TextureReferenceIsValid(particletexture_array)) {
			batch->texture = particletexture_array;
		}
		R_ApplyRenderingState(batch->rendering_state);
		q1m_null_fill_sprite_pso_key(batch->rendering_state, alpha_test, &pkey);
		q1m_null_pso_touch_key(&pkey);
		if (!buffers.IsValid(r_buffer_sprite_vertex_data) ||
		    !buffers.IsValid(r_buffer_frame_constants) ||
		    (batch->allSameNumber && batch->numVertices[0] == 4 &&
		     batch->primitive_id == r_primitive_triangle_strip &&
		     !buffers.IsValid(r_buffer_sprite_index_data))) {
			s_stats.draw_violations++;
		}
		q1m_null_ensure_encoder();
		s_frame_drawn = true;
		s_stats.sprite_draws++;
		s_stats.draws++;
	}
	R_Sprite3DClearBatches();
}

void MTL_Draw3DSpritesInline(void)
{
}

void MTL_RenderFramebuffers(void)
{
	qbool flip3d = MTL_IsFramebufferEnabled3D();
	qbool flip2d = MTL_FramebufferEnabled2D();
	int fxaa = q1m_null_fxaa_preset();
	qbool use_overlay = (flip2d && flip3d) ? true : false;
	qbool use_tonemap = (flip3d && vid_framebuffer_hdr.integer && vid_framebuffer_hdr_tonemap.integer) ? true : false;
	qbool use_palette = (vid_software_palette.integer != 0 ||
	                     q1m_null_brighten_factor() > 1.0f ||
	                     s_fused_polyblend) ? true : false;
	q1m_null_pso_key_t k;

	if (flip3d || flip2d) {
		q1m_null_end_encoder();
		s_null_target = 0;
		q1m_null_ensure_post_quad();
		q1m_null_ensure_encoder();
		memset(&k, 0, sizeof(k));
		k.prog = 9;
		k.feature_bits = (uint8_t)((use_palette ? 1u : 0u) | (use_overlay ? 2u : 0u) | (use_tonemap ? 4u : 0u));
		k.post_fxaa = (uint8_t)(fxaa > 0 ? fxaa : 0);
		q1m_null_pso_touch_key(&k);
		q1m_null_end_encoder();
		s_stats.present_post++;
		s_stats_present_post++;
		s_stats.draws++;
		s_frame_drawn = true;
		if (use_tonemap) {
			s_tonemap_used = true;
		}
		if (fxaa > 0) {
			s_last_fxaa_preset = fxaa;
		}
		return;
	}

	if (use_palette && q1m_null_inplace_ok()) {
		q1m_null_ensure_encoder();
		memset(&k, 0, sizeof(k));
		k.prog = 8;
		k.feature_bits = 1u;
		q1m_null_pso_touch_key(&k);
		s_stats.present_inplace++;
		s_stats_present_inplace++;
		s_stats.draws++;
		s_frame_drawn = true;
		return;
	}

	if (!s_frame_drawn && s_explicit_clear_color) {
		q1m_null_ensure_encoder();
	}
	q1m_null_end_encoder();
	q1m_null_fb_ensure_present_color();
	q1m_null_ensure_post_quad();
	q1m_null_ensure_encoder();
	memset(&k, 0, sizeof(k));
	k.prog = 9;
	k.feature_bits = use_palette ? 1u : 0u;
	k.post_fxaa = (uint8_t)(fxaa > 0 ? fxaa : 0);
	q1m_null_pso_touch_key(&k);
	q1m_null_end_encoder();
	s_stats.present_post++;
	s_stats_present_post++;
	s_stats.draws++;
	s_frame_drawn = true;
	if (fxaa > 0) {
		s_last_fxaa_preset = fxaa;
	}
}

qbool MTL_FramebufferCreate(framebuffer_id fb_id, int width, int height)
{
	if (fb_id == framebuffer_std) {
		q1m_null_fb_ensure_std((uint32_t)width, (uint32_t)height);
		return s_fb_std_valid;
	}
	if (fb_id == framebuffer_hud) {
		q1m_null_fb_ensure_hud();
		return s_fb_hud_valid;
	}
	return false;
}

void MTL_ProgramsInitialise(void)
{
	MTL_ProgramsPrecreate();
}

void MTL_ProgramsShutdown(qbool restarting)
{
	(void)restarting;
}

#ifdef WITH_RENDERING_TRACE
void R_TraceEnterRegion(const char *regionName, qbool trace_only)
{
	(void)regionName;
	(void)trace_only;
}

void R_TraceLeaveRegion(qbool trace_only)
{
	(void)trace_only;
}

void R_TracePrintState(FILE *output, int indent)
{
	(void)output;
	(void)indent;
}

void R_TraceDebugState(void)
{
}

void R_TraceResetRegion(qbool start)
{
	(void)start;
}

void R_TraceLogAPICallDirect(const char *message, ...)
{
	(void)message;
}

void R_TraceAPI(const char *formatString, ...)
{
	(void)formatString;
}

qbool R_TraceLoggingEnabled(void)
{
	return false;
}

void R_TraceTextureLabelGet(unsigned int name, int bufSize, int *length, char *label)
{
	(void)name;
	if (length) {
		*length = 0;
	}
	if (label && bufSize > 0) {
		label[0] = '\0';
	}
}

void Dev_VidFrameStart(void)
{
}

void Dev_VidFrameTrace(void)
{
}

void Dev_VidTextureDump(void)
{
}
#endif

#define RENDERER_METHOD(returntype, name, ...) \
{ \
	extern returntype MTL_ ## name(__VA_ARGS__); \
	renderer.name = MTL_ ## name; \
}

void MTL_Initialise(void)
{
	uint32_t pre_tex = s_active_textures;
	uint32_t pre_buf = s_active_buffers;
	uint32_t pre_vao = s_active_vaos;
#include "r_renderer_structure.h"

	renderer.vaos_supported = true;
	R_SetNonPowerOfTwoSupport(true);
	MTL_InitialiseBufferHandling(&buffers);
	R_InitialiseVAOState();
	MTL_TextureInitialiseState();
	if (!s_cvars_registered) {
		Cvar_Register(&r_lightmap);
		s_cvars_registered = true;
	}

	glConfig.vendor_string = (const unsigned char *)"q1mtl";
	glConfig.renderer_string = (const unsigned char *)"q1mtl-null (Metal scaffold)";
	glConfig.version_string = (const unsigned char *)"Metal-null 0.1";
	glConfig.glsl_version = (const unsigned char *)"MSL 3.1";
	glConfig.colorBits = 32;
	glConfig.depthBits = 32;
	glConfig.stencilBits = 8;
	glConfig.gl_max_size_default = 16384;
	glConfig.max_3d_texture_size = 2048;
	glConfig.max_texture_depth = 2048;
	glConfig.texture_units = 32;
	glConfig.max_multisampling_level = 4;
	glConfig.uniformBufferOffsetAlignment = 256;
	glConfig.shaderStorageBufferOffsetAlignment = 256;
	glConfig.supported_features =
		R_SUPPORT_MODERN_OPENGL_REQUIREMENTS |
		R_SUPPORT_BGRA_LIGHTMAPS |
		R_SUPPORT_CUBE_MAPS |
		R_SUPPORT_SEAMLESS_CUBEMAPS |
		R_SUPPORT_FRAMEBUFFERS_BLIT |
		R_SUPPORT_FRAMEBUFFERS_SRGB |
		R_SUPPORT_DEPTH32F |
		R_SUPPORT_FRAMEBUFFER_MS;
	glConfig.broken_features = 0;

	R_InitRenderingState(r_state_default_opengl, false, "null-default", vao_none);
	R_InitialiseStates();
	s_frame_slot = 0;
	s_frame_active = false;
	s_frame_drawn = false;
	s_explicit_clear_color = false;
	s_encoder_open = false;
	s_fused_polyblend = false;
	s_fb_world_normals_active = false;
	s_null_target = 0;
	s_fb_smooth = vid_framebuffer_smooth.integer ? true : false;
	memset(s_slot_in_flight, 0, sizeof(s_slot_in_flight));
	glConfig.tripleBufferIndex = 0;
	if (vid_framebuffer.integer != 0) {
		int w = VID_ScaledWidth3D();
		int h = VID_ScaledHeight3D();
		if (w <= 0) {
			w = glConfig.vidWidth > 0 ? glConfig.vidWidth : 640;
		}
		if (h <= 0) {
			h = glConfig.vidHeight > 0 ? glConfig.vidHeight : 480;
		}
		q1m_null_fb_ensure_std((uint32_t)w, (uint32_t)h);
		if (vid_framebuffer.integer == USE_FRAMEBUFFER_3DONLY) {
			q1m_null_fb_ensure_hud();
		}
	}
	q1m_null_fb_record_cfg();
	q1m_null_precreate_2d();
	q1m_null_precreate_3d();
	q1m_null_precreate_post();

	{
		const char *max_env = getenv("Q1M_MAX_FRAMES");
		const char *stats_env = getenv("Q1M_STATS");
		const char *inplace_env = getenv("Q1M_INPLACE_GAMMA");
		const char *force_post_env = getenv("Q1M_FORCE_PRESENT_PASS");

		s_max_frames = (max_env && max_env[0]) ? (uint64_t)strtoull(max_env, NULL, 10) : 0;
		s_stats_interval = (stats_env && stats_env[0] && atoi(stats_env) > 0) ? (uint64_t)atoi(stats_env) : 0;
		s_env_disable_inplace = (inplace_env && inplace_env[0] && strcmp(inplace_env, "0") == 0) ? true : false;
		s_env_force_present = (force_post_env && force_post_env[0] && strcmp(force_post_env, "0") != 0) ? true : false;
		s_stats_frames = 0;
		s_stats_present_inplace = 0;
		s_stats_present_post = 0;
		s_stats_render_encoders = 0;
		s_stats_window_start = q1m_null_now();
		s_active = true;
		fprintf(stderr,
			"q1mtl: init complete backend=null size=%dx%d features=0x%x pso_count=%u "
			"active_textures=%u active_buffers=%u active_vaos=%u active_fb_textures=%u\n",
			glConfig.vidWidth, glConfig.vidHeight, glConfig.supported_features,
			s_pso_count, pre_tex, pre_buf, pre_vao, s_active_fb_textures);
		fflush(stderr);
	}
}
