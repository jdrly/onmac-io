#include "quakedef.h"

viddef_t vid = {.width = 640, .height = 480};
qboolean Sys_IsDebuggerPresent(void) { return false; }
void Sys_ReportError(const char *error, ...) { abort(); }

int main(void)
{
    byte pixel[4] = {0};
    guivertex_t quad[4] = {0};
    int x, y, w, h;
    uint32_t stale = IW_Texture(1, 1, SRC_RGBA, pixel);
    if (!stale || IW_Finish())
        return 1;
    IW_Release(stale);
    if (!IW_Finish())
        return 1;

    uint32_t current = IW_Texture(1, 1, SRC_RGBA, pixel);
    uint32_t buffer = IW_Buffer(IW_VERTICES, sizeof(quad), quad);
    if (stale == current || iw.live != 2)
        return 1;
    IW_Release(stale);
    if (iw.errors != 1 || iw.live != 2)
        return 1;

    IW_BeginFrame(&x, &y, &w, &h);
    IW_DrawQuads(0, IW_ALPHA, quad, 1);
    IW_DrawQuads(buffer, IW_ALPHA, quad, 1);
    IW_DrawQuads(stale, IW_ALPHA, quad, 1);
    IW_DrawQuads(current, IW_ALPHA, NULL, 1);
    if (iw.errors != 5 || iw.batches)
        return 1;
    IW_DrawQuads(current, IW_ALPHA, quad, 1);
    IW_EndFrame();
    IW_DrawQuads(current, IW_ALPHA, quad, 1);
    IW_Release(buffer);
    IW_Release(current);
    IW_Release(current);
    if (iw.errors != 7 || iw.live || iw.batches != 1 || iw.quads != 1 || IW_Finish())
        return 1;
    puts("recorder rejected leaks, stale handles, missing bindings and out-of-frame draws");
}
