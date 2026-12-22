#include "null.h"

enum { OPEN = 1 << IW_FRAMES, DRAWS = 4096 };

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
    unsigned color, count;
    draw draws[DRAWS];
} open, pending[IW_FRAMES];
static qboolean samplers[IW_SAMPLERS];
qboolean null_drawable = true;
unsigned null_sampler;
void (*null_draw)(void);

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
        expect(!pending[slot].color);
    memset(samplers, 0, sizeof(samplers));
}

static void create(unsigned index, iw_resource type, size_t size)
{
    expect(!objects[index].type && !objects[index].busy);
    objects[index].type = type;
    objects[index].size = size;
    objects[index].data = size ? calloc(1, size) : NULL;
}

qboolean GPU_CreateTarget(unsigned index, iw_resource type, int width, int height)
{
    expect(width > 0 && height > 0);
    create(index, type, 0);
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
    pending[slot].color = pending[slot].count = 0;
    for (unsigned index = 0; index < IW_RESOURCES; ++index)
        objects[index].busy &= ~(1u << slot);
}

void GPU_Begin(unsigned color, unsigned depth)
{
    expect(!open.color && objects[color].type == IW_COLOR && objects[depth].type == IW_DEPTH);
    open.color = color;
    objects[color].busy |= OPEN;
    objects[depth].busy |= OPEN;
    if (null_draw)
        null_draw();
}

void GPU_DrawQuads(unsigned stream, size_t offset, unsigned texture, unsigned sampler, iw_blend blend, int count)
{
    draw d = {.stream = stream, .offset = offset, .size = count * 4 * sizeof(guivertex_t)};
    expect(open.color && objects[stream].type == IW_STREAM && objects[texture].type == IW_TEXTURE &&
        samplers[sampler] && !(offset & 15) && offset + d.size <= objects[stream].size);
    expect(open.count < DRAWS);
    if (open.count < DRAWS) {
        d.hash = checksum(&d);
        open.draws[open.count++] = d;
    }
    objects[stream].busy |= OPEN;
    objects[texture].busy |= OPEN;
    null_sampler = sampler;
}

qboolean GPU_End(unsigned slot, qboolean present)
{
    expect(open.color && !pending[slot].color);
    pending[slot].color = open.color;
    pending[slot].count = open.count;
    memcpy(pending[slot].draws, open.draws, open.count * sizeof(draw));
    open.color = open.count = 0;
    for (unsigned index = 0; index < IW_RESOURCES; ++index)
        if (objects[index].busy & OPEN)
            objects[index].busy ^= OPEN | 1u << slot;
    return present && null_drawable;
}

qboolean GPU_ReadRGB(byte *rgb) { return false; }
