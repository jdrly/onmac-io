#include "gpu.h"

iw_stats iw;

typedef struct {
    uint64_t used, listed;
    size_t size;
    uint32_t handle;
    unsigned next;
    iw_resource type;
    unsigned short width, height, layers;
    byte levels, sampler;
} slot;

static slot resources[IW_RESOURCES];
static unsigned first_free, next_slot = 1;
static unsigned retired[IW_FRAMES];
static uint64_t frame = IW_FRAMES;
typedef struct {
    unsigned color;
    int width, height;
} color_target;
static color_target target, scene;
static struct {
    vrect_t rect;
    float time;
    int scale;
    qboolean warp, pending;
} lens;
static struct {
    unsigned colors[IW_PALETTE_SIZE];
    iw_grade grade;
    softemu_metric_t metric;
    qboolean palettized;
} wanted = {.grade = {.gamma = 1, .contrast = 1}};
static struct {
    unsigned colors[IW_PALETTE_SIZE];
    iw_grade grade;
    softemu_metric_t metric;
    qboolean remapped;
} palette;
static gpu_output final = {.pipeline = IW_PRESENT};
static struct {
    uint32_t handle;
    size_t size;
    byte *data;
} streams[IW_FRAMES];
static struct {
    uint32_t handle;
    unsigned count;
} outputs[IW_FRAMES];
static uint32_t clusters[IW_FRAMES];
static gpu_brushes brushes;
static struct {
    unsigned stream, count;
    size_t instances;
} models;
static qboolean resolved, armed;
static unsigned samples = 1, look, built;
static gpu_skin *skins;
static unsigned *textures, skin_count;
static qboolean batching;
static size_t stream_size = 1 << 20;
static vrect_t clip;
static qboolean samplers[IW_SAMPLERS];

static unsigned allocate(iw_resource type)
{
    unsigned index = first_free ? first_free : next_slot++;
    if (index >= IW_RESOURCES)
        Sys_Error("iwmtl resource capacity exceeded");
    slot *s = &resources[index];
    first_free = s->next;
    s->next = 0;
    s->used = s->listed = 0;
    s->type = type;
    s->handle |= index;
    ++iw.live;
    return index;
}

static slot *lookup(uint32_t handle)
{
    unsigned index = handle % IW_RESOURCES;
    slot *s = &resources[index];
    return index && s->handle == handle ? s : NULL;
}

static void destroy(unsigned index)
{
    GPU_Destroy(index);
    resources[index].next = first_free;
    first_free = index;
    --iw.live;
}

static void reclaim(unsigned ring)
{
    GPU_Wait(ring);
    while (retired[ring]) {
        unsigned index = retired[ring];
        retired[ring] = resources[index].next;
        destroy(index);
    }
}

void IW_Release(uint32_t handle)
{
    if (!handle)
        return;
    slot *s = lookup(handle);
    if (!s) {
        ++iw.errors;
        return;
    }
    unsigned index = s - resources;
    s->handle = handle - index + IW_RESOURCES;
    if (s->used + IW_FRAMES <= frame) {
        destroy(index);
    } else {
        unsigned ring = s->used % IW_FRAMES;
        s->next = retired[ring];
        retired[ring] = index;
    }
}

static unsigned create_buffer(iw_resource type, size_t size, const void *data, byte **contents)
{
    unsigned index = allocate(type);
    resources[index].size = size;
    *contents = GPU_CreateBuffer(index, type, size, data);
    if (!*contents)
        Sys_Error("iwmtl: could not create a %" SDL_PRIu64 " byte buffer", (uint64_t)size);
    return index;
}

static uint32_t static_buffer(iw_resource type, size_t size, const void *data, byte **contents)
{
    if (!size || (type != IW_VERTICES && type != IW_INDICES && type != IW_STORAGE)) {
        ++iw.errors;
        return 0;
    }
    return resources[create_buffer(type, size, data, contents)].handle;
}

uint32_t IW_Buffer(iw_resource type, size_t size, const void *data)
{
    byte *contents;
    return static_buffer(type, data ? size : 0, data, &contents);
}

uint32_t IW_MapBuffer(iw_resource type, size_t size, void **contents)
{
    byte *mapped = NULL;
    uint32_t handle = static_buffer(type, contents ? size : 0, NULL, &mapped);
    if (handle)
        *contents = mapped;
    return handle;
}

static qboolean valid_layers(iw_resource type, int width, int height, int layers)
{
    switch (type) {
    case IW_TEXTURE: return layers == 1;
    case IW_CUBE: return layers == 6 && width == height;
    case IW_ARRAY: return layers >= 1 && layers <= IW_MAX_LAYERS;
    default: return false;
    }
}

uint32_t IW_Texture(iw_resource type, int width, int height, int layers, int levels)
{
    if (width < 1 || height < 1 || width > IW_MAX_TEXTURE || height > IW_MAX_TEXTURE ||
        !valid_layers(type, width, height, layers) || levels < 1 || levels > IW_MAX_LEVELS ||
        q_max(width, height) >> (levels - 1) < 1) {
        ++iw.errors;
        return 0;
    }
    unsigned index = allocate(type);
    slot *s = &resources[index];
    s->width = width;
    s->height = height;
    s->layers = layers;
    s->levels = levels;
    if (!GPU_CreateTexture(index, type, width, height, layers, levels))
        Sys_Error("iwmtl: could not create a %dx%dx%d texture", width, height, layers);
    IW_SetSampler(s->handle, 0);
    return s->handle;
}

static slot *lookup_texture(uint32_t handle)
{
    slot *s = lookup(handle);
    return s && s->type >= IW_TEXTURE && s->type <= IW_ARRAY ? s : NULL;
}

static slot *lookup_level(uint32_t handle, int layer, int level, const void *rgba)
{
    slot *s = lookup_texture(handle);
    if (s && layer >= 0 && layer < s->layers && level >= 0 && level < s->levels && rgba)
        return s;
    ++iw.errors;
    return NULL;
}

void IW_WriteTexture(uint32_t handle, int layer, int level, const void *rgba)
{
    slot *s = lookup_level(handle, layer, level, rgba);
    if (!s)
        return;
    if (s->used) {
        ++iw.errors;
        return;
    }
    GPU_WriteTexture(s - resources, layer, level, q_max(s->width >> level, 1), q_max(s->height >> level, 1), rgba);
    ++iw.writes;
}

qboolean IW_ReadTexture(uint32_t handle, int layer, int level, void *rgba)
{
    slot *s = lookup_level(handle, layer, level, rgba);
    if (!s)
        return false;
    GPU_ReadTexture(s - resources, layer, level, q_max(s->width >> level, 1), q_max(s->height >> level, 1), rgba);
    return true;
}

void IW_SetSampler(uint32_t handle, unsigned key)
{
    slot *s = lookup_texture(handle);
    if (!s || key >= IW_SAMPLERS || (key >> 1 & 3) > IW_LINEARMIP) {
        ++iw.errors;
        return;
    }
    if (!samplers[key]) {
        GPU_CreateSampler(key);
        samplers[key] = true;
        ++iw.samplers;
    }
    s->sampler = key;
}

static unsigned reserve(size_t size, size_t alignment, size_t *offset, byte **data)
{
    unsigned ring = frame % IW_FRAMES;
    size_t end = (*offset = (iw.streamed + alignment - 1) & ~(alignment - 1)) + size;
    if (end > streams[ring].size) {
        IW_Release(streams[ring].handle);
        if (end > stream_size) {
            stream_size = end + end / 2;
            ++iw.grown;
        }
        streams[ring].size = stream_size;
        streams[ring].handle = resources[create_buffer(IW_STREAM, stream_size, NULL, &streams[ring].data)].handle;
    }
    *data = streams[ring].data + *offset;
    iw.streamed = end;
    unsigned index = streams[ring].handle % IW_RESOURCES;
    resources[index].used = frame;
    return index;
}

static void release_target(color_target *old)
{
    IW_Release(resources[old->color].handle);
    memset(old, 0, sizeof(*old));
}

static unsigned fit_target(color_target *current, int width, int height)
{
    if (width != current->width || height != current->height) {
        release_target(current);
        current->color = allocate(IW_COLOR);
        if (!GPU_CreateTarget(current->color, width, height))
            Sys_Error("iwmtl: could not create a %dx%d target", width, height);
        current->width = width;
        current->height = height;
    }
    resources[current->color].used = frame;
    return current->color;
}

static void release_outputs(void)
{
    for (unsigned ring = 0; ring < IW_FRAMES; ++ring)
        IW_Release(outputs[ring].handle);
    memset(outputs, 0, sizeof(outputs));
}

void IW_Init(SDL_Window *window)
{
    GPU_Init(window);
}

void IW_Shutdown(void)
{
    if (iw.in_frame)
        IW_EndFrame(false);
    release_target(&target);
    release_target(&scene);
    IW_Release(iw.palette);
    iw.palette = 0;
    final = (gpu_output){.pipeline = IW_PRESENT};
    wanted.grade = (iw_grade){.gamma = 1, .contrast = 1};
    wanted.palettized = false;
    for (unsigned ring = 0; ring < IW_FRAMES; ++ring)
        IW_Release(streams[ring].handle);
    memset(streams, 0, sizeof(streams));
    release_outputs();
    for (unsigned ring = 0; ring < IW_FRAMES; ++ring)
        IW_Release(clusters[ring]);
    memset(clusters, 0, sizeof(clusters));
    free(skins);
    free(textures);
    skins = NULL;
    textures = NULL;
    skin_count = 0;
    memset(samplers, 0, sizeof(samplers));
    for (unsigned age = 1; age <= IW_FRAMES; ++age)
        reclaim((frame + age) % IW_FRAMES);
    GPU_Shutdown();
    iw.samples = 0;
}

qboolean IW_SetBatching(qboolean enabled)
{
    if (iw.in_frame || (enabled && !GPU_CanBatch()))
        return false;
    if (enabled != batching)
        release_outputs();
    batching = enabled;
    return true;
}

unsigned IW_FitSamples(float wanted)
{
    unsigned fitted = 1;
    for (unsigned count = 2; count <= IW_MAX_SAMPLES && count / 2 < wanted; count *= 2)
        if (GPU_CanSample(count))
            fitted = count;
    return fitted;
}

void IW_SetSamples(float wanted)
{
    samples = IW_FitSamples(wanted);
}

void IW_SetLook(softemu_t mode, float banding, float warp)
{
    look = IW_Look(mode, banding, warp);
}

void IW_SetLens(int scale, qboolean warp, float time)
{
    if (!iw.in_frame || iw.in_view || scale < 1) {
        ++iw.errors;
        return;
    }
    lens.scale = scale;
    lens.warp = warp;
    lens.time = time;
}

void IW_SetOutput(const iw_grade *grade, const unsigned *colors, softemu_metric_t metric)
{
    if (!iw.in_frame || !grade || (unsigned)metric >= SOFTEMU_METRIC_COUNT) {
        ++iw.errors;
        return;
    }
    wanted.grade = *grade;
    wanted.metric = metric;
    wanted.palettized = colors != NULL;
    if (colors)
        memcpy(wanted.colors, colors, sizeof(wanted.colors));
}

qboolean IW_BeginFrame(int width, int height)
{
    if (iw.in_frame) {
        ++iw.nested;
        return false;
    }
    if (samples != iw.samples || look != built)
        GPU_BuildPipelines(iw.samples = samples, built = look);
    ++frame;
    reclaim(frame % IW_FRAMES);
    if (width != target.width || height != target.height)
        release_target(&scene);
    fit_target(&target, width, height);
    iw.in_frame = true;
    iw.streamed = iw.brushes = iw.batched = iw.encoded = iw.models = iw.sprites = iw.particles = iw.lines = 0;
    iw.layered = iw.composited = resolved = false;
    memset(&lens, 0, sizeof(lens));
    lens.scale = 1;
    clip = (vrect_t){.width = width, .height = height};
    memset(&brushes, 0, sizeof(brushes));
    memset(&models, 0, sizeof(models));
    GPU_Begin();
    return true;
}

static void begin_pass(unsigned color, qboolean layered)
{
    iw.in_pass = true;
    iw.layered = layered;
    GPU_BeginPass(color, layered);
}

static void composite(const float blend[4])
{
    iw_lens view = {lens.warp ? 1.0f / 256 : 0, (float)lens.rect.width / lens.rect.height, lens.time, lens.warp && iw.samples > 1};
    memcpy(view.blend, blend, sizeof(view.blend));
    lens.pending = false;
    iw.in_pass = iw.composited = true;
    GPU_BeginComposite(target.color, scene.color, &lens.rect, &view);
    lens.rect.width = 0;
}

static void resume_pass(void)
{
    if (lens.pending)
        composite((float[4]){0});
    else if (!iw.in_pass)
        begin_pass(target.color, false);
}

static slot *use(uint32_t handle, iw_resource type)
{
    slot *s = lookup(handle);
    if (!s || s->type != type)
        return NULL;
    s->used = frame;
    return s;
}

void IW_BeginView(const vrect_t *rect, const float viewproj[16], const gpulightbuffer_t *lights, qboolean layered)
{
    qboolean distorted = lens.scale > 1 || lens.warp;
    if (!iw.in_frame || iw.in_view || !lights || lens.pending || ((layered || distorted) && iw.in_pass) || rect->x < 0 || rect->y < 0 || rect->width <= 0 || rect->height <= 0 ||
        rect->x > target.width - rect->width || rect->y > target.height - rect->height) {
        ++iw.errors;
        return;
    }
    vrect_t area = IW_SceneRect(rect, lens.scale, lens.warp);
    if (!iw.in_pass)
        begin_pass(distorted ? fit_target(&scene, area.width, area.height) : target.color, layered);
    lens.rect = *rect;
    lens.pending = distorted;
    iw.in_view = true;
    armed = false;
    ++iw.views;
    GPU_BeginView(&area, viewproj);
    if (models.count)
        GPU_BindModels(models.stream, models.instances, models.count);
    if (brushes.call_count) {
        GPU_BindBrushes(&brushes);
        return;
    }
    size_t offset;
    byte *data;
    unsigned stream = reserve(sizeof(*lights), 256, &offset, &data);
    memcpy(data, lights, offsetof(gpulightbuffer_t, lights));
    GPU_BindLights(stream, offset);
}

static qboolean can_draw(qboolean veil)
{
    return iw.in_view && (!iw.layered || iw.veiling == veil);
}

void IW_BeginVeils(void)
{
    if (!iw.in_view || !iw.layered || iw.veiling || resolved) {
        ++iw.errors;
        return;
    }
    iw.veiling = true;
    GPU_BeginVeils();
}

void IW_ResolveVeils(void)
{
    if (!iw.veiling) {
        ++iw.errors;
        return;
    }
    iw.veiling = false;
    resolved = true;
    GPU_ResolveVeils();
}

static size_t place(size_t *end, size_t size)
{
    size_t offset = *end;
    *end = offset + ((size + 15) & ~(size_t)15);
    return offset;
}

static unsigned output(unsigned count)
{
    unsigned ring = frame % IW_FRAMES;
    if (count > outputs[ring].count) {
        unsigned index;
        IW_Release(outputs[ring].handle);
        outputs[ring].count = q_max(count + count / 2, 256u);
        if (batching) {
            index = allocate(IW_BATCH);
            if (!GPU_CreateBatch(index, outputs[ring].count))
                Sys_Error("iwmtl: could not create a batch of %u draws", outputs[ring].count);
        } else {
            byte *contents;
            index = create_buffer(IW_DRAWS, outputs[ring].count * sizeof(bmodel_draw_indirect_t), NULL, &contents);
        }
        outputs[ring].handle = resources[index].handle;
    }
    unsigned index = outputs[ring].handle % IW_RESOURCES;
    resources[index].used = frame;
    return index;
}

static slot *cluster_map(void)
{
    uint32_t *handle = &clusters[frame % IW_FRAMES];
    if (!*handle) {
        unsigned index = allocate(IW_CLUSTERS);
        if (!GPU_CreateClusters(index))
            Sys_Error("iwmtl: could not create a light cluster texture");
        *handle = resources[index].handle;
    }
    return use(iw.clusters = *handle, IW_CLUSTERS);
}

static qboolean use_faces(const iw_brushes *b)
{
    for (int i = 0; i < 6; ++i)
        if (!b->faces[i] != !b->faces[0] || (b->faces[i] && !use(b->faces[i], IW_TEXTURE)))
            return false;
    return true;
}

static void list(slot *s)
{
    if (s->listed != frame)
        textures[brushes.texture_count++] = s - resources;
    s->listed = frame;
}

void IW_PrepareBrushes(const iw_brushes *b)
{
    slot *vertices = use(b->vertices, IW_VERTICES), *indices = use(b->indices, IW_INDICES);
    slot *commands = use(b->commands, IW_STORAGE), *lightmap = use(b->lightmap, IW_TEXTURE);
    slot *surfaces = use(b->surfaces, IW_STORAGE), *marks = use(b->marks, IW_STORAGE);
    unsigned count = commands ? commands->size / sizeof(bmodel_draw_indirect_t) : 0;
    if (!iw.in_frame || iw.in_pass || brushes.call_count || !vertices || !indices || !count || !lightmap ||
        (b->marks && !(marks && surfaces && b->cleared)) || b->cleared > count || !b->vis || !b->vis_size || !b->instances ||
        !b->instance_count || !b->calls || !b->skins || !b->call_count || !b->lights || b->lights->numlights > IW_LIGHTS ||
        (b->lights->numlights && !b->places) || !use_faces(b)) {
        ++iw.errors;
        return;
    }
    for (unsigned i = 0; i < b->call_count; ++i) {
        const iw_call *call = &b->calls[i];
        if ((!use(b->skins[i].image, IW_TEXTURE) && !use(b->skins[i].image, IW_CUBE)) || !call->glow != !b->skins[i].glow ||
            (call->glow && !use(b->skins[i].glow, IW_TEXTURE)) || call->command >= count || !call->count ||
            call->count > b->instance_count || call->instance > b->instance_count - call->count) {
            ++iw.errors;
            return;
        }
    }
    if (b->call_count > skin_count) {
        skin_count = b->call_count + b->call_count / 2;
        skins = realloc(skins, skin_count * sizeof(*skins));
        textures = realloc(textures, (skin_count * 2 + 2) * sizeof(*textures));
        if (!skins || !textures)
            Sys_Error("iwmtl: out of memory on %u brush calls", b->call_count);
    }

    size_t size = 0, start;
    byte *data;
    slot *map = cluster_map();
    brushes = (gpu_brushes){
        .vertices = vertices - resources, .indices = indices - resources, .commands = commands - resources,
        .surfaces = marks ? surfaces - resources : 0, .marks = marks ? marks - resources : 0,
        .lightmap = lightmap - resources, .draws = output(b->call_count), .cleared = b->cleared,
        .marked = marks ? marks->size / sizeof(bmodel_gpu_marksurf_t) : 0, .instance_count = b->instance_count,
        .call_count = b->call_count, .batched = batching, .textures = textures,
        .cull = &b->cull, .clusters = map - resources, .light_count = b->lights->numlights, .places = b->places,
    };
    for (int i = 0; i < 6; ++i)
        brushes.faces[i] = (gpu_skin){b->faces[i] % IW_RESOURCES, 0, resources[b->faces[i] % IW_RESOURCES].sampler};
    brushes.lights = place(&size, sizeof(*b->lights));
    brushes.vis = place(&size, b->vis_size);
    brushes.instances = place(&size, b->instance_count * sizeof(*b->instances));
    brushes.calls = place(&size, b->call_count * sizeof(*b->calls));
    brushes.materials = place(&size, batching ? b->call_count * sizeof(gpu_material) : 0);
    brushes.stream = reserve(size, 256, &start, &data);
    memcpy(data + brushes.lights, b->lights, offsetof(gpulightbuffer_t, lights) + brushes.light_count * sizeof(gpulight_t));
    memcpy(data + brushes.vis, b->vis, b->vis_size);
    memcpy(data + brushes.instances, b->instances, b->instance_count * sizeof(*b->instances));
    memcpy(data + brushes.calls, b->calls, b->call_count * sizeof(*b->calls));
    gpu_material *materials = (gpu_material *)(data + brushes.materials);
    uint64_t light = batching ? GPU_TextureID(brushes.lightmap) : 0;
    if (batching) {
        list(lightmap);
        list(map);
    }
    for (unsigned i = 0; i < b->call_count; ++i) {
        slot *image = &resources[b->skins[i].image % IW_RESOURCES];
        slot *glow = b->skins[i].glow ? &resources[b->skins[i].glow % IW_RESOURCES] : image;
        if (batching) {
            materials[i] = (gpu_material){GPU_TextureID(image - resources), GPU_TextureID(glow - resources),
                light, GPU_SamplerID(image->sampler)};
            list(image);
            list(glow);
        } else {
            skins[i] = (gpu_skin){image - resources, glow - resources, image->sampler};
        }
    }
    brushes.lights += start;
    brushes.vis += start;
    brushes.instances += start;
    brushes.calls += start;
    brushes.materials += start;
    GPU_PrepareBrushes(&brushes);
    brushes.cull = NULL;
    brushes.places = NULL;
}

void IW_DrawBrushes(iw_pass pass, unsigned first, unsigned count)
{
    if ((unsigned)pass >= IW_PASSES || !can_draw(IW_IsVeil((iw_pipeline)pass)) || !count || count > brushes.call_count || first > brushes.call_count - count) {
        ++iw.errors;
        return;
    }
    if (brushes.batched) {
        GPU_DrawBatch(&brushes, first, count, pass);
        iw.batched += count;
        ++iw.encoded;
    } else {
        for (unsigned i = first; i < first + count; ++i)
            GPU_DrawBrush(&brushes, i, &skins[i], pass);
        iw.encoded += count;
    }
    iw.brushes += count;
}

void IW_DrawSkybox(void)
{
    if (!can_draw(false) || !brushes.faces[0].image) {
        ++iw.errors;
        return;
    }
    GPU_DrawSkybox(brushes.faces);
}

void IW_PrepareModels(const iw_model *instances, unsigned count)
{
    if (!iw.in_frame || iw.in_pass || models.count || !instances || !count) {
        ++iw.errors;
        return;
    }
    byte *data;
    models.count = count;
    models.stream = reserve(count * sizeof(*instances), 16, &models.instances, &data);
    memcpy(data, instances, count * sizeof(*instances));
}

void IW_DrawModels(iw_model_pass pass, const iw_model_call *calls, unsigned count)
{
    if (!can_draw(pass == IW_MODEL_GHOST && !armed) || (unsigned)pass >= IW_MODEL_PASSES || !calls || !count) {
        ++iw.errors;
        return;
    }
    for (const iw_model_call *call = calls; call < calls + count; ++call) {
        slot *vertices = use(call->vertices, IW_VERTICES), *indices = use(call->indices, IW_INDICES);
        slot *image = use(call->image, IW_TEXTURE), *glow = call->glow ? use(call->glow, IW_TEXTURE) : image;
        if (!vertices || !indices || !image || !glow || (unsigned)call->format >= IW_MODEL_FORMATS ||
            call->verts & (call->format < IW_MD5 ? 7 : 3) || call->verts >= vertices->size || call->poses & 15 ||
            call->poses >= vertices->size || !call->count ||
            call->count % 3 || ((size_t)call->first + call->count) * sizeof(uint16_t) > indices->size || !call->instances ||
            call->instances > models.count || call->instance > models.count - call->instances) {
            ++iw.errors;
            continue;
        }
        GPU_DrawModel(&(gpu_mesh){vertices - resources, indices - resources, image - resources, glow - resources,
            image->sampler, call}, pass);
        ++iw.models;
    }
}

void IW_BeginWeapon(void)
{
    if (!can_draw(false) || armed) {
        ++iw.errors;
        return;
    }
    armed = true;
    GPU_BeginWeapon();
}

static unsigned upload(const void *source, size_t size, size_t *offset)
{
    byte *data;
    unsigned stream = reserve(size, 16, offset, &data);
    memcpy(data, source, size);
    return stream;
}

void IW_DrawSprites(uint32_t texture, const iw_corner *corners, unsigned count, qboolean decal)
{
    slot *image = use(texture, IW_TEXTURE);
    if (!can_draw(false) || !image || !corners || !count) {
        ++iw.errors;
        return;
    }
    size_t offset;
    unsigned stream = upload(corners, (size_t)count * 4 * sizeof(*corners), &offset);
    GPU_DrawSprites(stream, offset, image - resources, image->sampler, count, decal);
    iw.sprites += count;
}

void IW_DrawParticles(const iw_point *points, unsigned count, float size, qboolean round)
{
    if (!can_draw(round) || !points || !count || !(size > 0)) {
        ++iw.errors;
        return;
    }
    size_t offset;
    unsigned stream = upload(points, count * sizeof(*points), &offset);
    GPU_DrawParticles(stream, offset, count, size, round);
    iw.particles += count;
}

void IW_DrawLines(const iw_point *points, unsigned count, qboolean tested)
{
    if (!can_draw(false) || !points || !count || count & 1) {
        ++iw.errors;
        return;
    }
    size_t offset;
    unsigned stream = upload(points, count * sizeof(*points), &offset);
    GPU_DrawLines(stream, offset, count, tested);
    iw.lines += count / 2;
}

void IW_EndView(void)
{
    if (!iw.in_view) {
        ++iw.errors;
        return;
    }
    if (iw.veiling) {
        ++iw.errors;
        IW_ResolveVeils();
    }
    iw.in_view = false;
    GPU_EndView();
    if (lens.pending) {
        GPU_EndPass();
        iw.in_pass = false;
    }
}

void IW_ViewBlend(const float rgba[4])
{
    if (!iw.in_frame || iw.in_view || !lens.rect.width || !rgba) {
        ++iw.errors;
        return;
    }
    if (lens.pending) {
        composite(rgba);
    } else {
        iw_lens view = {0};
        memcpy(view.blend, rgba, sizeof(view.blend));
        GPU_DrawBlend(&lens.rect, &view);
        lens.rect.width = 0;
    }
    ++iw.blends;
}

void IW_Clip(const vrect_t *rect)
{
    if (!iw.in_frame) {
        ++iw.errors;
        return;
    }
    clip = (vrect_t){.width = target.width, .height = target.height};
    if (rect) {
        clip.x = CLAMP(0, rect->x, target.width);
        clip.y = CLAMP(0, rect->y, target.height);
        clip.width = CLAMP(clip.x, (double)rect->x + rect->width, target.width) - clip.x;
        clip.height = CLAMP(clip.y, (double)rect->y + rect->height, target.height) - clip.y;
    }
    ++iw.clips;
}

void IW_DrawQuads(uint32_t texture, iw_blend blend, const guivertex_t *vertices, int count)
{
    slot *s = lookup(texture);
    if (!iw.in_frame || iw.in_view || !s || s->type != IW_TEXTURE || !vertices || count <= 0 ||
        (blend != IW_ALPHA && blend != IW_MULTIPLY)) {
        ++iw.errors;
        return;
    }
    if (!clip.width || !clip.height)
        return;
    size_t offset;
    unsigned buffer = upload(vertices, count * 4 * sizeof(*vertices), &offset);
    s->used = frame;
    resume_pass();
    GPU_DrawQuads(buffer, offset, s - resources, s->sampler, blend, count, &clip);
    ++iw.batches;
    iw.quads += count;
}

static void prepare_output(void)
{
    const iw_grade *grade = &wanted.grade;
    final = (gpu_output){.pipeline = IW_OutputPipeline(grade, wanted.palettized), .grade = *grade};
    if (!wanted.palettized)
        return;
    qboolean stale = !iw.palette || wanted.metric != palette.metric || memcmp(wanted.colors, palette.colors, sizeof(palette.colors));
    if (!iw.palette) {
        unsigned index = allocate(IW_PALETTE);
        if (!GPU_CreatePalette(index))
            Sys_Error("iwmtl: could not create a palette table");
        iw.palette = resources[index].handle;
    }
    final.palette = use(iw.palette, IW_PALETTE) - resources;
    if (stale) {
        memcpy(palette.colors, wanted.colors, sizeof(palette.colors));
        palette.metric = wanted.metric;
        palette.remapped = false;
        GPU_InitPalette(final.palette, palette.colors, palette.metric);
        ++iw.tables;
    }
    if (grade->gamma == 1 && grade->contrast == 1 && !grade->blend[3]) {
        final.colors = palette.colors;
        return;
    }
    if (palette.remapped && grade->gamma == palette.grade.gamma && grade->contrast == palette.grade.contrast &&
        !memcmp(grade->blend, palette.grade.blend, sizeof(grade->blend)))
        return;
    palette.grade = *grade;
    palette.remapped = true;
    GPU_RemapPalette(final.palette, palette.colors, grade);
    ++iw.remaps;
}

void IW_EndFrame(qboolean present)
{
    if (!iw.in_frame) {
        ++iw.errors;
        return;
    }
    if (iw.in_view)
        IW_EndView();
    resume_pass();
    GPU_EndPass();
    prepare_output();
    if (GPU_End(frame % IW_FRAMES, target.color, present ? &final : NULL))
        ++iw.presented;
    else if (present)
        ++iw.missed;
    iw.in_frame = iw.in_pass = false;
    ++iw.frames;
}

__attribute__((weak)) qboolean IW_ReadRGB(byte *buffer, int width, int height)
{
    return !iw.in_frame && target.color && width == target.width && height == target.height &&
        GPU_ReadRGB(target.color, &final, buffer);
}

qboolean IW_Finish(void)
{
    return !iw.in_frame && !iw.live && !iw.errors;
}
