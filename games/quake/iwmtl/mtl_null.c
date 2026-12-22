#include "null.h"
#include <tgmath.h>
#include "palette.h"

enum { OPEN = 1 << IW_FRAMES, DRAWS = 4096, CELLS = IW_TABLE_SIZE * IW_TABLE_SIZE * IW_TABLE_SIZE };

_Static_assert((int)SOFTEMU_METRIC_NAIVE == IW_NAIVE && (int)SOFTEMU_METRIC_RIEMERSMA == IW_RIEMERSMA && (int)SOFTEMU_METRIC_OKLAB == IW_OKLAB,
    "softemu_metric_t must match palette.h");

typedef struct {
    unsigned stream, hash;
    size_t offset, size;
} draw;

static struct {
    iw_resource type;
    int width, height, levels;
    size_t size;
    byte *data;
    unsigned busy;
} objects[IW_RESOURCES];
static struct {
    unsigned count;
    qboolean busy;
    draw draws[DRAWS];
} open, pending[IW_FRAMES];
static unsigned attached;
static qboolean samplers[IW_SAMPLERS];
qboolean null_drawable = true;
unsigned null_sampler;
void (*null_draw)(void);
void (*null_brush)(const null_call *call);
void (*null_skybox)(const gpu_skin faces[6]);
void (*null_model)(const null_model_call *call);
void (*null_sprites)(const null_sprite_call *call);
void (*null_points)(const null_point_call *call);
void (*null_quads)(const null_quad_call *call);
void (*null_mark)(null_step step);
null_state null_bound;
unsigned null_samples, null_unsupported, null_look;
null_frame null_last;
static iw_layout layout;
static qboolean viewing, passing, armed, lit, resolved;
static const iw_model *models;
static unsigned model_count;

static void expect(qboolean condition)
{
    if (!condition)
        ++iw.errors;
}

Uint32 IW_WindowFlags(void) { return 0; }
void IW_SetVSync(qboolean enabled) {}
void GPU_Init(SDL_Window *window) {}

void GPU_Shutdown(void)
{
    for (unsigned slot = 0; slot < IW_FRAMES; ++slot)
        expect(!pending[slot].busy);
    memset(samplers, 0, sizeof(samplers));
}

qboolean GPU_CanSample(unsigned samples) { return samples <= IW_MAX_SAMPLES && samples != null_unsupported; }

void GPU_BuildPipelines(unsigned samples, unsigned look)
{
    expect(!open.busy && GPU_CanSample(samples) && (look >> IW_LOOK_WORLD & IW_LOOK_BITS) < 3 && look >> IW_LOOK_AFFINE < 2);
    null_samples = samples;
    null_look = look;
}

static void bind(iw_pipeline which, iw_depth depth)
{
    null_bound = (null_state){which, layout, depth};
    expect(passing && null_samples && IW_HasLayout(which, null_bound.layout));
}

static void create(unsigned index, iw_resource type, size_t size)
{
    expect(!objects[index].type && !objects[index].busy);
    objects[index].type = type;
    objects[index].size = size;
    objects[index].data = size ? calloc(1, size) : NULL;
}

qboolean GPU_CreateTarget(unsigned index, int width, int height)
{
    expect(width > 0 && height > 0);
    create(index, IW_COLOR, 0);
    objects[index].width = width;
    objects[index].height = height;
    return true;
}

void *GPU_CreateBuffer(unsigned index, iw_resource type, size_t size, const void *data)
{
    create(index, type, size);
    if (data)
        memcpy(objects[index].data, data, size);
    return objects[index].data;
}

static size_t level_size(unsigned index, int level)
{
    return (size_t)q_max(objects[index].width >> level, 1) * q_max(objects[index].height >> level, 1) * 4;
}

static byte *texels(unsigned index, int layer, int level)
{
    size_t offset = 0, layer_size = 0;
    for (int i = 0; i < objects[index].levels; ++i) {
        offset += i < level ? level_size(index, i) : 0;
        layer_size += level_size(index, i);
    }
    return objects[index].data + layer * layer_size + offset;
}

qboolean GPU_CreateTexture(unsigned index, iw_resource type, int width, int height, int layers, int levels)
{
    size_t size = 0;
    objects[index].width = width;
    objects[index].height = height;
    objects[index].levels = levels;
    for (int level = 0; level < levels; ++level)
        size += level_size(index, level) * layers;
    create(index, type, size);
    return objects[index].data != NULL;
}

qboolean GPU_CreateClusters(unsigned index)
{
    create(index, IW_CLUSTERS, IW_CLUSTERS_X * IW_CLUSTERS_Y * IW_CLUSTERS_Z * 2 * sizeof(uint32_t));
    return objects[index].data != NULL;
}

void GPU_WriteTexture(unsigned index, int layer, int level, int width, int height, const void *rgba)
{
    expect(!objects[index].busy && (size_t)width * height * 4 == level_size(index, level));
    memcpy(texels(index, layer, level), rgba, level_size(index, level));
}

void GPU_ReadTexture(unsigned index, int layer, int level, int width, int height, void *rgba)
{
    memcpy(rgba, texels(index, layer, level), level_size(index, level));
}

void GPU_CreateSampler(unsigned key)
{
    expect(!samplers[key]);
    samplers[key] = true;
}

void GPU_Destroy(unsigned index)
{
    expect(objects[index].type && !objects[index].busy);
    free(objects[index].data);
    memset(&objects[index], 0, sizeof(objects[index]));
}

static unsigned checksum(const draw *d)
{
    const byte *data = objects[d->stream].data + d->offset;
    unsigned hash = 0x811c9dc5u;
    for (size_t i = 0; i < d->size; ++i)
        hash = (hash ^ data[i]) * 0x01000193u;
    return hash;
}

void GPU_Wait(unsigned slot)
{
    for (unsigned i = 0; i < pending[slot].count; ++i)
        expect(checksum(&pending[slot].draws[i]) == pending[slot].draws[i].hash);
    pending[slot].busy = false;
    pending[slot].count = 0;
    for (unsigned index = 0; index < IW_RESOURCES; ++index)
        objects[index].busy &= ~(1u << slot);
}

void GPU_Begin(void)
{
    expect(!open.busy && !passing);
    open.busy = true;
    null_last = (null_frame){0};
}

static void attach(unsigned color, iw_layout as)
{
    expect(open.busy && !passing && objects[color].type == IW_COLOR);
    attached = color;
    passing = true;
    layout = as;
    objects[color].busy |= OPEN;
    ++null_last.passes;
}

void GPU_BeginPass(unsigned color, qboolean layers)
{
    attach(color, layers ? IW_DIRECT : IW_PLAIN);
    resolved = false;
    if (null_draw)
        null_draw();
}

static void record(unsigned stream, size_t offset, size_t size)
{
    draw d = {.stream = stream, .offset = offset, .size = size};
    expect(objects[stream].type == IW_STREAM && !(offset & 15) && offset + size <= objects[stream].size);
    expect(open.count < DRAWS);
    if (open.count < DRAWS) {
        d.hash = checksum(&d);
        open.draws[open.count++] = d;
    }
    objects[stream].busy |= OPEN;
}

qboolean GPU_CanBatch(void) { return true; }
uint64_t GPU_TextureID(unsigned index) { return index; }
uint64_t GPU_SamplerID(unsigned key) { return key; }

qboolean GPU_CreateBatch(unsigned index, unsigned count)
{
    create(index, IW_BATCH, count * sizeof(bmodel_draw_indirect_t));
    return objects[index].data != NULL;
}

static void *contents(unsigned index, iw_resource type, size_t size)
{
    expect(objects[index].type == type && objects[index].size >= size);
    objects[index].busy |= OPEN;
    return objects[index].data;
}

static void cull_mark(const gpu_brushes *b, unsigned id)
{
    bmodel_draw_indirect_t *commands = (bmodel_draw_indirect_t *)objects[b->commands].data;
    const byte *stream = objects[b->stream].data;
    const iw_cull *frame = b->cull;
    const bmodel_gpu_marksurf_t *mark = (const bmodel_gpu_marksurf_t *)objects[b->marks].data + id;
    unsigned leaf = mark->packedleafsky >> 1;
    expect(b->vis + (leaf >> 3) < b->instances && (mark->surfindex + (size_t)1) * sizeof(bmodel_gpu_surf_t) <=
        objects[b->surfaces].size);
    if ((mark->packedleafsky & 1) > frame->oldskyleaf || !(stream[b->vis + (leaf >> 3)] >> (leaf & 7) & 1))
        return;
    bmodel_gpu_surf_t *surface = (bmodel_gpu_surf_t *)objects[b->surfaces].data + mark->surfindex;
    if (DotProduct(surface->plane, frame->origin) < surface->plane[3])
        return;
    for (const float *plane = frame->planes; plane < frame->planes + 16; plane += 4) {
        float distance = 0;
        for (int axis = 0; axis < 3; ++axis)
            distance += plane[axis] * (plane[axis] < 0 ? surface->mins : surface->maxs)[axis];
        if (distance < plane[3])
            return;
    }
    if (surface->framecount == frame->framecount)
        return;
    surface->framecount = frame->framecount;
    expect(surface->texnum < b->cleared);
    unsigned edges = q_max(surface->numedges, 2u);
    bmodel_draw_indirect_t *command = &commands[surface->texnum];
    unsigned offset = command->firstIndex + command->count;
    command->count += 3 * (edges - 2);
    size_t limit = surface->texnum + 1 < objects[b->commands].size / sizeof(*command) ? command[1].firstIndex :
        objects[b->indices].size / sizeof(uint32_t);
    expect(command->firstIndex + (size_t)command->count <= limit);
    if (command->firstIndex + (size_t)command->count > limit)
        return;
    uint32_t *indices = (uint32_t *)objects[b->indices].data;
    for (unsigned i = 2; i < edges; ++i) {
        indices[offset++] = surface->firstvert;
        indices[offset++] = surface->firstvert + i - 1;
        indices[offset++] = surface->firstvert + i;
    }
}

static void cluster_lights(const gpu_brushes *b)
{
    const gpulightbuffer_t *frame = (const gpulightbuffer_t *)(objects[b->stream].data + b->lights);
    expect(frame->numlights == b->light_count && !objects[b->clusters].busy);
    uint32_t *cell = contents(b->clusters, IW_CLUSTERS, 1);
    for (unsigned i = 0; i < frame->numlights; ++i)
        expect(frame->lights[i].radius == b->places[i][3]);
    for (int z = 0; z < IW_CLUSTERS_Z; ++z) {
        float nearest = exp2f((z - frame->zlogbias) / frame->zlogscale);
        float farthest = exp2f((z + 1 - frame->zlogbias) / frame->zlogscale);
        for (int id = 0; id < IW_CLUSTERS_X * IW_CLUSTERS_Y; ++id, cell += 2) {
            const int xy[] = {id % IW_CLUSTERS_X, id / IW_CLUSTERS_X}, tiles[] = {IW_CLUSTERS_X, IW_CLUSTERS_Y};
            float mins[3] = {0, 0, nearest}, maxs[3] = {0, 0, farthest};
            for (int axis = 0; axis < 2; ++axis) {
                float low = ((float)xy[axis] / tiles[axis] * 2 - 1) * frame->slopes[axis];
                float high = ((float)(xy[axis] + 1) / tiles[axis] * 2 - 1) * frame->slopes[axis];
                mins[axis] = q_min(low * nearest, low * farthest);
                maxs[axis] = q_max(high * nearest, high * farthest);
            }
            cell[0] = cell[1] = 0;
            for (unsigned i = 0; i < frame->numlights; ++i) {
                const float *light = b->places[i];
                float outside = 0;
                for (int axis = 0; axis < 3; ++axis) {
                    float distance = q_max(q_max(mins[axis] - light[axis], light[axis] - maxs[axis]), 0);
                    outside += distance * distance;
                }
                if (outside < light[3] * light[3])
                    cell[i >> 5] |= 1u << (i & 31);
            }
        }
    }
}

void GPU_PrepareBrushes(const gpu_brushes *b)
{
    expect(!passing && !(b->lights & 255) && b->lights < b->vis && b->vis < b->instances && b->instances < b->calls && b->calls < b->materials &&
        b->materials <= objects[b->stream].size);
    record(b->stream, b->lights, b->materials - b->lights + (b->batched ? b->call_count * sizeof(gpu_material) : 0));
    bmodel_draw_indirect_t *commands = contents(b->commands, IW_STORAGE, b->cleared * sizeof(*commands));
    contents(b->vertices, IW_VERTICES, sizeof(glvert_t));
    contents(b->indices, IW_INDICES, sizeof(uint32_t));
    bmodel_draw_indirect_t *draws = contents(b->draws, b->batched ? IW_BATCH : IW_DRAWS, b->call_count * sizeof(*draws));
    for (unsigned i = 0; i < b->cleared; ++i)
        commands[i].count = 0;
    if (b->marked) {
        contents(b->surfaces, IW_STORAGE, sizeof(bmodel_gpu_surf_t));
        contents(b->marks, IW_STORAGE, b->marked * sizeof(bmodel_gpu_marksurf_t));
        for (unsigned i = b->marked; i--;)
            cull_mark(b, i);
    }
    if (b->light_count)
        cluster_lights(b);
    const iw_call *calls = (const iw_call *)(objects[b->stream].data + b->calls);
    for (unsigned i = 0; i < b->call_count; ++i) {
        expect((calls[i].command + (size_t)1) * sizeof(*commands) <= objects[b->commands].size);
        draws[i] = commands[calls[i].command];
        draws[i].instanceCount = draws[i].count ? calls[i].count : 0;
        draws[i].baseInstance = i;
    }
}

void GPU_BeginView(const vrect_t *rect, const float viewproj[16])
{
    expect(passing && !viewing && rect->x >= 0 && rect->y >= 0 && rect->x + rect->width <= objects[attached].width &&
        rect->y + rect->height <= objects[attached].height);
    null_last.view = *rect;
    for (int i = 0; i < 16; ++i)
        expect(isfinite(viewproj[i]));
    viewing = true;
}

void GPU_BindBrushes(const gpu_brushes *b)
{
    expect(viewing);
    lit = true;
    contents(b->lightmap, IW_TEXTURE, 1);
    contents(b->clusters, IW_CLUSTERS, 1);
    qboolean resident = !b->batched;
    for (unsigned i = 0; b->batched && i < b->texture_count; ++i) {
        iw_resource type = objects[b->textures[i]].type;
        resident |= b->textures[i] == b->clusters;
        expect(b->textures[i] == b->clusters || type == IW_TEXTURE || type == IW_CUBE);
        contents(b->textures[i], type, 1);
        for (unsigned j = 0; j < i; ++j)
            expect(b->textures[i] != b->textures[j]);
    }
    expect(resident);
}

static void draw_brush(const gpu_brushes *b, unsigned id, const gpu_skin *skin, iw_pass pass)
{
    const bmodel_draw_indirect_t *draw = (const bmodel_draw_indirect_t *)objects[b->draws].data + id;
    const uint32_t *indices = (const uint32_t *)objects[b->indices].data;
    const byte *stream = objects[b->stream].data;
    const iw_call *call = (const iw_call *)(stream + b->calls) + draw->baseInstance;
    qboolean blend = IW_IsVeil((iw_pipeline)pass), cube = pass == IW_CUBE_SKY || pass == IW_WINDY_SKY;
    expect(objects[skin->image].type == (cube ? IW_CUBE : IW_TEXTURE) && call->alpha > 0 && (call->alpha < 1) == blend);
    expect(viewing && id < b->call_count && draw->baseInstance == id && samplers[skin->sampler] && !(draw->count % 3) &&
        objects[skin->image].busy & OPEN && objects[skin->glow].busy & OPEN && call->instance + draw->instanceCount <= b->instance_count &&
        (draw->firstIndex + (size_t)draw->count) * sizeof(*indices) <= objects[b->indices].size);
    for (unsigned i = 0; i < draw->count; ++i)
        expect((indices[draw->firstIndex + i] + (size_t)1) * sizeof(glvert_t) <= objects[b->vertices].size);
    bind(IW_BrushPipeline(pass, b->batched), IW_DepthMode(IW_BrushPipeline(pass, b->batched), layout));
    for (unsigned i = 0; null_brush && i < draw->instanceCount; ++i)
        null_brush(&(null_call){skin->image, call->glow ? skin->glow : 0, call->command, draw->firstIndex, draw->count, pass,
            call->alpha, (const iw_instance *)(stream + b->instances) + call->instance + i});
}

void GPU_DrawBrush(const gpu_brushes *b, unsigned call, const gpu_skin *skin, iw_pass pass)
{
    contents(skin->image, objects[skin->image].type, 1);
    contents(skin->glow, objects[skin->glow].type, 1);
    draw_brush(b, call, skin, pass);
}

void GPU_DrawBatch(const gpu_brushes *b, unsigned first, unsigned count, iw_pass pass)
{
    const gpu_material *material = (const gpu_material *)(objects[b->stream].data + b->materials) + first;
    for (unsigned i = first; i < first + count; ++i, ++material) {
        expect(material->lightmap == b->lightmap);
        draw_brush(b, i, &(gpu_skin){material->image, material->glow, material->filter}, pass);
    }
}

void GPU_DrawSkybox(const gpu_skin faces[6])
{
    expect(viewing);
    for (int i = 0; i < 6; ++i) {
        contents(faces[i].image, IW_TEXTURE, 1);
        expect(samplers[faces[i].sampler]);
    }
    bind(IW_SKYBOX, IW_DepthMode(IW_SKYBOX, layout));
    if (null_skybox)
        null_skybox(faces);
}

void GPU_BindLights(unsigned stream, size_t lights)
{
    expect(viewing && !(lights & 255));
    record(stream, lights, sizeof(gpulightbuffer_t));
    lit = true;
}

void GPU_BindModels(unsigned stream, size_t instances, unsigned count)
{
    expect(viewing);
    record(stream, instances, count * sizeof(iw_model));
    models = (const iw_model *)(objects[stream].data + instances);
    model_count = count;
    for (const iw_model *model = models; model < models + count; ++model) {
        for (int i = 0; i < 12; ++i)
            expect(isfinite(model->world[i]));
        for (int i = 0; i < 3; ++i)
            expect(isfinite(model->shade[i]) && model->light[i] >= 0);
        expect(model->blend >= 0 && model->blend <= 1 && model->alpha > 0 && model->alpha <= 1);
    }
}

void GPU_DrawModel(const gpu_mesh *mesh, iw_model_pass pass)
{
    const iw_model_call *call = mesh->call;
    const uint16_t *indices = (const uint16_t *)contents(mesh->indices, IW_INDICES, 1) + call->first;
    unsigned verts = 0, joints = 0;
    size_t size = call->format < IW_MD5 ? sizeof(meshst_t) : IW_BoneVertSize(call->format == IW_MD5_HEAVY ? 8 : 4);
    const byte *data = contents(mesh->vertices, IW_VERTICES, 1);
    contents(mesh->image, IW_TEXTURE, 1);
    contents(mesh->glow, IW_TEXTURE, 1);
    expect(viewing && lit && samplers[mesh->sampler] && call->instance + call->instances <= model_count);
    for (unsigned i = 0; i < call->count; ++i)
        verts = q_max(verts, indices[i] + 1u);
    expect(call->verts + verts * size <= (call->format < IW_MD5 ? objects[mesh->vertices].size : call->poses));
    for (unsigned i = 0; call->format >= IW_MD5 && i < call->count; ++i) {
        const byte *end = data + call->verts + (indices[i] + (size_t)1) * size;
        for (int slot = 1; slot <= (call->format == IW_MD5_HEAVY ? 8 : 4); ++slot)
            joints = q_max(joints, end[-slot] + 1u);
    }
    for (const iw_model *model = models + call->instance; model < models + call->instance + call->instances; ++model) {
        size_t last = q_max(model->poses[0], model->poses[1]);
        if (call->format < IW_MD5)
            expect((last + verts) * sizeof(meshxyz_t) <= call->verts);
        else
            expect(last + joints <= model->bind &&
                call->poses + (model->bind + (size_t)joints) * sizeof(bonepose_t) <= objects[mesh->vertices].size);
        expect(pass != IW_MODEL_GHOST || model->alpha < 1);
        bind(IW_ModelPipeline(call, pass), IW_ModelDepth(pass, layout));
        if (null_model)
            null_model(&(null_model_call){mesh, model, pass, armed});
    }
}

static void mark(null_step step)
{
    if (null_mark)
        null_mark(step);
}

void GPU_BeginWeapon(void)
{
    expect(viewing && !armed && layout != IW_VEILED);
    armed = true;
    mark(NULL_WEAPON);
}

void GPU_BeginVeils(void)
{
    expect(viewing && layout == IW_DIRECT && !resolved);
    layout = IW_VEILED;
    mark(NULL_VEILS);
}

void GPU_ResolveVeils(void)
{
    expect(viewing && layout == IW_VEILED);
    layout = IW_DIRECT;
    resolved = true;
    bind(IW_RESOLVE, IW_DepthMode(IW_RESOLVE, layout));
    mark(NULL_RESOLVE);
}

void GPU_DrawSprites(unsigned stream, size_t corners, unsigned texture, unsigned sampler, unsigned count, qboolean decal)
{
    expect(viewing && lit && samplers[sampler]);
    record(stream, corners, count * 4 * sizeof(iw_corner));
    contents(texture, IW_TEXTURE, 1);
    bind(IW_SPRITE, IW_DepthMode(IW_SPRITE, layout));
    if (null_sprites)
        null_sprites(&(null_sprite_call){texture, count, decal, (const iw_corner *)(objects[stream].data + corners)});
}

static void draw_points(iw_pipeline which, iw_depth depth, unsigned stream, size_t points, unsigned count, float size)
{
    expect(viewing && lit);
    record(stream, points, count * sizeof(iw_point));
    bind(which, depth);
    if (null_points)
        null_points(&(null_point_call){count, size, (const iw_point *)(objects[stream].data + points)});
}

void GPU_DrawParticles(unsigned stream, size_t points, unsigned count, float size, qboolean round)
{
    iw_pipeline which = round ? IW_PARTICLE_ROUND : IW_PARTICLE_SQUARE;
    draw_points(which, IW_DepthMode(which, layout), stream, points, count, size);
}

void GPU_DrawLines(unsigned stream, size_t points, unsigned count, qboolean tested)
{
    expect(!(count & 1));
    draw_points(IW_LINES, tested ? IW_DEPTH_READ : IW_DEPTH_IGNORE, stream, points, count, 0);
}

void GPU_EndView(void)
{
    expect(viewing && layout != IW_VEILED);
    viewing = armed = lit = false;
    model_count = 0;
}

void GPU_EndPass(void)
{
    expect(passing && !viewing);
    passing = false;
}

static void draw_view(iw_pipeline which, unsigned scene, const vrect_t *rect, const iw_lens *lens)
{
    expect(!viewing && rect->x >= 0 && rect->y >= 0 && rect->x + rect->width <= objects[attached].width &&
        rect->y + rect->height <= objects[attached].height);
    bind(which, IW_DEPTH_IGNORE);
    null_last.lens = *lens;
    null_last.rect = *rect;
    null_last.scene = scene;
    null_last.drawn = which;
    null_last.blended += lens->blend[3] != 0;
}

void GPU_DrawBlend(const vrect_t *rect, const iw_lens *lens) { draw_view(IW_VIEW_BLEND, 0, rect, lens); }

void GPU_BeginComposite(unsigned color, unsigned scene, const vrect_t *rect, const iw_lens *lens)
{
    attach(color, IW_FLAT);
    expect(scene != color && objects[scene].type == IW_COLOR && objects[scene].busy & OPEN);
    draw_view(lens->warp ? IW_VIEW_WARP : IW_VIEW_SCALE, scene, rect, lens);
}

qboolean GPU_CreatePalette(unsigned index)
{
    create(index, IW_PALETTE, CELLS + IW_PALETTE_SIZE * sizeof(unsigned));
    return objects[index].data != NULL;
}

void GPU_InitPalette(unsigned index, const unsigned *colors, unsigned metric)
{
    expect(open.busy && !passing);
    byte *table = contents(index, IW_PALETTE, CELLS);
    iw_shade shades[IW_PALETTE_SIZE];
    for (int i = 0; i < IW_PALETTE_SIZE; ++i)
        shades[i] = iw_measure(iw_unpack(colors[i]), metric);
    for (unsigned cell = 0; cell < CELLS; ++cell) {
        iw_shade wanted = iw_measure(iw_cell(cell % IW_TABLE_SIZE, cell / IW_TABLE_SIZE % IW_TABLE_SIZE, cell / IW_TABLE_SIZE / IW_TABLE_SIZE), metric);
        float nearest = INFINITY;
        for (int i = 0; i < IW_PALETTE_SIZE; ++i) {
            float distance = iw_distance(wanted, shades[i], metric);
            if (distance < nearest) {
                nearest = distance;
                table[cell] = i;
            }
        }
    }
}

void GPU_RemapPalette(unsigned index, const unsigned *colors, const iw_grade *grade)
{
    expect(open.busy && !passing);
    unsigned *remapped = (unsigned *)((byte *)contents(index, IW_PALETTE, CELLS + IW_PALETTE_SIZE * sizeof(*remapped)) + CELLS);
    for (int i = 0; i < IW_PALETTE_SIZE; ++i) {
        iw_shade color = iw_unpack(colors[i]);
        remapped[i] = iw_pack(iw_regrade(color.x, grade->blend[0], grade->blend[3], grade->gamma, grade->contrast),
            iw_regrade(color.y, grade->blend[1], grade->blend[3], grade->gamma, grade->contrast),
            iw_regrade(color.z, grade->blend[2], grade->blend[3], grade->gamma, grade->contrast));
    }
}

const void *Null_Contents(uint32_t handle, size_t *size)
{
    *size = objects[handle % IW_RESOURCES].size;
    return objects[handle % IW_RESOURCES].data;
}

void Null_Size(uint32_t handle, int *width, int *height)
{
    *width = objects[handle % IW_RESOURCES].width;
    *height = objects[handle % IW_RESOURCES].height;
}

void GPU_DrawQuads(unsigned stream, size_t offset, unsigned texture, unsigned sampler, iw_blend blend, int count, const vrect_t *clip)
{
    expect(!viewing && objects[texture].type == IW_TEXTURE && samplers[sampler]);
    record(stream, offset, count * 4 * sizeof(guivertex_t));
    objects[texture].busy |= OPEN;
    null_sampler = sampler;
    bind(blend == IW_MULTIPLY ? IW_GUI_MULTIPLY : IW_GUI_ALPHA, IW_DEPTH_IGNORE);
    expect(clip->x >= 0 && clip->y >= 0 && clip->width > 0 && clip->height > 0 &&
        clip->x <= objects[attached].width - clip->width && clip->y <= objects[attached].height - clip->height);
    if (null_quads)
        null_quads(&(null_quad_call){texture, sampler, count, blend, *clip, (const guivertex_t *)(objects[stream].data + offset)});
}

qboolean GPU_End(unsigned slot, unsigned color, const gpu_output *output)
{
    expect(open.busy && !pending[slot].busy && !passing && attached == color);
    if (output) {
        expect(IW_HasLayout(output->pipeline, IW_OUTPUT) && !output->palette == (output->pipeline < IW_PRESENT_PALETTE));
        if (output->palette)
            contents(output->palette, IW_PALETTE, CELLS);
        null_last.output = *output;
    }
    pending[slot].busy = true;
    pending[slot].count = open.count;
    memcpy(pending[slot].draws, open.draws, open.count * sizeof(draw));
    open.count = 0;
    open.busy = false;
    for (unsigned index = 0; index < IW_RESOURCES; ++index)
        if (objects[index].busy & OPEN)
            objects[index].busy ^= OPEN | 1u << slot;
    return output && null_drawable;
}

qboolean GPU_ReadRGB(unsigned color, const gpu_output *output, byte *rgb) { return false; }
