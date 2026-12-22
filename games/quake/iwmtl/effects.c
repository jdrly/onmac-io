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
#include "spritegn.h"

static entity_t *listed[MAX_VISEDICTS];
static iw_corner *corners;
static iw_point *points;

static int compare_sprites(const void *a, const void *b)
{
    const entity_t *left = *(const entity_t **)a, *right = *(const entity_t **)b;
    if (left->model != right->model)
        return left->model < right->model ? -1 : 1;
    if (left->frame != right->frame)
        return left->frame < right->frame ? -1 : 1;
    return (left > right) - (left < right);
}

static const mspriteframe_t *sprite_frame(entity_t *entity, const msprite_t *sprite)
{
    int frame = entity->frame;
    if (frame < 0 || frame >= sprite->numframes) {
        Con_DPrintf("R_DrawSprite: no such frame %d for '%s'\n", frame, entity->model->name);
        frame = 0;
    }
    if (sprite->frames[frame].type == SPR_SINGLE)
        return sprite->frames[frame].frameptr;
    const mspritegroup_t *group = (const mspritegroup_t *)sprite->frames[frame].frameptr;
    if (sprite->frames[frame].type == SPR_ANGLED) {
        vec3_t forward, right, up;
        AngleVectors(entity->angles, forward, right, up);
        return group->frames[(int)((atan2(DotProduct(vright, forward), DotProduct(vpn, forward)) + 1.125 * M_PI) * (4 / M_PI)) & 7];
    }
    float time = cl.time + entity->syncbase, full = group->intervals[group->numframes - 1];
    float target = time - (int)(time / full) * full;
    int i = 0;
    while (i < group->numframes - 1 && group->intervals[i] <= target)
        ++i;
    return group->frames[i];
}

static qboolean sprite_axes(entity_t *entity, int type, vec3_t right, vec3_t up)
{
    vec3_t forward;
    float sine, cosine;
    VectorSet(up, 0, 0, 1);
    switch (type) {
    case SPR_VP_PARALLEL_UPRIGHT:
        CrossProduct(vpn, up, right);
        VectorNormalize(right);
        return true;
    case SPR_FACING_UPRIGHT:
        VectorSubtract(entity->origin, r_origin, forward);
        VectorSet(right, forward[1], -forward[0], 0);
        VectorNormalize(right);
        return true;
    case SPR_VP_PARALLEL:
        VectorCopy(vright, right);
        VectorCopy(vup, up);
        return true;
    case SPR_ORIENTED:
        AngleVectors(entity->angles, forward, right, up);
        return true;
    case SPR_VP_PARALLEL_ORIENTED:
        sine = sinf(DEG2RAD(entity->angles[ROLL]));
        cosine = cosf(DEG2RAD(entity->angles[ROLL]));
        for (int i = 0; i < 3; ++i) {
            right[i] = vright[i] * cosine + vup[i] * sine;
            up[i] = vup[i] * cosine - vright[i] * sine;
        }
        return true;
    default:
        return false;
    }
}

static void draw_sprites(const gltexture_t *image, qboolean decal)
{
    if (VEC_SIZE(corners))
        IW_DrawSprites(image->handle, corners, VEC_SIZE(corners) / 4, decal);
    VEC_CLEAR(corners);
}

void R_DrawSprites(void)
{
    const gltexture_t *image = NULL;
    qboolean decal = false;
    int count = 0;
    for (int i = 0; i < cl_numvisedicts; ++i) {
        entity_t *entity = cl_visedicts[i];
        if (entity->model && entity->model->type == mod_sprite && entity->alpha != ENTALPHA_ZERO)
            listed[count++] = entity;
    }
    qsort(listed, count, sizeof(*listed), compare_sprites);
    for (int i = 0; i < count; ++i) {
        entity_t *entity = listed[i];
        const msprite_t *sprite = entity->model->cache.data;
        const mspriteframe_t *frame = sprite_frame(entity, sprite);
        float scale = ENTSCALE_DECODE(entity->scale);
        vec3_t right, up;
        if (!sprite_axes(entity, sprite->type, right, up))
            continue;
        if (frame->gltexture != image || decal != (sprite->type == SPR_ORIENTED)) {
            draw_sprites(image, decal);
            image = frame->gltexture;
            decal = sprite->type == SPR_ORIENTED;
        }
        for (int corner = 0; corner < 4; ++corner) {
            qboolean high = corner == 1 || corner == 2, far = corner >= 2;
            iw_corner next = {.uv = {far ? frame->smax : 0, high ? 0 : frame->tmax}};
            VectorMA(entity->origin, (high ? frame->up : frame->down) * scale, up, next.pos);
            VectorMA(next.pos, (far ? frame->right : frame->left) * scale, right, next.pos);
            VEC_PUSH(corners, next);
        }
    }
    draw_sprites(image, decal);
}

qboolean R_HasRoundParticles(void)
{
    return r_numactiveparticles && r_particles.value && (int)r_particles.value != 2;
}

void R_DrawParticles(qboolean round)
{
    if (!r_numactiveparticles || !r_particles.value || round != R_HasRoundParticles())
        return;
    VEC_CLEAR(points);
    Vec_Grow((void **)&points, sizeof(*points), r_numactiveparticles);
    for (const particle_t *particle = particles; particle < particles + r_numactiveparticles; ++particle) {
        iw_point point = {.pos = {particle->org[0], particle->org[1], particle->org[2]}};
        memcpy(point.color, &d_8to24table[particle->color], sizeof(point.color));
        VEC_PUSH(points, point);
    }
    IW_DrawParticles(points, VEC_SIZE(points), round ? 1.27f * 0.375f : 0.375f, round);
}
