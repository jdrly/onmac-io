// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifdef OPENQ4_RENDERER_MTL_MODULE

#include "q4m_metal.h"

bool q4m_post_upscale( Q4MRuntime *m, id<MTLCommandBuffer> cb, uint32_t handle, id<MTLTexture> output ) {
	id<MTLTexture> input = q4m_texture_get_attachment( m, handle );
	if ( !input || !output || input.sampleCount != 1 || input.width > output.width || input.height > output.height ) {
		return false;
	}
	m->sceneScale = (int)( ( 100 * input.width + output.width / 2 ) / output.width );
	id<MTLFXSpatialScaler> scaler = nil;
	for ( id<MTLFXSpatialScaler> candidate : m->spatialScalers ) {
		if ( candidate && candidate.inputWidth == input.width && candidate.inputHeight == input.height
				&& candidate.outputWidth == output.width && candidate.outputHeight == output.height
				&& candidate.colorTextureFormat == input.pixelFormat && candidate.outputTextureFormat == output.pixelFormat ) {
			scaler = candidate;
			break;
		}
	}
	if ( !scaler ) {
		if ( ![MTLFXSpatialScalerDescriptor supportsDevice:m->device] ) return false;
		MTLFXSpatialScalerDescriptor *desc = [MTLFXSpatialScalerDescriptor new];
		desc.inputWidth = input.width;
		desc.inputHeight = input.height;
		desc.outputWidth = output.width;
		desc.outputHeight = output.height;
		desc.colorTextureFormat = input.pixelFormat;
		desc.outputTextureFormat = output.pixelFormat;
		desc.colorProcessingMode = MTLFXSpatialScalerColorProcessingModePerceptual;
		scaler = [desc newSpatialScalerWithDevice:m->device];
		if ( !scaler ) return false;
		q4m_device_retire_object( m, m->spatialScalers[ m->nextScaler ] );
		m->spatialScalers[ m->nextScaler ] = scaler;
		m->nextScaler = ( m->nextScaler + 1 ) % Q4M_SCALE_SLOTS;
		m->statsScalerNew++;
	}
	if ( ( input.usage & scaler.colorTextureUsage ) != scaler.colorTextureUsage
			|| ( output.usage & scaler.outputTextureUsage ) != scaler.outputTextureUsage ) return false;
	scaler.colorTexture = input;
	scaler.outputTexture = output;
	[scaler encodeToCommandBuffer:cb];
	scaler.colorTexture = nil;
	scaler.outputTexture = nil;
	m->statsMetalFX++;
	return true;
}

void q4m_post_init( Q4MRuntime *m ) {
	if ( !m || !m->device ) {
		return;
	}
	@autoreleasepool {
		m->sceneTargets = [NSMutableDictionary new];
		m->sceneKeys = [NSMutableArray new];
		q4m_sampler_desc_t lin;
		memset( &lin, 0, sizeof( lin ) );
		lin.min_linear = 1u;
		lin.mag_linear = 1u;
		lin.mip_mode = Q4M_MIP_NONE;
		lin.address_mode = Q4M_ADDR_CLAMP;
		lin.max_anisotropy = 1u;
		m->postSamplerLinear = q4m_texture_get_sampler( m, &lin );

		q4m_sampler_desc_t nearSmp;
		memset( &nearSmp, 0, sizeof( nearSmp ) );
		nearSmp.min_linear = 0u;
		nearSmp.mag_linear = 0u;
		nearSmp.mip_mode = Q4M_MIP_NONE;
		nearSmp.address_mode = Q4M_ADDR_CLAMP;
		nearSmp.max_anisotropy = 1u;
		m->postSamplerNearest = q4m_texture_get_sampler( m, &nearSmp );

		for ( uint32_t i = 0u; i < Q4M_FRAME_SLOTS; ++i ) {
			m->presentTex[ i ] = nil;
		}
		m->inplaceGammaDraws = 0u;
		m->fallbackGammaDraws = 0u;
	}
}

void q4m_post_resize( Q4MRuntime *m ) {
	if ( !m ) {
		return;
	}
	for ( auto &scaler : m->spatialScalers ) scaler = nil;
	m->nextScaler = 0;
	[m->sceneTargets removeAllObjects];
	[m->sceneKeys removeAllObjects];
	m->poolGeneration++;
	for ( uint32_t i = 0u; i < Q4M_FRAME_SLOTS; ++i ) {
		m->presentTex[ i ] = nil;
	}
}

void q4m_post_shutdown( Q4MRuntime *m ) {
	if ( !m ) {
		return;
	}
	q4m_post_resize( m );
	m->postSamplerLinear = nil;
	m->postSamplerNearest = nil;
}

bool q4m_post_color_mapping_needed( const q4m_cmd_list_t *list ) {
	if ( list == NULL || !list->color_map_apply ) {
		return false;
	}
	const float b = list->color_map_brightness;
	const float g = list->color_map_gamma;
	const float ob = list->color_map_overbright > 0.0f ? list->color_map_overbright : 1.0f;
	return fabsf( b - 1.0f ) > 0.0001f
		|| fabsf( g - 1.0f ) > 0.0001f
		|| fabsf( ob - 1.0f ) > 0.0001f;
}

bool q4m_post_can_use_inplace_gamma( Q4MRuntime *m, const q4m_cmd_list_t *list, uint32_t segIdx ) {
	if ( !m || list == NULL || list->seg_count == 0u || segIdx >= list->seg_count ) {
		return false;
	}
	if ( !Q4M_InplaceGammaEnabled() || !q4m_post_color_mapping_needed( list ) ) {
		return false;
	}
	const q4m_segment_t &seg = list->segments[ segIdx ];
	if ( seg.color_handle != 0u || seg.depth_handle != 0u || seg.copy_count != 0u ) {
		return false;
	}
	if ( seg.samples > 1u || seg.color_format != Q4M_COLOR_FMT_BGRA8 ) {
		return false;
	}
	return true;
}

bool q4m_post_encode_inplace_tile_gamma( Q4MRuntime *m, id<MTLRenderCommandEncoder> enc,
                                         const q4m_cmd_list_t *list, uint32_t rtW, uint32_t rtH,
                                         bool hasDepth ) {
	if ( !m || !enc || list == NULL || rtW == 0u || rtH == 0u ) {
		return false;
	}
	q4m_pso_key_t key;
	memset( &key, 0, sizeof( key ) );
	key.vs          = Q4M_VS_FULLSCREEN;
	key.fs          = Q4M_FS_COLORMAP_TILE;
	key.layout      = Q4M_LAYOUT_NONE;
	key.tileGamma   = 1u;
	key.blend       = Q4M_BLEND_OPAQUE;
	key.colorMask   = 0xFu;
	key.colorFormat = Q4M_COLOR_FMT_BGRA8;
	key.depthFormat = hasDepth ? Q4M_DEPTH_FMT_D32S8 : Q4M_DEPTH_FMT_NONE;
	key.samples     = 1u;

	q4m_keylog_record( key );
	id<MTLRenderPipelineState> pso = q4m_pipeline_get_pso( m, key );
	if ( !pso ) {
		return false;
	}

	MTLViewport vp = { 0.0, 0.0, (double)rtW, (double)rtH, 0.0, 1.0 };
	MTLScissorRect sc = { 0u, 0u, rtW, rtH };
	[enc setViewport:vp];
	[enc setScissorRect:sc];
	[enc setCullMode:MTLCullModeNone];
	[enc setTriangleFillMode:MTLTriangleFillModeFill];
	[enc setDepthBias:0.0f slopeScale:0.0f clamp:0.0f];
	if ( hasDepth ) {
		id<MTLDepthStencilState> dss = q4m_pipeline_get_dss( m, q4m_dss_key_pack( q4m_state_dss_2d() ) );
		if ( dss ) {
			[enc setDepthStencilState:dss];
		}
	}

	Q4MDraw drawData;
	memset( &drawData, 0, sizeof( drawData ) );
	drawData.a.x = list->color_map_brightness;
	drawData.a.y = list->color_map_gamma > 0.001f ? list->color_map_gamma : 1.0f;
	drawData.a.z = list->color_map_overbright > 0.0f ? list->color_map_overbright : 1.0f;

	[enc setRenderPipelineState:pso];
	[enc setFragmentBytes:&drawData length:sizeof( Q4MDraw ) atIndex:Q4M_BUF_DRAW];
	[enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0u vertexCount:3u];
	m->drawCalls++;
	m->statsDraws++;
	m->inplaceGammaDraws++;
	return true;
}

id<MTLTexture> q4m_post_encode_fallback_gamma( Q4MRuntime *m, id<MTLCommandBuffer> cb,
                                               const q4m_cmd_list_t *list, uint32_t slot,
                                               id<MTLTexture> srcTex ) {
	if ( !m || !m->device || !cb || list == NULL || !srcTex || slot >= Q4M_FRAME_SLOTS ) {
		return srcTex;
	}
	const NSUInteger w = srcTex.width;
	const NSUInteger h = srcTex.height;
	if ( w == 0u || h == 0u ) {
		return srcTex;
	}

	id<MTLTexture> dst = m->presentTex[ slot ];
	if ( !dst || dst.width != w || dst.height != h ) {
		MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
		                                                                                width:w
		                                                                               height:h
		                                                                            mipmapped:NO];
		desc.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
		desc.storageMode = MTLStorageModePrivate;
		dst = [m->device newTextureWithDescriptor:desc];
		if ( !dst ) {
			return srcTex;
		}
		dst.label = [NSString stringWithFormat:@"q4m.present[%u]", slot];
		m->presentTex[ slot ] = dst;
	}

	q4m_pso_key_t key;
	memset( &key, 0, sizeof( key ) );
	key.vs          = Q4M_VS_FULLSCREEN;
	key.fs          = Q4M_FS_COLORMAP;
	key.layout      = Q4M_LAYOUT_NONE;
	key.lowerOrigin = 0u;
	key.blend       = Q4M_BLEND_OPAQUE;
	key.colorMask   = 0xFu;
	key.colorFormat = Q4M_COLOR_FMT_BGRA8;
	key.depthFormat = Q4M_DEPTH_FMT_NONE;
	key.samples     = 1u;

	q4m_keylog_record( key );
	id<MTLRenderPipelineState> pso = q4m_pipeline_get_pso( m, key );
	if ( !pso ) {
		return srcTex;
	}

	MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
	rpd.colorAttachments[ 0 ].texture = dst;
	rpd.colorAttachments[ 0 ].loadAction = MTLLoadActionDontCare;
	rpd.colorAttachments[ 0 ].storeAction = MTLStoreActionStore;

	id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
	if ( !enc ) {
		return srcTex;
	}
	enc.label = @"q4m.post.colormap";

	MTLViewport vp = { 0.0, 0.0, (double)w, (double)h, 0.0, 1.0 };
	MTLScissorRect sc = { 0u, 0u, w, h };
	[enc setViewport:vp];
	[enc setScissorRect:sc];
	[enc setCullMode:MTLCullModeNone];
	[enc setTriangleFillMode:MTLTriangleFillModeFill];

	Q4MDraw drawData;
	memset( &drawData, 0, sizeof( drawData ) );
	drawData.a.x = list->color_map_brightness;
	drawData.a.y = list->color_map_gamma > 0.001f ? list->color_map_gamma : 1.0f;
	drawData.a.z = list->color_map_overbright > 0.0f ? list->color_map_overbright : 1.0f;

	[enc setRenderPipelineState:pso];
	[enc setFragmentBytes:&drawData length:sizeof( Q4MDraw ) atIndex:Q4M_BUF_DRAW];
	[enc setFragmentTexture:srcTex atIndex:0u];
	id<MTLSamplerState> smp = m->postSamplerNearest ? m->postSamplerNearest : m->defaultSampler;
	if ( smp ) {
		[enc setFragmentSamplerState:smp atIndex:0u];
	}
	[enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0u vertexCount:3u];
	[enc endEncoding];

	m->drawCalls++;
	m->statsDraws++;
	m->fallbackGammaDraws++;
	return dst;
}

#endif
