#include "../null.h"

viddef_t vid;
qboolean Sys_IsDebuggerPresent(void) { return false; }
void Sys_ReportError(const char *error, ...) { abort(); }

static byte pixel[4];
static guivertex_t quad[4];

static qboolean draw(uint32_t texture, int width)
{
    if (!IW_BeginFrame(width, 480))
        return false;
    if (texture)
        IW_DrawQuads(texture, IW_ALPHA, quad, 1);
    IW_EndFrame(true);
    return true;
}

static qboolean lifetimes(void)
{
    uint32_t idle = IW_Texture(1, 1, SRC_RGBA, pixel), late = IW_Texture(1, 1, SRC_RGBA, pixel);
    draw(idle, 640);
    draw(late, 640);
    draw(0, 640);
    if (iw.live != 4)
        return false;
    IW_Release(late);
    IW_Release(idle);
    uint32_t reused = IW_Texture(1, 1, SRC_RGBA, pixel);
    if (iw.live != 5 || reused % IW_RESOURCES == late % IW_RESOURCES || reused % IW_RESOURCES == idle % IW_RESOURCES)
        return false;
    IW_Release(reused);
    draw(0, 640);
    if (iw.live != 3)
        return false;
    draw(0, 640);
    if (iw.live != 2)
        return false;
    draw(0, 800);
    if (iw.live != 4)
        return false;
    draw(0, 800);
    if (iw.live != 4)
        return false;
    draw(0, 800);
    return iw.live == 2 && !iw.errors;
}

static qboolean frames(void)
{
    unsigned count = iw.frames, presented = iw.presented;
    if (!IW_BeginFrame(800, 480) || IW_BeginFrame(800, 480) || iw.nested != 1)
        return false;
    IW_EndFrame(false);
    null_drawable = false;
    draw(0, 800);
    null_drawable = true;
    return iw.frames == count + 2 && iw.presented == presented && iw.missed == 1 && !iw.errors;
}

int main(void)
{
    uint32_t stale = IW_Texture(1, 1, SRC_RGBA, pixel);
    if (!stale || IW_Finish())
        return 1;
    IW_Release(stale);
    if (!IW_Finish() || !lifetimes() || !frames())
        return 1;
    uint32_t held = IW_Texture(1, 1, SRC_RGBA, pixel);
    IW_BeginFrame(640, 480);
    IW_DrawQuads(held, IW_ALPHA, quad, 1);
    IW_Release(held);
    IW_Shutdown();
    if (!IW_Finish())
        return 1;

    uint32_t current = IW_Texture(1, 1, SRC_RGBA, pixel);
    uint32_t buffer = IW_Buffer(IW_VERTICES, sizeof(quad), quad);
    IW_Release(stale);
    if (iw.errors != 1 || iw.live != 2)
        return 1;
    unsigned batches = iw.batches;
    IW_BeginFrame(640, 480);
    IW_DrawQuads(0, IW_ALPHA, quad, 1);
    IW_DrawQuads(buffer, IW_ALPHA, quad, 1);
    IW_DrawQuads(stale, IW_ALPHA, quad, 1);
    IW_DrawQuads(current, IW_ALPHA, NULL, 1);
    if (iw.errors != 5 || iw.batches != batches)
        return 1;
    IW_DrawQuads(current, IW_ALPHA, quad, 1);
    IW_EndFrame(true);
    IW_DrawQuads(current, IW_ALPHA, quad, 1);
    IW_EndFrame(true);
    IW_Release(buffer);
    IW_Release(current);
    IW_Release(current);
    IW_Shutdown();
    if (iw.errors < 8 || iw.live || iw.batches != batches + 1 || IW_Finish())
        return 1;
    puts("frame ring retired resources after their last use and rejected leaks, stale handles and misuse");
}
