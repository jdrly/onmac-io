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
    if (iw.live != 5)
        return false;
    IW_Release(late);
    IW_Release(idle);
    uint32_t reused = texture();
    if (iw.live != 6 || reused % IW_RESOURCES == late % IW_RESOURCES || reused % IW_RESOURCES == idle % IW_RESOURCES)
        return false;
    IW_Release(reused);
    draw(0, 640);
    if (iw.live != 4)
        return false;
    draw(0, 640);
    if (iw.live != 3)
        return false;
    draw(0, 800);
    if (iw.live != 4)
        return false;
    draw(0, 800);
    if (iw.live != 4)
        return false;
    draw(0, 800);
    return iw.live == 3 && !iw.errors;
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
    return iw.live == 1 + IW_FRAMES && iw.streamed == 0 && !iw.errors;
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
    void *mapped;
    unsigned live = iw.live, errors = iw.errors, writes = iw.writes;
    for (unsigned i = 0; i < Q_COUNTOF(shapes); ++i)
        if (IW_Texture(shapes[i].type, shapes[i].width, shapes[i].height, shapes[i].layers, shapes[i].levels) ||
            iw.errors != ++errors)
            return false;
    if (IW_Buffer(IW_VERTICES, 0, pixels) || IW_Buffer(IW_INDICES, 4, NULL) || IW_Buffer(IW_STREAM, 4, pixels) ||
        IW_MapBuffer(IW_STORAGE, 0, &mapped) || IW_MapBuffer(IW_STORAGE, 4, NULL) || iw.errors != (errors += 5) || iw.live != live)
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

static struct {
    unsigned image, glow, command, first, count;
    iw_pass pass;
    float x;
} seen[8];
static unsigned drawn;

static void see(const null_call *call)
{
    if (drawn < Q_COUNTOF(seen)) {
        seen[drawn].image = call->image;
        seen[drawn].glow = call->glow;
        seen[drawn].command = call->command;
        seen[drawn].first = call->first;
        seen[drawn].count = call->count;
        seen[drawn].pass = call->pass;
        seen[drawn].x = call->instance->world[3];
    }
    ++drawn;
}

static const float matrix[16];
static gpulightbuffer_t lighting = {.slopes = {1, 1}, .zlogscale = 4, .zlogbias = -8};
static const vrect_t whole = {.width = 640, .height = 480};

static qboolean brush_frame(const iw_brushes *brushes, unsigned solid)
{
    unsigned errors = iw.errors, encoded = 0;
    drawn = 0;
    IW_BeginFrame(640, 480);
    if (brushes->call_count)
        IW_PrepareBrushes(brushes);
    IW_BeginView(&whole, matrix, &lighting, false);
    if (solid)
        IW_DrawBrushes(IW_SOLID, 0, solid);
    if (brushes->call_count > solid)
        IW_DrawBrushes(IW_CUTOUT, solid, brushes->call_count - solid);
    IW_EndView();
    encoded = iw.encoded;
    IW_EndFrame(true);
    unsigned passes = (solid > 0) + (brushes->call_count > solid);
    return iw.errors == errors && iw.brushes == brushes->call_count &&
        encoded == (iw.batched ? passes : brushes->call_count) && (!iw.batched || iw.batched == iw.brushes);
}

static const uint32_t *cell(int x, int y, int z)
{
    size_t size;
    const uint32_t *cells = Null_Contents(iw.clusters, &size);
    return cells + (z * IW_CLUSTERS_Y * IW_CLUSTERS_X + y * IW_CLUSTERS_X + x) * 2;
}

static qboolean clusters(const iw_brushes *good)
{
    static const struct { int x, y, z; unsigned low, high; } samples[] = {
        {15, 7, 15, 1, 0}, {16, 8, 16, 1, 0}, {15, 7, 14, 0, 0}, {16, 8, 17, 0, 0}, {17, 8, 15, 1, 0}, {18, 8, 15, 0, 0},
        {15, 9, 15, 0, 0}, {31, 8, 15, 2, 0}, {30, 8, 15, 2, 0}, {29, 8, 15, 0, 0}, {0, 8, 15, 0, 1u << 31},
        {0, 15, 31, 0, 0},
    };
    static float places[IW_LIGHTS][4] = {{0, 0, 64, 5}, {64, 1, 64, 6}, [IW_LIGHTS - 1] = {-64, 1, 64, 1}};
    float moved[1][4] = {{0, 0, 1024, 1}};
    uint32_t used[IW_FRAMES];
    iw_brushes b = *good;
    for (int i = 2; i < IW_LIGHTS - 1; ++i)
        memcpy(places[i], (float[]){-64, 1, 64, 0}, sizeof(*places));
    b.places = places;
    lighting.numlights = IW_LIGHTS;
    for (int i = 0; i < IW_LIGHTS; ++i)
        lighting.lights[i].radius = places[i][3];
    b.cull.framecount = 400;
    if (!brush_frame(&b, 2))
        return false;
    for (unsigned i = 0; i < Q_COUNTOF(samples); ++i) {
        const uint32_t *seen = cell(samples[i].x, samples[i].y, samples[i].z);
        if (seen[0] != samples[i].low || seen[1] != samples[i].high) {
            printf("cluster %d %d %d is %x %x\n", samples[i].x, samples[i].y, samples[i].z, seen[0], seen[1]);
            return false;
        }
    }
    used[0] = iw.clusters;
    lighting.numlights = 1;
    lighting.lights[0].radius = 1;
    b.places = moved;
    ++b.cull.framecount;
    if (!brush_frame(&b, 2) || iw.clusters == used[0] || cell(15, 7, 15)[0] || cell(15, 7, 31)[0] != 1 || cell(0, 8, 15)[1])
        return false;
    used[1] = iw.clusters;
    lighting.numlights = 0;
    b.places = NULL;
    ++b.cull.framecount;
    if (!brush_frame(&b, 2) || iw.clusters == used[0] || iw.clusters == used[1])
        return false;
    ++b.cull.framecount;
    return brush_frame(&b, 2) && iw.clusters == used[0];
}

static unsigned faces[6];

static void see_sky(const gpu_skin skins[6])
{
    for (int i = 0; i < 6; ++i)
        faces[i] = skins[i].image;
}

static qboolean skies(const iw_brushes *good, uint32_t cube)
{
    static const iw_pass passes[] = {IW_CUBE_SKY, IW_WINDY_SKY, IW_WATER_BLEND};
    uint32_t handles[6];
    iw_call call = {1, 0, 1, 0, 1};
    iw_skin skin = {cube};
    iw_brushes b = *good;
    unsigned errors = iw.errors;
    b.calls = &call;
    b.skins = &skin;
    b.call_count = 1;
    for (int i = 0; i < 6; ++i)
        handles[i] = b.faces[i] = texture();
    null_skybox = see_sky;
    for (int i = 0; i < 2 * (int)Q_COUNTOF(passes); ++i) {
        qboolean blend = i % 3 == 2;
        IW_SetBatching(i / 3);
        call.alpha = blend ? 0.5f : 1;
        skin.image = blend ? good->skins[0].image : cube;
        drawn = 0;
        memset(faces, 0, sizeof(faces));
        ++b.cull.framecount;
        IW_BeginFrame(640, 480);
        IW_PrepareBrushes(&b);
        IW_BeginView(&whole, matrix, &lighting, false);
        IW_DrawBrushes(passes[i % 3], 0, 1);
        IW_DrawSkybox();
        IW_EndFrame(true);
        if (iw.errors != errors || drawn != 1 || seen[0].pass != passes[i % 3] || seen[0].image != skin.image % IW_RESOURCES)
            return false;
        for (int face = 0; face < 6; ++face)
            if (faces[face] != handles[face] % IW_RESOURCES)
                return false;
    }
    for (int i = 0; i < 6; ++i)
        IW_Release(handles[i]);
    null_skybox = NULL;
    return iw.errors == errors;
}

static qboolean views(void)
{
    enum { MANY = 700 };
    static const glvert_t vertices[3];
    static const uint32_t indices[9];
    static const bmodel_draw_indirect_t commands[] = {{6, 1, 0}, {3, 1, 6}};
    static const bmodel_gpu_surf_t surfaces[] = {
        {.plane = {1, 0, 0, -8}, .texnum = 0, .numedges = 3, .mins = {-9, -9, -9}, .maxs = {9, 9, 9}},
        {.plane = {-1, 0, 0, -8}, .texnum = 0, .numedges = 3, .mins = {-9, -9, -9}, .maxs = {9, 9, 9}},
    };
    static const bmodel_gpu_marksurf_t marks[] = {{0, 0}, {0, 1}, {2, 0}, {4, 0}, {4, 1}, {7, 1}};
    static const byte all[] = {15}, none[] = {0}, last[] = {4}, sky[] = {8};
    static const vrect_t wide = {.x = 1, .width = 640, .height = 480}, empty;
    static iw_instance instances[3];
    static iw_call calls[MANY];
    static iw_skin skins[MANY];
    for (int i = 0; i < 3; ++i)
        instances[i].world[3] = i;
    uint32_t image = texture(), glow = texture(), light = texture(), cube = IW_Texture(IW_CUBE, 1, 1, 6, 1);
    iw_brushes good = {
        .vertices = IW_Buffer(IW_VERTICES, sizeof(vertices), vertices), .indices = IW_Buffer(IW_INDICES, sizeof(indices), indices),
        .commands = IW_Buffer(IW_STORAGE, sizeof(commands), commands), .surfaces = IW_Buffer(IW_STORAGE, sizeof(surfaces), surfaces),
        .marks = IW_Buffer(IW_STORAGE, sizeof(marks), marks), .lightmap = light, .cleared = 1, .vis = all, .vis_size = 1,
        .instances = instances, .instance_count = 3, .calls = calls, .skins = skins, .call_count = 3,
        .cull = {.planes = {[3] = -1, [7] = -1, [11] = -1, [15] = -1}, .framecount = 1}, .lights = &lighting,
    };
    for (int i = 0; i < MANY; ++i) {
        calls[i] = (iw_call){0, 0, 1, 0, 1};
        skins[i] = (iw_skin){image, 0};
    }
    calls[1] = (iw_call){1, 1, 2, 1, 1};
    skins[1].glow = glow;
    calls[2] = (iw_call){1, 2, 1, 0, 1};
    null_brush = see;
    unsigned errors = iw.errors, live = iw.live;
    for (int batching = 0; batching < 2; ++batching) {
        if (!IW_SetBatching(batching))
            return false;
        iw_brushes b = good;
        b.cull.framecount += batching * 100;
        if (!brush_frame(&b, 2) || drawn != 4 || seen[0].count != 6 || seen[0].image != image % IW_RESOURCES || seen[0].glow ||
            seen[1].count != 3 || seen[1].first != 6 || seen[1].glow != glow % IW_RESOURCES || seen[1].x != 1 ||
            seen[2].x != 2 || seen[2].pass != IW_SOLID || seen[3].pass != IW_CUTOUT || seen[3].x != 2 || seen[3].glow)
            return false;
        if (!brush_frame(&b, 2) || drawn != 3)
            return false;
        ++b.cull.framecount;
        b.cull.origin[0] = 20;
        if (!brush_frame(&b, 2) || drawn != 4 || seen[0].count != 3)
            return false;
        ++b.cull.framecount;
        b.cull.origin[0] = 0;
        b.vis = last;
        if (!brush_frame(&b, 2) || drawn != 4 || seen[0].count != 6)
            return false;
        ++b.cull.framecount;
        b.vis = none;
        if (!brush_frame(&b, 2) || drawn != 3)
            return false;
        ++b.cull.framecount;
        b.vis = sky;
        if (!brush_frame(&b, 2) || drawn != 3)
            return false;
        ++b.cull.framecount;
        b.cull.oldskyleaf = 1;
        if (!brush_frame(&b, 2) || drawn != 4 || seen[0].count != 3)
            return false;
        ++b.cull.framecount;
        b.vis = all;
        b.cull.planes[0] = 1;
        b.cull.planes[3] = 10;
        if (!brush_frame(&b, 2) || drawn != 3)
            return false;
        b.marks = b.surfaces = 0;
        ++b.cull.framecount;
        if (!brush_frame(&b, 2) || drawn != 3)
            return false;
        b.call_count = 0;
        if (!brush_frame(&b, 0) || drawn || iw.streamed != sizeof(lighting))
            return false;
        b = good;
        b.call_count = MANY;
        for (int cycle = 0; cycle < 2 * IW_FRAMES; ++cycle) {
            b.cull.framecount = 50 + batching * 100 + cycle;
            if (!brush_frame(&b, MANY / 2) || drawn != MANY + 1 || iw.live != live + 1 + 3 * IW_FRAMES)
                return false;
        }
    }
    if (iw.errors != errors || !clusters(&good) || !skies(&good, cube))
        return false;

    IW_BeginView(&whole, matrix, &lighting, false);
    IW_PrepareBrushes(&good);
    IW_BeginFrame(640, 480);
    if (IW_SetBatching(false) || iw.errors != (errors += 2))
        return false;
    IW_BeginView(&wide, matrix, &lighting, false);
    IW_BeginView(&empty, matrix, &lighting, false);
    IW_BeginView(&whole, matrix, NULL, false);
    IW_EndView();
    if (iw.errors != (errors += 4) || iw.in_view || iw.in_pass)
        return false;
    for (int broken = 0; broken < 26; ++broken) {
        iw_brushes b = good;
        iw_call call = calls[0];
        iw_skin skin = skins[0];
        b.call_count = 1;
        b.calls = &call;
        b.skins = &skin;
        switch (broken) {
        case 0: b.vertices = good.indices; break;
        case 1: b.indices = good.vertices; break;
        case 2: b.commands = good.indices; break;
        case 3: b.surfaces = 0; break;
        case 4: b.marks = image; break;
        case 5: b.lightmap = good.marks; break;
        case 6: b.cleared = 3; break;
        case 7: b.vis = NULL; break;
        case 8: b.vis_size = 0; break;
        case 9: b.instances = NULL; break;
        case 10: b.instance_count = 0; break;
        case 11: b.calls = NULL; break;
        case 12: b.skins = NULL; break;
        case 13: call.command = 2; break;
        case 14: call.count = 0; break;
        case 15: call.instance = 3; break;
        case 16: call.count = UINT32_MAX; break;
        case 17: skin.image = good.vertices; break;
        case 18: call.glow = 1; break;
        case 19: b.cleared = 0; break;
        case 20: b.lights = NULL; break;
        case 21: lighting.numlights = IW_LIGHTS + 1; break;
        case 22: lighting.numlights = 1; break;
        case 23: b.faces[0] = image; break;
        case 24: b.faces[5] = image; break;
        case 25: memcpy(b.faces, (uint32_t[]){image, image, cube, image, image, image}, sizeof(b.faces)); break;
        }
        IW_PrepareBrushes(&b);
        lighting.numlights = 0;
        if (iw.errors != ++errors)
            return false;
    }
    good.call_count = 3;
    good.cull.framecount = 500;
    IW_PrepareBrushes(&good);
    IW_PrepareBrushes(&good);
    IW_DrawBrushes(IW_SOLID, 0, 1);
    IW_BeginView(&whole, matrix, &lighting, false);
    IW_PrepareBrushes(&good);
    IW_DrawBrushes(IW_SOLID, 0, 0);
    IW_DrawBrushes(IW_SOLID, 3, 1);
    IW_DrawBrushes(IW_SOLID, 1, UINT32_MAX);
    IW_DrawBrushes(IW_PASSES, 0, 1);
    IW_DrawSkybox();
    IW_DrawQuads(image, IW_ALPHA, quad, 1);
    if (iw.errors != (errors += 9) || iw.brushes)
        return false;
    IW_DrawBrushes(IW_SOLID, 0, 3);
    IW_Release(good.vertices);
    IW_Release(good.indices);
    IW_Release(good.commands);
    IW_Release(good.surfaces);
    IW_Release(good.marks);
    IW_Release(image);
    IW_Release(glow);
    IW_Release(light);
    IW_Release(cube);
    IW_EndFrame(true);
    if (iw.errors != errors || iw.brushes != 3 || iw.in_view || iw.live < live)
        return false;
    IW_BeginFrame(640, 480);
    IW_PrepareBrushes(&good);
    IW_EndFrame(true);
    if (iw.errors != ++errors)
        return false;
    null_brush = NULL;
    for (int cycle = 0; cycle < IW_FRAMES; ++cycle)
        draw(0, 640);
    return iw.errors == errors && !iw.brushes && iw.live == 1 + 3 * IW_FRAMES && IW_SetBatching(false) &&
        iw.live == 1 + 2 * IW_FRAMES;
}

static struct {
    unsigned first, image, glow;
    iw_model_pass pass;
    qboolean weapon;
    float x;
} posed[8];
static unsigned poses;

static void see_model(const null_model_call *call)
{
    if (poses < Q_COUNTOF(posed)) {
        posed[poses].first = call->mesh->call->first;
        posed[poses].image = call->mesh->image;
        posed[poses].glow = call->mesh->call->glow ? call->mesh->glow : 0;
        posed[poses].pass = call->pass;
        posed[poses].weapon = call->weapon;
        posed[poses].x = call->instance->world[3];
    }
    ++poses;
}

static qboolean meshes(void)
{
    enum { VERTS = 3, CROWD = 20000 };
    static struct {
        meshxyz_t poses[2 * VERTS];
        meshst_t uvs[VERTS];
    } vertices;
    static const uint16_t indices[] = {0, 1, 2, 2, 1, 0};
    static iw_model crowd[CROWD];
    static const iw_point bones[2];
    unsigned uvs = offsetof(typeof(vertices), uvs), errors = iw.errors;
    uint32_t image = texture(), glow = texture(), mesh = IW_Buffer(IW_VERTICES, sizeof(vertices), &vertices);
    uint32_t corners = IW_Buffer(IW_INDICES, sizeof(indices), indices);
    const iw_model_call good = {mesh, corners, image, 0, 0, uvs, 0, 3, 0, 1, IW_MDL, false};
    iw_model_call calls[] = {good, good};
    for (int i = 0; i < CROWD; ++i)
        crowd[i] = (iw_model){.world = {1, 0, 0, i, 0, 1, 0, 0, 0, 0, 1, 0}, .alpha = 0.5f, .blend = 0.5f, .poses = {0, VERTS}, .limit = 1};
    calls[1].first = 3;
    calls[1].glow = glow;
    calls[1].instance = 1;
    calls[1].instances = 2;
    null_model = see_model;
    for (int cycle = 0; cycle < 2 * IW_FRAMES; ++cycle) {
        poses = 0;
        IW_BeginFrame(640, 480);
        IW_PrepareModels(crowd, cycle % 2 ? CROWD : 3);
        IW_BeginView(&whole, matrix, &lighting, false);
        IW_DrawModels(IW_MODEL_SOLID, calls, 2);
        IW_BeginWeapon();
        IW_DrawModels(IW_MODEL_GHOST, calls, 1);
        IW_EndView();
        IW_EndFrame(true);
        if (iw.errors != errors || iw.models != 3 || poses != 4 || posed[0].first || posed[0].glow || posed[0].weapon || posed[0].x ||
            posed[1].first != 3 || posed[1].glow != glow % IW_RESOURCES || posed[1].x != 1 || posed[2].x != 2 ||
            posed[2].pass != IW_MODEL_SOLID || posed[3].pass != IW_MODEL_GHOST || !posed[3].weapon || posed[3].image != image % IW_RESOURCES)
            return false;
    }

    IW_PrepareModels(crowd, 1);
    IW_DrawModels(IW_MODEL_SOLID, calls, 1);
    IW_BeginWeapon();
    IW_DrawLines(bones, 2, false);
    IW_BeginFrame(640, 480);
    IW_PrepareModels(NULL, 1);
    IW_PrepareModels(crowd, 0);
    IW_PrepareModels(crowd, 3);
    IW_PrepareModels(crowd, 3);
    IW_DrawModels(IW_MODEL_SOLID, calls, 1);
    IW_BeginWeapon();
    IW_BeginView(&whole, matrix, &lighting, false);
    IW_PrepareModels(crowd, 3);
    IW_DrawModels(IW_MODEL_PASSES, calls, 1);
    IW_DrawModels(IW_MODEL_SOLID, NULL, 1);
    IW_DrawModels(IW_MODEL_SOLID, calls, 0);
    IW_DrawLines(NULL, 2, false);
    IW_DrawLines(bones, 0, false);
    IW_DrawLines(bones, 1, false);
    if (iw.errors != (errors += 16) || iw.models)
        return false;
    uint32_t stale = texture();
    IW_Release(stale);
    for (int broken = 0; broken < 19; ++broken) {
        iw_model_call bad[] = {good, good};
        switch (broken) {
        case 0: bad->vertices = corners; break;
        case 1: bad->indices = mesh; break;
        case 2: bad->image = stale; break;
        case 3: bad->glow = stale; break;
        case 4: bad->image = 0; break;
        case 5: bad->verts = uvs + 4; break;
        case 6: bad->verts = sizeof(vertices); break;
        case 7: bad->count = 0; break;
        case 8: bad->count = 4; break;
        case 9: bad->first = 6; break;
        case 10: bad->first = UINT32_MAX; break;
        case 11: bad->instances = 0; break;
        case 12: bad->instance = 3; break;
        case 13: bad->instances = UINT32_MAX; break;
        case 14: bad->instance = UINT32_MAX; break;
        case 15: bad->format = IW_MODEL_FORMATS; break;
        case 16: bad->format = IW_MD5; bad->verts = 2; break;
        case 17: bad->poses = 8; break;
        case 18: bad->poses = sizeof(vertices) + 8; break;
        }
        IW_DrawModels(IW_MODEL_SOLID, bad, 2);
        if (iw.errors != ++errors || iw.models != (unsigned)broken + 1)
            return false;
    }
    IW_Release(mesh);
    IW_Release(corners);
    IW_Release(image);
    IW_Release(glow);
    IW_DrawModels(IW_MODEL_SOLID, calls, 1);
    IW_EndView();
    IW_EndFrame(true);
    IW_BeginFrame(640, 480);
    IW_BeginView(&whole, matrix, &lighting, false);
    IW_DrawModels(IW_MODEL_SOLID, calls, 1);
    IW_EndView();
    IW_EndFrame(true);
    if (iw.errors != (errors += 2))
        return false;
    null_model = NULL;
    for (int cycle = 0; cycle < IW_FRAMES; ++cycle)
        draw(0, 640);
    return iw.errors == errors && iw.live == 1 + IW_FRAMES;
}

static qboolean states(void)
{
    static const struct {
        iw_pipeline pipeline;
        iw_layout layout;
        iw_mixing mixing[IW_TARGETS];
        iw_depth depth;
    } wanted[] = {
        {IW_WORLD_SOLID, IW_PLAIN, {IW_REPLACE}, IW_DEPTH_TEST}, {IW_BATCH_CUTOUT, IW_DIRECT, {IW_REPLACE}, IW_DEPTH_TEST},
        {IW_WORLD_WATER, IW_DIRECT, {IW_REPLACE}, IW_DEPTH_TEST}, {IW_WORLD_WATER_BLEND, IW_PLAIN, {IW_MIX}, IW_DEPTH_READ},
        {IW_BATCH_LIT_WATER_BLEND, IW_VEILED, {IW_DISCARD, IW_SUM, IW_FADE}, IW_DEPTH_VEIL},
        {IW_WORLD_SOLID_BLEND, IW_VEILED, {IW_DISCARD, IW_SUM, IW_FADE}, IW_DEPTH_VEIL},
        {IW_BATCH_CUTOUT_BLEND, IW_PLAIN, {IW_MIX}, IW_DEPTH_READ}, {IW_WORLD_SKY_MASK, IW_DIRECT, {IW_DISCARD}, IW_DEPTH_MASK},
        {IW_SKYBOX, IW_PLAIN, {IW_REPLACE}, IW_DEPTH_SKYBOX}, {IW_MD3_BLEND, IW_DIRECT, {IW_MIX}, IW_DEPTH_READ},
        {IW_MD5_CUTOUT_BLEND, IW_VEILED, {IW_DISCARD, IW_SUM, IW_FADE}, IW_DEPTH_VEIL},
        {IW_SPRITE, IW_DIRECT, {IW_REPLACE}, IW_DEPTH_TEST}, {IW_PARTICLE_SQUARE, IW_PLAIN, {IW_REPLACE}, IW_DEPTH_TEST},
        {IW_PARTICLE_ROUND, IW_PLAIN, {IW_MIX}, IW_DEPTH_READ},
        {IW_PARTICLE_ROUND, IW_VEILED, {IW_DISCARD, IW_SUM, IW_FADE}, IW_DEPTH_VEIL},
        {IW_RESOLVE, IW_DIRECT, {IW_MIX}, IW_DEPTH_RESOLVE}, {IW_LINES, IW_DIRECT, {IW_MIX}, IW_DEPTH_IGNORE},
        {IW_GUI_ALPHA, IW_DIRECT, {IW_MIX}, IW_DEPTH_IGNORE}, {IW_GUI_MULTIPLY, IW_PLAIN, {IW_SCALE}, IW_DEPTH_IGNORE},
        {IW_PRESENT, IW_OUTPUT, {IW_REPLACE}, IW_DEPTH_IGNORE}, {IW_PRESENT_DITHERED, IW_OUTPUT, {IW_REPLACE}, IW_DEPTH_IGNORE},
        {IW_VIEW_BLEND, IW_PLAIN, {IW_MIX}, IW_DEPTH_IGNORE}, {IW_VIEW_BLEND, IW_DIRECT, {IW_MIX}, IW_DEPTH_IGNORE},
        {IW_VIEW_SCALE, IW_FLAT, {IW_REPLACE}, IW_DEPTH_IGNORE}, {IW_VIEW_WARP, IW_FLAT, {IW_REPLACE}, IW_DEPTH_IGNORE},
        {IW_GUI_ALPHA, IW_FLAT, {IW_MIX}, IW_DEPTH_IGNORE}, {IW_GUI_MULTIPLY, IW_FLAT, {IW_SCALE}, IW_DEPTH_IGNORE},
    };
    static const struct {
        iw_pipeline pipeline;
        iw_layout layout;
    } absent[] = {
        {IW_RESOLVE, IW_PLAIN}, {IW_RESOLVE, IW_VEILED}, {IW_PRESENT, IW_PLAIN}, {IW_PRESENT, IW_FLAT}, {IW_GUI_ALPHA, IW_OUTPUT},
        {IW_VIEW_BLEND, IW_FLAT}, {IW_VIEW_WARP, IW_PLAIN}, {IW_VIEW_SCALE, IW_OUTPUT}, {IW_WORLD_SOLID, IW_FLAT}, {IW_WORLD_SOLID, IW_VEILED}, {IW_SPRITE, IW_VEILED},
        {IW_WORLD_WATER_BLEND, IW_DIRECT}, {IW_PARTICLE_SQUARE, IW_VEILED}, {IW_MDL_SOLID, IW_VEILED},
    };
    for (unsigned i = 0; i < Q_COUNTOF(wanted); ++i) {
        qboolean ok = IW_HasLayout(wanted[i].pipeline, wanted[i].layout) &&
            IW_DepthMode(wanted[i].pipeline, wanted[i].layout) == wanted[i].depth;
        for (unsigned target = 0; ok && target < IW_TARGETS; ++target)
            ok = IW_Mixing(wanted[i].pipeline, wanted[i].layout, target) == wanted[i].mixing[target];
        if (!ok) {
            printf("wrong state %u\n", i);
            return false;
        }
    }
    for (unsigned i = 0; i < Q_COUNTOF(absent); ++i)
        if (IW_HasLayout(absent[i].pipeline, absent[i].layout))
            return false;
    for (iw_depth mode = 0; mode < IW_DEPTHS; ++mode) {
        const iw_depth_rule *rule = &iw_depth_rules[mode];
        unsigned char touched = rule->set | rule->clear;
        if (touched != (mode == IW_DEPTH_MASK ? 1 : mode == IW_DEPTH_VEIL || mode == IW_DEPTH_RESOLVE ? 2 : 0) ||
            rule->equal != (mode == IW_DEPTH_SKYBOX ? 1 : mode == IW_DEPTH_RESOLVE ? 2 : 0) ||
            rule->write != (mode == IW_DEPTH_TEST || mode == IW_DEPTH_MASK) || rule->set & ~IW_STENCIL_REFERENCE)
            return false;
    }
    return IW_ModelDepth(IW_MODEL_SHEER, IW_DIRECT) == IW_DEPTH_TEST && IW_ModelDepth(IW_MODEL_GHOST, IW_PLAIN) == IW_DEPTH_READ &&
        IW_ModelDepth(IW_MODEL_GHOST, IW_VEILED) == IW_DEPTH_VEIL;
}

static char steps[16];
static unsigned stepped;

static void see_step(char step)
{
    if (stepped < sizeof(steps) - 1)
        steps[stepped++] = step;
    steps[stepped] = 0;
}

static void see_mark(null_step step) { see_step("wvr"[step]); }
static void see_sprites(const null_sprite_call *call) { see_step(call->decal ? 'D' : 'S'); }
static void see_points(const null_point_call *call) { see_step(!call->size ? 'L' : null_bound.layout == IW_VEILED ? 'P' : 'p'); }

static qboolean veils(void)
{
    static const iw_corner corners[4];
    static const iw_point points[2];
    unsigned errors = iw.errors;
    uint32_t image = texture();
    null_mark = see_mark;
    null_sprites = see_sprites;
    null_points = see_points;
    for (int cycle = 0; cycle < 2 * IW_FRAMES; ++cycle) {
        qboolean layered = cycle % 2 == 0;
        stepped = 0;
        IW_BeginFrame(640, 480);
        if (iw.layered || iw.veiling || iw.sprites || iw.particles || iw.lines)
            return false;
        IW_BeginView(&whole, matrix, &lighting, layered);
        IW_DrawSprites(image, corners, 1, false);
        IW_DrawSprites(image, corners, 1, true);
        IW_DrawParticles(points, 2, 1, false);
        if (layered)
            IW_BeginVeils();
        IW_DrawParticles(points, 1, 1, true);
        if (layered)
            IW_ResolveVeils();
        IW_BeginWeapon();
        IW_DrawLines(points, 2, false);
        IW_EndView();
        IW_DrawQuads(image, IW_MULTIPLY, quad, 1);
        IW_EndFrame(true);
        if (strcmp(steps, layered ? "SDpvPrwL" : "SDppwL") || iw.layered != layered || iw.sprites != 2 || iw.particles != 3 ||
            iw.lines != 1 || iw.errors != errors)
            return false;
    }
    stepped = 0;
    draw(0, 640);
    if (stepped || iw.layered || iw.streamed || iw.errors != errors)
        return false;

    IW_BeginVeils();
    IW_ResolveVeils();
    IW_DrawSprites(image, corners, 1, false);
    IW_DrawParticles(points, 1, 1, true);
    IW_BeginFrame(640, 480);
    IW_BeginView(&whole, matrix, &lighting, false);
    IW_BeginVeils();
    IW_ResolveVeils();
    IW_DrawSprites(0, corners, 1, false);
    IW_DrawSprites(image, NULL, 1, false);
    IW_DrawSprites(image, corners, 0, false);
    IW_DrawParticles(NULL, 1, 1, false);
    IW_DrawParticles(points, 0, 1, false);
    IW_DrawParticles(points, 1, 0, false);
    IW_EndView();
    IW_BeginView(&whole, matrix, &lighting, true);
    IW_EndFrame(true);
    if (iw.errors != (errors += 13) || iw.sprites || iw.particles)
        return false;
    IW_BeginFrame(640, 480);
    IW_DrawQuads(image, IW_ALPHA, quad, 1);
    IW_BeginView(&whole, matrix, &lighting, true);
    IW_EndFrame(true);
    IW_BeginFrame(640, 480);
    IW_BeginView(&whole, matrix, &lighting, true);
    IW_ResolveVeils();
    IW_DrawParticles(points, 1, 1, true);
    IW_BeginVeils();
    IW_BeginVeils();
    IW_DrawSprites(image, corners, 1, false);
    IW_DrawParticles(points, 1, 1, false);
    IW_DrawLines(points, 2, true);
    IW_BeginWeapon();
    IW_ResolveVeils();
    IW_BeginVeils();
    IW_BeginWeapon();
    IW_BeginWeapon();
    IW_EndFrame(true);
    if (iw.errors != (errors += 10) || iw.sprites || iw.particles || iw.lines)
        return false;
    IW_BeginFrame(640, 480);
    IW_BeginView(&whole, matrix, &lighting, true);
    IW_BeginVeils();
    stepped = 0;
    IW_EndFrame(true);
    if (iw.errors != ++errors || strcmp(steps, "r") || iw.veiling)
        return false;
    null_mark = NULL;
    null_sprites = NULL;
    null_points = NULL;
    IW_Release(image);
    for (int cycle = 0; cycle <= IW_FRAMES; ++cycle)
        draw(0, 640);
    return iw.errors == errors && iw.live == 1 + IW_FRAMES;
}

static qboolean samples(void)
{
    static const struct { float wanted; unsigned fitted; } counts[] = {
        {0, 1}, {1, 1}, {-3, 1}, {2, 2}, {3, 4}, {4, 4}, {8, 4}, {1e9, 4}, {NAN, 1},
    };
    for (unsigned i = 0; i < Q_COUNTOF(counts); ++i) {
        IW_SetSamples(counts[i].wanted);
        draw(0, 640);
        if (IW_FitSamples(counts[i].wanted) != counts[i].fitted || iw.samples != counts[i].fitted || null_samples != counts[i].fitted)
            return false;
    }
    null_unsupported = 2;
    if (IW_FitSamples(1) != 1 || IW_FitSamples(2) != 1 || IW_FitSamples(4) != 4)
        return false;
    null_unsupported = 4;
    if (IW_FitSamples(2) != 2 || IW_FitSamples(4) != 2)
        return false;
    null_unsupported = 0;
    IW_BeginFrame(640, 480);
    IW_SetSamples(4);
    if (IW_BeginFrame(640, 480) || iw.samples != 1)
        return false;
    IW_EndFrame(true);
    draw(0, 640);
    qboolean ok = iw.samples == 4 && null_samples == 4;
    IW_SetSamples(1);
    return ok;
}

static qboolean looks(void)
{
    enum { WORLD, LIT_WATER, OTHER, MODEL, KINDS };
    static const iw_pipeline kinds[KINDS] = {IW_BATCH_CUTOUT, IW_WORLD_LIT_WATER, IW_BATCH_WATER, IW_MD5_SOLID};
    static const struct {
        softemu_t mode;
        float banding, warp;
        unsigned dither[KINDS], affine;
    } cases[] = {
        {SOFTEMU_OFF, -1, -1, {0, 0, 0, 0}, 0}, {SOFTEMU_OFF, 1, 1, {2, 0, 0, 1}, 1}, {SOFTEMU_FINE, -1, -1, {0, 0, 0, 0}, 0},
        {SOFTEMU_COARSE, -1, -1, {1, 1, 1, 1}, 0}, {SOFTEMU_COARSE, 1, 0, {2, 1, 1, 1}, 0},
        {SOFTEMU_BANDED, -1, -1, {2, 2, 0, 1}, 1}, {SOFTEMU_BANDED, 0, 0, {1, 2, 0, 0}, 0},
    };
    for (unsigned i = 0; i < Q_COUNTOF(cases); ++i) {
        IW_SetLook(cases[i].mode, cases[i].banding, cases[i].warp);
        draw(0, 640);
        for (int kind = 0; kind < KINDS; ++kind)
            if (IW_Dither(kinds[kind], null_look) != cases[i].dither[kind] || null_look >> IW_LOOK_AFFINE != cases[i].affine) {
                printf("wrong look %u\n", i);
                return false;
            }
    }
    IW_SetLook(SOFTEMU_OFF, -1, -1);
    draw(0, 640);
    return !null_look;
}

static qboolean lenses(void)
{
    static const vrect_t rect = {10, 20, 321, 200};
    static const float tint[4] = {1, 0.5, 0.25, 0.4};
    static const struct {
        int scale, samples;
        qboolean warp, tinted, quads;
        iw_pipeline drawn;
    } cases[] = {
        {1, 1, false, false, true, 0}, {1, 4, false, true, true, IW_VIEW_BLEND}, {2, 1, false, true, true, IW_VIEW_SCALE},
        {3, 4, false, false, false, IW_VIEW_SCALE}, {1, 1, true, true, false, IW_VIEW_WARP}, {4, 4, true, false, true, IW_VIEW_WARP},
    };
    uint32_t image = texture();
    unsigned errors = iw.errors, live = iw.live;
    for (unsigned i = 0; i < Q_COUNTOF(cases); ++i) {
        const typeof(*cases) *c = &cases[i];
        qboolean apart = c->drawn >= IW_VIEW_SCALE;
        IW_SetSamples(c->samples);
        IW_BeginFrame(640, 480);
        IW_SetLens(c->scale, c->warp, 7);
        IW_BeginView(&rect, matrix, &lighting, true);
        IW_EndView();
        if (c->tinted)
            IW_ViewBlend(tint);
        if (c->quads)
            IW_DrawQuads(image, IW_ALPHA, quad, 1);
        IW_EndFrame(true);
        const null_frame *last = &null_last;
        vrect_t view = apart ? (vrect_t){0, 0, rect.width / c->scale, rect.height / c->scale} : rect;
        if (iw.errors != errors || iw.composited != apart || last->passes != 1u + apart || last->drawn != c->drawn ||
            last->blended != c->tinted || memcmp(&last->view, &view, sizeof(view)) || (c->quads && null_bound.layout != (apart ? IW_FLAT : IW_DIRECT)) ||
            (c->drawn && memcmp(&last->rect, &rect, sizeof(rect))) || (c->tinted && memcmp(last->lens.blend, tint, sizeof(tint))) ||
            (apart && (last->lens.time != 7 || last->lens.warp != (c->warp ? 1.0f / 256 : 0) || last->lens.aspect != 321.0f / 200 ||
                last->lens.smooth != (c->warp && c->samples > 1)))) {
            printf("wrong lens %u\n", i);
            return false;
        }
    }
    IW_SetLens(1, false, 0);
    IW_ViewBlend(tint);
    IW_BeginFrame(640, 480);
    IW_ViewBlend(tint);
    IW_SetLens(0, false, 0);
    IW_SetLens(2, false, 0);
    IW_BeginView(&rect, matrix, &lighting, false);
    IW_SetLens(1, false, 0);
    IW_ViewBlend(tint);
    IW_EndView();
    IW_BeginView(&rect, matrix, &lighting, false);
    IW_EndFrame(true);
    if (iw.errors != errors + 7 || null_last.passes != 2 || null_last.blended)
        return false;
    IW_BeginFrame(640, 480);
    IW_DrawQuads(image, IW_ALPHA, quad, 1);
    IW_SetLens(1, true, 0);
    IW_BeginView(&rect, matrix, &lighting, false);
    IW_EndFrame(true);
    if (iw.errors != errors + 8 || null_last.passes != 1)
        return false;
    for (int scale = 1; scale <= 2; ++scale) {
        IW_BeginFrame(640, 480);
        IW_SetLens(scale, false, 0);
        IW_BeginView(&rect, matrix, &lighting, false);
        IW_EndView();
        if (scale > 1)
            IW_DrawQuads(image, IW_ALPHA, quad, 1);
        else
            IW_ViewBlend(tint);
        IW_ViewBlend(tint);
        IW_EndFrame(true);
        if (iw.errors != errors + 8 + scale || null_last.blended != (scale == 1))
            return false;
    }
    IW_Release(image);
    IW_SetSamples(1);
    for (int cycle = 0; cycle <= IW_FRAMES; ++cycle)
        draw(0, 640);
    if (iw.live != live)
        return false;
    draw(0, 800);
    for (int cycle = 0; cycle <= IW_FRAMES; ++cycle)
        draw(0, 640);
    return iw.live == live - 1;
}

static qboolean outputs(void)
{
    static unsigned colors[2][IW_PALETTE_SIZE];
    static const struct {
        iw_grade grade;
        int palette;
        softemu_metric_t metric;
        iw_pipeline pipeline;
        unsigned tables, remaps;
    } cases[] = {
        {{1, 1}, -1, 0, IW_PRESENT, 0, 0}, {{0.8, 1}, -1, 0, IW_PRESENT_GRADED, 0, 0}, {{1, 1.5, 0, 1}, -1, 0, IW_PRESENT_GRADED, 0, 0},
        {{1, 1}, 0, SOFTEMU_METRIC_NAIVE, IW_PRESENT_PALETTE, 1, 0}, {{1, 1, 0.1, 0.5}, 0, SOFTEMU_METRIC_NAIVE, IW_PRESENT_DITHERED, 1, 0},
        {{0.8, 1}, 0, SOFTEMU_METRIC_NAIVE, IW_PRESENT_PALETTE, 1, 1}, {{0.8, 1, 0.1}, 0, SOFTEMU_METRIC_NAIVE, IW_PRESENT_DITHERED, 1, 1},
        {{0.8, 1.2}, 0, SOFTEMU_METRIC_NAIVE, IW_PRESENT_PALETTE, 1, 2}, {{1, 1, 0, 1, {1, 0, 0, 0.5}}, 0, SOFTEMU_METRIC_NAIVE, IW_PRESENT_PALETTE, 1, 3},
        {{1, 1}, 0, SOFTEMU_METRIC_NAIVE, IW_PRESENT_PALETTE, 1, 3}, {{1, 1, 0, 1, {1, 0, 0, 0.5}}, 0, SOFTEMU_METRIC_NAIVE, IW_PRESENT_PALETTE, 1, 3},
        {{1, 1, 0, 1, {1, 0, 0, 0.5}}, 0, SOFTEMU_METRIC_RIEMERSMA, IW_PRESENT_PALETTE, 2, 4}, {{1, 1}, -1, 0, IW_PRESENT, 2, 4},
        {{1, 1, 0, 1, {1, 0, 0, 0.5}}, 0, SOFTEMU_METRIC_RIEMERSMA, IW_PRESENT_PALETTE, 2, 4},
        {{1, 1, 0, 1, {1, 0, 0, 0.5}}, 1, SOFTEMU_METRIC_RIEMERSMA, IW_PRESENT_PALETTE, 3, 5},
    };
    unsigned errors = iw.errors, live = iw.live, tables = iw.tables, remaps = iw.remaps;
    for (int i = 0; i < IW_PALETTE_SIZE; ++i) {
        colors[0][i] = 0xff000000 | i * 0x10101;
        colors[1][i] = 0xff000000 | i;
    }
    for (unsigned i = 0; i < Q_COUNTOF(cases); ++i) {
        const typeof(*cases) *c = &cases[i];
        qboolean plain = c->grade.gamma == 1 && c->grade.contrast == 1 && !c->grade.blend[3];
        IW_BeginFrame(640, 480);
        IW_SetOutput(&c->grade, c->palette < 0 ? NULL : colors[c->palette], c->metric);
        IW_EndFrame(true);
        const gpu_output *seen = &null_last.output;
        if (iw.errors != errors || seen->pipeline != c->pipeline || memcmp(&seen->grade, &c->grade, sizeof(c->grade)) ||
            iw.tables - tables != c->tables || iw.remaps - remaps != c->remaps || !seen->palette != (c->palette < 0) ||
            !seen->colors != (c->palette < 0 || !plain) || (seen->colors && memcmp(seen->colors, colors[c->palette], sizeof(*colors))) ||
            iw.live != live + (i > 2)) {
            printf("wrong output %u\n", i);
            return false;
        }
    }
    IW_SetOutput(&cases[0].grade, NULL, 0);
    IW_BeginFrame(640, 480);
    IW_SetOutput(NULL, NULL, 0);
    IW_SetOutput(&cases[0].grade, colors[0], SOFTEMU_METRIC_COUNT);
    IW_SetOutput(&cases[0].grade, NULL, 0);
    IW_EndFrame(true);
    return iw.errors == errors + 3 && null_last.output.pipeline == IW_PRESENT;
}

static vrect_t clipped;
static void see_quads(const null_quad_call *call) { clipped = call->clip; }

static qboolean clips(void)
{
    static const struct { vrect_t from, to; } cases[] = {
        {{10, 20, 30, 40}, {10, 20, 30, 40}},
        {{-10, -20, 30, 40}, {0, 0, 20, 20}},
        {{630, 470, 30, 40}, {630, 470, 10, 10}},
        {{-5, 100, INT_MAX, 1}, {0, 100, 640, 1}},
        {{1, 1, INT_MAX, INT_MAX}, {1, 1, 639, 479}},
        {{640, 0, 10, 10}}, {{0, -10, 10, 10}}, {{INT_MIN, INT_MIN, 5, 5}}, {{INT_MAX, INT_MAX, INT_MAX, INT_MAX}}, {{5, 5, 0, 9}}, {{5, 5, 9, -9}},
        {{100, 100, INT_MIN, INT_MIN}},
    };
    static const vrect_t whole = {.width = 640, .height = 480};
    uint32_t image = texture();
    unsigned errors = iw.errors;
    IW_Clip(NULL);
    if (iw.errors != ++errors)
        return false;
    null_quads = see_quads;
    for (unsigned i = 0; i < countof(cases); ++i) {
        unsigned batches = iw.batches, visible = cases[i].to.width > 0;
        memset(&clipped, 0, sizeof(clipped));
        IW_BeginFrame(640, 480);
        IW_Clip(&cases[i].from);
        IW_DrawQuads(image, IW_ALPHA, quad, 1);
        if (iw.batches != batches + visible || memcmp(&clipped, &cases[i].to, sizeof(clipped)))
            return false;
        if (i % 2)
            IW_Clip(NULL);
        else {
            IW_EndFrame(true);
            IW_BeginFrame(640, 480);
        }
        IW_DrawQuads(image, IW_ALPHA, quad, 1);
        IW_EndFrame(true);
        if (iw.errors != errors || memcmp(&clipped, &whole, sizeof(clipped)))
            return false;
    }
    null_quads = NULL;
    IW_Release(image);
    return true;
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
    if (!meshes())
        return 1;
    IW_Shutdown();
    if (!states() || !veils() || !samples() || !clips() || !looks() || !lenses() || !outputs())
        return 1;
    IW_Shutdown();
    if (iw.live)
        return 1;
    puts("frame ring retired resources after their last use and rejected leaks, stale handles, invalid ranges and misuse, and drew each lens, blend and output once");
}
