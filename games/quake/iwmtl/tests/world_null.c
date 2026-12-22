#include "world.h"
#include "../null.h"

typedef struct {
    null_call call;
    iw_instance instance;
} brush_draw;

static brush_draw *draws;

static void clear(void) { VEC_CLEAR(draws); }

static void add(const null_call *call)
{
    brush_draw draw = {*call, *call->instance};
    VEC_PUSH(draws, draw);
}

void prepare(void)
{
    null_draw = clear;
    null_brush = add;
}

const void *contents(uint32_t handle, size_t *size) { return Null_Contents(handle, size); }
qboolean read_clusters(uint32_t handle, void *cells)
{
    size_t size;
    const void *data = Null_Contents(handle, &size);
    memcpy(cells, data, size);
    return true;
}
double gpu_time(void) { return 0; }
void keep_depth(qboolean keep) {}

qboolean capture(FILE *json, const char *name)
{
    fprintf(json, ",\"viewproj\":[%.9g", r_matviewproj[0]);
    for (int i = 1; i < 16; ++i)
        fprintf(json, ",%.9g", r_matviewproj[i]);
    fprintf(json, "],\"draws\":[");
    for (size_t i = 0; i < VEC_SIZE(draws); ++i) {
        const null_call *call = &draws[i].call;
        fprintf(json, "%s[%u,%u,%u,%u,%u,%d,%.9g", i ? "," : "", call->image, call->glow, call->command, call->first, call->count,
            call->cutout, draws[i].instance.bias);
        for (int j = 0; j < 12; ++j)
            fprintf(json, ",%.9g", draws[i].instance.world[j]);
        fprintf(json, "]");
        write_resource(name, va("texture%u", call->image), call->image);
        if (call->glow)
            write_resource(name, va("texture%u", call->glow), call->glow);
    }
    fprintf(json, "]");
    return true;
}
