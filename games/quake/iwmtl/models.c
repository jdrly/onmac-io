/*
Copyright (C) 1996-2001 Id Software, Inc.
Copyright (C) 2002-2009 John Fitzgibbons and others
Copyright (C) 2007-2008 Kristian Duske
Copyright (C) 2010-2014 QuakeSpasm developers

This program is free software; you can redistribute it and/or
modify it under the terms of the GNU General Public License
as published by the Free Software Foundation; either version 2
of the License, or (at your option) any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.

See the GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with this program; if not, write to the Free Software
Foundation, Inc., 59 Temple Place - Suite 330, Boston, MA  02111-1307, USA.

*/

#include "quakedef.h"

extern cvar_t cl_gun_fovscale, cl_gun_x, cl_gun_y, cl_gun_z;

typedef struct {
    const entity_t *entity;
    unsigned first, count, stride, bind;
} model_batch;

static entity_t *listed[MAX_VISEDICTS];
static iw_model *models;
static model_batch *batches;
static iw_model_call *calls;
static struct {
    unsigned first, count;
} ranges[2][IW_MODEL_PASSES];

static int compare_models(const void *a, const void *b)
{
    const entity_t *left = *(const entity_t **)a, *right = *(const entity_t **)b;
    int cutout = (left->model->flags & MF_HOLEY) - (right->model->flags & MF_HOLEY);
    if (cutout)
        return cutout;
    if (left->model != right->model)
        return left->model < right->model ? -1 : 1;
    if (left->skinnum != right->skinnum)
        return left->skinnum < right->skinnum ? -1 : 1;
    return (left > right) - (left < right);
}

static qboolean recolored(const entity_t *entity)
{
    return !gl_nocolors.value && CL_IsPlayerEnt(entity);
}

static qboolean weapon_visible(void)
{
    const entity_t *weapon = &cl.viewent;
    return r_drawviewmodel.value && r_drawentities.value && !chase_active.value && scr_viewsize.value < 130 &&
        !(cl.items & IT_INVISIBILITY) && cl.stats[STAT_HEALTH] > 0 && weapon->model && weapon->model->type == mod_alias &&
        weapon->alpha != ENTALPHA_ZERO;
}

static float hold_weapon(const aliashdr_t *header, vec3_t origin)
{
    float wide = 1;
    if (r_refdef.basefov > 90 && cl_gun_fovscale.value)
        wide += (tanf(DEG2RAD(r_refdef.basefov) * 0.5f) - 1) * cl_gun_fovscale.value;
    VectorMA(origin, cl_gun_x.value * header->scale[0] * wide, vright, origin);
    VectorMA(origin, cl_gun_y.value * header->scale[1] * wide, vup, origin);
    VectorMA(origin, cl_gun_z.value * header->scale[2], vpn, origin);
    return wide;
}

static void add_skeleton(const aliashdr_t *header, const iw_model *model, const float matrix[16])
{
    const boneinfo_t *joints = (const boneinfo_t *)((const byte *)header + header->boneinfo);
    const bonepose_t *poses = (const bonepose_t *)((const byte *)header + header->boneposedata);
    vec3_t places[MAXALIASBONES];
    for (int i = 0; i < header->numbones; ++i) {
        const float *from = poses[model->poses[0] + i].mat, *to = poses[model->poses[1] + i].mat;
        vec3_t place;
        for (int axis = 0; axis < 3; ++axis)
            place[axis] = from[axis * 4 + 3] + (to[axis * 4 + 3] - from[axis * 4 + 3]) * model->blend;
        for (int axis = 0; axis < 3; ++axis)
            places[i][axis] = matrix[axis] * place[0] + matrix[4 + axis] * place[1] + matrix[8 + axis] * place[2] + matrix[12 + axis];
        int parent = joints[i].parent;
        if (parent < 0 || joints[parent].parent < 0)
            continue;
        R_AddLine(places[parent], places[i], 0xffff00ff);
    }
}

static void add_model(entity_t *entity, unsigned start, qboolean ordered)
{
    aliashdr_t *header = Mod_Extradata(entity->model);
    model_batch *last = VEC_SIZE(batches) > start ? &VEC_LAST(batches) : NULL;
    unsigned stride = 0, bind = 0;
    lerpdata_t lerp;
    float matrix[16], wide = 1, limit = gl_overbright_models.value ? 2 : 1;
    R_SetupAliasFrame(entity, header, &lerp);
    R_SetupEntityTransform(entity, &lerp);
    if (entity == &cl.viewent)
        wide = hold_weapon(header, lerp.origin);
    if (R_CullModelForEntity(entity))
        return;
    if (last && (last->entity->model != entity->model || last->entity->skinnum != entity->skinnum || recolored(last->entity) ||
        recolored(entity) || (ordered && Mod_NextSurface(header))))
        last = NULL;
    if (last) {
        stride = last->stride;
        bind = last->bind;
    } else if (header->poseverttype == PV_IQM) {
        stride = header->numbones;
        bind = header->numposes * stride;
    } else {
        for (aliashdr_t *surface = header; surface; surface = Mod_NextSurface(surface))
            stride += surface->numverts_vbo;
    }

    iw_model model = {
        .alpha = ENTALPHA_DECODE(entity->alpha), .blend = lerp.pose1 == lerp.pose2 ? 0 : lerp.blend,
        .poses = {lerp.pose1 * stride, lerp.pose2 * stride}, .limit = limit, .bind = bind,
    };
    R_EntityMatrix(matrix, lerp.origin, lerp.angles, ENTSCALE_DEFAULT);
    for (int i = 0; i < 3; ++i)
        model.shade[i] = (matrix[i * 4] + matrix[i * 4 + 2]) * (float)M_SQRT1_2;
    float scale = ENTSCALE_DECODE(entity->scale);
    ApplyScale(matrix, scale, scale, scale);
    ApplyTranslation(matrix, header->scale_origin[0], header->scale_origin[1] * wide, header->scale_origin[2] * wide);
    ApplyScale(matrix, header->scale[0], header->scale[1] * wide, header->scale[2] * wide);
    MatrixTranspose4x3(matrix, model.world);
    if (header->poseverttype == PV_IQM && r_showskel.value && cl.maxclients <= 1 && entity != &cl.viewent)
        add_skeleton(header, &model, matrix);
    R_SetupAliasLighting(entity);
    VectorScale(lightcolor, limit, model.light);
    if (last)
        ++last->count;
    else
        VEC_PUSH(batches, ((model_batch){entity, VEC_SIZE(models), 1, stride, bind}));
    VEC_PUSH(models, model);
}

static unsigned add_models(entity_t **entities, int count, qboolean ordered)
{
    unsigned start = VEC_SIZE(batches);
    for (int i = 0; i < count; ++i)
        add_model(entities[i], start, ordered);
    return VEC_SIZE(batches);
}

static iw_model_format format_of(const aliashdr_t *surface)
{
    switch (surface->poseverttype) {
    case PV_MD3: return IW_MD3;
    case PV_IQM: return surface->numinfluences == 8 ? IW_MD5_HEAVY : IW_MD5;
    default: return IW_MDL;
    }
}

static void add_surfaces(const model_batch *batch, iw_model_pass pass)
{
    const entity_t *entity = batch->entity;
    const qmodel_t *model = entity->model;
    aliashdr_t *header = Mod_Extradata(entity->model);
    int frame = (int)(cl.time * 10) & 3;
    for (aliashdr_t *surface = header; surface; surface = Mod_NextSurface(surface)) {
        int skin = entity->skinnum >= 0 && entity->skinnum < surface->numskins ? entity->skinnum : 0;
        const gltexture_t *image = surface->gltextures[skin][frame], *glow = surface->fbtextures[skin][frame];
        if (!image || (pass != IW_MODEL_GHOST && !(image->flags & TEXPREF_ALPHAPIXELS) != (pass == IW_MODEL_SOLID)))
            continue;
        if (surface == header && entity->colormap != vid.colormap && recolored(entity) && playertextures[entity - cl_entities - 1])
            image = playertextures[entity - cl_entities - 1];
        iw_model_format format = format_of(surface);
        VEC_PUSH(calls, ((iw_model_call){
            .vertices = model->meshvbo, .indices = model->meshindexesvbo, .image = image->handle,
            .glow = glow && gl_fullbrights.value ? glow->handle : 0, .poses = format < IW_MD5 ? 0 : surface->vboposeofs,
            .verts = format < IW_MD5 ? surface->vbostofs : surface->vbovertofs,
            .first = surface->eboofs / sizeof(unsigned short), .count = surface->numindexes, .instance = batch->first,
            .instances = batch->count, .format = format, .cutout = (model->flags & MF_HOLEY) != 0}));
    }
}

static void add_pass(int weapon, iw_model_pass pass, unsigned first, unsigned end)
{
    unsigned start = VEC_SIZE(calls);
    for (unsigned i = first; i < end; ++i)
        add_surfaces(&batches[i], pass);
    ranges[weapon][pass].first = start;
    ranges[weapon][pass].count = VEC_SIZE(calls) - start;
}

static int list_models(entity_t **list, qboolean opaque)
{
    int count = 0;
    for (int i = 0; i < cl_numvisedicts; ++i) {
        entity_t *entity = cl_visedicts[i];
        if (entity->model && entity->model->type == mod_alias && entity->alpha != ENTALPHA_ZERO &&
            ENTALPHA_OPAQUE(entity->alpha) == opaque)
            list[count++] = entity;
    }
    return count;
}

void R_PrepareModels(void)
{
    entity_t *weapon = &cl.viewent;
    VEC_CLEAR(models);
    VEC_CLEAR(batches);
    VEC_CLEAR(calls);
    int opaque = list_models(listed, true);
    int count = list_models(listed + opaque, false);
    qsort(listed, opaque, sizeof(*listed), compare_models);
    R_SortVeiled(listed + opaque, count, compare_models);
    unsigned solid = add_models(listed, opaque, false);
    unsigned ghosts = add_models(listed + opaque, count, R_GetEffectiveAlphaMode() != ALPHAMODE_OIT);
    unsigned held = add_models(&weapon, weapon_visible(), false), solid_held = ENTALPHA_OPAQUE(weapon->alpha) ? held : ghosts;
    add_pass(0, IW_MODEL_SOLID, 0, solid);
    add_pass(0, IW_MODEL_SHEER, 0, solid);
    add_pass(0, IW_MODEL_GHOST, solid, ghosts);
    add_pass(1, IW_MODEL_SOLID, ghosts, solid_held);
    add_pass(1, IW_MODEL_SHEER, ghosts, solid_held);
    add_pass(1, IW_MODEL_GHOST, solid_held, held);
    if (VEC_SIZE(calls))
        IW_PrepareModels(models, VEC_SIZE(models));
}

static void draw_models(int weapon, iw_model_pass pass)
{
    if (ranges[weapon][pass].count)
        IW_DrawModels(pass, calls + ranges[weapon][pass].first, ranges[weapon][pass].count);
}

qboolean R_HasGhosts(void) { return ranges[0][IW_MODEL_GHOST].count != 0; }

void R_DrawModels(iw_model_pass pass) { draw_models(0, pass); }

void R_DrawWeapon(void)
{
    if (!(ranges[1][IW_MODEL_SOLID].count | ranges[1][IW_MODEL_SHEER].count | ranges[1][IW_MODEL_GHOST].count))
        return;
    IW_BeginWeapon();
    for (iw_model_pass pass = 0; pass < IW_MODEL_PASSES; ++pass)
        draw_models(1, pass);
}
