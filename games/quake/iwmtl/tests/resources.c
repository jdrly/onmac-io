#include "start.h"
#include "resources.h"

enum { SCALE = 8, OWNED = 64, CYCLES = 12, SETTLE = IW_FRAMES + 1 };

typedef byte rgba[4];

extern cvar_t gl_texturemode, gl_texture_anisotropy, gl_compress_textures;
extern unsigned d_8to24table_opaque[256];
extern uint32_t is_fullbright[8];
static byte *screen;

#define CHECK(condition) \
    do { \
        if (!(condition)) { \
            fprintf(stderr, "resources.c:%d: %s: live=%u errors=%u writes=%u samplers=%u\n", __LINE__, #condition, \
                iw.live, iw.errors, iw.writes, iw.samplers); \
            exit(1); \
        } \
    } while (0)

static void run(int frames)
{
    while (frames--)
        Host_Frame(0.05);
}

static void begin(void)
{
    TexMgr_ApplySettings();
    CHECK(IW_BeginFrame(vid.width, vid.height));
}

static void quad(uint32_t handle, iw_blend blend, int size, const float uv[4], unsigned color)
{
    float x = size * 2.f / vid.width - 1, y = 1 - size * 2.f / vid.height;
    guivertex_t v[4] = {
        {{-1, 1}, {uv[0], uv[1]}}, {{x, 1}, {uv[2], uv[1]}}, {{x, y}, {uv[2], uv[3]}}, {{-1, y}, {uv[0], uv[3]}},
    };
    for (int i = 0; i < 4; ++i)
        memcpy(v[i].color, &color, sizeof(color));
    IW_DrawQuads(handle, blend, v, 1);
}

static const float whole[4] = {0, 0, 1, 1};

static void show(uint32_t handle, iw_blend blend, int size, const float uv[4], unsigned background)
{
    begin();
    quad(whitetexture->handle, IW_ALPHA, vid.height, whole, background);
    quad(handle, blend, size, uv, 0xffffffff);
    IW_EndFrame(false);
    CHECK(IW_ReadRGB(screen, vid.width, vid.height) == gpu);
}

static const byte *pixel(int x, int y)
{
    return &screen[((vid.height - 1 - y) * vid.width + x) * 3];
}

static qboolean near(int a, int b, int tolerance)
{
    return abs(a - b) <= tolerance;
}

static void texels(const gltexture_t *t, int width, int height, const void *expected)
{
    rgba actual[256];
    const rgba *want = expected;
    CHECK(t->width == width && t->height == height && width * height <= Q_COUNTOF(actual));
    CHECK(IW_ReadTexture(t->handle, 0, 0, actual));
    CHECK(!memcmp(actual, want, width * height * 4));
    show(t->handle, IW_ALPHA, SCALE * q_max(width, height),
        (float[4]){0, 0, (float)q_max(width, height) / width, (float)q_max(width, height) / height}, 0xff000000);
    for (int i = 0; gpu && i < width * height; ++i) {
        const byte *color = pixel(i % width * SCALE + SCALE / 2, i / width * SCALE + SCALE / 2);
        for (int channel = 0; channel < 3; ++channel)
            CHECK(near(color[channel], (want[i][channel] * want[i][3] + 127) / 255, 1));
    }
}

static gltexture_t *load(const char *name, int width, int height, enum srcformat format, void *data, unsigned flags)
{
    return TexMgr_LoadImage(NULL, name, width, height, format, data, "", (src_offset_t)data, flags);
}

static void indexed(void)
{
    static byte source[16] = {1, 2, 3, 4, 5, 255, 7, 230, 9, 10, 11, 12, 240, 14, 15, 16};
    static byte solid[16] = {1, 2, 3, 4, 5, 6, 7, 230, 9, 10, 11, 12, 240, 14, 15, 16};
    unsigned want[16];
    CHECK(!GetBit(is_fullbright, 223) && GetBit(is_fullbright, 224));

    for (int i = 0; i < 16; ++i)
        want[i] = d_8to24table_opaque[source[i]];
    texels(load("opaque", 4, 4, SRC_INDEXED, source, TEXPREF_NEAREST), 4, 4, want);

    int sum[3] = {0};
    for (int i = 0; i < 16; ++i)
        if (i % 4 <= 2 && i / 4 <= 2 && i != 5)
            for (int channel = 0; channel < 3; ++channel)
                sum[channel] += ((const byte *)&want[i])[channel];
    want[5] = sum[0] / 8 | sum[1] / 8 << 8 | sum[2] / 8 << 16;
    texels(load("alpha", 4, 4, SRC_INDEXED, source, TEXPREF_NEAREST | TEXPREF_ALPHA), 4, 4, want);

    gltexture_t *t = load("false alpha", 4, 4, SRC_INDEXED, solid, TEXPREF_NEAREST | TEXPREF_ALPHA);
    CHECK(!(t->flags & TEXPREF_ALPHA));

    for (int i = 0; i < 16; ++i)
        want[i] = solid[i] >= 224 ? d_8to24table_opaque[solid[i]] : 0xff000000;
    texels(load("bright", 4, 4, SRC_INDEXED, solid, TEXPREF_NEAREST | TEXPREF_FULLBRIGHT), 4, 4, want);

    gltexture_t *dark = load("dark", 4, 4, SRC_INDEXED, solid, TEXPREF_NEAREST | TEXPREF_NOBRIGHT);
    gltexture_t *mask = load("mask", 4, 4, SRC_INDEXED, solid, TEXPREF_NEAREST | TEXPREF_ALPHABRIGHT);
    unsigned masked[16], full[16];
    for (int i = 0; i < 16; ++i) {
        full[i] = d_8to24table_opaque[solid[i]];
        want[i] = solid[i] >= 224 ? 0xff000000 : full[i];
        masked[i] = solid[i] >= 224 ? full[i] & 0xffffff : full[i];
    }
    texels(dark, 4, 4, want);
    texels(mask, 4, 4, masked);
    unsigned live = iw.live;
    uint32_t stale = dark->handle;
    Cvar_Set("gl_fullbrights", "0");
    CHECK(dark->handle != stale && iw.live > live);
    texels(dark, 4, 4, full);
    texels(mask, 4, 4, full);
    Cvar_Set("gl_fullbrights", "1");
    texels(dark, 4, 4, want);
    texels(mask, 4, 4, masked);
    run(SETTLE);
    CHECK(iw.live == live);

    static byte font[4] = {0, 255, 1, 2};
    CHECK(IW_ReadTexture(load("font", 2, 2, SRC_INDEXED, font, TEXPREF_NEAREST | TEXPREF_ALPHA | TEXPREF_CONCHARS)->handle,
        0, 0, want));
    CHECK(!(want[0] >> 24) && !(want[1] >> 24) && want[2] == d_8to24table_opaque[1] && want[3] == d_8to24table_opaque[2]);
}

static void padded(void)
{
    static byte source[6] = {1, 2, 3, 4, 5, 6};
    gltexture_t *t = load("padded", 3, 2, SRC_INDEXED, source, TEXPREF_NEAREST | TEXPREF_PAD);
    unsigned want[8];
    Cvar_Set("gl_max_size", "0");
    CHECK(t->width == 3 && TexMgr_PadConditional(3) == 3);
    for (int i = 0; i < 6; ++i)
        want[i] = d_8to24table_opaque[source[i]];
    texels(t, 3, 2, want);

    static rgba shrunk[8 * 8];
    memset(shrunk, 255, sizeof(shrunk));
    Cvar_Set("gl_picmip", "1");
    t = load("picmip", 8, 8, SRC_RGBA, shrunk, TEXPREF_NEAREST);
    CHECK(t->width == 4 && t->height == 4);
    memset(shrunk, 255, sizeof(shrunk));
    CHECK(load("no picmip", 8, 8, SRC_RGBA, shrunk, TEXPREF_NEAREST | TEXPREF_NOPICMIP)->width == 8);
    Cvar_Set("gl_picmip", "0");
}

static void mips(void)
{
    static const struct { int width, height; } sizes[] = {{5, 3}, {7, 1}, {1, 6}, {13, 9}, {16, 16}};
    for (int size = 0; size < Q_COUNTOF(sizes); ++size) {
        int width = sizes[size].width, height = sizes[size].height;
        rgba source[256], want[256], actual[256];
        for (int i = 0; i < width * height * 4; ++i)
            ((byte *)source)[i] = i % 4 == 3 ? 255 : i * 37 + size;
        memcpy(want, source, sizeof(want));
        gltexture_t *t = load(va("mips%d", size), width, height, SRC_RGBA, source, TEXPREF_MIPMAP);
        CHECK(!(t->flags & TEXPREF_ALPHA));
        texels(t, width, height, want);
        for (int level = 1; width > 1 || height > 1; ++level) {
            rgba next[256];
            int w = q_max(width / 2, 1), h = q_max(height / 2, 1), dx = width > 1, dy = height > 1;
            for (int y = 0; y < h; ++y)
                for (int x = 0; x < w; ++x)
                    for (int channel = 0; channel < 4; ++channel) {
                        int left = (y << dy) * width + (x << dx), right = left + dx;
                        int a = (want[left][channel] + want[left + dy * width][channel] + 1) / 2;
                        int b = (want[right][channel] + want[right + dy * width][channel] + 1) / 2;
                        next[y * w + x][channel] = (a + b + 1) / 2;
                    }
            width = w;
            height = h;
            memcpy(want, next, sizeof(want));
            CHECK(IW_ReadTexture(t->handle, 0, level, actual));
            CHECK(!memcmp(actual, want, width * height * 4));
        }
    }
}

static void layers(void)
{
    enum { SIDE = 4 };
    static unsigned faces[6][SIDE * SIDE];
    void *images[6];
    for (int face = 0; face < 6; ++face) {
        images[face] = faces[face];
        for (int i = 0; i < SIDE * SIDE; ++i)
            faces[face][i] = 0xff000000 | (face * 40 + 20) << 8 | (i % SIDE < 2 && i / SIDE < 2 ? 200 : 100);
    }
    unsigned copy[6][SIDE * SIDE];
    memcpy(copy, faces, sizeof(copy));
    Cvar_Set("gl_max_size", "2");
    gltexture_t *cube = load("cube", SIDE, SIDE, SRC_RGBA, images, TEXPREF_CUBEMAP | TEXPREF_MIPMAP | TEXPREF_ALPHA);
    gltexture_t *array = TexMgr_LoadImageEx(NULL, "array", SIDE, SIDE, 3, SRC_RGBA, (byte *)images, "", 0,
        TEXPREF_ARRAY | TEXPREF_MIPMAP);
    Cvar_Set("gl_max_size", "0");
    CHECK(cube->width == SIDE && array->width == SIDE && !memcmp(copy, faces, sizeof(copy)));
    for (int face = 0; face < 6; ++face) {
        unsigned actual[SIDE * SIDE], last;
        CHECK(IW_ReadTexture(cube->handle, face, 0, actual) && !memcmp(actual, faces[face], sizeof(actual)));
        CHECK(IW_ReadTexture(cube->handle, face, 2, &last) && last == (0xff000000u | (face * 40 + 20) << 8 | 125));
        if (face < 3) {
            CHECK(IW_ReadTexture(array->handle, face, 0, actual) && !memcmp(actual, faces[face], sizeof(actual)));
            CHECK(IW_ReadTexture(array->handle, face, 2, &last) && last == (0xff000000u | (face * 40 + 20) << 8 | 125));
        }
    }

    static const float corners[12][4] = {
        {1, .5, .5}, {-1, .5, -.5}, {-.5, 1, -.5}, {-.5, -1, .5}, {-.5, .5, 1}, {.5, .5, -1},
        {1, 0, 0, 2}, {-1, 0, 0, 2}, {0, 1, 0, 2}, {0, -1, 0, 2}, {0, 0, 1, 2}, {0, 0, -1, 2},
    };
    static const float slices[4][4] = {{.25, .25, 0}, {.75, .75, 1}, {.25, .25, 2}, {.5, .5, 1, 2}};
    float sampled[12][4];
    CHECK(probe(cube->handle, corners, sampled, 12));
    for (int i = 0; gpu && i < 12; ++i)
        CHECK(near(sampled[i][0] * 255 + .5f, i < 6 ? 200 : 125, 1) && near(sampled[i][1] * 255 + .5f, i % 6 * 40 + 20, 1));
    CHECK(probe(array->handle, slices, sampled, 4));
    static const int red[4] = {200, 100, 200, 125}, green[4] = {20, 60, 100, 60};
    for (int i = 0; gpu && i < 4; ++i)
        CHECK(near(sampled[i][0] * 255 + .5f, red[i], 1) && near(sampled[i][1] * 255 + .5f, green[i], 1));
}

static void reloading(void)
{
    static byte first[8] = {1, 2, 3, 4, 5, 6, 7, 8}, second[8] = {8, 7, 6, 5, 4, 3, 2, 1};
    static rgba colors[8] = {{1, 2, 3, 255}, {4, 5, 6, 255}, {7, 8, 9, 0}, {9, 9, 9, 255}};
    unsigned want[8], flags = TEXPREF_NEAREST | TEXPREF_OVERWRITE;
    gltexture_t *t = load("reload", 4, 2, SRC_INDEXED, first, flags);
    uint32_t handle = t->handle;
    unsigned writes = iw.writes;
    CHECK(load("reload", 4, 2, SRC_INDEXED, first, flags) == t && t->handle == handle && iw.writes == writes);
    CHECK(load("reload", 2, 4, SRC_INDEXED, first, flags) == t && t->handle != handle && t->width == 2);
    CHECK(load("reload", 4, 2, SRC_INDEXED, second, flags) == t);
    for (int i = 0; i < 8; ++i)
        want[i] = d_8to24table_opaque[second[i]];
    texels(t, 4, 2, want);
    CHECK(load("reload", 4, 2, SRC_RGBA, colors, flags) == t && t->flags & TEXPREF_ALPHA);
    texels(t, 4, 2, colors);
    CHECK(load("reload", 4, 2, SRC_INDEXED, first, flags) == t && !(t->flags & TEXPREF_ALPHA));

    byte collision[8] = {0};
    int guess = 0;
    for (unsigned short crc = CRC_Block(first, 8); CRC_Block(collision, 8) != crc; ++guess)
        memcpy(collision, &guess, sizeof(guess));
    CHECK(memcmp(collision, first, 8));
    load("reload", 4, 2, SRC_INDEXED, collision, flags);
    for (int i = 0; i < 8; ++i)
        want[i] = d_8to24table_opaque[collision[i]];
    texels(t, 4, 2, want);

    handle = t->handle;
    q_strlcpy(t->source_file, "missing", sizeof(t->source_file));
    t->source_offset = 0;
    TexMgr_ReloadImage(t, -1, -1);
    CHECK(t->handle == handle);
    q_strlcpy(t->source_file, "quake.rc", sizeof(t->source_file));
    t->source_offset = 1 << 30;
    t->flags |= TEXPREF_NOBRIGHT;
    Cvar_Set("gl_fullbrights", "0");
    CHECK(t->handle == handle);
    Cvar_Set("gl_fullbrights", "1");
    TexMgr_FreeTexture(t);
    CHECK(!TexMgr_FindTexture(NULL, "reload"));

    static const unsigned black = 0xff000000;
    texels(load("empty", 0, 0, SRC_RGBA, NULL, TEXPREF_MIPMAP), 1, 1, &black);
    texels(load("empty indexed", 0, 4, SRC_INDEXED, first, TEXPREF_PAD), 1, 1, &black);

    Cvar_Set("gl_compress_textures", "1");
    CHECK(!gl_compress_textures.value);
}

static void lightmap(void)
{
    static rgba light[4] = {{1, 2, 3, 4}, {5, 6, 7, 255}, {0, 0, 0, 0}, {255, 254, 253, 128}};
    texels(load("lightmap", 2, 2, SRC_LIGHTMAP, light, TEXPREF_ALPHA | TEXPREF_NEAREST | TEXPREF_NOPICMIP), 2, 2, light);
}

static void filters(void)
{
    static rgba ends[2] = {{0, 0, 0, 255}, {255, 255, 255, 255}};
    static const struct {
        const char *mode;
        qboolean linear;
        iw_mip mip;
    } modes[] = {
        {"GL_NEAREST", false, IW_NOMIP}, {"gl_nearest_mipmap_nearest", false, IW_NEARESTMIP},
        {"3", false, IW_LINEARMIP}, {"GL_LINEAR", true, IW_NOMIP},
        {"GL_LINEAR_MIPMAP_NEAREST", true, IW_NEARESTMIP}, {"GL_LINEAR_MIPMAP_LINEAR", true, IW_LINEARMIP},
    };
    gltexture_t *mipped = load("mipped", 2, 1, SRC_RGBA, ends, TEXPREF_MIPMAP);
    memcpy(ends[0], &(rgba){0, 0, 0, 255}, 4);
    gltexture_t *plain = load("plain", 2, 1, SRC_RGBA, ends, TEXPREF_CLAMP);
    gltexture_t *nearest = load("nearest", 2, 1, SRC_RGBA, ends, TEXPREF_NEAREST);
    gltexture_t *linear = load("linear", 2, 1, SRC_RGBA, ends, TEXPREF_LINEAR | TEXPREF_CLAMP);
    Cvar_Set("gl_texture_anisotropy", "99");
    CHECK(gl_texture_anisotropy.value == 16);
    unsigned created = 0;
    for (int pass = 0; pass < 2; ++pass) {
        for (int i = 0; i < Q_COUNTOF(modes); ++i) {
            const struct { gltexture_t *t; unsigned key; } cases[] = {
                {mipped, IW_Sampler(modes[i].linear, modes[i].mip, false, 16)},
                {plain, IW_Sampler(modes[i].linear, IW_NOMIP, true, 1)},
                {nearest, IW_Sampler(false, IW_NOMIP, false, 1)},
                {linear, IW_Sampler(true, IW_NOMIP, true, 1)},
            };
            Cvar_Set("gl_texturemode", modes[i].mode);
            for (int j = 0; j < Q_COUNTOF(cases); ++j) {
                show(cases[j].t->handle, IW_ALPHA, 64, whole, 0xff0000ff);
                CHECK(gpu || recorded_sampler() == cases[j].key);
            }
        }
        CHECK(!pass || iw.samplers == created);
        created = iw.samplers;
    }
    Cvar_Set("gl_texturemode", "GL_NEAREST_MIPMAP_LINEAR");

    static const float center[4] = {.5, .5, .5, .5}, outside[4] = {1.2, .5, 1.2, .5};
    show(linear->handle, IW_ALPHA, 64, center, 0xff0000ff);
    CHECK(!gpu || near(pixel(32, 32)[1], 127, 3));
    show(linear->handle, IW_ALPHA, 64, outside, 0xff0000ff);
    CHECK(!gpu || pixel(32, 32)[1] == 255);
    show(nearest->handle, IW_ALPHA, 64, outside, 0xff0000ff);
    CHECK(!gpu || (pixel(32, 32)[0] == 0 && pixel(32, 32)[1] == 0));

    static rgba gray = {128, 64, 255, 255};
    gltexture_t *tint = load("tint", 1, 1, SRC_RGBA, &gray, TEXPREF_NEAREST);
    show(tint->handle, IW_MULTIPLY, 64, whole, 0xffc8c8c8);
    CHECK(!gpu || (near(pixel(32, 32)[0], 100, 1) && near(pixel(32, 32)[1], 50, 1) && near(pixel(32, 32)[2], 200, 1)));
    show(tint->handle, IW_ALPHA, 64, whole, 0xffc8c8c8);
    CHECK(!gpu || (pixel(32, 32)[0] == 128 && pixel(32, 32)[1] == 64 && pixel(32, 32)[2] == 255));
}

static void detail(void)
{
    enum { SIDE = 256, LEVELS = 9, STEP = 20 };
    static rgba level_color[SIDE * SIDE];
    uint32_t ramp = IW_Texture(IW_TEXTURE, SIDE, SIDE, 1, LEVELS);
    for (int level = 0; level < LEVELS; ++level) {
        memset(level_color, level * STEP, sizeof(level_color));
        for (int i = 0; i < SIDE * SIDE; ++i)
            level_color[i][3] = 255;
        IW_WriteTexture(ramp, 0, level, level_color);
    }
    static const float even[4] = {0, 0, .25, .25}, stretched[4] = {0, 0, 4, .25};
    const struct {
        const char *bias;
        const float *uv;
        int anisotropy, low, high;
    } cases[] = {
        {"0", even, 1, 0, 4}, {"2", even, 1, 32, 48}, {"0", stretched, 1, 64, 90}, {"0", stretched, 16, 0, 40},
    };
    for (int i = 0; i < Q_COUNTOF(cases); ++i) {
        Cvar_Set("gl_lodbias", cases[i].bias);
        IW_SetSampler(ramp, IW_Sampler(true, IW_LINEARMIP, false, cases[i].anisotropy));
        show(ramp, IW_ALPHA, 64, cases[i].uv, 0xff0000ff);
        CHECK(gl_texfilter.lodbias == cases[i].bias[0] - '0');
        if (gpu)
            printf("bias %s anisotropy %d sampled level %.2f\n", cases[i].bias, cases[i].anisotropy,
                pixel(32, 32)[0] / (float)STEP);
        CHECK(!gpu || (pixel(32, 32)[0] >= cases[i].low && pixel(32, 32)[0] <= cases[i].high));
    }
    Cvar_Set("gl_lodbias", "auto");
    IW_Release(ramp);
}

static void recolor(void)
{
    qmodel_t *model = Mod_ForName("progs/player.mdl", true);
    static const byte rows[4] = {TOP_RANGE, BOTTOM_RANGE, 0, 240};
    entity_t saved = cl_entities[1];
    int colors = cl.scores[0].colors;
    cl_entities[1].model = model;
    cl_entities[1].skinnum = 99;
    static const int choices[] = {0x4d, 0xc2};
    for (int choice = 0; choice < Q_COUNTOF(choices); ++choice) {
        int shirt = choices[choice] >> 4, pants = choices[choice] & 15;
        unsigned want[64];
        for (int i = 0; i < 64; ++i) {
            int index = rows[i / 16] + i % 16;
            if (index >= TOP_RANGE && index < TOP_RANGE + 16)
                index = shirt * 16 + (shirt < 8 ? index - TOP_RANGE : 15 - (index - TOP_RANGE));
            else if (index >= BOTTOM_RANGE && index < BOTTOM_RANGE + 16)
                index = pants * 16 + (pants < 8 ? index - BOTTOM_RANGE : 15 - (index - BOTTOM_RANGE));
            want[i] = d_8to24table_opaque[index];
        }
        cl.scores[0].colors = choices[choice];
        if (choice)
            R_TranslatePlayerSkin(0);
        else
            R_TranslateNewPlayerSkin(0);
        gltexture_t *t = TexMgr_FindTexture(model, "player_0");
        CHECK(t && t->width == 8 && t->height == 8);
        texels(t, 8, 8, want);
        unsigned writes = iw.writes;
        R_TranslateNewPlayerSkin(0);
        CHECK(iw.writes == writes);
    }
    cl_entities[1] = saved;
    cl.scores[0].colors = colors;
}

static void owned(void)
{
    static qmodel_t owner;
    static rgba image[64 * 64];
    gltexture_t *t[OWNED];
    run(SETTLE);
    unsigned live = iw.live;
    for (int cycle = 0; cycle < CYCLES; ++cycle) {
        memset(image, 255 - cycle, sizeof(image));
        for (int i = 0; i < OWNED; ++i)
            t[i] = TexMgr_LoadImage(&owner, va("owned%d", i), 64, 64, SRC_RGBA, (byte *)image, "", 0, TEXPREF_MIPMAP);
        for (int frame = 0; frame < IW_FRAMES; ++frame) {
            begin();
            for (int i = 0; i < OWNED * 4; ++i)
                quad(t[i % OWNED]->handle, IW_ALPHA, vid.width, whole, 0xffffffff);
            IW_EndFrame(false);
        }
        unsigned before = iw.live;
        TexMgr_FreeTexturesForOwner(&owner);
        CHECK(iw.live == before && !TexMgr_FindTexture(&owner, "owned0"));
    }
    run(SETTLE);
    CHECK(iw.live == live && !iw.errors);
}

static void visit(const char *map)
{
    Cbuf_AddText(va("map %s\n", map));
    for (int frame = 0; frame < 100 && (cls.signon != SIGNONS || !cl.worldmodel ||
            strcmp(cl.worldmodel->name, va("maps/%s.bsp", map))); ++frame)
        run(1);
    CHECK(cls.signon == SIGNONS && cl.worldmodel && !strcmp(cl.worldmodel->name, va("maps/%s.bsp", map)));
}

static void growth(void)
{
    enum { QUADS = 2048, BATCHES = 12 };
    static guivertex_t v[4 * QUADS];
    unsigned before = iw.grown, grown = 0;
    for (int frame = 0; frame < 2 * IW_FRAMES; ++frame) {
        begin();
        quad(whitetexture->handle, IW_ALPHA, vid.height, whole, 0xff000000);
        for (int batch = 0; batch < BATCHES; ++batch) {
            float left = batch * 32.f / vid.width - 1, right = left + 32.f / vid.width, bottom = 1 - 32.f / vid.height;
            v[4 * QUADS - 4] = (guivertex_t){{left, 1}};
            v[4 * QUADS - 3] = (guivertex_t){{right, 1}};
            v[4 * QUADS - 2] = (guivertex_t){{right, bottom}};
            v[4 * QUADS - 1] = (guivertex_t){{left, bottom}};
            for (int corner = 1; corner <= 4; ++corner)
                memcpy(v[4 * QUADS - corner].color, &(rgba){100 + batch * 10, frame, 0, 255}, sizeof(rgba));
            IW_DrawQuads(whitetexture->handle, IW_ALPHA, v, QUADS);
        }
        IW_EndFrame(false);
        CHECK(iw.streamed > BATCHES * sizeof(v) && IW_ReadRGB(screen, vid.width, vid.height) == gpu);
        for (int batch = 0; gpu && batch < BATCHES; ++batch)
            CHECK(pixel(batch * 16 + 8, 8)[0] == 100 + batch * 10 && pixel(batch * 16 + 8, 8)[1] == frame);
        if (!frame)
            grown = iw.grown;
    }
    CHECK(grown > before && iw.grown == grown && !iw.errors);
}

static void maps(void)
{
    static const char *names[] = {"start", "other"};
    unsigned live[2] = {0};
    for (int cycle = 0; cycle < CYCLES; ++cycle) {
        visit(names[cycle & 1]);
        run(SETTLE);
        if (!live[cycle & 1])
            live[cycle & 1] = iw.live;
        CHECK(iw.live == live[cycle & 1] && !iw.errors);
        for (int frame = 0; frame < IW_FRAMES; ++frame) {
            int drawn = 0;
            begin();
            for (int i = 0; i < cl.worldmodel->numtextures; ++i) {
                texture_t *t = cl.worldmodel->textures[i];
                for (int copy = 0; copy < 16; ++copy) {
                    quad(t->gltexture->handle, IW_ALPHA, vid.width, whole, 0xffffffff);
                    if (t->fullbright)
                        quad(t->fullbright->handle, IW_ALPHA, vid.width, whole, 0xffffffff);
                }
                drawn += t->fullbright ? 2 : 1;
            }
            IW_EndFrame(false);
            CHECK(drawn == (cycle & 1 ? 3 : 6));
        }
    }
    CHECK(live[0] == live[1] + 3);
}

static void warm(void)
{
    run(SETTLE);
    iw_stats before = iw;
    for (int frame = 0; frame < 60; ++frame) {
        run(1);
        CHECK(dev_stats.gpu_upload > 0);
    }
    CHECK(iw.frames >= before.frames + 60 && iw.batches > before.batches);
    CHECK(iw.pipelines == before.pipelines && iw.samplers == before.samplers && iw.writes == before.writes &&
        iw.grown == before.grown && iw.live == before.live);
}

int main(int argc, char **argv)
{
    if (!start(argc, argv))
        return 1;
    run(SETTLE);
    unsigned pipelines = iw.pipelines;
    screen = malloc((size_t)vid.width * vid.height * 3);
    CHECK(screen && (pipelines > 0) == gpu);
    indexed();
    padded();
    mips();
    layers();
    reloading();
    lightmap();
    filters();
    detail();
    growth();
    maps();
    recolor();
    owned();
    warm();
    Cbuf_AddText("imagedump cube\nimagelist\n");
    run(1);
    CHECK(iw.pipelines == pipelines && !iw.errors);
    free(screen);
    iw_stats end = iw;
    finish();
    printf("textures and buffers frames=%u batches=%u pipelines=%u samplers=%u writes=%u grown=%u live=%u errors=%u\n",
        end.frames, end.batches, end.pipelines, end.samplers, end.writes, end.grown, iw.live, iw.errors);
    return !IW_Finish() || parms.errstate;
}
