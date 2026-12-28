// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#pragma once

#import <Metal/Metal.h>
#include "q4m_variants.h"

static MTLFunctionConstantValues *q4m_make_fcs( q4m_pso_key_t key ) {
	MTLFunctionConstantValues *fcs = [MTLFunctionConstantValues new];
	int  at  = (int)key.alphaTest;
	int  vc  = (int)key.vertexColor;
	int  tg  = (int)key.texgen;
	bool cb  = key.cube != 0u;
	bool amb = key.ambientLight != 0u;
	bool par = key.parallax != 0u;
	bool lo  = key.lowerOrigin != 0u;
	int  hz  = (int)key.haze;
	bool tgm = key.tileGamma != 0u;

	[fcs setConstantValue:&at  type:MTLDataTypeInt  atIndex:Q4M_FC_ALPHATEST];
	[fcs setConstantValue:&vc  type:MTLDataTypeInt  atIndex:Q4M_FC_VERTEXCOLOR];
	[fcs setConstantValue:&tg  type:MTLDataTypeInt  atIndex:Q4M_FC_TEXGEN];
	[fcs setConstantValue:&cb  type:MTLDataTypeBool atIndex:Q4M_FC_CUBE];
	[fcs setConstantValue:&amb type:MTLDataTypeBool atIndex:Q4M_FC_AMBIENTLIGHT];
	[fcs setConstantValue:&par type:MTLDataTypeBool atIndex:Q4M_FC_PARALLAX];
	[fcs setConstantValue:&lo  type:MTLDataTypeBool atIndex:Q4M_FC_LOWERORIGIN];
	[fcs setConstantValue:&hz  type:MTLDataTypeInt  atIndex:Q4M_FC_HAZE];
	[fcs setConstantValue:&tgm type:MTLDataTypeBool atIndex:Q4M_FC_TILEGAMMA];
	return fcs;
}

static id<MTLFunction> q4m_get_function( id<MTLLibrary> library,
		NSMutableDictionary<NSString *, id<MTLFunction>> *cache, const char *name,
		uint32_t fcMask, q4m_pso_key_t key, NSError **error ) {
	if ( !name || !library ) {
		return nil;
	}
	NSString *cacheKey = fcMask != 0u
		? [NSString stringWithFormat:@"%s:%u:%u:%u:%u:%u:%u:%u:%u:%u",
			name,
			(unsigned)key.alphaTest, (unsigned)key.vertexColor, (unsigned)key.texgen,
			(unsigned)key.cube, (unsigned)key.ambientLight, (unsigned)key.parallax,
			(unsigned)key.lowerOrigin, (unsigned)key.haze, (unsigned)key.tileGamma]
		: [NSString stringWithUTF8String:name];

	id<MTLFunction> cached = cache[ cacheKey ];
	if ( cached ) {
		return cached;
	}
	id<MTLFunction> fn = nil;
	if ( fcMask != 0u ) {
		MTLFunctionConstantValues *fcs = q4m_make_fcs( key );
		fn = [library newFunctionWithName:[NSString stringWithUTF8String:name]
		                               constantValues:fcs
		                                        error:error];
	} else {
		fn = [library newFunctionWithName:[NSString stringWithUTF8String:name]];
	}
	if ( fn ) {
		cache[ cacheKey ] = fn;
	}
	return fn;
}

static void q4m_set_attr( MTLVertexDescriptor *vd, NSUInteger idx, MTLVertexFormat fmt,
                          NSUInteger offset, NSUInteger buf ) {
	vd.attributes[ idx ].format = fmt;
	vd.attributes[ idx ].offset = offset;
	vd.attributes[ idx ].bufferIndex = buf;
}

static void q4m_set_layout( MTLVertexDescriptor *vd, NSUInteger buf, NSUInteger stride ) {
	vd.layouts[ buf ].stride = stride;
	vd.layouts[ buf ].stepFunction = MTLVertexStepFunctionPerVertex;
	vd.layouts[ buf ].stepRate = 1u;
}

static MTLVertexDescriptor *q4m_make_vertex_desc( q4m_layout_t layout ) {
	if ( layout == Q4M_LAYOUT_NONE ) {
		return nil;
	}
	MTLVertexDescriptor *vd = [MTLVertexDescriptor vertexDescriptor];
	switch ( layout ) {
		case Q4M_LAYOUT_DRAWVERT:
			q4m_set_attr( vd, Q4M_ATTR_POSITION, MTLVertexFormatFloat3, Q4M_DRAWVERT_OFF_XYZ, Q4M_VBUF_DRAWVERT );
			q4m_set_attr( vd, Q4M_ATTR_COLOR,    MTLVertexFormatUChar4Normalized, Q4M_DRAWVERT_OFF_COLOR, Q4M_VBUF_DRAWVERT );
			q4m_set_attr( vd, Q4M_ATTR_NORMAL,   MTLVertexFormatFloat3, Q4M_DRAWVERT_OFF_NORMAL, Q4M_VBUF_DRAWVERT );
			q4m_set_attr( vd, Q4M_ATTR_TANGENT0, MTLVertexFormatFloat3, Q4M_DRAWVERT_OFF_TANGENT0, Q4M_VBUF_DRAWVERT );
			q4m_set_attr( vd, Q4M_ATTR_TANGENT1, MTLVertexFormatFloat3, Q4M_DRAWVERT_OFF_TANGENT1, Q4M_VBUF_DRAWVERT );
			q4m_set_attr( vd, Q4M_ATTR_TEXCOORD, MTLVertexFormatFloat2, Q4M_DRAWVERT_OFF_ST, Q4M_VBUF_DRAWVERT );
			q4m_set_layout( vd, Q4M_VBUF_DRAWVERT, Q4M_DRAWVERT_STRIDE );
			break;
		case Q4M_LAYOUT_DRAWVERT_GUI_COLOR:
			q4m_set_attr( vd, Q4M_ATTR_POSITION, MTLVertexFormatFloat3, Q4M_DRAWVERT_OFF_XYZ, Q4M_VBUF_DRAWVERT );
			q4m_set_attr( vd, Q4M_ATTR_COLOR,    MTLVertexFormatUChar4Normalized, 0u, Q4M_VBUF_AUX );
			q4m_set_attr( vd, Q4M_ATTR_TEXCOORD, MTLVertexFormatFloat2, Q4M_DRAWVERT_OFF_ST, Q4M_VBUF_DRAWVERT );
			q4m_set_layout( vd, Q4M_VBUF_DRAWVERT, Q4M_DRAWVERT_STRIDE );
			q4m_set_layout( vd, Q4M_VBUF_AUX, 4u );
			break;
		case Q4M_LAYOUT_DRAWVERT_SKYDIR:
			q4m_set_attr( vd, Q4M_ATTR_POSITION, MTLVertexFormatFloat3, Q4M_DRAWVERT_OFF_XYZ, Q4M_VBUF_DRAWVERT );
			q4m_set_attr( vd, Q4M_ATTR_COLOR,    MTLVertexFormatUChar4Normalized, Q4M_DRAWVERT_OFF_COLOR, Q4M_VBUF_DRAWVERT );
			q4m_set_attr( vd, Q4M_ATTR_NORMAL,   MTLVertexFormatFloat3, 0u, Q4M_VBUF_AUX );
			q4m_set_attr( vd, Q4M_ATTR_TEXCOORD, MTLVertexFormatFloat2, Q4M_DRAWVERT_OFF_ST, Q4M_VBUF_DRAWVERT );
			q4m_set_layout( vd, Q4M_VBUF_DRAWVERT, Q4M_DRAWVERT_STRIDE );
			q4m_set_layout( vd, Q4M_VBUF_AUX, 12u );
			break;
		case Q4M_LAYOUT_SHADOW:
			q4m_set_attr( vd, Q4M_ATTR_POSITION, MTLVertexFormatFloat4, 0u, Q4M_VBUF_DRAWVERT );
			q4m_set_layout( vd, Q4M_VBUF_DRAWVERT, Q4M_SHADOWVERT_STRIDE );
			break;
		case Q4M_LAYOUT_DEBUG:
			q4m_set_attr( vd, Q4M_ATTR_POSITION, MTLVertexFormatFloat4, Q4M_DEBUGVERT_OFF_POS, Q4M_VBUF_DRAWVERT );
			q4m_set_attr( vd, Q4M_ATTR_COLOR,    MTLVertexFormatFloat4, Q4M_DEBUGVERT_OFF_COLOR, Q4M_VBUF_DRAWVERT );
			q4m_set_attr( vd, Q4M_ATTR_TEXCOORD, MTLVertexFormatFloat2, Q4M_DEBUGVERT_OFF_ST, Q4M_VBUF_DRAWVERT );
			q4m_set_layout( vd, Q4M_VBUF_DRAWVERT, Q4M_DEBUGVERT_STRIDE );
			break;
		default:
			return nil;
	}
	return vd;
}

static void q4m_configure_blend( MTLRenderPipelineColorAttachmentDescriptor *att, q4m_blend_t blend ) {
	MTLBlendFactor src, dst;
	switch ( blend ) {
		case Q4M_BLEND_ALPHA:
			src = MTLBlendFactorSourceAlpha;
			dst = MTLBlendFactorOneMinusSourceAlpha;
			break;
		case Q4M_BLEND_ADD:
			src = MTLBlendFactorOne;
			dst = MTLBlendFactorOne;
			break;
		case Q4M_BLEND_FILTER:
			src = MTLBlendFactorDestinationColor;
			dst = MTLBlendFactorZero;
			break;
		case Q4M_BLEND_MUL2X:
			src = MTLBlendFactorDestinationColor;
			dst = MTLBlendFactorSourceColor;
			break;
		case Q4M_BLEND_SRC_ALPHA_ADD:
			src = MTLBlendFactorSourceAlpha;
			dst = MTLBlendFactorOne;
			break;
		case Q4M_BLEND_PREMUL:
			src = MTLBlendFactorOne;
			dst = MTLBlendFactorOneMinusSourceAlpha;
			break;
		case Q4M_BLEND_ZERO_SRC_ALPHA:
			src = MTLBlendFactorZero;
			dst = MTLBlendFactorSourceAlpha;
			break;
		case Q4M_BLEND_ALPHA_COVERAGE:
			src = MTLBlendFactorSourceAlpha;
			dst = MTLBlendFactorOneMinusSourceAlpha;
			break;
		case Q4M_BLEND_ONE_MINUS_DST_COLOR_ONE:
			src = MTLBlendFactorOneMinusDestinationColor;
			dst = MTLBlendFactorOne;
			break;
		case Q4M_BLEND_DST_COLOR_ONE:
			src = MTLBlendFactorDestinationColor;
			dst = MTLBlendFactorOne;
			break;
		case Q4M_BLEND_ZERO_ONE_MINUS_SRC_COLOR:
			src = MTLBlendFactorZero;
			dst = MTLBlendFactorOneMinusSourceColor;
			break;
		case Q4M_BLEND_DST_ALPHA_ONE:
			src = MTLBlendFactorDestinationAlpha;
			dst = MTLBlendFactorOne;
			break;
		case Q4M_BLEND_DST_ALPHA_INV_DST_ALPHA:
			src = MTLBlendFactorDestinationAlpha;
			dst = MTLBlendFactorOneMinusDestinationAlpha;
			break;
		case Q4M_BLEND_ZERO_ZERO:
			src = MTLBlendFactorZero;
			dst = MTLBlendFactorZero;
			break;
		case Q4M_BLEND_SRC_COLOR_ONE:
			src = MTLBlendFactorSourceColor;
			dst = MTLBlendFactorOne;
			break;
		case Q4M_BLEND_DST_ALPHA_DST_ALPHA:
			src = MTLBlendFactorDestinationAlpha;
			dst = MTLBlendFactorDestinationAlpha;
			break;
		case Q4M_BLEND_ONE_INV_SRC_COLOR:
			src = MTLBlendFactorOne;
			dst = MTLBlendFactorOneMinusSourceColor;
			break;
		case Q4M_BLEND_DST_COLOR_ONE_MINUS_SRC_ALPHA:
			src = MTLBlendFactorDestinationColor;
			dst = MTLBlendFactorOneMinusSourceAlpha;
			break;
		default:
			att.blendingEnabled = NO;
			return;
	}
	att.blendingEnabled = YES;
	att.sourceRGBBlendFactor = src;
	att.destinationRGBBlendFactor = dst;
	att.sourceAlphaBlendFactor = blend == Q4M_BLEND_ALPHA_COVERAGE ? MTLBlendFactorOne : src;
	att.destinationAlphaBlendFactor = dst;
}

static MTLRenderPipelineDescriptor *q4m_pipeline_descriptor( q4m_pso_key_t key,
		id<MTLFunction> vs, id<MTLFunction> fs ) {
	MTLRenderPipelineDescriptor *desc = [MTLRenderPipelineDescriptor new];
	desc.vertexFunction = vs;
	desc.fragmentFunction = fs;
	desc.vertexDescriptor = q4m_make_vertex_desc( (q4m_layout_t)key.layout );
	desc.rasterSampleCount = key.samples ? key.samples : 1u;

	MTLPixelFormat colorFmt = MTLPixelFormatBGRA8Unorm;
	if ( key.colorFormat == Q4M_COLOR_FMT_RGBA16F ) {
		colorFmt = MTLPixelFormatRGBA16Float;
	} else if ( key.colorFormat == Q4M_COLOR_FMT_RGBA8 ) {
		colorFmt = MTLPixelFormatRGBA8Unorm;
	}
	desc.colorAttachments[ 0 ].pixelFormat = colorFmt;

	MTLColorWriteMask wmask = MTLColorWriteMaskNone;
	if ( key.colorMask & 0x1u ) wmask |= MTLColorWriteMaskRed;
	if ( key.colorMask & 0x2u ) wmask |= MTLColorWriteMaskGreen;
	if ( key.colorMask & 0x4u ) wmask |= MTLColorWriteMaskBlue;
	if ( key.colorMask & 0x8u ) wmask |= MTLColorWriteMaskAlpha;
	desc.colorAttachments[ 0 ].writeMask = wmask;
	q4m_configure_blend( desc.colorAttachments[ 0 ], (q4m_blend_t)key.blend );

	if ( key.depthFormat == Q4M_DEPTH_FMT_D32S8 ) {
		desc.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float_Stencil8;
		desc.stencilAttachmentPixelFormat = MTLPixelFormatDepth32Float_Stencil8;
	}
	return desc;
}
