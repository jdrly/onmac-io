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
} model_draw;

typedef struct {
    unsigned image, first, count;
    float size;
    qboolean decal;
} effect_draw;

typedef struct {
    const char *kind;
    size_t index;
    null_state state;
} operation;

static brush_draw *draws;
static model_draw *meshes;
static effect_draw *sprites, *batches;
static iw_corner *corners;
static iw_point *points;
static operation *order;
static unsigned faces[6];

static void clear(void)
{
    VEC_CLEAR(draws);
    VEC_CLEAR(meshes);
    VEC_CLEAR(sprites);
    VEC_CLEAR(batches);
    VEC_CLEAR(corners);
    VEC_CLEAR(points);
    VEC_CLEAR(order);
    memset(faces, 0, sizeof(faces));
}

static void note(const char *kind, size_t index)
{
    operation next = {kind, index, null_bound};
    VEC_PUSH(order, next);
}

static void add_step(null_step step)
{
    static const char *const names[] = {[NULL_WEAPON] = "weapon", [NULL_VEILS] = "veils", [NULL_RESOLVE] = "resolve"};
    note(names[step], 0);
}

static void add_skybox(const gpu_skin skins[6])
{
    note("skybox", 0);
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
    note("brush", VEC_SIZE(draws));
    VEC_PUSH(draws, draw);
}

static void add_model(const null_model_call *call)
{
    model_draw draw = {*call, *call->mesh, *call->mesh->call, *call->instance};
    note("model", VEC_SIZE(meshes));
    VEC_PUSH(meshes, draw);
}

static void add_sprites(const null_sprite_call *call)
{
    effect_draw draw = {.image = call->image, .first = VEC_SIZE(corners), .count = call->count * 4, .decal = call->decal};
    note("sprites", VEC_SIZE(sprites));
    VEC_PUSH(sprites, draw);
    Vec_Append((void **)&corners, sizeof(*corners), call->corners, draw.count);
}

static void add_points(const null_point_call *call)
{
    effect_draw draw = {.first = VEC_SIZE(points), .count = call->count, .size = call->size};
    note(call->size ? "particles" : "lines", VEC_SIZE(batches));
    VEC_PUSH(batches, draw);
    Vec_Append((void **)&points, sizeof(*points), call->points, call->count);
}

void prepare(void)
{
    null_model = add_model;
    null_sprites = add_sprites;
    null_points = add_points;
    null_mark = add_step;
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
qboolean read_palette(uint32_t handle, void *table, void *colors)
{
    size_t size;
    const byte *data = Null_Contents(handle, &size), *remapped = data + size - IW_PALETTE_SIZE * sizeof(unsigned);
    memcpy(table, data, remapped - data);
    memcpy(colors, remapped, IW_PALETTE_SIZE * sizeof(unsigned));
    return true;
}

qboolean IW_ReadRGB(byte *rgb, int width, int height)
{
    for (int y = height; y--;)
        for (int x = 0; x < width; ++x, rgb += 3) {
            rgb[0] = x * 255 / (width - 1);
            rgb[1] = y * 255 / (height - 1);
            rgb[2] = 64;
        }
    return !iw.in_frame;
}

qboolean write_skin(const char *name, const qmodel_t *model, const aliashdr_t *header) { return true; }
double gpu_time(void) { return 0; }
void keep_depth(qboolean keep) {}

static void write_effects(FILE *json)
{
    fprintf(json, "],\"sprites\":[");
    for (size_t i = 0; i < VEC_SIZE(sprites); ++i) {
        fprintf(json, "%s[%u,%d,[", i ? "," : "", sprites[i].image, sprites[i].decal);
        for (unsigned j = 0; j < sprites[i].count; ++j) {
            const iw_corner *corner = &corners[sprites[i].first + j];
            fprintf(json, "%s[%.9g,%.9g,%.9g,%.9g,%.9g]", j ? "," : "", corner->pos[0], corner->pos[1], corner->pos[2], corner->uv[0],
                corner->uv[1]);
        }
        fprintf(json, "]]");
    }
    fprintf(json, "],\"points\":[");
    for (size_t i = 0; i < VEC_SIZE(batches); ++i) {
        fprintf(json, "%s[%.9g,[", i ? "," : "", batches[i].size);
        for (unsigned j = 0; j < batches[i].count; ++j) {
            const iw_point *point = &points[batches[i].first + j];
            fprintf(json, "%s[%.9g,%.9g,%.9g,%d,%d,%d,%d]", j ? "," : "", point->pos[0], point->pos[1], point->pos[2], point->color[0],
                point->color[1], point->color[2], point->color[3]);
        }
        fprintf(json, "]]");
    }
    fprintf(json, "],\"order\":[");
    for (size_t i = 0; i < VEC_SIZE(order); ++i) {
        const null_state *state = &order[i].state;
        const iw_depth_rule *rule = &iw_depth_rules[state->depth];
        fprintf(json, "%s[\"%s\",%zu,%d,[%d,%d,%d],[%d,%d,%d,%d,%d]]", i ? "," : "", order[i].kind, order[i].index, state->layout,
            IW_Mixing(state->pipeline, state->layout, IW_COLOR_TARGET), IW_Mixing(state->pipeline, state->layout, IW_ACCUM_TARGET),
            IW_Mixing(state->pipeline, state->layout, IW_REVEAL_TARGET), rule->test, rule->write, rule->equal, rule->set, rule->clear);
    }
}

static void write_frame(FILE *json)
{
    static const char *const views[] = {"scale", "warp"}, *const outputs[] = {"plain", "graded", "palette", "dithered"};
    const null_frame *last = &null_last;
    const float *blend = last->lens.blend, *shift = last->output.grade.blend;
    fprintf(json, ",\"frame\":{\"passes\":%u,\"drawn\":\"%s\",\"blended\":%u,\"view\":[%d,%d,%d,%d],\"rect\":[%d,%d,%d,%d],"
        "\"lens\":[%.9g,%.9g,%.9g,%.9g],\"blend\":[%.9g,%.9g,%.9g,%.9g],\"output\":\"%s\",\"grade\":[%.9g,%.9g,%.9g,%.9g],"
        "\"shift\":[%.9g,%.9g,%.9g,%.9g],\"original\":%d}", last->passes,
        !last->drawn ? "" : last->drawn == IW_VIEW_BLEND ? "blend" : views[last->drawn - IW_VIEW_SCALE], last->blended, last->view.x,
        last->view.y, last->view.width, last->view.height, last->rect.x, last->rect.y, last->rect.width, last->rect.height,
        last->lens.warp, last->lens.aspect, last->lens.time, last->lens.smooth, blend[0], blend[1], blend[2], blend[3],
        outputs[last->output.pipeline - IW_PRESENT], last->output.grade.gamma, last->output.grade.contrast, last->output.grade.dither,
        last->output.grade.scale, shift[0], shift[1], shift[2], shift[3], last->output.colors != NULL);
}

qboolean capture(FILE *json, const char *name)
{
    if (null_last.output.pipeline)
        write_frame(json);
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
        fprintf(json, "%s[%u,%d,%d,%d,%u,%u,%u,%u,%u,%u,%u,%u", i ? "," : "", draw->call.pass, draw->call.weapon,
            draw->range.format, draw->range.cutout, draw->mesh.image, draw->range.glow ? draw->mesh.glow : 0, draw->mesh.vertices,
            draw->mesh.indices, draw->range.poses, draw->range.verts, draw->range.first, draw->range.count);
        for (size_t j = 0; j < offsetof(iw_model, poses) / sizeof(float); ++j)
            fprintf(json, ",%.9g", ((const float *)model)[j]);
        fprintf(json, ",%u,%u,%.9g,%u]", model->poses[0], model->poses[1], model->limit, model->bind);
        write_resource(name, va("mesh%u", draw->mesh.vertices), draw->mesh.vertices);
        write_resource(name, va("mesh%u", draw->mesh.indices), draw->mesh.indices);
    }
    write_effects(json);
    fprintf(json, "],\"skybox\":[%u,%u,%u,%u,%u,%u],\"sizes\":{\"0\":[0,0]", faces[0], faces[1], faces[2], faces[3], faces[4], faces[5]);
    for (size_t i = 0; i < VEC_SIZE(sprites); ++i)
        write_image(json, name, sprites[i].image);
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
