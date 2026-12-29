/*
Copyright (C) 2026 QL on Mac contributors

This program is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2 of the License, or
(at your option) any later version.
*/

#include "q2m_cmd.h"

#include <math.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define Q2M_GLS_DEPTHMASK_FALSE     (1ULL << 0)
#define Q2M_GLS_DEPTHTEST_DISABLE   (1ULL << 1)
#define Q2M_GLS_CULL_DISABLE        (1ULL << 2)
#define Q2M_GLS_BLEND_BLEND         (1ULL << 3)
#define Q2M_GLS_BLEND_ADD           (1ULL << 4)
#define Q2M_GLS_BLEND_MODULATE      (1ULL << 5)

static q2m_log_fn_t g_log_fn;

void q2m_set_log_fn(q2m_log_fn_t fn)
{
    g_log_fn = fn;
}

void q2m_logf(bool is_error, const char *fmt, ...)
{
    char buf[1024];
    va_list ap;

    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);

    if (g_log_fn) {
        g_log_fn(is_error, buf);
    } else {
        fputs(buf, is_error ? stderr : stdout);
    }
}

typedef struct {
    uint8_t       *ring;
    uint32_t       ring_used;
    uint32_t       ring_cap;
    uint32_t       ring_high_water;
    bool           ring_overflow;

    q2m_cmd_t     *cmds;
    uint32_t      *cmd_vert_count;
    uint32_t      *cmd_first_vert;
    q2m_md5_draw_t *cmd_md5;
    q2m_md5_draw_t cur_md5;
    uint32_t       num_cmds;
    uint32_t       cap_cmds;
    bool           has_occlusion_queries;

    q2m_upload_t  *uploads;
    uint32_t       num_uploads;
    uint32_t       cap_uploads;

    q2m_segment_t *segments;
    uint32_t       num_segments;
    uint32_t       cap_segments;

    q2m_pso_key_t *pso_keys;
    uint32_t       num_pso_keys;
    uint32_t       cap_pso_keys;

    bool           in_frame;
    bool           seg_open;
    uint8_t        samples;
    q2m_target_t   cur_target;
    uint64_t       cur_state_bits;
    q2m_layout_t   cur_layout;
    q2m_vs_t       cur_vs;
    uint8_t        cur_depth_range;
    int8_t         cur_cull_override;
    bool           cur_ccw;
    bool           cur_lines;
    bool           cur_depth_bias;
    bool           cur_stencil_shadow;
    bool           cur_color_mask;
    bool           cur_scissor_enabled;
    uint32_t       cur_tex[4];
    uint32_t       cur_uniform_off;
    uint32_t       cur_blur_off;

    uint8_t        cur_stream_flags;
    uint32_t       cur_stream_id[3];
    uint32_t       cur_stream_off[3];
    uint32_t       cur_stream_verts[3];

    q2m_frame_t    frame_view;
} cmdlist_t;

static cmdlist_t g_cl;

static void reset_draw_state(void)
{
    g_cl.cur_target         = Q2M_TGT_FRAME;
    g_cl.cur_state_bits     = 0;
    g_cl.cur_layout         = Q2M_LAYOUT_VA_NONE;
    g_cl.cur_vs             = Q2M_VS_GENERIC;
    g_cl.cur_depth_range    = Q2M_DEPTH_RANGE_FULL;
    g_cl.cur_cull_override  = -1;
    g_cl.cur_ccw            = false;
    g_cl.cur_lines          = false;
    g_cl.cur_depth_bias     = false;
    g_cl.cur_stencil_shadow = false;
    g_cl.cur_color_mask     = true;
    g_cl.cur_scissor_enabled = false;
    memset(g_cl.cur_tex, 0, sizeof(g_cl.cur_tex));
    g_cl.cur_uniform_off    = Q2M_UNIFORM_NONE;
    g_cl.cur_blur_off       = Q2M_UNIFORM_NONE;
    g_cl.cur_md5 = (q2m_md5_draw_t){ 0 };
    g_cl.cur_stream_flags   = 0;
    memset(g_cl.cur_stream_id, 0, sizeof(g_cl.cur_stream_id));
    memset(g_cl.cur_stream_off, 0, sizeof(g_cl.cur_stream_off));
    memset(g_cl.cur_stream_verts, 0, sizeof(g_cl.cur_stream_verts));
}

void q2m_cmd_init(uint8_t samples)
{
    if (!g_cl.ring) {
        g_cl.ring = (uint8_t *)malloc(Q2M_RING_INIT_BYTES);
        g_cl.ring_cap = g_cl.ring ? Q2M_RING_INIT_BYTES : 0;
        g_cl.ring_high_water = 0;
    }
    g_cl.samples = samples ? samples : 1;
    g_cl.in_frame = false;
    g_cl.seg_open = false;
    g_cl.num_cmds = 0;
    g_cl.num_uploads = 0;
    g_cl.num_segments = 0;
    g_cl.num_pso_keys = 0;
    reset_draw_state();
}

void q2m_cmd_shutdown(void)
{
    free(g_cl.ring);
    free(g_cl.cmds);
    free(g_cl.cmd_vert_count);
    free(g_cl.cmd_first_vert);
    free(g_cl.cmd_md5);
    free(g_cl.uploads);
    free(g_cl.segments);
    free(g_cl.pso_keys);
    memset(&g_cl, 0, sizeof(g_cl));
}

bool q2m_cmd_in_frame(void)
{
    return g_cl.in_frame;
}

static bool ring_ensure(uint32_t needed)
{
    if (needed <= g_cl.ring_cap)
        return true;

    uint32_t next_cap = g_cl.ring_cap ? g_cl.ring_cap : Q2M_RING_INIT_BYTES;
    while (next_cap < needed && next_cap < Q2M_RING_MAX_BYTES)
        next_cap *= 2u;

    if (needed > Q2M_RING_MAX_BYTES || next_cap < needed) {
        g_cl.ring_overflow = true;
        return false;
    }

    uint8_t *grown = (uint8_t *)realloc(g_cl.ring, next_cap);
    if (!grown) {
        g_cl.ring_overflow = true;
        return false;
    }

    g_cl.ring = grown;
    g_cl.ring_cap = next_cap;
    return true;
}

static uint32_t ring_alloc(size_t bytes, size_t align)
{
    if (align < Q2M_DATA_ALIGN)
        align = Q2M_DATA_ALIGN;
    uint32_t mask = (uint32_t)(align - 1u);
    uint32_t off = (g_cl.ring_used + mask) & ~mask;

    if (bytes > Q2M_RING_MAX_BYTES || off > Q2M_RING_MAX_BYTES - (uint32_t)bytes) {
        g_cl.ring_overflow = true;
        return Q2M_UNIFORM_NONE;
    }

    uint32_t end = off + (uint32_t)bytes;
    if (!ring_ensure(end))
        return Q2M_UNIFORM_NONE;

    g_cl.ring_used = end;
    if (end > g_cl.ring_high_water)
        g_cl.ring_high_water = end;

    return off;
}

uint32_t q2m_cmd_copy_to_ring(const void *data, size_t bytes, size_t align)
{
    if (!bytes)
        return 0;

    uint32_t off = ring_alloc(bytes, align);
    if (off == Q2M_UNIFORM_NONE)
        return Q2M_UNIFORM_NONE;

    if (data)
        memcpy(g_cl.ring + off, data, bytes);
    else
        memset(g_cl.ring + off, 0, bytes);

    return off;
}

static q2m_segment_t *ensure_segment(void)
{
    if (g_cl.seg_open && g_cl.num_segments > 0)
        return &g_cl.segments[g_cl.num_segments - 1];

    q2m_segment_begin(g_cl.cur_target);
    return g_cl.num_segments > 0 ? &g_cl.segments[g_cl.num_segments - 1] : NULL;
}

static q2m_cmd_t *alloc_cmd(uint32_t vert_count, uint32_t first_vert)
{
    q2m_segment_t *seg = ensure_segment();
    if (!seg)
        return NULL;

    if (g_cl.num_cmds == g_cl.cap_cmds) {
        uint32_t next_cap = g_cl.cap_cmds ? g_cl.cap_cmds * 2u : 1024u;
        q2m_cmd_t *nc = (q2m_cmd_t *)realloc(g_cl.cmds, next_cap * sizeof(q2m_cmd_t));
        uint32_t *nv = (uint32_t *)realloc(g_cl.cmd_vert_count, next_cap * sizeof(uint32_t));
        uint32_t *nf = (uint32_t *)realloc(g_cl.cmd_first_vert, next_cap * sizeof(uint32_t));
        q2m_md5_draw_t *ns2 = realloc(g_cl.cmd_md5, next_cap * sizeof(*ns2));
        if (!nc || !nv || !nf || !ns2) {
            if (nc) g_cl.cmds = nc;
            if (nv) g_cl.cmd_vert_count = nv;
            if (nf) g_cl.cmd_first_vert = nf;
            if (ns2) g_cl.cmd_md5 = ns2;
            return NULL;
        }
        g_cl.cmds = nc;
        g_cl.cmd_vert_count = nv;
        g_cl.cmd_first_vert = nf;
        g_cl.cmd_md5 = ns2;
        g_cl.cap_cmds = next_cap;
    }

    uint32_t idx = g_cl.num_cmds++;
    seg->num_cmds++;
    g_cl.cmd_vert_count[idx] = vert_count;
    g_cl.cmd_first_vert[idx] = first_vert;
    g_cl.cmd_md5[idx] = g_cl.cur_md5;
    memset(&g_cl.cmds[idx], 0, sizeof(q2m_cmd_t));
    g_cl.cmds[idx].pso_idx = Q2M_PSO_NONE;
    g_cl.cmds[idx].uniform_off = Q2M_UNIFORM_NONE;
    return &g_cl.cmds[idx];
}

static uint16_t intern_pso_key(q2m_pso_key_t key)
{
    uint64_t packed = q2m_pso_key_pack(key);
    for (uint32_t i = 0; i < g_cl.num_pso_keys; i++) {
        if (q2m_pso_key_pack(g_cl.pso_keys[i]) == packed)
            return (uint16_t)i;
    }

    if (g_cl.num_pso_keys >= 0xfffeu)
        return Q2M_PSO_NONE;

    if (g_cl.num_pso_keys == g_cl.cap_pso_keys) {
        uint32_t next_cap = g_cl.cap_pso_keys ? g_cl.cap_pso_keys * 2u : 128u;
        q2m_pso_key_t *nk = (q2m_pso_key_t *)realloc(g_cl.pso_keys, next_cap * sizeof(q2m_pso_key_t));
        if (!nk)
            return Q2M_PSO_NONE;
        g_cl.pso_keys = nk;
        g_cl.cap_pso_keys = next_cap;
    }

    uint16_t idx = (uint16_t)g_cl.num_pso_keys++;
    g_cl.pso_keys[idx] = key;
    return idx;
}

void q2m_cmd_frame_begin(void)
{
    g_cl.ring_used = 0;
    g_cl.ring_overflow = false;
    g_cl.num_cmds = 0;
    g_cl.num_uploads = 0;
    g_cl.num_segments = 0;
    g_cl.num_pso_keys = 0;
    g_cl.has_occlusion_queries = false;
    g_cl.cur_md5 = (q2m_md5_draw_t){ 0 };
    g_cl.seg_open = false;
    g_cl.in_frame = true;
    g_cl.cur_target = Q2M_TGT_FRAME;
    g_cl.cur_scissor_enabled = false;
    g_cl.cur_uniform_off = Q2M_UNIFORM_NONE;
    g_cl.cur_blur_off = Q2M_UNIFORM_NONE;
    for (int i = 0; i < 3; i++) {
        if (!(g_cl.cur_stream_flags & Q2M_STREAM_STATIC(i))) {
            g_cl.cur_stream_id[i] = 0;
            g_cl.cur_stream_off[i] = 0;
            g_cl.cur_stream_verts[i] = 0;
        }
    }
}

const q2m_frame_t *q2m_cmd_frame_end(void)
{
    g_cl.in_frame = false;
    g_cl.seg_open = false;

    g_cl.frame_view.ring            = g_cl.ring;
    g_cl.frame_view.ring_used       = g_cl.ring_used;
    g_cl.frame_view.ring_cap        = g_cl.ring_cap;
    g_cl.frame_view.ring_high_water = g_cl.ring_high_water;
    g_cl.frame_view.ring_overflow   = g_cl.ring_overflow;

    g_cl.frame_view.cmds                  = g_cl.cmds;
    g_cl.frame_view.cmd_vert_count        = g_cl.cmd_vert_count;
    g_cl.frame_view.cmd_first_vert        = g_cl.cmd_first_vert;
    g_cl.frame_view.cmd_md5               = g_cl.cmd_md5;
    g_cl.frame_view.num_cmds              = g_cl.num_cmds;
    g_cl.frame_view.has_occlusion_queries = g_cl.has_occlusion_queries;

    g_cl.frame_view.uploads         = g_cl.uploads;
    g_cl.frame_view.num_uploads     = g_cl.num_uploads;

    g_cl.frame_view.segments        = g_cl.segments;
    g_cl.frame_view.num_segments    = g_cl.num_segments;

    g_cl.frame_view.pso_keys        = g_cl.pso_keys;
    g_cl.frame_view.num_pso_keys    = g_cl.num_pso_keys;

    return &g_cl.frame_view;
}

void q2m_segment_begin(q2m_target_t target)
{
    g_cl.cur_target = target;
    if (!g_cl.in_frame)
        return;

    if (g_cl.num_segments == g_cl.cap_segments) {
        uint32_t next_cap = g_cl.cap_segments ? g_cl.cap_segments * 2u : 32u;
        q2m_segment_t *ns = (q2m_segment_t *)realloc(g_cl.segments, next_cap * sizeof(q2m_segment_t));
        if (!ns)
            return;
        g_cl.segments = ns;
        g_cl.cap_segments = next_cap;
    }

    q2m_segment_t *seg = &g_cl.segments[g_cl.num_segments++];
    memset(seg, 0, sizeof(*seg));
    seg->target        = target;
    seg->first_cmd     = g_cl.num_cmds;
    seg->first_upload  = g_cl.num_uploads;
    seg->blur_ring_off = g_cl.cur_blur_off;
    g_cl.cur_scissor_enabled = false;
    g_cl.seg_open      = true;
}

void q2m_cmd_set_viewport(int x, int y, int w, int h)
{
    if (!g_cl.in_frame)
        return;
    q2m_cmd_t *cmd = alloc_cmd(0, 0);
    if (!cmd)
        return;
    cmd->op       = Q2M_CMD_VIEWPORT;
    cmd->u.rect.x = x;
    cmd->u.rect.y = y;
    cmd->u.rect.w = w;
    cmd->u.rect.h = h;
}

void q2m_cmd_set_scissor(bool enable, int left, int top, int right, int bottom)
{
    if (!g_cl.in_frame)
        return;
    q2m_cmd_t *cmd = alloc_cmd(0, 0);
    if (!cmd)
        return;
    g_cl.cur_scissor_enabled = enable;
    cmd->op            = Q2M_CMD_SCISSOR;
    cmd->u.rect.enable = enable ? 1u : 0u;
    cmd->u.rect.x      = left;
    cmd->u.rect.y      = top;
    cmd->u.rect.w      = enable ? (right - left) : 0;
    cmd->u.rect.h      = enable ? (bottom - top) : 0;
}

void q2m_cmd_set_state(uint64_t state_bits)
{
    g_cl.cur_state_bits = state_bits;
}

void q2m_cmd_set_depth_range(uint8_t depth_range)
{
    g_cl.cur_depth_range = depth_range;
}

uint8_t q2m_cmd_get_depth_range(void)
{
    return g_cl.cur_depth_range;
}

void q2m_cmd_set_cull_override(int8_t cull_override)
{
    g_cl.cur_cull_override = cull_override;
}

void q2m_cmd_set_winding(bool ccw)
{
    g_cl.cur_ccw = ccw;
}

void q2m_cmd_set_fill_lines(bool lines)
{
    g_cl.cur_lines = lines;
}

void q2m_cmd_set_depth_bias(bool enable)
{
    g_cl.cur_depth_bias = enable;
}

void q2m_cmd_set_stencil_shadow(bool enable)
{
    g_cl.cur_stencil_shadow = enable;
}

void q2m_cmd_set_color_mask(bool enable)
{
    g_cl.cur_color_mask = enable;
}

void q2m_cmd_set_textures(uint32_t tex0, uint32_t tex1, uint32_t tex2, uint32_t cube)
{
    g_cl.cur_tex[0] = tex0;
    g_cl.cur_tex[1] = tex1;
    g_cl.cur_tex[2] = tex2;
    g_cl.cur_tex[3] = cube;
}

void q2m_cmd_set_uniforms(const void *data, size_t size)
{
    if (!g_cl.in_frame || !data || !size)
        return;
    g_cl.cur_uniform_off = q2m_cmd_copy_to_ring(data, size, Q2M_UNIFORM_ALIGN);
}

void q2m_blur_table_build(q2m_blur_table_t *out, float sigma)
{
    memset(out, 0, sizeof(*out));

    int radius = (int)(sigma * 2.0f + 0.5f);
    if (radius > Q2M_MAX_BLUR_TAPS - 1)
        radius = Q2M_MAX_BLUR_TAPS - 1;

    out->count = 1;
    if (radius < 1) {
        out->weights[0] = 1.0f;
        return;
    }

    float weights[Q2M_MAX_BLUR_TAPS];
    float sum = 0.0f;
    float inv_sigma2 = 1.0f / (sigma * sigma);
    for (int i = 0; i <= radius; i++) {
        float w = expf(-(float)(i * i) * inv_sigma2);
        weights[i] = w;
        sum += (i == 0) ? w : (2.0f * w);
    }
    for (int i = 0; i <= radius; i++)
        weights[i] /= sum;

    out->weights[0] = weights[0];
    for (int i = 1; i <= radius; i += 2) {
        float w1 = weights[i];
        float w2 = (i + 1 <= radius) ? weights[i + 1] : 0.0f;
        float w = w1 + w2;
        out->offsets[out->count] = (w > 0.0f) ? ((float)i * w1 + (float)(i + 1) * w2) / w : (float)i;
        out->weights[out->count] = w;
        out->count++;
    }
}

void q2m_cmd_set_blur(const q2m_blur_table_t *table)
{
    if (!g_cl.in_frame || !table)
        return;
    g_cl.cur_blur_off = q2m_cmd_copy_to_ring(table, sizeof(*table), 16u);
    if (g_cl.seg_open && g_cl.num_segments > 0)
        g_cl.segments[g_cl.num_segments - 1].blur_ring_off = g_cl.cur_blur_off;
}

void q2m_cmd_set_layout(q2m_layout_t layout, q2m_vs_t vs)
{
    g_cl.cur_layout = layout;
    g_cl.cur_vs = vs;
}

void q2m_cmd_bind_stream_ring(int slot, const void *data, size_t bytes, uint32_t vert_count)
{
    if (slot < 0 || slot >= 3 || !g_cl.in_frame)
        return;
    uint32_t off = q2m_cmd_copy_to_ring(data, bytes, Q2M_DATA_ALIGN);
    g_cl.cur_stream_flags &= (uint8_t)~Q2M_STREAM_STATIC(slot);
    g_cl.cur_stream_id[slot] = 0;
    g_cl.cur_stream_off[slot] = off;
    g_cl.cur_stream_verts[slot] = vert_count;
}

void q2m_cmd_bind_md5_joints(uint32_t ring_off, uint32_t bytes, uint32_t num_weights)
{
    if (!g_cl.in_frame)
        return;
    g_cl.cur_stream_flags &= (uint8_t)~Q2M_STREAM_STATIC(2);
    g_cl.cur_stream_id[2] = 0;
    g_cl.cur_stream_off[2] = ring_off;
    g_cl.cur_md5 = (q2m_md5_draw_t){ bytes, num_weights };
}

void q2m_cmd_bind_stream_static(int slot, uint32_t buf_id, uint32_t byte_off, uint32_t vert_count)
{
    if (slot < 0 || slot >= 3)
        return;
    g_cl.cur_stream_flags |= (uint8_t)Q2M_STREAM_STATIC(slot);
    g_cl.cur_stream_id[slot] = buf_id;
    g_cl.cur_stream_off[slot] = byte_off;
    g_cl.cur_stream_verts[slot] = vert_count;
}

static q2m_pso_key_t build_draw_pso_key(void)
{
    q2m_pso_key_t key;
    memset(&key, 0, sizeof(key));

    key.fc = q2m_fc_from_gls(g_cl.cur_state_bits);
    key.vs = (uint32_t)g_cl.cur_vs;
    if (!g_cl.cur_color_mask || g_cl.cur_layout == Q2M_LAYOUT_VA_OCCLUDE) {
        key.fs = Q2M_FS_NONE;
        key.wmask = 0x0u;
    } else {
        key.fs = Q2M_FS_MAIN;
        key.wmask = 0xfu;
    }
    key.layout = (uint32_t)g_cl.cur_layout;

    if (g_cl.cur_state_bits & Q2M_GLS_BLEND_BLEND)
        key.blend = Q2M_BLEND_BLEND;
    else if (g_cl.cur_state_bits & Q2M_GLS_BLEND_ADD)
        key.blend = Q2M_BLEND_ADD;
    else if (g_cl.cur_state_bits & Q2M_GLS_BLEND_MODULATE)
        key.blend = Q2M_BLEND_MODULATE;
    else
        key.blend = Q2M_BLEND_NONE;

    key.target = (uint32_t)g_cl.cur_target;
    key.samples = (g_cl.cur_target == Q2M_TGT_QUARTER_0 || g_cl.cur_target == Q2M_TGT_QUARTER_1) ? 1u : g_cl.samples;
    return key;
}

static q2m_dss_t build_draw_dss(void)
{
    bool no_test  = (g_cl.cur_state_bits & Q2M_GLS_DEPTHTEST_DISABLE) != 0;
    bool no_write = (g_cl.cur_state_bits & Q2M_GLS_DEPTHMASK_FALSE) != 0;

    if (g_cl.cur_stencil_shadow)
        return no_write ? Q2M_DSS_SHADOW_NO_WRITE : Q2M_DSS_SHADOW;
    if (no_test && no_write)
        return Q2M_DSS_NO_TEST_NO_WRITE;
    if (no_test)
        return Q2M_DSS_NO_TEST;
    if (no_write)
        return Q2M_DSS_NO_WRITE;
    return Q2M_DSS_DEFAULT;
}

static uint8_t build_draw_raster(void)
{
    uint8_t cull;
    if (g_cl.cur_cull_override >= 0)
        cull = (uint8_t)g_cl.cur_cull_override;
    else if (g_cl.cur_state_bits & Q2M_GLS_CULL_DISABLE)
        cull = Q2M_CULL_NONE;
    else
        cull = Q2M_CULL_BACK;

    return Q2M_RASTER_PACK(cull, g_cl.cur_ccw, g_cl.cur_lines, g_cl.cur_depth_bias, g_cl.cur_depth_range);
}

static void fill_draw_common(q2m_cmd_t *cmd, q2m_prim_t prim)
{
    cmd->prim         = (uint8_t)prim;
    cmd->dss          = (uint8_t)build_draw_dss();
    cmd->raster       = build_draw_raster();
    cmd->stream_flags = g_cl.cur_stream_flags;
    cmd->pso_idx      = intern_pso_key(build_draw_pso_key());
    cmd->uniform_off  = g_cl.cur_uniform_off;
    memcpy(cmd->u.draw.stream_id, g_cl.cur_stream_id, sizeof(cmd->u.draw.stream_id));
    memcpy(cmd->u.draw.stream_off, g_cl.cur_stream_off, sizeof(cmd->u.draw.stream_off));
    memcpy(cmd->u.draw.tex, g_cl.cur_tex, sizeof(cmd->u.draw.tex));
}

void q2m_draw_arrays(q2m_prim_t prim, uint32_t first, uint32_t count)
{
    if (!g_cl.in_frame || !count)
        return;

    q2m_cmd_t *cmd = alloc_cmd(g_cl.cur_stream_verts[0], first);
    if (!cmd)
        return;

    cmd->op    = Q2M_CMD_DRAW_ARRAYS;
    cmd->count = count;
    fill_draw_common(cmd, prim);
}

void q2m_draw_indexed_ring(q2m_prim_t prim, q2m_index_type_t itype, const void *indices, uint32_t count)
{
    if (!g_cl.in_frame || !count || !indices)
        return;

    size_t elem_size = (itype == Q2M_INDEX_U16) ? sizeof(uint16_t) : sizeof(uint32_t);
    uint32_t idx_off = q2m_cmd_copy_to_ring(indices, (size_t)count * elem_size, Q2M_DATA_ALIGN);

    q2m_cmd_t *cmd = alloc_cmd(g_cl.cur_stream_verts[0], 0);
    if (!cmd)
        return;

    cmd->op               = Q2M_CMD_DRAW_INDEXED;
    cmd->index_type       = (uint8_t)itype;
    cmd->count            = count;
    fill_draw_common(cmd, prim);
    cmd->stream_flags    &= (uint8_t)~Q2M_INDEX_STATIC;
    cmd->u.draw.index_id  = 0;
    cmd->u.draw.index_off = idx_off;
}

void q2m_draw_indexed_static(q2m_prim_t prim, q2m_index_type_t itype, uint32_t buf_id, uint32_t byte_off, uint32_t count)
{
    if (!g_cl.in_frame || !count)
        return;

    q2m_cmd_t *cmd = alloc_cmd(g_cl.cur_stream_verts[0], 0);
    if (!cmd)
        return;

    cmd->op               = Q2M_CMD_DRAW_INDEXED;
    cmd->index_type       = (uint8_t)itype;
    cmd->count            = count;
    fill_draw_common(cmd, prim);
    cmd->stream_flags    |= (uint8_t)Q2M_INDEX_STATIC;
    cmd->u.draw.index_id  = buf_id;
    cmd->u.draw.index_off = byte_off;
}

void q2m_clear_quad(bool color, bool depth, bool stencil, const float rgba[4])
{
    if (!g_cl.in_frame || (!color && !depth && !stencil))
        return;

    q2m_segment_t *seg = ensure_segment();
    if (!seg)
        return;

    if (!q2m_segment_has_draws(g_cl.cmds, seg) && !g_cl.cur_scissor_enabled && !(color && seg->clear_color)) {
        if (color) {
            seg->clear_color = true;
            if (rgba)
                memcpy(seg->clear_rgba, rgba, sizeof(seg->clear_rgba));
        }
        return;
    }

    q2m_cmd_t *cmd = alloc_cmd(0, 0);
    if (!cmd)
        return;

    q2m_pso_key_t key;
    memset(&key, 0, sizeof(key));
    if (color && seg->target == Q2M_TGT_SCENE_BLOOM)
        key.fc = Q2M_FC_BIT(Q2M_FC_BLOOM_GEN);
    key.vs      = Q2M_VS_FULLSCREEN;
    key.fs      = color ? Q2M_FS_CLEAR : Q2M_FS_NONE;
    key.wmask   = color ? 0xfu : 0x0u;
    key.layout  = Q2M_LAYOUT_NONE;
    key.blend   = Q2M_BLEND_NONE;
    key.target  = (uint32_t)seg->target;
    key.samples = (seg->target == Q2M_TGT_QUARTER_0 || seg->target == Q2M_TGT_QUARTER_1) ? 1u : g_cl.samples;

    cmd->op      = Q2M_CMD_CLEAR_QUAD;
    cmd->prim    = (uint8_t)((color ? Q2M_CLEAR_COLOR : 0u) |
                             (depth ? Q2M_CLEAR_DEPTH : 0u) |
                             (stencil ? Q2M_CLEAR_STENCIL : 0u));
    cmd->raster  = Q2M_RASTER_PACK(Q2M_CULL_NONE, 0, 0, 0, Q2M_DEPTH_RANGE_FULL);
    cmd->pso_idx = intern_pso_key(key);
    if (rgba)
        memcpy(cmd->u.clear.rgba, rgba, sizeof(cmd->u.clear.rgba));
}

void q2m_occlusion_begin(uint32_t slot)
{
    if (!g_cl.in_frame)
        return;
    q2m_cmd_t *cmd = alloc_cmd(0, 0);
    if (!cmd)
        return;
    if (g_cl.num_segments > 0)
        g_cl.segments[g_cl.num_segments - 1].has_occlusion_queries = true;
    g_cl.has_occlusion_queries = true;
    cmd->op           = Q2M_CMD_OCCLUSION_BEGIN;
    cmd->u.query.slot = slot;
}

void q2m_occlusion_end(uint32_t slot)
{
    if (!g_cl.in_frame)
        return;
    q2m_cmd_t *cmd = alloc_cmd(0, 0);
    if (!cmd)
        return;
    cmd->op           = Q2M_CMD_OCCLUSION_END;
    cmd->u.query.slot = slot;
}

bool q2m_cmd_record_upload(uint32_t tex_id, int x, int y, int w, int h, int row_bytes, const void *rgba)
{
    if (!g_cl.in_frame || w <= 0 || h <= 0 || !rgba)
        return false;

    q2m_segment_t *seg = ensure_segment();
    if (!seg)
        return false;

    int packed_row = w * 4;
    if (row_bytes < packed_row)
        return false;

    size_t total_bytes = (size_t)packed_row * (size_t)h;
    uint32_t ring_off = ring_alloc(total_bytes, Q2M_DATA_ALIGN);
    if (ring_off == Q2M_UNIFORM_NONE)
        return false;

    const uint8_t *src = (const uint8_t *)rgba;
    uint8_t *dst = g_cl.ring + ring_off;
    if (row_bytes == packed_row) {
        memcpy(dst, src, total_bytes);
    } else {
        for (int row = 0; row < h; row++)
            memcpy(dst + (size_t)row * (size_t)packed_row, src + (size_t)row * (size_t)row_bytes, (size_t)packed_row);
    }

    if (g_cl.num_uploads == g_cl.cap_uploads) {
        uint32_t next_cap = g_cl.cap_uploads ? g_cl.cap_uploads * 2u : 64u;
        q2m_upload_t *nu = (q2m_upload_t *)realloc(g_cl.uploads, next_cap * sizeof(q2m_upload_t));
        if (!nu)
            return false;
        g_cl.uploads = nu;
        g_cl.cap_uploads = next_cap;
    }

    q2m_upload_t *u = &g_cl.uploads[g_cl.num_uploads++];
    u->tex_id          = tex_id;
    u->x               = (uint16_t)x;
    u->y               = (uint16_t)y;
    u->w               = (uint16_t)w;
    u->h               = (uint16_t)h;
    u->row_bytes       = (uint32_t)packed_row;
    u->ring_off        = ring_off;
    u->data_bytes      = (uint32_t)total_bytes;
    u->after_cmd_index = seg->num_cmds;
    seg->num_uploads++;
    return true;
}

static bool layout_has_color(q2m_layout_t layout)
{
    switch (layout) {
    case Q2M_LAYOUT_VA_2D:
    case Q2M_LAYOUT_VA_3D:
    case Q2M_LAYOUT_VA_EFFECT:
    case Q2M_LAYOUT_VA_NULLMODEL:
    case Q2M_LAYOUT_VA_MESH_SHADE:
        return true;
    default:
        return false;
    }
}

static bool layout_has_lmtc(q2m_layout_t layout)
{
    return layout == Q2M_LAYOUT_VA_3D;
}

static uint32_t layout_stream0_stride(q2m_layout_t layout)
{
    switch (layout) {
    case Q2M_LAYOUT_VA_SPRITE:      return 20u;
    case Q2M_LAYOUT_VA_EFFECT:      return 24u;
    case Q2M_LAYOUT_VA_NULLMODEL:   return 16u;
    case Q2M_LAYOUT_VA_OCCLUDE:     return 12u;
    case Q2M_LAYOUT_VA_POSTPROCESS: return 16u;
    case Q2M_LAYOUT_VA_MESH_SHADE:  return 32u;
    case Q2M_LAYOUT_VA_MESH_FLAT:   return 16u;
    case Q2M_LAYOUT_VA_2D:          return 20u;
    case Q2M_LAYOUT_VA_3D:          return 32u;
    case Q2M_LAYOUT_MD2_STATIC:     return 8u;
    case Q2M_LAYOUT_MD2_LERP:       return 8u;
    case Q2M_LAYOUT_MD5:            return 8u;
    default:                        return 0u;
    }
}

static uint64_t prim_tris(q2m_prim_t prim, uint32_t count)
{
    if (prim == Q2M_PRIM_TRIANGLES)
        return count / 3u;
    if (prim == Q2M_PRIM_TRISTRIP && count >= 3u)
        return count - 2u;
    return 0u;
}

static void record_invalid(q2m_validate_result_t *out, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
static void record_invalid(q2m_validate_result_t *out, const char *fmt, ...)
{
    char msg[512];
    va_list ap;

    va_start(ap, fmt);
    vsnprintf(msg, sizeof(msg), fmt, ap);
    va_end(ap);

    out->invalid++;
    q2m_logf(true, "q2m: invalid %s\n", msg);
}

static bool cmd_samples_tex(const q2m_cmd_t *cmd, q2m_pso_key_t key, uint32_t tex_id)
{
    if (cmd->op != Q2M_CMD_DRAW_INDEXED && cmd->op != Q2M_CMD_DRAW_ARRAYS)
        return false;
    if (key.fs != Q2M_FS_MAIN)
        return false;

    if (key.fc & Q2M_FC_BIT(Q2M_FC_DEFAULT_SKY))
        return cmd->u.draw.tex[3] == tex_id;

    if (cmd->u.draw.tex[0] == tex_id)
        return true;
    if ((key.fc & (Q2M_FC_BIT(Q2M_FC_LIGHTMAP) | Q2M_FC_BIT(Q2M_FC_CLASSIC_SKY) | Q2M_FC_BIT(Q2M_FC_BLOOM_OUT))) &&
        cmd->u.draw.tex[1] == tex_id)
        return true;
    if ((key.fc & Q2M_FC_BIT(Q2M_FC_GLOWMAP)) && cmd->u.draw.tex[2] == tex_id)
        return true;

    return false;
}

static void validate_stream_slot(const q2m_frame_t *frame, const q2m_res_query_t *res,
                                 const q2m_cmd_t *cmd, uint32_t gidx, int slot,
                                 size_t stream_bytes, q2m_validate_result_t *out)
{
    if (cmd->stream_flags & Q2M_STREAM_STATIC(slot)) {
        q2m_buf_info_t binfo;
        memset(&binfo, 0, sizeof(binfo));
        if (!res || !res->query_buf || !res->query_buf(res->ctx, cmd->u.draw.stream_id[slot], &binfo) || !binfo.allocated) {
            record_invalid(out, "draw cmd=%u invalid static stream%d buf=%u", gidx, slot, cmd->u.draw.stream_id[slot]);
        } else if (cmd->u.draw.stream_off[slot] > binfo.size || stream_bytes > binfo.size - cmd->u.draw.stream_off[slot]) {
            record_invalid(out, "draw cmd=%u static stream%d oob off=%u bytes=%zu size=%zu",
                           gidx, slot, cmd->u.draw.stream_off[slot], stream_bytes, binfo.size);
        }
    } else {
        if (cmd->u.draw.stream_off[slot] == Q2M_UNIFORM_NONE ||
            cmd->u.draw.stream_off[slot] > frame->ring_used ||
            stream_bytes > frame->ring_used - cmd->u.draw.stream_off[slot]) {
            record_invalid(out, "draw cmd=%u ring stream%d oob off=%u bytes=%zu used=%u",
                           gidx, slot, cmd->u.draw.stream_off[slot], stream_bytes, frame->ring_used);
        }
    }
}

void q2m_cmd_validate_frame(const q2m_frame_t *frame, const q2m_res_query_t *res, q2m_validate_result_t *out)
{
    memset(out, 0, sizeof(*out));
    if (!frame)
        return;

    if (frame->ring_overflow)
        record_invalid(out, "frame ring overflow (cap=%u)", frame->ring_cap);

    for (uint32_t s = 0; s < frame->num_segments; s++) {
        const q2m_segment_t *seg = &frame->segments[s];
        if (seg->target >= Q2M_TGT_PRESENT) {
            record_invalid(out, "segment %u target=%u out of range", s, (unsigned)seg->target);
            continue;
        }
        if (seg->target == Q2M_TGT_SCENE_BLOOM ||
            seg->target == Q2M_TGT_QUARTER_0 ||
            seg->target == Q2M_TGT_QUARTER_1)
            out->bloom_passes++;

        for (uint32_t ui = 0; ui < seg->num_uploads; ui++) {
            const q2m_upload_t *u = &frame->uploads[seg->first_upload + ui];
            out->uploads++;

            if (u->ring_off > frame->ring_used || u->data_bytes > frame->ring_used - u->ring_off) {
                record_invalid(out, "upload ring range off=%u bytes=%u used=%u", u->ring_off, u->data_bytes, frame->ring_used);
                continue;
            }

            q2m_tex_info_t tinfo;
            memset(&tinfo, 0, sizeof(tinfo));
            if (!res || !res->query_tex || !res->query_tex(res->ctx, u->tex_id, &tinfo) || !tinfo.defined) {
                record_invalid(out, "upload tex=%u undefined", u->tex_id);
                continue;
            }

            if ((int)u->x + (int)u->w > tinfo.w || (int)u->y + (int)u->h > tinfo.h) {
                record_invalid(out, "upload tex=%u rect %u,%u %ux%u exceeds %dx%d",
                               u->tex_id, u->x, u->y, u->w, u->h, tinfo.w, tinfo.h);
            }

            if (tinfo.is_lightmap)
                out->lightmap_updates++;

            uint32_t check_end = u->after_cmd_index;
            if (check_end > seg->num_cmds)
                check_end = seg->num_cmds;

            for (uint32_t ci = 0; ci < check_end; ci++) {
                const q2m_cmd_t *c = &frame->cmds[seg->first_cmd + ci];
                if (c->pso_idx < frame->num_pso_keys &&
                    cmd_samples_tex(c, frame->pso_keys[c->pso_idx], u->tex_id)) {
                    out->upload_after_use++;
                    if (tinfo.is_lightmap) {
                        out->upload_after_use_lm++;
                    } else {
                        out->upload_after_use_other++;
                        record_invalid(out, "upload_after_use on non-lightmap tex=%u in seg=%u", u->tex_id, s);
                    }
                    break;
                }
            }
        }

        bool occ_active = false;
        for (uint32_t ci = 0; ci < seg->num_cmds; ci++) {
            uint32_t gidx = seg->first_cmd + ci;
            const q2m_cmd_t *cmd = &frame->cmds[gidx];

            if (cmd->op == Q2M_CMD_OCCLUSION_BEGIN) {
                if (cmd->u.query.slot >= Q2M_MAX_FLARE_QUERIES)
                    record_invalid(out, "occlusion_begin cmd=%u slot=%u >= %u",
                                   gidx, cmd->u.query.slot, Q2M_MAX_FLARE_QUERIES);
                if (occ_active)
                    record_invalid(out, "nested occlusion_begin cmd=%u slot=%u", gidx, cmd->u.query.slot);
                occ_active = true;
                continue;
            }
            if (cmd->op == Q2M_CMD_OCCLUSION_END) {
                if (cmd->u.query.slot >= Q2M_MAX_FLARE_QUERIES)
                    record_invalid(out, "occlusion_end cmd=%u slot=%u >= %u",
                                   gidx, cmd->u.query.slot, Q2M_MAX_FLARE_QUERIES);
                if (!occ_active)
                    record_invalid(out, "unmatched occlusion_end cmd=%u slot=%u", gidx, cmd->u.query.slot);
                occ_active = false;
                continue;
            }

            if (cmd->op != Q2M_CMD_DRAW_INDEXED && cmd->op != Q2M_CMD_DRAW_ARRAYS)
                continue;

            out->draws++;
            if (cmd->dss == Q2M_DSS_SHADOW || cmd->dss == Q2M_DSS_SHADOW_NO_WRITE)
                out->shadow_draws++;
            out->tris += prim_tris((q2m_prim_t)cmd->prim, cmd->count);

            if (cmd->pso_idx >= frame->num_pso_keys) {
                record_invalid(out, "draw cmd=%u invalid pso_idx=%u", gidx, (unsigned)cmd->pso_idx);
                continue;
            }

            q2m_pso_key_t key = frame->pso_keys[cmd->pso_idx];

            if (key.vs != Q2M_VS_FULLSCREEN) {
                if (cmd->uniform_off == Q2M_UNIFORM_NONE ||
                    cmd->uniform_off > frame->ring_used ||
                    Q2M_UNIFORM_BLOCK_BYTES > frame->ring_used - cmd->uniform_off) {
                    record_invalid(out, "draw cmd=%u missing/oob uniform block off=%u used=%u",
                                   gidx, cmd->uniform_off, frame->ring_used);
                }
            }

            if (key.fs == Q2M_FS_MAIN) {
                if (key.layout == Q2M_LAYOUT_VA_POSTPROCESS && (key.fc & Q2M_FC_BIT(Q2M_FC_WARP)))
                    out->warp_draws++;

                if (key.fc & Q2M_FC_BIT(Q2M_FC_BLUR_GAUSS)) {
                    if (seg->blur_ring_off == Q2M_UNIFORM_NONE ||
                        seg->blur_ring_off > frame->ring_used ||
                        sizeof(q2m_blur_table_t) > frame->ring_used - seg->blur_ring_off) {
                        record_invalid(out, "draw cmd=%u fc_blur_gauss missing/oob blur table off=%u used=%u",
                                       gidx, seg->blur_ring_off, frame->ring_used);
                    }
                }

                if (key.vs == Q2M_VS_GENERIC) {
                    if ((key.fc & Q2M_FC_BIT(Q2M_FC_LIGHTMAP)) && !layout_has_lmtc((q2m_layout_t)key.layout)) {
                        record_invalid(out, "draw cmd=%u fc_lightmap without lmtc layout=%u", gidx, (unsigned)key.layout);
                    }
                    if (!(key.fc & Q2M_FC_BIT(Q2M_FC_REPLACE)) && !layout_has_color((q2m_layout_t)key.layout)) {
                        record_invalid(out, "draw cmd=%u !fc_replace without color layout=%u", gidx, (unsigned)key.layout);
                    }
                }

                if (res && res->query_tex) {
                    q2m_tex_info_t tinfo;
                    if (key.fc & Q2M_FC_BIT(Q2M_FC_DEFAULT_SKY)) {
                        memset(&tinfo, 0, sizeof(tinfo));
                        if (!res->query_tex(res->ctx, cmd->u.draw.tex[3], &tinfo) || !tinfo.defined || tinfo.kind != Q2M_TEX_CUBE)
                            record_invalid(out, "draw cmd=%u undefined/non-cube sky tex=%u", gidx, cmd->u.draw.tex[3]);
                    } else {
                        memset(&tinfo, 0, sizeof(tinfo));
                        if (!res->query_tex(res->ctx, cmd->u.draw.tex[0], &tinfo) || !tinfo.defined)
                            record_invalid(out, "draw cmd=%u undefined tex0=%u", gidx, cmd->u.draw.tex[0]);
                    }
                    if (key.fc & (Q2M_FC_BIT(Q2M_FC_LIGHTMAP) | Q2M_FC_BIT(Q2M_FC_CLASSIC_SKY) | Q2M_FC_BIT(Q2M_FC_BLOOM_OUT))) {
                        memset(&tinfo, 0, sizeof(tinfo));
                        if (!res->query_tex(res->ctx, cmd->u.draw.tex[1], &tinfo) || !tinfo.defined)
                            record_invalid(out, "draw cmd=%u undefined tex1=%u", gidx, cmd->u.draw.tex[1]);
                    }
                    if (key.fc & Q2M_FC_BIT(Q2M_FC_GLOWMAP)) {
                        memset(&tinfo, 0, sizeof(tinfo));
                        if (!res->query_tex(res->ctx, cmd->u.draw.tex[2], &tinfo) || !tinfo.defined)
                            record_invalid(out, "draw cmd=%u undefined tex2=%u", gidx, cmd->u.draw.tex[2]);
                    }
                }
            }

            uint32_t vcount = frame->cmd_vert_count[gidx];
            uint32_t stride0 = layout_stream0_stride((q2m_layout_t)key.layout);
            validate_stream_slot(frame, res, cmd, gidx, 0, (size_t)vcount * (size_t)stride0, out);

            if (key.layout == Q2M_LAYOUT_MD2_STATIC) {
                validate_stream_slot(frame, res, cmd, gidx, 1, (size_t)vcount * 8u, out);
            } else if (key.layout == Q2M_LAYOUT_MD2_LERP) {
                validate_stream_slot(frame, res, cmd, gidx, 1, (size_t)vcount * 8u, out);
                validate_stream_slot(frame, res, cmd, gidx, 2, (size_t)vcount * 8u, out);
            } else if (key.layout == Q2M_LAYOUT_MD5) {
                if (!frame->cmd_md5) {
                    record_invalid(out, "draw cmd=%u missing md5 metadata", gidx);
                    continue;
                }
                validate_stream_slot(frame, res, cmd, gidx, 1, (size_t)vcount * 16u, out);
                if (cmd->stream_flags & Q2M_STREAM_STATIC(2)) {
                    record_invalid(out, "draw cmd=%u md5 stream2 must be ring-backed", gidx);
                } else {
                    uint32_t jbytes = frame->cmd_md5[gidx].joint_bytes;
                    if (jbytes < 64u || (jbytes % 64u) != 0u)
                        record_invalid(out, "draw cmd=%u md5 stream2 invalid bytes=%u", gidx, jbytes);
                    else
                        validate_stream_slot(frame, res, cmd, gidx, 2, (size_t)jbytes, out);
                }
                if (frame->ring && cmd->uniform_off != Q2M_UNIFORM_NONE &&
                    cmd->uniform_off <= frame->ring_used &&
                    Q2M_UNIFORM_BLOCK_BYTES <= frame->ring_used - cmd->uniform_off &&
                    (cmd->stream_flags & Q2M_STREAM_STATIC(1)) && res && res->query_buf) {
                    uint32_t w_ofs = 0, j_ofs = 0;
                    memcpy(&w_ofs, frame->ring + cmd->uniform_off + Q2M_UBO_WEIGHT_OFS, sizeof(w_ofs));
                    memcpy(&j_ofs, frame->ring + cmd->uniform_off + Q2M_UBO_JOINTNUM_OFS, sizeof(j_ofs));
                    q2m_buf_info_t binfo;
                    memset(&binfo, 0, sizeof(binfo));
                    if (res->query_buf(res->ctx, cmd->u.draw.stream_id[1], &binfo) && binfo.allocated) {
                        uint32_t count = frame->cmd_md5[gidx].num_weights;
                        if (!q2m_md5_weights_fit(binfo.size, w_ofs, count))
                            record_invalid(out, "draw cmd=%u md5 weight_ofs=%u oob size=%zu", gidx, w_ofs, binfo.size);
                        if (!q2m_md5_jointnums_fit(binfo.size, j_ofs, count))
                            record_invalid(out, "draw cmd=%u md5 jointnum_ofs=%u oob size=%zu", gidx, j_ofs, binfo.size);
                    }
                }
            }

            if (cmd->op == Q2M_CMD_DRAW_ARRAYS) {
                uint32_t first = frame->cmd_first_vert[gidx];
                if (first > vcount || cmd->count > vcount - first) {
                    record_invalid(out, "draw_arrays cmd=%u range %u+%u > vcount=%u",
                                   gidx, first, cmd->count, vcount);
                }
            } else {
                size_t elem_size = (cmd->index_type == Q2M_INDEX_U16) ? sizeof(uint16_t) : sizeof(uint32_t);
                size_t idx_bytes = (size_t)cmd->count * elem_size;
                const uint8_t *idx_ptr = NULL;

                if (cmd->stream_flags & Q2M_INDEX_STATIC) {
                    q2m_buf_info_t ibinfo;
                    memset(&ibinfo, 0, sizeof(ibinfo));
                    if (!res || !res->query_buf || !res->query_buf(res->ctx, cmd->u.draw.index_id, &ibinfo) || !ibinfo.allocated) {
                        record_invalid(out, "draw_indexed cmd=%u invalid static index buf=%u", gidx, cmd->u.draw.index_id);
                    } else if (cmd->u.draw.index_off > ibinfo.size || idx_bytes > ibinfo.size - cmd->u.draw.index_off) {
                        record_invalid(out, "draw_indexed cmd=%u static index oob off=%u bytes=%zu size=%zu",
                                       gidx, cmd->u.draw.index_off, idx_bytes, ibinfo.size);
                    } else if (ibinfo.data) {
                        idx_ptr = ibinfo.data + cmd->u.draw.index_off;
                    }
                } else {
                    if (cmd->u.draw.index_off > frame->ring_used || idx_bytes > frame->ring_used - cmd->u.draw.index_off) {
                        record_invalid(out, "draw_indexed cmd=%u ring index oob off=%u bytes=%zu used=%u",
                                       gidx, cmd->u.draw.index_off, idx_bytes, frame->ring_used);
                    } else {
                        idx_ptr = frame->ring + cmd->u.draw.index_off;
                    }
                }

                if (idx_ptr && vcount > 0) {
                    if (cmd->index_type == Q2M_INDEX_U16) {
                        const uint16_t *p16 = (const uint16_t *)idx_ptr;
                        for (uint32_t k = 0; k < cmd->count; k++) {
                            if (p16[k] >= vcount) {
                                record_invalid(out, "draw_indexed cmd=%u u16 index[%u]=%u >= vcount=%u",
                                               gidx, k, (unsigned)p16[k], vcount);
                                break;
                            }
                        }
                    } else {
                        const uint32_t *p32 = (const uint32_t *)idx_ptr;
                        for (uint32_t k = 0; k < cmd->count; k++) {
                            if (p32[k] >= vcount) {
                                record_invalid(out, "draw_indexed cmd=%u u32 index[%u]=%u >= vcount=%u",
                                               gidx, k, p32[k], vcount);
                                break;
                            }
                        }
                    }
                } else if (vcount == 0) {
                    record_invalid(out, "draw_indexed cmd=%u vcount=0", gidx);
                }
            }
        }
        if (occ_active)
            record_invalid(out, "seg=%u left occlusion query open", s);
    }
}
