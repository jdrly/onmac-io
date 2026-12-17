/*
Copyright (C) 2026 QL on Mac contributors

This program is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2 of the License, or
(at your option) any later version.
*/

#include "gl.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    bool           allocated;
    bool           defined;
    bool           is_lightmap;
    q2m_tex_kind_t kind;
    int            w;
    int            h;
    int            levels;
    q2m_sampler_t  sampler;
} null_tex_t;

typedef struct {
    bool           allocated;
    q2m_buf_kind_t kind;
    size_t         size;
    uint8_t       *data;
} null_buf_t;

typedef struct {
    bool        initialized;
    int         width;
    int         height;
    int         samples;
    int         swap_interval;
    bool        inplace_gamma_enabled;
    bool        gamma_identity;
    uint8_t     gamma_lut[256];
    int         post_w;
    int         post_h;
    bool        post_bloom;
    uint32_t    post_tex_ids[4];
    q2m_sampler_t post_tex_samplers[4];
    bool        post_tex_bound[4];

    null_tex_t *textures;
    uint32_t    cap_textures;
    uint32_t    next_tex;

    null_buf_t *buffers;
    uint32_t    cap_buffers;
    uint32_t    next_buf;

    uint64_t    frame_serial;
    uint64_t    frames;
    uint64_t    draws;
    uint64_t    shadow_draws;
    uint64_t    tris;
    uint64_t    segments;
    uint64_t    uploads;
    uint64_t    lightmap_updates;
    uint64_t    upload_after_use;
    uint64_t    upload_after_use_lm;
    uint64_t    upload_after_use_other;
    uint64_t    invalid;
    uint64_t    tile_gamma_frames;
    uint64_t    tile_gamma_bypass;
    uint64_t    gamma_fallback_frames;
    uint64_t    warp_frames;
    uint32_t    last_bloom_passes;
    uint64_t    total_encoders;
    uint64_t    last_encoders;
    uint64_t    last_render_encoders;
    uint32_t    ring_hw;
    int         world_vbo;
    int         lightmap_pages;

    int         stats_every;
    uint64_t    precreated_psos;

    uint64_t   *seen_keys;
    uint32_t    num_seen_keys;
    uint32_t    cap_seen_keys;
    FILE       *keylog;
    bool        had_error;
} null_state_t;

static null_state_t g_null;

static bool null_query_tex(void *ctx, uint32_t id, q2m_tex_info_t *out)
{
    (void)ctx;
    if (id == 0 || id >= g_null.cap_textures || !g_null.textures[id].allocated)
        return false;

    const null_tex_t *t = &g_null.textures[id];
    out->defined     = t->defined;
    out->kind        = t->kind;
    out->w           = t->w;
    out->h           = t->h;
    out->is_lightmap = t->is_lightmap;
    return true;
}

static bool null_query_buf(void *ctx, uint32_t id, q2m_buf_info_t *out)
{
    (void)ctx;
    if (id == 0 || id >= g_null.cap_buffers || !g_null.buffers[id].allocated)
        return false;

    const null_buf_t *b = &g_null.buffers[id];
    out->allocated = b->allocated;
    out->kind      = b->kind;
    out->size      = b->size;
    out->data      = b->data;
    return true;
}

static void record_key(q2m_pso_key_t key)
{
    uint64_t packed = q2m_pso_key_pack(key);
    for (uint32_t i = 0; i < g_null.num_seen_keys; i++) {
        if (g_null.seen_keys[i] == packed)
            return;
    }

    if (g_null.num_seen_keys == g_null.cap_seen_keys) {
        uint32_t next_cap = g_null.cap_seen_keys ? g_null.cap_seen_keys * 2u : 128u;
        uint64_t *nk = (uint64_t *)realloc(g_null.seen_keys, next_cap * sizeof(uint64_t));
        if (!nk)
            return;
        g_null.seen_keys = nk;
        g_null.cap_seen_keys = next_cap;
    }

    g_null.seen_keys[g_null.num_seen_keys++] = packed;

    if (g_null.keylog) {
        char line[160];
        q2m_pso_key_format(key, line, sizeof(line));
        fprintf(g_null.keylog, "%s\n", line);
        fflush(g_null.keylog);
    }
}

bool q2m_device_init(void *ca_metal_layer, int width, int height, int samples)
{
    (void)ca_metal_layer;
    memset(&g_null, 0, sizeof(g_null));

    g_null.initialized    = true;
    g_null.width          = width > 0 ? width : 640;
    g_null.height         = height > 0 ? height : 480;
    g_null.samples        = samples > 0 ? samples : 1;
    const char *ig_env = getenv("Q2M_INPLACE_GAMMA");
    g_null.inplace_gamma_enabled = (!ig_env || !*ig_env || strcmp(ig_env, "0") != 0);
    g_null.gamma_identity = true;
    for (int i = 0; i < 256; i++)
        g_null.gamma_lut[i] = (uint8_t)i;

    g_null.next_tex = 1;
    g_null.next_buf = 1;

    const char *stats_env = getenv("Q2M_STATS");
    if (stats_env && *stats_env)
        g_null.stats_every = atoi(stats_env);

    const char *keylog_env = getenv("Q2M_KEYLOG");
    if (keylog_env && *keylog_env)
        g_null.keylog = fopen(keylog_env, "a");

    q2m_logf(false, "q2m: init complete backend=null mode=offscreen size=%dx%d samples=%d\n",
             g_null.width, g_null.height, g_null.samples);
    return true;
}

void q2m_device_shutdown(void)
{
    if (!g_null.initialized)
        return;

    if (g_null.frames > 0) {
        char buf[512];
        q2m_stats_line(buf, sizeof(buf));
        q2m_logf(false, "%s\n", buf);
    }

    q2m_logf(false,
             "q2m: shutdown complete threads=0 frames=%llu draws=%llu shadow_draws=%llu world_vbo=%d "
             "lightmap_pages=%d lightmap_updates=%llu upload_after_use=%llu upload_after_use_lm=%llu "
             "upload_after_use_other=%llu encoders=%llu last_encoders=%llu last_render_encoders=%llu "
             "tile_gamma=%llu bypass=%llu gamma_fallback=%llu bloom_passes=%u warp_frames=%llu "
             "samples=%d pso=%u pso_after_frame1=0 invalid=%llu\n",
             (unsigned long long)g_null.frames,
             (unsigned long long)g_null.draws,
             (unsigned long long)g_null.shadow_draws,
             g_null.world_vbo,
             g_null.lightmap_pages,
             (unsigned long long)g_null.lightmap_updates,
             (unsigned long long)g_null.upload_after_use,
             (unsigned long long)g_null.upload_after_use_lm,
             (unsigned long long)g_null.upload_after_use_other,
             (unsigned long long)g_null.total_encoders,
             (unsigned long long)g_null.last_encoders,
             (unsigned long long)g_null.last_render_encoders,
             (unsigned long long)g_null.tile_gamma_frames,
             (unsigned long long)g_null.tile_gamma_bypass,
             (unsigned long long)g_null.gamma_fallback_frames,
             g_null.last_bloom_passes,
             (unsigned long long)g_null.warp_frames,
             g_null.samples,
             g_null.num_seen_keys,
             (unsigned long long)g_null.invalid);

    if (g_null.keylog) {
        fclose(g_null.keylog);
        g_null.keylog = NULL;
    }

    if (g_null.buffers) {
        for (uint32_t i = 0; i < g_null.cap_buffers; i++)
            free(g_null.buffers[i].data);
        free(g_null.buffers);
    }
    free(g_null.textures);
    free(g_null.seen_keys);
    memset(&g_null, 0, sizeof(g_null));
}

void q2m_device_resize(int width, int height)
{
    g_null.width = width;
    g_null.height = height;
}

int q2m_device_samples(void)
{
    return g_null.samples > 0 ? g_null.samples : 1;
}

void q2m_frame_begin(void)
{
}

uint64_t q2m_frame_submit(const q2m_frame_t *frame)
{
    g_null.frame_serial++;
    g_null.frames++;
    g_null.last_bloom_passes = 0;

    if (gl_static.world.buffer != 0)
        g_null.world_vbo = 1;
    if (lm.nummaps > g_null.lightmap_pages)
        g_null.lightmap_pages = lm.nummaps;

    if (frame) {
        if (frame->ring_high_water > g_null.ring_hw)
            g_null.ring_hw = frame->ring_high_water;

        for (uint32_t i = 0; i < frame->num_pso_keys; i++)
            record_key(frame->pso_keys[i]);

        q2m_res_query_t rq = {
            .query_tex = null_query_tex,
            .query_buf = null_query_buf,
            .ctx       = NULL,
        };
        q2m_validate_result_t vr;
        q2m_cmd_validate_frame(frame, &rq, &vr);

        g_null.draws                  += vr.draws;
        g_null.shadow_draws           += vr.shadow_draws;
        g_null.tris                   += vr.tris;
        g_null.segments               += frame->num_segments;
        g_null.uploads                += vr.uploads;
        g_null.lightmap_updates       += vr.lightmap_updates;
        g_null.upload_after_use       += vr.upload_after_use;
        g_null.upload_after_use_lm    += vr.upload_after_use_lm;
        g_null.upload_after_use_other += vr.upload_after_use_other;
        g_null.invalid                += vr.invalid;
        g_null.last_bloom_passes = vr.bloom_passes;
        if (vr.warp_draws > 0)
            g_null.warp_frames++;
        if (vr.invalid > 0)
            g_null.had_error = true;

        uint64_t frame_enc = 0;
        uint64_t frame_render_enc = 0;
        bool frame_touched = false;
        for (uint32_t s = 0; s < frame->num_segments; s++) {
            const q2m_segment_t *seg = &frame->segments[s];
            if (seg->num_uploads > 0)
                frame_enc++;
            bool has_later_frame = false;
            bool has_draws = false;
            if (seg->target == Q2M_TGT_FRAME) {
                for (uint32_t ns = s + 1u; ns < frame->num_segments; ns++) {
                    if (frame->segments[ns].target == Q2M_TGT_FRAME) {
                        has_later_frame = true;
                        break;
                    }
                }
                for (uint32_t ci = 0; ci < seg->num_cmds; ci++) {
                    uint8_t op = frame->cmds[seg->first_cmd + ci].op;
                    if (op == Q2M_CMD_DRAW_INDEXED || op == Q2M_CMD_DRAW_ARRAYS || op == Q2M_CMD_CLEAR_QUAD) {
                        has_draws = true;
                        break;
                    }
                }
                if (!has_draws && has_later_frame)
                    continue;
                frame_touched = true;
            }
            frame_enc++;
            frame_render_enc++;
        }
        if (!frame_touched) {
            frame_enc++;
            frame_render_enc++;
        }
        bool use_fallback = !g_null.gamma_identity && (!g_null.inplace_gamma_enabled || g_null.samples > 1);
        if (use_fallback) {
            frame_enc++;
            frame_render_enc++;
            g_null.gamma_fallback_frames++;
        } else if (g_null.gamma_identity) {
            g_null.tile_gamma_bypass++;
        } else {
            g_null.tile_gamma_frames++;
        }
        g_null.total_encoders += frame_enc;
        g_null.last_encoders = frame_enc;
        g_null.last_render_encoders = frame_render_enc;
    } else {
        uint64_t frame_enc = 1;
        bool use_fallback = !g_null.gamma_identity && (!g_null.inplace_gamma_enabled || g_null.samples > 1);
        if (use_fallback) {
            frame_enc++;
            g_null.gamma_fallback_frames++;
        } else if (g_null.gamma_identity) {
            g_null.tile_gamma_bypass++;
        } else {
            g_null.tile_gamma_frames++;
        }
        g_null.total_encoders += frame_enc;
        g_null.last_encoders = frame_enc;
        g_null.last_render_encoders = frame_enc;
    }

    if (g_null.stats_every > 0 && (g_null.frames % (uint64_t)g_null.stats_every) == 0) {
        char buf[512];
        q2m_stats_line(buf, sizeof(buf));
        q2m_logf(false, "%s\n", buf);
    }

    return g_null.frame_serial;
}

bool q2m_frame_done(uint64_t serial)
{
    return serial <= g_null.frame_serial;
}

void q2m_set_swap_interval(int interval)
{
    g_null.swap_interval = interval;
}

void q2m_set_gamma_lut(const uint8_t lut[256])
{
    if (!lut)
        return;

    bool ident = true;
    for (int i = 0; i < 256; i++) {
        g_null.gamma_lut[i] = lut[i];
        if (lut[i] != (uint8_t)i)
            ident = false;
    }
    g_null.gamma_identity = ident;
}

void q2m_set_world_info(bool world_vbo, int lightmap_pages)
{
    g_null.world_vbo = world_vbo ? 1 : 0;
    g_null.lightmap_pages = lightmap_pages > 0 ? lightmap_pages : 0;
}

void q2m_tex_mark_lightmap(uint32_t id)
{
    if (id == 0 || id >= g_null.cap_textures || !g_null.textures[id].allocated)
        return;
    g_null.textures[id].is_lightmap = true;
}

uint32_t q2m_tex_alloc(void)
{
    for (uint32_t i = 1; i < g_null.cap_textures; i++) {
        if (!g_null.textures[i].allocated) {
            memset(&g_null.textures[i], 0, sizeof(null_tex_t));
            g_null.textures[i].allocated = true;
            return i;
        }
    }

    uint32_t next_cap = g_null.cap_textures ? g_null.cap_textures * 2u : 256u;
    null_tex_t *nt = (null_tex_t *)realloc(g_null.textures, next_cap * sizeof(null_tex_t));
    if (!nt)
        return 0;

    memset(nt + g_null.cap_textures, 0, (next_cap - g_null.cap_textures) * sizeof(null_tex_t));
    uint32_t id = g_null.cap_textures ? g_null.cap_textures : 1u;
    g_null.textures = nt;
    g_null.cap_textures = next_cap;
    g_null.textures[id].allocated = true;
    return id;
}

void q2m_tex_define(uint32_t id, q2m_tex_kind_t kind, int w, int h, int levels, q2m_sampler_t sampler)
{
    if (id == 0 || id >= g_null.cap_textures || !g_null.textures[id].allocated) {
        g_null.invalid++;
        g_null.had_error = true;
        q2m_logf(true, "q2m: invalid tex_define unallocated id=%u\n", id);
        return;
    }
    if (w <= 0 || h <= 0 || levels <= 0) {
        g_null.invalid++;
        g_null.had_error = true;
        q2m_logf(true, "q2m: invalid tex_define id=%u size=%dx%d levels=%d\n", id, w, h, levels);
        return;
    }

    null_tex_t *t = &g_null.textures[id];
    t->defined = true;
    t->kind    = kind;
    t->w       = w;
    t->h       = h;
    t->levels  = levels;
    t->sampler = sampler;
}

void q2m_tex_upload_level(uint32_t id, int level, const void *rgba, int w, int h)
{
    if (id == 0 || id >= g_null.cap_textures || !g_null.textures[id].defined) {
        g_null.invalid++;
        g_null.had_error = true;
        q2m_logf(true, "q2m: invalid tex_upload_level undefined id=%u\n", id);
        return;
    }
    null_tex_t *t = &g_null.textures[id];
    if (level < 0 || level >= t->levels || w <= 0 || h <= 0 || !rgba) {
        g_null.invalid++;
        g_null.had_error = true;
        q2m_logf(true, "q2m: invalid tex_upload_level id=%u level=%d/%d size=%dx%d\n",
                 id, level, t->levels, w, h);
    }
}

void q2m_tex_update(uint32_t id, int x, int y, int w, int h, int row_bytes, const void *rgba)
{
    if (id == 0 || id >= g_null.cap_textures || !g_null.textures[id].defined) {
        g_null.invalid++;
        g_null.had_error = true;
        q2m_logf(true, "q2m: invalid tex_update undefined id=%u\n", id);
        return;
    }

    null_tex_t *t = &g_null.textures[id];
    if (x < 0 || y < 0 || w <= 0 || h <= 0 || x + w > t->w || y + h > t->h || row_bytes < w * 4 || !rgba) {
        g_null.invalid++;
        g_null.had_error = true;
        q2m_logf(true, "q2m: invalid tex_update id=%u rect=%d,%d %dx%d tex=%dx%d row=%d\n",
                 id, x, y, w, h, t->w, t->h, row_bytes);
        return;
    }

    if (q2m_cmd_in_frame()) {
        if (!q2m_cmd_record_upload(id, x, y, w, h, row_bytes, rgba)) {
            g_null.invalid++;
            g_null.had_error = true;
            q2m_logf(true, "q2m: invalid tex_update ring alloc failed id=%u\n", id);
        }
    } else {
        g_null.uploads++;
        if (t->is_lightmap)
            g_null.lightmap_updates++;
    }
}

void q2m_tex_upload(uint32_t id, q2m_tex_kind_t kind, int w, int h, const void *rgba)
{
    if (id == 0 || id >= g_null.cap_textures || !g_null.textures[id].allocated) {
        g_null.invalid++;
        g_null.had_error = true;
        q2m_logf(true, "q2m: invalid tex_upload unallocated id=%u\n", id);
        return;
    }
    q2m_sampler_t s = g_null.textures[id].defined ? g_null.textures[id].sampler : Q2M_SAMPLER_LINEAR_CLAMP_NOMIP;
    q2m_tex_define(id, kind, w, h, 1, s);
    if (rgba)
        q2m_tex_update(id, 0, 0, w, h, w * 4, rgba);
}

void q2m_tex_cube_define(uint32_t id, int size, const void *faces[6], q2m_sampler_t sampler)
{
    if (id == 0 || id >= g_null.cap_textures || !g_null.textures[id].allocated || size <= 0 || !faces) {
        g_null.invalid++;
        g_null.had_error = true;
        q2m_logf(true, "q2m: invalid tex_cube_define id=%u size=%d\n", id, size);
        return;
    }
    for (int i = 0; i < 6; i++) {
        if (!faces[i]) {
            g_null.invalid++;
            g_null.had_error = true;
            q2m_logf(true, "q2m: invalid tex_cube_define id=%u missing face=%d\n", id, i);
            return;
        }
    }
    q2m_tex_define(id, Q2M_TEX_CUBE, size, size, 1, sampler);
}

void q2m_tex_set_sampler(uint32_t id, q2m_sampler_t sampler)
{
    if (id == 0 || id >= g_null.cap_textures || !g_null.textures[id].allocated)
        return;
    g_null.textures[id].sampler = sampler;
}

void q2m_tex_free(uint32_t id)
{
    if (id == 0 || id >= g_null.cap_textures)
        return;
    memset(&g_null.textures[id], 0, sizeof(null_tex_t));
}

uint32_t q2m_buffer_create(q2m_buf_kind_t kind, size_t size, const void *init)
{
    if (size == 0)
        return 0;

    uint32_t id = 0;
    for (uint32_t i = 1; i < g_null.cap_buffers; i++) {
        if (!g_null.buffers[i].allocated) {
            id = i;
            break;
        }
    }

    if (!id) {
        uint32_t next_cap = g_null.cap_buffers ? g_null.cap_buffers * 2u : 128u;
        null_buf_t *nb = (null_buf_t *)realloc(g_null.buffers, next_cap * sizeof(null_buf_t));
        if (!nb)
            return 0;
        memset(nb + g_null.cap_buffers, 0, (next_cap - g_null.cap_buffers) * sizeof(null_buf_t));
        id = g_null.cap_buffers ? g_null.cap_buffers : 1u;
        g_null.buffers = nb;
        g_null.cap_buffers = next_cap;
    }

    null_buf_t *b = &g_null.buffers[id];
    b->allocated = true;
    b->kind = kind;
    b->size = size;
    b->data = NULL;

    if (kind == Q2M_BUF_STATIC_INDEX) {
        b->data = (uint8_t *)malloc(size);
        if (!b->data) {
            b->allocated = false;
            return 0;
        }
        if (init)
            memcpy(b->data, init, size);
        else
            memset(b->data, 0, size);
    }

    return id;
}

void q2m_buffer_write(uint32_t id, size_t off, const void *data, size_t len)
{
    if (id == 0 || id >= g_null.cap_buffers || !g_null.buffers[id].allocated) {
        g_null.invalid++;
        g_null.had_error = true;
        q2m_logf(true, "q2m: invalid buffer_write unallocated id=%u\n", id);
        return;
    }
    null_buf_t *b = &g_null.buffers[id];
    if (off > b->size || len > b->size - off || (!data && len > 0)) {
        g_null.invalid++;
        g_null.had_error = true;
        q2m_logf(true, "q2m: invalid buffer_write id=%u off=%zu len=%zu size=%zu\n", id, off, len, b->size);
        return;
    }
    if (b->data && len > 0)
        memcpy(b->data + off, data, len);
}

void q2m_buffer_free(uint32_t id)
{
    if (id == 0 || id >= g_null.cap_buffers)
        return;
    free(g_null.buffers[id].data);
    memset(&g_null.buffers[id], 0, sizeof(null_buf_t));
}

int q2m_read_pixels(int x, int y, int w, int h, int bpp, bool bottom_up, void *out)
{
    (void)x;
    (void)y;
    (void)bottom_up;
    if (w <= 0 || h <= 0 || (bpp != 3 && bpp != 4) || !out)
        return -1;
    int rowbytes = (w * bpp + 3) & ~3;
    memset(out, 0, (size_t)rowbytes * (size_t)h);
    return 0;
}

static void null_apply_post_binding(int slot)
{
    if (slot < 0 || slot >= 4 || !g_null.post_tex_bound[slot])
        return;
    uint32_t tid = g_null.post_tex_ids[slot];
    if (tid == 0 || tid >= g_null.cap_textures || !g_null.textures[tid].allocated)
        return;

    int tw = 0, th = 0;
    if (slot == Q2M_POST_SCENE && g_null.post_w > 0 && g_null.post_h > 0) {
        tw = g_null.post_w;
        th = g_null.post_h;
    } else if (slot == Q2M_POST_BLOOM && g_null.post_bloom && g_null.post_w > 0 && g_null.post_h > 0) {
        tw = g_null.post_w;
        th = g_null.post_h;
    } else if ((slot == Q2M_POST_BLUR_0 || slot == Q2M_POST_BLUR_1) &&
               g_null.post_bloom && g_null.post_w > 0 && g_null.post_h > 0) {
        tw = g_null.post_w / 4 > 1 ? g_null.post_w / 4 : 1;
        th = g_null.post_h / 4 > 1 ? g_null.post_h / 4 : 1;
    }

    if (tw > 0 && th > 0) {
        q2m_tex_define(tid, Q2M_TEX_TARGET, tw, th, 1, g_null.post_tex_samplers[slot]);
    } else {
        g_null.textures[tid].defined = false;
        g_null.textures[tid].w = 0;
        g_null.textures[tid].h = 0;
    }
}

bool q2m_post_targets(int w, int h, bool bloom)
{
    if (w < 0 || h < 0)
        return false;
    g_null.post_w = w;
    g_null.post_h = h;
    g_null.post_bloom = (w > 0 && h > 0 && bloom);
    for (int i = 0; i < 4; i++)
        null_apply_post_binding(i);
    return true;
}

void q2m_tex_bind_post(uint32_t id, q2m_post_tex_t slot, q2m_sampler_t sampler)
{
    if ((int)slot < 0 || (int)slot >= 4)
        return;
    if (id == 0 || id >= g_null.cap_textures || !g_null.textures[id].allocated) {
        g_null.invalid++;
        g_null.had_error = true;
        q2m_logf(true, "q2m: invalid tex_bind_post unallocated id=%u\n", id);
        return;
    }
    g_null.post_tex_ids[slot] = id;
    g_null.post_tex_samplers[slot] = sampler;
    g_null.post_tex_bound[slot] = true;
    null_apply_post_binding((int)slot);
}

void q2m_pso_precreate(const q2m_variant_cfg_t *cfg, bool async)
{
    size_t n = q2m_variants_enumerate(cfg, NULL, NULL);
    g_null.precreated_psos = n;
    unsigned samples = (unsigned)(cfg && cfg->samples ? cfg->samples : 1);
    if (!cfg || (!cfg->fog && !cfg->bloom)) {
        q2m_logf(false, "q2m: pso core=%zu samples=%u\n", n, samples);
    } else {
        const char *tier = (cfg->fog && cfg->bloom) ? "all"
                           : cfg->fog ? "fog" : "bloom";
        q2m_logf(false, "q2m: pso tier=%s count=%zu async=%d samples=%u\n",
                 tier, n, async ? 1 : 0, samples);
    }
}

void q2m_pso_wait_async(void)
{
}

bool q2m_query_result(uint32_t slot, bool *visible)
{
    (void)slot;
    if (visible)
        *visible = true;
    return true;
}

bool q2m_take_error(const char *func)
{
    bool err = g_null.had_error;
    g_null.had_error = false;
    if (err && func)
        q2m_logf(true, "q2m: error reported at %s\n", func);
    return err;
}

void q2m_stats_line(char *buf, size_t size)
{
    snprintf(buf, size,
             "q2m: stats frames=%llu draws=%llu shadow_draws=%llu tris=%llu segments=%llu encoders=%llu "
             "last_encoders=%llu last_render_encoders=%llu uploads=%llu "
             "world_vbo=%d lightmap_pages=%d lightmap_updates=%llu upload_after_use=%llu "
             "upload_after_use_lm=%llu upload_after_use_other=%llu "
             "ring_hw=%u pso=%u pso_after_frame1=0 invalid=%llu tile_gamma=%llu bypass=%llu "
             "gamma_fallback=%llu bloom_passes=%u warp_frames=%llu",
             (unsigned long long)g_null.frames,
             (unsigned long long)g_null.draws,
             (unsigned long long)g_null.shadow_draws,
             (unsigned long long)g_null.tris,
             (unsigned long long)g_null.segments,
             (unsigned long long)g_null.total_encoders,
             (unsigned long long)g_null.last_encoders,
             (unsigned long long)g_null.last_render_encoders,
             (unsigned long long)g_null.uploads,
             g_null.world_vbo,
             g_null.lightmap_pages,
             (unsigned long long)g_null.lightmap_updates,
             (unsigned long long)g_null.upload_after_use,
             (unsigned long long)g_null.upload_after_use_lm,
             (unsigned long long)g_null.upload_after_use_other,
             g_null.ring_hw,
             g_null.num_seen_keys,
             (unsigned long long)g_null.invalid,
             (unsigned long long)g_null.tile_gamma_frames,
             (unsigned long long)g_null.tile_gamma_bypass,
             (unsigned long long)g_null.gamma_fallback_frames,
             g_null.last_bloom_passes,
             (unsigned long long)g_null.warp_frames);
}
