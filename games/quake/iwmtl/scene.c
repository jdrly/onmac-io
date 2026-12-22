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

byte *SV_FatPVS(vec3_t org, qmodel_t *worldmodel);

static iw_instance instances[MAX_VISEDICTS + 1];
static entity_t *drawn[MAX_VISEDICTS + 1];
static iw_call *calls;
static iw_skin *skins;
static float places[IW_LIGHTS][4];
typedef struct {
    iw_pass pass;
    unsigned first, count;
} brush_pass;
static brush_pass passes[5];
static unsigned pass_count, sky_pass, blend_pass;
_Static_assert((int)IW_STYLES == MAX_LIGHTSTYLES && (int)IW_LIGHTS == MAX_DLIGHTS, "lights must match the engine");

static qboolean cull_box(const vec3_t mins, const vec3_t maxs)
{
    for (int i = 0; i < 4; ++i) {
        const mplane_t *plane = &frustum[i];
        float distance = 0;
        for (int axis = 0; axis < 3; ++axis)
            distance += plane->normal[axis] * (plane->signbits >> axis & 1 ? mins : maxs)[axis];
        if (distance < plane->dist)
            return true;
    }
    return false;
}

qboolean R_CullModelForEntity(entity_t *entity)
{
    const qmodel_t *model = entity->model;
    qboolean tilted = entity->angles[0] || entity->angles[2];
    float scale = ENTSCALE_DECODE(entity->scale);
    vec3_t mins, maxs;
    VectorMA(entity->origin, scale, tilted ? model->rmins : entity->angles[1] ? model->ymins : model->mins, mins);
    VectorMA(entity->origin, scale, tilted ? model->rmaxs : entity->angles[1] ? model->ymaxs : model->maxs, maxs);
    return cull_box(mins, maxs);
}

void R_EntityMatrix(float matrix[16], vec3_t origin, vec3_t angles, unsigned char scale)
{
    float sines[3], cosines[3], size = ENTSCALE_DECODE(scale);
    for (int i = 0; i < 3; ++i) {
        sines[i] = angles[i] ? sinf(DEG2RAD(angles[i])) : 0;
        cosines[i] = angles[i] ? cosf(DEG2RAD(angles[i])) : 1;
    }
    float sp = sines[PITCH], sy = sines[YAW], sr = sines[ROLL], cp = cosines[PITCH], cy = cosines[YAW], cr = cosines[ROLL];
    memcpy(matrix, (float[16]){
        cy * cp * size, sy * cp * size, sp * size, 0,
        (-cy * sp * sr - cr * sy) * size, (cr * cy - sy * sp * sr) * size, cp * sr * size, 0,
        (sy * sr - cr * cy * sp) * size, (-cy * sr - cr * sy * sp) * size, cr * cp * size, 0,
        origin[0], origin[1], origin[2], 1}, 16 * sizeof(float));
}

static void frustum_plane(mplane_t *plane, int axis, float side)
{
    const float *m = r_matviewproj;
    float normal[4];
    for (int i = 0; i < 4; ++i)
        normal[i] = side * m[i * 4 + axis] + m[i * 4 + 3];
    float scale = 1 / sqrtf(DotProduct(normal, normal));
    VectorScale(normal, scale, plane->normal);
    plane->dist = -normal[3] * scale;
    plane->type = PLANE_ANYZ;
    plane->signbits = (plane->normal[0] < 0) | (plane->normal[1] < 0) << 1 | (plane->normal[2] < 0) << 2;
}

static void set_frustum(void)
{
    float width = 1 / tanf(DEG2RAD(r_refdef.fov_x) * 0.5f), height = 1 / tanf(DEG2RAD(r_refdef.fov_y) * 0.5f);
    float nearest = CLAMP(0.5f, 12 * q_min(width, height), 4.0f), farthest = q_max(gl_farclip.value, nearest + 1);
    float matrix[16];
    memset(r_matviewproj, 0, sizeof(r_matviewproj));
    r_matviewproj[2] = -nearest / (farthest - nearest);
    r_matviewproj[3] = 1;
    r_matviewproj[4] = -width;
    r_matviewproj[9] = height;
    r_matviewproj[14] = farthest * nearest / (farthest - nearest);
    for (int axis = 0; axis < 3; ++axis) {
        static const byte angles[] = {ROLL, PITCH, YAW};
        RotationMatrix(matrix, DEG2RAD(-r_refdef.viewangles[angles[axis]]), axis);
        MatrixMultiply(r_matviewproj, matrix);
    }
    TranslationMatrix(matrix, -r_refdef.vieworg[0], -r_refdef.vieworg[1], -r_refdef.vieworg[2]);
    MatrixMultiply(r_matviewproj, matrix);
    for (int i = 0; i < 4; ++i)
        frustum_plane(&frustum[i], i / 2, i & 1 ? 1 : -1);
    r_lightbuffer.slopes[0] = 1 / width;
    r_lightbuffer.slopes[1] = 1 / height;
    r_lightbuffer.zlogscale = IW_CLUSTERS_Z / log2f(farthest / nearest);
    r_lightbuffer.zlogbias = -r_lightbuffer.zlogscale * log2f(nearest);
}

static void place_lights(void)
{
    const vrect_t *rect = &r_refdef.vrect;
    float across = (float)IW_CLUSTERS_X / rect->width, down = (float)IW_CLUSTERS_Y / rect->height;
    r_lightbuffer.tiles[0] = across;
    r_lightbuffer.tiles[1] = -down;
    r_lightbuffer.tiles[2] = -rect->x * across;
    r_lightbuffer.tiles[3] = (rect->y + rect->height) * down;
    VectorCopy(r_origin, r_lightbuffer.origin);
    R_PushDlights();
    for (unsigned i = 0; i < r_lightbuffer.numlights; ++i) {
        const gpulight_t *light = &r_lightbuffer.lights[i];
        vec3_t offset;
        VectorSubtract(light->pos, r_origin, offset);
        places[i][0] = DotProduct(offset, vright);
        places[i][1] = DotProduct(offset, vup);
        places[i][2] = DotProduct(offset, vpn);
        places[i][3] = light->radius;
    }
}

static const byte *visible_leafs(const mleaf_t *leaf)
{
    if (r_novis.value || leaf->contents == CONTENTS_SOLID || leaf->contents == CONTENTS_SKY)
        return Mod_NoVisPVS(cl.worldmodel);
    for (int i = 0; i < leaf->nummarksurfaces; ++i)
        if (cl.worldmodel->surfaces[leaf->firstmarksurface[i]].flags & SURF_DRAWTURB)
            return SV_FatPVS(r_origin, cl.worldmodel);
    return Mod_LeafPVS((mleaf_t *)leaf, cl.worldmodel);
}

static const qmodel_t *brush_model(const entity_t *entity)
{
    return entity == cl_entities ? cl.worldmodel : entity->model;
}

static int compare_brushes(const void *a, const void *b)
{
    const entity_t *left = *(const entity_t **)a, *right = *(const entity_t **)b;
    int opaque = ENTALPHA_OPAQUE(right->alpha) - ENTALPHA_OPAQUE(left->alpha);
    if (opaque)
        return opaque;
    if (left->model != right->model)
        return left->model < right->model ? -1 : 1;
    if (left->frame != right->frame)
        return left->frame < right->frame ? -1 : 1;
    if (left->alpha != right->alpha)
        return left->alpha < right->alpha ? -1 : 1;
    return (left > right) - (left < right);
}

static int add_brushes(int *opaque)
{
    int count = 0;
    if (cl.worldmodel->texofs[TEXTYPE_COUNT])
        drawn[count++] = cl_entities;
    int first = count;
    *opaque = count;
    for (int i = 0; i < cl_numvisedicts; ++i) {
        entity_t *entity = cl_visedicts[i];
        const qmodel_t *model = entity->model;
        if (!model || model->type != mod_brush || entity->alpha == ENTALPHA_ZERO)
            continue;
        qboolean solid = ENTALPHA_OPAQUE(entity->alpha);
        if (model->texofs[TEXTYPE_COUNT] == (solid ? 0 : model->texofs[TEXTYPE_FIRSTLIQUID]) || R_CullModelForEntity(entity))
            continue;
        drawn[count++] = entity;
        *opaque += solid;
    }
    qsort(drawn + first, count - first, sizeof(*drawn), compare_brushes);
    for (int i = 0; i < count; ++i) {
        entity_t *entity = drawn[i];
        float matrix[16];
        vec3_t angles = {-entity->angles[PITCH], entity->angles[YAW], entity->angles[ROLL]};
        qboolean fixed = i < first || PTR_IN_RANGE(entity, cl_static_entities, cl_static_entities + MAX_STATIC_ENTITIES);
        R_EntityMatrix(matrix, entity->origin, angles, i < first ? ENTSCALE_DEFAULT : entity->scale);
        MatrixTranspose4x3(matrix, instances[i].world);
        instances[i].bias = fixed || !gl_zfix.value || map_checks.value ? 0 : -1.0f / 1024;
    }
    return count;
}

static float liquid_alpha(const entity_t *entity, textype_t type)
{
    float alpha = map_wateralpha;
    if (entity->alpha != ENTALPHA_DEFAULT)
        alpha = ENTALPHA_DECODE(entity->alpha);
    else if (type != TEXTYPE_WATER) {
        alpha = type == TEXTYPE_LAVA ? map_lavaalpha : type == TEXTYPE_SLIME ? map_slimealpha : map_telealpha;
        if (alpha <= 0)
            alpha = map_fallbackalpha;
    }
    return CLAMP(0, alpha, 1);
}

static void add_calls(iw_pass pass, int count, textype_t begin, textype_t end)
{
    qboolean liquid = begin == TEXTYPE_FIRSTLIQUID, blend = pass == IW_WATER_BLEND || pass == IW_LIT_WATER_BLEND;
    unsigned start = VEC_SIZE(calls);
    for (int i = 0, next; i < count; i = next) {
        const entity_t *entity = drawn[i];
        const qmodel_t *model = brush_model(entity);
        int frame = entity == cl_entities ? 0 : entity->frame;
        for (next = i + 1; next < count && entity != cl_entities && drawn[next]->model == model &&
             drawn[next]->frame == frame && (!liquid || drawn[next]->alpha == entity->alpha); ++next)
            ;
        for (int j = model->texofs[begin]; j < model->texofs[end]; ++j) {
            const texture_t *texture = R_TextureAnimation(model->textures[model->usedtextures[j]], frame);
            float alpha = liquid ? liquid_alpha(entity, texture->type) : 1;
            if (!alpha || (alpha < 1) != blend)
                continue;
            const gltexture_t *image = texture->gltexture ? texture->gltexture : greytexture, *glow = texture->fullbright;
            if (pass == IW_LAYERED_SKY)
                glow = glow ? glow : blacktexture;
            else if (begin == TEXTYPE_SKY || !gl_fullbrights.value)
                glow = NULL;
            if (pass == IW_CUBE_SKY || pass == IW_WINDY_SKY)
                image = skybox->cubemap;
            VEC_PUSH(skins, ((iw_skin){image->handle, glow ? glow->handle : 0}));
            VEC_PUSH(calls, ((iw_call){model->firstcmd + j, i, next - i, glow != NULL, alpha}));
        }
    }
    if (VEC_SIZE(calls) > start)
        passes[pass_count++] = (brush_pass){pass, start, VEC_SIZE(calls) - start};
}

static void add_passes(int opaque, int count)
{
    iw_pass sky = !skybox ? IW_LAYERED_SKY : !skybox->cubemap ? IW_SKY_MASK : Sky_IsAnimated() ? IW_WINDY_SKY : IW_CUBE_SKY;
    qboolean lit = cl.worldmodel->haslitwater && r_litwater.value;
    VEC_CLEAR(calls);
    VEC_CLEAR(skins);
    pass_count = 0;
    add_calls(IW_SOLID, opaque, TEXTYPE_DEFAULT, TEXTYPE_CUTOUT);
    add_calls(IW_CUTOUT, opaque, TEXTYPE_CUTOUT, TEXTYPE_SKY);
    sky_pass = pass_count;
    add_calls(sky, opaque, TEXTYPE_SKY, TEXTYPE_FIRSTLIQUID);
    add_calls(lit ? IW_LIT_WATER : IW_WATER, opaque, TEXTYPE_FIRSTLIQUID, TEXTYPE_COUNT);
    blend_pass = pass_count;
    add_calls(lit ? IW_LIT_WATER_BLEND : IW_WATER_BLEND, count, TEXTYPE_FIRSTLIQUID, TEXTYPE_COUNT);
}

static void prepare_brushes(const byte *vis, int count)
{
    iw_brushes brushes = {
        .vertices = gl_bmodel_vbo, .indices = gl_bmodel_ibo, .commands = gl_bmodel_indirect_buffer,
        .surfaces = gl_bmodel_surf_buffer, .marks = gl_bmodel_marksurf_buffer, .lightmap = lightmap_texture->handle,
        .cleared = cl.worldmodel->texofs[TEXTYPE_COUNT], .vis = vis, .vis_size = q_max(cl.worldmodel->numleafs + 7, 8) >> 3,
        .instances = instances, .instance_count = count, .calls = calls, .skins = skins, .call_count = VEC_SIZE(calls),
        .cull = {.oldskyleaf = r_oldskyleaf.value != 0, .framecount = r_framecount},
        .lights = &r_lightbuffer, .places = places,
    };
    for (int i = 0; i < 4; ++i) {
        VectorCopy(frustum[i].normal, &brushes.cull.planes[i * 4]);
        brushes.cull.planes[i * 4 + 3] = frustum[i].dist;
    }
    VectorCopy(r_origin, brushes.cull.origin);
    if (skybox && !skybox->cubemap)
        for (int i = 0; i < 6; ++i)
            brushes.faces[i] = skybox->textures[i]->handle;
    IW_PrepareBrushes(&brushes);
}

static void draw_passes(unsigned first, unsigned end)
{
    for (unsigned i = first; i < end; ++i) {
        IW_DrawBrushes(passes[i].pass, passes[i].first, passes[i].count);
        if (passes[i].pass == IW_SKY_MASK)
            IW_DrawSkybox();
    }
}

void R_RenderView(void)
{
    if (!cl.worldmodel)
        Sys_Error("R_RenderView: NULL worldmodel");
    ++r_framecount;
    VectorCopy(r_refdef.vieworg, r_origin);
    AngleVectors(r_refdef.viewangles, vpn, vright, vup);
    const mleaf_t *leaf = Mod_PointInLeaf(r_origin, cl.worldmodel);
    V_SetContentsColor(leaf->contents);
    V_CalcBlend();
    R_AnimateLight();
    Fog_SetupFrame();
    Sky_SetupFrame();
    r_lightbuffer.time = cl.time;
    set_frustum();
    place_lights();

    int visedicts = cl_numvisedicts;
    const byte *vis = visible_leafs(leaf);
    if (cl.num_statics)
        R_AddStaticModels(vis);
    if (!r_drawentities.value)
        cl_numvisedicts = 0;
    int opaque = 0, count = gl_bmodel_ibo ? add_brushes(&opaque) : 0;
    add_passes(opaque, count);
    if (pass_count)
        prepare_brushes(vis, count);
    R_PrepareModels();
    IW_BeginView(&r_refdef.vrect, r_matviewproj);
    draw_passes(0, sky_pass);
    R_DrawModels(IW_MODEL_SOLID);
    draw_passes(sky_pass, blend_pass);
    R_DrawModels(IW_MODEL_SHEER);
    draw_passes(blend_pass, pass_count);
    R_DrawModels(IW_MODEL_GHOST);
    R_DrawWeapon();
    R_DrawSkeletons();
    IW_EndView();
    cl_numvisedicts = visedicts;
}
