// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifndef __Q4M_VARIANTS_H__
#define __Q4M_VARIANTS_H__

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "shaders/q4m_common.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
	Q4M_STAGE_VERTEX   = 0,
	Q4M_STAGE_FRAGMENT = 1
} q4m_shader_stage_t;

typedef enum {
	Q4M_TIER_CORE     = 0,
	Q4M_TIER_MATERIAL = 1,
	Q4M_TIER_POST     = 2
} q4m_variant_tier_t;

typedef enum {
	Q4M_VS_GUI                       = 0,
	Q4M_VS_STAGE                     = 1,
	Q4M_VS_INTERACTION               = 2,
	Q4M_VS_SHADOW                    = 3,
	Q4M_VS_FOG                       = 4,
	Q4M_VS_BLENDLIGHT                = 5,
	Q4M_VS_HEATHAZE                  = 6,
	Q4M_VS_BUMPYENV                  = 7,
	Q4M_VS_GLASS                     = 8,
	Q4M_VS_GLASSWARP                 = 9,
	Q4M_VS_MATERIAL_ST               = 10,
	Q4M_VS_MATERIAL_COLOR            = 11,
	Q4M_VS_MATERIAL_DISPLACEMENT_CUBE = 12,
	Q4M_VS_MATERIAL_SNIPER_STRETCH2  = 13,
	Q4M_VS_MATERIAL_WATER            = 14,
	Q4M_VS_FULLSCREEN                = 15,
	Q4M_VS_DEBUG                     = 16,
	Q4M_VS_PLAYER_OUTLINE            = 17,
	Q4M_VS_PLAYER_RIMLIGHT           = 18,
	Q4M_VS_PLAYER_BRIGHTSKIN         = 19,
	Q4M_VS_COUNT                     = 20
} q4m_vs_t;

typedef enum {
	Q4M_FS_NONE                           = 0,
	Q4M_FS_GUI                            = 1,
	Q4M_FS_STAGE                          = 2,
	Q4M_FS_INTERACTION                    = 3,
	Q4M_FS_FOG                            = 4,
	Q4M_FS_BLENDLIGHT                     = 5,
	Q4M_FS_HEATHAZE                       = 6,
	Q4M_FS_BUMPYENV                       = 7,
	Q4M_FS_MONOCHROME                     = 8,
	Q4M_FS_GLASS                          = 9,
	Q4M_FS_GLASSWARP                      = 10,
	Q4M_FS_MATERIAL_AL                    = 11,
	Q4M_FS_MATERIAL_BLUR                  = 12,
	Q4M_FS_MATERIAL_DEPTH_AWARE_BLUR      = 13,
	Q4M_FS_MATERIAL_DEPTH_TEXTURE         = 14,
	Q4M_FS_MATERIAL_DEPTH_TEXTURE2        = 15,
	Q4M_FS_MATERIAL_DISPLACEMENT          = 16,
	Q4M_FS_MATERIAL_DISPLACEMENT2         = 17,
	Q4M_FS_MATERIAL_DISPLACEMENT_CUBE     = 18,
	Q4M_FS_MATERIAL_DISPLACEMENT_TWO_STAGE = 19,
	Q4M_FS_MATERIAL_GHOST_PULLING         = 20,
	Q4M_FS_MATERIAL_MEDLABS               = 21,
	Q4M_FS_MATERIAL_MULTIPLY_BLEND        = 22,
	Q4M_FS_MATERIAL_SMAA_EDGE             = 23,
	Q4M_FS_MATERIAL_SMAA_WEIGHTS          = 24,
	Q4M_FS_MATERIAL_SMAA_BLEND            = 25,
	Q4M_FS_MATERIAL_SNIPER_STRETCH2       = 26,
	Q4M_FS_MATERIAL_WATER                 = 27,
	Q4M_FS_COLORMAP                       = 28,
	Q4M_FS_COLORMAP_TILE                  = 29,
	Q4M_FS_SCALE                          = 30,
	Q4M_FS_DEBUG                          = 31,
	Q4M_FS_DEBUG_TEX                      = 32,
	Q4M_FS_SOFT_PARTICLE                  = 33,
	Q4M_FS_PLAYER_OUTLINE                 = 34,
	Q4M_FS_PLAYER_RIMLIGHT                = 35,
	Q4M_FS_PLAYER_BRIGHTSKIN              = 36,
	Q4M_FS_COUNT                          = 37
} q4m_fs_t;

typedef enum {
	Q4M_LAYOUT_NONE               = 0,
	Q4M_LAYOUT_DRAWVERT           = 1,
	Q4M_LAYOUT_DRAWVERT_GUI_COLOR = 2,
	Q4M_LAYOUT_DRAWVERT_SKYDIR    = 3,
	Q4M_LAYOUT_SHADOW             = 4,
	Q4M_LAYOUT_DEBUG              = 5,
	Q4M_LAYOUT_COUNT              = 6
} q4m_layout_t;

typedef enum {
	Q4M_BLEND_OPAQUE                   = 0,
	Q4M_BLEND_ALPHA                    = 1,
	Q4M_BLEND_ADD                      = 2,
	Q4M_BLEND_FILTER                   = 3,
	Q4M_BLEND_MUL2X                    = 4,
	Q4M_BLEND_SRC_ALPHA_ADD            = 5,
	Q4M_BLEND_PREMUL                   = 6,
	Q4M_BLEND_ZERO_SRC_ALPHA           = 7,
	Q4M_BLEND_ALPHA_COVERAGE           = 8,
	Q4M_BLEND_ONE_MINUS_DST_COLOR_ONE  = 9,
	Q4M_BLEND_DST_COLOR_ONE            = 10,
	Q4M_BLEND_ZERO_ONE_MINUS_SRC_COLOR = 11,
	Q4M_BLEND_DST_ALPHA_ONE            = 12,
	Q4M_BLEND_DST_ALPHA_INV_DST_ALPHA  = 13,
	Q4M_BLEND_ZERO_ZERO                = 14,
	Q4M_BLEND_SRC_COLOR_ONE            = 15,
	Q4M_BLEND_DST_ALPHA_DST_ALPHA      = 16,
	Q4M_BLEND_ONE_INV_SRC_COLOR        = 17,
	Q4M_BLEND_DST_COLOR_ONE_MINUS_SRC_ALPHA = 18,
	Q4M_BLEND_COUNT                    = 19,
	Q4M_BLEND_UNKNOWN                  = 31
} q4m_blend_t;

typedef enum {
	Q4M_COLOR_FMT_BGRA8   = 0,
	Q4M_COLOR_FMT_RGBA16F = 1,
	Q4M_COLOR_FMT_RGBA8   = 2,
	Q4M_COLOR_FMT_COUNT   = 3
} q4m_color_fmt_t;

typedef enum {
	Q4M_DEPTH_FMT_NONE = 0,
	Q4M_DEPTH_FMT_D32S8 = 1
} q4m_depth_fmt_t;

#define Q4M_FC_BIT(idx) (1u << (idx))

typedef struct {
	const char        *name;
	q4m_shader_stage_t stage;
	const char        *file;
	q4m_variant_tier_t tier;
	uint32_t           fc_mask;
} q4m_shader_func_t;

typedef struct {
	uint32_t vs           : 5;
	uint32_t fs           : 6;
	uint32_t layout       : 3;
	uint32_t alphaTest    : 2;
	uint32_t vertexColor  : 2;
	uint32_t texgen       : 3;
	uint32_t cube         : 1;
	uint32_t ambientLight : 1;
	uint32_t parallax     : 1;
	uint32_t lowerOrigin  : 1;
	uint32_t haze         : 3;
	uint32_t tileGamma    : 1;
	uint32_t pad0         : 3;

	uint32_t blend        : 5;
	uint32_t colorMask    : 4;
	uint32_t colorFormat  : 2;
	uint32_t depthFormat  : 1;
	uint32_t samples      : 3;
	uint32_t reserved     : 17;
} q4m_pso_key_t;

Q4M_STATIC_ASSERT(sizeof(q4m_pso_key_t) == 8u, "q4m_pso_key_t must be 8 bytes");

typedef struct {
	bool            include_core;
	bool            include_material;
	bool            include_post;
	q4m_color_fmt_t color_format;
	uint8_t         samples;
} q4m_variant_cfg_t;

typedef void (*q4m_variant_cb_t)(q4m_pso_key_t key, void *ctx);

size_t q4m_shader_function_count(void);
const q4m_shader_func_t *q4m_shader_function_at(size_t idx);
const q4m_shader_func_t *q4m_shader_function_find(const char *name);

const char *q4m_vs_entry_name(q4m_vs_t vs);
const char *q4m_fs_entry_name(q4m_fs_t fs);
uint32_t q4m_vs_fc_mask(q4m_vs_t vs);
uint32_t q4m_fs_fc_mask(q4m_fs_t fs);
q4m_variant_tier_t q4m_pso_key_tier(q4m_pso_key_t key);

uint64_t q4m_pso_key_pack(q4m_pso_key_t key);
q4m_pso_key_t q4m_pso_key_unpack(uint64_t packed);
bool q4m_pso_key_equal(q4m_pso_key_t a, q4m_pso_key_t b);
int q4m_pso_key_format(q4m_pso_key_t key, char *buf, size_t size);

size_t q4m_variants_enumerate(const q4m_variant_cfg_t *cfg, q4m_variant_cb_t cb, void *ctx);
bool q4m_variants_contains(const q4m_variant_cfg_t *cfg, q4m_pso_key_t key);
bool q4m_variants_contains_any(q4m_pso_key_t key);

void q4m_keylog_open_from_env(void);
bool q4m_keylog_record(q4m_pso_key_t key);
void q4m_keylog_close(void);

#ifdef __cplusplus
}
#endif

#endif
