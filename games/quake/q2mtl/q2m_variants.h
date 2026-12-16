/*
Copyright (C) 2026 QL on Mac contributors

This program is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2 of the License, or
(at your option) any later version.
*/

#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

enum {
    Q2M_FC_ALPHATEST     = 0,
    Q2M_FC_REPLACE       = 1,
    Q2M_FC_SCROLL        = 2,
    Q2M_FC_LIGHTMAP      = 3,
    Q2M_FC_WARP          = 4,
    Q2M_FC_INTENSITY     = 5,
    Q2M_FC_GLOWMAP       = 6,
    Q2M_FC_CLASSIC_SKY   = 7,
    Q2M_FC_DEFAULT_SKY   = 8,
    Q2M_FC_DEFAULT_FLARE = 9,
    Q2M_FC_MESH_LERP     = 10,
    Q2M_FC_MESH_SHELL    = 11,
    Q2M_FC_MESH_SHADE    = 12,
    Q2M_FC_FOG_GLOBAL    = 13,
    Q2M_FC_FOG_HEIGHT    = 14,
    Q2M_FC_FOG_SKY       = 15,
    Q2M_FC_BLOOM_GEN     = 16,
    Q2M_FC_BLOOM_OUT     = 17,
    Q2M_FC_BLOOM_SHELL   = 18,
    Q2M_FC_BLUR_GAUSS    = 19,
    Q2M_FC_BLUR_BOX      = 20,
    Q2M_FC_COUNT         = 21,
};

#define Q2M_FC_BIT(idx)         (1u << (idx))
#define Q2M_FC_FOG_MASK         (Q2M_FC_BIT(Q2M_FC_FOG_GLOBAL) | Q2M_FC_BIT(Q2M_FC_FOG_HEIGHT) | Q2M_FC_BIT(Q2M_FC_FOG_SKY))
#define Q2M_FC_BLOOM_MASK       (Q2M_FC_BIT(Q2M_FC_BLOOM_GEN) | Q2M_FC_BIT(Q2M_FC_BLOOM_OUT) | Q2M_FC_BIT(Q2M_FC_BLOOM_SHELL))
#define Q2M_FC_BLUR_MASK        (Q2M_FC_BIT(Q2M_FC_BLUR_GAUSS) | Q2M_FC_BIT(Q2M_FC_BLUR_BOX))

typedef enum {
    Q2M_VS_GENERIC    = 0,
    Q2M_VS_MD2        = 1,
    Q2M_VS_MD5        = 2,
    Q2M_VS_FULLSCREEN = 3,
} q2m_vs_t;

typedef enum {
    Q2M_FS_MAIN           = 0,
    Q2M_FS_NONE           = 1,
    Q2M_FS_TILE_GAMMA     = 2,
    Q2M_FS_CLEAR          = 3,
    Q2M_FS_GAMMA_FALLBACK = 4,
} q2m_fs_t;

typedef enum {
    Q2M_LAYOUT_VA_NONE        = 0,
    Q2M_LAYOUT_VA_SPRITE      = 1,
    Q2M_LAYOUT_VA_EFFECT      = 2,
    Q2M_LAYOUT_VA_NULLMODEL   = 3,
    Q2M_LAYOUT_VA_OCCLUDE     = 4,
    Q2M_LAYOUT_VA_POSTPROCESS = 5,
    Q2M_LAYOUT_VA_MESH_SHADE  = 6,
    Q2M_LAYOUT_VA_MESH_FLAT   = 7,
    Q2M_LAYOUT_VA_2D          = 8,
    Q2M_LAYOUT_VA_3D          = 9,
    Q2M_LAYOUT_MD2_STATIC     = 10,
    Q2M_LAYOUT_MD2_LERP       = 11,
    Q2M_LAYOUT_MD5            = 12,
    Q2M_LAYOUT_NONE           = 13,
    Q2M_LAYOUT_COUNT          = 14,
} q2m_layout_t;

typedef enum {
    Q2M_BLEND_NONE     = 0,
    Q2M_BLEND_BLEND    = 1,
    Q2M_BLEND_ADD      = 2,
    Q2M_BLEND_MODULATE = 3,
} q2m_blend_t;

typedef enum {
    Q2M_TGT_FRAME       = 0,
    Q2M_TGT_SCENE       = 1,
    Q2M_TGT_SCENE_BLOOM = 2,
    Q2M_TGT_QUARTER_0   = 3,
    Q2M_TGT_QUARTER_1   = 4,
    Q2M_TGT_PRESENT     = 5,
    Q2M_TGT_COUNT       = 6,
} q2m_target_t;

typedef struct {
    uint32_t fc      : 21;
    uint32_t vs      : 3;
    uint32_t fs      : 3;
    uint32_t wmask   : 4;
    uint32_t pad0    : 1;
    uint32_t layout  : 5;
    uint32_t blend   : 3;
    uint32_t target  : 4;
    uint32_t samples : 5;
    uint32_t pad1    : 15;
} q2m_pso_key_t;

_Static_assert(sizeof(q2m_pso_key_t) == 8, "q2m_pso_key_t must be 8 bytes");

typedef struct {
    bool    fog;
    bool    bloom;
    uint8_t samples;
} q2m_variant_cfg_t;

typedef void (*q2m_variant_cb_t)(q2m_pso_key_t key, void *ctx);

const char *q2m_vs_entry_name(q2m_vs_t vs);
const char *q2m_fs_entry_name(q2m_fs_t fs);
uint32_t q2m_fc_from_gls(uint64_t state_bits);
uint64_t q2m_pso_key_pack(q2m_pso_key_t key);
q2m_pso_key_t q2m_pso_key_unpack(uint64_t packed);
bool q2m_pso_key_equal(q2m_pso_key_t a, q2m_pso_key_t b);
int q2m_pso_key_format(q2m_pso_key_t key, char *buf, size_t size);
bool q2m_pso_key_is_deferred_tier(q2m_pso_key_t key);
size_t q2m_variants_enumerate(const q2m_variant_cfg_t *cfg, q2m_variant_cb_t cb, void *ctx);
bool q2m_variants_contains(const q2m_variant_cfg_t *cfg, q2m_pso_key_t key);
