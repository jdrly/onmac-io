#include "gpu.h"

iw_stats iw;

typedef struct {
    uint64_t used;
    uint32_t handle;
    unsigned next;
    iw_resource type;
} slot;

static slot resources[IW_RESOURCES];
static unsigned first_free, next_slot = 1;
static unsigned retired[IW_FRAMES];
static uint64_t frame = IW_FRAMES;
static struct {
    unsigned color, depth;
    int width, height;
} target;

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

uint32_t IW_Buffer(iw_resource type, size_t size, const void *data)
{
    if (!data || !size || (type != IW_VERTICES && type != IW_INDICES)) {
        ++iw.errors;
        return 0;
    }
    return resources[allocate(type)].handle;
}

uint32_t IW_Texture(int width, int height, enum srcformat format, const byte *pixels)
{
    if (width <= 0 || height <= 0 || format > SRC_RGBA || !pixels) {
        ++iw.errors;
        return 0;
    }
    return resources[allocate(IW_TEXTURE)].handle;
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
    GPU_Begin(target.color, target.depth);
    return true;
}

void IW_View(const refdef_t *view)
{
    if (!iw.in_frame || !view || view->vrect.width <= 0 || view->vrect.height <= 0)
        ++iw.errors;
    ++iw.views;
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
    if (!iw.in_frame || !s || s->type != IW_TEXTURE || !vertices || count <= 0 ||
        (blend != IW_ALPHA && blend != IW_MULTIPLY)) {
        ++iw.errors;
        return;
    }
    s->used = frame;
    ++iw.batches;
    iw.quads += count;
}

void IW_EndFrame(qboolean present)
{
    if (!iw.in_frame) {
        ++iw.errors;
        return;
    }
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
