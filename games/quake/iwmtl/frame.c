#include "gpu.h"

iw_stats iw;

typedef struct {
    uint64_t used;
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
static struct {
    unsigned color, depth;
    int width, height;
} target;
static struct {
    uint32_t handle;
    size_t size;
    byte *data;
} streams[IW_FRAMES];
static struct {
    size_t indices;
    unsigned instances;
} brushes;
static size_t stream_size = 1 << 20;
static qboolean samplers[IW_SAMPLERS];

static unsigned allocate(iw_resource type)
{
    unsigned index = first_free ? first_free : next_slot++;
    if (index >= IW_RESOURCES)
        Sys_Error("iwmtl resource capacity exceeded");
    slot *s = &resources[index];
    first_free = s->next;
    s->next = 0;
    s->used = 0;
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

uint32_t IW_Buffer(iw_resource type, size_t size, const void *data)
{
    byte *contents;
    if (!data || !size || (type != IW_VERTICES && type != IW_INDICES && type != IW_STORAGE)) {
        ++iw.errors;
        return 0;
    }
    return resources[create_buffer(type, size, data, &contents)].handle;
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

static unsigned stream(const void *data, size_t size, size_t *offset)
{
    unsigned ring = frame % IW_FRAMES;
    size_t end = (*offset = (iw.streamed + 15) & ~(size_t)15) + size;
    if (end > streams[ring].size) {
        IW_Release(streams[ring].handle);
        if (end > stream_size) {
            stream_size = end + end / 2;
            ++iw.grown;
        }
        streams[ring].size = stream_size;
        streams[ring].handle = resources[create_buffer(IW_STREAM, stream_size, NULL, &streams[ring].data)].handle;
    }
    memcpy(streams[ring].data + *offset, data, size);
    iw.streamed = end;
    unsigned index = streams[ring].handle % IW_RESOURCES;
    resources[index].used = frame;
    return index;
}

static unsigned create_target(iw_resource type, int width, int height)
{
    unsigned index = allocate(type);
    if (!GPU_CreateTarget(index, type, width, height))
        Sys_Error("iwmtl: could not create a %dx%d target", width, height);
    return index;
}

static void release_targets(void)
{
    IW_Release(resources[target.color].handle);
    IW_Release(resources[target.depth].handle);
    memset(&target, 0, sizeof(target));
}

void IW_Init(SDL_Window *window)
{
    GPU_Init(window);
}

void IW_Shutdown(void)
{
    if (iw.in_frame)
        IW_EndFrame(false);
    release_targets();
    for (unsigned ring = 0; ring < IW_FRAMES; ++ring)
        IW_Release(streams[ring].handle);
    memset(streams, 0, sizeof(streams));
    memset(samplers, 0, sizeof(samplers));
    for (unsigned age = 1; age <= IW_FRAMES; ++age)
        reclaim((frame + age) % IW_FRAMES);
    GPU_Shutdown();
}

qboolean IW_BeginFrame(int width, int height)
{
    if (iw.in_frame) {
        ++iw.nested;
        return false;
    }
    ++frame;
    reclaim(frame % IW_FRAMES);
    if (width != target.width || height != target.height) {
        release_targets();
        target.color = create_target(IW_COLOR, width, height);
        target.depth = create_target(IW_DEPTH, width, height);
        target.width = width;
        target.height = height;
    }
    resources[target.color].used = resources[target.depth].used = frame;
    iw.in_frame = true;
    iw.streamed = iw.brushes = iw.triangles = 0;
    GPU_Begin(target.color, target.depth);
    return true;
}

static slot *use(uint32_t handle, iw_resource type)
{
    slot *s = lookup(handle);
    if (!s || s->type != type)
        return NULL;
    s->used = frame;
    return s;
}

void IW_BeginView(const vrect_t *rect, const float viewproj[16])
{
    if (!iw.in_frame || iw.in_view || rect->x < 0 || rect->y < 0 || rect->width <= 0 || rect->height <= 0 ||
        rect->x > target.width - rect->width || rect->y > target.height - rect->height) {
        ++iw.errors;
        return;
    }
    iw.in_view = true;
    memset(&brushes, 0, sizeof(brushes));
    ++iw.views;
    GPU_BeginView(rect, viewproj);
}

void IW_BindBrushes(uint32_t vertices, uint32_t indices, uint32_t lightmap, const iw_instance *instances, int count)
{
    slot *v = use(vertices, IW_VERTICES), *i = use(indices, IW_INDICES), *l = use(lightmap, IW_TEXTURE);
    if (!iw.in_view || !v || !i || !l || !instances || count <= 0) {
        ++iw.errors;
        return;
    }
    size_t offset;
    unsigned buffer = stream(instances, count * sizeof(*instances), &offset);
    brushes.indices = i->size / sizeof(uint32_t);
    brushes.instances = count;
    GPU_BindBrushes(v - resources, i - resources, l - resources, buffer, offset, count);
}

void IW_DrawBrush(uint32_t texture, qboolean cutout, unsigned first, unsigned count, unsigned instance)
{
    slot *s = use(texture, IW_TEXTURE);
    if (!iw.in_view || !s || !count || count % 3 || count > brushes.indices || first > brushes.indices - count ||
        instance >= brushes.instances) {
        ++iw.errors;
        return;
    }
    GPU_DrawBrush(s - resources, s->sampler, cutout, first, count, instance);
    ++iw.brushes;
    iw.triangles += count / 3;
}

void IW_EndView(void)
{
    if (!iw.in_view) {
        ++iw.errors;
        return;
    }
    iw.in_view = false;
    GPU_EndView();
}

void IW_ViewBlend(const float rgba[4])
{
    if (!iw.in_frame || !rgba)
        ++iw.errors;
    ++iw.blends;
}

void IW_Clip(const vrect_t *rect)
{
    if (!iw.in_frame || (rect && (rect->width < 0 || rect->height < 0)))
        ++iw.errors;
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
    size_t offset;
    unsigned buffer = stream(vertices, count * 4 * sizeof(*vertices), &offset);
    s->used = frame;
    GPU_DrawQuads(buffer, offset, s - resources, s->sampler, blend, count);
    ++iw.batches;
    iw.quads += count;
}

void IW_EndFrame(qboolean present)
{
    if (!iw.in_frame) {
        ++iw.errors;
        return;
    }
    if (iw.in_view)
        IW_EndView();
    if (GPU_End(frame % IW_FRAMES, present))
        ++iw.presented;
    else if (present)
        ++iw.missed;
    iw.in_frame = false;
    ++iw.frames;
}

__attribute__((weak)) qboolean IW_ReadRGB(byte *buffer, int width, int height)
{
    return !iw.in_frame && target.color && width == target.width && height == target.height &&
        GPU_ReadRGB(buffer);
}

qboolean IW_Finish(void)
{
    return !iw.in_frame && !iw.live && !iw.errors;
}
