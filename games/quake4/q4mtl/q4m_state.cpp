// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifdef OPENQ4_RENDERER_MTL_MODULE

#include "../../idlib/precompiled.h"

#include "../tr_local.h"
#include "q4m_state.h"

#include <cstring>

uint32_t q4m_dss_key_pack( q4m_dss_key_t key ) {
	uint32_t v = 0;
	v |= ( key.depthTest & 0x1u ) << 0;
	v |= ( key.depthWrite & 0x1u ) << 1;
	v |= ( key.depthFunc & 0x7u ) << 2;
	v |= ( key.stencilTest & 0x1u ) << 5;
	v |= ( key.stencilFunc & 0x7u ) << 6;
	v |= ( key.stencilFail & 0x7u ) << 9;
	v |= ( key.stencilDepthFail & 0x7u ) << 12;
	v |= ( key.stencilPass & 0x7u ) << 15;
	v |= ( key.twoSidedStencil & 0x1u ) << 18;
	v |= ( key.backStencilFail & 0x7u ) << 19;
	v |= ( key.backStencilDepthFail & 0x7u ) << 22;
	v |= ( key.backStencilPass & 0x7u ) << 25;
	return v;
}

q4m_dss_key_t q4m_dss_key_unpack( uint32_t v ) {
	q4m_dss_key_t key;
	std::memset( &key, 0, sizeof( key ) );
	key.depthTest            = ( v >> 0 ) & 0x1u;
	key.depthWrite           = ( v >> 1 ) & 0x1u;
	key.depthFunc            = ( v >> 2 ) & 0x7u;
	key.stencilTest          = ( v >> 5 ) & 0x1u;
	key.stencilFunc          = ( v >> 6 ) & 0x7u;
	key.stencilFail          = ( v >> 9 ) & 0x7u;
	key.stencilDepthFail     = ( v >> 12 ) & 0x7u;
	key.stencilPass          = ( v >> 15 ) & 0x7u;
	key.twoSidedStencil      = ( v >> 18 ) & 0x1u;
	key.backStencilFail      = ( v >> 19 ) & 0x7u;
	key.backStencilDepthFail = ( v >> 22 ) & 0x7u;
	key.backStencilPass      = ( v >> 25 ) & 0x7u;
	return key;
}

q4m_dss_key_t q4m_state_dss_2d( void ) {
	q4m_dss_key_t key;
	std::memset( &key, 0, sizeof( key ) );
	key.depthTest  = 0u;
	key.depthWrite = 0u;
	key.depthFunc  = Q4M_CMP_ALWAYS;
	return key;
}

q4m_dss_key_t q4m_state_dss_from_gls( int stateBits, bool depthTestEnable, bool stencilTestEnable ) {
	q4m_dss_key_t key;
	std::memset( &key, 0, sizeof( key ) );
	key.depthTest = depthTestEnable ? 1u : 0u;
	key.depthWrite = ( depthTestEnable && ( stateBits & GLS_DEPTHMASK ) == 0 ) ? 1u : 0u;
	if ( !depthTestEnable || ( stateBits & GLS_DEPTHFUNC_ALWAYS ) != 0 ) {
		key.depthFunc = Q4M_CMP_ALWAYS;
	} else if ( ( stateBits & GLS_DEPTHFUNC_EQUAL ) != 0 ) {
		key.depthFunc = Q4M_CMP_EQUAL;
	} else {
		key.depthFunc = Q4M_CMP_LESS_EQUAL;
	}
	key.stencilTest = stencilTestEnable ? 1u : 0u;
	key.stencilFunc = Q4M_CMP_ALWAYS;
	key.stencilFail = Q4M_STENCIL_KEEP;
	key.stencilDepthFail = Q4M_STENCIL_KEEP;
	key.stencilPass = Q4M_STENCIL_KEEP;
	return key;
}

q4m_blend_t q4m_state_blend_from_gls( int stateBits, bool premultipliedTarget ) {
	const int src = stateBits & GLS_SRCBLEND_BITS;
	const int dst = stateBits & GLS_DSTBLEND_BITS;
	if ( src == GLS_SRCBLEND_ONE && dst == GLS_DSTBLEND_ZERO ) {
		return Q4M_BLEND_OPAQUE;
	}
	if ( src == GLS_SRCBLEND_SRC_ALPHA && dst == GLS_DSTBLEND_ONE_MINUS_SRC_ALPHA ) {
		if ( ( stateBits & GLS_ALPHA_COVERAGE ) != 0 || premultipliedTarget ) {
			return Q4M_BLEND_ALPHA_COVERAGE;
		}
		return Q4M_BLEND_ALPHA;
	}
	if ( src == GLS_SRCBLEND_ONE && dst == GLS_DSTBLEND_ONE ) {
		return Q4M_BLEND_ADD;
	}
	if ( ( src == GLS_SRCBLEND_DST_COLOR && dst == GLS_DSTBLEND_ZERO )
			|| ( src == GLS_SRCBLEND_ZERO && dst == GLS_DSTBLEND_SRC_COLOR ) ) {
		return Q4M_BLEND_FILTER;
	}
	if ( src == GLS_SRCBLEND_DST_COLOR && dst == GLS_DSTBLEND_SRC_COLOR ) {
		return Q4M_BLEND_MUL2X;
	}
	if ( src == GLS_SRCBLEND_SRC_ALPHA && dst == GLS_DSTBLEND_ONE ) {
		return Q4M_BLEND_SRC_ALPHA_ADD;
	}
	if ( src == GLS_SRCBLEND_ONE && dst == GLS_DSTBLEND_ONE_MINUS_SRC_ALPHA ) {
		return Q4M_BLEND_PREMUL;
	}
	if ( src == GLS_SRCBLEND_ZERO && dst == GLS_DSTBLEND_SRC_ALPHA ) {
		return Q4M_BLEND_ZERO_SRC_ALPHA;
	}
	if ( src == GLS_SRCBLEND_ONE_MINUS_DST_COLOR && dst == GLS_DSTBLEND_ONE ) {
		return Q4M_BLEND_ONE_MINUS_DST_COLOR_ONE;
	}
	if ( src == GLS_SRCBLEND_DST_COLOR && dst == GLS_DSTBLEND_ONE ) {
		return Q4M_BLEND_DST_COLOR_ONE;
	}
	if ( src == GLS_SRCBLEND_ZERO && dst == GLS_DSTBLEND_ONE_MINUS_SRC_COLOR ) {
		return Q4M_BLEND_ZERO_ONE_MINUS_SRC_COLOR;
	}
	if ( src == GLS_SRCBLEND_DST_ALPHA && dst == GLS_DSTBLEND_ONE ) {
		return Q4M_BLEND_DST_ALPHA_ONE;
	}
	if ( src == GLS_SRCBLEND_DST_ALPHA && dst == GLS_DSTBLEND_ONE_MINUS_DST_ALPHA ) {
		return Q4M_BLEND_DST_ALPHA_INV_DST_ALPHA;
	}
	if ( src == GLS_SRCBLEND_ZERO && dst == GLS_DSTBLEND_ZERO ) {
		return Q4M_BLEND_ZERO_ZERO;
	}
	if ( src == GLS_SRCBLEND_SRC_COLOR && dst == GLS_DSTBLEND_ONE ) {
		return Q4M_BLEND_SRC_COLOR_ONE;
	}
	if ( src == GLS_SRCBLEND_DST_ALPHA && dst == GLS_DSTBLEND_DST_ALPHA ) {
		return Q4M_BLEND_DST_ALPHA_DST_ALPHA;
	}
	if ( src == GLS_SRCBLEND_ONE && dst == GLS_DSTBLEND_ONE_MINUS_SRC_COLOR ) {
		return Q4M_BLEND_ONE_INV_SRC_COLOR;
	}
	if ( src == GLS_SRCBLEND_DST_COLOR && dst == GLS_DSTBLEND_ONE_MINUS_SRC_ALPHA ) {
		return Q4M_BLEND_DST_COLOR_ONE_MINUS_SRC_ALPHA;
	}
	return Q4M_BLEND_UNKNOWN;
}

uint8_t q4m_state_color_mask_from_gls( int stateBits ) {
	uint8_t mask = 0;
	if ( ( stateBits & GLS_REDMASK ) == 0 ) {
		mask |= 0x1u;
	}
	if ( ( stateBits & GLS_GREENMASK ) == 0 ) {
		mask |= 0x2u;
	}
	if ( ( stateBits & GLS_BLUEMASK ) == 0 ) {
		mask |= 0x4u;
	}
	if ( ( stateBits & GLS_ALPHAMASK ) == 0 ) {
		mask |= 0x8u;
	}
	return mask;
}

q4m_compare_t q4m_state_compare_from_gl( unsigned int glFunc ) {
	switch ( glFunc ) {
		case 0x0200u:    return Q4M_CMP_NEVER;
		case GL_LESS:    return Q4M_CMP_LESS;
		case GL_EQUAL:   return Q4M_CMP_EQUAL;
		case 0x0203u:    return Q4M_CMP_LESS_EQUAL;
		case GL_GREATER: return Q4M_CMP_GREATER;
		case 0x0205u:    return Q4M_CMP_NOT_EQUAL;
		case 0x0206u:    return Q4M_CMP_GREATER_EQUAL;
		case GL_ALWAYS:
		default:         return Q4M_CMP_ALWAYS;
	}
}

q4m_stencil_op_t q4m_state_stencil_op_from_gl( unsigned int glOp ) {
	switch ( glOp ) {
		case 0x0000u: return Q4M_STENCIL_ZERO;
		case 0x1E01u: return Q4M_STENCIL_REPLACE;
		case GL_INCR: return Q4M_STENCIL_INCREMENT_CLAMP;
		case GL_DECR: return Q4M_STENCIL_DECREMENT_CLAMP;
		case 0x150Au: return Q4M_STENCIL_INVERT;
		case 0x8507u: return Q4M_STENCIL_INCREMENT_WRAP;
		case 0x8508u: return Q4M_STENCIL_DECREMENT_WRAP;
		case GL_KEEP:
		default:      return Q4M_STENCIL_KEEP;
	}
}

#endif /* OPENQ4_RENDERER_MTL_MODULE */
