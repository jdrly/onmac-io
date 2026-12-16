/*
 * mtl_shaders.c - Prebuilt MSL shader entry-point manifest, function constants, and program mapping for q1mtl.
 * License: GPL-2.0-or-later
 */

#include "mtl_shaders.h"

#include <string.h>

const q1m_shader_entry_t q1m_shader_entries[Q1M_SHADER_ENTRY_COUNT] = {
	{ "world_vs",         Q1M_SHADER_STAGE_VERTEX,   "world.metal" },
	{ "world_fs",         Q1M_SHADER_STAGE_FRAGMENT, "world.metal" },
	{ "world_geom_fs",    Q1M_SHADER_STAGE_FRAGMENT, "world.metal" },

	{ "alias_vs",         Q1M_SHADER_STAGE_VERTEX,   "alias.metal" },
	{ "alias_fs",         Q1M_SHADER_STAGE_FRAGMENT, "alias.metal" },

	{ "sprite_vs",        Q1M_SHADER_STAGE_VERTEX,   "sprite.metal" },
	{ "sprite_fs",        Q1M_SHADER_STAGE_FRAGMENT, "sprite.metal" },

	{ "hud_image_vs",     Q1M_SHADER_STAGE_VERTEX,   "hud.metal" },
	{ "hud_image_fs",     Q1M_SHADER_STAGE_FRAGMENT, "hud.metal" },
	{ "hud_circle_vs",    Q1M_SHADER_STAGE_VERTEX,   "hud.metal" },
	{ "hud_circle_fs",    Q1M_SHADER_STAGE_FRAGMENT, "hud.metal" },

	{ "simple_vs",        Q1M_SHADER_STAGE_VERTEX,   "simple.metal" },
	{ "simple_fs",        Q1M_SHADER_STAGE_FRAGMENT, "simple.metal" },
	{ "simple3d_vs",      Q1M_SHADER_STAGE_VERTEX,   "simple.metal" },
	{ "simple3d_fs",      Q1M_SHADER_STAGE_FRAGMENT, "simple.metal" },

	{ "outline_vs",       Q1M_SHADER_STAGE_VERTEX,   "outline.metal" },
	{ "outline_fs",       Q1M_SHADER_STAGE_FRAGMENT, "outline.metal" },

	{ "post_vs",          Q1M_SHADER_STAGE_VERTEX,   "post.metal" },
	{ "post_fs",          Q1M_SHADER_STAGE_FRAGMENT, "post.metal" },
	{ "fullscreen_vs",    Q1M_SHADER_STAGE_VERTEX,   "post.metal" },
	{ "gamma_inplace_fs", Q1M_SHADER_STAGE_FRAGMENT, "post.metal" },

	{ "fxaa_fs",          Q1M_SHADER_STAGE_FRAGMENT, "fxaa.metal" },

	{ "lighting_cs",      Q1M_SHADER_STAGE_KERNEL,   "lighting.metal" }
};

const q1m_fc_desc_t q1m_function_constants[Q1M_FC_COUNT] = {
	{ Q1M_FC_DETAIL_TEXTURES,        "Q1M_FC_DETAIL_TEXTURES",        Q1M_FC_TYPE_BOOL },
	{ Q1M_FC_CAUSTIC_TEXTURES,       "Q1M_FC_CAUSTIC_TEXTURES",       Q1M_FC_TYPE_BOOL },
	{ Q1M_FC_LUMA_TEXTURES,          "Q1M_FC_LUMA_TEXTURES",          Q1M_FC_TYPE_BOOL },
	{ Q1M_FC_LUMA_FB,                "Q1M_FC_LUMA_FB",                Q1M_FC_TYPE_BOOL },
	{ Q1M_FC_DRAWFLAT_MODE,          "Q1M_FC_DRAWFLAT_MODE",          Q1M_FC_TYPE_INT  },
	{ Q1M_FC_ALPHATEST,              "Q1M_FC_ALPHATEST",              Q1M_FC_TYPE_BOOL },
	{ Q1M_FC_SKY_MODE,               "Q1M_FC_SKY_MODE",               Q1M_FC_TYPE_INT  },
	{ Q1M_FC_FOG_MODE,               "Q1M_FC_FOG_MODE",               Q1M_FC_TYPE_INT  },
	{ Q1M_FC_REVERSED_DEPTH,         "Q1M_FC_REVERSED_DEPTH",         Q1M_FC_TYPE_BOOL },
	{ Q1M_FC_ALIAS_MODE,             "Q1M_FC_ALIAS_MODE",             Q1M_FC_TYPE_INT  },
	{ Q1M_FC_POST_PALETTE,           "Q1M_FC_POST_PALETTE",           Q1M_FC_TYPE_BOOL },
	{ Q1M_FC_POST_OVERLAY,           "Q1M_FC_POST_OVERLAY",           Q1M_FC_TYPE_BOOL },
	{ Q1M_FC_POST_TONEMAP,           "Q1M_FC_POST_TONEMAP",           Q1M_FC_TYPE_BOOL },
	{ Q1M_FC_POST_FXAA,              "Q1M_FC_POST_FXAA",              Q1M_FC_TYPE_INT  },
	{ Q1M_FC_FLATFLOORS,             "Q1M_FC_FLATFLOORS",             Q1M_FC_TYPE_BOOL },
	{ Q1M_FC_FLATWALLS,              "Q1M_FC_FLATWALLS",              Q1M_FC_TYPE_BOOL },
	{ Q1M_FC_TEXTURELESS,            "Q1M_FC_TEXTURELESS",            Q1M_FC_TYPE_BOOL },
	{ Q1M_FC_WORLD_GEOMETRY,         "Q1M_FC_WORLD_GEOMETRY",         Q1M_FC_TYPE_BOOL },
	{ Q1M_FC_ALIAS_FLATSHADING,      "Q1M_FC_ALIAS_FLATSHADING",      Q1M_FC_TYPE_BOOL },
	{ Q1M_FC_ALIAS_MUZZLEHACK,       "Q1M_FC_ALIAS_MUZZLEHACK",       Q1M_FC_TYPE_BOOL },
	{ Q1M_FC_HUD_MIXED_SAMPLING,     "Q1M_FC_HUD_MIXED_SAMPLING",     Q1M_FC_TYPE_BOOL },
	{ Q1M_FC_HUD_PREMULT_ALPHA_HACK, "Q1M_FC_HUD_PREMULT_ALPHA_HACK", Q1M_FC_TYPE_BOOL }
};

const q1m_program_map_t q1m_modern_programs[Q1M_MODERN_PROGRAM_COUNT] = {
	{ "r_program_aliasmodel",             "alias_vs",      "alias_fs",      NULL },
	{ "r_program_brushmodel",             "world_vs",      "world_fs",      NULL },
	{ "r_program_brushmodel_alphatested", "world_vs",      "world_fs",      NULL },
	{ "r_program_sprite3d",               "sprite_vs",     "sprite_fs",     NULL },
	{ "r_program_hud_images",             "hud_image_vs",  "hud_image_fs",  NULL },
	{ "r_program_hud_circles",            "hud_circle_vs", "hud_circle_fs", NULL },
	{ "r_program_post_process",           "post_vs",       "post_fs",       NULL },
	{ "r_program_lightmap_compute",       NULL,            NULL,            "lighting_cs" },
	{ "r_program_fx_world_geometry",      "outline_vs",    "outline_fs",    NULL },
	{ "r_program_simple",                 "simple_vs",     "simple_fs",     NULL },
	{ "r_program_simple3d",               "simple3d_vs",   "simple3d_fs",   NULL }
};

const q1m_program_map_t q1m_metal_programs[Q1M_METAL_PROGRAM_COUNT] = {
	{ "q1m_program_gamma_inplace", "fullscreen_vs", "gamma_inplace_fs", NULL },
	{ "q1m_program_fxaa",          "fullscreen_vs", "fxaa_fs",          NULL }
};

size_t q1m_shader_entry_count(void)
{
	return Q1M_SHADER_ENTRY_COUNT;
}

size_t q1m_modern_program_count(void)
{
	return Q1M_MODERN_PROGRAM_COUNT;
}

const q1m_shader_entry_t *q1m_shader_find(const char *name)
{
	size_t i;

	if (!name || !name[0]) {
		return NULL;
	}
	for (i = 0; i < Q1M_SHADER_ENTRY_COUNT; i++) {
		if (strcmp(q1m_shader_entries[i].name, name) == 0) {
			return &q1m_shader_entries[i];
		}
	}
	return NULL;
}

const q1m_program_map_t *q1m_program_find(const char *upstream_program)
{
	size_t i;

	if (!upstream_program || !upstream_program[0]) {
		return NULL;
	}
	for (i = 0; i < Q1M_MODERN_PROGRAM_COUNT; i++) {
		if (strcmp(q1m_modern_programs[i].upstream_program, upstream_program) == 0) {
			return &q1m_modern_programs[i];
		}
	}
	for (i = 0; i < Q1M_METAL_PROGRAM_COUNT; i++) {
		if (strcmp(q1m_metal_programs[i].upstream_program, upstream_program) == 0) {
			return &q1m_metal_programs[i];
		}
	}
	return NULL;
}

const q1m_fc_desc_t *q1m_fc_find(uint32_t id)
{
	if (id >= Q1M_FC_COUNT) {
		return NULL;
	}
	return &q1m_function_constants[id];
}
