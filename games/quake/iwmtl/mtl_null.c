#include "null.h"

static struct {
    unsigned color, depth;
} open, pending[IW_FRAMES];
static iw_resource targets[IW_RESOURCES];
qboolean null_drawable = true;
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
}

qboolean GPU_CreateTarget(unsigned index, iw_resource type, int width, int height)
{
    expect(!targets[index] && width > 0 && height > 0);
    targets[index] = type;
    return true;
}

void GPU_Destroy(unsigned index)
{
    for (unsigned slot = 0; slot < IW_FRAMES; ++slot)
        expect(pending[slot].color != index && pending[slot].depth != index);
    targets[index] = 0;
}

void GPU_Wait(unsigned slot)
{
    memset(&pending[slot], 0, sizeof(pending[slot]));
}

void GPU_Begin(unsigned color, unsigned depth)
{
    expect(!open.color && targets[color] == IW_COLOR && targets[depth] == IW_DEPTH);
    open.color = color;
    open.depth = depth;
    if (null_draw)
        null_draw();
}

qboolean GPU_End(unsigned slot, qboolean present)
{
    expect(open.color && !pending[slot].color);
    pending[slot] = open;
    memset(&open, 0, sizeof(open));
    return present && null_drawable;
}

qboolean GPU_ReadRGB(byte *rgb) { return false; }
