/*
 * Forked from Q2PRO src/refresh/main.c
 * Upstream-Commit: 601a8df8433b0c50dbbe37c0716c3793fff140a7
 * Upstream-SHA256: 9933b163705c994a0d6f9908fbdfbbc84d4fce07e920fd4d9afc25a4acbd0dd0
 *
 * Copyright (C) 2003-2006 Andrey Nazarov
 * Copyright (C) 2026 QL on Mac contributors
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 */

#include "gl.h"

#include <stdio.h>

glRefdef_t glr;
glStatic_t gl_static;
glConfig_t gl_config;
statCounters_t c;

entity_t gl_world;

refcfg_t r_config;

unsigned r_registration_sequence;

// regular variables
cvar_t *gl_partscale;
cvar_t *gl_partstyle;
cvar_t *gl_beamstyle;
cvar_t *gl_celshading;
cvar_t *gl_dotshading;
cvar_t *gl_brightskin;
cvar_t *gl_brightskin_head, *gl_brightskin_body, *gl_brightskin_legs, *gl_brightskin_weapon, *gl_brightskin_team;
cvar_t *gl_shadows;
cvar_t *gl_modulate;
cvar_t *gl_modulate_world;
cvar_t *gl_coloredlightmaps;
cvar_t *gl_lightmap_bits;
cvar_t *gl_brightness;
cvar_t *gl_dynamic;
cvar_t *gl_dlight_falloff;
cvar_t *gl_modulate_entities;
cvar_t *gl_doublelight_entities;
cvar_t *gl_glowmap_intensity;
cvar_t *gl_flarespeed;
cvar_t *gl_fontshadow;
cvar_t *gl_shaders;
#if USE_MD5
cvar_t *gl_md5_load;
cvar_t *gl_md5_use;
cvar_t *gl_md5_distance;
#endif
cvar_t *gl_damageblend_frac;
cvar_t *gl_waterwarp;
cvar_t *gl_fog;
cvar_t *gl_bloom;
cvar_t *gl_swapinterval;
static cvar_t *gl_multisamples;

// development variables
cvar_t *gl_znear;
cvar_t *gl_drawworld;
cvar_t *gl_drawentities;
cvar_t *gl_drawsky;
cvar_t *gl_draworder;
cvar_t *gl_showtris;
cvar_t *gl_showorigins;
cvar_t *gl_showtearing;
cvar_t *gl_showbloom;
cvar_t *gl_cull_nodes;
cvar_t *gl_cull_models;
cvar_t *gl_clear;
cvar_t *gl_clearcolor;
cvar_t *gl_finish;
cvar_t *gl_novis;
cvar_t *gl_lockpvs;
cvar_t *gl_lightmap;
cvar_t *gl_fullbright;
cvar_t *gl_vertexlight;
cvar_t *gl_lightgrid;
cvar_t *gl_polyblend;
cvar_t *gl_showerrors;

static cvar_t *q2m_test_fog;
static cvar_t *q2m_test_heightfog;
static cvar_t *q2m_test_underwater;

static uint32_t g_next_query_slot;

static void q2m_com_log(bool is_error, const char *msg)
{
    if (is_error)
        Com_EPrintf("%s", msg);
    else
        Com_Printf("%s", msg);
}

static void GL_SetupFrustum(void)
{
    vec_t angle, sf, cf;
    vec3_t forward, left, up;
    cplane_t *p;
    int i;

    angle = DEG2RAD(glr.fd.fov_x / 2);
    sf = sinf(angle);
    cf = cosf(angle);

    VectorScale(glr.viewaxis[0], sf, forward);
    VectorScale(glr.viewaxis[1], cf, left);

    VectorAdd(forward, left, glr.frustumPlanes[0].normal);
    VectorSubtract(forward, left, glr.frustumPlanes[1].normal);

    angle = DEG2RAD(glr.fd.fov_y / 2);
    sf = sinf(angle);
    cf = cosf(angle);

    VectorScale(glr.viewaxis[0], sf, forward);
    VectorScale(glr.viewaxis[2], cf, up);

    VectorAdd(forward, up, glr.frustumPlanes[2].normal);
    VectorSubtract(forward, up, glr.frustumPlanes[3].normal);

    for (i = 0, p = glr.frustumPlanes; i < 4; i++, p++) {
        p->dist = DotProduct(glr.fd.vieworg, p->normal);
        p->type = PLANE_NON_AXIAL;
        SetPlaneSignbits(p);
    }
}

glCullResult_t GL_CullBox(const vec3_t bounds[2])
{
    box_plane_t bits;
    glCullResult_t cull;

    if (!gl_cull_models->integer)
        return CULL_IN;

    cull = CULL_IN;
    for (int i = 0; i < 4; i++) {
        bits = BoxOnPlaneSide(bounds[0], bounds[1], &glr.frustumPlanes[i]);
        if (bits == BOX_BEHIND)
            return CULL_OUT;
        if (bits != BOX_INFRONT)
            cull = CULL_CLIP;
    }

    return cull;
}

glCullResult_t GL_CullSphere(const vec3_t origin, float radius)
{
    float dist;
    const cplane_t *p;
    glCullResult_t cull;
    int i;

    if (!gl_cull_models->integer)
        return CULL_IN;

    radius *= glr.entscale;
    cull = CULL_IN;
    for (i = 0, p = glr.frustumPlanes; i < 4; i++, p++) {
        dist = PlaneDiff(origin, p);
        if (dist < -radius)
            return CULL_OUT;
        if (dist <= radius)
            cull = CULL_CLIP;
    }

    return cull;
}

glCullResult_t GL_CullLocalBox(const vec3_t origin, const vec3_t bounds[2])
{
    vec3_t points[8];
    const cplane_t *p;
    int i, j;
    vec_t dot;
    bool infront;
    glCullResult_t cull;

    if (!gl_cull_models->integer)
        return CULL_IN;

    for (i = 0; i < 8; i++) {
        VectorCopy(origin, points[i]);
        VectorMA(points[i], bounds[(i >> 0) & 1][0], glr.entaxis[0], points[i]);
        VectorMA(points[i], bounds[(i >> 1) & 1][1], glr.entaxis[1], points[i]);
        VectorMA(points[i], bounds[(i >> 2) & 1][2], glr.entaxis[2], points[i]);
    }

    cull = CULL_IN;
    for (i = 0, p = glr.frustumPlanes; i < 4; i++, p++) {
        infront = false;
        for (j = 0; j < 8; j++) {
            dot = DotProduct(points[j], p->normal);
            if (dot >= p->dist) {
                infront = true;
                if (cull == CULL_CLIP)
                    break;
            } else {
                cull = CULL_CLIP;
                if (infront)
                    break;
            }
        }
        if (!infront)
            return CULL_OUT;
    }

    return cull;
}

bool GL_AllocBlock(int width, int height, uint16_t *inuse,
                   int w, int h, int *s, int *t)
{
    int i, j, k, x, y, max_inuse, min_inuse;

    x = 0; y = height;
    min_inuse = height;
    for (i = 0; i < width - w; i++) {
        max_inuse = 0;
        for (j = 0; j < w; j++) {
            k = inuse[i + j];
            if (k >= min_inuse)
                break;
            if (max_inuse < k)
                max_inuse = k;
        }
        if (j == w) {
            x = i;
            y = min_inuse = max_inuse;
        }
    }

    if (y + h > height)
        return false;

    for (i = 0; i < w; i++)
        inuse[x + i] = y + h;

    *s = x;
    *t = y;
    return true;
}

void GL_MultMatrix(GLfloat *restrict p, const GLfloat *restrict a, const GLfloat *restrict b)
{
    int i, j;

    for (i = 0; i < 4; i++) {
        for (j = 0; j < 4; j++) {
            p[i * 4 + j] =
                a[0 * 4 + j] * b[i * 4 + 0] +
                a[1 * 4 + j] * b[i * 4 + 1] +
                a[2 * 4 + j] * b[i * 4 + 2] +
                a[3 * 4 + j] * b[i * 4 + 3];
        }
    }
}

void GL_SetEntityAxis(void)
{
    const entity_t *e = glr.ent;

    glr.entrotated = false;
    glr.entscale = 1;

    if (VectorEmpty(e->angles)) {
        VectorSet(glr.entaxis[0], 1, 0, 0);
        VectorSet(glr.entaxis[1], 0, 1, 0);
        VectorSet(glr.entaxis[2], 0, 0, 1);
    } else {
        AnglesToAxis(e->angles, glr.entaxis);
        glr.entrotated = true;
    }

    if (e->scale && e->scale != 1) {
        VectorScale(glr.entaxis[0], e->scale, glr.entaxis[0]);
        VectorScale(glr.entaxis[1], e->scale, glr.entaxis[1]);
        VectorScale(glr.entaxis[2], e->scale, glr.entaxis[2]);
        glr.entrotated = true;
        glr.entscale = e->scale;
    }
}

void GL_RotationMatrix(GLfloat *matrix)
{
    matrix[ 0] = glr.entaxis[0][0];
    matrix[ 4] = glr.entaxis[1][0];
    matrix[ 8] = glr.entaxis[2][0];
    matrix[12] = glr.ent->origin[0];

    matrix[ 1] = glr.entaxis[0][1];
    matrix[ 5] = glr.entaxis[1][1];
    matrix[ 9] = glr.entaxis[2][1];
    matrix[13] = glr.ent->origin[1];

    matrix[ 2] = glr.entaxis[0][2];
    matrix[ 6] = glr.entaxis[1][2];
    matrix[10] = glr.entaxis[2][2];
    matrix[14] = glr.ent->origin[2];

    matrix[ 3] = 0;
    matrix[ 7] = 0;
    matrix[11] = 0;
    matrix[15] = 1;
}

void GL_RotateForEntity(void)
{
    bool skies = false;

    if (glr.ent == &gl_world)
        skies = gl_static.use_cubemaps;
    else if (glr.ent->model & BIT(31))
        skies = gl_static.use_bmodel_skies;

    GL_RotationMatrix(gls.u_block.m_model);
    if (skies) {
        GL_MultMatrix(gls.u_block.m_sky[0], glr.skymatrix[0], gls.u_block.m_model);
        GL_MultMatrix(gls.u_block.m_sky[1], glr.skymatrix[1], gls.u_block.m_model);
    }
    GL_MultMatrix(glr.entmatrix, glr.viewmatrix, gls.u_block.m_model);
    GL_ForceMatrix(glr.entmatrix);
}

static void GL_DrawSpriteModel(const model_t *model)
{
    const entity_t *e = glr.ent;
    const mspriteframe_t *frame = &model->spriteframes[e->frame % model->numframes];
    const image_t *image = frame->image;
    const float alpha = (e->flags & RF_TRANSLUCENT) ? e->alpha : 1.0f;
    const float scale = e->scale ? e->scale : 1.0f;
    glStateBits_t bits = GLS_DEPTHMASK_FALSE | glr.fog_bits;
    vec3_t up, down, left, right;
    uint32_t col = MakeColor(255, 255, 255, Q_clip((int)(alpha * 255.0f), 0, 255));

    if (alpha == 1.0f) {
        if (image->flags & IF_TRANSPARENT) {
            if (image->flags & IF_PALETTED)
                bits |= GLS_ALPHATEST_ENABLE;
            else
                bits |= GLS_BLEND_BLEND;
        }
    } else {
        bits |= GLS_BLEND_BLEND;
    }

    if (glr.framebuffer_bound && gl_bloom->integer)
        bits |= GLS_BLOOM_GENERATE;

    GL_LoadMatrix(glr.viewmatrix);
    GL_LoadUniforms();
    GL_BindTexture(TMU_TEXTURE, image->texnum);
    GL_BindArrays(VA_EFFECT);
    GL_StateBits(bits);
    GL_ArrayBits(GLA_VERTEX | GLA_TC | GLA_COLOR);

    VectorScale(glr.viewaxis[1], frame->origin_x * scale, left);
    VectorScale(glr.viewaxis[1], (frame->origin_x - frame->width) * scale, right);
    VectorScale(glr.viewaxis[2], -frame->origin_y * scale, down);
    VectorScale(glr.viewaxis[2], (frame->height - frame->origin_y) * scale, up);

    VectorAdd3(e->origin, down, left,  tess.vertices);
    VectorAdd3(e->origin, up,   left,  tess.vertices +  6);
    VectorAdd3(e->origin, down, right, tess.vertices + 12);
    VectorAdd3(e->origin, up,   right, tess.vertices + 18);

    tess.vertices[ 3] = 0; tess.vertices[ 4] = 1;
    tess.vertices[ 9] = 0; tess.vertices[10] = 0;
    tess.vertices[15] = 1; tess.vertices[16] = 1;
    tess.vertices[21] = 1; tess.vertices[22] = 0;

    WN32(tess.vertices +  5, col);
    WN32(tess.vertices + 11, col);
    WN32(tess.vertices + 17, col);
    WN32(tess.vertices + 23, col);

    GL_LockArrays(4);
    q2m_draw_arrays(Q2M_PRIM_TRISTRIP, 0, 4);
    GL_UnlockArrays();
}

static void GL_DrawNullModel(void)
{
    const entity_t *e = glr.ent;

    if (e->flags & RF_WEAPONMODEL)
        return;

    VectorCopy(e->origin, tess.vertices +  0);
    VectorCopy(e->origin, tess.vertices +  8);
    VectorCopy(e->origin, tess.vertices + 16);

    VectorMA(e->origin, 16, glr.entaxis[0], tess.vertices +  4);
    VectorMA(e->origin, 16, glr.entaxis[1], tess.vertices + 12);
    VectorMA(e->origin, 16, glr.entaxis[2], tess.vertices + 20);

    WN32(tess.vertices +  3, U32_RED);
    WN32(tess.vertices +  7, U32_RED);

    WN32(tess.vertices + 11, U32_GREEN);
    WN32(tess.vertices + 15, U32_GREEN);

    WN32(tess.vertices + 19, U32_BLUE);
    WN32(tess.vertices + 23, U32_BLUE);

    GL_LoadMatrix(glr.viewmatrix);
    GL_LoadUniforms();
    GL_BindTexture(TMU_TEXTURE, TEXNUM_WHITE);
    GL_BindArrays(VA_NULLMODEL);
    GL_StateBits(GLS_DEFAULT);
    GL_ArrayBits(GLA_VERTEX | GLA_COLOR);

    GL_LockArrays(6);
    q2m_draw_arrays(Q2M_PRIM_LINES, 0, 6);
    GL_UnlockArrays();
}

static void make_flare_quad(const vec3_t origin, float scale)
{
    vec3_t up, down, left, right;

    VectorScale(glr.viewaxis[1],  scale, left);
    VectorScale(glr.viewaxis[1], -scale, right);
    VectorScale(glr.viewaxis[2], -scale, down);
    VectorScale(glr.viewaxis[2],  scale, up);

    VectorAdd3(origin, down, left,  tess.vertices + 0);
    VectorAdd3(origin, up,   left,  tess.vertices + 3);
    VectorAdd3(origin, down, right, tess.vertices + 6);
    VectorAdd3(origin, up,   right, tess.vertices + 9);
}

static void GL_OccludeFlares(void)
{
    const bsp_t *bsp = gl_static.world.cache;
    const entity_t *ent;
    glquery_t *q;
    vec3_t dir, org;
    float scale, dist;
    bool set = false;
    int i;

    for (ent = glr.ents.flares; ent; ent = ent->next) {
        q = HashMap_Lookup(glquery_t, gl_static.queries, &ent->skinnum);

        for (i = 0; i < 4; i++)
            if (PlaneDiff(ent->origin, &glr.frustumPlanes[i]) < -2.5f)
                break;
        if (i != 4) {
            if (q)
                q->pending = q->visible = false;
            continue;
        }

        if (q) {
            if (com_eventTime - q->timestamp >= 2500) {
                q->pending = q->visible = false;
                q->frac = 0;
            } else {
                if (q->pending)
                    continue;
                if (com_eventTime - q->timestamp <= 33)
                    continue;
            }
        } else {
            glquery_t new_q = { 0 };
            uint32_t map_size = HashMap_Size(gl_static.queries);
            if (map_size >= MAX_EDICTS || g_next_query_slot >= Q2M_MAX_FLARE_QUERIES)
                continue;
            new_q.query = g_next_query_slot++;
            HashMap_Insert(gl_static.queries, &ent->skinnum, &new_q);
            q = HashMap_GetValue(glquery_t, gl_static.queries, map_size);
        }

        if (!set) {
            GL_LoadMatrix(glr.viewmatrix);
            GL_LoadUniforms();
            GL_BindTexture(TMU_TEXTURE, TEXNUM_WHITE);
            GL_BindArrays(VA_OCCLUDE);
            GL_StateBits(GLS_DEPTHMASK_FALSE);
            GL_ArrayBits(GLA_VERTEX);
            q2m_cmd_set_color_mask(false);
            set = true;
        }

        VectorSubtract(ent->origin, glr.fd.vieworg, dir);
        dist = DotProduct(dir, glr.viewaxis[0]);

        scale = 2.5f;
        if (dist > 20)
            scale += dist * 0.004f;

        if (bsp && BSP_PointLeaf(bsp->nodes, ent->origin)->contents[0] & CONTENTS_SOLID) {
            VectorNormalize(dir);
            VectorMA(ent->origin, -5.0f, dir, org);
            make_flare_quad(org, scale);
        } else {
            make_flare_quad(ent->origin, scale);
        }

        GL_LockArrays(4);
        q2m_occlusion_begin(q->query);
        q2m_draw_arrays(Q2M_PRIM_TRISTRIP, 0, 4);
        q2m_occlusion_end(q->query);
        GL_UnlockArrays();

        q->timestamp = com_eventTime;
        q->pending = true;

        c.occlusionQueries++;
    }

    if (set)
        q2m_cmd_set_color_mask(true);
}

static void GL_ClassifyEntities(void)
{
    entity_t *ent;
    int i;

    memset(&glr.ents, 0, sizeof(glr.ents));

    if (!gl_drawentities->integer)
        return;

    for (i = 0, ent = glr.fd.entities; i < glr.fd.num_entities; i++, ent++) {
        if (ent->flags & RF_BEAM) {
            if (ent->frame) {
                ent->next = glr.ents.beams;
                glr.ents.beams = ent;
            }
            continue;
        }

        if (ent->flags & RF_FLARE) {
            if (gl_static.queries) {
                ent->next = glr.ents.flares;
                glr.ents.flares = ent;
            }
            continue;
        }

        if (ent->model & BIT(31)) {
            ent->next = glr.ents.bmodels;
            glr.ents.bmodels = ent;
            continue;
        }

        if (!(ent->flags & RF_TRANSLUCENT)) {
            ent->next = glr.ents.opaque;
            glr.ents.opaque = ent;
            continue;
        }

        if ((ent->flags & RF_WEAPONMODEL) || ent->alpha <= gl_draworder->value) {
            ent->next = glr.ents.alpha_front;
            glr.ents.alpha_front = ent;
            continue;
        }

        ent->next = glr.ents.alpha_back;
        glr.ents.alpha_back = ent;
    }
}

static void GL_DrawEntities(entity_t *ent)
{
    model_t *model;

    for (; ent; ent = ent->next) {
        glr.ent = ent;

        GL_SetEntityAxis();

        if (ent->model & BIT(31)) {
            const bsp_t *bsp = gl_static.world.cache;
            int index = ~ent->model;

            if (!bsp)
                Com_Error(ERR_DROP, "%s: inline model without world",
                          __func__);

            if (index < 1 || index >= bsp->nummodels)
                Com_Error(ERR_DROP, "%s: inline model %d out of range",
                          __func__, index);

            GL_DrawBspModel(&bsp->models[index]);
            continue;
        }

        model = MOD_ForHandle(ent->model);
        if (!model) {
            GL_DrawNullModel();
            continue;
        }

        switch (model->type) {
        case MOD_ALIAS:
            GL_DrawAliasModel(model);
            break;
        case MOD_SPRITE:
            GL_DrawSpriteModel(model);
            break;
        case MOD_EMPTY:
            break;
        default:
            Q_assert(!"bad model type");
        }

        if (gl_showorigins->integer)
            GL_DrawNullModel();
    }
}

static void GL_DrawTearing(void)
{
    static int i;
    static const float white[4] = { 1, 1, 1, 1 };
    static const float red[4] = { 1, 0, 0, 1 };

    i++;
    q2m_clear_quad(true, false, false, (i & 1) ? white : red);
}

void GL_ClearErrors(void)
{
    (void)q2m_take_error(NULL);
}

bool GL_ShowErrors(const char *func)
{
    return q2m_take_error(func);
}

static void GL_PostProcess(glStateBits_t bits, int x, int y, int w, int h)
{
    GL_BindArrays(VA_POSTPROCESS);
    GL_StateBits(GLS_DEPTHTEST_DISABLE | GLS_DEPTHMASK_FALSE |
                 GLS_CULL_DISABLE | GLS_TEXTURE_REPLACE | bits);
    GL_ArrayBits(GLA_VERTEX | GLA_TC);
    GL_ForceLoadUniforms();

    Vector4Set(tess.vertices,      x,     y,     0, 0);
    Vector4Set(tess.vertices +  4, x,     y + h, 0, 1);
    Vector4Set(tess.vertices +  8, x + w, y,     1, 0);
    Vector4Set(tess.vertices + 12, x + w, y + h, 1, 1);

    GL_LockArrays(4);
    q2m_draw_arrays(Q2M_PRIM_TRISTRIP, 0, 4);
    GL_UnlockArrays();
}

static void GL_DrawBloom(bool waterwarp)
{
    int iterations = Cvar_ClampInteger(gl_bloom, 1, 8) * 2;
    int w = max(1, glr.fd.width / 4);
    int h = max(1, glr.fd.height / 4);

    GL_UpdateBlur();

    q2m_segment_begin(Q2M_TGT_QUARTER_0);
    q2m_cmd_set_viewport(0, 0, w, h);
    GL_Ortho(0, w, h, 0, -1, 1);
    GL_ForceMatrix(gl_identity);

    gls.u_block.fog_color[0] = 1.0f / w;
    gls.u_block.fog_color[1] = 1.0f / h;
    GL_ForceTexture(TMU_TEXTURE, TEXNUM_PP_BLOOM);
    GL_PostProcess(GLS_BLUR_BOX, 0, 0, w, h);

    for (int i = 0; i < iterations; i++) {
        int j = i & 1;

        q2m_segment_begin(j ? Q2M_TGT_QUARTER_0 : Q2M_TGT_QUARTER_1);
        q2m_cmd_set_viewport(0, 0, w, h);

        gls.u_block.fog_color[0] = 1.0f / w;
        gls.u_block.fog_color[1] = 1.0f / h;
        gls.u_block.fog_color[j] = 0;

        GL_ForceTexture(TMU_TEXTURE, j ? TEXNUM_PP_BLUR_1 : TEXNUM_PP_BLUR_0);
        GL_PostProcess(GLS_BLUR_GAUSS, 0, 0, w, h);
    }

    q2m_segment_begin(Q2M_TGT_FRAME);
    GL_Setup2D();

    glStateBits_t bits = GLS_BLOOM_OUTPUT;
    if (q_unlikely(gl_showbloom->integer)) {
        GL_ForceTexture(TMU_TEXTURE, TEXNUM_PP_BLUR_0);
        bits = GLS_DEFAULT;
    } else {
        GL_ForceTexture(TMU_TEXTURE, TEXNUM_PP_SCENE);
        GL_ForceTexture(TMU_LIGHTMAP, TEXNUM_PP_BLUR_0);
        if (waterwarp)
            bits |= GLS_WARP_ENABLE;
    }

    GL_PostProcess(bits, glr.fd.x, glr.fd.y, glr.fd.width, glr.fd.height);
}

typedef enum {
    PP_NONE      = 0,
    PP_WATERWARP = BIT(0),
    PP_BLOOM     = BIT(1),
} pp_flags_t;

static pp_flags_t GL_BindFramebuffer(void)
{
    pp_flags_t flags = PP_NONE;
    bool resized = false;

    if ((glr.fd.rdflags & RDF_UNDERWATER) && gl_waterwarp->integer)
        flags |= PP_WATERWARP;

    if (!(glr.fd.rdflags & RDF_NOWORLDMODEL) && gl_bloom->integer)
        flags |= PP_BLOOM;

    if (flags)
        resized = glr.fd.width != glr.framebuffer_width || glr.fd.height != glr.framebuffer_height;

    if (resized || gl_waterwarp->modified || gl_bloom->modified) {
        glr.framebuffer_ok     = GL_InitFramebuffers();
        glr.framebuffer_width  = glr.fd.width;
        glr.framebuffer_height = glr.fd.height;
        gl_waterwarp->modified = false;
        gl_bloom->modified     = false;
        if (gl_bloom->integer)
            GL_UpdateBlur();
    }

    if (!flags || !glr.framebuffer_ok)
        return PP_NONE;

    q2m_segment_begin((flags & PP_BLOOM) ? Q2M_TGT_SCENE_BLOOM : Q2M_TGT_SCENE);
    glr.framebuffer_bound = true;

    if (gl_clear->integer)
        q2m_clear_quad(true, false, false, gl_static.clearcolor);

    return flags;
}

static void apply_test_overrides(void)
{
    if (q2m_test_underwater && q2m_test_underwater->integer)
        glr.fd.rdflags |= RDF_UNDERWATER;

    if (q2m_test_fog && q2m_test_fog->string[0]) {
        float density = 0, r = 0.5f, g = 0.5f, b = 0.5f, sky = 0.0f;
        int n = sscanf(q2m_test_fog->string, "%f %f %f %f %f", &density, &r, &g, &b, &sky);
        if (n >= 1 && density > 0.0f) {
            glr.fd.fog.density = density;
            glr.fd.fog.color[0] = r;
            glr.fd.fog.color[1] = g;
            glr.fd.fog.color[2] = b;
            if (n >= 5)
                glr.fd.fog.sky_factor = sky;
        }
    }

    if (q2m_test_heightfog && q2m_test_heightfog->string[0]) {
        float density = 0, falloff = 0, sd = -256.0f, ed = 256.0f, r = 0.3f, g = 0.4f, b = 0.5f;
        int n = sscanf(q2m_test_heightfog->string, "%f %f %f %f %f %f %f",
                       &density, &falloff, &sd, &ed, &r, &g, &b);
        if (n >= 2 && density > 0.0f && falloff > 0.0f) {
            glr.fd.heightfog.density = density;
            glr.fd.heightfog.falloff = falloff;
            glr.fd.heightfog.start.dist = sd;
            glr.fd.heightfog.end.dist = ed;
            VectorSet(glr.fd.heightfog.start.color, r, g, b);
            VectorSet(glr.fd.heightfog.end.color, r, g, b);
        }
    }
}

void R_RenderFrame(const refdef_t *fd)
{
    GL_Flush2D();

    Q_assert(gl_static.world.cache || (fd->rdflags & RDF_NOWORLDMODEL));

    glr.drawframe++;

    glr.fd = *fd;

    apply_test_overrides();

    if (gl_dynamic->integer != 1 || gl_vertexlight->integer)
        glr.fd.num_dlights = 0;

    glr.fog_bits = glr.fog_bits_sky = 0;

    if (gl_fog->integer > 0) {
        if (glr.fd.fog.density > 0)
            glr.fog_bits |= GLS_FOG_GLOBAL;
        if (glr.fd.heightfog.density > 0 && glr.fd.heightfog.falloff > 0)
            glr.fog_bits |= GLS_FOG_HEIGHT;
        if (glr.fd.fog.sky_factor > 0)
            glr.fog_bits_sky |= GLS_FOG_SKY;
    }

    if (lm.dirty) {
        GL_RebuildLighting();
        lm.dirty = false;
        q2m_set_world_info(gl_static.world.buffer != 0, lm.nummaps);
    }

    pp_flags_t pp_flags = GL_BindFramebuffer();

    GL_Setup3D();

    GL_SetupFrustum();

    if (!(glr.fd.rdflags & RDF_NOWORLDMODEL) && gl_drawworld->integer)
        GL_DrawWorld();

    GL_ClassifyEntities();

    GL_DrawEntities(glr.ents.bmodels);
    GL_DrawEntities(glr.ents.opaque);
    GL_DrawEntities(glr.ents.alpha_back);

    GL_DrawAlphaFaces();

    GL_DrawBeams();
    GL_DrawParticles();

    GL_OccludeFlares();
    GL_DrawFlares();

    GL_DrawEntities(glr.ents.alpha_front);

    GL_DrawDebugObjects();

    if (glr.framebuffer_bound)
        glr.framebuffer_bound = false;

    GL_Setup2D();

    if (pp_flags & PP_BLOOM) {
        GL_DrawBloom((pp_flags & PP_WATERWARP) != 0);
    } else if (pp_flags & PP_WATERWARP) {
        q2m_segment_begin(Q2M_TGT_FRAME);
        GL_Setup2D();
        GL_ForceTexture(TMU_TEXTURE, TEXNUM_PP_SCENE);
        GL_PostProcess(GLS_WARP_ENABLE, glr.fd.x, glr.fd.y, glr.fd.width, glr.fd.height);
    }

    if (gl_polyblend->integer)
        GL_Blend();

    if (gl_showerrors->integer > 1)
        GL_ShowErrors(__func__);
}

void R_BeginFrame(void)
{
    memset(&c, 0, sizeof(c));

    q2m_frame_begin();
    q2m_cmd_frame_begin();

    GL_Setup2D();

    if (gl_clear->integer)
        q2m_clear_quad(true, false, false, gl_static.clearcolor);

    if (gl_showerrors->integer > 1)
        GL_ShowErrors(__func__);
}

void R_EndFrame(void)
{
    GL_Flush2D();

    if (gl_showtearing->integer)
        GL_DrawTearing();

    if (gl_showerrors->integer > 1)
        GL_ShowErrors(__func__);

    const q2m_frame_t *frame = q2m_cmd_frame_end();
    gl_static.sync = q2m_frame_submit(frame);
}

bool R_VideoSync(void)
{
    if (!gl_static.sync)
        return true;

    if (!q2m_frame_done(gl_static.sync))
        return false;

    gl_static.sync = 0;
    return true;
}

static void GL_Strings_f(void)
{
    char stats[512];

    Com_Printf("Q2M_RENDERER: Metal (q2mtl)\n");
    Com_Printf("Q2M_MAX_TEXTURE_SIZE: %d\n", gl_config.max_texture_size);
    Com_Printf("Q2M_PFD: color(%d-bit) Z(%d-bit) stencil(%d-bit)\n",
               gl_config.colorbits, gl_config.depthbits, gl_config.stencilbits);

    q2m_stats_line(stats, sizeof(stats));
    if (stats[0])
        Com_Printf("%s\n", stats);
}

static void gl_lightmap_changed(cvar_t *self)
{
    lm.scale = Cvar_ClampValue(gl_coloredlightmaps, 0, 1);
    lm.comp = 4;
    lm.add = 255 * Cvar_ClampValue(gl_brightness, -1, 1);
    lm.modulate = Cvar_ClampValue(gl_modulate, 0, 1e6f);
    lm.modulate *= Cvar_ClampValue(gl_modulate_world, 0, 1e6f);
    if ((self == gl_brightness || self == gl_modulate || self == gl_modulate_world) && !gl_vertexlight->integer)
        return;
    lm.dirty = true;
}

static void gl_modulate_entities_changed(cvar_t *self)
{
    (void)self;
    gl_static.entity_modulate = Cvar_ClampValue(gl_modulate, 0, 1e6f);
    gl_static.entity_modulate *= Cvar_ClampValue(gl_modulate_entities, 0, 1e6f);
}

static void gl_modulate_changed(cvar_t *self)
{
    gl_lightmap_changed(self);
    gl_modulate_entities_changed(self);
}

static void gl_drawsky_changed(cvar_t *self)
{
    (void)self;
    if (gl_static.world.cache)
        CL_SetSky();
}

static void gl_novis_changed(cvar_t *self)
{
    (void)self;
    glr.viewcluster1 = glr.viewcluster2 = -2;
}

static void gl_swapinterval_changed(cvar_t *self)
{
    q2m_set_swap_interval(self->integer);
}

static int sanitize_samples(int s)
{
    if (s >= 8) return 8;
    if (s >= 4) return 4;
    if (s >= 2) return 2;
    return 1;
}

static enum { POST_NONE, POST_BASE, POST_WITH_FOG } post_tier;

static void precreate_fog_tier(void)
{
    if (!gl_fog || gl_fog->integer <= 0)
        return;

    q2m_pso_wait_async();

    q2m_variant_cfg_t fog_cfg = {
        .fog     = true,
        .bloom   = ((gl_bloom && gl_bloom->integer > 0) || (gl_waterwarp && gl_waterwarp->integer > 0)),
        .samples = (uint8_t)q2m_device_samples(),
    };
    q2m_pso_precreate(&fog_cfg, true);
    if (fog_cfg.bloom)
        post_tier = POST_WITH_FOG;
}

static void precreate_post_tier(void)
{
    bool fog = gl_fog && gl_fog->integer > 0;
    if ((!gl_bloom->integer && !gl_waterwarp->integer) ||
        post_tier == POST_WITH_FOG || (post_tier == POST_BASE && !fog))
        return;

    q2m_pso_wait_async();

    q2m_variant_cfg_t post_cfg = {
        .fog     = fog,
        .bloom   = true,
        .samples = (uint8_t)q2m_device_samples(),
    };
    q2m_pso_precreate(&post_cfg, true);
    post_tier = fog ? POST_WITH_FOG : POST_BASE;
}

static void gl_fog_changed(cvar_t *self)
{
    if (self->integer > 0 && gl_static.world.cache)
        precreate_fog_tier();
}

static void gl_post_cvar_changed(cvar_t *self)
{
    if (self->integer && gl_static.use_shaders)
        precreate_post_tier();
}

static void q2m_test_fog_changed(cvar_t *self)
{
    if (self->string[0] && gl_static.use_shaders)
        precreate_fog_tier();
}

static void gl_clearcolor_changed(cvar_t *self)
{
    color_t color;

    if (!SCR_ParseColor(self->string, &color)) {
        Com_WPrintf("Invalid value '%s' for '%s'\n", self->string, self->name);
        Cvar_Reset(self);
        color.u32 = U32_BLACK;
    }

    gl_static.clearcolor[0] = color.u8[0] / 255.0f;
    gl_static.clearcolor[1] = color.u8[1] / 255.0f;
    gl_static.clearcolor[2] = color.u8[2] / 255.0f;
    gl_static.clearcolor[3] = color.u8[3] / 255.0f;
}

static void GL_Register(void)
{
    gl_partscale = Cvar_Get("gl_partscale", "2", 0);
    gl_partstyle = Cvar_Get("gl_partstyle", "0", 0);
    gl_beamstyle = Cvar_Get("gl_beamstyle", "0", 0);
    gl_celshading = Cvar_Get("gl_celshading", "0", 0);
    gl_dotshading = Cvar_Get("gl_dotshading", "1", 0);
    gl_brightskin = Cvar_Get("gl_brightskin", "0", CVAR_ARCHIVE);
    gl_brightskin_head = Cvar_Get("gl_brightskin_head", "00e000", CVAR_ARCHIVE);
    gl_brightskin_body = Cvar_Get("gl_brightskin_body", "00e000", CVAR_ARCHIVE);
    gl_brightskin_legs = Cvar_Get("gl_brightskin_legs", "00e000", CVAR_ARCHIVE);
    gl_brightskin_weapon = Cvar_Get("gl_brightskin_weapon", "", CVAR_ARCHIVE);
    gl_brightskin_team = Cvar_Get("gl_brightskin_team", "", CVAR_ARCHIVE);
    gl_shadows = Cvar_Get("gl_shadows", "0", CVAR_ARCHIVE);
    gl_modulate = Cvar_Get("gl_modulate", "1", CVAR_ARCHIVE);
    gl_modulate->changed = gl_modulate_changed;
    gl_modulate_world = Cvar_Get("gl_modulate_world", "1", 0);
    gl_modulate_world->changed = gl_lightmap_changed;
    gl_coloredlightmaps = Cvar_Get("gl_coloredlightmaps", "1", 0);
    gl_coloredlightmaps->changed = gl_lightmap_changed;
    gl_lightmap_bits = Cvar_Get("gl_lightmap_bits", "0", 0);
    gl_lightmap_bits->changed = gl_lightmap_changed;
    gl_brightness = Cvar_Get("gl_brightness", "0", 0);
    gl_brightness->changed = gl_lightmap_changed;
    gl_dynamic = Cvar_Get("gl_dynamic", "1", 0);
    gl_dynamic->changed = gl_lightmap_changed;
    gl_dlight_falloff = Cvar_Get("gl_dlight_falloff", "1", 0);
    gl_modulate_entities = Cvar_Get("gl_modulate_entities", "1", 0);
    gl_modulate_entities->changed = gl_modulate_entities_changed;
    gl_doublelight_entities = Cvar_Get("gl_doublelight_entities", "1", 0);
    gl_glowmap_intensity = Cvar_Get("gl_glowmap_intensity", "0.75", 0);
    gl_flarespeed = Cvar_Get("gl_flarespeed", "8", 0);
    gl_fontshadow = Cvar_Get("gl_fontshadow", "0", 0);
    gl_shaders = Cvar_Get("gl_shaders", "1", CVAR_ROM);
    Cvar_FullSet("gl_shaders", "1", CVAR_ROM, FROM_CODE);
#if USE_MD5
    gl_md5_load = Cvar_Get("gl_md5_load", "1", CVAR_FILES);
    gl_md5_use = Cvar_Get("gl_md5_use", "1", 0);
    gl_md5_distance = Cvar_Get("gl_md5_distance", "2048", 0);
#endif
    gl_damageblend_frac = Cvar_Get("gl_damageblend_frac", "0.2", 0);
    gl_waterwarp = Cvar_Get("gl_waterwarp", "0", 0);
    gl_waterwarp->changed = gl_post_cvar_changed;
    gl_fog = Cvar_Get("gl_fog", "1", 0);
    gl_fog->changed = gl_fog_changed;
    gl_bloom = Cvar_Get("gl_bloom", "0", 0);
    gl_bloom->changed = gl_post_cvar_changed;
    gl_swapinterval = Cvar_Get("gl_swapinterval", "1", CVAR_ARCHIVE);
    gl_swapinterval->changed = gl_swapinterval_changed;
    gl_multisamples = Cvar_Get("gl_multisamples", "0", CVAR_REFRESH);

    gl_znear = Cvar_Get("gl_znear", "2", CVAR_CHEAT);
    gl_drawworld = Cvar_Get("gl_drawworld", "1", CVAR_CHEAT);
    gl_drawentities = Cvar_Get("gl_drawentities", "1", CVAR_CHEAT);
    gl_drawsky = Cvar_Get("gl_drawsky", "1", 0);
    gl_drawsky->changed = gl_drawsky_changed;
    gl_draworder = Cvar_Get("gl_draworder", "1", 0);
    gl_showtris = Cvar_Get("gl_showtris", "0", CVAR_CHEAT);
    gl_showorigins = Cvar_Get("gl_showorigins", "0", CVAR_CHEAT);
    gl_showtearing = Cvar_Get("gl_showtearing", "0", CVAR_CHEAT);
    gl_showbloom = Cvar_Get("gl_showbloom", "0", CVAR_CHEAT);
    gl_cull_nodes = Cvar_Get("gl_cull_nodes", "1", 0);
    gl_cull_models = Cvar_Get("gl_cull_models", "1", 0);
    gl_clear = Cvar_Get("gl_clear", "0", 0);
    gl_clearcolor = Cvar_Get("gl_clearcolor", "black", 0);
    gl_clearcolor->changed = gl_clearcolor_changed;
    gl_clearcolor->generator = Com_Color_g;
    gl_finish = Cvar_Get("gl_finish", "0", 0);
    gl_novis = Cvar_Get("gl_novis", "0", 0);
    gl_novis->changed = gl_novis_changed;
    gl_lockpvs = Cvar_Get("gl_lockpvs", "0", CVAR_CHEAT);
    gl_lightmap = Cvar_Get("gl_lightmap", "0", CVAR_CHEAT);
    gl_fullbright = Cvar_Get("r_fullbright", "0", CVAR_CHEAT);
    gl_fullbright->changed = gl_lightmap_changed;
    gl_vertexlight = Cvar_Get("gl_vertexlight", "0", 0);
    gl_vertexlight->changed = gl_lightmap_changed;
    gl_lightgrid = Cvar_Get("gl_lightgrid", "1", 0);
    gl_polyblend = Cvar_Get("gl_polyblend", "1", 0);
    gl_showerrors = Cvar_Get("gl_showerrors", "1", 0);

    q2m_test_fog = Cvar_Get("q2m_test_fog", "", CVAR_CHEAT);
    q2m_test_fog->changed = q2m_test_fog_changed;
    q2m_test_heightfog = Cvar_Get("q2m_test_heightfog", "", CVAR_CHEAT);
    q2m_test_heightfog->changed = q2m_test_fog_changed;
    q2m_test_underwater = Cvar_Get("q2m_test_underwater", "0", CVAR_CHEAT);

    gl_lightmap_changed(NULL);
    gl_modulate_entities_changed(NULL);
    gl_swapinterval_changed(gl_swapinterval);
    gl_clearcolor_changed(gl_clearcolor);

    Cmd_AddCommand("strings", GL_Strings_f);
}

static void GL_Unregister(void)
{
    if (gl_fog)
        gl_fog->changed = NULL;
    if (gl_bloom)
        gl_bloom->changed = NULL;
    if (gl_waterwarp)
        gl_waterwarp->changed = NULL;
    if (q2m_test_fog)
        q2m_test_fog->changed = NULL;
    if (q2m_test_heightfog)
        q2m_test_heightfog->changed = NULL;
    Cmd_RemoveCommand("strings");
}

static void GL_SetupConfig(void)
{
    memset(&gl_config, 0, sizeof(gl_config));
    gl_config.caps = QGL_CAP_SHADER |
                     QGL_CAP_TEXTURE_CLAMP_TO_EDGE |
                     QGL_CAP_TEXTURE_MAX_LEVEL |
                     QGL_CAP_TEXTURE_LOD_BIAS |
                     QGL_CAP_TEXTURE_NON_POWER_OF_TWO |
                     QGL_CAP_TEXTURE_ANISOTROPY |
                     QGL_CAP_UNPACK_SUBIMAGE |
                     QGL_CAP_ELEMENT_INDEX_UINT |
                     QGL_CAP_QUERY_RESULT_NO_WAIT |
                     QGL_CAP_SHADER_STORAGE;
    gl_config.colorbits = 24;
    gl_config.depthbits = 32;
    gl_config.stencilbits = 8;
    gl_config.max_texture_size_log2 = Q_log2(MAX_TEXTURE_SIZE);
    gl_config.max_texture_size = 1U << gl_config.max_texture_size_log2;
    gl_config.ssbo_align = 16;
}

static void GL_InitTables(void)
{
    for (int i = 0; i < NUMVERTEXNORMALS; i++) {
        const vec_t *v = bytedirs[i];
        float lat = acosf(v[2]);
        float lng = atan2f(v[1], v[0]);

        gl_static.latlngtab[i][0] = (int)(lat * (255 / (2 * M_PIf))) & 255;
        gl_static.latlngtab[i][1] = (int)(lng * (255 / (2 * M_PIf))) & 255;
    }

    for (int i = 0; i < 256; i++)
        gl_static.sintab[i] = sinf(i * (2 * M_PIf / 255));
}

static void GL_PostInit(void)
{
    r_registration_sequence = 1;

    GL_ClearState();
    GL_InitImages();
    GL_InitQueries();
    MOD_Init();
}

void GL_InitQueries(void)
{
    Q_assert(!gl_static.queries);
    g_next_query_slot = 0;
    gl_static.queries = HashMap_TagCreate(int, glquery_t, HashInt32, NULL, TAG_RENDERER);
}

void GL_DeleteQueries(void)
{
    if (!gl_static.queries)
        return;

    HashMap_Destroy(gl_static.queries);
    gl_static.queries = NULL;
    g_next_query_slot = 0;
}

static void q2m_initial_size(const void *layer, int cfg_w, int cfg_h, int *out_w, int *out_h)
{
    if (layer) {
        *out_w = 0;
        *out_h = 0;
    } else {
        *out_w = cfg_w > 0 ? cfg_w : 640;
        *out_h = cfg_h > 0 ? cfg_h : 480;
    }
}

bool R_Init(bool total)
{
    Com_DPrintf("R_Init( %i )\n", total);

    if (!total) {
        GL_PostInit();
        return true;
    }

    Com_Printf("------- R_Init -------\n");
    Com_Printf("Using video driver: %s\n", vid->name);

    q2m_set_log_fn(q2m_com_log);

    if (!vid->init())
        return false;

    GL_SetupConfig();

    cvar_t *ms = Cvar_Get("gl_multisamples", "0", CVAR_REFRESH);
    int samples = sanitize_samples(ms->integer);

    void *layer = vid->get_metal_layer ? vid->get_metal_layer() : NULL;
    int init_w = 0;
    int init_h = 0;
    q2m_initial_size(layer, r_config.width, r_config.height, &init_w, &init_h);

    if (!q2m_device_init(layer, init_w, init_h, samples)) {
        Com_SetLastError("q2m_device_init failed");
        goto fail;
    }

    int actual_samples = q2m_device_samples();
    q2m_cmd_init((uint8_t)actual_samples);

    GL_Register();
    GL_InitArrays();
    GL_InitState();
    GL_InitTables();
    GL_PostInit();

    q2m_variant_cfg_t core_cfg = {
        .fog = false,
        .bloom = false,
        .samples = (uint8_t)actual_samples,
    };
    q2m_pso_precreate(&core_cfg, false);
    post_tier = POST_NONE;
    precreate_post_tier();

    GL_ShowErrors(__func__);

    Com_Printf("----------------------\n");

    return true;

fail:
    q2m_cmd_shutdown();
    q2m_device_shutdown();
    memset(&gl_static, 0, sizeof(gl_static));
    memset(&gl_config, 0, sizeof(gl_config));
    vid->shutdown();
    q2m_set_log_fn(NULL);
    return false;
}

void R_Shutdown(bool total)
{
    Com_DPrintf("R_Shutdown( %i )\n", total);

    GL_FreeWorld();
    GL_DeleteQueries();
    GL_ShutdownImages();
    MOD_Shutdown();

    if (!total)
        return;

    gl_static.sync = 0;

    GL_ShutdownState();
    GL_ShutdownArrays();

    q2m_cmd_shutdown();
    q2m_device_shutdown();

    vid->shutdown();

    GL_Unregister();

    memset(&gl_static, 0, sizeof(gl_static));
    memset(&gl_config, 0, sizeof(gl_config));
    q2m_set_log_fn(NULL);
}

void R_BeginRegistration(const char *name)
{
    gl_static.registering = true;
    r_registration_sequence++;

    memset(&glr, 0, sizeof(glr));
    glr.viewcluster1 = glr.viewcluster2 = -2;

    GL_LoadWorld(name);
    q2m_set_world_info(gl_static.world.buffer != 0, lm.nummaps);
}

void R_EndRegistration(void)
{
    IMG_FreeUnused();
    MOD_FreeUnused();
    Scrap_Upload();
    gl_static.registering = false;
    q2m_set_world_info(gl_static.world.buffer != 0, lm.nummaps);
    precreate_fog_tier();
}

void R_ModeChanged(int width, int height, int flags)
{
    flags |= QVF_VIDEOSYNC;

    r_config.width = width;
    r_config.height = height;
    r_config.flags = flags;

    q2m_device_resize(width, height);
    GL_UpdateGammaRamp();
}
