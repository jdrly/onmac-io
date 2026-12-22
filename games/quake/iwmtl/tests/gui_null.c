#include "gui.h"
#include "../null.h"

enum { DRAWN = 256, CORNERS = 1 << 16 };

extern gltexture_t *char_texture, *scrap_texture;
static null_quad_call drawn[DRAWN];
static guivertex_t corners[CORNERS];
static unsigned draws, used;
static float *screen;
static int width, height;

static void clear(void) { draws = used = 0; }

static int wrap(int value, int size, qboolean clamp)
{
    return clamp ? CLAMP(0, value, size - 1) : (value % size + size) % size;
}

static void fetch(const byte *texels, int across, int down, unsigned sampler, float u, float v, float color[4])
{
    qboolean linear = sampler & 1, clamp = (sampler & 8) != 0;
    float x = u * across - linear * 0.5f, y = v * down - linear * 0.5f;
    int left = floorf(x), top = floorf(y);
    float right = linear ? x - left : 0, bottom = linear ? y - top : 0;
    for (int channel = 0; channel < 4; ++channel) {
        color[channel] = 0;
        for (int corner = 0; corner < 4; ++corner) {
            float weight = (corner & 1 ? right : 1 - right) * (corner & 2 ? bottom : 1 - bottom);
            const byte *texel = texels + (wrap(top + (corner >> 1), down, clamp) * across + wrap(left + (corner & 1), across, clamp)) * 4;
            color[channel] += weight * texel[channel] / 255;
        }
    }
}

static void paint(const guivertex_t *v, const null_quad_call *call)
{
    int across, down;
    size_t size;
    const byte *texels = Null_Contents(call->image, &size);
    Null_Size(call->image, &across, &down);
    float left = (v[0].pos[0] + 1) * width / 2, right = (v[1].pos[0] + 1) * width / 2;
    float top = (1 - v[0].pos[1]) * height / 2, bottom = (1 - v[2].pos[1]) * height / 2;
    const vrect_t *clip = &call->clip;
    for (int y = clip->y; y < clip->y + clip->height; ++y) {
        float t = (y + 0.5f - top) / (bottom - top);
        if (!(t >= 0 && t < 1))
            continue;
        for (int x = clip->x; x < clip->x + clip->width; ++x) {
            float s = (x + 0.5f - left) / (right - left), color[4];
            if (!(s >= 0 && s < 1))
                continue;
            fetch(texels, across, down, call->sampler, LERP(v[0].uv[0], v[1].uv[0], s), LERP(v[0].uv[1], v[2].uv[1], t), color);
            float *pixel = &screen[(y * width + x) * 3], alpha = color[3] * v->color[3] / 255;
            for (int channel = 0; channel < 3; ++channel) {
                float source = color[channel] * v->color[channel] / 255;
                pixel[channel] = call->blend == IW_MULTIPLY ? pixel[channel] * source : LERP(pixel[channel], source, alpha);
            }
        }
    }
}

static void add(const null_quad_call *call)
{
    unsigned count = call->count * 4;
    if (draws == DRAWN || count > CORNERS - used)
        Sys_Error("too many draws");
    drawn[draws] = *call;
    drawn[draws++].vertices = memcpy(corners + used, call->vertices, count * sizeof(*corners));
    used += count;
}

static const char *kind(unsigned image)
{
    return image == char_texture->handle % IW_RESOURCES ? "text" : image == scrap_texture->handle % IW_RESOURCES ? "scrap" :
        image == whitetexture->handle % IW_RESOURCES ? "fill" : "picture";
}

void prepare(void)
{
    null_draw = clear;
    null_quads = add;
}

void report_draws(FILE *json)
{
    fprintf(json, ",\"draws\":[");
    for (unsigned i = 0; i < draws; ++i)
        fprintf(json, "%s[\"%s\",%u,%d,[%d,%d,%d,%d]]", i ? "," : "", kind(drawn[i].image), drawn[i].count, drawn[i].blend, drawn[i].clip.x,
            drawn[i].clip.y, drawn[i].clip.width, drawn[i].clip.height);
    fprintf(json, "]");
}

double gpu_time(void) { return 0; }

qboolean IW_ReadRGB(byte *rgb, int across, int down)
{
    size_t size = (size_t)across * down * 3;
    if (iw.in_frame)
        return false;
    width = across;
    height = down;
    screen = realloc(screen, size * sizeof(*screen));
    for (size_t i = 0; i < size; ++i)
        screen[i] = i % 3 == 2;
    for (unsigned i = 0; i < draws; ++i)
        for (unsigned quad = 0; quad < drawn[i].count; ++quad)
            paint(drawn[i].vertices + quad * 4, &drawn[i]);
    for (int y = height; y--;)
        for (int i = 0; i < width * 3; ++i)
            *rgb++ = CLAMP(0.f, screen[y * width * 3 + i], 1.f) * 255 + 0.5f;
    return true;
}
