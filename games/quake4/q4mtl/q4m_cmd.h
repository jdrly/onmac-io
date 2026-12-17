// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifndef __Q4M_CMD_H__
#define __Q4M_CMD_H__

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "q4m_abi.h"
#include "q4m_state.h"
#include "q4m_variants.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
	Q4M_CMD_NOP          = 0,
	Q4M_CMD_VIEWPORT     = 1,
	Q4M_CMD_SCISSOR      = 2,
	Q4M_CMD_DRAW_INDEXED = 3,
	Q4M_CMD_DRAW_ARRAYS  = 4,
	Q4M_CMD_COPY_RENDER  = 5,
	Q4M_CMD_UPLOAD_TEX   = 6,
	Q4M_CMD_DEPTH_BIAS   = 7
} q4m_cmd_op_t;

typedef enum {
	Q4M_PASS_2D            = 0,
	Q4M_PASS_DEPTH         = 1,
	Q4M_PASS_STENCIL_CLEAR = 2,
	Q4M_PASS_SHADOW_VOL    = 3,
	Q4M_PASS_INTERACTION   = 4,
	Q4M_PASS_AMBIENT       = 5,
	Q4M_PASS_DEBUG         = 6,
	Q4M_PASS_FOG           = 7,
	Q4M_PASS_BLENDLIGHT    = 8,
	Q4M_PASS_SOFT_PARTICLE = 9,
	Q4M_PASS_MATERIAL      = 10,
	Q4M_PASS_POST_SCALE    = 11,
	Q4M_PASS_PLAYER_VIS    = 12
} q4m_pass_kind_t;

typedef enum {
	Q4M_PRIM_TRIANGLES = 0,
	Q4M_PRIM_TRISTRIP  = 1,
	Q4M_PRIM_LINES     = 2,
	Q4M_PRIM_LINESTRIP = 3,
	Q4M_PRIM_POINTS    = 4
} q4m_prim_t;

enum {
	Q4M_DRAW_FLAG_INDEX_U32       = 1u << 0,
	Q4M_DRAW_FLAG_HAS_AUX         = 1u << 1,
	Q4M_DRAW_FLAG_VB_STATIC       = 1u << 2,
	Q4M_DRAW_FLAG_IB_STATIC       = 1u << 3,
	Q4M_DRAW_FLAG_UBO_INTERACTION = 1u << 4,
	Q4M_DRAW_FLAG_UBO_STAGE       = 1u << 5
};

enum {
	Q4M_CLEAR_COLOR   = 1u << 0,
	Q4M_CLEAR_DEPTH   = 1u << 1,
	Q4M_CLEAR_STENCIL = 1u << 2
};

enum {
	Q4M_VIEW_FLAG_SUBVIEW       = 1u << 0,
	Q4M_VIEW_FLAG_COPY_RENDER   = 1u << 1,
	Q4M_VIEW_FLAG_CURRENT_DEPTH = 1u << 2,
	Q4M_VIEW_FLAG_SOFT_PARTICLE = 1u << 3,
	Q4M_VIEW_FLAG_ENCODER_SPLIT = 1u << 4,
	Q4M_VIEW_FLAG_PORTAL_SKY    = 1u << 5
};

#define Q4M_MAX_COLOR_ATTACHMENTS 5u
#define Q4M_MAX_SEG_COPIES        2u
#define Q4M_OFFSET_NONE 0xffffffffu

typedef struct {
	uint8_t  op;
	uint8_t  prim;
	uint8_t  raster;
	uint8_t  flags;
	uint32_t dss_key;
	uint64_t pso_key;

	union {
		struct {
			uint32_t vb_offset;
			uint32_t aux_offset;
			uint32_t ib_offset;
			uint32_t count;
			uint32_t ubo_draw_offset;
			uint32_t ubo_stage_offset;
			uint16_t tex[6];
			uint16_t stencil_ref;
			uint16_t light_id;
			uint32_t first_vertex;
			uint32_t pass_tag;
		} draw;
		struct {
			float    x;
			float    y;
			float    w;
			float    h;
			float    min_z;
			float    max_z;
			uint32_t pad[6];
		} viewport;
		struct {
			int32_t  x;
			int32_t  y;
			int32_t  w;
			int32_t  h;
			uint32_t pad[8];
		} scissor;
		struct {
			float    depth_bias;
			float    slope_scale;
			float    clamp;
			uint32_t pad[9];
		} depth_bias;
		struct {
			uint32_t dst_handle;
			int32_t  src_x;
			int32_t  src_y;
			int32_t  width;
			int32_t  height;
			uint32_t pad[7];
		} copy;
		struct {
			uint32_t seg_index;
			uint32_t image_handle;
			uint32_t staging_offset;
			uint32_t bytes_per_row;
			uint32_t bytes_per_image;
			uint32_t x;
			uint32_t y;
			uint32_t z;
			uint32_t copy_width;
			uint32_t copy_height;
			uint32_t mip_level;
			uint32_t total_bytes;
		} upload;
		uint32_t raw[12];
	} u;
} q4m_cmd_t;

Q4M_STATIC_ASSERT(sizeof(q4m_cmd_t) == 64u, "q4m_cmd_t must be 64 bytes");

typedef struct {
	uint8_t  is_depth;
	uint8_t  pad[3];
	uint32_t dst_handle;
	int32_t  src_x;
	int32_t  src_y;
	int32_t  dst_x;
	int32_t  dst_y;
	int32_t  width;
	int32_t  height;
	int32_t  cube_face;
} q4m_seg_copy_t;

typedef struct {
	uint32_t cmd_first;
	uint32_t cmd_count;
	uint32_t scene_handle;
	uint32_t resolve_color;
	uint32_t resolve_depth;
	uint32_t color_handle;
	uint32_t color_handles[Q4M_MAX_COLOR_ATTACHMENTS];
	uint32_t depth_handle;
	uint32_t width;
	uint32_t height;
	uint8_t  color_count;
	int8_t   cube_face;
	uint8_t  color_format;
	uint8_t  has_depth;
	uint8_t  samples;
	uint8_t  premultiplied;
	uint8_t  clear_mask;
	uint8_t  has_draws;
	uint8_t  copy_count;
	uint8_t  depth_persistent;
	uint8_t  view_flags;
	uint8_t  final_resolve;
	uint16_t view_id;
	uint16_t pad1;
	float    clear_rgba[4];
	float    clear_depth;
	uint32_t clear_stencil;
	q4m_seg_copy_t copies[Q4M_MAX_SEG_COPIES];
} q4m_segment_t;

struct q4m_cmd_list_s {
	q4m_cmd_t     *cmds;
	uint32_t       cmd_count;
	uint32_t       cmd_cap;

	q4m_cmd_t     *uploads;
	uint32_t       upload_count;
	uint32_t       upload_cap;

	q4m_segment_t *segments;
	uint32_t       seg_count;
	uint32_t       seg_cap;

	int            frame_count;
	bool           frame_open;
	bool           buffer_set;
	bool           swap_seen;
	uint64_t       validation_errors;
	uint64_t       draws_2d;
	uint64_t       draws_depth;
	uint64_t       draws_shadow;
	uint64_t       draws_interaction;
	uint64_t       draws_ambient;
	uint64_t       draws_debug;
	uint64_t       draws_fog;
	uint64_t       draws_blendlight;
	uint64_t       draws_soft_particle;
	uint64_t       draws_material;
	uint64_t       draws_post_scale;
	uint64_t       draws_player_vis;
	uint64_t       unknown_blends;
	uint64_t       copies_color;
	uint64_t       copies_depth;
	uint64_t       subviews;
	uint64_t       depth_persistent_views;
	uint64_t       depth_memoryless_views;
	uint64_t       static_geo_hits;
	uint64_t       static_geo_misses;
	uint64_t       views_2d;
	uint64_t       views_3d;
	uint64_t       surfs_seen;
	uint64_t       hoisted_uploads;
	uint64_t       segment_splits;
	bool           color_map_apply;
	float          color_map_brightness;
	float          color_map_gamma;
	float          color_map_overbright;
};

#ifdef __cplusplus
}
#endif

#endif /* !__Q4M_CMD_H__ */
