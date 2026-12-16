/*
Copyright (C) 2026 QL on Mac contributors

This program is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2 of the License, or
(at your option) any later version.
*/

#include "q2m_variants.h"

#include <stdio.h>
#include <string.h>

const char *q2m_vs_entry_name(q2m_vs_t vs)
{
    switch (vs) {
    case Q2M_VS_GENERIC:    return "q2m_vs_generic";
    case Q2M_VS_MD2:        return "q2m_vs_md2";
    case Q2M_VS_MD5:        return "q2m_vs_md5";
    case Q2M_VS_FULLSCREEN: return "q2m_vs_fullscreen";
    }
    return NULL;
}

const char *q2m_fs_entry_name(q2m_fs_t fs)
{
    switch (fs) {
    case Q2M_FS_MAIN:           return "q2m_fs_main";
    case Q2M_FS_NONE:           return NULL;
    case Q2M_FS_TILE_GAMMA:     return "q2m_fs_tile_gamma";
    case Q2M_FS_CLEAR:          return "q2m_fs_clear";
    case Q2M_FS_GAMMA_FALLBACK: return "q2m_fs_gamma_fallback";
    }
    return NULL;
}

static uint64_t gls_bit(unsigned shift)
{
    return 1ULL << shift;
}

uint32_t q2m_fc_from_gls(uint64_t state_bits)
{
    static const struct {
        uint8_t gls_shift;
        uint8_t fc_index;
    } map[] = {
        {  6, Q2M_FC_ALPHATEST     },
        {  7, Q2M_FC_REPLACE       },
        {  8, Q2M_FC_SCROLL        },
        {  9, Q2M_FC_LIGHTMAP      },
        { 10, Q2M_FC_WARP          },
        { 11, Q2M_FC_INTENSITY     },
        { 12, Q2M_FC_GLOWMAP       },
        { 13, Q2M_FC_CLASSIC_SKY   },
        { 14, Q2M_FC_DEFAULT_SKY   },
        { 15, Q2M_FC_DEFAULT_FLARE },
        { 18, Q2M_FC_MESH_LERP     },
        { 19, Q2M_FC_MESH_SHELL    },
        { 20, Q2M_FC_MESH_SHADE    },
        { 26, Q2M_FC_FOG_GLOBAL    },
        { 27, Q2M_FC_FOG_HEIGHT    },
        { 28, Q2M_FC_FOG_SKY       },
        { 29, Q2M_FC_BLOOM_GEN     },
        { 30, Q2M_FC_BLOOM_OUT     },
        { 31, Q2M_FC_BLOOM_SHELL   },
        { 32, Q2M_FC_BLUR_GAUSS    },
        { 33, Q2M_FC_BLUR_BOX      },
    };

    uint64_t masked = state_bits & ~gls_bit(21);
    uint32_t fc = 0;

    for (size_t i = 0; i < sizeof(map) / sizeof(map[0]); i++) {
        if (masked & gls_bit(map[i].gls_shift))
            fc |= Q2M_FC_BIT(map[i].fc_index);
    }

    return fc;
}

uint64_t q2m_pso_key_pack(q2m_pso_key_t key)
{
    uint64_t v = 0;
    v |= (uint64_t)(key.fc & 0x1fffffu);
    v |= (uint64_t)(key.vs & 0x7u) << 21;
    v |= (uint64_t)(key.fs & 0x7u) << 24;
    v |= (uint64_t)(key.wmask & 0xfu) << 27;
    v |= (uint64_t)(key.layout & 0x1fu) << 32;
    v |= (uint64_t)(key.blend & 0x7u) << 37;
    v |= (uint64_t)(key.target & 0xfu) << 40;
    v |= (uint64_t)(key.samples & 0x1fu) << 44;
    return v;
}

q2m_pso_key_t q2m_pso_key_unpack(uint64_t packed)
{
    q2m_pso_key_t key;
    memset(&key, 0, sizeof(key));
    key.fc      = (uint32_t)(packed & 0x1fffffu);
    key.vs      = (uint32_t)((packed >> 21) & 0x7u);
    key.fs      = (uint32_t)((packed >> 24) & 0x7u);
    key.wmask   = (uint32_t)((packed >> 27) & 0xfu);
    key.layout  = (uint32_t)((packed >> 32) & 0x1fu);
    key.blend   = (uint32_t)((packed >> 37) & 0x7u);
    key.target  = (uint32_t)((packed >> 40) & 0xfu);
    key.samples = (uint32_t)((packed >> 44) & 0x1fu);
    return key;
}

bool q2m_pso_key_equal(q2m_pso_key_t a, q2m_pso_key_t b)
{
    return q2m_pso_key_pack(a) == q2m_pso_key_pack(b);
}

int q2m_pso_key_format(q2m_pso_key_t key, char *buf, size_t size)
{
    return snprintf(buf, size,
                    "key=0x%016llx fc=0x%06x vs=%u fs=%u layout=%u blend=%u wmask=0x%x target=%u samples=%u",
                    (unsigned long long)q2m_pso_key_pack(key),
                    (unsigned)key.fc,
                    (unsigned)key.vs,
                    (unsigned)key.fs,
                    (unsigned)key.layout,
                    (unsigned)key.blend,
                    (unsigned)key.wmask,
                    (unsigned)key.target,
                    (unsigned)key.samples);
}

bool q2m_pso_key_is_deferred_tier(q2m_pso_key_t key)
{
    if (key.fc & (Q2M_FC_FOG_MASK | Q2M_FC_BLOOM_MASK | Q2M_FC_BLUR_MASK))
        return true;
    if (key.target != Q2M_TGT_FRAME && key.target != Q2M_TGT_PRESENT)
        return true;
    if (key.layout == Q2M_LAYOUT_VA_POSTPROCESS)
        return true;
    return false;
}

typedef struct {
    q2m_variant_cb_t cb;
    void            *ctx;
    size_t           count;
    uint8_t          samples;
} enum_state_t;

static void emit_key(enum_state_t *st, uint32_t fc, q2m_vs_t vs, q2m_fs_t fs,
                     q2m_layout_t layout, q2m_blend_t blend, uint8_t wmask,
                     q2m_target_t target)
{
    q2m_pso_key_t key;
    memset(&key, 0, sizeof(key));
    key.fc      = fc;
    key.vs      = (uint32_t)vs;
    key.fs      = (uint32_t)fs;
    key.wmask   = wmask;
    key.layout  = (uint32_t)layout;
    key.blend   = (uint32_t)blend;
    key.target  = (uint32_t)target;
    key.samples = (target == Q2M_TGT_QUARTER_0 || target == Q2M_TGT_QUARTER_1 || target == Q2M_TGT_PRESENT)
                  ? 1u : st->samples;

    st->count++;
    if (st->cb)
        st->cb(key, st->ctx);
}

static void emit_mesh_family(enum_state_t *st, q2m_vs_t vs, q2m_layout_t lay,
                             uint32_t lbit, q2m_target_t tgt,
                             const uint32_t *fogs, int nfogs)
{
    uint32_t bgen = (tgt == Q2M_TGT_SCENE_BLOOM) ? Q2M_FC_BIT(Q2M_FC_BLOOM_GEN) : 0u;

    for (int shell = 0; shell <= 1; shell++) {
        uint32_t sbit = shell ? Q2M_FC_BIT(Q2M_FC_MESH_SHELL) : 0u;
        uint32_t bshell = (bgen && shell) ? Q2M_FC_BIT(Q2M_FC_BLOOM_SHELL) : 0u;

        for (int fi = 0; fi < nfogs; fi++) {
            uint32_t fog = fogs[fi];
            emit_key(st, lbit | sbit | fog, vs, Q2M_FS_NONE, lay, Q2M_BLEND_NONE, 0x0, tgt);
            emit_key(st, lbit | sbit | fog, vs, Q2M_FS_MAIN, lay, Q2M_BLEND_BLEND, 0xf, tgt);
        }

        for (int shade = 0; shade <= (shell ? 0 : 1); shade++) {
            uint32_t shbit = shade ? Q2M_FC_BIT(Q2M_FC_MESH_SHADE) : 0u;

            emit_key(st, lbit | sbit | shbit | Q2M_FC_BIT(Q2M_FC_REPLACE),
                     vs, Q2M_FS_MAIN, lay, Q2M_BLEND_NONE, 0xf, tgt);

            for (int fi = 0; fi < nfogs; fi++) {
                uint32_t fog = fogs[fi];
                for (int glow = 0; glow <= 1; glow++) {
                    uint32_t fc = lbit | sbit | shbit | Q2M_FC_BIT(Q2M_FC_INTENSITY) | fog | bgen | bshell;
                    if (glow)
                        fc |= Q2M_FC_BIT(Q2M_FC_GLOWMAP);
                    emit_key(st, fc, vs, Q2M_FS_MAIN, lay, Q2M_BLEND_NONE, 0xf, tgt);
                    emit_key(st, fc, vs, Q2M_FS_MAIN, lay, Q2M_BLEND_BLEND, 0xf, tgt);
                }
            }
        }
    }
}

size_t q2m_variants_enumerate(const q2m_variant_cfg_t *cfg, q2m_variant_cb_t cb, void *ctx)
{
    enum_state_t st = {
        .cb      = cb,
        .ctx     = ctx,
        .count   = 0,
        .samples = (cfg && cfg->samples) ? cfg->samples : 1,
    };

    const bool with_fog = cfg && cfg->fog;
    const bool with_bloom = cfg && cfg->bloom;

    const uint32_t fogs[4] = {
        0u,
        Q2M_FC_BIT(Q2M_FC_FOG_GLOBAL),
        Q2M_FC_BIT(Q2M_FC_FOG_HEIGHT),
        Q2M_FC_BIT(Q2M_FC_FOG_GLOBAL) | Q2M_FC_BIT(Q2M_FC_FOG_HEIGHT),
    };
    const int nfogs = with_fog ? 4 : 1;

    const uint32_t sky_fogs[2] = {
        0u,
        Q2M_FC_BIT(Q2M_FC_FOG_SKY),
    };
    const int nsky_fogs = with_fog ? 2 : 1;

    const q2m_target_t targets[3] = {
        Q2M_TGT_FRAME,
        Q2M_TGT_SCENE,
        Q2M_TGT_SCENE_BLOOM,
    };
    const int ntargets = with_bloom ? 3 : 1;

    emit_key(&st, 0, Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_2D, Q2M_BLEND_NONE, 0xf, Q2M_TGT_FRAME);
    emit_key(&st, Q2M_FC_BIT(Q2M_FC_ALPHATEST), Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_2D, Q2M_BLEND_NONE, 0xf, Q2M_TGT_FRAME);
    emit_key(&st, 0, Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_2D, Q2M_BLEND_BLEND, 0xf, Q2M_TGT_FRAME);
    emit_key(&st, Q2M_FC_BIT(Q2M_FC_REPLACE), Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_2D, Q2M_BLEND_NONE, 0xf, Q2M_TGT_FRAME);

    for (int ti = 0; ti < ntargets; ti++) {
        q2m_target_t tgt = targets[ti];
        uint32_t bgen = (tgt == Q2M_TGT_SCENE_BLOOM) ? Q2M_FC_BIT(Q2M_FC_BLOOM_GEN) : 0u;
        uint32_t bshell = (tgt == Q2M_TGT_SCENE_BLOOM)
                          ? (Q2M_FC_BIT(Q2M_FC_BLOOM_GEN) | Q2M_FC_BIT(Q2M_FC_BLOOM_SHELL)) : 0u;

        for (int fi = 0; fi < nfogs; fi++) {
            uint32_t fog = fogs[fi];

            for (int warp = 0; warp <= 1; warp++) {
                for (int inten = 0; inten <= 1; inten++) {
                    for (int glow = 0; glow <= 1; glow++) {
                        for (int scroll = 0; scroll <= 1; scroll++) {
                            uint32_t base = Q2M_FC_BIT(Q2M_FC_LIGHTMAP) | fog | bgen;
                            if (warp)   base |= Q2M_FC_BIT(Q2M_FC_WARP);
                            if (inten)  base |= Q2M_FC_BIT(Q2M_FC_INTENSITY);
                            if (glow)   base |= Q2M_FC_BIT(Q2M_FC_GLOWMAP);
                            if (scroll) base |= Q2M_FC_BIT(Q2M_FC_SCROLL);

                            uint32_t rep_base = base | Q2M_FC_BIT(Q2M_FC_REPLACE);
                            emit_key(&st, rep_base, Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_3D, Q2M_BLEND_NONE, 0xf, tgt);
                            emit_key(&st, rep_base | Q2M_FC_BIT(Q2M_FC_ALPHATEST), Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_3D, Q2M_BLEND_NONE, 0xf, tgt);
                            emit_key(&st, base, Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_3D, Q2M_BLEND_BLEND, 0xf, tgt);
                        }
                    }
                }
            }

            for (int warp = 0; warp <= 1; warp++) {
                for (int scroll = 0; scroll <= 1; scroll++) {
                    for (int inten = 0; inten <= 1; inten++) {
                        uint32_t base = fog | bgen;
                        if (warp)   base |= Q2M_FC_BIT(Q2M_FC_WARP);
                        if (scroll) base |= Q2M_FC_BIT(Q2M_FC_SCROLL);
                        if (inten)  base |= Q2M_FC_BIT(Q2M_FC_INTENSITY);

                        uint32_t rep_base = base | Q2M_FC_BIT(Q2M_FC_REPLACE);
                        emit_key(&st, rep_base, Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_3D, Q2M_BLEND_NONE, 0xf, tgt);
                        emit_key(&st, rep_base | Q2M_FC_BIT(Q2M_FC_ALPHATEST), Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_3D, Q2M_BLEND_NONE, 0xf, tgt);

                        emit_key(&st, base, Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_3D, Q2M_BLEND_NONE, 0xf, tgt);
                        emit_key(&st, base, Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_3D, Q2M_BLEND_BLEND, 0xf, tgt);
                        emit_key(&st, base | Q2M_FC_BIT(Q2M_FC_ALPHATEST), Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_3D, Q2M_BLEND_NONE, 0xf, tgt);
                    }
                }
            }

            emit_key(&st, fog | bgen, Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_EFFECT, Q2M_BLEND_NONE, 0xf, tgt);
            emit_key(&st, fog | bgen | Q2M_FC_BIT(Q2M_FC_ALPHATEST), Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_EFFECT, Q2M_BLEND_NONE, 0xf, tgt);
            emit_key(&st, fog | bgen, Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_EFFECT, Q2M_BLEND_BLEND, 0xf, tgt);

            emit_key(&st, fog, Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_EFFECT, Q2M_BLEND_ADD, 0xf, tgt);
            if (bgen) {
                emit_key(&st, fog, Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_EFFECT, Q2M_BLEND_BLEND, 0xf, tgt);
                emit_key(&st, fog | bshell, Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_EFFECT, Q2M_BLEND_BLEND, 0xf, tgt);
            }

            emit_key(&st, fog | bshell, Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_NULLMODEL, Q2M_BLEND_BLEND, 0xf, tgt);
        }

        if (bgen)
            emit_key(&st, Q2M_FC_BIT(Q2M_FC_REPLACE), Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_3D, Q2M_BLEND_NONE, 0xf, tgt);

        for (int sfi = 0; sfi < nsky_fogs; sfi++) {
            uint32_t sfog = sky_fogs[sfi];
            emit_key(&st, Q2M_FC_BIT(Q2M_FC_REPLACE) | Q2M_FC_BIT(Q2M_FC_CLASSIC_SKY) | sfog | bgen,
                     Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_3D, Q2M_BLEND_NONE, 0xf, tgt);
            emit_key(&st, Q2M_FC_BIT(Q2M_FC_REPLACE) | Q2M_FC_BIT(Q2M_FC_DEFAULT_SKY) | sfog | bgen,
                     Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_3D, Q2M_BLEND_NONE, 0xf, tgt);
            emit_key(&st, Q2M_FC_BIT(Q2M_FC_REPLACE) | sfog | bgen,
                     Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_SPRITE, Q2M_BLEND_NONE, 0xf, tgt);
        }

        emit_key(&st, Q2M_FC_BIT(Q2M_FC_DEFAULT_FLARE), Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_EFFECT, Q2M_BLEND_ADD, 0xf, tgt);
        emit_key(&st, Q2M_FC_BIT(Q2M_FC_REPLACE), Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_EFFECT, Q2M_BLEND_NONE, 0xf, tgt);

        emit_key(&st, 0, Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_NULLMODEL, Q2M_BLEND_NONE, 0xf, tgt);
        emit_key(&st, Q2M_FC_BIT(Q2M_FC_REPLACE), Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_NULLMODEL, Q2M_BLEND_NONE, 0xf, tgt);
        emit_key(&st, 0, Q2M_VS_GENERIC, Q2M_FS_NONE, Q2M_LAYOUT_VA_OCCLUDE, Q2M_BLEND_NONE, 0x0, tgt);

        emit_mesh_family(&st, Q2M_VS_MD2, Q2M_LAYOUT_MD2_STATIC, 0u, tgt, fogs, nfogs);
        emit_mesh_family(&st, Q2M_VS_MD2, Q2M_LAYOUT_MD2_LERP, Q2M_FC_BIT(Q2M_FC_MESH_LERP), tgt, fogs, nfogs);
        emit_mesh_family(&st, Q2M_VS_MD5, Q2M_LAYOUT_MD5, Q2M_FC_BIT(Q2M_FC_MESH_LERP), tgt, fogs, nfogs);

        emit_key(&st, bgen, Q2M_VS_FULLSCREEN, Q2M_FS_CLEAR, Q2M_LAYOUT_NONE, Q2M_BLEND_NONE, 0xf, tgt);
        emit_key(&st, 0, Q2M_VS_FULLSCREEN, Q2M_FS_NONE, Q2M_LAYOUT_NONE, Q2M_BLEND_NONE, 0x0, tgt);
    }

    if (with_bloom) {
        emit_key(&st, Q2M_FC_BIT(Q2M_FC_REPLACE) | Q2M_FC_BIT(Q2M_FC_BLUR_BOX),
                 Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_POSTPROCESS, Q2M_BLEND_NONE, 0xf, Q2M_TGT_QUARTER_0);
        emit_key(&st, Q2M_FC_BIT(Q2M_FC_REPLACE) | Q2M_FC_BIT(Q2M_FC_BLUR_GAUSS),
                 Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_POSTPROCESS, Q2M_BLEND_NONE, 0xf, Q2M_TGT_QUARTER_0);
        emit_key(&st, Q2M_FC_BIT(Q2M_FC_REPLACE) | Q2M_FC_BIT(Q2M_FC_BLUR_GAUSS),
                 Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_POSTPROCESS, Q2M_BLEND_NONE, 0xf, Q2M_TGT_QUARTER_1);
        emit_key(&st, Q2M_FC_BIT(Q2M_FC_REPLACE) | Q2M_FC_BIT(Q2M_FC_BLOOM_OUT),
                 Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_POSTPROCESS, Q2M_BLEND_NONE, 0xf, Q2M_TGT_FRAME);
        emit_key(&st, Q2M_FC_BIT(Q2M_FC_REPLACE) | Q2M_FC_BIT(Q2M_FC_BLOOM_OUT) | Q2M_FC_BIT(Q2M_FC_WARP),
                 Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_POSTPROCESS, Q2M_BLEND_NONE, 0xf, Q2M_TGT_FRAME);
        emit_key(&st, Q2M_FC_BIT(Q2M_FC_REPLACE) | Q2M_FC_BIT(Q2M_FC_WARP),
                 Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_POSTPROCESS, Q2M_BLEND_NONE, 0xf, Q2M_TGT_FRAME);
        emit_key(&st, Q2M_FC_BIT(Q2M_FC_REPLACE),
                 Q2M_VS_GENERIC, Q2M_FS_MAIN, Q2M_LAYOUT_VA_POSTPROCESS, Q2M_BLEND_NONE, 0xf, Q2M_TGT_FRAME);
    }

    emit_key(&st, 0, Q2M_VS_FULLSCREEN, Q2M_FS_TILE_GAMMA, Q2M_LAYOUT_NONE, Q2M_BLEND_NONE, 0xf, Q2M_TGT_FRAME);
    emit_key(&st, 0, Q2M_VS_FULLSCREEN, Q2M_FS_GAMMA_FALLBACK, Q2M_LAYOUT_NONE, Q2M_BLEND_NONE, 0xf, Q2M_TGT_PRESENT);

    return st.count;
}

typedef struct {
    uint64_t target;
    bool     found;
} find_ctx_t;

static void find_cb(q2m_pso_key_t key, void *ctx)
{
    find_ctx_t *f = (find_ctx_t *)ctx;
    if (!f->found && q2m_pso_key_pack(key) == f->target)
        f->found = true;
}

bool q2m_variants_contains(const q2m_variant_cfg_t *cfg, q2m_pso_key_t key)
{
    find_ctx_t f = {
        .target = q2m_pso_key_pack(key),
        .found  = false,
    };
    q2m_variants_enumerate(cfg, find_cb, &f);
    return f.found;
}
