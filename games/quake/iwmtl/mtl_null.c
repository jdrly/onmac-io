#include "quakedef.h"

iw_stats iw;

typedef struct {
    uint32_t handle;
    unsigned next;
    iw_resource type;
} slot;

static slot resources[8192];
static unsigned first_free, next_slot = 1;

static uint32_t allocate(iw_resource type)
{
    unsigned index = first_free ? first_free : next_slot++;
    if (index >= Q_COUNTOF(resources))
        Sys_Error("iwmtl resource capacity exceeded");
    slot *s = &resources[index];
    first_free = s->next;
    s->next = 0;
    s->type = type;
    s->handle |= index;
    ++iw.live;
    return s->handle;
}

static slot *lookup(uint32_t handle)
{
    unsigned index = handle % Q_COUNTOF(resources);
    slot *s = &resources[index];
    return index && s->handle == handle ? s : NULL;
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
    s->handle = handle - (s - resources) + Q_COUNTOF(resources);
    s->next = first_free;
    first_free = s - resources;
    --iw.live;
}

uint32_t IW_Buffer(iw_resource type, size_t size, const void *data)
{
    if (!data || !size || (type != IW_VERTICES && type != IW_INDICES)) {
        ++iw.errors;
        return 0;
    }
    return allocate(type);
}

uint32_t IW_Texture(int width, int height, enum srcformat format, const byte *pixels)
{
    if (width <= 0 || height <= 0 || format > SRC_RGBA || !pixels) {
        ++iw.errors;
        return 0;
    }
    return allocate(IW_TEXTURE);
}

void IW_BeginFrame(int *x, int *y, int *width, int *height)
{
    if (iw.in_frame)
        ++iw.errors;
    iw.in_frame = true;
    *x = *y = 0;
    *width = vid.width;
    *height = vid.height;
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
    ++iw.batches;
    iw.quads += count;
}

void IW_EndFrame(void)
{
    if (!iw.in_frame)
        ++iw.errors;
    iw.in_frame = false;
    ++iw.frames;
}

__attribute__((weak)) qboolean IW_ReadRGB(byte *buffer, int width, int height)
{
    return false;
}

qboolean IW_Finish(void)
{
    return !iw.in_frame && !iw.live && !iw.errors;
}
