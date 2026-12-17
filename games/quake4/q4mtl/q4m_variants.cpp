// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#include "q4m_variants.h"

#include <cstdio>
#include <cstdlib>
#include <cstring>

#ifdef snprintf
#undef snprintf
#endif
#ifdef strcmp
#undef strcmp
#endif

static const q4m_shader_func_t k_q4m_shader_functions[] = {
	{ "gui_vs", Q4M_STAGE_VERTEX, "q4m_gui.metal", Q4M_TIER_CORE,
		Q4M_FC_BIT(Q4M_FC_VERTEXCOLOR) },
	{ "gui_fs", Q4M_STAGE_FRAGMENT, "q4m_gui.metal", Q4M_TIER_CORE,
		Q4M_FC_BIT(Q4M_FC_ALPHATEST) },

	{ "stage_vs", Q4M_STAGE_VERTEX, "q4m_ambient.metal", Q4M_TIER_CORE,
		Q4M_FC_BIT(Q4M_FC_VERTEXCOLOR) | Q4M_FC_BIT(Q4M_FC_TEXGEN) },
	{ "stage_fs", Q4M_STAGE_FRAGMENT, "q4m_ambient.metal", Q4M_TIER_CORE,
		Q4M_FC_BIT(Q4M_FC_ALPHATEST) | Q4M_FC_BIT(Q4M_FC_TEXGEN) | Q4M_FC_BIT(Q4M_FC_CUBE) },

	{ "interaction_vs", Q4M_STAGE_VERTEX, "q4m_interaction.metal", Q4M_TIER_CORE,
		Q4M_FC_BIT(Q4M_FC_VERTEXCOLOR) },
	{ "interaction_fs", Q4M_STAGE_FRAGMENT, "q4m_interaction.metal", Q4M_TIER_CORE,
		Q4M_FC_BIT(Q4M_FC_ALPHATEST) | Q4M_FC_BIT(Q4M_FC_AMBIENTLIGHT) | Q4M_FC_BIT(Q4M_FC_PARALLAX) },

	{ "shadow_vs", Q4M_STAGE_VERTEX, "q4m_shadow.metal", Q4M_TIER_CORE, 0u },

	{ "fog_vs", Q4M_STAGE_VERTEX, "q4m_fog.metal", Q4M_TIER_CORE, 0u },
	{ "fog_fs", Q4M_STAGE_FRAGMENT, "q4m_fog.metal", Q4M_TIER_CORE, 0u },

	{ "blendlight_vs", Q4M_STAGE_VERTEX, "q4m_blendlight.metal", Q4M_TIER_CORE, 0u },
	{ "blendlight_fs", Q4M_STAGE_FRAGMENT, "q4m_blendlight.metal", Q4M_TIER_CORE, 0u },

	{ "softparticle_fs", Q4M_STAGE_FRAGMENT, "q4m_softparticle.metal", Q4M_TIER_CORE, 0u },

	{ "heathaze_vs", Q4M_STAGE_VERTEX, "q4m_material.metal", Q4M_TIER_MATERIAL,
		Q4M_FC_BIT(Q4M_FC_HAZE) },
	{ "heathaze_fs", Q4M_STAGE_FRAGMENT, "q4m_material.metal", Q4M_TIER_MATERIAL,
		Q4M_FC_BIT(Q4M_FC_ALPHATEST) | Q4M_FC_BIT(Q4M_FC_LOWERORIGIN) | Q4M_FC_BIT(Q4M_FC_HAZE) },
	{ "bumpyenv_vs", Q4M_STAGE_VERTEX, "q4m_material.metal", Q4M_TIER_MATERIAL, 0u },
	{ "bumpyenv_fs", Q4M_STAGE_FRAGMENT, "q4m_material.metal", Q4M_TIER_MATERIAL,
		Q4M_FC_BIT(Q4M_FC_ALPHATEST) },
	{ "monochrome_fs", Q4M_STAGE_FRAGMENT, "q4m_material.metal", Q4M_TIER_MATERIAL,
		Q4M_FC_BIT(Q4M_FC_ALPHATEST) },
	{ "glass_vs", Q4M_STAGE_VERTEX, "q4m_material.metal", Q4M_TIER_MATERIAL, 0u },
	{ "glass_fs", Q4M_STAGE_FRAGMENT, "q4m_material.metal", Q4M_TIER_MATERIAL,
		Q4M_FC_BIT(Q4M_FC_ALPHATEST) | Q4M_FC_BIT(Q4M_FC_LOWERORIGIN) },
	{ "glasswarp_vs", Q4M_STAGE_VERTEX, "q4m_material.metal", Q4M_TIER_MATERIAL, 0u },
	{ "glasswarp_fs", Q4M_STAGE_FRAGMENT, "q4m_material.metal", Q4M_TIER_MATERIAL,
		Q4M_FC_BIT(Q4M_FC_ALPHATEST) },

	{ "material_st_vs", Q4M_STAGE_VERTEX, "q4m_material.metal", Q4M_TIER_MATERIAL, 0u },
	{ "material_color_vs", Q4M_STAGE_VERTEX, "q4m_material.metal", Q4M_TIER_MATERIAL,
		Q4M_FC_BIT(Q4M_FC_VERTEXCOLOR) },
	{ "material_displacement_cube_vs", Q4M_STAGE_VERTEX, "q4m_material.metal", Q4M_TIER_MATERIAL,
		Q4M_FC_BIT(Q4M_FC_VERTEXCOLOR) },
	{ "material_sniper_stretch2_vs", Q4M_STAGE_VERTEX, "q4m_material.metal", Q4M_TIER_MATERIAL, 0u },
	{ "material_water_vs", Q4M_STAGE_VERTEX, "q4m_material.metal", Q4M_TIER_MATERIAL, 0u },

	{ "material_al_fs", Q4M_STAGE_FRAGMENT, "q4m_material.metal", Q4M_TIER_MATERIAL,
		Q4M_FC_BIT(Q4M_FC_ALPHATEST) | Q4M_FC_BIT(Q4M_FC_LOWERORIGIN) },
	{ "material_blur_fs", Q4M_STAGE_FRAGMENT, "q4m_material.metal", Q4M_TIER_MATERIAL,
		Q4M_FC_BIT(Q4M_FC_ALPHATEST) },
	{ "material_depth_aware_blur_fs", Q4M_STAGE_FRAGMENT, "q4m_material.metal", Q4M_TIER_MATERIAL, 0u },
	{ "material_depth_texture_fs", Q4M_STAGE_FRAGMENT, "q4m_material.metal", Q4M_TIER_MATERIAL,
		Q4M_FC_BIT(Q4M_FC_ALPHATEST) },
	{ "material_depth_texture2_fs", Q4M_STAGE_FRAGMENT, "q4m_material.metal", Q4M_TIER_MATERIAL,
		Q4M_FC_BIT(Q4M_FC_ALPHATEST) },
	{ "material_displacement_fs", Q4M_STAGE_FRAGMENT, "q4m_material.metal", Q4M_TIER_MATERIAL,
		Q4M_FC_BIT(Q4M_FC_ALPHATEST) },
	{ "material_displacement2_fs", Q4M_STAGE_FRAGMENT, "q4m_material.metal", Q4M_TIER_MATERIAL,
		Q4M_FC_BIT(Q4M_FC_ALPHATEST) },
	{ "material_displacement_cube_fs", Q4M_STAGE_FRAGMENT, "q4m_material.metal", Q4M_TIER_MATERIAL,
		Q4M_FC_BIT(Q4M_FC_ALPHATEST) },
	{ "material_displacement_two_stage_fs", Q4M_STAGE_FRAGMENT, "q4m_material.metal", Q4M_TIER_MATERIAL,
		Q4M_FC_BIT(Q4M_FC_ALPHATEST) },
	{ "material_ghost_pulling_fs", Q4M_STAGE_FRAGMENT, "q4m_material.metal", Q4M_TIER_MATERIAL,
		Q4M_FC_BIT(Q4M_FC_ALPHATEST) },
	{ "material_medlabs_fs", Q4M_STAGE_FRAGMENT, "q4m_material.metal", Q4M_TIER_MATERIAL,
		Q4M_FC_BIT(Q4M_FC_ALPHATEST) },
	{ "material_multiply_blend_fs", Q4M_STAGE_FRAGMENT, "q4m_material.metal", Q4M_TIER_MATERIAL,
		Q4M_FC_BIT(Q4M_FC_ALPHATEST) },
	{ "material_smaa_edge_fs", Q4M_STAGE_FRAGMENT, "q4m_material.metal", Q4M_TIER_MATERIAL, 0u },
	{ "material_smaa_weights_fs", Q4M_STAGE_FRAGMENT, "q4m_material.metal", Q4M_TIER_MATERIAL, 0u },
	{ "material_smaa_blend_fs", Q4M_STAGE_FRAGMENT, "q4m_material.metal", Q4M_TIER_MATERIAL, 0u },
	{ "material_sniper_stretch2_fs", Q4M_STAGE_FRAGMENT, "q4m_material.metal", Q4M_TIER_MATERIAL,
		Q4M_FC_BIT(Q4M_FC_ALPHATEST) | Q4M_FC_BIT(Q4M_FC_LOWERORIGIN) },
	{ "material_water_fs", Q4M_STAGE_FRAGMENT, "q4m_material.metal", Q4M_TIER_MATERIAL,
		Q4M_FC_BIT(Q4M_FC_ALPHATEST) | Q4M_FC_BIT(Q4M_FC_LOWERORIGIN) },

	{ "fullscreen_vs", Q4M_STAGE_VERTEX, "q4m_post.metal", Q4M_TIER_POST,
		Q4M_FC_BIT(Q4M_FC_LOWERORIGIN) },
	{ "colormap_fs", Q4M_STAGE_FRAGMENT, "q4m_post.metal", Q4M_TIER_POST, 0u },
	{ "colormap_tile_fs", Q4M_STAGE_FRAGMENT, "q4m_post.metal", Q4M_TIER_POST,
		Q4M_FC_BIT(Q4M_FC_TILEGAMMA) },
	{ "scale_fs", Q4M_STAGE_FRAGMENT, "q4m_post.metal", Q4M_TIER_POST, 0u },

	{ "debug_vs", Q4M_STAGE_VERTEX, "q4m_debug.metal", Q4M_TIER_CORE, 0u },
	{ "debug_fs", Q4M_STAGE_FRAGMENT, "q4m_debug.metal", Q4M_TIER_CORE, 0u },
	{ "debug_tex_fs", Q4M_STAGE_FRAGMENT, "q4m_debug.metal", Q4M_TIER_CORE, 0u },

	{ "player_outline_vs", Q4M_STAGE_VERTEX, "q4m_playervis.metal", Q4M_TIER_CORE, 0u },
	{ "player_outline_fs", Q4M_STAGE_FRAGMENT, "q4m_playervis.metal", Q4M_TIER_CORE, 0u },
	{ "player_rimlight_vs", Q4M_STAGE_VERTEX, "q4m_playervis.metal", Q4M_TIER_CORE, 0u },
	{ "player_rimlight_fs", Q4M_STAGE_FRAGMENT, "q4m_playervis.metal", Q4M_TIER_CORE, 0u },
	{ "player_brightskin_vs", Q4M_STAGE_VERTEX, "q4m_playervis.metal", Q4M_TIER_CORE, 0u },
	{ "player_brightskin_fs", Q4M_STAGE_FRAGMENT, "q4m_playervis.metal", Q4M_TIER_CORE, 0u }
};

static const size_t k_q4m_shader_function_count =
	sizeof(k_q4m_shader_functions) / sizeof(k_q4m_shader_functions[0]);

static const char *const k_vs_names[Q4M_VS_COUNT] = {
	"gui_vs",
	"stage_vs",
	"interaction_vs",
	"shadow_vs",
	"fog_vs",
	"blendlight_vs",
	"heathaze_vs",
	"bumpyenv_vs",
	"glass_vs",
	"glasswarp_vs",
	"material_st_vs",
	"material_color_vs",
	"material_displacement_cube_vs",
	"material_sniper_stretch2_vs",
	"material_water_vs",
	"fullscreen_vs",
	"debug_vs",
	"player_outline_vs",
	"player_rimlight_vs",
	"player_brightskin_vs"
};

static const char *const k_fs_names[Q4M_FS_COUNT] = {
	nullptr,
	"gui_fs",
	"stage_fs",
	"interaction_fs",
	"fog_fs",
	"blendlight_fs",
	"heathaze_fs",
	"bumpyenv_fs",
	"monochrome_fs",
	"glass_fs",
	"glasswarp_fs",
	"material_al_fs",
	"material_blur_fs",
	"material_depth_aware_blur_fs",
	"material_depth_texture_fs",
	"material_depth_texture2_fs",
	"material_displacement_fs",
	"material_displacement2_fs",
	"material_displacement_cube_fs",
	"material_displacement_two_stage_fs",
	"material_ghost_pulling_fs",
	"material_medlabs_fs",
	"material_multiply_blend_fs",
	"material_smaa_edge_fs",
	"material_smaa_weights_fs",
	"material_smaa_blend_fs",
	"material_sniper_stretch2_fs",
	"material_water_fs",
	"colormap_fs",
	"colormap_tile_fs",
	"scale_fs",
	"debug_fs",
	"debug_tex_fs",
	"softparticle_fs",
	"player_outline_fs",
	"player_rimlight_fs",
	"player_brightskin_fs"
};

size_t q4m_shader_function_count(void) {
	return k_q4m_shader_function_count;
}

const q4m_shader_func_t *q4m_shader_function_at(size_t idx) {
	if (idx >= k_q4m_shader_function_count) {
		return nullptr;
	}
	return &k_q4m_shader_functions[idx];
}

const q4m_shader_func_t *q4m_shader_function_find(const char *name) {
	if (name == nullptr || name[0] == '\0') {
		return nullptr;
	}
	for (size_t i = 0; i < k_q4m_shader_function_count; ++i) {
		if (std::strcmp(k_q4m_shader_functions[i].name, name) == 0) {
			return &k_q4m_shader_functions[i];
		}
	}
	return nullptr;
}

const char *q4m_vs_entry_name(q4m_vs_t vs) {
	if (static_cast<unsigned int>(vs) >= static_cast<unsigned int>(Q4M_VS_COUNT)) {
		return nullptr;
	}
	return k_vs_names[vs];
}

const char *q4m_fs_entry_name(q4m_fs_t fs) {
	if (static_cast<unsigned int>(fs) >= static_cast<unsigned int>(Q4M_FS_COUNT)) {
		return nullptr;
	}
	return k_fs_names[fs];
}

uint32_t q4m_vs_fc_mask(q4m_vs_t vs) {
	const q4m_shader_func_t *fn = q4m_shader_function_find(q4m_vs_entry_name(vs));
	return fn != nullptr ? fn->fc_mask : 0u;
}

uint32_t q4m_fs_fc_mask(q4m_fs_t fs) {
	const char *name = q4m_fs_entry_name(fs);
	if (name == nullptr) {
		return 0u;
	}
	const q4m_shader_func_t *fn = q4m_shader_function_find(name);
	return fn != nullptr ? fn->fc_mask : 0u;
}

q4m_variant_tier_t q4m_pso_key_tier(q4m_pso_key_t key) {
	if (key.vs == Q4M_VS_FULLSCREEN) {
		return Q4M_TIER_POST;
	}
	if (key.vs >= Q4M_VS_HEATHAZE && key.vs <= Q4M_VS_MATERIAL_WATER) {
		return Q4M_TIER_MATERIAL;
	}
	if (key.fs >= Q4M_FS_HEATHAZE && key.fs <= Q4M_FS_MATERIAL_WATER) {
		return Q4M_TIER_MATERIAL;
	}
	return Q4M_TIER_CORE;
}

uint64_t q4m_pso_key_pack(q4m_pso_key_t key) {
	uint64_t v = 0;
	v |= (static_cast<uint64_t>(key.vs) & 0x1Fu) << 0;
	v |= (static_cast<uint64_t>(key.fs) & 0x3Fu) << 5;
	v |= (static_cast<uint64_t>(key.layout) & 0x07u) << 11;
	v |= (static_cast<uint64_t>(key.alphaTest) & 0x03u) << 14;
	v |= (static_cast<uint64_t>(key.vertexColor) & 0x03u) << 16;
	v |= (static_cast<uint64_t>(key.texgen) & 0x07u) << 18;
	v |= (static_cast<uint64_t>(key.cube) & 0x01u) << 21;
	v |= (static_cast<uint64_t>(key.ambientLight) & 0x01u) << 22;
	v |= (static_cast<uint64_t>(key.parallax) & 0x01u) << 23;
	v |= (static_cast<uint64_t>(key.lowerOrigin) & 0x01u) << 24;
	v |= (static_cast<uint64_t>(key.haze) & 0x07u) << 25;
	v |= (static_cast<uint64_t>(key.tileGamma) & 0x01u) << 28;
	v |= (static_cast<uint64_t>(key.blend) & 0x1Fu) << 29;
	v |= (static_cast<uint64_t>(key.colorMask) & 0x0Fu) << 34;
	v |= (static_cast<uint64_t>(key.colorFormat) & 0x03u) << 38;
	v |= (static_cast<uint64_t>(key.depthFormat) & 0x01u) << 40;
	v |= (static_cast<uint64_t>(key.samples) & 0x07u) << 41;
	return v;
}

q4m_pso_key_t q4m_pso_key_unpack(uint64_t v) {
	q4m_pso_key_t key;
	std::memset(&key, 0, sizeof(key));
	key.vs           = static_cast<uint32_t>((v >> 0) & 0x1Fu);
	key.fs           = static_cast<uint32_t>((v >> 5) & 0x3Fu);
	key.layout       = static_cast<uint32_t>((v >> 11) & 0x07u);
	key.alphaTest    = static_cast<uint32_t>((v >> 14) & 0x03u);
	key.vertexColor  = static_cast<uint32_t>((v >> 16) & 0x03u);
	key.texgen       = static_cast<uint32_t>((v >> 18) & 0x07u);
	key.cube         = static_cast<uint32_t>((v >> 21) & 0x01u);
	key.ambientLight = static_cast<uint32_t>((v >> 22) & 0x01u);
	key.parallax     = static_cast<uint32_t>((v >> 23) & 0x01u);
	key.lowerOrigin  = static_cast<uint32_t>((v >> 24) & 0x01u);
	key.haze         = static_cast<uint32_t>((v >> 25) & 0x07u);
	key.tileGamma    = static_cast<uint32_t>((v >> 28) & 0x01u);
	key.blend        = static_cast<uint32_t>((v >> 29) & 0x1Fu);
	key.colorMask    = static_cast<uint32_t>((v >> 34) & 0x0Fu);
	key.colorFormat  = static_cast<uint32_t>((v >> 38) & 0x03u);
	key.depthFormat  = static_cast<uint32_t>((v >> 40) & 0x01u);
	key.samples      = static_cast<uint32_t>((v >> 41) & 0x07u);
	return key;
}

bool q4m_pso_key_equal(q4m_pso_key_t a, q4m_pso_key_t b) {
	return q4m_pso_key_pack(a) == q4m_pso_key_pack(b);
}

int q4m_pso_key_format(q4m_pso_key_t key, char *buf, size_t size) {
	const char *vs = q4m_vs_entry_name(static_cast<q4m_vs_t>(key.vs));
	const char *fs = q4m_fs_entry_name(static_cast<q4m_fs_t>(key.fs));
	const char *tier = "core";
	switch (q4m_pso_key_tier(key)) {
		case Q4M_TIER_MATERIAL: tier = "material"; break;
		case Q4M_TIER_POST:     tier = "post"; break;
		default:                tier = "core"; break;
	}
	return std::snprintf(
		buf,
		size,
		"key=0x%016llx tier=%s vs=%s fs=%s lay=%u at=%u vc=%u tg=%u cube=%u amb=%u par=%u lo=%u hz=%u tgma=%u bl=%u cm=0x%x fmt=%u ds=%u msaa=%u",
		static_cast<unsigned long long>(q4m_pso_key_pack(key)),
		tier,
		vs != nullptr ? vs : "?",
		fs != nullptr ? fs : "none",
		static_cast<unsigned int>(key.layout),
		static_cast<unsigned int>(key.alphaTest),
		static_cast<unsigned int>(key.vertexColor),
		static_cast<unsigned int>(key.texgen),
		static_cast<unsigned int>(key.cube),
		static_cast<unsigned int>(key.ambientLight),
		static_cast<unsigned int>(key.parallax),
		static_cast<unsigned int>(key.lowerOrigin),
		static_cast<unsigned int>(key.haze),
		static_cast<unsigned int>(key.tileGamma),
		static_cast<unsigned int>(key.blend),
		static_cast<unsigned int>(key.colorMask),
		static_cast<unsigned int>(key.colorFormat),
		static_cast<unsigned int>(key.depthFormat),
		static_cast<unsigned int>(key.samples));
}

struct q4m_emit_state_t {
	q4m_variant_cb_t cb;
	void            *ctx;
	uint32_t         colorFormat;
	uint32_t         samples;
	size_t           count;
};

static q4m_pso_key_t make_base_key(const q4m_emit_state_t *st, q4m_vs_t vs, q4m_fs_t fs,
                                   q4m_layout_t layout, q4m_blend_t blend, uint32_t colorMask,
                                   q4m_depth_fmt_t depthFormat) {
	q4m_pso_key_t k;
	std::memset(&k, 0, sizeof(k));
	k.vs          = static_cast<uint32_t>(vs);
	k.fs          = static_cast<uint32_t>(fs);
	k.layout      = static_cast<uint32_t>(layout);
	k.blend       = static_cast<uint32_t>(blend);
	k.colorMask   = colorMask;
	k.colorFormat = st->colorFormat;
	k.depthFormat = static_cast<uint32_t>(depthFormat);
	k.samples     = st->samples;
	return k;
}

static void emit(q4m_emit_state_t *st, q4m_pso_key_t k) {
	st->count++;
	if (st->cb != nullptr) {
		st->cb(k, st->ctx);
	}
}

static void enumerate_core(q4m_emit_state_t *st) {
	static const q4m_blend_t k_gui_blends[] = {
		Q4M_BLEND_OPAQUE,
		Q4M_BLEND_ALPHA,
		Q4M_BLEND_ADD,
		Q4M_BLEND_FILTER,
		Q4M_BLEND_MUL2X,
		Q4M_BLEND_SRC_ALPHA_ADD,
		Q4M_BLEND_PREMUL,
		Q4M_BLEND_ZERO_SRC_ALPHA,
		Q4M_BLEND_ALPHA_COVERAGE,
		Q4M_BLEND_ONE_MINUS_DST_COLOR_ONE,
		Q4M_BLEND_DST_COLOR_ONE,
		Q4M_BLEND_ZERO_ONE_MINUS_SRC_COLOR,
		Q4M_BLEND_DST_ALPHA_ONE,
		Q4M_BLEND_DST_ALPHA_INV_DST_ALPHA,
		Q4M_BLEND_ZERO_ZERO,
		Q4M_BLEND_SRC_COLOR_ONE,
		Q4M_BLEND_DST_ALPHA_DST_ALPHA,
		Q4M_BLEND_ONE_INV_SRC_COLOR,
		Q4M_BLEND_DST_COLOR_ONE_MINUS_SRC_ALPHA
	};
	for (uint32_t df = Q4M_DEPTH_FMT_NONE; df <= Q4M_DEPTH_FMT_D32S8; ++df) {
		for (uint32_t vc = Q4M_VC_NONE; vc <= Q4M_VC_INVERSE; ++vc) {
			for (uint32_t at = Q4M_AT_OFF; at <= Q4M_AT_LESS; ++at) {
				for (size_t bi = 0; bi < sizeof(k_gui_blends) / sizeof(k_gui_blends[0]); ++bi) {
					q4m_pso_key_t k = make_base_key(st, Q4M_VS_GUI, Q4M_FS_GUI,
						Q4M_LAYOUT_DRAWVERT, k_gui_blends[bi], 0xFu,
						static_cast<q4m_depth_fmt_t>(df));
					k.vertexColor = vc;
					k.alphaTest = at;
					emit(st, k);
				}
			}
		}
		for (uint32_t vc = Q4M_VC_MODULATE; vc <= Q4M_VC_INVERSE; ++vc) {
			for (uint32_t at = Q4M_AT_OFF; at <= Q4M_AT_GREATER; ++at) {
				for (size_t bi = 0; bi < sizeof(k_gui_blends) / sizeof(k_gui_blends[0]); ++bi) {
					q4m_pso_key_t k = make_base_key(st, Q4M_VS_GUI, Q4M_FS_GUI,
						Q4M_LAYOUT_DRAWVERT_GUI_COLOR, k_gui_blends[bi], 0xFu,
						static_cast<q4m_depth_fmt_t>(df));
					k.vertexColor = vc;
					k.alphaTest = at;
					emit(st, k);
				}
			}
		}
		static const uint32_t k_gui_alt_masks[] = { 0x7u, 0x8u };
		static const q4m_blend_t k_gui_alt_blends[] = {
			Q4M_BLEND_OPAQUE,
			Q4M_BLEND_ALPHA,
			Q4M_BLEND_ADD,
			Q4M_BLEND_DST_ALPHA_ONE
		};
		for (size_t mi = 0; mi < 2; ++mi) {
			for (uint32_t vc = Q4M_VC_NONE; vc <= Q4M_VC_MODULATE; ++vc) {
				for (uint32_t at = Q4M_AT_OFF; at <= Q4M_AT_GREATER; ++at) {
					for (size_t bi = 0; bi < sizeof(k_gui_alt_blends) / sizeof(k_gui_alt_blends[0]); ++bi) {
						q4m_pso_key_t k = make_base_key(st, Q4M_VS_GUI, Q4M_FS_GUI,
							Q4M_LAYOUT_DRAWVERT, k_gui_alt_blends[bi], k_gui_alt_masks[mi],
							static_cast<q4m_depth_fmt_t>(df));
						k.vertexColor = vc;
						k.alphaTest = at;
						emit(st, k);
					}
				}
			}
		}
	}

	static const q4m_blend_t k_stage_blends[] = {
		Q4M_BLEND_OPAQUE,
		Q4M_BLEND_ALPHA,
		Q4M_BLEND_ADD,
		Q4M_BLEND_FILTER,
		Q4M_BLEND_MUL2X,
		Q4M_BLEND_SRC_ALPHA_ADD,
		Q4M_BLEND_PREMUL,
		Q4M_BLEND_DST_COLOR_ONE_MINUS_SRC_ALPHA
	};
	for (uint32_t vc = Q4M_VC_NONE; vc <= Q4M_VC_INVERSE; ++vc) {
		for (uint32_t at = Q4M_AT_OFF; at <= Q4M_AT_LESS; ++at) {
			for (size_t bi = 0; bi < sizeof(k_stage_blends) / sizeof(k_stage_blends[0]); ++bi) {
				q4m_pso_key_t k = make_base_key(st, Q4M_VS_STAGE, Q4M_FS_STAGE,
					Q4M_LAYOUT_DRAWVERT, k_stage_blends[bi], 0xFu, Q4M_DEPTH_FMT_D32S8);
				k.vertexColor = vc;
				k.alphaTest = at;
				k.texgen = Q4M_TEXGEN_EXPLICIT;
				k.cube = 0u;
				emit(st, k);
			}
		}
	}
	for (uint32_t at = Q4M_AT_OFF; at <= Q4M_AT_GREATER; ++at) {
		q4m_pso_key_t k = make_base_key(st, Q4M_VS_STAGE, Q4M_FS_STAGE,
			Q4M_LAYOUT_DRAWVERT, Q4M_BLEND_OPAQUE, 0x0u, Q4M_DEPTH_FMT_D32S8);
		k.vertexColor = Q4M_VC_NONE;
		k.alphaTest = at;
		k.texgen = Q4M_TEXGEN_EXPLICIT;
		k.cube = 0u;
		emit(st, k);
	}

	static const q4m_blend_t k_screen_blends[] = {
		Q4M_BLEND_OPAQUE, Q4M_BLEND_ALPHA, Q4M_BLEND_ADD
	};
	for (uint32_t vc = Q4M_VC_NONE; vc <= Q4M_VC_INVERSE; ++vc) {
		for (uint32_t at = Q4M_AT_OFF; at <= Q4M_AT_GREATER; ++at) {
			for (size_t bi = 0; bi < 3u; ++bi) {
				q4m_pso_key_t k = make_base_key(st, Q4M_VS_STAGE, Q4M_FS_STAGE,
					Q4M_LAYOUT_DRAWVERT, k_screen_blends[bi], 0xFu, Q4M_DEPTH_FMT_D32S8);
				k.vertexColor = vc;
				k.alphaTest = at;
				k.texgen = Q4M_TEXGEN_SCREEN;
				k.cube = 0u;
				emit(st, k);
			}
		}
	}

	for (uint32_t vc = Q4M_VC_NONE; vc <= Q4M_VC_MODULATE; ++vc) {
		for (uint32_t at = Q4M_AT_OFF; at <= Q4M_AT_GREATER; ++at) {
			for (size_t bi = 0; bi < 3u; ++bi) {
				q4m_pso_key_t k = make_base_key(st, Q4M_VS_STAGE, Q4M_FS_STAGE,
					Q4M_LAYOUT_DRAWVERT, k_screen_blends[bi], 0xFu, Q4M_DEPTH_FMT_D32S8);
				k.vertexColor = vc;
				k.alphaTest = at;
				k.texgen = Q4M_TEXGEN_REFLECT_CUBE;
				k.cube = 1u;
				emit(st, k);
			}
		}
	}

	for (uint32_t tg = Q4M_TEXGEN_SKYBOX; tg <= Q4M_TEXGEN_WOBBLESKY; ++tg) {
		q4m_pso_key_t k = make_base_key(st, Q4M_VS_STAGE, Q4M_FS_STAGE,
			Q4M_LAYOUT_DRAWVERT_SKYDIR, Q4M_BLEND_OPAQUE, 0xFu, Q4M_DEPTH_FMT_D32S8);
		k.texgen = tg;
		k.cube = 1u;
		emit(st, k);
	}

	for (uint32_t vc = Q4M_VC_NONE; vc <= Q4M_VC_MODULATE; ++vc) {
		for (uint32_t bi = 0; bi < 2u; ++bi) {
			q4m_pso_key_t k = make_base_key(st, Q4M_VS_STAGE, Q4M_FS_STAGE,
				Q4M_LAYOUT_DRAWVERT,
				bi == 0u ? Q4M_BLEND_OPAQUE : Q4M_BLEND_ADD,
				0xFu, Q4M_DEPTH_FMT_D32S8);
			k.vertexColor = vc;
			k.texgen = Q4M_TEXGEN_DIFFUSE_CUBE;
			k.cube = 1u;
			emit(st, k);
		}
	}

	for (uint32_t vc = Q4M_VC_NONE; vc <= Q4M_VC_INVERSE; ++vc) {
		for (uint32_t amb = 0u; amb <= 1u; ++amb) {
			const uint32_t maxPar = amb ? 0u : 1u;
			for (uint32_t par = 0u; par <= maxPar; ++par) {
				for (uint32_t at = Q4M_AT_OFF; at <= Q4M_AT_GREATER; ++at) {
					q4m_pso_key_t k = make_base_key(st, Q4M_VS_INTERACTION, Q4M_FS_INTERACTION,
						Q4M_LAYOUT_DRAWVERT, Q4M_BLEND_ADD, 0xFu, Q4M_DEPTH_FMT_D32S8);
					k.vertexColor = vc;
					k.ambientLight = amb;
					k.parallax = par;
					k.alphaTest = at;
					emit(st, k);
				}
			}
		}
	}

	emit(st, make_base_key(st, Q4M_VS_SHADOW, Q4M_FS_NONE,
		Q4M_LAYOUT_SHADOW, Q4M_BLEND_OPAQUE, 0x0u, Q4M_DEPTH_FMT_D32S8));

	emit(st, make_base_key(st, Q4M_VS_FOG, Q4M_FS_FOG,
		Q4M_LAYOUT_DRAWVERT, Q4M_BLEND_ALPHA, 0xFu, Q4M_DEPTH_FMT_D32S8));

	static const q4m_blend_t k_blendlight_blends[] = {
		Q4M_BLEND_OPAQUE,
		Q4M_BLEND_ALPHA,
		Q4M_BLEND_ADD,
		Q4M_BLEND_FILTER,
		Q4M_BLEND_MUL2X,
		Q4M_BLEND_SRC_ALPHA_ADD,
		Q4M_BLEND_PREMUL,
		Q4M_BLEND_ZERO_SRC_ALPHA,
		Q4M_BLEND_ONE_MINUS_DST_COLOR_ONE,
		Q4M_BLEND_DST_COLOR_ONE,
		Q4M_BLEND_ZERO_ONE_MINUS_SRC_COLOR,
		Q4M_BLEND_DST_ALPHA_ONE,
		Q4M_BLEND_DST_ALPHA_INV_DST_ALPHA,
		Q4M_BLEND_ZERO_ZERO,
		Q4M_BLEND_SRC_COLOR_ONE,
		Q4M_BLEND_DST_ALPHA_DST_ALPHA,
		Q4M_BLEND_ONE_INV_SRC_COLOR,
		Q4M_BLEND_DST_COLOR_ONE_MINUS_SRC_ALPHA
	};
	for (size_t bi = 0; bi < sizeof(k_blendlight_blends) / sizeof(k_blendlight_blends[0]); ++bi) {
		emit(st, make_base_key(st, Q4M_VS_BLENDLIGHT, Q4M_FS_BLENDLIGHT,
			Q4M_LAYOUT_DRAWVERT, k_blendlight_blends[bi], 0xFu, Q4M_DEPTH_FMT_D32S8));
	}

	static const uint32_t k_sp_masks[] = { 0xFu, 0x7u };
	for (uint32_t vc = Q4M_VC_NONE; vc <= Q4M_VC_INVERSE; ++vc) {
		for (uint32_t bi = 0u; bi < 2u; ++bi) {
			const q4m_blend_t bl = bi == 0u ? Q4M_BLEND_ALPHA : Q4M_BLEND_ADD;
			for (size_t mi = 0; mi < 2u; ++mi) {
				q4m_pso_key_t k = make_base_key(st, Q4M_VS_GUI, Q4M_FS_SOFT_PARTICLE,
					Q4M_LAYOUT_DRAWVERT, bl, k_sp_masks[mi], Q4M_DEPTH_FMT_D32S8);
				k.vertexColor = vc;
				emit(st, k);
			}
		}
	}

	for (uint32_t df = Q4M_DEPTH_FMT_NONE; df <= Q4M_DEPTH_FMT_D32S8; ++df) {
		for (uint32_t fi = 0u; fi < 2u; ++fi) {
			const q4m_fs_t fs = fi == 0u ? Q4M_FS_DEBUG : Q4M_FS_DEBUG_TEX;
			emit(st, make_base_key(st, Q4M_VS_DEBUG, fs,
				Q4M_LAYOUT_DEBUG, Q4M_BLEND_OPAQUE, 0xFu, static_cast<q4m_depth_fmt_t>(df)));
			emit(st, make_base_key(st, Q4M_VS_DEBUG, fs,
				Q4M_LAYOUT_DEBUG, Q4M_BLEND_ALPHA, 0xFu, static_cast<q4m_depth_fmt_t>(df)));
		}
	}

	emit(st, make_base_key(st, Q4M_VS_PLAYER_OUTLINE, Q4M_FS_NONE,
		Q4M_LAYOUT_DRAWVERT, Q4M_BLEND_OPAQUE, 0x0u, Q4M_DEPTH_FMT_D32S8));
	emit(st, make_base_key(st, Q4M_VS_PLAYER_OUTLINE, Q4M_FS_PLAYER_OUTLINE,
		Q4M_LAYOUT_DRAWVERT, Q4M_BLEND_ALPHA, 0xFu, Q4M_DEPTH_FMT_D32S8));
	emit(st, make_base_key(st, Q4M_VS_PLAYER_RIMLIGHT, Q4M_FS_PLAYER_RIMLIGHT,
		Q4M_LAYOUT_DRAWVERT, Q4M_BLEND_ADD, 0xFu, Q4M_DEPTH_FMT_D32S8));
	emit(st, make_base_key(st, Q4M_VS_PLAYER_BRIGHTSKIN, Q4M_FS_PLAYER_BRIGHTSKIN,
		Q4M_LAYOUT_DRAWVERT, Q4M_BLEND_ALPHA, 0xFu, Q4M_DEPTH_FMT_D32S8));
}

static void enumerate_material(q4m_emit_state_t *st) {
	static const q4m_blend_t k_mat_blends[] = { Q4M_BLEND_OPAQUE, Q4M_BLEND_ALPHA, Q4M_BLEND_ADD };

	for (uint32_t df = Q4M_DEPTH_FMT_NONE; df <= Q4M_DEPTH_FMT_D32S8; ++df) {
		for (uint32_t hz = 0u; hz < Q4M_HAZE_COUNT; ++hz) {
			for (uint32_t lo = 0u; lo <= 1u; ++lo) {
				for (uint32_t at = Q4M_AT_OFF; at <= Q4M_AT_GREATER; ++at) {
					for (uint32_t bi = 0u; bi < 2u; ++bi) {
						q4m_pso_key_t k = make_base_key(st, Q4M_VS_HEATHAZE, Q4M_FS_HEATHAZE,
							Q4M_LAYOUT_DRAWVERT, k_mat_blends[bi], 0xFu, static_cast<q4m_depth_fmt_t>(df));
						k.haze = hz;
						k.lowerOrigin = lo;
						k.alphaTest = at;
						emit(st, k);
					}
				}
			}
		}

		for (uint32_t at = Q4M_AT_OFF; at <= Q4M_AT_GREATER; ++at) {
			for (uint32_t bi = 0u; bi < 2u; ++bi) {
				q4m_pso_key_t k = make_base_key(st, Q4M_VS_MATERIAL_ST, Q4M_FS_MONOCHROME,
					Q4M_LAYOUT_DRAWVERT, k_mat_blends[bi], 0xFu, static_cast<q4m_depth_fmt_t>(df));
				k.alphaTest = at;
				emit(st, k);
			}
		}

		for (uint32_t lo = 0u; lo <= 1u; ++lo) {
			for (uint32_t at = Q4M_AT_OFF; at <= Q4M_AT_GREATER; ++at) {
				for (uint32_t bi = 0u; bi < 2u; ++bi) {
					q4m_pso_key_t k = make_base_key(st, Q4M_VS_GLASS, Q4M_FS_GLASS,
						Q4M_LAYOUT_DRAWVERT, k_mat_blends[bi], 0xFu, static_cast<q4m_depth_fmt_t>(df));
					k.lowerOrigin = lo;
					k.alphaTest = at;
					emit(st, k);
				}
			}
		}

		emit(st, make_base_key(st, Q4M_VS_MATERIAL_ST, Q4M_FS_MATERIAL_BLUR,
			Q4M_LAYOUT_DRAWVERT, Q4M_BLEND_OPAQUE, 0xFu, static_cast<q4m_depth_fmt_t>(df)));
		emit(st, make_base_key(st, Q4M_VS_MATERIAL_ST, Q4M_FS_MATERIAL_DEPTH_AWARE_BLUR,
			Q4M_LAYOUT_DRAWVERT, Q4M_BLEND_OPAQUE, 0xFu, static_cast<q4m_depth_fmt_t>(df)));

		emit(st, make_base_key(st, Q4M_VS_MATERIAL_ST, Q4M_FS_MATERIAL_SMAA_EDGE,
			Q4M_LAYOUT_DRAWVERT, Q4M_BLEND_OPAQUE, 0xFu, static_cast<q4m_depth_fmt_t>(df)));
		emit(st, make_base_key(st, Q4M_VS_MATERIAL_ST, Q4M_FS_MATERIAL_SMAA_WEIGHTS,
			Q4M_LAYOUT_DRAWVERT, Q4M_BLEND_OPAQUE, 0xFu, static_cast<q4m_depth_fmt_t>(df)));
		emit(st, make_base_key(st, Q4M_VS_MATERIAL_ST, Q4M_FS_MATERIAL_SMAA_BLEND,
			Q4M_LAYOUT_DRAWVERT, Q4M_BLEND_OPAQUE, 0xFu, static_cast<q4m_depth_fmt_t>(df)));

		for (uint32_t lo = 0u; lo <= 1u; ++lo) {
			for (uint32_t bi = 0u; bi < 2u; ++bi) {
				q4m_pso_key_t ks = make_base_key(st, Q4M_VS_MATERIAL_SNIPER_STRETCH2,
					Q4M_FS_MATERIAL_SNIPER_STRETCH2,
					Q4M_LAYOUT_DRAWVERT, k_mat_blends[bi], 0xFu, static_cast<q4m_depth_fmt_t>(df));
				ks.lowerOrigin = lo;
				emit(st, ks);
			}
		}
	}

	for (uint32_t at = Q4M_AT_OFF; at <= Q4M_AT_GREATER; ++at) {
		for (size_t bi = 0; bi < 3u; ++bi) {
			q4m_pso_key_t k = make_base_key(st, Q4M_VS_BUMPYENV, Q4M_FS_BUMPYENV,
				Q4M_LAYOUT_DRAWVERT, k_mat_blends[bi], 0xFu, Q4M_DEPTH_FMT_D32S8);
			k.alphaTest = at;
			emit(st, k);
		}
	}

	for (uint32_t at = Q4M_AT_OFF; at <= Q4M_AT_GREATER; ++at) {
		q4m_pso_key_t k = make_base_key(st, Q4M_VS_GLASSWARP, Q4M_FS_GLASSWARP,
			Q4M_LAYOUT_DRAWVERT, Q4M_BLEND_OPAQUE, 0xFu, Q4M_DEPTH_FMT_D32S8);
		k.alphaTest = at;
		emit(st, k);
	}

	for (uint32_t lo = 0u; lo <= 1u; ++lo) {
		q4m_pso_key_t k = make_base_key(st, Q4M_VS_MATERIAL_ST, Q4M_FS_MATERIAL_AL,
			Q4M_LAYOUT_DRAWVERT, Q4M_BLEND_ADD, 0xFu, Q4M_DEPTH_FMT_D32S8);
		k.lowerOrigin = lo;
		emit(st, k);
	}

	for (uint32_t at = Q4M_AT_OFF; at <= Q4M_AT_GREATER; ++at) {
		q4m_pso_key_t k1 = make_base_key(st, Q4M_VS_MATERIAL_ST, Q4M_FS_MATERIAL_DEPTH_TEXTURE,
			Q4M_LAYOUT_DRAWVERT, Q4M_BLEND_OPAQUE, 0xFu, Q4M_DEPTH_FMT_D32S8);
		k1.alphaTest = at;
		emit(st, k1);

		q4m_pso_key_t k2 = make_base_key(st, Q4M_VS_MATERIAL_ST, Q4M_FS_MATERIAL_DEPTH_TEXTURE2,
			Q4M_LAYOUT_DRAWVERT, Q4M_BLEND_OPAQUE, 0xFu, Q4M_DEPTH_FMT_D32S8);
		k2.alphaTest = at;
		emit(st, k2);
	}

	emit(st, make_base_key(st, Q4M_VS_MATERIAL_ST, Q4M_FS_MATERIAL_MEDLABS,
		Q4M_LAYOUT_DRAWVERT, Q4M_BLEND_ALPHA, 0xFu, Q4M_DEPTH_FMT_D32S8));

	static const q4m_fs_t k_color_mat_fs[] = {
		Q4M_FS_MATERIAL_DISPLACEMENT,
		Q4M_FS_MATERIAL_DISPLACEMENT2,
		Q4M_FS_MATERIAL_DISPLACEMENT_TWO_STAGE,
		Q4M_FS_MATERIAL_GHOST_PULLING,
		Q4M_FS_MATERIAL_MULTIPLY_BLEND
	};
	for (size_t fi = 0; fi < sizeof(k_color_mat_fs) / sizeof(k_color_mat_fs[0]); ++fi) {
		const q4m_blend_t bl = (k_color_mat_fs[fi] == Q4M_FS_MATERIAL_MULTIPLY_BLEND)
			? Q4M_BLEND_MUL2X : Q4M_BLEND_ALPHA;
		for (uint32_t vc = Q4M_VC_NONE; vc <= Q4M_VC_MODULATE; ++vc) {
			q4m_pso_key_t k = make_base_key(st, Q4M_VS_MATERIAL_COLOR, k_color_mat_fs[fi],
				Q4M_LAYOUT_DRAWVERT, bl, 0xFu, Q4M_DEPTH_FMT_D32S8);
			k.vertexColor = vc;
			emit(st, k);
		}
	}

	for (uint32_t vc = Q4M_VC_NONE; vc <= Q4M_VC_MODULATE; ++vc) {
		q4m_pso_key_t k = make_base_key(st, Q4M_VS_MATERIAL_DISPLACEMENT_CUBE,
			Q4M_FS_MATERIAL_DISPLACEMENT_CUBE,
			Q4M_LAYOUT_DRAWVERT, Q4M_BLEND_OPAQUE, 0xFu, Q4M_DEPTH_FMT_D32S8);
		k.vertexColor = vc;
		emit(st, k);
	}

	for (uint32_t lo = 0u; lo <= 1u; ++lo) {
		for (uint32_t bi = 0u; bi < 2u; ++bi) {
			q4m_pso_key_t kw = make_base_key(st, Q4M_VS_MATERIAL_WATER, Q4M_FS_MATERIAL_WATER,
				Q4M_LAYOUT_DRAWVERT, k_mat_blends[bi], 0xFu, Q4M_DEPTH_FMT_D32S8);
			kw.lowerOrigin = lo;
			emit(st, kw);
		}
	}
}

static void enumerate_post(q4m_emit_state_t *st) {
	for (uint32_t lo = 0u; lo <= 1u; ++lo) {
		q4m_pso_key_t kc = make_base_key(st, Q4M_VS_FULLSCREEN, Q4M_FS_COLORMAP,
			Q4M_LAYOUT_NONE, Q4M_BLEND_OPAQUE, 0xFu, Q4M_DEPTH_FMT_NONE);
		kc.lowerOrigin = lo;
		emit(st, kc);

		for (uint32_t df = Q4M_DEPTH_FMT_NONE; df <= Q4M_DEPTH_FMT_D32S8; ++df) {
			q4m_pso_key_t ks = make_base_key(st, Q4M_VS_FULLSCREEN, Q4M_FS_SCALE,
				Q4M_LAYOUT_NONE, Q4M_BLEND_OPAQUE, 0xFu, static_cast<q4m_depth_fmt_t>(df));
			ks.lowerOrigin = lo;
			emit(st, ks);
		}
	}

	for (uint32_t df = Q4M_DEPTH_FMT_NONE; df <= Q4M_DEPTH_FMT_D32S8; ++df) {
		q4m_pso_key_t kt = make_base_key(st, Q4M_VS_FULLSCREEN, Q4M_FS_COLORMAP_TILE,
			Q4M_LAYOUT_NONE, Q4M_BLEND_OPAQUE, 0xFu, static_cast<q4m_depth_fmt_t>(df));
		kt.tileGamma = 1u;
		emit(st, kt);
	}
}

size_t q4m_variants_enumerate(const q4m_variant_cfg_t *cfg, q4m_variant_cb_t cb, void *ctx) {
	q4m_variant_cfg_t def;
	if (cfg == nullptr) {
		def.include_core     = true;
		def.include_material = true;
		def.include_post     = true;
		def.color_format     = Q4M_COLOR_FMT_BGRA8;
		def.samples          = 1u;
		cfg = &def;
	}

	q4m_emit_state_t st;
	st.cb          = cb;
	st.ctx         = ctx;
	st.colorFormat = static_cast<uint32_t>(cfg->color_format);
	st.samples     = cfg->samples != 0u ? static_cast<uint32_t>(cfg->samples) : 1u;
	st.count       = 0u;

	if (cfg->include_core) {
		enumerate_core(&st);
	}
	if (cfg->include_material) {
		enumerate_material(&st);
	}
	if (cfg->include_post) {
		enumerate_post(&st);
	}
	return st.count;
}

struct q4m_find_ctx_t {
	uint64_t target;
	bool     found;
};

static void find_key_cb(q4m_pso_key_t key, void *raw) {
	q4m_find_ctx_t *f = static_cast<q4m_find_ctx_t *>(raw);
	if (!f->found && q4m_pso_key_pack(key) == f->target) {
		f->found = true;
	}
}

bool q4m_variants_contains(const q4m_variant_cfg_t *cfg, q4m_pso_key_t key) {
	q4m_find_ctx_t f;
	f.target = q4m_pso_key_pack(key);
	f.found  = false;
	q4m_variants_enumerate(cfg, find_key_cb, &f);
	return f.found;
}

bool q4m_variants_contains_any(q4m_pso_key_t key) {
	q4m_variant_cfg_t cfg;
	cfg.include_core     = true;
	cfg.include_material = true;
	cfg.include_post     = true;
	cfg.color_format     = static_cast<q4m_color_fmt_t>(key.colorFormat);
	cfg.samples          = key.samples != 0u ? static_cast<uint8_t>(key.samples) : 1u;
	return q4m_variants_contains(&cfg, key);
}

struct q4m_keylog_entry_t {
	uint64_t packed;
	bool     in_manifest;
};

static FILE               *s_keylog_fp = nullptr;
static bool                s_keylog_opened = false;
static bool                s_keylog_ever_opened = false;
static q4m_keylog_entry_t *s_keylog_seen = nullptr;
static size_t              s_keylog_len = 0u;
static size_t              s_keylog_cap = 0u;

void q4m_keylog_open_from_env(void) {
	if (s_keylog_opened) {
		return;
	}
	s_keylog_opened = true;
	const char *path = std::getenv("Q4M_KEYLOG");
	if (path == nullptr || path[0] == '\0') {
		return;
	}
	const char *mode = s_keylog_ever_opened ? "a" : "w";
	s_keylog_fp = std::fopen(path, mode);
	if (s_keylog_fp != nullptr) {
		s_keylog_ever_opened = true;
	}
}

bool q4m_keylog_record(q4m_pso_key_t key) {
	const uint64_t packed = q4m_pso_key_pack(key);

	for (size_t i = 0; i < s_keylog_len; ++i) {
		if (s_keylog_seen[i].packed == packed) {
			return s_keylog_seen[i].in_manifest;
		}
	}

	const bool in_manifest = q4m_variants_contains_any(key);

	if (s_keylog_len == s_keylog_cap) {
		const size_t next_cap = s_keylog_cap == 0u ? 64u : s_keylog_cap * 2u;
		q4m_keylog_entry_t *grown = static_cast<q4m_keylog_entry_t *>(
			std::realloc(s_keylog_seen, next_cap * sizeof(q4m_keylog_entry_t)));
		if (grown != nullptr) {
			s_keylog_seen = grown;
			s_keylog_cap = next_cap;
		}
	}
	if (s_keylog_len < s_keylog_cap) {
		s_keylog_seen[s_keylog_len].packed = packed;
		s_keylog_seen[s_keylog_len].in_manifest = in_manifest;
		s_keylog_len++;
	}

	if (s_keylog_fp != nullptr) {
		char line[256];
		q4m_pso_key_format(key, line, sizeof(line));
		std::fprintf(s_keylog_fp, "%s\n", line);
		std::fflush(s_keylog_fp);
	}
	return in_manifest;
}

void q4m_keylog_close(void) {
	if (s_keylog_fp != nullptr) {
		std::fflush(s_keylog_fp);
		std::fclose(s_keylog_fp);
		s_keylog_fp = nullptr;
	}
	std::free(s_keylog_seen);
	s_keylog_seen = nullptr;
	s_keylog_len = 0u;
	s_keylog_cap = 0u;
	s_keylog_opened = false;
}
