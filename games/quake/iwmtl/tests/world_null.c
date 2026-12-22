#include "world.h"
#include "../null.h"

typedef struct {
    null_call call;
    iw_instance instance;
} brush_draw;

typedef struct {
    null_model_call call;
    gpu_mesh mesh;
    iw_model_call range;
    iw_model instance;
    size_t before;
} model_draw;

static brush_draw *draws;
static model_draw *meshes;
static vec3_t *bones;
static unsigned faces[6];
static size_t before_skybox;

static void clear(void)
{
    VEC_CLEAR(draws);
    VEC_CLEAR(meshes);
    VEC_CLEAR(bones);
    memset(faces, 0, sizeof(faces));
}

static void add_skybox(const gpu_skin skins[6])
{
    before_skybox = VEC_SIZE(draws);
    for (int i = 0; i < 6; ++i)
        faces[i] = skins[i].image;
}

static void write_image(FILE *json, const char *name, unsigned image)
{
    int width, height;
    Null_Size(image, &width, &height);
    fprintf(json, ",\"%u\":[%d,%d]", image, width, height);
    write_resource(name, va("texture%u", image), image);
}

static void add(const null_call *call)
{
    brush_draw draw = {*call, *call->instance};
    VEC_PUSH(draws, draw);
}

static void add_model(const null_model_call *call)
{
    model_draw draw = {*call, *call->mesh, *call->mesh->call, *call->instance, VEC_SIZE(draws)};
    VEC_PUSH(meshes, draw);
}

static void add_skeletons(const vec3_t *points, unsigned count)
{
    Vec_Append((void **)&bones, sizeof(*bones), points, count);
}

void prepare(void)
{
    null_model = add_model;
    null_skeletons = add_skeletons;
    null_draw = clear;
    null_brush = add;
    null_skybox = add_skybox;
}

const void *contents(uint32_t handle, size_t *size) { return Null_Contents(handle, size); }
qboolean read_clusters(uint32_t handle, void *cells)
{
    size_t size;
    const void *data = Null_Contents(handle, &size);
    memcpy(cells, data, size);
    return true;
}
qboolean write_skin(const char *name, const qmodel_t *model, const aliashdr_t *header) { return true; }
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
        fprintf(json, "%s[%u,%u,%u,%u,%u,%d,%.9g,%.9g", i ? "," : "", call->image, call->glow, call->command, call->first, call->count,
            call->pass, call->alpha, draws[i].instance.bias);
        for (int j = 0; j < 12; ++j)
            fprintf(json, ",%.9g", draws[i].instance.world[j]);
        fprintf(json, "]");
    }
    fprintf(json, "],\"meshes\":[");
    for (size_t i = 0; i < VEC_SIZE(meshes); ++i) {
        const model_draw *draw = &meshes[i];
        const iw_model *model = &draw->instance;
        fprintf(json, "%s[%zu,%u,%d,%d,%d,%u,%u,%u,%u,%u,%u,%u,%u", i ? "," : "", draw->before, draw->call.pass, draw->call.weapon,
            draw->range.format, draw->range.cutout, draw->mesh.image, draw->range.glow ? draw->mesh.glow : 0, draw->mesh.vertices,
            draw->mesh.indices, draw->range.poses, draw->range.verts, draw->range.first, draw->range.count);
        for (size_t j = 0; j < offsetof(iw_model, poses) / sizeof(float); ++j)
            fprintf(json, ",%.9g", ((const float *)model)[j]);
        fprintf(json, ",%u,%u,%.9g,%u]", model->poses[0], model->poses[1], model->limit, model->bind);
        write_resource(name, va("mesh%u", draw->mesh.vertices), draw->mesh.vertices);
        write_resource(name, va("mesh%u", draw->mesh.indices), draw->mesh.indices);
    }
    fprintf(json, "],\"bones\":[");
    for (size_t i = 0; i < VEC_SIZE(bones); ++i)
        fprintf(json, "%s[%.9g,%.9g,%.9g]", i ? "," : "", bones[i][0], bones[i][1], bones[i][2]);
    fprintf(json, "],\"skybox\":[%u,%u,%u,%u,%u,%u],\"before\":%zu,\"sizes\":{\"0\":[0,0]", faces[0], faces[1], faces[2], faces[3], faces[4],
        faces[5], before_skybox);
    for (size_t i = 0; i < VEC_SIZE(draws); ++i) {
        write_image(json, name, draws[i].call.image);
        if (draws[i].call.glow)
            write_image(json, name, draws[i].call.glow);
    }
    for (size_t i = 0; i < VEC_SIZE(meshes); ++i) {
        write_image(json, name, meshes[i].mesh.image);
        if (meshes[i].range.glow)
            write_image(json, name, meshes[i].mesh.glow);
    }
    for (int i = 0; i < 6 && faces[i]; ++i)
        write_image(json, name, faces[i]);
    fprintf(json, "}");
    return true;
}
