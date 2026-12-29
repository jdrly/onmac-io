/*
 * mtl_shaders.c - Prebuilt MSL shader entry-point manifest for q1mtl.
 * License: GPL-2.0-or-later
 */

#include "mtl_shaders.h"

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

	{ "outline_vs",       Q1M_SHADER_STAGE_VERTEX,   "outline.metal" },
	{ "outline_fs",       Q1M_SHADER_STAGE_FRAGMENT, "outline.metal" },

	{ "post_vs",          Q1M_SHADER_STAGE_VERTEX,   "post.metal" },
	{ "post_fs",          Q1M_SHADER_STAGE_FRAGMENT, "post.metal" },
	{ "fullscreen_vs",    Q1M_SHADER_STAGE_VERTEX,   "post.metal" },
	{ "gamma_inplace_fs", Q1M_SHADER_STAGE_FRAGMENT, "post.metal" },

	{ "lighting_cs",      Q1M_SHADER_STAGE_KERNEL,   "lighting.metal" }
};
