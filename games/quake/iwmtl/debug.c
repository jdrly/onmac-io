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

qboolean SV_EdictInPVS(edict_t *entity, byte *pvs);
qboolean SV_BoxInPVS(vec3_t mins, vec3_t maxs, byte *pvs, mnode_t *node);
byte *SV_FatPVS(vec3_t org, qmodel_t *worldmodel);

vec3_t *r_pointfile;
edict_t **bbox_linked;
static edict_t **boxed;
static iw_point *lines, *trail;
static char filters[MAXCMDLINE];
static qboolean indexed;
static cvar_t r_showbboxes = {"r_showbboxes", "0", CVAR_NONE}, r_showbboxes_think = {"r_showbboxes_think", "0", CVAR_NONE};
static cvar_t r_showbboxes_health = {"r_showbboxes_health", "0", CVAR_NONE}, r_showbboxes_links = {"r_showbboxes_links", "3", CVAR_NONE};
static cvar_t r_showbboxes_targets = {"r_showbboxes_targets", "1", CVAR_NONE};

static void add_line(iw_point **list, const vec3_t from, const vec3_t to, unsigned color)
{
    iw_point ends[] = {{.pos = {from[0], from[1], from[2]}}, {.pos = {to[0], to[1], to[2]}}};
    memcpy(ends[0].color, &color, sizeof(color));
    memcpy(ends[1].color, &color, sizeof(color));
    Vec_Append((void **)list, sizeof(**list), ends, 2);
}

void R_AddLine(const vec3_t from, const vec3_t to, unsigned color)
{
    add_line(&lines, from, to, color);
}

static void add_arrow(iw_point **list, const vec3_t from, const vec3_t to, unsigned color)
{
    vec3_t center, along, side, away;
    add_line(list, from, to, color);
    VectorSubtract(to, from, along);
    if (VectorNormalize(along) < 1e-2f) {
        VectorCopy(vup, along);
        VectorCopy(vright, side);
    } else {
        VectorSubtract(from, r_origin, away);
        CrossProduct(along, away, side);
        VectorNormalize(side);
    }
    VectorLerp(from, to, realtime - floor(realtime), center);
    for (int wing = -8; wing <= 8; wing += 16) {
        vec3_t tip;
        VectorMA(center, wing, side, tip);
        VectorMA(tip, -8, along, tip);
        add_line(list, tip, center, color);
    }
}

static void add_point(const vec3_t origin, unsigned color)
{
    for (int axis = 0; axis < 3; ++axis) {
        vec3_t from, to;
        VectorCopy(origin, from);
        VectorCopy(origin, to);
        from[axis] -= 8;
        to[axis] += 8;
        R_AddLine(from, to, color);
    }
}

static void add_box(const vec3_t mins, const vec3_t maxs, unsigned color)
{
    for (int corner = 0; corner < 8; ++corner)
        for (int axis = 0; axis < 3; ++axis) {
            if (corner >> axis & 1)
                continue;
            vec3_t from, to;
            for (int i = 0; i < 3; ++i)
                from[i] = to[i] = (corner >> i & 1 ? maxs : mins)[i];
            to[axis] = maxs[axis];
            R_AddLine(from, to, color);
        }
}

static void edict_center(const edict_t *entity, vec3_t center)
{
    VectorCopy(entity->v.origin, center);
    if (VectorCompare(entity->v.mins, entity->v.maxs))
        return;
    VectorMA(center, 0.5f, entity->v.mins, center);
    VectorMA(center, 0.5f, entity->v.maxs, center);
}

static void add_link(const edict_t *from, const edict_t *to)
{
    vec3_t start, end;
    edict_center(from, start);
    edict_center(to, end);
    if (to->showbboxflags == SHOWBBOX_LINK_BOTH)
        R_AddLine(start, end, 0x7f7f3f7f);
    else if (to->showbboxflags == SHOWBBOX_LINK_OUTGOING)
        add_arrow(&lines, start, end, 0x7f7f3f3f);
    else if (to->showbboxflags == SHOWBBOX_LINK_INCOMING)
        add_arrow(&lines, end, start, 0x7f3f3f7f);
}

static qboolean passes_filter(edict_t *entity)
{
    char number[16] = "";
    const char *name = entity->v.classname ? PR_GetString(entity->v.classname) : NULL;
    if (!*filters)
        return true;
    if (indexed)
        q_snprintf(number, sizeof(number), "%d", NUM_FOR_EDICT(entity));
    for (const char *filter = filters; *filter; filter += strlen(filter) + 1)
        if (*filter == '#' ? !strcmp(number, filter + 1) :
            name && (*filter == '=' ? !strcmp(name, filter + 1) : strstr(name, filter) != NULL))
            return true;
    return false;
}

static void highlight(edict_t *entity, showbboxflags_t flags)
{
    if (entity->showbboxframe != r_framecount) {
        entity->showbboxframe = r_framecount;
        entity->showbboxflags = SHOWBBOX_LINK_NONE;
        VEC_PUSH(boxed, entity);
    }
    if (!(entity->showbboxflags & flags) && (int)r_showbboxes_links.value & flags) {
        VEC_PUSH(bbox_linked, entity);
        entity->showbboxflags |= flags;
    }
}

void R_ClearBoundingBoxes(void)
{
    VEC_CLEAR(boxed);
    VEC_CLEAR(bbox_linked);
}

static qboolean wanted(float setting, float value)
{
    return !setting || (value > 0) == (setting > 0);
}

static edict_t *find_boxes(byte *pvs)
{
    float nearest = FLT_MAX, distance;
    edict_t *focused = NULL;
    vec3_t inverse;
    for (int i = 0; i < 3; ++i)
        inverse[i] = 1 / (gl_farclip.value * vpn[i]);
    for (int i = 1; i < qcvm->num_edicts; ++i) {
        edict_t *entity = EDICT_NUM(i);
        if (entity == sv_player || entity->free || !wanted(r_showbboxes_think.value, entity->v.nextthink) ||
            !wanted(r_showbboxes_health.value, entity->v.health))
            continue;
        float extend = VectorCompare(entity->v.mins, entity->v.maxs) ? 8 : 0;
        vec3_t mins, maxs;
        for (int axis = 0; axis < 3; ++axis) {
            mins[axis] = entity->v.origin[axis] + entity->v.mins[axis] - extend;
            maxs[axis] = entity->v.origin[axis] + entity->v.maxs[axis] + extend;
        }
        if (R_CullBox(mins, maxs) || !passes_filter(entity))
            continue;
        if (pvs && !(entity->num_leafs ? SV_EdictInPVS(entity, pvs) :
            SV_BoxInPVS(entity->v.absmin, entity->v.absmax, pvs, sv.worldmodel->nodes)))
            continue;
        if (RayVsBox(r_origin, inverse, mins, maxs, &distance) && distance > 0 && distance < nearest) {
            nearest = distance;
            focused = entity;
        }
        highlight(entity, SHOWBBOX_LINK_NONE);
    }
    return focused;
}

static edict_t *field_link(const edict_t *entity, int field)
{
    int offset = qcvm->entityfieldofs[field];
    const eval_t *value = (const eval_t *)((const char *)&entity->v + offset);
    return offset == offsetof(entvars_t, chain) || !value->edict ? NULL : PROG_TO_EDICT(value->edict);
}

static void find_links(edict_t *focused)
{
    int links = r_showbboxes_links.value;
    qboolean named = r_showbboxes_targets.value != 0;
    const char *target = PR_GetString(focused->v.target), *name = PR_GetString(focused->v.targetname);
    for (int i = 0; links & SHOWBBOX_LINK_OUTGOING && i < qcvm->numentityfields; ++i) {
        edict_t *entity = field_link(focused, i);
        if (entity && entity != focused && !entity->free && entity != sv_player)
            highlight(entity, SHOWBBOX_LINK_OUTGOING);
    }
    if (!(links & SHOWBBOX_LINK_INCOMING) && !named)
        return;
    for (int i = 1; i < qcvm->num_edicts; ++i) {
        edict_t *entity = EDICT_NUM(i);
        if (entity == sv_player || entity->free || entity == focused)
            continue;
        if (named && *name && !strcmp(name, PR_GetString(entity->v.target)))
            highlight(entity, SHOWBBOX_LINK_INCOMING);
        if (named && *target && !strcmp(target, PR_GetString(entity->v.targetname)))
            highlight(entity, SHOWBBOX_LINK_OUTGOING);
        for (int j = 0; links & SHOWBBOX_LINK_INCOMING && j < qcvm->numentityfields; ++j)
            if (field_link(entity, j) == focused)
                highlight(entity, SHOWBBOX_LINK_INCOMING);
    }
}

static unsigned box_color(const edict_t *entity, const edict_t *focused)
{
    int index = entity->v.modelindex;
    if (entity == focused)
        return 0xffffffff;
    if (entity->showbboxflags)
        return 0xaaaaaaaa;
    if (r_showbboxes.value <= 0)
        return r_showbboxes.value < 0 ? 0x7fffffff : 0x5f7f7f7f;
    if (entity->v.health > 0)
        return 0x7f0000ff;
    if (index >= 0 && index < MAX_MODELS && sv.models[index])
        switch (sv.models[index]->type) {
        case mod_brush: return 0x7fff8080;
        case mod_alias: return 0x7f408080;
        case mod_sprite: return 0x7f4040ff;
        default: break;
        }
    return 0x7f800080;
}

void R_PrepareDebug(void)
{
    int mode = abs((int)r_showbboxes.value);
    qcvm_t *previous = qcvm;
    byte *pvs = NULL;
    VEC_CLEAR(lines);
    R_ClearBoundingBoxes();
    if ((!mode && !r_showfields.value) || cl.maxclients > 1 || !r_drawentities.value || !sv.active)
        return;
    PR_SwitchQCVM(NULL);
    PR_SwitchQCVM(&sv.qcvm);
    if (mode != 1) {
        vec3_t eyes;
        VectorAdd(sv_player->v.origin, sv_player->v.view_ofs, eyes);
        pvs = SV_FatPVS(eyes, sv.worldmodel);
    }
    edict_t *focused = find_boxes(pvs);
    if (focused) {
        VEC_PUSH(bbox_linked, focused);
        if (r_showbboxes_links.value)
            find_links(focused);
        for (size_t i = 0; i < VEC_SIZE(bbox_linked); ++i)
            add_link(focused, bbox_linked[i]);
    }
    for (size_t i = 0; i < VEC_SIZE(boxed); ++i) {
        const edict_t *entity = boxed[i];
        unsigned color = box_color(entity, focused);
        vec3_t mins, maxs;
        VectorAdd(entity->v.origin, entity->v.mins, mins);
        VectorAdd(entity->v.origin, entity->v.maxs, maxs);
        if (VectorCompare(entity->v.mins, entity->v.maxs))
            add_point(entity->v.origin, color);
        else
            add_box(mins, maxs, color);
    }
    PR_SwitchQCVM(NULL);
    PR_SwitchQCVM(previous);
    Sbar_Changed();
}

void R_DrawDebug(void)
{
    if (VEC_SIZE(lines))
        IW_DrawLines(lines, VEC_SIZE(lines), false);
    VEC_CLEAR(trail);
    for (size_t i = 1; i < VEC_SIZE(r_pointfile); ++i)
        add_arrow(&trail, r_pointfile[i - 1], r_pointfile[i], 0xff3f3f7f);
    if (VEC_SIZE(trail))
        IW_DrawLines(trail, VEC_SIZE(trail), true);
}

static qboolean read_point(char **text, vec3_t point)
{
    for (int axis = 0; axis < 3; ++axis) {
        char *end;
        point[axis] = strtof(*text, &end);
        if (end == *text)
            return false;
        *text = end;
    }
    return true;
}

static void read_pointfile(void)
{
    qboolean leak = Cmd_Argc() >= 2 && !strcmp(Cmd_Argv(1), "leak");
    const char *name = va("maps/%s.pts", cl.mapname);
    vec3_t point;
    int count = 0;
    VEC_CLEAR(r_pointfile);
    if (cls.state != ca_connected)
        return;
    char *data = (char *)COM_LoadMallocFile(name, NULL), *next = data;
    if (!data) {
        Con_Printf("couldn't open %s\n", name);
        return;
    }
    for (; read_point(&next, point); ++count) {
        size_t size = VEC_SIZE(r_pointfile);
        if (size >= 2 && Distance(r_pointfile[size - 2], r_pointfile[size - 1]) + Distance(r_pointfile[size - 1], point) <
            Distance(r_pointfile[size - 2], point) * 1.00001f)
            VectorCopy(point, r_pointfile[size - 1]);
        else
            Vec_Append((void **)&r_pointfile, sizeof(*r_pointfile), &point, 1);
    }
    free(data);
    if (leak)
        Con_Warning("map appears to have leaks!\n");
    else
        Con_Printf("%i points read (%i significant)\n", count, (int)VEC_SIZE(r_pointfile));
}

static void set_filter(void)
{
    size_t used = 0;
    if (Cmd_Argc() < 2) {
        Con_SafePrintf("\"r_showbboxes_filter\" is%s", *filters ? "" : " \"\"");
        for (const char *filter = filters; *filter; filter += strlen(filter) + 1)
            Con_SafePrintf(" \"%s\"", filter);
        Con_SafePrintf("\n");
        return;
    }
    indexed = false;
    for (int i = 1; i < Cmd_Argc(); ++i) {
        const char *filter = Cmd_Argv(i);
        size_t size = strlen(filter) + 1;
        if (size == 1)
            continue;
        if (used + size + 1 > sizeof(filters)) {
            Con_Warning("overflow at \"%s\"\n", filter);
            break;
        }
        indexed |= *filter == '#';
        memcpy(filters + used, filter, size);
        used += size;
    }
    filters[used] = 0;
}

static void complete_filter(const char *partial)
{
    qcvm_t *previous;
    if (!sv.active)
        return;
    PR_PushQCVM(&sv.qcvm, &previous);
    for (size_t i = 0; *partial == '#' && i < VEC_SIZE(bbox_linked); ++i)
        Con_AddToTabList(va("#%d", NUM_FOR_EDICT(bbox_linked[i])), partial, PR_GetString(bbox_linked[i]->v.classname));
    for (int i = 1; *partial != '#' && i < qcvm->num_edicts; ++i) {
        const edict_t *entity = EDICT_NUM(i);
        const char *name = entity == sv_player || entity->free || !entity->v.classname ? "" : PR_GetString(entity->v.classname);
        if (*name)
            Con_AddToTabList(name, partial, "#");
    }
    PR_PopQCVM(previous);
}

static void clear_filter(void)
{
    *filters = 0;
    indexed = false;
}

static void print_stats(void)
{
    Con_SafePrintf("iwstats frames=%u live=%u errors=%u quads=%u brushes=%u models=%u sprites=%u layered=%d\n", iw.frames, iw.live, iw.errors,
        iw.quads, iw.brushes, iw.models, iw.sprites, iw.layered);
}

void R_InitDebug(void)
{
    Cmd_AddCommand("iwstats", print_stats);
    Cvar_RegisterVariable(&r_showbboxes);
    Cvar_RegisterVariable(&r_showbboxes_think);
    Cvar_RegisterVariable(&r_showbboxes_health);
    Cvar_RegisterVariable(&r_showbboxes_links);
    Cvar_RegisterVariable(&r_showbboxes_targets);
    cmd_function_t *filter = Cmd_AddCommand("r_showbboxes_filter", set_filter);
    if (filter)
        filter->completion = complete_filter;
    Cmd_AddCommand("r_showbboxes_filter_clear", clear_filter);
    Cmd_AddCommand("pointfile", read_pointfile);
}
