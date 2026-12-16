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

#include "q2m_variants.h"

typedef struct q2m_frame_s q2m_frame_t;

typedef enum {
    Q2M_TEX_STATIC = 0,
    Q2M_TEX_DYNAMIC,
    Q2M_TEX_CUBE,
    Q2M_TEX_TARGET,
} q2m_tex_kind_t;

typedef enum {
    Q2M_POST_SCENE = 0,
    Q2M_POST_BLOOM,
    Q2M_POST_BLUR_0,
    Q2M_POST_BLUR_1,
} q2m_post_tex_t;

typedef enum {
    Q2M_BUF_STATIC_VERTEX = 0,
    Q2M_BUF_STATIC_INDEX,
} q2m_buf_kind_t;

typedef enum {
    Q2M_FILTER_NEAREST = 0,
    Q2M_FILTER_LINEAR,
} q2m_filter_t;

typedef enum {
    Q2M_MIP_NONE = 0,
    Q2M_MIP_NEAREST,
    Q2M_MIP_LINEAR,
} q2m_mip_t;

typedef enum {
    Q2M_WRAP_CLAMP = 0,
    Q2M_WRAP_REPEAT,
} q2m_wrap_t;

typedef struct {
    uint8_t min_filter;
    uint8_t mag_filter;
    uint8_t mip_filter;
    uint8_t wrap;
    uint8_t max_aniso;
    uint8_t max_level;
    int8_t  lod_bias_q4;
    uint8_t pad;
} q2m_sampler_t;

#define Q2M_SAMPLER_LINEAR_CLAMP_NOMIP \
    ((q2m_sampler_t){ Q2M_FILTER_LINEAR, Q2M_FILTER_LINEAR, Q2M_MIP_NONE, Q2M_WRAP_CLAMP, 1, 0, 0, 0 })
#define Q2M_SAMPLER_NEAREST_CLAMP_NOMIP \
    ((q2m_sampler_t){ Q2M_FILTER_NEAREST, Q2M_FILTER_NEAREST, Q2M_MIP_NONE, Q2M_WRAP_CLAMP, 1, 0, 0, 0 })

typedef void (*q2m_log_fn_t)(bool is_error, const char *msg);
void q2m_set_log_fn(q2m_log_fn_t fn);
void q2m_logf(bool is_error, const char *fmt, ...) __attribute__((format(printf, 2, 3)));

bool     q2m_device_init(void *ca_metal_layer, int width, int height, int samples);
void     q2m_device_shutdown(void);
void     q2m_device_resize(int width, int height);
int      q2m_device_samples(void);
void     q2m_frame_begin(void);
uint64_t q2m_frame_submit(const q2m_frame_t *frame);
bool     q2m_frame_done(uint64_t serial);
void     q2m_set_swap_interval(int interval);
void     q2m_set_gamma_lut(const uint8_t lut[256]);
void     q2m_set_world_info(bool world_vbo, int lightmap_pages);

uint32_t q2m_tex_alloc(void);
void     q2m_tex_mark_lightmap(uint32_t id);
void     q2m_tex_define(uint32_t id, q2m_tex_kind_t kind, int w, int h, int levels, q2m_sampler_t sampler);
void     q2m_tex_upload_level(uint32_t id, int level, const void *rgba, int w, int h);
void     q2m_tex_update(uint32_t id, int x, int y, int w, int h, int row_bytes, const void *rgba);
void     q2m_tex_upload(uint32_t id, q2m_tex_kind_t kind, int w, int h, const void *rgba);
void     q2m_tex_cube_define(uint32_t id, int size, const void *faces[6], q2m_sampler_t sampler);
void     q2m_tex_set_sampler(uint32_t id, q2m_sampler_t sampler);
void     q2m_tex_free(uint32_t id);

uint32_t q2m_buffer_create(q2m_buf_kind_t kind, size_t size, const void *init);
void     q2m_buffer_write(uint32_t id, size_t off, const void *data, size_t len);
void     q2m_buffer_free(uint32_t id);
int      q2m_read_pixels(int x, int y, int w, int h, int bpp, bool bottom_up, void *out);

bool     q2m_post_targets(int w, int h, bool bloom);
void     q2m_tex_bind_post(uint32_t tex_id, q2m_post_tex_t slot, q2m_sampler_t sampler);

void     q2m_pso_precreate(const q2m_variant_cfg_t *cfg, bool async);
void     q2m_pso_wait_async(void);

bool     q2m_query_result(uint32_t slot, bool *visible);

bool     q2m_take_error(const char *func);
void     q2m_stats_line(char *buf, size_t size);
