/*
Copyright (C) 2026 QL on Mac contributors

This program is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2 of the License, or
(at your option) any later version.
*/

#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "q2m_backend.h"

#define Q2M_RING_INIT_BYTES     (4u * 1024u * 1024u)
#define Q2M_RING_MAX_BYTES      (32u * 1024u * 1024u)
#define Q2M_UNIFORM_BLOCK_BYTES 384u
#define Q2M_UNIFORM_ALIGN       256u
#define Q2M_DATA_ALIGN          4u
#define Q2M_UNIFORM_NONE        0xffffffffu
#define Q2M_PSO_NONE            0xffffu
#define Q2M_MAX_BLUR_TAPS       51
#define Q2M_MAX_FLARE_QUERIES   1024u
#define Q2M_UBO_WEIGHT_OFS      236u
#define Q2M_UBO_JOINTNUM_OFS    240u

typedef enum {
    Q2M_CMD_DRAW_INDEXED = 0,
    Q2M_CMD_DRAW_ARRAYS,
    Q2M_CMD_CLEAR_QUAD,
    Q2M_CMD_VIEWPORT,
    Q2M_CMD_SCISSOR,
    Q2M_CMD_OCCLUSION_BEGIN,
    Q2M_CMD_OCCLUSION_END,
} q2m_cmd_op_t;

typedef enum {
    Q2M_PRIM_TRIANGLES = 0,
    Q2M_PRIM_TRISTRIP,
    Q2M_PRIM_LINES,
} q2m_prim_t;

typedef enum {
    Q2M_INDEX_U16 = 0,
    Q2M_INDEX_U32,
} q2m_index_type_t;

typedef enum {
    Q2M_DSS_DEFAULT = 0,
    Q2M_DSS_NO_WRITE,
    Q2M_DSS_NO_TEST,
    Q2M_DSS_NO_TEST_NO_WRITE,
    Q2M_DSS_SHADOW,
    Q2M_DSS_SHADOW_NO_WRITE,
} q2m_dss_t;

enum {
    Q2M_CULL_BACK  = 0,
    Q2M_CULL_NONE  = 1,
    Q2M_CULL_FRONT = 2,
};

enum {
    Q2M_DEPTH_RANGE_FULL     = 0,
    Q2M_DEPTH_RANGE_HACK     = 1,
    Q2M_DEPTH_RANGE_OUTLINES = 2,
};

enum {
    Q2M_CLEAR_COLOR   = 1u << 0,
    Q2M_CLEAR_DEPTH   = 1u << 1,
    Q2M_CLEAR_STENCIL = 1u << 2,
};

#define Q2M_RASTER_PACK(cull, ccw, lines, bias, drange) \
    ((uint8_t)(((cull) & 3u) | (((ccw) ? 1u : 0u) << 2) | (((lines) ? 1u : 0u) << 3) | \
               (((bias) ? 1u : 0u) << 4) | (((drange) & 3u) << 5)))

#define Q2M_RASTER_CULL(r)        ((r) & 3u)
#define Q2M_RASTER_CCW(r)         (((r) >> 2) & 1u)
#define Q2M_RASTER_LINES(r)       (((r) >> 3) & 1u)
#define Q2M_RASTER_DEPTH_BIAS(r)  (((r) >> 4) & 1u)
#define Q2M_RASTER_DEPTH_RANGE(r) (((r) >> 5) & 3u)

#define Q2M_STREAM_STATIC(slot)   (1u << (slot))
#define Q2M_INDEX_STATIC          (1u << 3)

typedef struct {
    uint8_t  op;
    uint8_t  prim;
    uint8_t  dss;
    uint8_t  raster;
    uint8_t  index_type;
    uint8_t  stream_flags;
    uint16_t pso_idx;

    uint32_t count;
    uint32_t uniform_off;

    union {
        struct {
            uint32_t stream_id[3];
            uint32_t stream_off[3];
            uint32_t index_id;
            uint32_t index_off;
            uint32_t tex[4];
        } draw;
        struct {
            int32_t  x, y, w, h;
            uint8_t  enable;
            uint8_t  pad_b[3];
            uint32_t pad[7];
        } rect;
        struct {
            float    rgba[4];
            uint32_t pad[8];
        } clear;
        struct {
            uint32_t slot;
            uint32_t pad[11];
        } query;
    } u;
} q2m_cmd_t;

_Static_assert(sizeof(q2m_cmd_t) == 64, "q2m_cmd_t must be 64 bytes");

typedef struct {
    uint32_t tex_id;
    uint16_t x, y, w, h;
    uint32_t row_bytes;
    uint32_t ring_off;
    uint32_t data_bytes;
    uint32_t after_cmd_index;
} q2m_upload_t;

typedef struct {
    q2m_target_t target;
    uint32_t     first_cmd;
    uint32_t     num_cmds;
    uint32_t     first_upload;
    uint32_t     num_uploads;
    bool         clear_color;
    bool         has_occlusion_queries;
    float        clear_rgba[4];
    uint32_t     blur_ring_off;
} q2m_segment_t;

typedef struct {
    int   count;
    float offsets[Q2M_MAX_BLUR_TAPS];
    float weights[Q2M_MAX_BLUR_TAPS];
} q2m_blur_table_t;

typedef struct {
    uint32_t joint_bytes;
    uint32_t num_weights;
} q2m_md5_draw_t;

static inline bool q2m_md5_weights_fit(size_t size, uint32_t offset, uint32_t count)
{
    return count && offset <= size && count <= (size - offset) / 16u;
}

static inline bool q2m_md5_jointnums_fit(size_t size, uint32_t offset, uint32_t count)
{
    return offset <= size && (count / 4u + (count % 4u != 0)) <= (size - offset) / 4u;
}

struct q2m_frame_s {
    const uint8_t       *ring;
    uint32_t             ring_used;
    uint32_t             ring_cap;
    uint32_t             ring_high_water;
    bool                 ring_overflow;

    const q2m_cmd_t     *cmds;
    const uint32_t      *cmd_vert_count;
    const uint32_t      *cmd_first_vert;
    const q2m_md5_draw_t *cmd_md5;
    uint32_t             num_cmds;
    bool                 has_occlusion_queries;

    const q2m_upload_t  *uploads;
    uint32_t             num_uploads;

    const q2m_segment_t *segments;
    uint32_t             num_segments;

    const q2m_pso_key_t *pso_keys;
    uint32_t             num_pso_keys;
};

typedef struct {
    bool           defined;
    q2m_tex_kind_t kind;
    int            w;
    int            h;
    bool           is_lightmap;
} q2m_tex_info_t;

typedef struct {
    bool           allocated;
    q2m_buf_kind_t kind;
    size_t         size;
    const uint8_t *data;
} q2m_buf_info_t;

typedef struct {
    bool (*query_tex)(void *ctx, uint32_t id, q2m_tex_info_t *out);
    bool (*query_buf)(void *ctx, uint32_t id, q2m_buf_info_t *out);
    void *ctx;
} q2m_res_query_t;

typedef struct {
    uint64_t invalid;
    uint64_t draws;
    uint64_t shadow_draws;
    uint64_t tris;
    uint64_t uploads;
    uint64_t lightmap_updates;
    uint64_t upload_after_use;
    uint64_t upload_after_use_lm;
    uint64_t upload_after_use_other;
    uint32_t bloom_passes;
    uint32_t warp_draws;
} q2m_validate_result_t;

static inline bool q2m_segment_has_draws(const q2m_cmd_t *cmds, const q2m_segment_t *seg)
{
    for (uint32_t i = 0; i < seg->num_cmds; i++) {
        uint8_t op = cmds[seg->first_cmd + i].op;
        if (op == Q2M_CMD_DRAW_INDEXED || op == Q2M_CMD_DRAW_ARRAYS || op == Q2M_CMD_CLEAR_QUAD)
            return true;
    }
    return false;
}

void q2m_cmd_init(uint8_t samples);
void q2m_cmd_shutdown(void);
void q2m_cmd_frame_begin(void);
const q2m_frame_t *q2m_cmd_frame_end(void);
bool q2m_cmd_in_frame(void);

void q2m_segment_begin(q2m_target_t target);
void q2m_cmd_set_viewport(int x, int y, int w, int h);
void q2m_cmd_set_scissor(bool enable, int left, int top, int right, int bottom);
void q2m_cmd_set_state(uint64_t state_bits);
void q2m_cmd_set_depth_range(uint8_t depth_range);
uint8_t q2m_cmd_get_depth_range(void);
void q2m_cmd_set_cull_override(int8_t cull_override);
void q2m_cmd_set_winding(bool ccw);
void q2m_cmd_set_fill_lines(bool lines);
void q2m_cmd_set_depth_bias(bool enable);
void q2m_cmd_set_stencil_shadow(bool enable);
void q2m_cmd_set_color_mask(bool enable);
void q2m_cmd_set_textures(uint32_t tex0, uint32_t tex1, uint32_t tex2, uint32_t cube);
void q2m_cmd_set_uniforms(const void *data, size_t size);
void q2m_blur_table_build(q2m_blur_table_t *out, float sigma);
void q2m_cmd_set_blur(const q2m_blur_table_t *table);
void q2m_cmd_set_layout(q2m_layout_t layout, q2m_vs_t vs);
void q2m_cmd_bind_stream_ring(int slot, const void *data, size_t bytes, uint32_t vert_count);
void q2m_cmd_bind_md5_joints(uint32_t ring_off, uint32_t bytes, uint32_t num_weights);
void q2m_cmd_bind_stream_static(int slot, uint32_t buf_id, uint32_t byte_off, uint32_t vert_count);
uint32_t q2m_cmd_copy_to_ring(const void *data, size_t bytes, size_t align);

void q2m_draw_arrays(q2m_prim_t prim, uint32_t first, uint32_t count);
void q2m_draw_indexed_ring(q2m_prim_t prim, q2m_index_type_t itype, const void *indices, uint32_t count);
void q2m_draw_indexed_static(q2m_prim_t prim, q2m_index_type_t itype, uint32_t buf_id, uint32_t byte_off, uint32_t count);
void q2m_clear_quad(bool color, bool depth, bool stencil, const float rgba[4]);
void q2m_occlusion_begin(uint32_t slot);
void q2m_occlusion_end(uint32_t slot);
bool q2m_cmd_record_upload(uint32_t tex_id, int x, int y, int w, int h, int row_bytes, const void *rgba);

void q2m_cmd_validate_frame(const q2m_frame_t *frame, const q2m_res_query_t *res, q2m_validate_result_t *out);
