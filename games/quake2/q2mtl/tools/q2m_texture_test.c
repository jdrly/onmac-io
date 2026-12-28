/*
Copyright (C) 2026 QL on Mac contributors

This program is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2 of the License, or
(at your option) any later version.
*/

#include "q2m_backend.h"

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define MAX_TEXTURE_SIZE 4096
#define Q_assert(x) assert(x)
#define GL_GrayScaleTexture(...) ((void)0)
#define GL_LightScaleTexture(...) ((void)0)
#define GL_ColorInvertTexture(...) ((void)0)
#define GL_TextureHasAlpha(...) false
#define FS_AllocTempMem malloc

typedef uint8_t byte;
typedef enum { IT_WALL, IT_SKIN } imagetype_t;
typedef enum { IF_NONE, IF_TRANSPARENT, IF_OPAQUE } imageflags_t;
typedef struct { int integer; } cvar_t;

static cvar_t picmip, *gl_picmip = &picmip, *gl_downsample_skins = &picmip;
static struct { int max_texture_size; } gl_config = { MAX_TEXTURE_SIZE };
static int upload_width, upload_height;
static bool upload_alpha;

static int Cvar_ClampInteger(const cvar_t *var, int min, int max)
{
    return var->integer < min ? min : var->integer > max ? max : var->integer;
}

#include "process_level.h"

static void check_level(int width, int height, int shift, int want_w, int want_h, byte first, byte last)
{
    size_t count = (size_t)width * (size_t)height;
    byte *data = malloc(count * 4u);
    int w = 0, h = 0;
    bool temp = false;

    assert(data);
    for (size_t i = 0; i < count * 4u; i++)
        data[i] = (byte)(i / 4u * 16u);
    picmip.integer = shift;
    byte *out = process_level(data, width, height, IT_WALL, IF_NONE, &w, &h, &temp);
    const byte *end = out + (size_t)w * (size_t)h * 4u - 4u;
    if (w != want_w || h != want_h || upload_width != w || upload_height != h ||
        upload_alpha || out[0] != first || end[0] != last) {
        fprintf(stderr, "%dx%d >> %d: got %dx%d %u..%u, want %dx%d %u..%u\n",
                width, height, shift, w, h, out[0], end[0], want_w, want_h, first, last);
        exit(EXIT_FAILURE);
    }
    if (temp)
        free(out);
    free(data);
}

static void test_post_binding_dies_with_texture(void)
{
    assert(q2m_device_init(NULL, 64, 64, 1));
    uint32_t scene = q2m_tex_alloc();
    q2m_tex_bind_post(scene, Q2M_POST_SCENE, Q2M_SAMPLER_LINEAR_CLAMP_NOMIP);
    q2m_tex_free(scene);

    const uint32_t texel = 0;
    uint32_t reused = q2m_tex_alloc();
    assert(reused == scene);
    q2m_tex_define(reused, Q2M_TEX_STATIC, 1, 1, 1, Q2M_SAMPLER_LINEAR_CLAMP_NOMIP);
    assert(q2m_post_targets(0, 0, false));
    q2m_tex_upload_level(reused, 0, &texel, 1, 1);
    assert(!q2m_take_error("reused post texture"));
    q2m_device_shutdown();
}

int main(void)
{
    check_level(4, 4, 1, 2, 2, 40, 200);
    check_level(8, 1, 1, 4, 1, 8, 104);
    check_level(1, 8, 1, 1, 4, 8, 104);
    check_level(8, 2, 2, 2, 1, 88, 152);
    check_level(1, 1, 3, 1, 1, 0, 0);
    test_post_binding_dies_with_texture();
    puts("q2m texture test passed");
    return 0;
}
