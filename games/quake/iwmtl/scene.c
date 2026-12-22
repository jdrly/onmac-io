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
#include "states.h"

extern cvar_t r_softemu_lightmap_banding, r_softemu_mdl_warp, r_softemu_dither_screen, r_softemu_dither_texture;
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
static brush_pass *passes;
static unsigned sky_pass, blend_pass;
static vrect_t lens_rect;
static struct {
    entity_t *entity;
    unsigned key, order;
} veiled[MAX_VISEDICTS];
static const float noise_scale = 9.0f / 255;
_Static_assert((int)IW_STYLES == MAX_LIGHTSTYLES && (int)IW_LIGHTS == MAX_DLIGHTS, "lights must match the engine");
_Static_assert((int)IW_SKY_MASK == IW_WORLD_SKY_MASK, "brush passes must follow iw_pipeline");

qboolean R_CullBox(const vec3_t mins, const vec3_t maxs)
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

void R_EntityBounds(const entity_t *entity, vec3_t mins, vec3_t maxs)
{
    const qmodel_t *model = entity->model;
    qboolean tilted = entity->angles[0] || entity->angles[2];
    float scale = ENTSCALE_DECODE(entity->scale);
    VectorMA(entity->origin, scale, tilted ? model->rmins : entity->angles[1] ? model->ymins : model->mins, mins);
    VectorMA(entity->origin, scale, tilted ? model->rmaxs : entity->angles[1] ? model->ymaxs : model->maxs, maxs);
}

qboolean R_CullModelForEntity(entity_t *entity)
{
    vec3_t mins, maxs;
    R_EntityBounds(entity, mins, maxs);
    return R_CullBox(mins, maxs);
}

static unsigned veil_key(const entity_t *entity, alphamode_t mode)
{
    if (mode == ALPHAMODE_BASIC)
        return entity->firstleaf - 1;
    vec3_t mins, maxs;
    float distance = 0;
    R_EntityBounds(entity, mins, maxs);
    for (int axis = 0; axis < 3; ++axis) {
        float delta = CLAMP(mins[axis], r_origin[axis], maxs[axis]) - r_origin[axis];
        distance += delta * delta;
    }
    return ~(unsigned)sqrtf(distance);
}

static int compare_veiled(const void *a, const void *b)
{
    const typeof(*veiled) *left = a, *right = b;
    if (left->key != right->key)
        return left->key < right->key ? -1 : 1;
    return (left->order > right->order) - (left->order < right->order);
}

void R_SortVeiled(entity_t **entities, int count, int (*batch)(const void *, const void *))
{
    alphamode_t mode = R_GetEffectiveAlphaMode();
    if (mode == ALPHAMODE_OIT) {
        qsort(entities, count, sizeof(*entities), batch);
        return;
    }
    for (int i = 0; i < count; ++i) {
        veiled[i].entity = entities[i];
        veiled[i].key = veil_key(entities[i], mode);
        veiled[i].order = i;
    }
    qsort(veiled, count, sizeof(*veiled), compare_veiled);
    for (int i = 0; i < count; ++i)
        entities[i] = veiled[i].entity;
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

static void set_lens(int contents, float fov[2])
{
    qboolean forced = M_ForcedUnderwater(), warp = r_waterwarp.value && (forced || cl.forceunderwater || contents == CONTENTS_WATER ||
        contents == CONTENTS_SLIME || contents == CONTENTS_LAVA);
    double time = forced ? realtime : cl.time;
    fov[0] = r_refdef.fov_x;
    fov[1] = r_refdef.fov_y;
    if (warp && r_waterwarp.value > 1) {
        double wave = sin(time * 1.5) * 0.03;
        fov[0] = atan(tan(DEG2RAD(fov[0]) / 2) * (0.97 + wave)) * 2 / M_PI_DIV_180;
        fov[1] = atan(tan(DEG2RAD(fov[1]) / 2) * (1.03 - wave)) * 2 / M_PI_DIV_180;
        warp = false;
    }
    IW_SetLens(r_refdef.scale, warp, time);
    lens_rect = IW_SceneRect(&r_refdef.vrect, r_refdef.scale, warp);
}

static void set_dither(void)
{
    float strength = r_dither.value;
    r_lightbuffer.screendither = softemu == SOFTEMU_COARSE ? noise_scale * strength * r_softemu_dither_screen.value :
        softemu == SOFTEMU_OFF ? strength / 255 : 0;
    r_lightbuffer.texturedither = softemu == SOFTEMU_COARSE && cl.worldmodel->lightdata ?
        noise_scale * strength * r_softemu_dither_texture.value : 0;
}

void R_SetupLook(void)
{
    IW_SetLook(softemu, r_softemu_lightmap_banding.value, r_softemu_mdl_warp.value);
}

void R_PostProcess(void)
{
    iw_grade grade = {
        .gamma = vid_gamma.value, .contrast = CLAMP(1.0f, vid_contrast.value, 2.0f), .scale = 1.0f / q_max(r_refdef.scale, 1),
        .dither = softemu == SOFTEMU_FINE ? noise_scale * r_dither.value * r_softemu_dither_screen.value : 0,
    };
    softemu_metric_t metric = CLAMP(0, (int)r_softemu_metric.value, SOFTEMU_METRIC_COUNT - 1);
    if (r_softemu_metric.value < 0) {
        qboolean playing = cls.state == ca_connected && cls.signon == SIGNONS && cl.worldmodel;
        metric = softemu == SOFTEMU_BANDED && playing && !cl.worldmodel->litfile ? SOFTEMU_METRIC_NAIVE : SOFTEMU_METRIC_OKLAB;
    }
    if (softemu && gl_polyblend.value && v_blend[3])
        memcpy(grade.blend, v_blend, sizeof(grade.blend));
    IW_SetOutput(&grade, softemu ? d_8to24table : NULL, metric);
}

static void set_frustum(const float fov[2])
{
    float width = 1 / tanf(DEG2RAD(fov[0]) * 0.5f), height = 1 / tanf(DEG2RAD(fov[1]) * 0.5f);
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
    const vrect_t *rect = &lens_rect;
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
    if (left->model != right->model)
        return left->model < right->model ? -1 : 1;
    if (left->frame != right->frame)
        return left->frame < right->frame ? -1 : 1;
    if (left->alpha != right->alpha)
        return left->alpha < right->alpha ? -1 : 1;
    return (left > right) - (left < right);
}

static int list_brushes(entity_t **list, qboolean opaque)
{
    int count = 0;
    for (int i = 0; i < cl_numvisedicts; ++i) {
        entity_t *entity = cl_visedicts[i];
        const qmodel_t *model = entity->model;
        if (model && model->type == mod_brush && entity->alpha != ENTALPHA_ZERO && ENTALPHA_OPAQUE(entity->alpha) == opaque &&
            model->texofs[TEXTYPE_COUNT] && !R_CullModelForEntity(entity))
            list[count++] = entity;
    }
    return count;
}

static int add_brushes(int *opaque)
{
    int first = cl.worldmodel->texofs[TEXTYPE_COUNT] != 0;
    drawn[0] = cl_entities;
    *opaque = first + list_brushes(drawn + first, true);
    qsort(drawn + first, *opaque - first, sizeof(*drawn), compare_brushes);
    int count = *opaque + list_brushes(drawn + *opaque, false);
    R_SortVeiled(drawn + *opaque, count - *opaque, compare_brushes);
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

static void add_calls(iw_pass pass, int first, int count, textype_t begin, textype_t end)
{
    qboolean liquid = begin == TEXTYPE_FIRSTLIQUID, blend = IW_IsVeil((iw_pipeline)pass);
    qboolean ordered = blend && R_GetEffectiveAlphaMode() != ALPHAMODE_OIT;
    unsigned start = VEC_SIZE(calls);
    for (int i = first, next; i < count; i = next) {
        const entity_t *entity = drawn[i];
        const qmodel_t *model = brush_model(entity);
        int frame = entity == cl_entities ? 0 : entity->frame;
        qboolean single = entity == cl_entities || (ordered && model->texofs[end] - model->texofs[begin] > 1);
        for (next = i + 1; next < count && !single && drawn[next]->model == model && drawn[next]->frame == frame &&
             (!(liquid || blend) || drawn[next]->alpha == entity->alpha); ++next)
            ;
        for (int j = model->texofs[begin]; j < model->texofs[end]; ++j) {
            const texture_t *texture = R_TextureAnimation(model->textures[model->usedtextures[j]], frame);
            float alpha = liquid ? liquid_alpha(entity, texture->type) : blend ? ENTALPHA_DECODE(entity->alpha) : 1;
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
    unsigned added = VEC_SIZE(calls) - start;
    if (added && VEC_SIZE(passes) > blend_pass && VEC_LAST(passes).pass == pass)
        VEC_LAST(passes).count += added;
    else if (added)
        VEC_PUSH(passes, ((brush_pass){pass, start, added}));
}

static void add_passes(int opaque, int count)
{
    iw_pass sky = !skybox ? IW_LAYERED_SKY : !skybox->cubemap ? IW_SKY_MASK : Sky_IsAnimated() ? IW_WINDY_SKY : IW_CUBE_SKY;
    qboolean lit = cl.worldmodel->haslitwater && r_litwater.value;
    VEC_CLEAR(calls);
    VEC_CLEAR(skins);
    VEC_CLEAR(passes);
    blend_pass = 0;
    add_calls(IW_SOLID, 0, opaque, TEXTYPE_DEFAULT, TEXTYPE_CUTOUT);
    add_calls(IW_CUTOUT, 0, opaque, TEXTYPE_CUTOUT, TEXTYPE_SKY);
    sky_pass = VEC_SIZE(passes);
    add_calls(sky, 0, opaque, TEXTYPE_SKY, TEXTYPE_FIRSTLIQUID);
    add_calls(lit ? IW_LIT_WATER : IW_WATER, 0, opaque, TEXTYPE_FIRSTLIQUID, TEXTYPE_COUNT);
    blend_pass = VEC_SIZE(passes);
    add_calls(lit ? IW_LIT_WATER_BLEND : IW_WATER_BLEND, 0, count, TEXTYPE_FIRSTLIQUID, TEXTYPE_COUNT);
    int step = R_GetEffectiveAlphaMode() == ALPHAMODE_OIT ? q_max(count - opaque, 1) : 1;
    for (int i = opaque; i < count; i += step) {
        add_calls(IW_SOLID_BLEND, i, i + step, TEXTYPE_DEFAULT, TEXTYPE_CUTOUT);
        add_calls(IW_CUTOUT_BLEND, i, i + step, TEXTYPE_CUTOUT, TEXTYPE_SKY);
    }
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
    float fov[2];
    r_lightbuffer.time = cl.time;
    set_dither();
    set_lens(leaf->contents, fov);
    set_frustum(fov);
    place_lights();

    int visedicts = cl_numvisedicts;
    const byte *vis = visible_leafs(leaf);
    if (cl.num_statics)
        R_AddStaticModels(vis);
    if (!r_drawentities.value)
        cl_numvisedicts = 0;
    int opaque = 0, count = gl_bmodel_ibo ? add_brushes(&opaque) : 0;
    add_passes(opaque, count);
    if (VEC_SIZE(passes))
        prepare_brushes(vis, count);
    R_PrepareDebug();
    R_PrepareModels();
    qboolean layered = R_GetEffectiveAlphaMode() == ALPHAMODE_OIT &&
        (VEC_SIZE(passes) > blend_pass || R_HasGhosts() || R_HasRoundParticles());
    IW_BeginView(&r_refdef.vrect, r_matviewproj, &r_lightbuffer, layered);
    draw_passes(0, sky_pass);
    R_DrawModels(IW_MODEL_SOLID);
    R_DrawSprites();
    R_DrawParticles(false);
    draw_passes(sky_pass, blend_pass);
    R_DrawModels(IW_MODEL_SHEER);
    if (layered)
        IW_BeginVeils();
    draw_passes(blend_pass, VEC_SIZE(passes));
    R_DrawModels(IW_MODEL_GHOST);
    R_DrawParticles(true);
    if (layered)
        IW_ResolveVeils();
    R_DrawWeapon();
    R_DrawDebug();
    IW_EndView();
    cl_numvisedicts = visedicts;
}
