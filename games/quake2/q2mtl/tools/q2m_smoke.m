/*
Copyright (C) 2026 QL on Mac contributors

This program is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2 of the License, or
(at your option) any later version.
*/

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>

#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "q2m_backend.h"
#include "q2m_cmd.h"

extern int q2m_present_active_thread_count(void);

#define Q2M_SMOKE_DEPTHMASK_FALSE   (1ULL << 0)
#define Q2M_SMOKE_DEPTHTEST_DISABLE (1ULL << 1)
#define Q2M_SMOKE_CULL_DISABLE      (1ULL << 2)
#define Q2M_SMOKE_BLEND_BLEND       (1ULL << 3)
#define Q2M_SMOKE_BLEND_ADD         (1ULL << 4)
#define Q2M_SMOKE_BLEND_MODULATE    (1ULL << 5)
#define Q2M_SMOKE_ALPHATEST_ENABLE  (1ULL << 6)
#define Q2M_SMOKE_TEXTURE_REPLACE   (1ULL << 7)
#define Q2M_SMOKE_SCROLL_ENABLE     (1ULL << 8)
#define Q2M_SMOKE_LIGHTMAP_ENABLE   (1ULL << 9)
#define Q2M_SMOKE_WARP_ENABLE       (1ULL << 10)
#define Q2M_SMOKE_INTENSITY_ENABLE  (1ULL << 11)
#define Q2M_SMOKE_DEFAULT_SKY       (1ULL << 14)
#define Q2M_SMOKE_MESH_MD2          (1ULL << 16)
#define Q2M_SMOKE_MESH_MD5          (1ULL << 17)
#define Q2M_SMOKE_MESH_LERP         (1ULL << 18)
#define Q2M_SMOKE_MESH_SHELL        (1ULL << 19)
#define Q2M_SMOKE_MESH_SHADE        (1ULL << 20)
#define Q2M_SMOKE_BLOOM_GENERATE    (1ULL << 29)
#define Q2M_SMOKE_BLOOM_OUTPUT      (1ULL << 30)
#define Q2M_SMOKE_BLOOM_SHELL       (1ULL << 31)
#define Q2M_SMOKE_BLUR_GAUSS        (1ULL << 32)
#define Q2M_SMOKE_BLUR_BOX          (1ULL << 33)
#define Q2M_SMOKE_2D_BASE           (Q2M_SMOKE_DEPTHMASK_FALSE | Q2M_SMOKE_DEPTHTEST_DISABLE | Q2M_SMOKE_CULL_DISABLE)
#define U32_SMOKE_WHITE             0xffffffffu

typedef struct {
    float    x, y;
    float    s, t;
    uint32_t rgba;
} Q2mSmokeVert2D;

_Static_assert(sizeof(Q2mSmokeVert2D) == 20, "VA_2D vertex must be 20 bytes");

typedef struct {
    float    x, y, z;
    float    s, t;
    uint32_t rgba;
} Q2mSmokeVertEffect;

_Static_assert(sizeof(Q2mSmokeVertEffect) == 24, "VA_EFFECT vertex must be 24 bytes");

typedef struct {
    float    x, y, z;
    uint32_t rgba;
    float    s, t;
    float    lms, lmt;
} Q2mSmokeVert3D;

_Static_assert(sizeof(Q2mSmokeVert3D) == 32, "VA_3D vertex must be 32 bytes");

typedef struct {
    int16_t  pos[3];
    uint8_t  norm[2];
} Q2mSmokeMd2Vert;

_Static_assert(sizeof(Q2mSmokeMd2Vert) == 8, "MD2 vertex must be 8 bytes");

typedef struct {
    float    normal[3];
    uint16_t start;
    uint16_t count;
} Q2mSmokeMd5Vert;

_Static_assert(sizeof(Q2mSmokeMd5Vert) == 16, "MD5 vertex must be 16 bytes");

typedef struct {
    float    pos[3];
    float    bias;
} Q2mSmokeMd5Weight;

_Static_assert(sizeof(Q2mSmokeMd5Weight) == 16, "MD5 weight must be 16 bytes");

typedef struct {
    float    pos[4];
    float    axis[3][4];
} Q2mSmokeJoint;

_Static_assert(sizeof(Q2mSmokeJoint) == 64, "Q2mSmokeJoint must be 64 bytes");

typedef struct {
    float    oldscale[4];
    float    newscale[4];
    float    translate[4];
    float    shadedir[4];
    float    color[4];
    float    pad_0[4];
    float    pad_1;
    float    pad_2;
    float    pad_3;
    uint32_t weight_ofs;
    uint32_t jointnum_ofs;
    float    shellscale;
    float    backlerp;
    float    frontlerp;
} Q2mSmokeMeshBlock;

_Static_assert(sizeof(Q2mSmokeMeshBlock) == 128, "Q2mSmokeMeshBlock must be 128 bytes");

typedef struct {
    float   m_vp[16];
    float   m_model[16];
    union {
        float             m_sky[2][16];
        Q2mSmokeMeshBlock mesh;
    };
    float   time;
    float   modulate;
    float   add;
    float   intensity;
    float   intensity2;
    float   fog_sky_factor;
    float   w_amp[2];
    float   w_phase[2];
    float   scroll[2];
    float   fog_color[4];
    float   heightfog_start[4];
    float   heightfog_end[4];
    float   heightfog_density;
    float   heightfog_falloff;
    float   pad_4[2];
    float   vieworg[4];
} Q2mSmokeUniforms;

_Static_assert(sizeof(Q2mSmokeUniforms) == Q2M_UNIFORM_BLOCK_BYTES, "Q2mSmokeUniforms must be 384 bytes");
_Static_assert(offsetof(Q2mSmokeUniforms, mesh.weight_ofs) == Q2M_UBO_WEIGHT_OFS, "weight_ofs offset");
_Static_assert(offsetof(Q2mSmokeUniforms, mesh.jointnum_ofs) == Q2M_UBO_JOINTNUM_OFS, "jointnum_ofs offset");

static uint32_t pack_rgba(uint8_t r, uint8_t g, uint8_t b, uint8_t a)
{
    return (uint32_t)r | ((uint32_t)g << 8) | ((uint32_t)b << 16) | ((uint32_t)a << 24);
}

static void fill_ortho_uniforms(Q2mSmokeUniforms *u, float xmin, float xmax,
                                float ymin, float ymax, float znear, float zfar)
{
    memset(u, 0, sizeof(*u));
    float width = xmax - xmin;
    float height = ymax - ymin;
    float depth = zfar - znear;
    float glProj[16] = { 0 };

    glProj[0]  = 2.0f / width;
    glProj[12] = -(xmax + xmin) / width;
    glProj[5]  = 2.0f / height;
    glProj[13] = -(ymax + ymin) / height;
    glProj[10] = -2.0f / depth;
    glProj[14] = -(zfar + znear) / depth;
    glProj[15] = 1.0f;

    memcpy(u->m_vp, glProj, sizeof(glProj));
    for (int col = 0; col < 4; col++)
        u->m_vp[col * 4 + 2] = 0.5f * glProj[col * 4 + 2] + 0.5f * glProj[col * 4 + 3];

    u->m_model[0] = 1.0f;
    u->m_model[5] = 1.0f;
    u->m_model[10] = 1.0f;
    u->m_model[15] = 1.0f;
    u->modulate = 1.0f;
    u->intensity = 1.0f;
    u->intensity2 = 1.0f;
}

static void draw_quad_2d(float x, float y, float w, float h,
                         float s1, float t1, float s2, float t2,
                         uint32_t color, uint32_t texId, uint64_t stateBits)
{
    Q2mSmokeVert2D verts[4] = {
        { x,     y,     s1, t1, color },
        { x + w, y,     s2, t1, color },
        { x + w, y + h, s2, t2, color },
        { x,     y + h, s1, t2, color },
    };
    static const uint32_t indices[6] = { 0, 2, 3, 0, 1, 2 };

    q2m_cmd_set_layout(Q2M_LAYOUT_VA_2D, Q2M_VS_GENERIC);
    q2m_cmd_set_state(stateBits);
    q2m_cmd_set_textures(texId, 0, 0, 0);
    q2m_cmd_bind_stream_ring(0, verts, sizeof(verts), 4);
    q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U32, indices, 6);
}

static uint32_t make_solid_static_tex(uint8_t r, uint8_t g, uint8_t b, uint8_t a)
{
    uint32_t texId = q2m_tex_alloc();
    if (!texId)
        return 0;
    uint32_t pixel = pack_rgba(r, g, b, a);
    q2m_tex_define(texId, Q2M_TEX_STATIC, 1, 1, 1, Q2M_SAMPLER_NEAREST_CLAMP_NOMIP);
    q2m_tex_upload_level(texId, 0, &pixel, 1, 1);
    return texId;
}

static bool check_rgba_pixel(const uint8_t *buf, size_t stride, int x, int y,
                             uint8_t r, uint8_t g, uint8_t b, uint8_t a)
{
    const uint8_t *p = buf + (size_t)y * stride + (size_t)x * 4u;
    return p[0] == r && p[1] == g && p[2] == b && p[3] == a;
}

static bool check_rgba_near(const uint8_t *buf, size_t stride, int x, int y,
                            uint8_t r, uint8_t g, uint8_t b, int tol)
{
    const uint8_t *p = buf + (size_t)y * stride + (size_t)x * 4u;
    int dr = (int)p[0] - (int)r;
    int dg = (int)p[1] - (int)g;
    int db = (int)p[2] - (int)b;
    if (dr < 0) dr = -dr;
    if (dg < 0) dg = -dg;
    if (db < 0) db = -db;
    return dr <= tol && dg <= tol && db <= tol;
}

static bool check_rgb_pixel(const uint8_t *buf, size_t stride, int x, int y,
                            uint8_t r, uint8_t g, uint8_t b)
{
    const uint8_t *p = buf + (size_t)y * stride + (size_t)x * 3u;
    return p[0] == r && p[1] == g && p[2] == b;
}

static bool scene_clear_color_exact(void)
{
    const int w = 64, h = 64;
    const float rgba[4] = { 51.0f / 255.0f, 153.0f / 255.0f, 204.0f / 255.0f, 1.0f };

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, rgba);
    const q2m_frame_t *frame = q2m_cmd_frame_end();
    uint64_t serial = q2m_frame_submit(frame);
    if (serial == 0) {
        fprintf(stderr, "FAIL clear_color_exact: serial == 0\n");
        return false;
    }

    uint8_t *rgbaBuf = (uint8_t *)calloc((size_t)w * (size_t)h * 4u, 1);
    uint8_t *rgbBuf = (uint8_t *)calloc((size_t)w * (size_t)h * 3u, 1);
    bool ok = true;

    if (!rgbaBuf || !rgbBuf ||
        q2m_read_pixels(0, 0, w, h, 4, false, rgbaBuf) != 0 ||
        q2m_read_pixels(0, 0, w, h, 3, false, rgbBuf) != 0) {
        fprintf(stderr, "FAIL clear_color_exact: read_pixels failed\n");
        ok = false;
    }

    for (int y = 0; ok && y < h; y++) {
        for (int x = 0; x < w; x++) {
            if (!check_rgba_pixel(rgbaBuf, (size_t)w * 4u, x, y, 51, 153, 204, 255) ||
                !check_rgb_pixel(rgbBuf, (size_t)w * 3u, x, y, 51, 153, 204)) {
                const uint8_t *p = rgbaBuf + (size_t)y * (size_t)w * 4u + (size_t)x * 4u;
                fprintf(stderr, "FAIL clear_color_exact: pixel (%d,%d) got (%u,%u,%u,%u)\n",
                        x, y, p[0], p[1], p[2], p[3]);
                ok = false;
                break;
            }
        }
    }

    free(rgbaBuf);
    free(rgbBuf);
    return ok;
}

static bool scene_orientation_top_left(void)
{
    const int w = 64, h = 64;
    const float blue[4] = { 0.0f, 0.0f, 1.0f, 1.0f };
    const float red[4] = { 1.0f, 0.0f, 0.0f, 1.0f };

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, blue);
    q2m_cmd_set_scissor(true, 0, 0, 16, 16);
    q2m_clear_quad(true, false, false, red);
    q2m_cmd_set_scissor(false, 0, 0, 0, 0);
    const q2m_frame_t *frame = q2m_cmd_frame_end();
    q2m_frame_submit(frame);

    uint8_t *rgbaBuf = (uint8_t *)calloc((size_t)w * (size_t)h * 4u, 1);
    bool ok = rgbaBuf && q2m_read_pixels(0, 0, w, h, 4, false, rgbaBuf) == 0;
    if (!ok) {
        fprintf(stderr, "FAIL orientation_top_left: read_pixels failed\n");
        free(rgbaBuf);
        return false;
    }

    size_t stride = (size_t)w * 4u;
    if (!check_rgba_pixel(rgbaBuf, stride, 0, 0, 255, 0, 0, 255) ||
        !check_rgba_pixel(rgbaBuf, stride, 15, 15, 255, 0, 0, 255) ||
        !check_rgba_pixel(rgbaBuf, stride, 16, 0, 0, 0, 255, 255) ||
        !check_rgba_pixel(rgbaBuf, stride, 0, 16, 0, 0, 255, 255) ||
        !check_rgba_pixel(rgbaBuf, stride, w - 1, 0, 0, 0, 255, 255) ||
        !check_rgba_pixel(rgbaBuf, stride, 0, h - 1, 0, 0, 255, 255) ||
        !check_rgba_pixel(rgbaBuf, stride, w - 1, h - 1, 0, 0, 255, 255)) {
        fprintf(stderr, "FAIL orientation_top_left: top-left marker did not land at (0..15, 0..15)\n");
        ok = false;
    }

    free(rgbaBuf);
    return ok;
}

static bool scene_readback_bottom_up(void)
{
    const int w = 64, h = 64;
    size_t rgbStride = (size_t)w * 3u;
    size_t rgbaStride = (size_t)w * 4u;
    uint8_t *rgbBuf = (uint8_t *)calloc(rgbStride * (size_t)h, 1);
    uint8_t *rgbaBuf = (uint8_t *)calloc(rgbaStride * (size_t)h, 1);
    uint8_t *subBuf = (uint8_t *)calloc(8u * 8u * 4u, 1);

    bool ok = rgbBuf && rgbaBuf && subBuf &&
              q2m_read_pixels(0, 0, w, h, 3, true, rgbBuf) == 0 &&
              q2m_read_pixels(0, 0, w, h, 4, true, rgbaBuf) == 0 &&
              q2m_read_pixels(12, 12, 8, 8, 4, true, subBuf) == 0;

    if (ok) {
        if (!check_rgb_pixel(rgbBuf, rgbStride, 0, h - 1, 255, 0, 0) ||
            !check_rgb_pixel(rgbBuf, rgbStride, 15, h - 16, 255, 0, 0) ||
            !check_rgb_pixel(rgbBuf, rgbStride, 0, 0, 0, 0, 255) ||
            !check_rgb_pixel(rgbBuf, rgbStride, w - 1, h - 1, 0, 0, 255) ||
            !check_rgba_pixel(rgbaBuf, rgbaStride, 0, h - 1, 255, 0, 0, 255) ||
            !check_rgba_pixel(rgbaBuf, rgbaStride, 0, 0, 0, 0, 255, 255) ||
            !check_rgba_pixel(subBuf, 32u, 0, 7, 255, 0, 0, 255) ||
            !check_rgba_pixel(subBuf, 32u, 3, 4, 255, 0, 0, 255) ||
            !check_rgba_pixel(subBuf, 32u, 4, 7, 0, 0, 255, 255) ||
            !check_rgba_pixel(subBuf, 32u, 0, 3, 0, 0, 255, 255)) {
            fprintf(stderr, "FAIL readback_bottom_up: bottom-up row mapping mismatch\n");
            ok = false;
        }
    } else {
        fprintf(stderr, "FAIL readback_bottom_up: read_pixels failed\n");
    }

    free(rgbBuf);
    free(rgbaBuf);
    free(subBuf);
    return ok;
}

static bool scene_resize_and_row_align(void)
{
    const int w = 65, h = 33;
    const float color[4] = { 17.0f / 255.0f, 136.0f / 255.0f, 221.0f / 255.0f, 1.0f };

    q2m_device_resize(w, h);
    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, color);
    const q2m_frame_t *frame = q2m_cmd_frame_end();
    q2m_frame_submit(frame);

    size_t rowbytes = ((size_t)w * 3u + 3u) & ~(size_t)3u;
    uint8_t *rgbBuf = (uint8_t *)malloc(rowbytes * (size_t)h);
    if (!rgbBuf)
        return false;
    memset(rgbBuf, 0xaa, rowbytes * (size_t)h);

    bool ok = q2m_read_pixels(0, 0, w, h, 3, true, rgbBuf) == 0;
    if (ok) {
        if (!check_rgb_pixel(rgbBuf, rowbytes, 0, 0, 17, 136, 221) ||
            !check_rgb_pixel(rgbBuf, rowbytes, w - 1, h - 1, 17, 136, 221) ||
            rgbBuf[rowbytes - 1] != 0) {
            fprintf(stderr, "FAIL resize_and_row_align: pixel or row padding mismatch\n");
            ok = false;
        }
    } else {
        fprintf(stderr, "FAIL resize_and_row_align: read_pixels failed\n");
    }

    free(rgbBuf);
    return ok;
}

static bool scene_deferred_release_and_restart(void)
{
    uint32_t data[16] = { 1, 2, 3, 4 };
    uint32_t bufId = q2m_buffer_create(Q2M_BUF_STATIC_VERTEX, sizeof(data), data);
    uint32_t texId = q2m_tex_alloc();
    if (!bufId || !texId) {
        fprintf(stderr, "FAIL deferred_release_and_restart: alloc failed\n");
        return false;
    }

    q2m_buffer_write(bufId, 0, data, sizeof(data));
    q2m_tex_define(texId, Q2M_TEX_STATIC, 16, 16, 1, Q2M_SAMPLER_LINEAR_CLAMP_NOMIP);
    q2m_buffer_free(bufId);
    q2m_tex_free(texId);

    const float green[4] = { 0.0f, 1.0f, 0.0f, 1.0f };
    uint64_t lastSerial = 0;
    for (int i = 0; i < 4; i++) {
        q2m_frame_begin();
        q2m_cmd_frame_begin();
        q2m_clear_quad(true, true, true, green);
        lastSerial = q2m_frame_submit(q2m_cmd_frame_end());
    }

    q2m_cmd_shutdown();
    q2m_device_shutdown();

    if (q2m_present_active_thread_count() != 0) {
        fprintf(stderr, "FAIL deferred_release_and_restart: threads=%d after shutdown\n",
                q2m_present_active_thread_count());
        return false;
    }

    if (!q2m_device_init(NULL, 64, 64, 1)) {
        fprintf(stderr, "FAIL deferred_release_and_restart: re-init failed\n");
        return false;
    }
    q2m_cmd_init(1);

    q2m_variant_cfg_t coreCfg = { .fog = false, .bloom = false, .samples = 1 };
    q2m_pso_precreate(&coreCfg, false);

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, green);
    uint64_t s2 = q2m_frame_submit(q2m_cmd_frame_end());

    uint8_t px[64 * 64 * 4];
    bool ok = (lastSerial >= 4 && s2 == 1 &&
               q2m_read_pixels(0, 0, 64, 64, 4, false, px) == 0 &&
               check_rgba_pixel(px, 64u * 4u, 16, 16, 0, 255, 0, 255) &&
               q2m_frame_done(s2));
    if (!ok)
        fprintf(stderr, "FAIL deferred_release_and_restart: post-restart verify failed\n");
    return ok;
}

static bool scene_2d_ortho_top_left_quad(void)
{
    const int w = 64, h = 64;
    const float black[4] = { 0.0f, 0.0f, 0.0f, 1.0f };
    Q2mSmokeUniforms u;
    fill_ortho_uniforms(&u, 0.0f, (float)w, (float)h, 0.0f, -1.0f, 1.0f);

    uint32_t whiteTex = make_solid_static_tex(255, 255, 255, 255);
    if (!whiteTex) {
        fprintf(stderr, "FAIL 2d_ortho_top_left_quad: whiteTex alloc failed\n");
        return false;
    }

    q2m_device_resize(w, h);
    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, black);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_uniforms(&u, sizeof(u));
    draw_quad_2d(4.0f, 6.0f, 16.0f, 12.0f, 0, 0, 1, 1,
                 pack_rgba(255, 0, 0, 255), whiteTex, Q2M_SMOKE_2D_BASE);
    draw_quad_2d(40.0f, 44.0f, 16.0f, 12.0f, 0, 0, 1, 1,
                 pack_rgba(0, 255, 0, 255), whiteTex, Q2M_SMOKE_2D_BASE);
    q2m_frame_submit(q2m_cmd_frame_end());

    uint8_t px[64 * 64 * 4];
    size_t stride = (size_t)w * 4u;
    bool ok = (q2m_read_pixels(0, 0, w, h, 4, false, px) == 0 &&
               check_rgba_pixel(px, stride, 10, 10, 255, 0, 0, 255) &&
               check_rgba_pixel(px, stride, 4, 6, 255, 0, 0, 255) &&
               check_rgba_pixel(px, stride, 19, 17, 255, 0, 0, 255) &&
               check_rgba_pixel(px, stride, 3, 10, 0, 0, 0, 255) &&
               check_rgba_pixel(px, stride, 20, 10, 0, 0, 0, 255) &&
               check_rgba_pixel(px, stride, 10, 5, 0, 0, 0, 255) &&
               check_rgba_pixel(px, stride, 10, 18, 0, 0, 0, 255) &&
               check_rgba_pixel(px, stride, 48, 50, 0, 255, 0, 255) &&
               check_rgba_pixel(px, stride, 10, 50, 0, 0, 0, 255) &&
               check_rgba_pixel(px, stride, 48, 10, 0, 0, 0, 255));
    if (!ok)
        fprintf(stderr, "FAIL 2d_ortho_top_left_quad: quad pixel mismatch\n");

    q2m_tex_free(whiteTex);
    return ok;
}

static bool scene_2d_asymmetric_tex_orientation(void)
{
    const int w = 64, h = 64;
    const float black[4] = { 0.0f, 0.0f, 0.0f, 1.0f };
    Q2mSmokeUniforms u;
    fill_ortho_uniforms(&u, 0.0f, (float)w, (float)h, 0.0f, -1.0f, 1.0f);

    uint32_t texPixels[4 * 4];
    for (int ty = 0; ty < 4; ty++) {
        for (int tx = 0; tx < 4; tx++) {
            uint32_t c;
            if (ty < 2 && tx < 2)
                c = pack_rgba(255, 0, 0, 255);
            else if (ty < 2 && tx >= 2)
                c = pack_rgba(0, 255, 0, 255);
            else if (ty >= 2 && tx < 2)
                c = pack_rgba(0, 0, 255, 255);
            else
                c = pack_rgba(255, 255, 0, 255);
            texPixels[ty * 4 + tx] = c;
        }
    }

    uint32_t texId = q2m_tex_alloc();
    if (!texId)
        return false;
    q2m_tex_define(texId, Q2M_TEX_STATIC, 4, 4, 1, Q2M_SAMPLER_NEAREST_CLAMP_NOMIP);
    q2m_tex_upload_level(texId, 0, texPixels, 4, 4);

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, black);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_uniforms(&u, sizeof(u));
    draw_quad_2d(0.0f, 0.0f, (float)w, (float)h, 0, 0, 1, 1,
                 pack_rgba(255, 255, 255, 255), texId,
                 Q2M_SMOKE_2D_BASE | Q2M_SMOKE_TEXTURE_REPLACE);
    q2m_frame_submit(q2m_cmd_frame_end());

    uint8_t px[64 * 64 * 4];
    size_t stride = (size_t)w * 4u;
    bool ok = (q2m_read_pixels(0, 0, w, h, 4, false, px) == 0 &&
               check_rgba_pixel(px, stride, 8, 8, 255, 0, 0, 255) &&
               check_rgba_pixel(px, stride, 55, 8, 0, 255, 0, 255) &&
               check_rgba_pixel(px, stride, 8, 55, 0, 0, 255, 255) &&
               check_rgba_pixel(px, stride, 55, 55, 255, 255, 0, 255));
    if (!ok) {
        fprintf(stderr, "FAIL 2d_asymmetric_tex_orientation: quadrant mismatch (nearest)\n");
        q2m_tex_free(texId);
        return false;
    }

    q2m_tex_set_sampler(texId, Q2M_SAMPLER_LINEAR_CLAMP_NOMIP);
    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, black);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_uniforms(&u, sizeof(u));
    draw_quad_2d(0.0f, 0.0f, (float)w, (float)h, 0, 0, 1, 1,
                 pack_rgba(255, 255, 255, 255), texId,
                 Q2M_SMOKE_2D_BASE | Q2M_SMOKE_TEXTURE_REPLACE);
    q2m_frame_submit(q2m_cmd_frame_end());

    if (q2m_read_pixels(0, 0, w, h, 4, false, px) != 0) {
        fprintf(stderr, "FAIL 2d_asymmetric_tex_orientation: readback failed (linear)\n");
        q2m_tex_free(texId);
        return false;
    }
    const uint8_t *mid = px + 31u * stride + 31u * 4u;
    if (mid[0] == 255 || mid[1] == 0 || mid[2] == 0) {
        fprintf(stderr, "FAIL 2d_asymmetric_tex_orientation: sampler switch did not filter midpoint (%u,%u,%u)\n",
                mid[0], mid[1], mid[2]);
        ok = false;
    }

    q2m_tex_free(texId);
    return ok;
}

static bool scene_2d_alpha_test_0666(void)
{
    const int w = 64, h = 64;
    const float blue[4] = { 0.0f, 0.0f, 1.0f, 1.0f };
    Q2mSmokeUniforms u;
    fill_ortho_uniforms(&u, 0.0f, (float)w, (float)h, 0.0f, -1.0f, 1.0f);

    uint32_t texPixels[4] = {
        pack_rgba(255, 0, 0, 169),
        pack_rgba(255, 0, 0, 170),
        pack_rgba(0, 255, 0, 0),
        pack_rgba(0, 255, 0, 255),
    };
    uint32_t texId = q2m_tex_alloc();
    if (!texId)
        return false;
    q2m_tex_define(texId, Q2M_TEX_STATIC, 4, 1, 1, Q2M_SAMPLER_NEAREST_CLAMP_NOMIP);
    q2m_tex_upload_level(texId, 0, texPixels, 4, 1);

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, blue);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_uniforms(&u, sizeof(u));
    draw_quad_2d(0.0f, 0.0f, (float)w, (float)h, 0, 0, 1, 1,
                 pack_rgba(255, 255, 255, 255), texId,
                 Q2M_SMOKE_2D_BASE | Q2M_SMOKE_ALPHATEST_ENABLE);
    q2m_frame_submit(q2m_cmd_frame_end());

    uint8_t px[64 * 64 * 4];
    size_t stride = (size_t)w * 4u;
    bool ok = (q2m_read_pixels(0, 0, w, h, 4, false, px) == 0 &&
               check_rgba_near(px, stride, 8, 32, 0, 0, 255, 1) &&
               check_rgba_near(px, stride, 24, 32, 255, 0, 0, 1) &&
               check_rgba_near(px, stride, 40, 32, 0, 0, 255, 1) &&
               check_rgba_near(px, stride, 56, 32, 0, 255, 0, 1));
    if (!ok)
        fprintf(stderr, "FAIL 2d_alpha_test_0666: alpha discard threshold mismatch\n");

    q2m_tex_free(texId);
    return ok;
}

static bool scene_2d_scissor_clip(void)
{
    const int w = 64, h = 64;
    const float black[4] = { 0.0f, 0.0f, 0.0f, 1.0f };
    Q2mSmokeUniforms u;
    fill_ortho_uniforms(&u, 0.0f, (float)w, (float)h, 0.0f, -1.0f, 1.0f);

    uint32_t whiteTex = make_solid_static_tex(255, 255, 255, 255);
    if (!whiteTex)
        return false;

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, black);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_uniforms(&u, sizeof(u));
    q2m_cmd_set_scissor(true, 16, 12, 48, 44);
    draw_quad_2d(0.0f, 0.0f, (float)w, (float)h, 0, 0, 1, 1,
                 pack_rgba(255, 255, 255, 255), whiteTex, Q2M_SMOKE_2D_BASE);
    q2m_cmd_set_scissor(false, 0, 0, 0, 0);
    q2m_frame_submit(q2m_cmd_frame_end());

    uint8_t px[64 * 64 * 4];
    size_t stride = (size_t)w * 4u;
    bool ok = (q2m_read_pixels(0, 0, w, h, 4, false, px) == 0 &&
               check_rgba_pixel(px, stride, 16, 12, 255, 255, 255, 255) &&
               check_rgba_pixel(px, stride, 47, 43, 255, 255, 255, 255) &&
               check_rgba_pixel(px, stride, 15, 12, 0, 0, 0, 255) &&
               check_rgba_pixel(px, stride, 48, 12, 0, 0, 0, 255) &&
               check_rgba_pixel(px, stride, 16, 11, 0, 0, 0, 255) &&
               check_rgba_pixel(px, stride, 16, 44, 0, 0, 0, 255));
    if (!ok)
        fprintf(stderr, "FAIL 2d_scissor_clip: scissor bounds mismatch\n");

    q2m_tex_free(whiteTex);
    return ok;
}

static bool scene_2d_hoisted_update(void)
{
    const int w = 64, h = 64;
    const float black[4] = { 0.0f, 0.0f, 0.0f, 1.0f };
    Q2mSmokeUniforms u;
    fill_ortho_uniforms(&u, 0.0f, (float)w, (float)h, 0.0f, -1.0f, 1.0f);

    uint32_t redBuf[16 * 16];
    uint32_t greenPatch[8 * 16];
    for (int i = 0; i < 16 * 16; i++)
        redBuf[i] = pack_rgba(255, 0, 0, 255);
    for (int i = 0; i < 8 * 16; i++)
        greenPatch[i] = pack_rgba(0, 255, 0, 255);

    uint32_t dynTex = q2m_tex_alloc();
    if (!dynTex)
        return false;
    q2m_tex_mark_lightmap(dynTex);
    q2m_tex_define(dynTex, Q2M_TEX_DYNAMIC, 16, 16, 1, Q2M_SAMPLER_NEAREST_CLAMP_NOMIP);
    q2m_tex_upload_level(dynTex, 0, redBuf, 16, 16);

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, black);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_uniforms(&u, sizeof(u));
    draw_quad_2d(0.0f, 0.0f, 32.0f, 32.0f, 0, 0, 1, 1,
                 pack_rgba(255, 255, 255, 255), dynTex, Q2M_SMOKE_2D_BASE);
    q2m_frame_submit(q2m_cmd_frame_end());

    uint8_t px[64 * 64 * 4];
    size_t stride = (size_t)w * 4u;
    if (q2m_read_pixels(0, 0, w, h, 4, false, px) != 0 ||
        !check_rgba_pixel(px, stride, 8, 16, 255, 0, 0, 255) ||
        !check_rgba_pixel(px, stride, 24, 16, 255, 0, 0, 255)) {
        fprintf(stderr, "FAIL 2d_hoisted_update: initial off-frame dynamic upload mismatch\n");
        q2m_tex_free(dynTex);
        return false;
    }

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, black);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_uniforms(&u, sizeof(u));
    draw_quad_2d(0.0f, 0.0f, 32.0f, 32.0f, 0, 0, 1, 1,
                 pack_rgba(255, 255, 255, 255), dynTex, Q2M_SMOKE_2D_BASE);
    q2m_tex_update(dynTex, 8, 0, 8, 16, 8 * 4, greenPatch);
    q2m_frame_submit(q2m_cmd_frame_end());

    bool ok = (q2m_read_pixels(0, 0, w, h, 4, false, px) == 0 &&
               check_rgba_pixel(px, stride, 8, 16, 255, 0, 0, 255) &&
               check_rgba_pixel(px, stride, 24, 16, 0, 255, 0, 255));
    if (!ok)
        fprintf(stderr, "FAIL 2d_hoisted_update: hoisted partial update did not apply before draw\n");

    char stats[384];
    q2m_stats_line(stats, sizeof(stats));
    if (ok && (!strstr(stats, "pso_after_frame1=0") || !strstr(stats, "invalid=0"))) {
        fprintf(stderr, "FAIL 2d_hoisted_update: unexpected stats: %s\n", stats);
        ok = false;
    }

    q2m_tex_free(dynTex);
    return ok;
}

static bool scene_2d_blend_add_modulate(void)
{
    const int w = 64, h = 64;
    const float bg[4] = { 100.0f / 255.0f, 60.0f / 255.0f, 40.0f / 255.0f, 1.0f };
    Q2mSmokeUniforms u;
    fill_ortho_uniforms(&u, 0.0f, (float)w, (float)h, 0.0f, -1.0f, 1.0f);

    uint32_t whiteTex = make_solid_static_tex(255, 255, 255, 255);
    if (!whiteTex)
        return false;

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, bg);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_uniforms(&u, sizeof(u));

    draw_quad_2d(0.0f, 0.0f, 20.0f, (float)h, 0, 0, 1, 1,
                 pack_rgba(200, 0, 200, 128), whiteTex,
                 Q2M_SMOKE_2D_BASE | Q2M_SMOKE_BLEND_BLEND);
    draw_quad_2d(22.0f, 0.0f, 20.0f, (float)h, 0, 0, 1, 1,
                 pack_rgba(100, 80, 40, 255), whiteTex,
                 Q2M_SMOKE_2D_BASE | Q2M_SMOKE_BLEND_ADD);
    draw_quad_2d(44.0f, 0.0f, 20.0f, (float)h, 0, 0, 1, 1,
                 pack_rgba(128, 255, 128, 255), whiteTex,
                 Q2M_SMOKE_2D_BASE | Q2M_SMOKE_BLEND_MODULATE);
    q2m_frame_submit(q2m_cmd_frame_end());

    uint8_t px[64 * 64 * 4];
    size_t stride = (size_t)w * 4u;
    bool ok = (q2m_read_pixels(0, 0, w, h, 4, false, px) == 0 &&
               check_rgba_near(px, stride, 10, 32, 150, 30, 120, 2) &&
               check_rgba_near(px, stride, 32, 32, 200, 140, 80, 2) &&
               check_rgba_near(px, stride, 54, 32, 150, 120, 60, 2));
    if (!ok) {
        const uint8_t *p0 = px + 32u * stride + 10u * 4u;
        const uint8_t *p1 = px + 32u * stride + 32u * 4u;
        const uint8_t *p2 = px + 32u * stride + 54u * 4u;
        fprintf(stderr, "FAIL 2d_blend_add_modulate: blend=(%u,%u,%u) add=(%u,%u,%u) mod=(%u,%u,%u)\n",
                p0[0], p0[1], p0[2], p1[0], p1[1], p1[2], p2[0], p2[1], p2[2]);
    }

    q2m_tex_free(whiteTex);
    return ok;
}

static bool scene_world_lightmap_modulate(void)
{
    const int w = 64, h = 64;
    const float black[4] = { 0.0f, 0.0f, 0.0f, 1.0f };
    Q2mSmokeUniforms u1, u2;
    fill_ortho_uniforms(&u1, 0.0f, (float)w, (float)h, 0.0f, -1.0f, 1.0f);
    u2 = u1;
    u2.modulate = 2.0f;

    uint32_t diffTex = make_solid_static_tex(200, 100, 50, 255);
    uint32_t lmTex = q2m_tex_alloc();
    if (!diffTex || !lmTex) {
        if (diffTex) q2m_tex_free(diffTex);
        if (lmTex) q2m_tex_free(lmTex);
        return false;
    }
    q2m_tex_mark_lightmap(lmTex);
    q2m_tex_define(lmTex, Q2M_TEX_DYNAMIC, 4, 4, 1, Q2M_SAMPLER_LINEAR_CLAMP_NOMIP);
    uint32_t lmInit[16];
    uint32_t lmPatch[16];
    for (int i = 0; i < 16; i++) {
        lmInit[i] = pack_rgba(0, 0, 0, 255);
        lmPatch[i] = pack_rgba(128, 255, 128, 255);
    }
    q2m_tex_upload_level(lmTex, 0, lmInit, 4, 4);

    Q2mSmokeVert3D verts[8] = {
        {  0.0f,  0.0f, 0.0f, U32_SMOKE_WHITE, 0.0f, 0.0f, 0.0f, 0.0f },
        { 32.0f,  0.0f, 0.0f, U32_SMOKE_WHITE, 1.0f, 0.0f, 1.0f, 0.0f },
        { 32.0f, 64.0f, 0.0f, U32_SMOKE_WHITE, 1.0f, 1.0f, 1.0f, 1.0f },
        {  0.0f, 64.0f, 0.0f, U32_SMOKE_WHITE, 0.0f, 1.0f, 0.0f, 1.0f },
        { 32.0f,  0.0f, 0.0f, U32_SMOKE_WHITE, 0.0f, 0.0f, 0.0f, 0.0f },
        { 64.0f,  0.0f, 0.0f, U32_SMOKE_WHITE, 1.0f, 0.0f, 1.0f, 0.0f },
        { 64.0f, 64.0f, 0.0f, U32_SMOKE_WHITE, 1.0f, 1.0f, 1.0f, 1.0f },
        { 32.0f, 64.0f, 0.0f, U32_SMOKE_WHITE, 0.0f, 1.0f, 0.0f, 1.0f },
    };
    uint32_t vbo = q2m_buffer_create(Q2M_BUF_STATIC_VERTEX, sizeof(verts), verts);
    if (!vbo) {
        q2m_tex_free(diffTex);
        q2m_tex_free(lmTex);
        return false;
    }
    static const uint32_t idxLeft[6] = { 0, 1, 2, 0, 2, 3 };
    static const uint32_t idxRight[6] = { 4, 5, 6, 4, 6, 7 };
    uint64_t state = Q2M_SMOKE_TEXTURE_REPLACE | Q2M_SMOKE_LIGHTMAP_ENABLE |
                     Q2M_SMOKE_INTENSITY_ENABLE | Q2M_SMOKE_CULL_DISABLE;

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, black);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_tex_update(lmTex, 0, 0, 4, 4, 4 * 4, lmPatch);
    q2m_cmd_set_layout(Q2M_LAYOUT_VA_3D, Q2M_VS_GENERIC);
    q2m_cmd_bind_stream_static(0, vbo, 0, 8);
    q2m_cmd_set_state(state);
    q2m_cmd_set_textures(diffTex, lmTex, 0, 0);
    q2m_cmd_set_uniforms(&u1, sizeof(u1));
    q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U32, idxLeft, 6);
    q2m_cmd_set_uniforms(&u2, sizeof(u2));
    q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U32, idxRight, 6);
    q2m_frame_submit(q2m_cmd_frame_end());

    uint8_t px[64 * 64 * 4];
    size_t stride = (size_t)w * 4u;
    bool ok = (q2m_read_pixels(0, 0, w, h, 4, false, px) == 0 &&
               check_rgba_near(px, stride, 16, 32, 100, 100, 25, 2) &&
               check_rgba_near(px, stride, 48, 32, 200, 200, 50, 2));
    if (!ok) {
        const uint8_t *p0 = px + 32u * stride + 16u * 4u;
        const uint8_t *p1 = px + 32u * stride + 48u * 4u;
        fprintf(stderr, "FAIL world_lightmap_modulate: left=(%u,%u,%u) right=(%u,%u,%u)\n",
                p0[0], p0[1], p0[2], p1[0], p1[1], p1[2]);
    }

    q2m_buffer_free(vbo);
    q2m_tex_free(diffTex);
    q2m_tex_free(lmTex);
    return ok;
}

static bool scene_world_cubemap_direction(void)
{
    const int w = 64, h = 64;
    const float black[4] = { 0.0f, 0.0f, 0.0f, 1.0f };
    const float normal[6][3] = {
        { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 }, { 0, 0, -1 },
    };
    const float right[6][3] = {
        { 0, 0, -1 }, { 0, 0, 1 }, { 1, 0, 0 }, { 1, 0, 0 }, { 1, 0, 0 }, { -1, 0, 0 },
    };
    const float down[6][3] = {
        { 0, -1, 0 }, { 0, -1, 0 }, { 0, 0, 1 }, { 0, 0, -1 }, { 0, -1, 0 }, { 0, -1, 0 },
    };
    uint32_t facePixels[6][4];
    const void *faces[6];
    for (int f = 0; f < 6; f++) {
        for (int p = 0; p < 4; p++)
            facePixels[f][p] = pack_rgba(32 * (f + 1), (p & 1) ? 255 : 0, (p & 2) ? 255 : 0, 255);
        faces[f] = facePixels[f];
    }

    uint32_t cubeTex = q2m_tex_alloc();
    if (!cubeTex)
        return false;
    q2m_tex_cube_define(cubeTex, 2, faces, Q2M_SAMPLER_NEAREST_CLAMP_NOMIP);

    Q2mSmokeVert3D verts[24];
    for (int f = 0; f < 6; f++) {
        float x0 = (float)(f * 10);
        float x1 = x0 + 10.0f;
        verts[f * 4 + 0] = (Q2mSmokeVert3D){ x0,  0.0f, 0.0f, U32_SMOKE_WHITE, 0, 0, 0, 0 };
        verts[f * 4 + 1] = (Q2mSmokeVert3D){ x1,  0.0f, 0.0f, U32_SMOKE_WHITE, 0, 0, 0, 0 };
        verts[f * 4 + 2] = (Q2mSmokeVert3D){ x1, 64.0f, 0.0f, U32_SMOKE_WHITE, 0, 0, 0, 0 };
        verts[f * 4 + 3] = (Q2mSmokeVert3D){ x0, 64.0f, 0.0f, U32_SMOKE_WHITE, 0, 0, 0, 0 };
    }
    uint32_t vbo = q2m_buffer_create(Q2M_BUF_STATIC_VERTEX, sizeof(verts), verts);
    if (!vbo) {
        q2m_tex_free(cubeTex);
        return false;
    }

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, black);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_layout(Q2M_LAYOUT_VA_3D, Q2M_VS_GENERIC);
    q2m_cmd_bind_stream_static(0, vbo, 0, 24);
    q2m_cmd_set_state(Q2M_SMOKE_TEXTURE_REPLACE | Q2M_SMOKE_DEFAULT_SKY | Q2M_SMOKE_CULL_DISABLE);
    q2m_cmd_set_textures(0, 0, 0, cubeTex);

    for (int f = 0; f < 6; f++) {
        Q2mSmokeUniforms u;
        fill_ortho_uniforms(&u, 0.0f, (float)w, (float)h, 0.0f, -1.0f, 1.0f);
        for (int axis = 0; axis < 3; axis++) {
            u.m_sky[0][axis] = right[f][axis] / 5.0f;
            u.m_sky[0][4 + axis] = down[f][axis] / 32.0f;
            u.m_sky[0][12 + axis] = normal[f][axis] - (2 * f + 1) * right[f][axis] - down[f][axis];
        }
        u.m_sky[0][15] = 1.0f;
        uint32_t base = (uint32_t)(f * 4);
        uint32_t idx[6] = { base + 0, base + 1, base + 2, base + 0, base + 2, base + 3 };
        q2m_cmd_set_uniforms(&u, sizeof(u));
        q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U32, idx, 6);
    }
    q2m_frame_submit(q2m_cmd_frame_end());

    uint8_t px[64 * 64 * 4];
    size_t stride = (size_t)w * 4u;
    bool ok = (q2m_read_pixels(0, 0, w, h, 4, false, px) == 0);
    for (int f = 0; ok && f < 6; f++) {
        for (int p = 0; p < 4; p++) {
            int sx = f * 10 + ((p & 1) ? 7 : 2);
            int sy = (p & 2) ? 48 : 16;
            if (!check_rgba_pixel(px, stride, sx, sy, 32 * (f + 1), (p & 1) ? 255 : 0, (p & 2) ? 255 : 0, 255)) {
                const uint8_t *pixel = px + sy * stride + sx * 4;
                fprintf(stderr, "FAIL world_cubemap_direction: face %d texel %d got (%u,%u,%u)\n",
                        f, p, pixel[0], pixel[1], pixel[2]);
                ok = false;
            }
        }
    }

    q2m_buffer_free(vbo);
    q2m_tex_free(cubeTex);
    return ok;
}

static bool scene_world_depth_lequal_and_mask(void)
{
    const int w = 64, h = 64;
    const float black[4] = { 0.0f, 0.0f, 0.0f, 1.0f };
    Q2mSmokeUniforms u;
    fill_ortho_uniforms(&u, 0.0f, (float)w, (float)h, 0.0f, 0.0f, 1.0f);

    uint32_t redTex = make_solid_static_tex(255, 0, 0, 255);
    uint32_t greenTex = make_solid_static_tex(0, 255, 0, 255);
    uint32_t blueTex = make_solid_static_tex(0, 0, 255, 255);
    uint32_t yellowTex = make_solid_static_tex(255, 255, 0, 255);
    uint32_t cyanTex = make_solid_static_tex(0, 255, 255, 255);
    if (!redTex || !greenTex || !blueTex || !yellowTex || !cyanTex) {
        if (redTex) q2m_tex_free(redTex);
        if (greenTex) q2m_tex_free(greenTex);
        if (blueTex) q2m_tex_free(blueTex);
        if (yellowTex) q2m_tex_free(yellowTex);
        if (cyanTex) q2m_tex_free(cyanTex);
        return false;
    }

    Q2mSmokeVert3D verts[20] = {
        {  0.0f,  0.0f, -0.25f, U32_SMOKE_WHITE, 0, 0, 0, 0 },
        { 32.0f,  0.0f, -0.25f, U32_SMOKE_WHITE, 1, 0, 0, 0 },
        { 32.0f, 64.0f, -0.25f, U32_SMOKE_WHITE, 1, 1, 0, 0 },
        {  0.0f, 64.0f, -0.25f, U32_SMOKE_WHITE, 0, 1, 0, 0 },

        {  0.0f,  0.0f, -0.75f, U32_SMOKE_WHITE, 0, 0, 0, 0 },
        { 32.0f,  0.0f, -0.75f, U32_SMOKE_WHITE, 1, 0, 0, 0 },
        { 32.0f, 64.0f, -0.75f, U32_SMOKE_WHITE, 1, 1, 0, 0 },
        {  0.0f, 64.0f, -0.75f, U32_SMOKE_WHITE, 0, 1, 0, 0 },

        {  0.0f,  0.0f, -0.25f, U32_SMOKE_WHITE, 0, 0, 0, 0 },
        { 32.0f,  0.0f, -0.25f, U32_SMOKE_WHITE, 1, 0, 0, 0 },
        { 32.0f, 32.0f, -0.25f, U32_SMOKE_WHITE, 1, 1, 0, 0 },
        {  0.0f, 32.0f, -0.25f, U32_SMOKE_WHITE, 0, 1, 0, 0 },

        { 32.0f,  0.0f, -0.25f, U32_SMOKE_WHITE, 0, 0, 0, 0 },
        { 64.0f,  0.0f, -0.25f, U32_SMOKE_WHITE, 1, 0, 0, 0 },
        { 64.0f, 64.0f, -0.25f, U32_SMOKE_WHITE, 1, 1, 0, 0 },
        { 32.0f, 64.0f, -0.25f, U32_SMOKE_WHITE, 0, 1, 0, 0 },

        { 32.0f,  0.0f, -0.75f, U32_SMOKE_WHITE, 0, 0, 0, 0 },
        { 64.0f,  0.0f, -0.75f, U32_SMOKE_WHITE, 1, 0, 0, 0 },
        { 64.0f, 64.0f, -0.75f, U32_SMOKE_WHITE, 1, 1, 0, 0 },
        { 32.0f, 64.0f, -0.75f, U32_SMOKE_WHITE, 0, 1, 0, 0 },
    };
    uint32_t vbo = q2m_buffer_create(Q2M_BUF_STATIC_VERTEX, sizeof(verts), verts);
    if (!vbo) {
        q2m_tex_free(redTex);
        q2m_tex_free(greenTex);
        q2m_tex_free(blueTex);
        q2m_tex_free(yellowTex);
        q2m_tex_free(cyanTex);
        return false;
    }

    static const uint32_t idx0[6] = {  0,  1,  2,  0,  2,  3 };
    static const uint32_t idx1[6] = {  4,  5,  6,  4,  6,  7 };
    static const uint32_t idx2[6] = {  8,  9, 10,  8, 10, 11 };
    static const uint32_t idx3[6] = { 12, 13, 14, 12, 14, 15 };
    static const uint32_t idx4[6] = { 16, 17, 18, 16, 18, 19 };
    uint64_t depthOn = Q2M_SMOKE_TEXTURE_REPLACE | Q2M_SMOKE_CULL_DISABLE;
    uint64_t depthNoWrite = depthOn | Q2M_SMOKE_DEPTHMASK_FALSE;

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, black);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_uniforms(&u, sizeof(u));
    q2m_cmd_set_layout(Q2M_LAYOUT_VA_3D, Q2M_VS_GENERIC);
    q2m_cmd_bind_stream_static(0, vbo, 0, 20);

    q2m_cmd_set_state(depthOn);
    q2m_cmd_set_textures(redTex, 0, 0, 0);
    q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U32, idx0, 6);

    q2m_cmd_set_textures(greenTex, 0, 0, 0);
    q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U32, idx1, 6);

    q2m_cmd_set_textures(blueTex, 0, 0, 0);
    q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U32, idx2, 6);

    q2m_cmd_set_state(depthNoWrite);
    q2m_cmd_set_textures(yellowTex, 0, 0, 0);
    q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U32, idx3, 6);

    q2m_cmd_set_state(depthOn);
    q2m_cmd_set_textures(cyanTex, 0, 0, 0);
    q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U32, idx4, 6);
    q2m_frame_submit(q2m_cmd_frame_end());

    uint8_t px[64 * 64 * 4];
    size_t stride = (size_t)w * 4u;
    bool ok = (q2m_read_pixels(0, 0, w, h, 4, false, px) == 0 &&
               check_rgba_pixel(px, stride, 16, 16, 0, 0, 255, 255) &&
               check_rgba_pixel(px, stride, 16, 48, 255, 0, 0, 255) &&
               check_rgba_pixel(px, stride, 48, 32, 0, 255, 255, 255));
    if (!ok) {
        const uint8_t *p0 = px + 16u * stride + 16u * 4u;
        const uint8_t *p1 = px + 48u * stride + 16u * 4u;
        const uint8_t *p2 = px + 32u * stride + 48u * 4u;
        fprintf(stderr, "FAIL world_depth_lequal_and_mask: lequal=(%u,%u,%u) occl=(%u,%u,%u) mask=(%u,%u,%u)\n",
                p0[0], p0[1], p0[2], p1[0], p1[1], p1[2], p2[0], p2[1], p2[2]);
    }

    q2m_buffer_free(vbo);
    q2m_tex_free(redTex);
    q2m_tex_free(greenTex);
    q2m_tex_free(blueTex);
    q2m_tex_free(yellowTex);
    q2m_tex_free(cyanTex);
    return ok;
}

static bool scene_world_cull_and_winding(void)
{
    const int w = 64, h = 64;
    const float black[4] = { 0.0f, 0.0f, 0.0f, 1.0f };
    Q2mSmokeUniforms u;
    fill_ortho_uniforms(&u, 0.0f, (float)w, (float)h, 0.0f, -1.0f, 1.0f);

    uint32_t redTex = make_solid_static_tex(255, 0, 0, 255);
    uint32_t greenTex = make_solid_static_tex(0, 255, 0, 255);
    uint32_t blueTex = make_solid_static_tex(0, 0, 255, 255);
    if (!redTex || !greenTex || !blueTex) {
        if (redTex) q2m_tex_free(redTex);
        if (greenTex) q2m_tex_free(greenTex);
        if (blueTex) q2m_tex_free(blueTex);
        return false;
    }

    Q2mSmokeVert3D verts[12] = {
        {  2.0f,  2.0f, 0.0f, U32_SMOKE_WHITE, 0, 0, 0, 0 },
        { 30.0f,  2.0f, 0.0f, U32_SMOKE_WHITE, 1, 0, 0, 0 },
        {  2.0f, 30.0f, 0.0f, U32_SMOKE_WHITE, 0, 1, 0, 0 },

        { 34.0f,  2.0f, 0.0f, U32_SMOKE_WHITE, 0, 0, 0, 0 },
        { 34.0f, 30.0f, 0.0f, U32_SMOKE_WHITE, 0, 1, 0, 0 },
        { 62.0f,  2.0f, 0.0f, U32_SMOKE_WHITE, 1, 0, 0, 0 },

        {  2.0f, 34.0f, 0.0f, U32_SMOKE_WHITE, 0, 0, 0, 0 },
        {  2.0f, 62.0f, 0.0f, U32_SMOKE_WHITE, 0, 1, 0, 0 },
        { 30.0f, 34.0f, 0.0f, U32_SMOKE_WHITE, 1, 0, 0, 0 },

        { 34.0f, 34.0f, 0.0f, U32_SMOKE_WHITE, 0, 0, 0, 0 },
        { 34.0f, 62.0f, 0.0f, U32_SMOKE_WHITE, 0, 1, 0, 0 },
        { 62.0f, 34.0f, 0.0f, U32_SMOKE_WHITE, 1, 0, 0, 0 },
    };
    uint32_t vbo = q2m_buffer_create(Q2M_BUF_STATIC_VERTEX, sizeof(verts), verts);
    if (!vbo) {
        q2m_tex_free(redTex);
        q2m_tex_free(greenTex);
        q2m_tex_free(blueTex);
        return false;
    }

    static const uint32_t idx0[3] = { 0, 1, 2 };
    static const uint32_t idx1[3] = { 3, 4, 5 };
    static const uint32_t idx2[3] = { 6, 7, 8 };
    static const uint32_t idx3[3] = { 9, 10, 11 };

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, black);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_uniforms(&u, sizeof(u));
    q2m_cmd_set_layout(Q2M_LAYOUT_VA_3D, Q2M_VS_GENERIC);
    q2m_cmd_bind_stream_static(0, vbo, 0, 12);

    q2m_cmd_set_winding(false);
    q2m_cmd_set_state(Q2M_SMOKE_TEXTURE_REPLACE);
    q2m_cmd_set_textures(redTex, 0, 0, 0);
    q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U32, idx0, 3);
    q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U32, idx1, 3);

    q2m_cmd_set_winding(true);
    q2m_cmd_set_textures(greenTex, 0, 0, 0);
    q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U32, idx2, 3);

    q2m_cmd_set_winding(false);
    q2m_cmd_set_state(Q2M_SMOKE_TEXTURE_REPLACE | Q2M_SMOKE_CULL_DISABLE);
    q2m_cmd_set_textures(blueTex, 0, 0, 0);
    q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U32, idx3, 3);
    q2m_frame_submit(q2m_cmd_frame_end());

    uint8_t px[64 * 64 * 4];
    size_t stride = (size_t)w * 4u;
    bool ok = (q2m_read_pixels(0, 0, w, h, 4, false, px) == 0 &&
               check_rgba_pixel(px, stride, 8, 8, 255, 0, 0, 255) &&
               check_rgba_pixel(px, stride, 40, 8, 0, 0, 0, 255) &&
               check_rgba_pixel(px, stride, 8, 40, 0, 255, 0, 255) &&
               check_rgba_pixel(px, stride, 40, 40, 0, 0, 255, 255));
    if (!ok) {
        const uint8_t *p0 = px + 8u * stride + 8u * 4u;
        const uint8_t *p1 = px + 8u * stride + 40u * 4u;
        const uint8_t *p2 = px + 40u * stride + 8u * 4u;
        const uint8_t *p3 = px + 40u * stride + 40u * 4u;
        fprintf(stderr, "FAIL world_cull_and_winding: cw=(%u,%u,%u) ccw_cull=(%u,%u,%u) ccw_front=(%u,%u,%u) nocull=(%u,%u,%u)\n",
                p0[0], p0[1], p0[2], p1[0], p1[1], p1[2], p2[0], p2[1], p2[2], p3[0], p3[1], p3[2]);
    }

    q2m_buffer_free(vbo);
    q2m_tex_free(redTex);
    q2m_tex_free(greenTex);
    q2m_tex_free(blueTex);
    return ok;
}

static bool scene_world_scroll_uv(void)
{
    const int w = 64, h = 64;
    const float black[4] = { 0.0f, 0.0f, 0.0f, 1.0f };
    Q2mSmokeUniforms u1, u2;
    fill_ortho_uniforms(&u1, 0.0f, (float)w, (float)h, 0.0f, -1.0f, 1.0f);
    u2 = u1;
    u1.scroll[0] = 0.0f;
    u1.scroll[1] = 0.0f;
    u2.scroll[0] = 0.5f;
    u2.scroll[1] = 0.0f;

    uint32_t texPixels[2] = {
        pack_rgba(255, 0, 0, 255),
        pack_rgba(0, 255, 0, 255),
    };
    uint32_t texId = q2m_tex_alloc();
    if (!texId)
        return false;
    q2m_sampler_t repSampler = { Q2M_FILTER_NEAREST, Q2M_FILTER_NEAREST, Q2M_MIP_NONE, Q2M_WRAP_REPEAT, 1, 0, 0, 0 };
    q2m_tex_define(texId, Q2M_TEX_STATIC, 2, 1, 1, repSampler);
    q2m_tex_upload_level(texId, 0, texPixels, 2, 1);

    Q2mSmokeVert3D verts[8] = {
        {  0.0f,  0.0f, 0.0f, U32_SMOKE_WHITE, 0.25f, 0.5f, 0, 0 },
        { 32.0f,  0.0f, 0.0f, U32_SMOKE_WHITE, 0.25f, 0.5f, 0, 0 },
        { 32.0f, 64.0f, 0.0f, U32_SMOKE_WHITE, 0.25f, 0.5f, 0, 0 },
        {  0.0f, 64.0f, 0.0f, U32_SMOKE_WHITE, 0.25f, 0.5f, 0, 0 },
        { 32.0f,  0.0f, 0.0f, U32_SMOKE_WHITE, 0.25f, 0.5f, 0, 0 },
        { 64.0f,  0.0f, 0.0f, U32_SMOKE_WHITE, 0.25f, 0.5f, 0, 0 },
        { 64.0f, 64.0f, 0.0f, U32_SMOKE_WHITE, 0.25f, 0.5f, 0, 0 },
        { 32.0f, 64.0f, 0.0f, U32_SMOKE_WHITE, 0.25f, 0.5f, 0, 0 },
    };
    uint32_t vbo = q2m_buffer_create(Q2M_BUF_STATIC_VERTEX, sizeof(verts), verts);
    if (!vbo) {
        q2m_tex_free(texId);
        return false;
    }
    static const uint32_t idxLeft[6] = { 0, 1, 2, 0, 2, 3 };
    static const uint32_t idxRight[6] = { 4, 5, 6, 4, 6, 7 };
    uint64_t state = Q2M_SMOKE_TEXTURE_REPLACE | Q2M_SMOKE_SCROLL_ENABLE | Q2M_SMOKE_CULL_DISABLE;

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, black);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_layout(Q2M_LAYOUT_VA_3D, Q2M_VS_GENERIC);
    q2m_cmd_bind_stream_static(0, vbo, 0, 8);
    q2m_cmd_set_state(state);
    q2m_cmd_set_textures(texId, 0, 0, 0);
    q2m_cmd_set_uniforms(&u1, sizeof(u1));
    q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U32, idxLeft, 6);
    q2m_cmd_set_uniforms(&u2, sizeof(u2));
    q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U32, idxRight, 6);
    q2m_frame_submit(q2m_cmd_frame_end());

    uint8_t px[64 * 64 * 4];
    size_t stride = (size_t)w * 4u;
    bool ok = (q2m_read_pixels(0, 0, w, h, 4, false, px) == 0 &&
               check_rgba_pixel(px, stride, 16, 32, 255, 0, 0, 255) &&
               check_rgba_pixel(px, stride, 48, 32, 0, 255, 0, 255));
    if (!ok) {
        const uint8_t *p0 = px + 32u * stride + 16u * 4u;
        const uint8_t *p1 = px + 32u * stride + 48u * 4u;
        fprintf(stderr, "FAIL world_scroll_uv: left=(%u,%u,%u) right=(%u,%u,%u)\n",
                p0[0], p0[1], p0[2], p1[0], p1[1], p1[2]);
    }

    q2m_buffer_free(vbo);
    q2m_tex_free(texId);
    return ok;
}

static bool scene_entity_md2_lerp_and_shade(void)
{
    const int w = 64, h = 64;
    const float black[4] = { 0.0f, 0.0f, 0.0f, 1.0f };
    Q2mSmokeUniforms u;
    fill_ortho_uniforms(&u, 0.0f, (float)w, (float)h, 0.0f, -1.0f, 1.0f);
    u.mesh.oldscale[0] = 0.5f; u.mesh.oldscale[1] = 0.5f; u.mesh.oldscale[2] = 0.5f;
    u.mesh.newscale[0] = 0.5f; u.mesh.newscale[1] = 0.5f; u.mesh.newscale[2] = 0.5f;
    u.mesh.shadedir[0] = 0.0f; u.mesh.shadedir[1] = 0.0f; u.mesh.shadedir[2] = 1.0f;
    u.mesh.color[0] = 0.4f; u.mesh.color[1] = 0.2f; u.mesh.color[2] = 0.1f; u.mesh.color[3] = 1.0f;
    u.mesh.backlerp = 0.5f;
    u.mesh.frontlerp = 0.5f;

    uint32_t whiteTex = make_solid_static_tex(255, 255, 255, 255);
    if (!whiteTex)
        return false;

    struct {
        float           tc[4][2];
        Q2mSmokeMd2Vert frame0[4];
        Q2mSmokeMd2Vert frame1[4];
    } vdata = {
        .tc = {
            { 0.0f, 0.0f }, { 1.0f, 0.0f }, { 1.0f, 1.0f }, { 0.0f, 1.0f },
        },
        .frame0 = {
            { {  0,  0, 0 }, { 0, 0 } },
            { { 32,  0, 0 }, { 0, 0 } },
            { { 32, 64, 0 }, { 0, 0 } },
            { {  0, 64, 0 }, { 0, 0 } },
        },
        .frame1 = {
            { { 32,  0, 0 }, { 0, 0 } },
            { { 64,  0, 0 }, { 0, 0 } },
            { { 64, 64, 0 }, { 0, 0 } },
            { { 32, 64, 0 }, { 0, 0 } },
        },
    };
    static const uint16_t indices[6] = { 0, 1, 2, 0, 2, 3 };
    uint32_t vbo = q2m_buffer_create(Q2M_BUF_STATIC_VERTEX, sizeof(vdata), &vdata);
    uint32_t ibo = q2m_buffer_create(Q2M_BUF_STATIC_INDEX, sizeof(indices), indices);
    if (!vbo || !ibo) {
        if (vbo) q2m_buffer_free(vbo);
        if (ibo) q2m_buffer_free(ibo);
        q2m_tex_free(whiteTex);
        return false;
    }

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, black);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_uniforms(&u, sizeof(u));
    q2m_cmd_set_layout(Q2M_LAYOUT_MD2_LERP, Q2M_VS_MD2);
    q2m_cmd_bind_stream_static(0, vbo, 0u, 4u);
    q2m_cmd_bind_stream_static(1, vbo, (uint32_t)offsetof(__typeof__(vdata), frame1), 4u);
    q2m_cmd_bind_stream_static(2, vbo, (uint32_t)offsetof(__typeof__(vdata), frame0), 4u);
    q2m_cmd_set_state(Q2M_SMOKE_MESH_MD2 | Q2M_SMOKE_MESH_LERP | Q2M_SMOKE_MESH_SHADE |
                      Q2M_SMOKE_INTENSITY_ENABLE | Q2M_SMOKE_CULL_DISABLE);
    q2m_cmd_set_textures(whiteTex, 0, 0, 0);
    q2m_draw_indexed_static(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U16, ibo, 0u, 6u);
    q2m_frame_submit(q2m_cmd_frame_end());

    uint8_t px[64 * 64 * 4];
    size_t stride = (size_t)w * 4u;
    bool ok = (q2m_read_pixels(0, 0, w, h, 4, false, px) == 0 &&
               check_rgba_pixel(px, stride, 8, 32, 0, 0, 0, 255) &&
               check_rgba_near(px, stride, 32, 32, 204, 102, 51, 2) &&
               check_rgba_pixel(px, stride, 56, 32, 0, 0, 0, 255));
    if (!ok) {
        const uint8_t *p0 = px + 32u * stride + 8u * 4u;
        const uint8_t *p1 = px + 32u * stride + 32u * 4u;
        const uint8_t *p2 = px + 32u * stride + 56u * 4u;
        fprintf(stderr, "FAIL entity_md2_lerp_and_shade: left=(%u,%u,%u) mid=(%u,%u,%u) right=(%u,%u,%u)\n",
                p0[0], p0[1], p0[2], p1[0], p1[1], p1[2], p2[0], p2[1], p2[2]);
    }

    q2m_buffer_free(vbo);
    q2m_buffer_free(ibo);
    q2m_tex_free(whiteTex);
    return ok;
}

static bool scene_entity_md5_skinning(void)
{
    const int w = 64, h = 64;
    const float black[4] = { 0.0f, 0.0f, 0.0f, 1.0f };
    uint32_t whiteTex = make_solid_static_tex(255, 255, 255, 255);
    if (!whiteTex)
        return false;

    struct {
        float             tc[4][2];
        Q2mSmokeMd5Vert   verts[4];
        Q2mSmokeMd5Weight weights[8];
        uint8_t           jointnums[16];
    } vdata = {
        .tc = {
            { 0.0f, 0.0f }, { 1.0f, 0.0f }, { 1.0f, 1.0f }, { 0.0f, 1.0f },
        },
        .verts = {
            { { 0.0f, 0.0f, 1.0f }, 0, 2 },
            { { 0.0f, 0.0f, 1.0f }, 2, 2 },
            { { 0.0f, 0.0f, 1.0f }, 4, 2 },
            { { 0.0f, 0.0f, 1.0f }, 6, 2 },
        },
        .weights = {
            { {  0.0f,   0.0f, 0.0f }, 0.5f },
            { {  0.0f,   0.0f, 0.0f }, 0.5f },
            { { 24.0f,   0.0f, 0.0f }, 0.5f },
            { {  0.0f, -24.0f, 0.0f }, 0.5f },
            { { 24.0f,  24.0f, 0.0f }, 0.5f },
            { { 24.0f, -24.0f, 0.0f }, 0.5f },
            { {  0.0f,  24.0f, 0.0f }, 0.5f },
            { { 24.0f,   0.0f, 0.0f }, 0.5f },
        },
        .jointnums = { 0, 1, 0, 1, 0, 1, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0 },
    };
    static const uint16_t indices[6] = { 0, 1, 2, 0, 2, 3 };
    Q2mSmokeJoint joints[2] = {
        {
            .pos  = { 10.0f, 10.0f, 0.0f, 1.0f },
            .axis = {
                { 1.0f, 0.0f, 0.0f, 0.0f },
                { 0.0f, 1.0f, 0.0f, 0.0f },
                { 0.0f, 0.0f, 1.0f, 0.0f },
            },
        },
        {
            .pos  = { 30.0f, 30.0f, 0.0f, 1.0f },
            .axis = {
                { 0.0f, -1.0f, 0.0f, 0.0f },
                { 1.0f,  0.0f, 0.0f, 0.0f },
                { 0.0f,  0.0f, 1.0f, 0.0f },
            },
        },
    };

    uint32_t vbo = q2m_buffer_create(Q2M_BUF_STATIC_VERTEX, sizeof(vdata), &vdata);
    uint32_t ibo = q2m_buffer_create(Q2M_BUF_STATIC_INDEX, sizeof(indices), indices);
    if (!vbo || !ibo) {
        if (vbo) q2m_buffer_free(vbo);
        if (ibo) q2m_buffer_free(ibo);
        q2m_tex_free(whiteTex);
        return false;
    }

    Q2mSmokeUniforms u;
    fill_ortho_uniforms(&u, 0.0f, (float)w, (float)h, 0.0f, -1.0f, 1.0f);
    u.mesh.color[0] = 0.2f; u.mesh.color[1] = 0.8f; u.mesh.color[2] = 0.4f; u.mesh.color[3] = 1.0f;
    u.mesh.weight_ofs = (uint32_t)offsetof(__typeof__(vdata), weights);
    u.mesh.jointnum_ofs = (uint32_t)offsetof(__typeof__(vdata), jointnums);

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, black);
    q2m_cmd_set_viewport(0, 0, w, h);
    uint32_t jointsOff = q2m_cmd_copy_to_ring(joints, sizeof(joints), 16u);
    q2m_cmd_set_uniforms(&u, sizeof(u));
    q2m_cmd_set_layout(Q2M_LAYOUT_MD5, Q2M_VS_MD5);
    q2m_cmd_bind_stream_static(0, vbo, (uint32_t)offsetof(__typeof__(vdata), tc), 4u);
    q2m_cmd_bind_stream_static(1, vbo, (uint32_t)offsetof(__typeof__(vdata), verts), 4u);
    q2m_cmd_bind_md5_joints(jointsOff, sizeof(joints), sizeof(vdata.weights) / sizeof(vdata.weights[0]));
    q2m_cmd_set_state(Q2M_SMOKE_MESH_MD5 | Q2M_SMOKE_MESH_LERP |
                      Q2M_SMOKE_INTENSITY_ENABLE | Q2M_SMOKE_CULL_DISABLE);
    q2m_cmd_set_textures(whiteTex, 0, 0, 0);
    q2m_draw_indexed_static(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U16, ibo, 0u, 6u);
    q2m_frame_submit(q2m_cmd_frame_end());

    uint8_t px[64 * 64 * 4];
    size_t stride = (size_t)w * 4u;
    bool ok = (q2m_read_pixels(0, 0, w, h, 4, false, px) == 0 &&
               check_rgba_pixel(px, stride, 8, 8, 0, 0, 0, 255) &&
               check_rgba_near(px, stride, 32, 32, 51, 204, 102, 2) &&
               check_rgba_pixel(px, stride, 56, 56, 0, 0, 0, 255));
    if (!ok) {
        const uint8_t *p0 = px + 8u * stride + 8u * 4u;
        const uint8_t *p1 = px + 32u * stride + 32u * 4u;
        const uint8_t *p2 = px + 56u * stride + 56u * 4u;
        fprintf(stderr, "FAIL entity_md5_skinning: tl=(%u,%u,%u) mid=(%u,%u,%u) br=(%u,%u,%u)\n",
                p0[0], p0[1], p0[2], p1[0], p1[1], p1[2], p2[0], p2[1], p2[2]);
    }

    q2m_buffer_free(vbo);
    q2m_buffer_free(ibo);
    q2m_tex_free(whiteTex);
    return ok;
}

static bool scene_entity_shadow_stencil(void)
{
    const int w = 64, h = 64;
    const float grey[4] = { 200.0f / 255.0f, 200.0f / 255.0f, 200.0f / 255.0f, 1.0f };
    Q2mSmokeUniforms u;
    fill_ortho_uniforms(&u, 0.0f, (float)w, (float)h, 0.0f, -1.0f, 1.0f);
    u.mesh.newscale[0] = 1.0f; u.mesh.newscale[1] = 1.0f; u.mesh.newscale[2] = 1.0f;
    u.mesh.color[0] = 0.0f; u.mesh.color[1] = 0.0f; u.mesh.color[2] = 0.0f; u.mesh.color[3] = 0.5f;

    uint32_t whiteTex = make_solid_static_tex(255, 255, 255, 255);
    if (!whiteTex)
        return false;

    struct {
        float           tc[8][2];
        Q2mSmokeMd2Vert verts[8];
    } vdata = {
        .tc = {
            { 0, 0 }, { 1, 0 }, { 1, 1 }, { 0, 1 },
            { 0, 0 }, { 1, 0 }, { 1, 1 }, { 0, 1 },
        },
        .verts = {
            { {  0,  0, 0 }, { 0, 0 } },
            { { 44,  0, 0 }, { 0, 0 } },
            { { 44, 64, 0 }, { 0, 0 } },
            { {  0, 64, 0 }, { 0, 0 } },
            { { 20,  0, 0 }, { 0, 0 } },
            { { 64,  0, 0 }, { 0, 0 } },
            { { 64, 64, 0 }, { 0, 0 } },
            { { 20, 64, 0 }, { 0, 0 } },
        },
    };
    static const uint16_t indices[12] = { 0, 1, 2, 0, 2, 3, 4, 5, 6, 4, 6, 7 };
    uint32_t vbo = q2m_buffer_create(Q2M_BUF_STATIC_VERTEX, sizeof(vdata), &vdata);
    uint32_t ibo = q2m_buffer_create(Q2M_BUF_STATIC_INDEX, sizeof(indices), indices);
    if (!vbo || !ibo) {
        if (vbo) q2m_buffer_free(vbo);
        if (ibo) q2m_buffer_free(ibo);
        q2m_tex_free(whiteTex);
        return false;
    }

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, grey);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_uniforms(&u, sizeof(u));
    q2m_cmd_set_layout(Q2M_LAYOUT_MD2_STATIC, Q2M_VS_MD2);
    q2m_cmd_bind_stream_static(0, vbo, 0u, 8u);
    q2m_cmd_bind_stream_static(1, vbo, (uint32_t)offsetof(__typeof__(vdata), verts), 8u);
    q2m_cmd_set_state(Q2M_SMOKE_MESH_MD2 | Q2M_SMOKE_BLEND_BLEND | Q2M_SMOKE_CULL_DISABLE);
    q2m_cmd_set_textures(whiteTex, 0, 0, 0);
    q2m_cmd_set_stencil_shadow(true);
    q2m_cmd_set_depth_bias(true);
    q2m_draw_indexed_static(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U16, ibo, 0u, 6u);
    q2m_draw_indexed_static(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U16, ibo, 6u * (uint32_t)sizeof(uint16_t), 6u);
    q2m_cmd_set_depth_bias(false);
    q2m_cmd_set_stencil_shadow(false);
    q2m_frame_submit(q2m_cmd_frame_end());

    uint8_t px[64 * 64 * 4];
    size_t stride = (size_t)w * 4u;
    bool ok = (q2m_read_pixels(0, 0, w, h, 4, false, px) == 0 &&
               check_rgba_near(px, stride, 10, 32, 100, 100, 100, 2) &&
               check_rgba_near(px, stride, 32, 32, 100, 100, 100, 2) &&
               check_rgba_near(px, stride, 54, 32, 100, 100, 100, 2));

    char stats[384];
    q2m_stats_line(stats, sizeof(stats));
    if (ok && (!strstr(stats, "shadow_draws=") || strstr(stats, "shadow_draws=0 "))) {
        fprintf(stderr, "FAIL entity_shadow_stencil: expected shadow_draws > 0 in %s\n", stats);
        ok = false;
    }
    if (!ok) {
        const uint8_t *p0 = px + 32u * stride + 10u * 4u;
        const uint8_t *p1 = px + 32u * stride + 32u * 4u;
        const uint8_t *p2 = px + 32u * stride + 54u * 4u;
        fprintf(stderr, "FAIL entity_shadow_stencil: left=(%u,%u,%u) overlap=(%u,%u,%u) right=(%u,%u,%u)\n",
                p0[0], p0[1], p0[2], p1[0], p1[1], p1[2], p2[0], p2[1], p2[2]);
    }

    q2m_buffer_free(vbo);
    q2m_buffer_free(ibo);
    q2m_tex_free(whiteTex);
    return ok;
}

static bool scene_entity_depthhack_range(void)
{
    const int w = 64, h = 64;
    const float black[4] = { 0.0f, 0.0f, 0.0f, 1.0f };
    Q2mSmokeUniforms u;
    fill_ortho_uniforms(&u, 0.0f, (float)w, (float)h, 0.0f, 0.0f, 1.0f);

    uint32_t redTex = make_solid_static_tex(255, 0, 0, 255);
    uint32_t greenTex = make_solid_static_tex(0, 255, 0, 255);
    uint32_t blueTex = make_solid_static_tex(0, 0, 255, 255);
    if (!redTex || !greenTex || !blueTex) {
        if (redTex) q2m_tex_free(redTex);
        if (greenTex) q2m_tex_free(greenTex);
        if (blueTex) q2m_tex_free(blueTex);
        return false;
    }

    Q2mSmokeVert3D verts[12] = {
        {  0.0f,  0.0f, -0.5f, U32_SMOKE_WHITE, 0, 0, 0, 0 },
        { 64.0f,  0.0f, -0.5f, U32_SMOKE_WHITE, 1, 0, 0, 0 },
        { 64.0f, 64.0f, -0.5f, U32_SMOKE_WHITE, 1, 1, 0, 0 },
        {  0.0f, 64.0f, -0.5f, U32_SMOKE_WHITE, 0, 1, 0, 0 },
        {  0.0f,  0.0f, -0.8f, U32_SMOKE_WHITE, 0, 0, 0, 0 },
        { 32.0f,  0.0f, -0.8f, U32_SMOKE_WHITE, 1, 0, 0, 0 },
        { 32.0f, 64.0f, -0.8f, U32_SMOKE_WHITE, 1, 1, 0, 0 },
        {  0.0f, 64.0f, -0.8f, U32_SMOKE_WHITE, 0, 1, 0, 0 },
        { 32.0f,  0.0f, -0.8f, U32_SMOKE_WHITE, 0, 0, 0, 0 },
        { 64.0f,  0.0f, -0.8f, U32_SMOKE_WHITE, 1, 0, 0, 0 },
        { 64.0f, 64.0f, -0.8f, U32_SMOKE_WHITE, 1, 1, 0, 0 },
        { 32.0f, 64.0f, -0.8f, U32_SMOKE_WHITE, 0, 1, 0, 0 },
    };
    uint32_t vbo = q2m_buffer_create(Q2M_BUF_STATIC_VERTEX, sizeof(verts), verts);
    if (!vbo) {
        q2m_tex_free(redTex);
        q2m_tex_free(greenTex);
        q2m_tex_free(blueTex);
        return false;
    }

    static const uint32_t idx0[6] = { 0, 1, 2, 0, 2, 3 };
    static const uint32_t idx1[6] = { 4, 5, 6, 4, 6, 7 };
    static const uint32_t idx2[6] = { 8, 9, 10, 8, 10, 11 };

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, black);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_uniforms(&u, sizeof(u));
    q2m_cmd_set_layout(Q2M_LAYOUT_VA_3D, Q2M_VS_GENERIC);
    q2m_cmd_bind_stream_static(0, vbo, 0u, 12u);
    q2m_cmd_set_state(Q2M_SMOKE_TEXTURE_REPLACE | Q2M_SMOKE_CULL_DISABLE);

    q2m_cmd_set_depth_range(Q2M_DEPTH_RANGE_FULL);
    q2m_cmd_set_textures(redTex, 0, 0, 0);
    q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U32, idx0, 6);

    q2m_cmd_set_textures(greenTex, 0, 0, 0);
    q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U32, idx1, 6);

    q2m_cmd_set_depth_range(Q2M_DEPTH_RANGE_HACK);
    q2m_cmd_set_textures(blueTex, 0, 0, 0);
    q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U32, idx2, 6);
    q2m_cmd_set_depth_range(Q2M_DEPTH_RANGE_FULL);
    q2m_frame_submit(q2m_cmd_frame_end());

    uint8_t px[64 * 64 * 4];
    size_t stride = (size_t)w * 4u;
    bool ok = (q2m_read_pixels(0, 0, w, h, 4, false, px) == 0 &&
               check_rgba_pixel(px, stride, 16, 32, 255, 0, 0, 255) &&
               check_rgba_pixel(px, stride, 48, 32, 0, 0, 255, 255));
    if (!ok) {
        const uint8_t *p0 = px + 32u * stride + 16u * 4u;
        const uint8_t *p1 = px + 32u * stride + 48u * 4u;
        fprintf(stderr, "FAIL entity_depthhack_range: full=(%u,%u,%u) hack=(%u,%u,%u)\n",
                p0[0], p0[1], p0[2], p1[0], p1[1], p1[2]);
    }

    q2m_buffer_free(vbo);
    q2m_tex_free(redTex);
    q2m_tex_free(greenTex);
    q2m_tex_free(blueTex);
    return ok;
}

static bool scene_entity_midpass_clear_triangle(void)
{
    const int w = 64, h = 64;
    const float grey[4] = { 0.5f, 0.5f, 0.5f, 1.0f };
    Q2mSmokeUniforms u;
    fill_ortho_uniforms(&u, 0.0f, (float)w, (float)h, 0.0f, 0.0f, 1.0f);

    uint32_t redTex = make_solid_static_tex(255, 0, 0, 255);
    uint32_t greenTex = make_solid_static_tex(0, 255, 0, 255);
    if (!redTex || !greenTex) {
        if (redTex) q2m_tex_free(redTex);
        if (greenTex) q2m_tex_free(greenTex);
        return false;
    }

    Q2mSmokeVert3D verts[8] = {
        {  0.0f,  0.0f, -0.25f, U32_SMOKE_WHITE, 0, 0, 0, 0 },
        { 64.0f,  0.0f, -0.25f, U32_SMOKE_WHITE, 1, 0, 0, 0 },
        { 64.0f, 64.0f, -0.25f, U32_SMOKE_WHITE, 1, 1, 0, 0 },
        {  0.0f, 64.0f, -0.25f, U32_SMOKE_WHITE, 0, 1, 0, 0 },
        { 32.0f,  0.0f, -0.75f, U32_SMOKE_WHITE, 0, 0, 0, 0 },
        { 64.0f,  0.0f, -0.75f, U32_SMOKE_WHITE, 1, 0, 0, 0 },
        { 64.0f, 64.0f, -0.75f, U32_SMOKE_WHITE, 1, 1, 0, 0 },
        { 32.0f, 64.0f, -0.75f, U32_SMOKE_WHITE, 0, 1, 0, 0 },
    };
    uint32_t vbo = q2m_buffer_create(Q2M_BUF_STATIC_VERTEX, sizeof(verts), verts);
    if (!vbo) {
        q2m_tex_free(redTex);
        q2m_tex_free(greenTex);
        return false;
    }
    static const uint32_t idx0[6] = { 0, 1, 2, 0, 2, 3 };
    static const uint32_t idx1[6] = { 4, 5, 6, 4, 6, 7 };

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, grey);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_uniforms(&u, sizeof(u));
    q2m_cmd_set_layout(Q2M_LAYOUT_VA_3D, Q2M_VS_GENERIC);
    q2m_cmd_bind_stream_static(0, vbo, 0u, 8u);
    q2m_cmd_set_state(Q2M_SMOKE_TEXTURE_REPLACE | Q2M_SMOKE_CULL_DISABLE);
    q2m_cmd_set_stencil_shadow(true);
    q2m_cmd_set_textures(redTex, 0, 0, 0);
    q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U32, idx0, 6);

    q2m_clear_quad(false, true, true, NULL);

    q2m_cmd_set_textures(greenTex, 0, 0, 0);
    q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U32, idx1, 6);
    q2m_cmd_set_stencil_shadow(false);
    q2m_frame_submit(q2m_cmd_frame_end());

    uint8_t px[64 * 64 * 4];
    size_t stride = (size_t)w * 4u;
    bool ok = (q2m_read_pixels(0, 0, w, h, 4, false, px) == 0 &&
               check_rgba_pixel(px, stride, 16, 32, 255, 0, 0, 255) &&
               check_rgba_pixel(px, stride, 48, 32, 0, 255, 0, 255));
    if (!ok) {
        const uint8_t *p0 = px + 32u * stride + 16u * 4u;
        const uint8_t *p1 = px + 32u * stride + 48u * 4u;
        fprintf(stderr, "FAIL entity_midpass_clear_triangle: left=(%u,%u,%u) right=(%u,%u,%u)\n",
                p0[0], p0[1], p0[2], p1[0], p1[1], p1[2]);
    }

    q2m_buffer_free(vbo);
    q2m_tex_free(redTex);
    q2m_tex_free(greenTex);
    return ok;
}

static bool scene_entity_showtris_lines(void)
{
    const int w = 64, h = 64;
    const float black[4] = { 0.0f, 0.0f, 0.0f, 1.0f };
    Q2mSmokeUniforms u;
    fill_ortho_uniforms(&u, 0.0f, (float)w, (float)h, 0.0f, 0.0f, 1.0f);

    uint32_t blueTex = make_solid_static_tex(0, 0, 255, 255);
    uint32_t whiteTex = make_solid_static_tex(255, 255, 255, 255);
    if (!blueTex || !whiteTex) {
        if (blueTex) q2m_tex_free(blueTex);
        if (whiteTex) q2m_tex_free(whiteTex);
        return false;
    }

    Q2mSmokeVert3D verts[4] = {
        {  8.0f,  8.0f, -0.5f, U32_SMOKE_WHITE, 0, 0, 0, 0 },
        { 56.0f,  8.0f, -0.5f, U32_SMOKE_WHITE, 1, 0, 0, 0 },
        { 56.0f, 56.0f, -0.5f, U32_SMOKE_WHITE, 1, 1, 0, 0 },
        {  8.0f, 56.0f, -0.5f, U32_SMOKE_WHITE, 0, 1, 0, 0 },
    };
    uint32_t vbo = q2m_buffer_create(Q2M_BUF_STATIC_VERTEX, sizeof(verts), verts);
    if (!vbo) {
        q2m_tex_free(blueTex);
        q2m_tex_free(whiteTex);
        return false;
    }
    static const uint32_t idx[6] = { 0, 1, 2, 0, 2, 3 };

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, black);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_uniforms(&u, sizeof(u));
    q2m_cmd_set_layout(Q2M_LAYOUT_VA_3D, Q2M_VS_GENERIC);
    q2m_cmd_bind_stream_static(0, vbo, 0u, 4u);

    q2m_cmd_set_state(Q2M_SMOKE_TEXTURE_REPLACE | Q2M_SMOKE_CULL_DISABLE);
    q2m_cmd_set_textures(blueTex, 0, 0, 0);
    q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U32, idx, 6);

    q2m_cmd_set_state(Q2M_SMOKE_DEPTHMASK_FALSE | Q2M_SMOKE_TEXTURE_REPLACE | Q2M_SMOKE_CULL_DISABLE);
    q2m_cmd_set_textures(whiteTex, 0, 0, 0);
    q2m_cmd_set_depth_range(Q2M_DEPTH_RANGE_OUTLINES);
    q2m_cmd_set_fill_lines(true);
    q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U32, idx, 6);
    q2m_cmd_set_fill_lines(false);
    q2m_cmd_set_depth_range(Q2M_DEPTH_RANGE_FULL);
    q2m_frame_submit(q2m_cmd_frame_end());

    uint8_t px[64 * 64 * 4];
    size_t stride = (size_t)w * 4u;
    bool ok = (q2m_read_pixels(0, 0, w, h, 4, false, px) == 0 &&
               check_rgba_pixel(px, stride, 20, 44, 0, 0, 255, 255) &&
               check_rgba_pixel(px, stride, 44, 20, 0, 0, 255, 255));
    int whiteCount = 0;
    for (int y = 0; ok && y < h; y++) {
        for (int x = 0; x < w; x++) {
            const uint8_t *p = px + (size_t)y * stride + (size_t)x * 4u;
            if (p[0] == 255 && p[1] == 255 && p[2] == 255)
                whiteCount++;
        }
    }
    if (!ok || whiteCount < 40) {
        fprintf(stderr, "FAIL entity_showtris_lines: ok=%d whiteCount=%d\n", ok ? 1 : 0, whiteCount);
        ok = false;
    }

    q2m_buffer_free(vbo);
    q2m_tex_free(blueTex);
    q2m_tex_free(whiteTex);
    return ok;
}

static bool scene_entity_flare_occlusion(void)
{
    const int w = 64, h = 64;
    const float black[4] = { 0.0f, 0.0f, 0.0f, 1.0f };
    Q2mSmokeUniforms u;
    fill_ortho_uniforms(&u, 0.0f, (float)w, (float)h, 0.0f, 0.0f, 1.0f);

    uint32_t redTex = make_solid_static_tex(255, 0, 0, 255);
    if (!redTex)
        return false;

    Q2mSmokeVert3D wallVerts[4] = {
        {  0.0f,  0.0f, -0.3f, U32_SMOKE_WHITE, 0, 0, 0, 0 },
        { 64.0f,  0.0f, -0.3f, U32_SMOKE_WHITE, 1, 0, 0, 0 },
        { 64.0f, 64.0f, -0.3f, U32_SMOKE_WHITE, 1, 1, 0, 0 },
        {  0.0f, 64.0f, -0.3f, U32_SMOKE_WHITE, 0, 1, 0, 0 },
    };
    static const uint32_t wallIdx[6] = { 0, 1, 2, 0, 2, 3 };
    float behindVerts[12] = {
        16.0f, 16.0f, -0.7f,
        16.0f, 48.0f, -0.7f,
        48.0f, 16.0f, -0.7f,
        48.0f, 48.0f, -0.7f,
    };
    float frontVerts[12] = {
        16.0f, 16.0f, -0.1f,
        16.0f, 48.0f, -0.1f,
        48.0f, 16.0f, -0.1f,
        48.0f, 48.0f, -0.1f,
    };

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, black);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_uniforms(&u, sizeof(u));
    q2m_cmd_set_layout(Q2M_LAYOUT_VA_3D, Q2M_VS_GENERIC);
    q2m_cmd_bind_stream_ring(0, wallVerts, sizeof(wallVerts), 4u);
    q2m_cmd_set_state(Q2M_SMOKE_TEXTURE_REPLACE | Q2M_SMOKE_CULL_DISABLE);
    q2m_cmd_set_textures(redTex, 0, 0, 0);
    q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U32, wallIdx, 6);

    q2m_cmd_set_layout(Q2M_LAYOUT_VA_OCCLUDE, Q2M_VS_GENERIC);
    q2m_cmd_set_state(Q2M_SMOKE_DEPTHMASK_FALSE | Q2M_SMOKE_CULL_DISABLE);
    q2m_cmd_set_color_mask(false);

    q2m_cmd_bind_stream_ring(0, behindVerts, sizeof(behindVerts), 4u);
    q2m_occlusion_begin(0u);
    q2m_draw_arrays(Q2M_PRIM_TRISTRIP, 0u, 4u);
    q2m_occlusion_end(0u);

    q2m_cmd_bind_stream_ring(0, frontVerts, sizeof(frontVerts), 4u);
    q2m_occlusion_begin(1u);
    q2m_draw_arrays(Q2M_PRIM_TRISTRIP, 0u, 4u);
    q2m_occlusion_end(1u);

    q2m_cmd_set_color_mask(true);
    q2m_frame_submit(q2m_cmd_frame_end());

    uint8_t px[64 * 64 * 4];
    size_t stride = (size_t)w * 4u;
    bool ok = (q2m_read_pixels(0, 0, w, h, 4, false, px) == 0 &&
               check_rgba_pixel(px, stride, 32, 32, 255, 0, 0, 255));

    bool vis0 = true, vis1 = false;
    bool ready0 = false, ready1 = false;
    for (int tries = 0; tries < 200 && (!ready0 || !ready1); tries++) {
        if (!ready0)
            ready0 = q2m_query_result(0u, &vis0);
        if (!ready1)
            ready1 = q2m_query_result(1u, &vis1);
        if (!ready0 || !ready1)
            usleep(1000);
    }

    if (!ok || !ready0 || !ready1 || vis0 || !vis1) {
        fprintf(stderr, "FAIL entity_flare_occlusion: pxOk=%d ready=(%d,%d) vis=(%d,%d) want=(0,1)\n",
                ok ? 1 : 0, ready0 ? 1 : 0, ready1 ? 1 : 0, vis0 ? 1 : 0, vis1 ? 1 : 0);
        ok = false;
    }

    q2m_tex_free(redTex);
    return ok;
}

static bool parse_stat_u64(const char *stats, const char *key, uint64_t *out)
{
    size_t klen = strlen(key);
    const char *p = stats;
    while ((p = strstr(p, key)) != NULL) {
        if ((p == stats || p[-1] == ' ') && p[klen] == '=') {
            char *end = NULL;
            unsigned long long v = strtoull(p + klen + 1, &end, 10);
            if (end && end != p + klen + 1) {
                *out = (uint64_t)v;
                return true;
            }
        }
        p += klen;
    }
    return false;
}

static bool draw_brightskin(unsigned mode)
{
    const int w = 64, h = 64;
    const float black[4] = { 0.0f, 0.0f, 0.0f, 1.0f };
    Q2mSmokeUniforms uBright, uNormal;
    fill_ortho_uniforms(&uBright, 0.0f, (float)w, (float)h, 0.0f, -32.0f, 32.0f);
    uBright.intensity = 2.0f;
    uBright.mesh.newscale[0] = 1.0f;
    uBright.mesh.newscale[1] = 1.0f;
    uBright.mesh.newscale[2] = 1.0f;
    uBright.mesh.shadedir[0] = 0.0f;
    uBright.mesh.shadedir[1] = 0.0f;
    uBright.mesh.shadedir[2] = 1.0f;
    uBright.mesh.color[0] = 1.0f;
    uBright.mesh.color[3] = 1.0f;
    uBright.mesh.pad_0[0] = 0xff0000;
    uBright.mesh.pad_0[1] = 0x00ff00;
    uBright.mesh.pad_0[2] = 0x0000ff;
    uBright.mesh.pad_0[3] = mode;

    fill_ortho_uniforms(&uNormal, 0.0f, (float)w, (float)h, 0.0f, -1.0f, 1.0f);
    uNormal.intensity = 2.0f;
    uNormal.mesh.newscale[0] = 1.0f;
    uNormal.mesh.newscale[1] = 1.0f;
    uNormal.mesh.newscale[2] = 1.0f;
    uNormal.mesh.shadedir[0] = 0.0f;
    uNormal.mesh.shadedir[1] = 0.0f;
    uNormal.mesh.shadedir[2] = 1.0f;
    uNormal.mesh.color[0] = 0.3f;
    uNormal.mesh.color[1] = 0.3f;
    uNormal.mesh.color[2] = 0.3f;
    uNormal.mesh.color[3] = 1.0f;

    uint32_t whiteTex = make_solid_static_tex(255, 255, 255, 255);
    uint32_t skinTex = make_solid_static_tex(200, 80, 60, 255);
    if (!whiteTex || !skinTex) {
        if (whiteTex) q2m_tex_free(whiteTex);
        if (skinTex) q2m_tex_free(skinTex);
        return false;
    }

    struct {
        float           tc[12][2];
        Q2mSmokeMd2Vert verts[12];
    } vdata = {
        .tc = {
            { 0, 0 }, { 1, 0 }, { 1, 1 }, { 0, 1 },
            { 0, 0 }, { 1, 0 }, { 1, 1 }, { 0, 1 },
            { 0, 0 }, { 1, 0 }, { 1, 1 }, { 0, 1 },
        },
        .verts = {
            { {  0,  0, 24 }, {   0, 0 } },
            { { 20,  0, 24 }, {   0, 0 } },
            { { 20, 64,-16 }, {   0, 0 } },
            { {  0, 64,-16 }, {   0, 0 } },
            { { 22,  0, 24 }, { 128, 0 } },
            { { 42,  0, 24 }, { 128, 0 } },
            { { 42, 64,-16 }, { 128, 0 } },
            { { 22, 64,-16 }, { 128, 0 } },
            { { 44,  0, 0 }, {   0, 0 } },
            { { 64,  0, 0 }, {   0, 0 } },
            { { 64, 64, 0 }, {   0, 0 } },
            { { 44, 64, 0 }, {   0, 0 } },
        },
    };
    static const uint16_t indices[18] = {
        0, 1, 2, 0, 2, 3,
        4, 5, 6, 4, 6, 7,
        8, 9, 10, 8, 10, 11,
    };
    uint32_t vbo = q2m_buffer_create(Q2M_BUF_STATIC_VERTEX, sizeof(vdata), &vdata);
    uint32_t ibo = q2m_buffer_create(Q2M_BUF_STATIC_INDEX, sizeof(indices), indices);
    if (!vbo || !ibo) {
        if (vbo) q2m_buffer_free(vbo);
        if (ibo) q2m_buffer_free(ibo);
        q2m_tex_free(whiteTex);
        q2m_tex_free(skinTex);
        return false;
    }

    char beforeStats[512], afterStats[512];
    uint64_t psoBefore = 0, psoAfter = 0;
    q2m_stats_line(beforeStats, sizeof(beforeStats));
    parse_stat_u64(beforeStats, "pso_after_frame1", &psoBefore);

    uint64_t state = Q2M_SMOKE_MESH_MD2 | Q2M_SMOKE_MESH_SHADE |
                     Q2M_SMOKE_INTENSITY_ENABLE | Q2M_SMOKE_CULL_DISABLE;

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, black);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_layout(Q2M_LAYOUT_MD2_STATIC, Q2M_VS_MD2);
    q2m_cmd_bind_stream_static(0, vbo, 0u, 12u);
    q2m_cmd_bind_stream_static(1, vbo, (uint32_t)offsetof(__typeof__(vdata), verts), 12u);
    q2m_cmd_set_state(state);

    q2m_cmd_set_uniforms(&uBright, sizeof(uBright));
    q2m_cmd_set_textures(mode == 1 ? skinTex : whiteTex, 0, 0, 0);
    q2m_draw_indexed_static(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U16, ibo, 0u, 6u);

    uBright.mesh.pad_0[0] = uBright.mesh.pad_0[1] = uBright.mesh.pad_0[2] = 0xffff00;
    q2m_cmd_set_uniforms(&uBright, sizeof(uBright));
    q2m_draw_indexed_static(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U16, ibo, 6u * sizeof(uint16_t), 6u);

    q2m_cmd_set_uniforms(&uNormal, sizeof(uNormal));
    q2m_cmd_set_textures(skinTex, 0, 0, 0);
    q2m_draw_indexed_static(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U16, ibo,
                            12u * (uint32_t)sizeof(uint16_t), 6u);
    q2m_frame_submit(q2m_cmd_frame_end());

    uint8_t px[64 * 64 * 4];
    size_t stride = (size_t)w * 4u;
    bool ok = (q2m_read_pixels(0, 0, w, h, 4, false, px) == 0);
    int lit = mode == 1 ? 208 : 255;
    int back = mode == 1 ? 125 : 217;
    if (!ok || !check_rgba_near(px, stride, 10, 8, lit, 0, 0, 3) ||
        !check_rgba_near(px, stride, 10, 32, 0, lit, 0, 3) ||
        !check_rgba_near(px, stride, 10, 56, 0, 0, lit, 3) ||
        !check_rgba_near(px, stride, 32, 8, back, back, 0, 3) ||
        !check_rgba_near(px, stride, 32, 56, back, back, 0, 3) ||
        !check_rgba_near(px, stride, 54, 32, 240, 96, 72, 3)) {
        fprintf(stderr, "FAIL entity_brightskin mode %u: head/body/legs, weapon or normal skin\n", mode);
        ok = false;
    }

    q2m_stats_line(afterStats, sizeof(afterStats));
    parse_stat_u64(afterStats, "pso_after_frame1", &psoAfter);
    if (ok && psoAfter != psoBefore) {
        fprintf(stderr, "FAIL entity_brightskin: pso_after_frame1 changed %llu -> %llu\n",
                (unsigned long long)psoBefore, (unsigned long long)psoAfter);
        ok = false;
    }

    q2m_buffer_free(vbo);
    q2m_buffer_free(ibo);
    q2m_tex_free(whiteTex);
    q2m_tex_free(skinTex);
    return ok;
}

static bool scene_entity_brightskin(void)
{
    return draw_brightskin(1) && draw_brightskin(2);
}

static void draw_post_quad(float w, float h, uint32_t tex0, uint32_t tex1, uint64_t extraBits)
{
    float verts[16] = {
        0.0f, 0.0f, 0.0f, 0.0f,
        0.0f, h,    0.0f, 1.0f,
        w,    0.0f, 1.0f, 0.0f,
        w,    h,    1.0f, 1.0f,
    };
    q2m_cmd_set_layout(Q2M_LAYOUT_VA_POSTPROCESS, Q2M_VS_GENERIC);
    q2m_cmd_set_state(Q2M_SMOKE_2D_BASE | Q2M_SMOKE_TEXTURE_REPLACE | extraBits);
    q2m_cmd_set_textures(tex0, tex1, 0, 0);
    q2m_cmd_bind_stream_ring(0, verts, sizeof(verts), 4);
    q2m_draw_arrays(Q2M_PRIM_TRISTRIP, 0, 4);
}

static void build_smoke_blur_table(q2m_blur_table_t *tbl, float sigma)
{
    memset(tbl, 0, sizeof(*tbl));
    int radius = (int)(sigma * 2.0f + 0.5f);
    if (radius > 50)
        radius = 50;
    if (radius < 1) {
        tbl->count = 1;
        tbl->offsets[0] = 0.0f;
        tbl->weights[0] = 1.0f;
        return;
    }
    float weights[51];
    float sum = 0.0f;
    float inv_sigma2 = 1.0f / (sigma * sigma);
    for (int i = 0; i <= radius; i++) {
        float wt = expf(-(float)(i * i) * inv_sigma2);
        weights[i] = wt;
        sum += (i == 0) ? wt : (2.0f * wt);
    }
    for (int i = 0; i <= radius; i++)
        weights[i] /= sum;

    int count = 0;
    tbl->offsets[count] = 0.0f;
    tbl->weights[count] = weights[0];
    count++;
    for (int i = 1; i <= radius && count < Q2M_MAX_BLUR_TAPS; i += 2) {
        float w1 = weights[i];
        float w2 = (i + 1 <= radius) ? weights[i + 1] : 0.0f;
        float wt = w1 + w2;
        tbl->offsets[count] = (wt > 0.0f) ? ((float)i * w1 + (float)(i + 1) * w2) / wt : (float)i;
        tbl->weights[count] = wt;
        count++;
    }
    tbl->count = count;
}

static bool scene_post_quad_tflip(void)
{
    const int w = 64, h = 64;
    const float black[4] = { 0.0f, 0.0f, 0.0f, 1.0f };
    Q2mSmokeUniforms u;
    fill_ortho_uniforms(&u, 0.0f, (float)w, (float)h, 0.0f, -1.0f, 1.0f);

    q2m_variant_cfg_t postCfg = { .fog = false, .bloom = true, .samples = 1 };
    q2m_pso_precreate(&postCfg, false);

    if (!q2m_post_targets(w, h, false))
        return false;

    uint32_t sceneTex = q2m_tex_alloc();
    uint32_t redTex = make_solid_static_tex(255, 0, 0, 255);
    uint32_t greenTex = make_solid_static_tex(0, 255, 0, 255);
    uint32_t whiteTex = make_solid_static_tex(255, 255, 255, 255);
    if (!sceneTex || !redTex || !greenTex || !whiteTex) {
        if (sceneTex) q2m_tex_free(sceneTex);
        if (redTex) q2m_tex_free(redTex);
        if (greenTex) q2m_tex_free(greenTex);
        if (whiteTex) q2m_tex_free(whiteTex);
        return false;
    }
    q2m_tex_bind_post(sceneTex, Q2M_POST_SCENE, Q2M_SAMPLER_LINEAR_CLAMP_NOMIP);

    char beforeStats[512];
    uint64_t psoBefore = 0, psoAfter = 0;
    q2m_stats_line(beforeStats, sizeof(beforeStats));
    parse_stat_u64(beforeStats, "pso_after_frame1", &psoBefore);

    Q2mSmokeVert3D tlQuad[4] = {
        {  0.0f,  0.0f, 0.0f, U32_SMOKE_WHITE, 0, 0, 0, 0 },
        { 32.0f,  0.0f, 0.0f, U32_SMOKE_WHITE, 1, 0, 0, 0 },
        { 32.0f, 32.0f, 0.0f, U32_SMOKE_WHITE, 1, 1, 0, 0 },
        {  0.0f, 32.0f, 0.0f, U32_SMOKE_WHITE, 0, 1, 0, 0 },
    };
    Q2mSmokeVert3D brQuad[4] = {
        { 32.0f, 32.0f, 0.0f, U32_SMOKE_WHITE, 0, 0, 0, 0 },
        { 64.0f, 32.0f, 0.0f, U32_SMOKE_WHITE, 1, 0, 0, 0 },
        { 64.0f, 64.0f, 0.0f, U32_SMOKE_WHITE, 1, 1, 0, 0 },
        { 32.0f, 64.0f, 0.0f, U32_SMOKE_WHITE, 0, 1, 0, 0 },
    };
    static const uint32_t qidx[6] = { 0, 1, 2, 0, 2, 3 };

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_segment_begin(Q2M_TGT_SCENE);
    q2m_clear_quad(true, true, true, black);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_uniforms(&u, sizeof(u));
    q2m_cmd_set_layout(Q2M_LAYOUT_VA_3D, Q2M_VS_GENERIC);
    q2m_cmd_set_state(Q2M_SMOKE_TEXTURE_REPLACE | Q2M_SMOKE_CULL_DISABLE);
    q2m_cmd_set_textures(redTex, 0, 0, 0);
    q2m_cmd_bind_stream_ring(0, tlQuad, sizeof(tlQuad), 4);
    q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U32, qidx, 6);
    q2m_cmd_set_textures(greenTex, 0, 0, 0);
    q2m_cmd_bind_stream_ring(0, brQuad, sizeof(brQuad), 4);
    q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U32, qidx, 6);

    q2m_segment_begin(Q2M_TGT_FRAME);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_uniforms(&u, sizeof(u));
    draw_post_quad((float)w, (float)h, sceneTex, 0, 0);
    q2m_frame_submit(q2m_cmd_frame_end());

    uint8_t px[64 * 64 * 4];
    size_t stride = (size_t)w * 4u;
    bool ok = (q2m_read_pixels(0, 0, w, h, 4, false, px) == 0 &&
               check_rgba_pixel(px, stride, 16, 16, 255, 0, 0, 255) &&
               check_rgba_pixel(px, stride, 48, 48, 0, 255, 0, 255) &&
               check_rgba_pixel(px, stride, 48, 16, 0, 0, 0, 255) &&
               check_rgba_pixel(px, stride, 16, 48, 0, 0, 0, 255));
    if (!ok) {
        const uint8_t *tl = px + 16u * stride + 16u * 4u;
        const uint8_t *br = px + 48u * stride + 48u * 4u;
        fprintf(stderr, "FAIL post_quad_tflip (orient): tl=(%u,%u,%u) br=(%u,%u,%u)\n",
                tl[0], tl[1], tl[2], br[0], br[1], br[2]);
    }

    Q2mSmokeVert3D stripe[4] = {
        { 28.0f,  0.0f, 0.0f, U32_SMOKE_WHITE, 0, 0, 0, 0 },
        { 36.0f,  0.0f, 0.0f, U32_SMOKE_WHITE, 1, 0, 0, 0 },
        { 36.0f, 64.0f, 0.0f, U32_SMOKE_WHITE, 1, 1, 0, 0 },
        { 28.0f, 64.0f, 0.0f, U32_SMOKE_WHITE, 0, 1, 0, 0 },
    };
    Q2mSmokeUniforms uw = u;
    uw.w_amp[0] = 0.15f;
    uw.w_amp[1] = 0.15f;
    uw.w_phase[0] = 6.283185f;
    uw.w_phase[1] = 6.283185f;
    uw.time = 1.0f;

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_segment_begin(Q2M_TGT_SCENE);
    q2m_clear_quad(true, true, true, black);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_uniforms(&u, sizeof(u));
    q2m_cmd_set_layout(Q2M_LAYOUT_VA_3D, Q2M_VS_GENERIC);
    q2m_cmd_set_state(Q2M_SMOKE_TEXTURE_REPLACE | Q2M_SMOKE_CULL_DISABLE);
    q2m_cmd_set_textures(whiteTex, 0, 0, 0);
    q2m_cmd_bind_stream_ring(0, stripe, sizeof(stripe), 4);
    q2m_draw_indexed_ring(Q2M_PRIM_TRIANGLES, Q2M_INDEX_U32, qidx, 6);

    q2m_segment_begin(Q2M_TGT_FRAME);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_uniforms(&uw, sizeof(uw));
    draw_post_quad((float)w, (float)h, sceneTex, 0, Q2M_SMOKE_WARP_ENABLE);
    q2m_frame_submit(q2m_cmd_frame_end());

    uint8_t warped[64 * 64 * 4];
    int shiftedOut = 0;
    if (ok && q2m_read_pixels(0, 0, w, h, 4, false, warped) == 0) {
        for (int y = 0; y < h; y++) {
            for (int x = 0; x < w; x++) {
                if (x >= 26 && x < 38)
                    continue;
                const uint8_t *p = warped + (size_t)y * stride + (size_t)x * 4u;
                if (p[0] > 64)
                    shiftedOut++;
            }
        }
        if (shiftedOut < 32) {
            fprintf(stderr, "FAIL post_quad_tflip (warp): shiftedOut=%d (< 32)\n", shiftedOut);
            ok = false;
        }
    } else {
        ok = false;
    }

    char afterStats[512];
    q2m_stats_line(afterStats, sizeof(afterStats));
    parse_stat_u64(afterStats, "pso_after_frame1", &psoAfter);
    if (ok && psoAfter != psoBefore) {
        fprintf(stderr, "FAIL post_quad_tflip: pso_after_frame1 changed %llu -> %llu\n",
                (unsigned long long)psoBefore, (unsigned long long)psoAfter);
        ok = false;
    }

    q2m_tex_free(sceneTex);
    q2m_tex_free(redTex);
    q2m_tex_free(greenTex);
    q2m_tex_free(whiteTex);
    return ok;
}

static bool scene_post_bloom_mrt_and_clear(void)
{
    const int w = 64, h = 64;
    const int qw = 16, qh = 16;
    const float darkBlue[4] = { 0.0f, 0.0f, 0.25f, 1.0f };
    Q2mSmokeUniforms uFull, uQ;
    fill_ortho_uniforms(&uFull, 0.0f, (float)w, (float)h, 0.0f, -1.0f, 1.0f);
    fill_ortho_uniforms(&uQ, 0.0f, (float)qw, (float)qh, 0.0f, -1.0f, 1.0f);

    if (!q2m_post_targets(w, h, true))
        return false;

    uint32_t sceneTex = q2m_tex_alloc();
    uint32_t bloomTex = q2m_tex_alloc();
    uint32_t blur0Tex = q2m_tex_alloc();
    uint32_t blur1Tex = q2m_tex_alloc();
    uint32_t redTex = make_solid_static_tex(255, 0, 0, 255);
    uint32_t whiteTex = make_solid_static_tex(255, 255, 255, 255);
    if (!sceneTex || !bloomTex || !blur0Tex || !blur1Tex || !redTex || !whiteTex) {
        if (sceneTex) q2m_tex_free(sceneTex);
        if (bloomTex) q2m_tex_free(bloomTex);
        if (blur0Tex) q2m_tex_free(blur0Tex);
        if (blur1Tex) q2m_tex_free(blur1Tex);
        if (redTex) q2m_tex_free(redTex);
        if (whiteTex) q2m_tex_free(whiteTex);
        return false;
    }
    q2m_tex_bind_post(sceneTex, Q2M_POST_SCENE, Q2M_SAMPLER_LINEAR_CLAMP_NOMIP);
    q2m_tex_bind_post(bloomTex, Q2M_POST_BLOOM, Q2M_SAMPLER_LINEAR_CLAMP_NOMIP);
    q2m_tex_bind_post(blur0Tex, Q2M_POST_BLUR_0, Q2M_SAMPLER_LINEAR_CLAMP_NOMIP);
    q2m_tex_bind_post(blur1Tex, Q2M_POST_BLUR_1, Q2M_SAMPLER_LINEAR_CLAMP_NOMIP);

    q2m_blur_table_t blur;
    build_smoke_blur_table(&blur, 2.0f);

    char beforeStats[512];
    uint64_t psoBefore = 0, psoAfter = 0;
    q2m_stats_line(beforeStats, sizeof(beforeStats));
    parse_stat_u64(beforeStats, "pso_after_frame1", &psoBefore);

    Q2mSmokeVertEffect centerBox[4] = {
        { 24.0f, 24.0f, 0.0f, 0.0f, 0.0f, U32_SMOKE_WHITE },
        { 24.0f, 40.0f, 0.0f, 0.0f, 1.0f, U32_SMOKE_WHITE },
        { 40.0f, 24.0f, 0.0f, 1.0f, 0.0f, U32_SMOKE_WHITE },
        { 40.0f, 40.0f, 0.0f, 1.0f, 1.0f, U32_SMOKE_WHITE },
    };
    uint64_t bloomShellState = Q2M_SMOKE_BLEND_BLEND | Q2M_SMOKE_CULL_DISABLE |
                               Q2M_SMOKE_BLOOM_GENERATE | Q2M_SMOKE_BLOOM_SHELL;

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_segment_begin(Q2M_TGT_SCENE_BLOOM);
    q2m_clear_quad(true, true, true, darkBlue);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_uniforms(&uFull, sizeof(uFull));
    q2m_cmd_set_layout(Q2M_LAYOUT_VA_EFFECT, Q2M_VS_GENERIC);
    q2m_cmd_set_state(bloomShellState);
    q2m_cmd_set_textures(redTex, 0, 0, 0);
    q2m_cmd_bind_stream_ring(0, centerBox, sizeof(centerBox), 4);
    q2m_draw_arrays(Q2M_PRIM_TRISTRIP, 0, 4);

    q2m_cmd_set_blur(&blur);
    q2m_segment_begin(Q2M_TGT_QUARTER_0);
    q2m_cmd_set_viewport(0, 0, qw, qh);
    uQ.fog_color[0] = 1.0f / (float)qw;
    uQ.fog_color[1] = 1.0f / (float)qh;
    q2m_cmd_set_uniforms(&uQ, sizeof(uQ));
    draw_post_quad((float)qw, (float)qh, bloomTex, 0, Q2M_SMOKE_BLUR_BOX);

    q2m_segment_begin(Q2M_TGT_QUARTER_1);
    q2m_cmd_set_viewport(0, 0, qw, qh);
    uQ.fog_color[0] = 0.0f;
    uQ.fog_color[1] = 1.0f / (float)qh;
    q2m_cmd_set_uniforms(&uQ, sizeof(uQ));
    draw_post_quad((float)qw, (float)qh, blur0Tex, 0, Q2M_SMOKE_BLUR_GAUSS);

    q2m_segment_begin(Q2M_TGT_QUARTER_0);
    q2m_cmd_set_viewport(0, 0, qw, qh);
    uQ.fog_color[0] = 1.0f / (float)qw;
    uQ.fog_color[1] = 0.0f;
    q2m_cmd_set_uniforms(&uQ, sizeof(uQ));
    draw_post_quad((float)qw, (float)qh, blur1Tex, 0, Q2M_SMOKE_BLUR_GAUSS);

    q2m_segment_begin(Q2M_TGT_FRAME);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_uniforms(&uFull, sizeof(uFull));
    draw_post_quad((float)w, (float)h, sceneTex, blur0Tex, Q2M_SMOKE_BLOOM_OUTPUT);
    q2m_frame_submit(q2m_cmd_frame_end());

    uint8_t px[64 * 64 * 4];
    size_t stride = (size_t)w * 4u;
    bool ok = (q2m_read_pixels(0, 0, w, h, 4, false, px) == 0);
    const uint8_t *center = px + 32u * stride + 32u * 4u;
    const uint8_t *halo = px + 32u * stride + 18u * 4u;
    const uint8_t *corner = px + 2u * stride + 2u * 4u;
    if (!ok || center[0] < 250 || halo[0] < 8 || halo[2] < 55 || corner[0] > 4 || corner[2] < 55) {
        fprintf(stderr, "FAIL post_bloom_mrt_and_clear (halo): center=(%u,%u,%u) halo=(%u,%u,%u) corner=(%u,%u,%u)\n",
                center[0], center[1], center[2], halo[0], halo[1], halo[2], corner[0], corner[1], corner[2]);
        ok = false;
    }

    Q2mSmokeVertEffect fullBox[4] = {
        {  0.0f,  0.0f, 0.0f, 0.0f, 0.0f, U32_SMOKE_WHITE },
        {  0.0f, 64.0f, 0.0f, 0.0f, 1.0f, U32_SMOKE_WHITE },
        { 64.0f,  0.0f, 0.0f, 1.0f, 0.0f, U32_SMOKE_WHITE },
        { 64.0f, 64.0f, 0.0f, 1.0f, 1.0f, U32_SMOKE_WHITE },
    };

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_segment_begin(Q2M_TGT_SCENE_BLOOM);
    q2m_clear_quad(true, true, true, darkBlue);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_uniforms(&uFull, sizeof(uFull));
    q2m_cmd_set_layout(Q2M_LAYOUT_VA_EFFECT, Q2M_VS_GENERIC);
    q2m_cmd_set_state(bloomShellState);
    q2m_cmd_set_textures(whiteTex, 0, 0, 0);
    q2m_cmd_bind_stream_ring(0, fullBox, sizeof(fullBox), 4);
    q2m_draw_arrays(Q2M_PRIM_TRISTRIP, 0, 4);

    q2m_clear_quad(true, false, false, darkBlue);

    q2m_cmd_set_blur(&blur);
    q2m_segment_begin(Q2M_TGT_QUARTER_0);
    q2m_cmd_set_viewport(0, 0, qw, qh);
    uQ.fog_color[0] = 1.0f / (float)qw;
    uQ.fog_color[1] = 1.0f / (float)qh;
    q2m_cmd_set_uniforms(&uQ, sizeof(uQ));
    draw_post_quad((float)qw, (float)qh, bloomTex, 0, Q2M_SMOKE_BLUR_BOX);

    q2m_segment_begin(Q2M_TGT_QUARTER_1);
    q2m_cmd_set_viewport(0, 0, qw, qh);
    uQ.fog_color[0] = 0.0f;
    uQ.fog_color[1] = 1.0f / (float)qh;
    q2m_cmd_set_uniforms(&uQ, sizeof(uQ));
    draw_post_quad((float)qw, (float)qh, blur0Tex, 0, Q2M_SMOKE_BLUR_GAUSS);

    q2m_segment_begin(Q2M_TGT_QUARTER_0);
    q2m_cmd_set_viewport(0, 0, qw, qh);
    uQ.fog_color[0] = 1.0f / (float)qw;
    uQ.fog_color[1] = 0.0f;
    q2m_cmd_set_uniforms(&uQ, sizeof(uQ));
    draw_post_quad((float)qw, (float)qh, blur1Tex, 0, Q2M_SMOKE_BLUR_GAUSS);

    q2m_segment_begin(Q2M_TGT_FRAME);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_uniforms(&uFull, sizeof(uFull));
    draw_post_quad((float)w, (float)h, sceneTex, blur0Tex, Q2M_SMOKE_BLOOM_OUTPUT);
    q2m_frame_submit(q2m_cmd_frame_end());

    if (ok && q2m_read_pixels(0, 0, w, h, 4, false, px) == 0) {
        if (!check_rgba_near(px, stride, 32, 32, 0, 0, 64, 2) ||
            !check_rgba_near(px, stride, 16, 16, 0, 0, 64, 2)) {
            const uint8_t *mid = px + 32u * stride + 32u * 4u;
            fprintf(stderr, "FAIL post_bloom_mrt_and_clear (mid-clear): mid=(%u,%u,%u) expected=(0,0,64)\n",
                    mid[0], mid[1], mid[2]);
            ok = false;
        }
    } else {
        ok = false;
    }

    char afterStats[512];
    q2m_stats_line(afterStats, sizeof(afterStats));
    parse_stat_u64(afterStats, "pso_after_frame1", &psoAfter);
    if (ok && psoAfter != psoBefore) {
        fprintf(stderr, "FAIL post_bloom_mrt_and_clear: pso_after_frame1 changed %llu -> %llu\n",
                (unsigned long long)psoBefore, (unsigned long long)psoAfter);
        ok = false;
    }

    uint64_t passes;
    if (!parse_stat_u64(afterStats, "bloom_passes", &passes) || !passes)
        ok = false;
    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, darkBlue);
    q2m_frame_submit(q2m_cmd_frame_end());
    q2m_stats_line(afterStats, sizeof(afterStats));
    if (!parse_stat_u64(afterStats, "bloom_passes", &passes) || passes != 0) {
        fprintf(stderr, "FAIL post_bloom_mrt_and_clear: stale bloom count %s\n", afterStats);
        ok = false;
    }

    q2m_tex_free(sceneTex);
    q2m_tex_free(bloomTex);
    q2m_tex_free(blur0Tex);
    q2m_tex_free(blur1Tex);
    q2m_tex_free(redTex);
    q2m_tex_free(whiteTex);
    return ok;
}

static bool scene_post_tile_gamma_and_bypass(void)
{
    const int w = 64, h = 64;
    const float black[4] = { 0.0f, 0.0f, 0.0f, 1.0f };
    Q2mSmokeUniforms u;
    fill_ortho_uniforms(&u, 0.0f, (float)w, (float)h, 0.0f, -1.0f, 1.0f);

    uint8_t idLut[256];
    uint8_t brightLut[256];
    for (int i = 0; i < 256; i++) {
        idLut[i] = (uint8_t)i;
        int v = (int)(powf((float)i / 255.0f, 0.5f) * 255.0f + 0.5f);
        if (v < 0) v = 0;
        if (v > 255) v = 255;
        brightLut[i] = (uint8_t)v;
    }

    uint32_t rampPixels[64];
    for (int x = 0; x < 64; x++) {
        uint8_t g = (uint8_t)((x * 255 + 31) / 63);
        rampPixels[x] = pack_rgba(g, g, g, 255);
    }

    uint32_t rampTex = q2m_tex_alloc();
    if (!rampTex)
        return false;
    q2m_tex_define(rampTex, Q2M_TEX_STATIC, 64, 1, 1, Q2M_SAMPLER_NEAREST_CLAMP_NOMIP);
    q2m_tex_upload_level(rampTex, 0, rampPixels, 64, 1);

    char st0[512], st1[512], st2[512], st3[512];
    uint64_t tg0 = 0, tg1 = 0, tg2 = 0, bp0 = 0, bp1 = 0, fb1 = 0, fb2 = 0;
    uint64_t enc1 = 0, enc2 = 0, enc3 = 0;

    q2m_set_gamma_lut(idLut);
    q2m_stats_line(st0, sizeof(st0));
    parse_stat_u64(st0, "tile_gamma", &tg0);
    parse_stat_u64(st0, "bypass", &bp0);

    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, black);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_uniforms(&u, sizeof(u));
    draw_quad_2d(0, 0, (float)w, (float)h, 0, 0, 1, 1, U32_SMOKE_WHITE, rampTex, Q2M_SMOKE_2D_BASE | Q2M_SMOKE_TEXTURE_REPLACE);
    q2m_frame_submit(q2m_cmd_frame_end());

    uint8_t neutralPx[64 * 64 * 4];
    uint8_t inplacePx[64 * 64 * 4];
    uint8_t fallbackPx[64 * 64 * 4];
    size_t stride = (size_t)w * 4u;
    bool ok = (q2m_read_pixels(0, 0, w, h, 4, false, neutralPx) == 0);

    q2m_stats_line(st1, sizeof(st1));
    parse_stat_u64(st1, "tile_gamma", &tg1);
    parse_stat_u64(st1, "bypass", &bp1);
    parse_stat_u64(st1, "gamma_fallback", &fb1);
    parse_stat_u64(st1, "last_render_encoders", &enc1);
    if (!ok || tg1 != tg0 || bp1 != bp0 + 1 || fb1 != 0 || enc1 != 1) {
        fprintf(stderr, "FAIL post_tile_gamma_and_bypass (neutral): tg=%llu->%llu bp=%llu->%llu fb=%llu enc=%llu\n",
                (unsigned long long)tg0, (unsigned long long)tg1,
                (unsigned long long)bp0, (unsigned long long)bp1,
                (unsigned long long)fb1, (unsigned long long)enc1);
        ok = false;
    }

    q2m_set_gamma_lut(brightLut);
    q2m_frame_begin();
    q2m_cmd_frame_begin();
    q2m_clear_quad(true, true, true, black);
    q2m_cmd_set_viewport(0, 0, w, h);
    q2m_cmd_set_uniforms(&u, sizeof(u));
    draw_quad_2d(0, 0, (float)w, (float)h, 0, 0, 1, 1, U32_SMOKE_WHITE, rampTex, Q2M_SMOKE_2D_BASE | Q2M_SMOKE_TEXTURE_REPLACE);
    q2m_frame_submit(q2m_cmd_frame_end());

    if (ok)
        ok = (q2m_read_pixels(0, 0, w, h, 4, false, inplacePx) == 0);
    q2m_stats_line(st2, sizeof(st2));
    parse_stat_u64(st2, "tile_gamma", &tg2);
    parse_stat_u64(st2, "gamma_fallback", &fb2);
    parse_stat_u64(st2, "last_render_encoders", &enc2);
    uint8_t midSrc = neutralPx[32u * stride + 32u * 4u];
    uint8_t midDst = inplacePx[32u * stride + 32u * 4u];
    if (ok && (tg2 != tg1 + 1 || fb2 != 0 || enc2 != enc1 || abs((int)midDst - (int)brightLut[midSrc]) > 2)) {
        fprintf(stderr, "FAIL post_tile_gamma_and_bypass (inplace): tg=%llu->%llu fb=%llu enc=%llu vs %llu mid=%u->%u exp=%u\n",
                (unsigned long long)tg1, (unsigned long long)tg2,
                (unsigned long long)fb2, (unsigned long long)enc2, (unsigned long long)enc1,
                midSrc, midDst, brightLut[midSrc]);
        ok = false;
    }

    q2m_tex_free(rampTex);
    q2m_cmd_shutdown();
    q2m_device_shutdown();

    setenv("Q2M_INPLACE_GAMMA", "0", 1);
    if (!q2m_device_init(NULL, w, h, 1)) {
        unsetenv("Q2M_INPLACE_GAMMA");
        return false;
    }
    q2m_cmd_init(1);
    q2m_variant_cfg_t coreCfg = { .fog = false, .bloom = false, .samples = 1 };
    q2m_pso_precreate(&coreCfg, false);

    uint32_t rampTex2 = q2m_tex_alloc();
    if (!rampTex2) {
        ok = false;
    } else {
        q2m_tex_define(rampTex2, Q2M_TEX_STATIC, 64, 1, 1, Q2M_SAMPLER_NEAREST_CLAMP_NOMIP);
        q2m_tex_upload_level(rampTex2, 0, rampPixels, 64, 1);
        q2m_set_gamma_lut(brightLut);

        q2m_frame_begin();
        q2m_cmd_frame_begin();
        q2m_clear_quad(true, true, true, black);
        q2m_cmd_set_viewport(0, 0, w, h);
        q2m_cmd_set_uniforms(&u, sizeof(u));
        draw_quad_2d(0, 0, (float)w, (float)h, 0, 0, 1, 1, U32_SMOKE_WHITE, rampTex2, Q2M_SMOKE_2D_BASE | Q2M_SMOKE_TEXTURE_REPLACE);
        q2m_frame_submit(q2m_cmd_frame_end());

        if (ok)
            ok = (q2m_read_pixels(0, 0, w, h, 4, false, fallbackPx) == 0);
        q2m_stats_line(st3, sizeof(st3));
        uint64_t tg3 = 0, fb3 = 0, pso3 = 99;
        parse_stat_u64(st3, "tile_gamma", &tg3);
        parse_stat_u64(st3, "gamma_fallback", &fb3);
        parse_stat_u64(st3, "last_render_encoders", &enc3);
        parse_stat_u64(st3, "pso_after_frame1", &pso3);

        double maeSum = 0.0;
        for (size_t i = 0; i < (size_t)w * (size_t)h; i++) {
            for (int c = 0; c < 3; c++)
                maeSum += fabs((double)fallbackPx[i * 4u + (size_t)c] - (double)inplacePx[i * 4u + (size_t)c]);
        }
        double mae = maeSum / (double)(w * h * 3);
        if (ok && (tg3 != 0 || fb3 != 1 || enc3 != enc2 + 1 || pso3 != 0 || mae > 0.5)) {
            fprintf(stderr, "FAIL post_tile_gamma_and_bypass (fallback): tg=%llu fb=%llu enc=%llu exp=%llu pso=%llu mae=%.4f\n",
                    (unsigned long long)tg3, (unsigned long long)fb3,
                    (unsigned long long)enc3, (unsigned long long)(enc2 + 1),
                    (unsigned long long)pso3, mae);
            ok = false;
        }
        q2m_tex_free(rampTex2);
    }

    q2m_cmd_shutdown();
    q2m_device_shutdown();
    unsetenv("Q2M_INPLACE_GAMMA");

    if (!q2m_device_init(NULL, w, h, 1))
        return false;
    q2m_cmd_init(1);
    q2m_pso_precreate(&coreCfg, false);
    q2m_set_gamma_lut(idLut);
    return ok;
}

static bool scene_post_msaa_4x_resolve_and_gamma(void)
{
    const int w = 64, h = 64;
    const int qw = 16, qh = 16;
    const float black[4] = { 0.0f, 0.0f, 0.0f, 1.0f };
    Q2mSmokeUniforms u, uQ;
    fill_ortho_uniforms(&u, 0.0f, (float)w, (float)h, 0.0f, -1.0f, 1.0f);
    fill_ortho_uniforms(&uQ, 0.0f, (float)qw, (float)qh, 0.0f, -1.0f, 1.0f);

    uint8_t idLut[256];
    uint8_t brightLut[256];
    for (int i = 0; i < 256; i++) {
        idLut[i] = (uint8_t)i;
        int v = (int)(powf((float)i / 255.0f, 0.5f) * 255.0f + 0.5f);
        if (v < 0) v = 0;
        if (v > 255) v = 255;
        brightLut[i] = (uint8_t)v;
    }

    q2m_cmd_shutdown();
    q2m_device_shutdown();

    if (!q2m_device_init(NULL, w, h, 4))
        return false;
    uint8_t samples = q2m_device_samples();
    q2m_cmd_init(samples);
    q2m_variant_cfg_t msaaCfg = { .fog = false, .bloom = true, .samples = samples };
    q2m_pso_precreate(&msaaCfg, false);
    q2m_set_gamma_lut(idLut);

    uint32_t whiteTex = make_solid_static_tex(255, 255, 255, 255);
    uint32_t greyTex = make_solid_static_tex(128, 128, 128, 255);
    uint32_t redTex = make_solid_static_tex(255, 0, 0, 255);
    uint32_t sceneTex = q2m_tex_alloc();
    uint32_t bloomTex = q2m_tex_alloc();
    uint32_t blur0Tex = q2m_tex_alloc();
    uint32_t blur1Tex = q2m_tex_alloc();
    bool ok = (whiteTex && greyTex && redTex && sceneTex && bloomTex && blur0Tex && blur1Tex);

    if (ok) {
        Q2mSmokeVert3D tri[3] = {
            {  4.0f,  4.0f, 0.0f, U32_SMOKE_WHITE, 0, 0, 0, 0 },
            { 60.0f,  4.0f, 0.0f, U32_SMOKE_WHITE, 1, 0, 0, 0 },
            { 60.0f, 44.0f, 0.0f, U32_SMOKE_WHITE, 1, 1, 0, 0 },
        };
        q2m_frame_begin();
        q2m_cmd_frame_begin();
        q2m_clear_quad(true, true, true, black);
        q2m_cmd_set_viewport(0, 0, w, h);
        q2m_cmd_set_uniforms(&u, sizeof(u));
        q2m_cmd_set_layout(Q2M_LAYOUT_VA_3D, Q2M_VS_GENERIC);
        q2m_cmd_set_state(Q2M_SMOKE_TEXTURE_REPLACE | Q2M_SMOKE_CULL_DISABLE);
        q2m_cmd_set_textures(whiteTex, 0, 0, 0);
        q2m_cmd_bind_stream_ring(0, tri, sizeof(tri), 3);
        q2m_draw_arrays(Q2M_PRIM_TRIANGLES, 0, 3);
        q2m_frame_submit(q2m_cmd_frame_end());

        uint8_t px[64 * 64 * 4];
        size_t stride = (size_t)w * 4u;
        ok = (q2m_read_pixels(0, 0, w, h, 4, false, px) == 0);
        int intermediate = 0;
        if (ok && samples > 1) {
            for (int y = 0; y < h; y++) {
                for (int x = 0; x < w; x++) {
                    uint8_t r = px[(size_t)y * stride + (size_t)x * 4u];
                    if (r > 0 && r < 255)
                        intermediate++;
                }
            }
            if (intermediate < 8) {
                fprintf(stderr, "FAIL post_msaa_4x_resolve_and_gamma (edge): samples=%u intermediate=%d (< 8)\n",
                        (unsigned)samples, intermediate);
                ok = false;
            }
        }

        if (ok) {
            q2m_set_gamma_lut(brightLut);
            q2m_frame_begin();
            q2m_cmd_frame_begin();
            q2m_clear_quad(true, true, true, black);
            q2m_cmd_set_viewport(0, 0, w, h);
            q2m_cmd_set_uniforms(&u, sizeof(u));
            draw_quad_2d(0, 0, (float)w, (float)h, 0, 0, 1, 1, U32_SMOKE_WHITE, greyTex, Q2M_SMOKE_2D_BASE | Q2M_SMOKE_TEXTURE_REPLACE);
            q2m_frame_submit(q2m_cmd_frame_end());

            ok = (q2m_read_pixels(0, 0, w, h, 4, false, px) == 0);
            char st[512];
            uint64_t tg = 0, fb = 0;
            q2m_stats_line(st, sizeof(st));
            parse_stat_u64(st, "tile_gamma", &tg);
            parse_stat_u64(st, "gamma_fallback", &fb);
            uint8_t got = px[32u * stride + 32u * 4u];
            bool gammaPathOk = (samples > 1) ? (tg == 0 && fb >= 1) : (tg >= 1);
            if (!ok || !gammaPathOk || abs((int)got - (int)brightLut[128]) > 2) {
                fprintf(stderr, "FAIL post_msaa_4x_resolve_and_gamma (gamma): samples=%u tg=%llu fb=%llu got=%u exp=%u\n",
                        (unsigned)samples, (unsigned long long)tg, (unsigned long long)fb, got, brightLut[128]);
                ok = false;
            }
        }

        if (ok && q2m_post_targets(w, h, true)) {
            q2m_tex_bind_post(sceneTex, Q2M_POST_SCENE, Q2M_SAMPLER_LINEAR_CLAMP_NOMIP);
            q2m_tex_bind_post(bloomTex, Q2M_POST_BLOOM, Q2M_SAMPLER_LINEAR_CLAMP_NOMIP);
            q2m_tex_bind_post(blur0Tex, Q2M_POST_BLUR_0, Q2M_SAMPLER_LINEAR_CLAMP_NOMIP);
            q2m_tex_bind_post(blur1Tex, Q2M_POST_BLUR_1, Q2M_SAMPLER_LINEAR_CLAMP_NOMIP);

            q2m_blur_table_t blur;
            build_smoke_blur_table(&blur, 2.0f);
            Q2mSmokeVertEffect box[4] = {
                { 24.0f, 24.0f, 0.0f, 0.0f, 0.0f, U32_SMOKE_WHITE },
                { 24.0f, 40.0f, 0.0f, 0.0f, 1.0f, U32_SMOKE_WHITE },
                { 40.0f, 24.0f, 0.0f, 1.0f, 0.0f, U32_SMOKE_WHITE },
                { 40.0f, 40.0f, 0.0f, 1.0f, 1.0f, U32_SMOKE_WHITE },
            };

            q2m_frame_begin();
            q2m_cmd_frame_begin();
            q2m_segment_begin(Q2M_TGT_SCENE_BLOOM);
            q2m_clear_quad(true, true, true, black);
            q2m_cmd_set_viewport(0, 0, w, h);
            q2m_cmd_set_uniforms(&u, sizeof(u));
            q2m_cmd_set_layout(Q2M_LAYOUT_VA_EFFECT, Q2M_VS_GENERIC);
            q2m_cmd_set_state(Q2M_SMOKE_BLEND_BLEND | Q2M_SMOKE_CULL_DISABLE |
                              Q2M_SMOKE_BLOOM_GENERATE | Q2M_SMOKE_BLOOM_SHELL);
            q2m_cmd_set_textures(redTex, 0, 0, 0);
            q2m_cmd_bind_stream_ring(0, box, sizeof(box), 4);
            q2m_draw_arrays(Q2M_PRIM_TRISTRIP, 0, 4);

            q2m_cmd_set_blur(&blur);
            q2m_segment_begin(Q2M_TGT_QUARTER_0);
            q2m_cmd_set_viewport(0, 0, qw, qh);
            uQ.fog_color[0] = 1.0f / (float)qw;
            uQ.fog_color[1] = 1.0f / (float)qh;
            q2m_cmd_set_uniforms(&uQ, sizeof(uQ));
            draw_post_quad((float)qw, (float)qh, bloomTex, 0, Q2M_SMOKE_BLUR_BOX);

            q2m_segment_begin(Q2M_TGT_QUARTER_1);
            q2m_cmd_set_viewport(0, 0, qw, qh);
            uQ.fog_color[0] = 0.0f;
            uQ.fog_color[1] = 1.0f / (float)qh;
            q2m_cmd_set_uniforms(&uQ, sizeof(uQ));
            draw_post_quad((float)qw, (float)qh, blur0Tex, 0, Q2M_SMOKE_BLUR_GAUSS);

            q2m_segment_begin(Q2M_TGT_QUARTER_0);
            q2m_cmd_set_viewport(0, 0, qw, qh);
            uQ.fog_color[0] = 1.0f / (float)qw;
            uQ.fog_color[1] = 0.0f;
            q2m_cmd_set_uniforms(&uQ, sizeof(uQ));
            draw_post_quad((float)qw, (float)qh, blur1Tex, 0, Q2M_SMOKE_BLUR_GAUSS);

            q2m_segment_begin(Q2M_TGT_FRAME);
            q2m_cmd_set_viewport(0, 0, w, h);
            q2m_cmd_set_uniforms(&u, sizeof(u));
            draw_post_quad((float)w, (float)h, sceneTex, blur0Tex, Q2M_SMOKE_BLOOM_OUTPUT);
            q2m_frame_submit(q2m_cmd_frame_end());

            ok = (q2m_read_pixels(0, 0, w, h, 4, false, px) == 0 &&
                  px[32u * stride + 32u * 4u] >= 250 &&
                  px[32u * stride + 18u * 4u] >= 8);
            char st[512];
            uint64_t psoAfter = 99, inv = 99;
            q2m_stats_line(st, sizeof(st));
            parse_stat_u64(st, "pso_after_frame1", &psoAfter);
            parse_stat_u64(st, "invalid", &inv);
            if (!ok || psoAfter != 0 || inv != 0) {
                fprintf(stderr, "FAIL post_msaa_4x_resolve_and_gamma (bloom): ok=%d pso=%llu inv=%llu\n",
                        ok ? 1 : 0, (unsigned long long)psoAfter, (unsigned long long)inv);
                ok = false;
            }
        } else if (ok) {
            ok = false;
        }
    }

    if (whiteTex) q2m_tex_free(whiteTex);
    if (greyTex) q2m_tex_free(greyTex);
    if (redTex) q2m_tex_free(redTex);
    if (sceneTex) q2m_tex_free(sceneTex);
    if (bloomTex) q2m_tex_free(bloomTex);
    if (blur0Tex) q2m_tex_free(blur0Tex);
    if (blur1Tex) q2m_tex_free(blur1Tex);

    q2m_cmd_shutdown();
    q2m_device_shutdown();

    if (!q2m_device_init(NULL, w, h, 1))
        return false;
    q2m_cmd_init(1);
    q2m_variant_cfg_t coreCfg = { .fog = false, .bloom = false, .samples = 1 };
    q2m_pso_precreate(&coreCfg, false);
    q2m_set_gamma_lut(idLut);
    return ok;
}

static bool scene_layer_retina_init_and_resize(void)
{
    const float blue[4] = { 34.0f / 255.0f, 102.0f / 255.0f, 204.0f / 255.0f, 1.0f };
    const float green[4] = { 51.0f / 255.0f, 187.0f / 255.0f, 85.0f / 255.0f, 1.0f };
    const char *origDriver = getenv("SDL_VIDEODRIVER");
    char savedDriver[64];
    bool hadDriver = false;
    bool ok = true;

    if (origDriver && *origDriver) {
        snprintf(savedDriver, sizeof(savedDriver), "%s", origDriver);
        hadDriver = true;
    }

    q2m_cmd_shutdown();
    q2m_device_shutdown();
    unsetenv("Q2M_OFFSCREEN");
    unsetenv("SDL_VIDEODRIVER");

    @autoreleasepool {
        CAMetalLayer *layer = [CAMetalLayer layer];
        layer.bounds = CGRectMake(0.0, 0.0, 1280.0, 720.0);
        layer.contentsScale = 2.0;
        layer.drawableSize = CGSizeMake(2560.0, 1440.0);

        if (!q2m_device_init((__bridge void *)layer, 0, 0, 1)) {
            fprintf(stderr, "FAIL layer_retina_init_and_resize: init failed\n");
            ok = false;
        } else {
            q2m_cmd_init(1);
            q2m_set_swap_interval(1);
            q2m_variant_cfg_t cfg = { .fog = false, .bloom = false, .samples = 1 };
            q2m_pso_precreate(&cfg, false);

            CGSize ds = layer.drawableSize;
            if (fabs((double)ds.width - 2560.0) > 0.5 ||
                fabs((double)ds.height - 1440.0) > 0.5 ||
                fabs((double)layer.contentsScale - 2.0) > 0.001) {
                fprintf(stderr, "FAIL layer_retina_init_and_resize (init): drawable=%.0fx%.0f scale=%.3f\n",
                        (double)ds.width, (double)ds.height, (double)layer.contentsScale);
                ok = false;
            }

            if (ok) {
                uint8_t px[4] = { 0 };
                q2m_frame_begin();
                q2m_cmd_frame_begin();
                q2m_clear_quad(true, true, true, blue);
                q2m_frame_submit(q2m_cmd_frame_end());

                if (q2m_read_pixels(2559, 1439, 1, 1, 4, false, px) != 0 ||
                    q2m_read_pixels(2560, 1439, 1, 1, 4, false, px) == 0 ||
                    !check_rgba_near(px, 4u, 0, 0, 34, 102, 204, 2)) {
                    fprintf(stderr, "FAIL layer_retina_init_and_resize (init readback): got=(%u,%u,%u)\n",
                            px[0], px[1], px[2]);
                    ok = false;
                }
            }

            if (ok) {
                uint8_t px[4] = { 0 };
                layer.bounds = CGRectMake(0.0, 0.0, 800.0, 600.0);
                q2m_device_resize(1600, 1200);
                ds = layer.drawableSize;
                if (fabs((double)ds.width - 1600.0) > 0.5 ||
                    fabs((double)ds.height - 1200.0) > 0.5 ||
                    fabs((double)layer.contentsScale - 2.0) > 0.001) {
                    fprintf(stderr, "FAIL layer_retina_init_and_resize (resize): drawable=%.0fx%.0f scale=%.3f\n",
                            (double)ds.width, (double)ds.height, (double)layer.contentsScale);
                    ok = false;
                } else {
                    q2m_frame_begin();
                    q2m_cmd_frame_begin();
                    q2m_clear_quad(true, true, true, green);
                    q2m_frame_submit(q2m_cmd_frame_end());

                    if (q2m_read_pixels(1599, 1199, 1, 1, 4, false, px) != 0 ||
                        q2m_read_pixels(1600, 1199, 1, 1, 4, false, px) == 0 ||
                        !check_rgba_near(px, 4u, 0, 0, 51, 187, 85, 2)) {
                        fprintf(stderr, "FAIL layer_retina_init_and_resize (resize readback): got=(%u,%u,%u)\n",
                                px[0], px[1], px[2]);
                        ok = false;
                    }
                }
            }

            if (ok) {
                uint8_t px[4] = { 0 };
                layer.drawableSize = CGSizeMake(640.0, 480.0);
                layer.contentsScale = 1.0;

                q2m_frame_begin();
                ds = layer.drawableSize;
                if (fabs((double)ds.width - 1600.0) > 0.5 ||
                    fabs((double)ds.height - 1200.0) > 0.5 ||
                    fabs((double)layer.contentsScale - 2.0) > 0.001) {
                    fprintf(stderr, "FAIL layer_retina_init_and_resize (drift): drawable=%.0fx%.0f scale=%.3f\n",
                            (double)ds.width, (double)ds.height, (double)layer.contentsScale);
                    ok = false;
                }
                q2m_cmd_frame_begin();
                q2m_clear_quad(true, true, true, blue);
                q2m_frame_submit(q2m_cmd_frame_end());

                if (ok && (q2m_read_pixels(1599, 1199, 1, 1, 4, false, px) != 0 ||
                           !check_rgba_near(px, 4u, 0, 0, 34, 102, 204, 2) ||
                           q2m_take_error("layer_retina_drift"))) {
                    fprintf(stderr, "FAIL layer_retina_init_and_resize (drift readback)\n");
                    ok = false;
                }
            }

            q2m_cmd_shutdown();
            q2m_device_shutdown();
        }

        if (ok) {
            CAMetalLayer *boundsOnly = [CAMetalLayer layer];
            boundsOnly.bounds = CGRectMake(0.0, 0.0, 640.0, 360.0);
            boundsOnly.contentsScale = 2.0;
            boundsOnly.drawableSize = CGSizeZero;

            if (!q2m_device_init((__bridge void *)boundsOnly, 0, 0, 1)) {
                fprintf(stderr, "FAIL layer_retina_init_and_resize (bounds init): init failed\n");
                ok = false;
            } else {
                q2m_cmd_init(1);
                q2m_set_swap_interval(1);
                q2m_variant_cfg_t cfg = { .fog = false, .bloom = false, .samples = 1 };
                q2m_pso_precreate(&cfg, false);

                CGSize ds = boundsOnly.drawableSize;
                uint8_t px[4] = { 0 };
                q2m_frame_begin();
                q2m_cmd_frame_begin();
                q2m_clear_quad(true, true, true, green);
                q2m_frame_submit(q2m_cmd_frame_end());

                if (fabs((double)ds.width - 1280.0) > 0.5 ||
                    fabs((double)ds.height - 720.0) > 0.5 ||
                    fabs((double)boundsOnly.contentsScale - 2.0) > 0.001 ||
                    q2m_read_pixels(1279, 719, 1, 1, 4, false, px) != 0 ||
                    q2m_read_pixels(1280, 719, 1, 1, 4, false, px) == 0 ||
                    !check_rgba_near(px, 4u, 0, 0, 51, 187, 85, 2) ||
                    q2m_take_error("layer_retina_bounds")) {
                    fprintf(stderr, "FAIL layer_retina_init_and_resize (bounds): drawable=%.0fx%.0f scale=%.3f\n",
                            (double)ds.width, (double)ds.height, (double)boundsOnly.contentsScale);
                    ok = false;
                }

                q2m_cmd_shutdown();
                q2m_device_shutdown();
            }
        }
    }

    if (q2m_present_active_thread_count() != 0) {
        fprintf(stderr, "FAIL layer_retina_init_and_resize: threads=%d\n",
                q2m_present_active_thread_count());
        ok = false;
    }

    setenv("Q2M_OFFSCREEN", "1", 1);
    if (hadDriver)
        setenv("SDL_VIDEODRIVER", savedDriver, 1);

    if (!q2m_device_init(NULL, 64, 64, 1))
        return false;
    q2m_cmd_init(1);
    q2m_variant_cfg_t coreCfg = { .fog = false, .bloom = false, .samples = 1 };
    q2m_pso_precreate(&coreCfg, false);
    return ok;
}

int main(int argc, char **argv)
{
    @autoreleasepool {
        if (argc > 1 && argv[1] && argv[1][0])
            setenv("Q2M_METALLIB", argv[1], 1);
        setenv("Q2M_OFFSCREEN", "1", 1);

        if (!q2m_device_init(NULL, 64, 64, 1)) {
            fprintf(stderr, "FAIL: q2m_device_init failed\n");
            return 1;
        }
        q2m_cmd_init(1);
        q2m_variant_cfg_t initCoreCfg = { .fog = false, .bloom = false, .samples = 1 };
        q2m_pso_precreate(&initCoreCfg, false);

        struct {
            const char *name;
            bool (*fn)(void);
            bool coreTier;
        } scenes[] = {
            { "clear_color_exact",            scene_clear_color_exact,            true  },
            { "orientation_top_left",         scene_orientation_top_left,         true  },
            { "readback_bottom_up",           scene_readback_bottom_up,           true  },
            { "resize_and_row_align",         scene_resize_and_row_align,         true  },
            { "deferred_release_and_restart", scene_deferred_release_and_restart, true  },
            { "2d_ortho_top_left_quad",       scene_2d_ortho_top_left_quad,       true  },
            { "2d_asymmetric_tex_orientation",scene_2d_asymmetric_tex_orientation,true  },
            { "2d_alpha_test_0666",           scene_2d_alpha_test_0666,           true  },
            { "2d_scissor_clip",              scene_2d_scissor_clip,              true  },
            { "2d_hoisted_update",            scene_2d_hoisted_update,            true  },
            { "world_lightmap_modulate",      scene_world_lightmap_modulate,      true  },
            { "world_cubemap_direction",      scene_world_cubemap_direction,      true  },
            { "world_depth_lequal_and_mask",  scene_world_depth_lequal_and_mask,  true  },
            { "world_cull_and_winding",       scene_world_cull_and_winding,       true  },
            { "world_scroll_uv",              scene_world_scroll_uv,              true  },
            { "entity_md2_lerp_and_shade",    scene_entity_md2_lerp_and_shade,    true  },
            { "entity_brightskin",            scene_entity_brightskin,            true  },
            { "entity_md5_skinning",          scene_entity_md5_skinning,          true  },
            { "entity_shadow_stencil",        scene_entity_shadow_stencil,        true  },
            { "entity_depthhack_range",       scene_entity_depthhack_range,       true  },
            { "entity_midpass_clear_triangle",scene_entity_midpass_clear_triangle,true  },
            { "entity_showtris_lines",        scene_entity_showtris_lines,        true  },
            { "entity_flare_occlusion",       scene_entity_flare_occlusion,       true  },
            { "2d_blend_add_modulate",        scene_2d_blend_add_modulate,        false },
            { "post_quad_tflip",              scene_post_quad_tflip,              false },
            { "post_bloom_mrt_and_clear",     scene_post_bloom_mrt_and_clear,     false },
            { "post_tile_gamma_and_bypass",   scene_post_tile_gamma_and_bypass,   false },
            { "post_msaa_4x_resolve_and_gamma", scene_post_msaa_4x_resolve_and_gamma, false },
            { "layer_retina_init_and_resize",   scene_layer_retina_init_and_resize,   false },
        };

        const int total = (int)(sizeof(scenes) / sizeof(scenes[0]));
        int passed = 0;
        bool coreStatsChecked = false;
        bool statsOk = true;

        for (int i = 0; i < total; i++) {
            if (!scenes[i].coreTier && !coreStatsChecked) {
                char coreStats[512];
                q2m_stats_line(coreStats, sizeof(coreStats));
                if (!strstr(coreStats, "pso_after_frame1=0") || !strstr(coreStats, "invalid=0")) {
                    fprintf(stderr, "FAIL: unexpected core stats: %s\n", coreStats);
                    statsOk = false;
                }
                coreStatsChecked = true;
            }
            if (scenes[i].fn()) {
                passed++;
            } else {
                fprintf(stderr, "scene %s FAILED\n", scenes[i].name);
            }
        }

        char finalStats[512];
        q2m_stats_line(finalStats, sizeof(finalStats));
        if (!coreStatsChecked && !strstr(finalStats, "pso_after_frame1=0")) {
            fprintf(stderr, "FAIL: unexpected core stats: %s\n", finalStats);
            statsOk = false;
        }
        if (!strstr(finalStats, "invalid=0")) {
            fprintf(stderr, "FAIL: unexpected final stats: %s\n", finalStats);
            statsOk = false;
        }

        q2m_cmd_shutdown();
        q2m_device_shutdown();

        if (q2m_present_active_thread_count() != 0) {
            fprintf(stderr, "FAIL: presenter threads leaked (%d)\n", q2m_present_active_thread_count());
            return 1;
        }

        printf("q2m_smoke: %d/%d\n", passed, total);
        return (passed == total && statsOk) ? 0 : 1;
    }
}
