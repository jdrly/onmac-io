#include "../null.h"

viddef_t vid;
qboolean Sys_IsDebuggerPresent(void) { return false; }
void Sys_ReportError(const char *error, ...) { abort(); }

static byte pixel[4];
static guivertex_t quad[4];

static uint32_t texture(void)
{
    uint32_t handle = IW_Texture(IW_TEXTURE, 1, 1, 1, 1);
    IW_WriteTexture(handle, 0, 0, pixel);
    return handle;
}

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
    uint32_t idle = texture(), late = texture();
    draw(idle, 640);
    draw(late, 640);
    draw(0, 640);
    if (iw.live != 6)
        return false;
    IW_Release(late);
    IW_Release(idle);
    uint32_t reused = texture();
    if (iw.live != 7 || reused % IW_RESOURCES == late % IW_RESOURCES || reused % IW_RESOURCES == idle % IW_RESOURCES)
        return false;
    IW_Release(reused);
    draw(0, 640);
    if (iw.live != 5)
        return false;
    draw(0, 640);
    if (iw.live != 4)
        return false;
    draw(0, 800);
    if (iw.live != 6)
        return false;
    draw(0, 800);
    if (iw.live != 6)
        return false;
    draw(0, 800);
    return iw.live == 4 && !iw.errors;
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

static qboolean samplers(void)
{
    qboolean seen[IW_SAMPLERS] = {false};
    unsigned count = 0;
    for (int linear = 0; linear < 2; ++linear)
        for (iw_mip mip = IW_NOMIP; mip <= IW_LINEARMIP; ++mip)
            for (int clamp = 0; clamp < 2; ++clamp)
                for (int anisotropy = 1; anisotropy <= IW_MAX_ANISOTROPY; ++anisotropy, ++count) {
                    unsigned key = IW_Sampler(linear, mip, clamp, anisotropy);
                    if (key >= IW_SAMPLERS || seen[key])
                        return false;
                    seen[key] = true;
                }
    unsigned nearest = IW_Sampler(false, IW_NOMIP, false, 1), smooth = IW_Sampler(true, IW_LINEARMIP, true, 16);
    uint32_t a = texture(), b = texture();
    unsigned created = iw.samplers;
    IW_SetSampler(a, smooth);
    IW_SetSampler(b, smooth);
    if (count != 192 || iw.samplers != created + 1 || IW_Sampler(true, IW_LINEARMIP, true, 99) != smooth)
        return false;
    draw(a, 640);
    if (null_sampler != smooth)
        return false;
    IW_SetSampler(a, nearest);
    draw(a, 640);
    qboolean ok = null_sampler == nearest && iw.samplers == created + 1 && !iw.errors;
    IW_Release(a);
    IW_Release(b);
    return ok;
}

static qboolean streaming(void)
{
    enum { QUADS = 2048, BATCHES = 12 };
    static guivertex_t quads[4 * QUADS];
    uint32_t image = texture();
    unsigned grown = 0;
    for (int cycle = 0; cycle < 3 * IW_FRAMES; ++cycle) {
        IW_BeginFrame(640, 480);
        for (int batch = 0; batch < BATCHES; ++batch) {
            memset(quads, cycle * BATCHES + batch, sizeof(quads));
            IW_DrawQuads(image, IW_ALPHA, quads, QUADS - batch);
        }
        IW_EndFrame(true);
        if (!cycle)
            grown = iw.grown;
        if (!grown || iw.grown != grown || iw.streamed <= 1 << 20 || iw.streamed > BATCHES * sizeof(quads))
            return false;
    }
    IW_Release(image);
    for (int cycle = 0; cycle <= IW_FRAMES; ++cycle)
        draw(0, 640);
    return iw.live == 2 + IW_FRAMES && iw.streamed == 0 && !iw.errors;
}

static qboolean ranges(void)
{
    static const struct { iw_resource type; int width, height, layers, levels; } shapes[] = {
        {IW_TEXTURE, 4, 4, 1, 33}, {IW_TEXTURE, 4, 4, 1, 257},
        {IW_TEXTURE, 0, 1, 1, 1}, {IW_TEXTURE, 1, -1, 1, 1}, {IW_TEXTURE, 16385, 1, 1, 1}, {IW_TEXTURE, 1, 16385, 1, 1},
        {IW_TEXTURE, 4, 4, 2, 1}, {IW_TEXTURE, 4, 4, 1, 0}, {IW_TEXTURE, 4, 4, 1, 4}, {IW_CUBE, 4, 2, 6, 1},
        {IW_CUBE, 4, 4, 1, 1}, {IW_ARRAY, 4, 4, 0, 1}, {IW_ARRAY, 4, 4, 2049, 1}, {IW_COLOR, 4, 4, 1, 1},
        {IW_VERTICES, 4, 4, 1, 1},
    };
    static byte pixels[5 * 3 * 4];
    unsigned live = iw.live, errors = iw.errors, writes = iw.writes;
    for (unsigned i = 0; i < Q_COUNTOF(shapes); ++i)
        if (IW_Texture(shapes[i].type, shapes[i].width, shapes[i].height, shapes[i].layers, shapes[i].levels) ||
            iw.errors != ++errors)
            return false;
    if (IW_Buffer(IW_VERTICES, 0, pixels) || IW_Buffer(IW_INDICES, 4, NULL) || IW_Buffer(IW_STREAM, 4, pixels) ||
        iw.errors != (errors += 3) || iw.live != live)
        return false;

    uint32_t array = IW_Texture(IW_ARRAY, 5, 3, 2, 3), image = texture(), buffer = IW_Buffer(IW_INDICES, 4, pixels);
    ++writes;
    static const struct { int layer, level; } levels[] = {{-1, 0}, {2, 0}, {0, -1}, {0, 3}};
    for (unsigned i = 0; i < Q_COUNTOF(levels); ++i) {
        IW_WriteTexture(array, levels[i].layer, levels[i].level, pixels);
        if (IW_ReadTexture(array, levels[i].layer, levels[i].level, pixels) || iw.errors != (errors += 2))
            return false;
    }
    IW_WriteTexture(array, 0, 0, NULL);
    IW_WriteTexture(buffer, 0, 0, pixels);
    IW_SetSampler(buffer, 0);
    IW_SetSampler(array, IW_SAMPLERS);
    IW_SetSampler(array, 6);
    if (iw.errors != (errors += 5) || iw.writes != writes)
        return false;
    IW_WriteTexture(array, 1, 2, pixels);
    draw(image, 640);
    IW_WriteTexture(image, 0, 0, pixels);
    draw(array, 640);
    qboolean ok = iw.errors == errors + 2 && iw.writes == writes + 1;
    IW_Release(array);
    IW_Release(image);
    IW_Release(buffer);
    return ok;
}

static qboolean views(void)
{
    static const glvert_t vertices[3];
    static const uint32_t indices[] = {0, 1, 2, 2, 1, 0};
    static const float matrix[16];
    static const iw_instance instances[2];
    static const vrect_t whole = {.width = 640, .height = 480}, wide = {.x = 1, .width = 640, .height = 480}, empty;
    uint32_t image = texture(), brush = IW_Buffer(IW_VERTICES, sizeof(vertices), vertices);
    uint32_t order = IW_Buffer(IW_INDICES, sizeof(indices), indices), marks = IW_Buffer(IW_STORAGE, 4, indices);
    unsigned errors = iw.errors, live = iw.live;
    IW_BeginView(&whole, matrix);
    IW_BeginFrame(640, 480);
    IW_BeginView(&wide, matrix);
    IW_BeginView(&empty, matrix);
    IW_BindBrushes(brush, order, image, instances, 2);
    IW_EndView();
    if (iw.errors != (errors += 5) || iw.in_view)
        return false;
    IW_BeginView(&whole, matrix);
    IW_DrawBrush(image, false, 0, 3, 0);
    IW_BindBrushes(order, brush, image, instances, 2);
    IW_BindBrushes(marks, order, image, instances, 2);
    IW_BindBrushes(brush, order, brush, instances, 2);
    IW_BindBrushes(brush, order, image, instances, 0);
    IW_BindBrushes(brush, order, image, instances, 2);
    IW_DrawBrush(image, false, 3, 6, 0);
    IW_DrawBrush(image, false, UINT32_MAX - 2, 3, 0);
    IW_DrawBrush(image, false, 0, 4, 0);
    IW_DrawBrush(image, false, 0, 0, 0);
    IW_DrawBrush(image, false, 0, 3, 2);
    IW_DrawBrush(brush, false, 0, 3, 0);
    IW_DrawQuads(image, IW_ALPHA, quad, 1);
    if (iw.errors != (errors += 12) || iw.brushes)
        return false;
    IW_DrawBrush(image, false, 0, 6, 0);
    IW_DrawBrush(image, true, 3, 3, 1);
    IW_Release(brush);
    IW_Release(order);
    IW_Release(marks);
    IW_Release(image);
    IW_EndFrame(true);
    if (iw.errors != errors || iw.brushes != 2 || iw.triangles != 3 || iw.in_view || iw.live < live - 1)
        return false;
    for (int cycle = 0; cycle < IW_FRAMES; ++cycle)
        draw(0, 640);
    return iw.errors == errors && !iw.brushes && iw.live == 3;
}

int main(void)
{
    uint32_t stale = texture();
    if (!stale || IW_Finish())
        return 1;
    IW_Release(stale);
    if (!IW_Finish() || !lifetimes() || !frames() || !samplers() || !streaming())
        return 1;
    uint32_t held = texture();
    IW_BeginFrame(640, 480);
    IW_DrawQuads(held, IW_ALPHA, quad, 1);
    IW_Release(held);
    IW_Shutdown();
    if (!IW_Finish())
        return 1;

    uint32_t current = texture();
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
    if (!ranges())
        return 1;
    IW_Shutdown();
    if (!views())
        return 1;
    IW_Shutdown();
    if (iw.live)
        return 1;
    puts("frame ring retired resources after their last use and rejected leaks, stale handles, invalid ranges and misuse");
}
