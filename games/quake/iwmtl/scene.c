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
static const entity_t *drawn[MAX_VISEDICTS + 1];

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

static qboolean cull_entity(const entity_t *entity)
{
    const qmodel_t *model = entity->model;
    qboolean tilted = entity->angles[0] || entity->angles[2];
    float scale = ENTSCALE_DECODE(entity->scale);
    vec3_t mins, maxs;
    VectorMA(entity->origin, scale, tilted ? model->rmins : entity->angles[1] ? model->ymins : model->mins, mins);
    VectorMA(entity->origin, scale, tilted ? model->rmaxs : entity->angles[1] ? model->ymaxs : model->maxs, maxs);
    return cull_box(mins, maxs);
}

static void entity_matrix(float world[12], const entity_t *entity)
{
    float matrix[16], rotation[16];
    float scale = entity == cl_entities ? 1 : ENTSCALE_DECODE(entity->scale);
    TranslationMatrix(matrix, entity->origin[0], entity->origin[1], entity->origin[2]);
    for (int i = 0; i < 3; ++i) {
        static const byte order[] = {YAW, PITCH, ROLL}, axes[] = {2, 1, 0};
        if (entity->angles[order[i]]) {
            RotationMatrix(rotation, DEG2RAD(entity->angles[order[i]]), axes[i]);
            MatrixMultiply(matrix, rotation);
        }
    }
    for (int i = 0; i < 12; ++i)
        matrix[i] *= scale;
    MatrixTranspose4x3(matrix, world);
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

static int add_brushes(void)
{
    int count = 0;
    for (int i = -1; i < cl_numvisedicts; ++i) {
        const entity_t *entity = i < 0 ? cl_entities : cl_visedicts[i];
        const qmodel_t *model = i < 0 ? cl.worldmodel : entity->model;
        if (i >= 0 && (!model || model->type != mod_brush || !ENTALPHA_OPAQUE(entity->alpha) || cull_entity(entity)))
            continue;
        if (!model->texofs[TEXTYPE_SKY])
            continue;
        qboolean fixed = i < 0 || PTR_IN_RANGE(entity, cl_static_entities, cl_static_entities + MAX_STATIC_ENTITIES);
        entity_matrix(instances[count].world, entity);
        instances[count].bias = fixed || !gl_zfix.value || map_checks.value ? 0 : -1.0f / 1024;
        drawn[count++] = entity;
    }
    return count;
}

static void draw_brushes(int count, qboolean cutout)
{
    for (int i = 0; i < count; ++i) {
        const qmodel_t *model = drawn[i] == cl_entities ? cl.worldmodel : drawn[i]->model;
        int frame = drawn[i] == cl_entities ? 0 : drawn[i]->frame;
        for (int j = model->texofs[cutout ? TEXTYPE_CUTOUT : 0]; j < model->texofs[TEXTYPE_CUTOUT + cutout]; ++j) {
            const bmodel_draw_indirect_t *draw = &gl_bmodel_cmds[model->firstcmd + j];
            const texture_t *texture = R_TextureAnimation(model->textures[model->usedtextures[j]], frame);
            if (draw->count)
                IW_DrawBrush(texture->gltexture->handle, cutout, draw->firstIndex, draw->count, i);
        }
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
    set_frustum();

    int visedicts = cl_numvisedicts;
    if (cl.num_statics)
        R_AddStaticModels(visible_leafs(leaf));
    int count = add_brushes();
    IW_BeginView(&r_refdef.vrect, r_matviewproj);
    if (count && gl_bmodel_ibo) {
        IW_BindBrushes(gl_bmodel_vbo, gl_bmodel_ibo, lightmap_texture->handle, instances, count);
        draw_brushes(count, false);
        draw_brushes(count, true);
    }
    IW_EndView();
    cl_numvisedicts = visedicts;
}
