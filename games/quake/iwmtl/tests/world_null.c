#include "world.h"
#include "../null.h"

typedef struct {
    unsigned texture, first, count;
    qboolean cutout;
    iw_instance instance;
} brush_draw;

static brush_draw *draws;

static void clear(void) { VEC_CLEAR(draws); }

static void add(unsigned texture, unsigned first, unsigned count, qboolean cutout, const iw_instance *instance)
{
    brush_draw draw = {texture, first, count, cutout, *instance};
    VEC_PUSH(draws, draw);
}

void prepare(void)
{
    null_draw = clear;
    null_brush = add;
}

static void write_resource(const char *name, const char *what, uint32_t handle)
{
    size_t size;
    const void *data = Null_Contents(handle, &size);
    COM_WriteFile(va("%s.%s", name, what), data, size);
}

qboolean capture(FILE *json, const char *name)
{
    fprintf(json, ",\"viewproj\":[%.9g", r_matviewproj[0]);
    for (int i = 1; i < 16; ++i)
        fprintf(json, ",%.9g", r_matviewproj[i]);
    fprintf(json, "],\"draws\":[");
    for (size_t i = 0; i < VEC_SIZE(draws); ++i) {
        const brush_draw *brush = &draws[i];
        fprintf(json, "%s[%u,%u,%u,%d,%.9g", i ? "," : "", brush->texture, brush->first, brush->count, brush->cutout,
            brush->instance.bias);
        for (int j = 0; j < 12; ++j)
            fprintf(json, ",%.9g", brush->instance.world[j]);
        fprintf(json, "]");
        write_resource(name, va("texture%u", brush->texture), brush->texture);
    }
    fprintf(json, "]");
    return true;
}

void dump(FILE *json, const char *name)
{
    write_resource(name, "vertices", gl_bmodel_vbo);
    write_resource(name, "indices", gl_bmodel_ibo);
    write_resource(name, "commands", gl_bmodel_indirect_buffer);
    write_resource(name, "surfaces", gl_bmodel_surf_buffer);
    write_resource(name, "marks", gl_bmodel_marksurf_buffer);
    write_resource(name, "atlas", lightmap_texture->handle);
    fprintf(json, ",\"atlas\":[%d,%d,%d],\"models\":{", lightmap_width, lightmap_height, lightmap_count);
    for (int i = 1; i < MAX_MODELS && cl.model_precache[i]; ++i) {
        const qmodel_t *model = cl.model_precache[i];
        fprintf(json, "%s\"%s\":{\"first\":%d,\"commands\":[", i > 1 ? "," : "", model->name, model->firstcmd);
        for (int j = 0; model->type == mod_brush && j < model->texofs[TEXTYPE_COUNT]; ++j) {
            const texture_t *texture = model->textures[model->usedtextures[j]];
            fprintf(json, "%s\"%s\"", j ? "," : "", texture->name);
        }
        fprintf(json, "]}");
    }
    fprintf(json, "}");
}
