#include "start.h"
#include "world.h"
#include "../gpu.h"

enum { SETTLE = 8, SPAWN = 100, PLACED = 16, ROUNDS = 7, WARM = 6, SAMPLES = 40, CELLS = IW_CLUSTERS_X * IW_CLUSTERS_Y * IW_CLUSTERS_Z * 2 };

extern int *cl_efrags;
static edict_t *placed[PLACED];
static vec3_t angles;

static void run(int frames)
{
    while (frames--) {
        VectorCopy(angles, cl.viewangles);
        Host_Frame(0.05);
    }
}

static qboolean spawned(void)
{
    return cls.state == ca_connected && cls.signon == SIGNONS && cl.worldmodel;
}

static void report(FILE *json)
{
    fprintf(json, "\"live\":%u,\"errors\":%u,\"brushes\":%u,\"aliases\":%u,\"statics\":%d,\"efrags\":%d,\"spawned\":%d,\"writes\":%u,\"time\":%.17g,\"layered\":%d,"
        "\"sampled\":%u,\"supported\":[%d,%d],\"effects\":[%u,%u,%u]", iw.live, iw.errors, iw.brushes, iw.models, cl.num_statics, (int)VEC_SIZE(cl_efrags),
        spawned(), iw.writes, cl.time, iw.layered, iw.samples, GPU_CanSample(2), GPU_CanSample(4), iw.sprites, iw.particles, iw.lines);
}

static int find_model(const char *name)
{
    int index = 1;
    while (sv.model_precache[index] && strcmp(sv.model_precache[index], name))
        ++index;
    if (!sv.model_precache[index])
        Sys_Error("missing model: %s", name);
    return index;
}

static void load(const char *name)
{
    memset(placed, 0, sizeof(placed));
    memset(angles, 0, sizeof(angles));
    Cbuf_AddText(va("map %s\n", name));
    run(1);
    for (int frame = 0; frame < SPAWN && sv.active && !spawned(); ++frame)
        run(1);
    if (spawned()) {
        PR_SwitchQCVM(&sv.qcvm);
        entvars_t *player = &svs.clients->edict->v;
        player->health = 100;
        player->modelindex = find_model("progs/player.mdl");
        player->model = PR_SetEngineString(sv.model_precache[(int)player->modelindex]);
        PR_SwitchQCVM(NULL);
    }
    run(SETTLE);
}

static void look(const char *step)
{
    float *origin = svs.clients->edict->v.origin;
    if (sscanf(step, "%f %f %f %f %f %f", &origin[0], &origin[1], &origin[2], &angles[0], &angles[1], &angles[2]) != 6)
        Sys_Error("bad step: %s", step);
    run(SETTLE);
}

static void place(const char *step)
{
    unsigned slot;
    int frame, skin = 0;
    float alpha = 0, scale = 0;
    char model[MAX_QPATH];
    vec3_t origin, turn;
    if (sscanf(step, "%u %63s %d %f %f %f %f %f %f %f %d %f", &slot, model, &frame, &origin[0], &origin[1], &origin[2],
            &turn[0], &turn[1], &turn[2], &alpha, &skin, &scale) < 9 || slot >= PLACED)
        Sys_Error("bad step: %s", step);
    PR_SwitchQCVM(&sv.qcvm);
    edict_t *entity = placed[slot] ? placed[slot] : ED_Alloc();
    int index = find_model(model);
    placed[slot] = entity;
    entity->v.model = PR_SetEngineString(sv.model_precache[index]);
    entity->v.modelindex = index;
    entity->v.frame = frame;
    entity->v.skin = skin;
    GetEdictFieldValueByName(entity, "alpha")->_float = alpha;
    GetEdictFieldValueByName(entity, "scale")->_float = scale;
    VectorCopy(sv.models[index]->mins, entity->v.mins);
    VectorCopy(sv.models[index]->maxs, entity->v.maxs);
    VectorCopy(origin, entity->v.origin);
    VectorCopy(turn, entity->v.angles);
    SV_LinkEdict(entity, false);
    PR_SwitchQCVM(NULL);
    run(SETTLE);
}

static void glow(const char *step)
{
    unsigned slot;
    int effects;
    if (sscanf(step, "%u %d", &slot, &effects) != 2 || slot >= PLACED || !placed[slot])
        Sys_Error("bad step: %s", step);
    placed[slot]->v.effects = effects;
    run(2);
}

static void ask(FILE *json, const char *extension)
{
    PR_SwitchQCVM(&sv.qcvm);
    G_INT(OFS_PARM0) = PR_SetEngineString(extension);
    qcvm->builtins[99]();
    fprintf(json, ",\"known\":%g", G_FLOAT(OFS_RETURN));
    PR_SwitchQCVM(NULL);
}

static void turn(const char *step)
{
    unsigned slot;
    int frame;
    vec3_t origin, angle;
    if (sscanf(step, "%u %d %f %f %f %f %f %f", &slot, &frame, &origin[0], &origin[1], &origin[2], &angle[0], &angle[1],
            &angle[2]) != 8 || slot >= PLACED || !placed[slot])
        Sys_Error("bad step: %s", step);
    PR_SwitchQCVM(&sv.qcvm);
    edict_t *entity = placed[slot];
    const entity_t *seen = &cl_entities[NUM_FOR_EDICT(entity)];
    entity->v.movetype = MOVETYPE_STEP;
    entity->v.flags = (int)entity->v.flags | FL_FLY;
    PR_SwitchQCVM(NULL);
    run(SETTLE);
    PR_SwitchQCVM(&sv.qcvm);
    entity->v.frame = frame;
    VectorCopy(origin, entity->v.origin);
    VectorCopy(angle, entity->v.angles);
    SV_LinkEdict(entity, false);
    PR_SwitchQCVM(NULL);
    for (int i = 0; i < SETTLE && (seen->frame != frame || !VectorCompare(seen->origin, origin)); ++i)
        run(1);
}

static void empty(void)
{
    PR_SwitchQCVM(&sv.qcvm);
    for (int slot = 0; slot < PLACED; ++slot)
        if (placed[slot])
            ED_Free(placed[slot]);
    PR_SwitchQCVM(NULL);
    memset(placed, 0, sizeof(placed));
    R_ClearParticles();
    run(SETTLE * 2);
}

static void tag(const char *step)
{
    unsigned slot;
    float health;
    char names[3][MAX_QPATH];
    if (sscanf(step, "%u %f %63s %63s %63s", &slot, &health, names[0], names[1], names[2]) != 5 || slot >= PLACED || !placed[slot])
        Sys_Error("bad step: %s", step);
    PR_SwitchQCVM(&sv.qcvm);
    entvars_t *entity = &placed[slot]->v;
    entity->health = health;
    entity->classname = PR_SetEngineString(Hunk_Strdup(names[0], "tag"));
    entity->target = PR_SetEngineString(Hunk_Strdup(names[1], "tag"));
    entity->targetname = PR_SetEngineString(Hunk_Strdup(names[2], "tag"));
    PR_SwitchQCVM(NULL);
}

static void add_particle(const char *step)
{
    int color;
    particle_t particle = {.type = pt_static, .die = cl.time + 1e6};
    if (sscanf(step, "%f %f %f %d", &particle.org[0], &particle.org[1], &particle.org[2], &color) != 4)
        Sys_Error("bad step: %s", step);
    particle.color = color;
    particles[r_numactiveparticles++] = particle;
}

static void adopt(const char *step)
{
    unsigned slot;
    int player, colors;
    if (sscanf(step, "%u %d %d", &slot, &player, &colors) != 3 || slot >= PLACED || player < 1 || player > svs.maxclients)
        Sys_Error("bad step: %s", step);
    PR_SwitchQCVM(&sv.qcvm);
    placed[slot] = EDICT_NUM(player);
    placed[slot]->v.colormap = player;
    PR_SwitchQCVM(NULL);
    MSG_WriteByte(&sv.reliable_datagram, svc_updatecolors);
    MSG_WriteByte(&sv.reliable_datagram, player - 1);
    MSG_WriteByte(&sv.reliable_datagram, colors);
    run(SETTLE);
}

static void hold(const char *step)
{
    char model[MAX_QPATH];
    int frame;
    float alpha = 0;
    if (sscanf(step, "%63s %d %f", model, &frame, &alpha) < 2)
        Sys_Error("bad step: %s", step);
    PR_SwitchQCVM(&sv.qcvm);
    edict_t *player = svs.clients->edict;
    player->v.weaponmodel = PR_SetEngineString(sv.model_precache[find_model(model)]);
    player->v.weaponframe = frame;
    GetEdictFieldValueByName(player, "alpha")->_float = alpha;
    PR_SwitchQCVM(NULL);
    run(SETTLE);
}

static void fire(int frame)
{
    svs.clients->edict->v.weaponframe = frame;
    for (int i = 0; i < SETTLE && cl.stats[STAT_WEAPONFRAME] != frame; ++i)
        run(1);
}

static void fetch(void) { Mod_ForName(Cmd_Argv(1), true); }

static void inspect(FILE *json, const char *name)
{
    qmodel_t *model = Mod_ForName(name, false);
    if (!model || model->type != mod_alias)
        Sys_Error("missing model: %s", name);
    aliashdr_t *header = Mod_Extradata(model);
    fprintf(json, ",\"kind\":%d,\"flags\":%d,\"frames\":%d,\"path\":%u,\"mins\":[%.9g,%.9g,%.9g],\"maxs\":[%.9g,%.9g,%.9g],"
        "\"buffers\":[%u,%u],\"poses\":[", header->poseverttype, model->flags, model->numframes, model->path_id, model->mins[0],
        model->mins[1], model->mins[2], model->maxs[0], model->maxs[1], model->maxs[2], model->meshvbo, model->meshindexesvbo);
    for (int i = 0; i < header->numframes; ++i)
        fprintf(json, "%s[%d,%d,%.9g]", i ? "," : "", header->frames[i].firstpose, header->frames[i].numposes, header->frames[i].interval);
    fprintf(json, "],\"surfaces\":[");
    for (aliashdr_t *surface = header; surface; surface = Mod_NextSurface(surface)) {
        fprintf(json, "%s{\"poses\":%d,\"verts\":%d,\"indices\":%d,\"skins\":[", surface == header ? "" : ",", surface->numposes,
            surface->numverts_vbo, surface->numindexes);
        for (int i = 0; i < surface->numskins * 4; ++i) {
            const gltexture_t *image = surface->gltextures[i / 4][i % 4], *glow = surface->fbtextures[i / 4][i % 4];
            fprintf(json, "%s[\"%s\",\"%s\"]", i ? "," : "", image ? image->name : "", glow ? glow->name : "");
        }
        fprintf(json, "]}");
    }
    fprintf(json, "]");
}

static qboolean inspect_bones(FILE *json, const char *step)
{
    char name[MAX_QPATH], path[MAX_QPATH];
    if (sscanf(step, "%63s %63s", name, path) != 2)
        Sys_Error("bad step: %s", step);
    inspect(json, path);
    qmodel_t *model = Mod_ForName(path, false);
    aliashdr_t *header = Mod_Extradata(model);
    fprintf(json, ",\"bones\":%d,\"places\":%d,\"layouts\":[", header->numbones, (int)header->vboposeofs);
    for (aliashdr_t *surface = header; surface; surface = Mod_NextSurface(surface))
        fprintf(json, "%s[%d,%d,%d]", surface == header ? "" : ",", surface->numinfluences, (int)surface->vbovertofs, (int)surface->eboofs);
    fprintf(json, "]");
    write_resource(name, "vertices", model->meshvbo);
    write_resource(name, "indices", model->meshindexesvbo);
    return header->poseverttype != PV_IQM || write_skin(name, model, header);
}

static void spawn_static(int model, const vec3_t origin)
{
    MSG_WriteByte(&sv.reliable_datagram, svc_spawnstatic);
    MSG_WriteByte(&sv.reliable_datagram, model);
    MSG_WriteByte(&sv.reliable_datagram, 0);
    MSG_WriteByte(&sv.reliable_datagram, 0);
    MSG_WriteByte(&sv.reliable_datagram, 0);
    for (int axis = 0; axis < 3; ++axis) {
        MSG_WriteCoord(&sv.reliable_datagram, origin[axis], sv.protocolflags);
        MSG_WriteAngle(&sv.reliable_datagram, 0, sv.protocolflags);
    }
}

static void crowd(int count)
{
    for (int i = 1; i <= count; ++i) {
        spawn_static(find_model(va("*%d", i)), vec3_origin);
        if (i % 16 == 0)
            run(1);
    }
    run(SETTLE);
}

static void stand(const char *step)
{
    char model[MAX_QPATH];
    vec3_t origin;
    if (sscanf(step, "%63s %f %f %f", model, &origin[0], &origin[1], &origin[2]) != 4)
        Sys_Error("bad step: %s", step);
    spawn_static(find_model(model), origin);
    run(SETTLE);
}

void write_resource(const char *name, const char *what, uint32_t handle)
{
    size_t size = 0;
    const void *data = handle ? contents(handle, &size) : "";
    COM_WriteFile(va("%s.%s", name, what), data, size);
}

static void describe(FILE *json)
{
    fprintf(json, ",\"models\":{");
    for (int i = 1; i < MAX_MODELS && cl.model_precache[i]; ++i) {
        const qmodel_t *model = cl.model_precache[i];
        fprintf(json, "%s\"%s\":{\"first\":%d,\"commands\":[", i > 1 ? "," : "", model->name, model->firstcmd);
        for (int j = 0; model->type == mod_brush && j < model->texofs[TEXTYPE_COUNT]; ++j) {
            const texture_t *texture = model->textures[model->usedtextures[j]];
            fprintf(json, "%s[\"%s\",%u,%u]", j ? "," : "", texture->name,
                texture->gltexture ? texture->gltexture->handle % IW_RESOURCES : 0,
                texture->fullbright ? texture->fullbright->handle % IW_RESOURCES : 0);
        }
        fprintf(json, "]}");
    }
    fprintf(json, "}");
}

static qboolean dump(FILE *json, const char *name)
{
    size_t size = (size_t)lightmap_width * lightmap_height * 4;
    byte *atlas = malloc(size);
    qboolean ok = IW_ReadTexture(lightmap_texture->handle, 0, 0, atlas);
    COM_WriteFile(va("%s.atlas", name), atlas, size);
    free(atlas);
    write_resource(name, "vertices", gl_bmodel_vbo);
    write_resource(name, "indices", gl_bmodel_ibo);
    write_resource(name, "commands", gl_bmodel_indirect_buffer);
    write_resource(name, "surfaces", gl_bmodel_surf_buffer);
    write_resource(name, "marks", gl_bmodel_marksurf_buffer);
    fprintf(json, ",\"atlas\":[%d,%d,%d]", lightmap_width, lightmap_height, lightmap_count);
    describe(json);
    return ok;
}

static void report_view(FILE *json)
{
    const refdef_t *view = &r_refdef;
    fprintf(json, ",\"origin\":[%.9g,%.9g,%.9g],\"angles\":[%g,%g,%g],\"fov\":[%.9g,%.9g],\"rect\":[%d,%d,%d,%d],\"size\":[%d,%d]",
        view->vieworg[0], view->vieworg[1], view->vieworg[2], view->viewangles[0], view->viewangles[1],
        view->viewangles[2], view->fov_x, view->fov_y, view->vrect.x, view->vrect.y, view->vrect.width,
        view->vrect.height, vid.width, vid.height);
    const gpulightbuffer_t *frame = &r_lightbuffer;
    fprintf(json, ",\"clock\":%.9g,\"fog\":[%.9g,%.9g,%.9g,%.9g],\"skyfog\":%.9g,\"wind\":[%.9g,%.9g,%.9g,%.9g]", frame->time,
        frame->fogdata[0], frame->fogdata[1], frame->fogdata[2], frame->fogdata[3], frame->skyfogdata[3], frame->winddir[0],
        frame->winddir[1], frame->winddir[2], frame->windphase);
    fprintf(json, ",\"alphas\":[%.9g,%.9g,%.9g,%.9g],\"sky\":\"%s\",\"cubemap\":%d", map_wateralpha, map_lavaalpha,
        map_slimealpha, map_telealpha, skybox ? skybox->name : "", skybox && skybox->cubemap);
}

static dlight_t *light(const char *step)
{
    int key;
    vec3_t origin, color;
    float radius, minlight, life, decay;
    if (sscanf(step, "%d %f %f %f %f %f %f %f %f %f %f", &key, &origin[0], &origin[1], &origin[2], &radius, &color[0],
            &color[1], &color[2], &minlight, &life, &decay) != 11)
        Sys_Error("bad step: %s", step);
    dlight_t *dl = CL_AllocDlight(key);
    VectorCopy(origin, dl->origin);
    VectorCopy(color, dl->color);
    dl->radius = radius;
    dl->minlight = minlight;
    dl->die = cl.time + life;
    dl->decay = decay;
    return dl;
}

static void set_style(const char *step)
{
    int style = atoi(step);
    const char *map = strchr(step, ' ');
    MSG_WriteByte(&sv.reliable_datagram, svc_lightstyle);
    MSG_WriteByte(&sv.reliable_datagram, style);
    MSG_WriteString(&sv.reliable_datagram, map ? map + 1 : "");
    run(1);
}

static void report_lights(FILE *json)
{
    fprintf(json, ",\"styles\":[%.9g", r_lightbuffer.lightstyles[0]);
    for (int i = 1; i < IW_STYLES; ++i)
        fprintf(json, ",%.9g", r_lightbuffer.lightstyles[i]);
    fprintf(json, "],\"lights\":[");
    for (unsigned i = 0; i < r_lightbuffer.numlights; ++i) {
        const gpulight_t *l = &r_lightbuffer.lights[i];
        fprintf(json, "%s[%.9g,%.9g,%.9g,%.9g,%.9g,%.9g,%.9g,%.9g,%.9g,%.9g,%.9g,%.9g]", i ? "," : "", l->pos[0], l->pos[1], l->pos[2],
            l->radius, l->color[0], l->color[1], l->color[2], l->minlight, l->cone[0], l->cone[1], l->cone[2], l->cone[3]);
    }
    fprintf(json, "],\"tiles\":[%.9g,%.9g,%.9g,%.9g],\"zlog\":[%.9g,%.9g]", r_lightbuffer.tiles[0], r_lightbuffer.tiles[1],
        r_lightbuffer.tiles[2], r_lightbuffer.tiles[3], r_lightbuffer.zlogscale, r_lightbuffer.zlogbias);
}

static qboolean write_clusters(const char *name, uint32_t handle)
{
    static uint32_t cells[CELLS];
    if (!read_clusters(handle, cells))
        return false;
    COM_WriteFile(va("%s.clusters", name), cells, sizeof(cells));
    return true;
}

static qboolean shoot_lights(FILE *json, const char *name)
{
    run(1);
    report(json);
    report_view(json);
    report_lights(json);
    write_resource(name, "indices", gl_bmodel_ibo);
    return capture(json, name) && (!r_lightbuffer.numlights || write_clusters(name, iw.clusters));
}

static qboolean burst(FILE *json, const char *step)
{
    char name[MAX_QPATH], frame[MAX_QPATH];
    uint32_t handles[IW_FRAMES];
    int used;
    vec3_t move;
    if (sscanf(step, "%63s %f %f %f %n", name, &move[0], &move[1], &move[2], &used) != 4)
        Sys_Error("bad step: %s", step);
    dlight_t *dl = light(step + used);
    fprintf(json, "\"frames\":[");
    for (int i = 0; i < IW_FRAMES; ++i) {
        run(1);
        handles[i] = iw.clusters;
        fprintf(json, "%s{\"time\":%.17g", i ? "," : "", cl.time);
        report_lights(json);
        fprintf(json, "}");
        if (i < IW_FRAMES - 1)
            VectorAdd(dl->origin, move, dl->origin);
    }
    fprintf(json, "],");
    report(json);
    report_view(json);
    report_lights(json);
    write_resource(name, "indices", gl_bmodel_ibo);
    for (int i = 0; i < IW_FRAMES; ++i) {
        q_snprintf(frame, sizeof(frame), "%s_%d", name, i);
        if (!write_clusters(frame, handles[i]))
            return false;
    }
    return capture(json, name) && write_clusters(name, iw.clusters);
}

static void tick(FILE *json, double time)
{
    double now = cl.time;
    cl.time = time;
    R_AnimateLight();
    cl.time = now;
    report(json);
    report_lights(json);
}

static void sample(FILE *json, const char *step)
{
    vec3_t point;
    lightcache_t cache = {0};
    if (sscanf(step, "%f %f %f", &point[0], &point[1], &point[2]) != 3)
        Sys_Error("bad step: %s", step);
    run(1);
    report(json);
    report_lights(json);
    fprintf(json, ",\"samples\":[");
    for (int i = 0; i < 2; ++i) {
        int level = R_LightPoint(point, 0, &cache);
        fprintf(json, "%s[%.9g,%.9g,%.9g,%d,%d]", i ? "," : "", lightcolor[0], lightcolor[1], lightcolor[2], level,
            cache.surfidx);
    }
    fprintf(json, "]");
}

static qboolean cull(FILE *json, const char *name)
{
    qboolean ok = true;
    run(1);
    report(json);
    report_view(json);
    describe(json);
    write_resource(name, "vertices", gl_bmodel_vbo);
    fprintf(json, ",\"paths\":[");
    for (int batching = 0; ok && batching < 2; ++batching) {
        const char *path = va("%s_%d", name, batching);
        char copy[MAX_QPATH];
        q_strlcpy(copy, path, sizeof(copy));
        if (!IW_SetBatching(batching))
            return false;
        run(1);
        fprintf(json, "%s{\"brushes\":%u,\"batched\":%u,\"encoded\":%u", batching ? "," : "",
            iw.brushes, iw.batched, iw.encoded);
        ok = capture(json, copy);
        write_resource(copy, "indices", gl_bmodel_ibo);
        write_resource(copy, "commands", gl_bmodel_indirect_buffer);
        fprintf(json, "}");
    }
    fprintf(json, "]");
    return IW_SetBatching(false) && ok;
}

static qboolean still(FILE *json, const char *step)
{
    char name[MAX_QPATH];
    double now = cl.time, time;
    if (sscanf(step, "%63s %lf", name, &time) != 2)
        Sys_Error("bad step: %s", step);
    cl.time = strchr(step, '+') ? now + time : time;
    if (!IW_BeginFrame(vid.width, vid.height))
        return false;
    R_RenderView();
    IW_EndFrame(false);
    fprintf(json, "\"drawn\":%.17g,", cl.time);
    cl.time = now;
    report(json);
    report_view(json);
    write_resource(name, "indices", gl_bmodel_ibo);
    return capture(json, name);
}

static void run_at(const char *step)
{
    int used;
    double now = cl.time, time;
    if (sscanf(step, "%lf %n", &time, &used) != 1)
        Sys_Error("bad step: %s", step);
    cl.time = time;
    Cmd_ExecuteString(step + used, src_command);
    cl.time = now;
}

static int compare_times(const void *a, const void *b)
{
    return (*(const double *)a > *(const double *)b) - (*(const double *)a < *(const double *)b);
}

static double median(double *times)
{
    qsort(times, SAMPLES, sizeof(*times), compare_times);
    return (times[SAMPLES / 2 - 1] + times[SAMPLES / 2]) * 500;
}

static qboolean bench(FILE *json)
{
    unsigned pipelines = iw.pipelines, samplers = iw.samplers, calls[2], batched[2], encoded[2], aliases = 0;
    double cpu[2][ROUNDS], gpu[2][ROUNDS];
    keep_depth(false);
    for (int turn = 0; turn < 2 * ROUNDS; ++turn) {
        double cpu_times[SAMPLES], gpu_times[SAMPLES];
        int batching = turn & 1;
        if (!IW_SetBatching(batching))
            return false;
        for (int i = -WARM; i < SAMPLES; ++i) {
            if (!IW_BeginFrame(vid.width, vid.height))
                return false;
            double start = Sys_DoubleTime(), last = gpu_time();
            R_RenderView();
            calls[batching] = iw.brushes;
            batched[batching] = iw.batched;
            encoded[batching] = iw.encoded;
            aliases = iw.models;
            IW_EndFrame(false);
            if (i >= 0) {
                cpu_times[i] = Sys_DoubleTime() - start;
                gpu_times[i] = last;
            }
        }
        cpu[batching][turn / 2] = median(cpu_times);
        gpu[batching][turn / 2] = median(gpu_times);
    }
    report(json);
    keep_depth(true);
    fprintf(json, ",\"width\":%d,\"height\":%d,\"calls\":%u,\"built\":%u,\"paths\":[", vid.width, vid.height, aliases,
        iw.pipelines - pipelines + iw.samplers - samplers);
    for (int batching = 0; batching < 2; ++batching) {
        fprintf(json, "%s{\"brushes\":%u,\"batched\":%u,\"encoded\":%u,\"cpu\":[", batching ? "," : "", calls[batching],
            batched[batching], encoded[batching]);
        for (int i = 0; i < ROUNDS; ++i)
            fprintf(json, "%s%.6f", i ? "," : "", cpu[batching][i]);
        fprintf(json, "],\"gpu\":[");
        for (int i = 0; i < ROUNDS; ++i)
            fprintf(json, "%s%.6f", i ? "," : "", gpu[batching][i]);
        fprintf(json, "]}");
    }
    fprintf(json, "]");
    return IW_SetBatching(false);
}

static qboolean shoot(FILE *json, const char *name, qboolean full)
{
    run(1);
    if (!spawned())
        return false;
    report(json);
    report_view(json);
    if (!capture(json, name))
        return false;
    if (full)
        return dump(json, name);
    write_resource(name, "indices", gl_bmodel_ibo);
    return true;
}

static qboolean post(FILE *json, const char *name)
{
    static byte table[IW_TABLE_SIZE * IW_TABLE_SIZE * IW_TABLE_SIZE + IW_PALETTE_SIZE * sizeof(unsigned)];
    run(1);
    report(json);
    report_view(json);
    fprintf(json, ",\"scale\":%d,\"composited\":%d,\"dither\":[%.9g,%.9g],\"built\":[%u,%u,%u,%u]", r_refdef.scale, iw.composited,
        r_lightbuffer.screendither, r_lightbuffer.texturedither, iw.pipelines, iw.samplers, iw.tables, iw.remaps);
    if (iw.palette) {
        if (!read_palette(iw.palette, table, table + sizeof(table) - IW_PALETTE_SIZE * sizeof(unsigned)))
            return false;
        COM_WriteFile(va("%s.palette", name), table, sizeof(table));
    }
    return capture(json, name);
}

static qboolean decode(FILE *json, const char *name)
{
    enum srcformat format;
    int width, height, mark = Hunk_LowMark();
    const byte *pixels = Image_LoadImage(name, &width, &height, &format);
    if (!pixels || format != SRC_RGBA)
        return false;
    fprintf(json, "\"size\":[%d,%d],", width, height);
    COM_WriteFile(va("%s.decoded", name), pixels, width * height * 4);
    Hunk_FreeToLowMark(mark);
    report(json);
    return true;
}

int main(int argc, char **argv)
{
    char step[256];
    if (!start(argc, argv))
        return 1;
    FILE *script = fopen("script.txt", "r"), *json = fopen("report.json", "w");
    if (!script || !json)
        return 1;
    prepare();
    Cmd_AddCommand("fetch", fetch);
    run(SETTLE);
    qboolean ok = true;
    for (int count = 0; ok && fgets(step, sizeof(step), script); ++count) {
        step[strcspn(step, "\n")] = 0;
        fprintf(json, "%s{", count ? ",\n" : "[");
        if (!strncmp(step, "map ", 4))
            load(step + 4);
        else if (!strncmp(step, "look ", 5))
            look(step + 5);
        else if (!strncmp(step, "place ", 6))
            place(step + 6);
        else if (!strncmp(step, "turn ", 5))
            turn(step + 5);
        else if (!strncmp(step, "glow ", 5))
            glow(step + 5);
        else if (!strcmp(step, "empty"))
            empty();
        else if (!strncmp(step, "tag ", 4))
            tag(step + 4);
        else if (!strncmp(step, "particle ", 9))
            add_particle(step + 9);
        else if (!strncmp(step, "adopt ", 6))
            adopt(step + 6);
        else if (!strncmp(step, "hold ", 5))
            hold(step + 5);
        else if (!strncmp(step, "fire ", 5))
            fire(atoi(step + 5));
        else if (!strncmp(step, "static ", 7))
            stand(step + 7);
        else if (!strncmp(step, "crowd ", 6))
            crowd(atoi(step + 6));
        else if (!strncmp(step, "light ", 6))
            light(step + 6);
        else if (!strncmp(step, "style ", 6))
            set_style(step + 6);
        else if (!strncmp(step, "batch ", 6))
            ok = IW_SetBatching(atoi(step + 6));
        else if (!strncmp(step, "wait ", 5))
            run(atoi(step + 5));
        else if (!strncmp(step, "at ", 3))
            run_at(step + 3);
        else if (strncmp(step, "lit ", 4) && strncmp(step, "still ", 6) && strncmp(step, "burst ", 6) && strncmp(step, "tick ", 5) &&
            strncmp(step, "sample ", 7) && strncmp(step, "inspect ", 8) && strncmp(step, "bones ", 6) && strncmp(step, "shot ", 5) && strncmp(step, "dump ", 5) && strncmp(step, "cull ", 5) &&
            strncmp(step, "post ", 5) && strncmp(step, "decode ", 7) && strncmp(step, "ask ", 4) &&
            strcmp(step, "bench")) {
            Cbuf_AddText(va("%s\n", step));
            run(SETTLE);
        }
        if (!strncmp(step, "shot ", 5) || !strncmp(step, "dump ", 5))
            ok = shoot(json, step + 5, *step == 'd');
        else if (!strncmp(step, "still ", 6))
            ok = still(json, step + 6);
        else if (!strncmp(step, "cull ", 5))
            ok = cull(json, step + 5);
        else if (!strncmp(step, "post ", 5))
            ok = post(json, step + 5);
        else if (!strncmp(step, "decode ", 7))
            ok = decode(json, step + 7);
        else if (!strcmp(step, "bench"))
            ok = bench(json);
        else if (!strncmp(step, "lit ", 4))
            ok = shoot_lights(json, step + 4);
        else if (!strncmp(step, "burst ", 6))
            ok = burst(json, step + 6);
        else if (!strncmp(step, "tick ", 5))
            tick(json, atof(step + 5));
        else if (!strncmp(step, "sample ", 7))
            sample(json, step + 7);
        else
            report(json);
        if (!strncmp(step, "inspect ", 8))
            inspect(json, step + 8);
        else if (!strncmp(step, "ask ", 4))
            ask(json, step + 4);
        else if (!strncmp(step, "bones ", 6))
            ok = inspect_bones(json, step + 6);
        fprintf(json, "}");
    }
    fprintf(json, "]\n");
    fclose(json);
    fclose(script);
    finish();
    printf("world steps finished live=%u errors=%u\n", iw.live, iw.errors);
    return !ok || !IW_Finish() || parms.errstate;
}
