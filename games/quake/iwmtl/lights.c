/*
Copyright (C) 1996-2001 Id Software, Inc.
Copyright (C) 2002-2009 John Fitzgibbons and others
Copyright (C) 2007-2008 Kristian Duske
Copyright (C) 2010-2014 QuakeSpasm developers
Copyright (C) 2016-2026 Axel Gneiting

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

typedef struct {
    char target[64], name[64];
    vec3_t origin, color, facing;
    float radius, intensity, angle, fade[2], cone[4];
    int style, flags;
    qboolean lit, turned;
} map_entity;

extern mplane_t frustum[4];
static map_entity *placed;

static const char *read_entity(const char *data, map_entity *e)
{
    char key[64];
    *e = (map_entity){.color = {1, 1, 1}, .radius = 300, .intensity = 10, .cone = {0, 0, 0, 1}};
    data = COM_Parse(data);
    if (!data || *com_token != '{')
        return NULL;
    while ((data = COM_ParseEx(data, CPE_ALLOWTRUNC)) && *com_token != '}') {
        q_strlcpy(key, com_token, sizeof(key));
        for (size_t end = strlen(key); end && key[end - 1] == ' ';)
            key[--end] = 0;
        data = COM_ParseEx(data, CPE_ALLOWTRUNC);
        if (!data)
            return NULL;
        if (!strcmp(key, "classname"))
            e->lit = !strcmp(com_token, "dynamiclight");
        else if (!strcmp(key, "origin"))
            sscanf(com_token, "%f %f %f", &e->origin[0], &e->origin[1], &e->origin[2]);
        else if (!strcmp(key, "_color"))
            sscanf(com_token, "%f %f %f", &e->color[0], &e->color[1], &e->color[2]);
        else if (!strcmp(key, "_shadowlightradius"))
            e->radius = atof(com_token);
        else if (!strcmp(key, "_shadowlightintensity"))
            e->intensity = atof(com_token);
        else if (!strcmp(key, "_shadowlightconeangle"))
            e->angle = atof(com_token);
        else if (!strcmp(key, "_shadowlightstartfadedistance"))
            e->fade[0] = atof(com_token);
        else if (!strcmp(key, "_shadowlightendfadedistance"))
            e->fade[1] = atof(com_token);
        else if (!strcmp(key, "_shadowlightstyle"))
            e->style = CLAMP(0, atoi(com_token), MAX_LIGHTSTYLES - 1);
        else if (!strcmp(key, "spawnflags"))
            e->flags = atoi(com_token);
        else if (!strcmp(key, "target"))
            q_strlcpy(e->target, com_token, sizeof(e->target));
        else if (!strcmp(key, "targetname"))
            q_strlcpy(e->name, com_token, sizeof(e->name));
        else if (!strcmp(key, "angle")) {
            float yaw = atof(com_token);
            qboolean upright = yaw == -1 || yaw == -2;
            e->turned = true;
            e->facing[0] = upright ? 0 : cosf(DEG2RAD(yaw));
            e->facing[1] = upright ? 0 : sinf(DEG2RAD(yaw));
            e->facing[2] = !upright ? 0 : yaw == -1 ? 1 : -1;
        }
    }
    return data;
}

static qboolean sane(const map_entity *e)
{
    const float values[] = {e->origin[0], e->origin[1], e->origin[2], e->color[0], e->color[1], e->color[2], e->facing[0], e->facing[1], e->radius,
        e->intensity, e->angle, e->fade[0], e->fade[1]};
    for (size_t i = 0; i < Q_COUNTOF(values); ++i)
        if (!(fabsf(values[i]) <= 1 << 20))
            return false;
    return e->color[0] >= 0 && e->color[1] >= 0 && e->color[2] >= 0;
}

static void aim(map_entity *e, const vec3_t direction)
{
    if (!(e->angle > 0))
        return;
    float edge = cosf(DEG2RAD(CLAMP(1, e->angle, 180))), scale = 1 / (1 - edge);
    VectorScale(direction, scale, e->cone);
    e->cone[3] = -edge * scale;
}

void R_ParseEntityLights(void)
{
    map_entity e;
    const char *entities = cl.worldmodel->entities, *data = entities;
    qboolean coop = cl.maxclients > 1 && cl.gametype == GAME_COOP, targeted = false;
    VEC_CLEAR(placed);
    if (!entities || !strstr(entities, "dynamiclight"))
        return;
    while ((data = read_entity(data, &e))) {
        if (!e.lit || !sane(&e) || e.radius <= 0 || (coop && e.flags & 1))
            continue;
        if (e.turned)
            aim(&e, e.facing);
        targeted |= *e.target != 0;
        VEC_PUSH(placed, e);
    }
    for (data = targeted ? entities : NULL; (data = read_entity(data, &e));)
        for (size_t i = 0; *e.name && sane(&e) && i < VEC_SIZE(placed); ++i) {
            vec3_t direction;
            VectorSubtract(e.origin, placed[i].origin, direction);
            if (!strcmp(placed[i].target, e.name) && VectorNormalize(direction))
                aim(&placed[i], direction);
        }
}

static qboolean in_view(const map_entity *e)
{
    for (int i = 0; i < 4; ++i)
        if (DotProduct(frustum[i].normal, e->origin) - frustum[i].dist + e->radius < 0)
            return false;
    return true;
}

void R_PushEntityLights(void)
{
    for (size_t i = 0; i < VEC_SIZE(placed) && r_lightbuffer.numlights < IW_LIGHTS; ++i) {
        const map_entity *e = &placed[i];
        float strength = r_lightbuffer.lightstyles[e->style] * e->intensity / 10;
        if (e->fade[1] > 0) {
            vec3_t offset;
            VectorSubtract(e->origin, r_origin, offset);
            float distance = VectorLength(offset);
            if (distance >= e->fade[1])
                continue;
            if (distance > e->fade[0])
                strength *= (e->fade[1] - distance) / (e->fade[1] - e->fade[0]);
        }
        if (!(strength > 0) || !in_view(e))
            continue;
        gpulight_t *light = &r_lightbuffer.lights[r_lightbuffer.numlights++];
        *light = (gpulight_t){.radius = e->radius};
        VectorCopy(e->origin, light->pos);
        VectorScale(e->color, strength, light->color);
        memcpy(light->cone, e->cone, sizeof(light->cone));
    }
}

float R_LightCone(const gpulight_t *light, const vec3_t away)
{
    float distance = light->cone[3] == 1 ? 0 : VectorLength(away);
    return distance ? CLAMP(0, DotProduct(away, light->cone) / distance + light->cone[3], 1) : 1;
}
