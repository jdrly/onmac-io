#include "start.h"
#include "world.h"

enum { SETTLE = 8, SPAWN = 100, PLACED = 8 };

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
    fprintf(json, "\"live\":%u,\"errors\":%u,\"brushes\":%u,\"triangles\":%u,\"statics\":%d,\"efrags\":%d,\"spawned\":%d",
        iw.live, iw.errors, iw.brushes, iw.triangles, cl.num_statics, (int)VEC_SIZE(cl_efrags), spawned());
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
    int frame;
    char model[MAX_QPATH];
    vec3_t origin, turn;
    if (sscanf(step, "%u %63s %d %f %f %f %f %f %f", &slot, model, &frame, &origin[0], &origin[1], &origin[2],
            &turn[0], &turn[1], &turn[2]) != 9 || slot >= PLACED)
        Sys_Error("bad step: %s", step);
    PR_SwitchQCVM(&sv.qcvm);
    edict_t *entity = placed[slot] ? placed[slot] : ED_Alloc();
    int index = find_model(model);
    placed[slot] = entity;
    entity->v.model = PR_SetEngineString(sv.model_precache[index]);
    entity->v.modelindex = index;
    entity->v.frame = frame;
    VectorCopy(sv.models[index]->mins, entity->v.mins);
    VectorCopy(sv.models[index]->maxs, entity->v.maxs);
    VectorCopy(origin, entity->v.origin);
    VectorCopy(turn, entity->v.angles);
    SV_LinkEdict(entity, false);
    PR_SwitchQCVM(NULL);
    run(SETTLE);
}

static void stand(const char *step)
{
    char model[MAX_QPATH];
    vec3_t origin;
    if (sscanf(step, "%63s %f %f %f", model, &origin[0], &origin[1], &origin[2]) != 4)
        Sys_Error("bad step: %s", step);
    MSG_WriteByte(&sv.reliable_datagram, svc_spawnstatic);
    MSG_WriteByte(&sv.reliable_datagram, find_model(model));
    MSG_WriteByte(&sv.reliable_datagram, 0);
    MSG_WriteByte(&sv.reliable_datagram, 0);
    MSG_WriteByte(&sv.reliable_datagram, 0);
    for (int axis = 0; axis < 3; ++axis) {
        MSG_WriteCoord(&sv.reliable_datagram, origin[axis], sv.protocolflags);
        MSG_WriteAngle(&sv.reliable_datagram, 0, sv.protocolflags);
    }
    run(SETTLE);
}

static qboolean shoot(FILE *json, const char *name, qboolean full)
{
    const refdef_t *view = &r_refdef;
    run(1);
    if (!spawned())
        return false;
    report(json);
    fprintf(json, ",\"origin\":[%.9g,%.9g,%.9g],\"angles\":[%g,%g,%g],\"fov\":[%.9g,%.9g],\"rect\":[%d,%d,%d,%d],\"size\":[%d,%d]",
        view->vieworg[0], view->vieworg[1], view->vieworg[2], view->viewangles[0], view->viewangles[1],
        view->viewangles[2], view->fov_x, view->fov_y, view->vrect.x, view->vrect.y, view->vrect.width,
        view->vrect.height, vid.width, vid.height);
    if (full)
        dump(json, name);
    return capture(json, name);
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
        else if (!strncmp(step, "static ", 7))
            stand(step + 7);
        else if (strncmp(step, "shot ", 5) && strncmp(step, "dump ", 5)) {
            Cbuf_AddText(va("%s\n", step));
            run(SETTLE);
        }
        if (!strncmp(step, "shot ", 5) || !strncmp(step, "dump ", 5))
            ok = shoot(json, step + 5, *step == 'd');
        else
            report(json);
        fprintf(json, "}");
    }
    fprintf(json, "]\n");
    fclose(json);
    fclose(script);
    finish();
    printf("world steps finished live=%u errors=%u\n", iw.live, iw.errors);
    return !ok || !IW_Finish() || parms.errstate;
}
