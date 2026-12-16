#include "mtl_local.h"

@interface MtlPostPsoSet : NSObject {
@public
	id<MTLRenderPipelineState> gamma;
	id<MTLRenderPipelineState> gammaInplace;
	id<MTLRenderPipelineState> capture;
	id<MTLRenderPipelineState> bloomExtract;
	id<MTLRenderPipelineState> bloomBlend;
	id<MTLRenderPipelineState> blur[MTL_BLUR_PIPELINES];
	id<MTLDepthStencilState>   depthDisabledDss;
	id<MTLSamplerState>        samplerLinear;
	id<MTLSamplerState>        samplerNearest;
}
@end

@implementation MtlPostPsoSet
@end

#define MTL_MAX_POST_CACHE 8u

static os_unfair_lock  s_postCacheLock = OS_UNFAIR_LOCK_INIT;
static id<MTLDevice>   s_postCacheDevice = nil;
static id<MTLLibrary>  s_postCacheLib = nil;
static MtlPostKey      s_postCacheKeys[MTL_MAX_POST_CACHE];
static MtlPostPsoSet  *s_postCacheSets[MTL_MAX_POST_CACHE];
static uint32_t        s_postCacheCount = 0;
static uint32_t        s_postCacheNextEvict = 0;

static void mtl_build_post_key( MtlRuntime *m, MtlPostKey *key ) {
	Com_Memset( key, 0, sizeof( *key ) );

	key->gamma = ( r_gamma && r_gamma->value > 0.0f ) ? ( 1.0f / r_gamma->value ) : 1.0f;
	key->obScale = (float)( 1 << tr.overbrightBits );
	key->greyscale = r_greyscale ? r_greyscale->value : 0.0f;
	key->dither = r_dither ? r_dither->integer : 0;

	key->bloomEnabled = ( r_bloom && r_bloom->integer ) ? 1u : 0u;
	key->bloomThreshold = r_bloom_threshold ? r_bloom_threshold->value : 0.6f;
	key->bloomIntensity = r_bloom_intensity ? r_bloom_intensity->value : 0.5f;
	key->bloomThresholdMode = r_bloom_threshold_mode ? r_bloom_threshold_mode->integer : 0;
	key->bloomModulate = r_bloom_modulate ? r_bloom_modulate->integer : 0;

	key->colorFormat = (uint32_t)m->colorFormat;
	key->captureFormat = (uint32_t)m->captureFormat;
	key->depthFormat = (uint32_t)m->depthFormat;
	key->captureWidth = m->captureWidth > 0 ? m->captureWidth : m->renderWidth;
	key->captureHeight = m->captureHeight > 0 ? m->captureHeight : m->renderHeight;
	key->msaaSamples = (uint16_t)( m->msaaSamples > 0 ? m->msaaSamples : 1u );
}

static MTLFunctionConstantValues *mtl_make_post_constants( const MtlPostKey *key ) {
	MTLFunctionConstantValues *fc = [MTLFunctionConstantValues new];
	float gammaVal = key->gamma;
	float obScale = key->obScale;
	float greyscale = key->greyscale;
	float threshold = key->bloomThreshold;
	float intensity = key->bloomIntensity;
	int thresholdMode = key->bloomThresholdMode;
	int modulate = key->bloomModulate;
	int dither = key->dither;
	int depthR = 255, depthG = 255, depthB = 255;

	[fc setConstantValue:&gammaVal      type:MTLDataTypeFloat atIndex:0];
	[fc setConstantValue:&obScale       type:MTLDataTypeFloat atIndex:1];
	[fc setConstantValue:&greyscale     type:MTLDataTypeFloat atIndex:2];
	[fc setConstantValue:&threshold     type:MTLDataTypeFloat atIndex:3];
	[fc setConstantValue:&intensity     type:MTLDataTypeFloat atIndex:4];
	[fc setConstantValue:&thresholdMode type:MTLDataTypeInt   atIndex:5];
	[fc setConstantValue:&modulate      type:MTLDataTypeInt   atIndex:6];
	[fc setConstantValue:&dither        type:MTLDataTypeInt   atIndex:7];
	[fc setConstantValue:&depthR        type:MTLDataTypeInt   atIndex:8];
	[fc setConstantValue:&depthG        type:MTLDataTypeInt   atIndex:9];
	[fc setConstantValue:&depthB        type:MTLDataTypeInt   atIndex:10];
	return fc;
}

static id<MTLRenderPipelineState> mtl_make_post_pso( MtlRuntime *m, NSString *fragName,
                                                     MTLFunctionConstantValues *fc,
                                                     MTLPixelFormat colorFmt,
                                                     MTLPixelFormat depthFmt,
                                                     NSUInteger sampleCount,
                                                     int blendMode, NSString *label ) {
	NSError *err = nil;
	id<MTLFunction> vs = [m->library newFunctionWithName:@"gamma_vert_spv"];
	id<MTLFunction> fs = fc
		? [m->library newFunctionWithName:fragName constantValues:fc error:&err]
		: [m->library newFunctionWithName:fragName];
	if ( !vs || !fs ) {
		ri.Error( ERR_FATAL, "q3mtl: missing post shader %s in metallib: %s",
			fragName.UTF8String, err ? err.localizedDescription.UTF8String : "nil" );
		return nil;
	}

	MTLRenderPipelineDescriptor *desc = [MTLRenderPipelineDescriptor new];
	desc.label = label;
	desc.vertexFunction = vs;
	desc.fragmentFunction = fs;
	desc.rasterSampleCount = sampleCount > 0 ? sampleCount : 1;
	desc.colorAttachments[0].pixelFormat = colorFmt;
	if ( depthFmt != MTLPixelFormatInvalid ) {
		desc.depthAttachmentPixelFormat = depthFmt;
		desc.stencilAttachmentPixelFormat = depthFmt;
	}

	if ( blendMode == 1 ) {
		desc.colorAttachments[0].blendingEnabled = YES;
		desc.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorOne;
		desc.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOne;
		desc.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
		desc.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOne;
		desc.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
		desc.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
	}

	err = nil;
	id<MTLRenderPipelineState> pso = [m->device newRenderPipelineStateWithDescriptor:desc error:&err];
	if ( !pso ) {
		ri.Error( ERR_FATAL, "q3mtl: failed creating post PSO %s: %s",
			label.UTF8String, err ? err.localizedDescription.UTF8String : "nil" );
	}
	return pso;
}

static id<MTLRenderPipelineState> mtl_make_blur_pso( MtlRuntime *m, const MtlPostKey *key,
                                                     uint32_t width, uint32_t height,
                                                     BOOL horizontal, uint32_t index ) {
	MTLFunctionConstantValues *fc = [MTLFunctionConstantValues new];
	float safeW = ( width > 0 ) ? (float)width : 1.0f;
	float safeH = ( height > 0 ) ? (float)height : 1.0f;
	float ox = horizontal ? ( 1.2f / safeW ) : 0.0f;
	float oy = horizontal ? 0.0f : ( 1.2f / safeH );

	[fc setConstantValue:&ox type:MTLDataTypeFloat atIndex:0];
	[fc setConstantValue:&oy type:MTLDataTypeFloat atIndex:1];

	NSString *label = [NSString stringWithFormat:@"q3m.blur[%u]", index];
	return mtl_make_post_pso( m, @"blur_frag_spv", fc, (MTLPixelFormat)key->colorFormat,
	                          MTLPixelFormatInvalid, 1, 0, label );
}

void mtl_post_build_pipelines( MtlRuntime *m ) {
	MtlPostKey key;
	uint32_t i;

	if ( !m || !m->device || !m->library ) {
		return;
	}

	mtl_build_post_key( m, &key );
	if ( m->postPsoKeyValid &&
	     m->gammaPipeline && m->capturePipeline &&
	     memcmp( &m->postPsoKey, &key, sizeof( key ) ) == 0 ) {
		return;
	}

	@autoreleasepool {
		MtlPostPsoSet *set = nil;

		os_unfair_lock_lock( &s_postCacheLock );
		if ( s_postCacheDevice == m->device && s_postCacheLib == m->library ) {
			for ( i = 0; i < s_postCacheCount; i++ ) {
				if ( s_postCacheSets[i] != nil &&
				     memcmp( &s_postCacheKeys[i], &key, sizeof( key ) ) == 0 ) {
					set = s_postCacheSets[i];
					break;
				}
			}
		}
		os_unfair_lock_unlock( &s_postCacheLock );

		if ( !set ) {
			MTLFunctionConstantValues *fc = mtl_make_post_constants( &key );

			set = [MtlPostPsoSet new];
			set->gamma = mtl_make_post_pso( m, @"gamma_frag_spv", fc,
			                                MTLPixelFormatBGRA8Unorm, MTLPixelFormatInvalid,
			                                1, 0, @"q3m.gamma" );
			if ( m->inplaceGammaEnabled &&
			     key.colorFormat == MTLPixelFormatBGRA8Unorm ) {
				NSUInteger samples = (NSUInteger)key.msaaSamples;
				set->gammaInplace = mtl_make_post_pso( m, @"gamma_inplace_frag_spv", fc,
				                                       MTLPixelFormatBGRA8Unorm,
				                                       (MTLPixelFormat)key.depthFormat,
				                                       samples, 0, @"q3m.gamma.inplace" );
			}
			set->capture = mtl_make_post_pso( m, @"gamma_frag_spv", fc,
			                                  (MTLPixelFormat)key.captureFormat, MTLPixelFormatInvalid,
			                                  1, 0, @"q3m.capture" );

			MTLDepthStencilDescriptor *dsd = [MTLDepthStencilDescriptor new];
			dsd.depthCompareFunction = MTLCompareFunctionAlways;
			dsd.depthWriteEnabled = NO;
			set->depthDisabledDss = [m->device newDepthStencilStateWithDescriptor:dsd];

			MTLSamplerDescriptor *sdLin = [MTLSamplerDescriptor new];
			sdLin.minFilter = MTLSamplerMinMagFilterLinear;
			sdLin.magFilter = MTLSamplerMinMagFilterLinear;
			sdLin.mipFilter = MTLSamplerMipFilterNotMipmapped;
			sdLin.sAddressMode = MTLSamplerAddressModeClampToEdge;
			sdLin.tAddressMode = MTLSamplerAddressModeClampToEdge;
			set->samplerLinear = [m->device newSamplerStateWithDescriptor:sdLin];

			MTLSamplerDescriptor *sdNear = [MTLSamplerDescriptor new];
			sdNear.minFilter = MTLSamplerMinMagFilterNearest;
			sdNear.magFilter = MTLSamplerMinMagFilterNearest;
			sdNear.mipFilter = MTLSamplerMipFilterNotMipmapped;
			sdNear.sAddressMode = MTLSamplerAddressModeClampToEdge;
			sdNear.tAddressMode = MTLSamplerAddressModeClampToEdge;
			set->samplerNearest = [m->device newSamplerStateWithDescriptor:sdNear];

			if ( key.bloomEnabled ) {
				MTLPixelFormat cFmt = (MTLPixelFormat)key.colorFormat;
				MTLPixelFormat dFmt = (MTLPixelFormat)key.depthFormat;
				NSUInteger samples = (NSUInteger)key.msaaSamples;
				uint32_t bw = key.captureWidth;
				uint32_t bh = key.captureHeight;

				set->bloomExtract = mtl_make_post_pso( m, @"bloom_frag_spv", fc,
				                                       cFmt, MTLPixelFormatInvalid,
				                                       1, 0, @"q3m.bloom.extract" );
				set->bloomBlend = mtl_make_post_pso( m, @"blend_frag_spv", fc,
				                                     cFmt, dFmt, samples, 1, @"q3m.bloom.blend" );

				for ( i = 0; i < MTL_BLUR_PIPELINES; i += 2 ) {
					bw = MAX( bw / 2u, 1u );
					bh = MAX( bh / 2u, 1u );
					set->blur[i + 0] = mtl_make_blur_pso( m, &key, bw, bh, YES, i + 0 );
					set->blur[i + 1] = mtl_make_blur_pso( m, &key, bw, bh, NO, i + 1 );
				}
			}

			os_unfair_lock_lock( &s_postCacheLock );
			if ( s_postCacheDevice != m->device || s_postCacheLib != m->library ) {
				for ( i = 0; i < MTL_MAX_POST_CACHE; i++ ) {
					s_postCacheSets[i] = nil;
				}
				s_postCacheCount = 0;
				s_postCacheNextEvict = 0;
				s_postCacheDevice = m->device;
				s_postCacheLib = m->library;
			}
			uint32_t slotIdx = ( s_postCacheCount < MTL_MAX_POST_CACHE )
				? s_postCacheCount++
				: ( s_postCacheNextEvict++ % MTL_MAX_POST_CACHE );
			s_postCacheKeys[slotIdx] = key;
			s_postCacheSets[slotIdx] = set;
			os_unfair_lock_unlock( &s_postCacheLock );
		}

		m->postSamplerLinear = set->samplerLinear;
		m->postSamplerNearest = set->samplerNearest;
		m->gammaPipeline = set->gamma;
		m->gammaInplacePipeline = set->gammaInplace;
		m->capturePipeline = set->capture;
		m->bloomExtractPipeline = set->bloomExtract;
		m->bloomBlendPipeline = set->bloomBlend;
		for ( i = 0; i < MTL_BLUR_PIPELINES; i++ ) {
			m->blurPipelines[i] = set->blur[i];
		}
		m->postDepthDisabledDss = set->depthDisabledDss;

		m->postPsoKey = key;
		m->postPsoKeyValid = YES;
	}
}

void mtl_post_release_pipelines( MtlRuntime *m ) {
	uint32_t i;

	if ( !m ) {
		return;
	}
	m->gammaPipeline = nil;
	m->gammaInplacePipeline = nil;
	m->capturePipeline = nil;
	m->bloomExtractPipeline = nil;
	m->bloomBlendPipeline = nil;
	for ( i = 0; i < MTL_BLUR_PIPELINES; i++ ) {
		m->blurPipelines[i] = nil;
	}
	m->postDepthDisabledDss = nil;
	m->postSamplerLinear = nil;
	m->postSamplerNearest = nil;
	m->postPsoKeyValid = NO;
}

void mtl_encode_post_quad( MtlRuntime *m, id<MTLCommandBuffer> cb, id<MTLTexture> src,
                           id<MTLTexture> dst, id<MTLRenderPipelineState> pso,
                           uint32_t dstW, uint32_t dstH, BOOL letterbox, BOOL nearest ) {
	if ( !m || !cb || !src || !dst || !pso || dstW == 0 || dstH == 0 ) {
		return;
	}

	MTLViewport vp = { 0.0, 0.0, (double)dstW, (double)dstH, 0.0, 1.0 };
	BOOL needClear = NO;

	if ( letterbox && src.width > 0 && src.height > 0 ) {
		double srcAspect = (double)src.width / (double)src.height;
		double dstAspect = (double)dstW / (double)dstH;
		if ( fabs( srcAspect - dstAspect ) > 1e-4 ) {
			needClear = YES;
			if ( dstAspect > srcAspect ) {
				double w = floor( (double)dstH * srcAspect + 0.5 );
				vp.originX = floor( ( (double)dstW - w ) * 0.5 );
				vp.width = w;
			} else {
				double h = floor( (double)dstW / srcAspect + 0.5 );
				vp.originY = floor( ( (double)dstH - h ) * 0.5 );
				vp.height = h;
			}
		}
	}

	MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
	rpd.colorAttachments[0].texture = dst;
	rpd.colorAttachments[0].loadAction = needClear ? MTLLoadActionClear : MTLLoadActionDontCare;
	rpd.colorAttachments[0].clearColor = MTLClearColorMake( 0.0, 0.0, 0.0, 1.0 );
	rpd.colorAttachments[0].storeAction = MTLStoreActionStore;

	id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
	if ( !enc ) {
		return;
	}
	m->frameEncoders++;
	[enc setRenderPipelineState:pso];
	[enc setCullMode:MTLCullModeNone];
	[enc setViewport:vp];
	[enc setScissorRect:(MTLScissorRect){ 0, 0, (NSUInteger)dstW, (NSUInteger)dstH }];
	[enc setFragmentTexture:src atIndex:0];
	[enc setFragmentSamplerState:( nearest ? m->postSamplerNearest : m->postSamplerLinear ) atIndex:0];
	[enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
	[enc endEncoding];
}

BOOL mtl_present_pass_needed( MtlRuntime *m ) {
	if ( !m ) {
		return NO;
	}
	if ( m->colorFormat != MTLPixelFormatBGRA8Unorm ) {
		return YES;
	}
	if ( m->renderWidth != m->windowWidth || m->renderHeight != m->windowHeight ) {
		return YES;
	}
	if ( !vk.fboActive ) {
		return NO;
	}
	if ( !m->postPsoKeyValid ) {
		return YES;
	}

	if ( fabsf( m->postPsoKey.gamma - 1.0f ) > 1e-5f ||
	     fabsf( m->postPsoKey.obScale - 1.0f ) > 1e-5f ||
	     fabsf( m->postPsoKey.greyscale ) > 1e-5f ||
	     m->postPsoKey.dither != 0 ) {
		return YES;
	}
	return NO;
}

BOOL mtl_present_inplace_ok( MtlRuntime *m ) {
	if ( !m || !m->inplaceGammaEnabled || !vk.fboActive ) {
		return NO;
	}
	if ( m->colorFormat != MTLPixelFormatBGRA8Unorm ) {
		return NO;
	}
	if ( m->renderWidth != m->windowWidth || m->renderHeight != m->windowHeight || mtl_use_letterbox() ) {
		return NO;
	}
	return m->gammaInplacePipeline != nil ? YES : NO;
}

void vk_update_post_process_pipelines( void ) {
	if ( g_mtl ) {
		mtl_post_build_pipelines( g_mtl );
	}
}

void vk_create_post_process_pipeline( int program_index, uint32_t width, uint32_t height ) {
	(void)program_index;
	(void)width;
	(void)height;
	if ( g_mtl ) {
		mtl_post_build_pipelines( g_mtl );
	}
}

qboolean vk_bloom( void ) {
	MtlRuntime *m = g_mtl;
	uint32_t i;

	if ( !m || !m->activeCB || !vk.fboActive ||
	     vk.renderPassIndex == RENDER_PASS_SCREENMAP || !backEnd.doneSurfaces || backEnd.doneBloom ) {
		return qfalse;
	}
	if ( !m->bloomExtractPipeline || !m->bloomBlendPipeline || !m->bloom[0] ) {
		return qfalse;
	}
	for ( i = 0; i < MTL_BLUR_PIPELINES; i++ ) {
		if ( !m->blurPipelines[i] || !m->bloom[i + 1] ) {
			return qfalse;
		}
	}

	@autoreleasepool {
		uint32_t slot = m->frameSlot;
		id<MTLTexture> sceneTex = m->color[slot];
		if ( !sceneTex ) {
			return qfalse;
		}

		if ( !m->colorDrawn ) {
			(void)mtl_ensure_render_pass( m );
		}
		mtl_end_render_pass_ex( m, NO, NO, m->msaaActive ? YES : NO );

		mtl_encode_post_quad( m, m->activeCB, sceneTex, m->bloom[0], m->bloomExtractPipeline,
		                      (uint32_t)m->bloom[0].width, (uint32_t)m->bloom[0].height, NO, NO );

		for ( i = 0; i < MTL_BLUR_PIPELINES; i += 2 ) {
			mtl_encode_post_quad( m, m->activeCB, m->bloom[i + 0], m->bloom[i + 1], m->blurPipelines[i + 0],
			                      (uint32_t)m->bloom[i + 1].width, (uint32_t)m->bloom[i + 1].height, NO, NO );
			mtl_encode_post_quad( m, m->activeCB, m->bloom[i + 1], m->bloom[i + 2], m->blurPipelines[i + 1],
			                      (uint32_t)m->bloom[i + 2].width, (uint32_t)m->bloom[i + 2].height, NO, NO );
		}

		vk.renderPassIndex = RENDER_PASS_POST_BLOOM;
		m->pendingClearDepth = YES;
		m->clearDepth = 0.0;
		m->pendingClearStencil = YES;
		m->clearStencil = 0;
		vk_world.dirty_depth_attachment = 0;

		id<MTLRenderCommandEncoder> enc = mtl_ensure_render_pass( m );
		if ( !enc ) {
			return qfalse;
		}
		[enc setRenderPipelineState:m->bloomBlendPipeline];
		[enc setDepthStencilState:m->postDepthDisabledDss];
		[enc setCullMode:MTLCullModeNone];
		[enc setViewport:(MTLViewport){ 0.0, 0.0, (double)m->renderWidth, (double)m->renderHeight, 0.0, 1.0 }];
		[enc setScissorRect:(MTLScissorRect){ 0, 0, (NSUInteger)m->renderWidth, (NSUInteger)m->renderHeight }];
		for ( i = 0; i < VK_NUM_BLOOM_PASSES; i++ ) {
			[enc setFragmentTexture:m->bloom[( i + 1u ) * 2u] atIndex:(NSUInteger)i];
			[enc setFragmentSamplerState:m->postSamplerLinear atIndex:(NSUInteger)i];
		}
		[enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
		mtl_draw_reset_encoder_cache( m );

		backEnd.doneBloom = qtrue;
		m->classicBloomDraws++;
		return qtrue;
	}
}
