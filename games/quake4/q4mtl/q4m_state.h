// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifndef __Q4M_STATE_H__
#define __Q4M_STATE_H__

#include <stdbool.h>
#include <stdint.h>

#include "q4m_variants.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
	Q4M_CMP_NEVER         = 0,
	Q4M_CMP_LESS          = 1,
	Q4M_CMP_EQUAL         = 2,
	Q4M_CMP_LESS_EQUAL    = 3,
	Q4M_CMP_GREATER       = 4,
	Q4M_CMP_NOT_EQUAL     = 5,
	Q4M_CMP_GREATER_EQUAL = 6,
	Q4M_CMP_ALWAYS        = 7
} q4m_compare_t;

typedef enum {
	Q4M_STENCIL_KEEP           = 0,
	Q4M_STENCIL_ZERO           = 1,
	Q4M_STENCIL_REPLACE        = 2,
	Q4M_STENCIL_INCREMENT_CLAMP = 3,
	Q4M_STENCIL_DECREMENT_CLAMP = 4,
	Q4M_STENCIL_INVERT         = 5,
	Q4M_STENCIL_INCREMENT_WRAP = 6,
	Q4M_STENCIL_DECREMENT_WRAP = 7
} q4m_stencil_op_t;

typedef enum {
	Q4M_CULL_NONE  = 0,
	Q4M_CULL_BACK  = 1,
	Q4M_CULL_FRONT = 2
} q4m_cull_t;

typedef struct {
	uint32_t depthTest            : 1;
	uint32_t depthWrite           : 1;
	uint32_t depthFunc            : 3;
	uint32_t stencilTest          : 1;
	uint32_t stencilFunc          : 3;
	uint32_t stencilFail          : 3;
	uint32_t stencilDepthFail     : 3;
	uint32_t stencilPass          : 3;
	uint32_t twoSidedStencil      : 1;
	uint32_t backStencilFail      : 3;
	uint32_t backStencilDepthFail : 3;
	uint32_t backStencilPass      : 3;
	uint32_t reserved             : 4;
} q4m_dss_key_t;

Q4M_STATIC_ASSERT(sizeof(q4m_dss_key_t) == 4u, "q4m_dss_key_t must be 4 bytes");

#define Q4M_RASTER_PACK_EX(cull, ccw, polyline, depthbias, depthclamp) \
	((uint8_t)(((cull) & 3u) | (((ccw) ? 1u : 0u) << 2) | \
	           (((polyline) ? 1u : 0u) << 3) | (((depthbias) ? 1u : 0u) << 4) | \
	           (((depthclamp) ? 1u : 0u) << 5)))

#define Q4M_RASTER_PACK(cull, ccw, polyline, depthbias) \
	Q4M_RASTER_PACK_EX(cull, ccw, polyline, depthbias, false)

#define Q4M_RASTER_CULL(r)        ((q4m_cull_t)((r) & 3u))
#define Q4M_RASTER_CCW(r)         ((((r) >> 2) & 1u) != 0u)
#define Q4M_RASTER_POLYLINE(r)    ((((r) >> 3) & 1u) != 0u)
#define Q4M_RASTER_DEPTH_BIAS(r)  ((((r) >> 4) & 1u) != 0u)
#define Q4M_RASTER_DEPTH_CLAMP(r) ((((r) >> 5) & 1u) != 0u)

uint32_t      q4m_dss_key_pack( q4m_dss_key_t key );
q4m_dss_key_t q4m_dss_key_unpack( uint32_t packed );
q4m_dss_key_t q4m_state_dss_2d( void );
q4m_dss_key_t q4m_state_dss_from_gls( int stateBits, bool depthTestEnable, bool stencilTestEnable );

q4m_blend_t   q4m_state_blend_from_gls( int stateBits, bool premultipliedTarget );
uint8_t       q4m_state_color_mask_from_gls( int stateBits );
q4m_compare_t q4m_state_compare_from_gl( unsigned int glFunc );
q4m_stencil_op_t q4m_state_stencil_op_from_gl( unsigned int glOp );

#ifdef __cplusplus
}
#endif

#endif /* !__Q4M_STATE_H__ */
