#include "mtl_local.h"
#include "../renderercommon/tr_colorblind.h"

@interface MtlPostPsoSet : NSObject {
@public
	id<MTLRenderPipelineState> gamma;
	id<MTLRenderPipelineState> gammaNeutral;
	id<MTLRenderPipelineState> gammaInplace;
	id<MTLRenderPipelineState> gammaInplaceNeutral;
	id<MTLRenderPipelineState> capture;
	id<MTLRenderPipelineState> captureNeutral;
	id<MTLRenderPipelineState> copy;
	id<MTLRenderPipelineState> bloomExtract;
	id<MTLRenderPipelineState> bloomBlend;
	id<MTLRenderPipelineState> blur[MTL_BLUR_PIPELINES];
	id<MTLRenderPipelineState> qlBright;
	id<MTLRenderPipelineState> qlBloom;
	id<MTLRenderPipelineState> qlCombine;
	id<MTLRenderPipelineState> qlCopy;
	id<MTLRenderPipelineState> qlBloomGamma;
	id<MTLRenderPipelineState> qlBloomCapture;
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
	key->contrast = r_contrast ? r_contrast->value : 1.0f;
	if ( r_colorBlind && r_colorBlind->integer && r_colorBlindStrength && r_colorBlindStrength->value > 0.0f ) {
		key->colorBlind = r_colorBlind->integer;
		key->colorBlindStrength = r_colorBlindStrength->value;
	}
	key->greyscale = r_greyscale ? r_greyscale->value : 0.0f;
	key->identityLight = ( tr.identityLight > 0.0f ) ? tr.identityLight : 1.0f;
	key->dither = r_dither ? r_dither->integer : 0;

	if ( r_colorCorrectActive && r_colorCorrectActive->integer ) {
		key->obScale = r_overBrightBits ? MAX( 2.0f * (float)r_overBrightBits->integer, 1.0f ) : 1.0f;
	} else {
		key->obScale = (float)( 1 << tr.overbrightBits );
		if ( r_ignorehwgamma && r_ignorehwgamma->integer ) {
			key->gamma = 1.0f;
		}
	}

	key->qlBloom = ( r_enablePostProcess && r_enablePostProcess->integer &&
	                 r_enableBloom && r_enableBloom->integer ) ? 1u : 0u;
	key->bloomWanted = vk_bloom_wanted() ? 1u : 0u;

	if ( key->qlBloom ) {
		key->bloomThreshold = r_bloomBrightThreshold ? MAX( r_bloomBrightThreshold->value, 0.0f ) : 0.25f;
		key->bloomIntensity = r_bloomIntensity ? MAX( r_bloomIntensity->value, 0.0f ) : 0.5f;
		key->bloomSaturation = r_bloomSaturation ? MAX( r_bloomSaturation->value, 0.0f ) : 0.8f;
		key->bloomSceneSaturation = r_bloomSceneSaturation ? MAX( r_bloomSceneSaturation->value, 0.0f ) : 1.0f;
		key->bloomSceneIntensity = r_bloomSceneIntensity ? MAX( r_bloomSceneIntensity->value, 0.0f ) : 1.0f;
	} else {
		key->bloomThreshold = r_bloom_threshold ? r_bloom_threshold->value : 0.6f;
		key->bloomIntensity = r_bloom_intensity ? r_bloom_intensity->value : 0.5f;
		key->bloomSaturation = 1.0f;
		key->bloomSceneSaturation = 1.0f;
		key->bloomSceneIntensity = 1.0f;
	}
	key->bloomThresholdMode = r_bloom_threshold_mode ? r_bloom_threshold_mode->integer : 0;
	key->bloomModulate = r_bloom_modulate ? r_bloom_modulate->integer : 0;

	key->colorFormat = (uint32_t)m->colorFormat;
	key->captureFormat = (uint32_t)m->captureFormat;
	key->depthFormat = (uint32_t)m->depthFormat;
	key->captureWidth = m->captureWidth > 0 ? m->captureWidth : m->renderWidth;
	key->captureHeight = m->captureHeight > 0 ? m->captureHeight : m->renderHeight;
	key->msaaSamples = (uint16_t)( m->msaaSamples > 0 ? m->msaaSamples : 1u );
}

static MTLFunctionConstantValues *mtl_make_post_constants( const MtlPostKey *key, BOOL neutral ) {
	MTLFunctionConstantValues *fc = [MTLFunctionConstantValues new];
	float gammaVal = neutral ? 1.0f : key->gamma;
	float obScale = neutral ? ( 1.0f / key->identityLight ) : key->obScale;
	float greyscale = neutral ? 0.0f : key->greyscale;
	float contrast = neutral ? 1.0f : key->contrast;
	float threshold = key->bloomThreshold;
	float intensity = key->bloomIntensity;
	int thresholdMode = key->bloomThresholdMode;
	int modulate = key->bloomModulate;
	int dither = key->dither;
	int depthR = 255, depthG = 255, depthB = 255;
	float saturation = key->bloomSaturation;
	float sceneSaturation = key->bloomSceneSaturation;
	float sceneIntensity = key->bloomSceneIntensity;
	float roundBias = 0.5f;

	[fc setConstantValue:&gammaVal        type:MTLDataTypeFloat atIndex:0];
	[fc setConstantValue:&obScale         type:MTLDataTypeFloat atIndex:1];
	[fc setConstantValue:&greyscale       type:MTLDataTypeFloat atIndex:2];
	[fc setConstantValue:&threshold       type:MTLDataTypeFloat atIndex:3];
	[fc setConstantValue:&intensity       type:MTLDataTypeFloat atIndex:4];
	[fc setConstantValue:&thresholdMode   type:MTLDataTypeInt   atIndex:5];
	[fc setConstantValue:&modulate        type:MTLDataTypeInt   atIndex:6];
	[fc setConstantValue:&dither          type:MTLDataTypeInt   atIndex:7];
	[fc setConstantValue:&depthR          type:MTLDataTypeInt   atIndex:8];
	[fc setConstantValue:&depthG          type:MTLDataTypeInt   atIndex:9];
	[fc setConstantValue:&depthB          type:MTLDataTypeInt   atIndex:10];
	[fc setConstantValue:&contrast        type:MTLDataTypeFloat atIndex:11];
	[fc setConstantValue:&saturation      type:MTLDataTypeFloat atIndex:12];
	[fc setConstantValue:&sceneSaturation type:MTLDataTypeFloat atIndex:13];
	[fc setConstantValue:&sceneIntensity  type:MTLDataTypeFloat atIndex:14];
	[fc setConstantValue:&roundBias       type:MTLDataTypeFloat atIndex:15];
	if ( key->colorBlind ) {
		float rows[3][3];
		int mode = R_ColorBlindRows( key->colorBlind, key->colorBlindStrength, rows );
		[fc setConstantValue:&mode type:MTLDataTypeInt atIndex:16];
		[fc setConstantValues:rows type:MTLDataTypeFloat withRange:NSMakeRange(17, 9)];
	}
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
		ri.Error( ERR_FATAL, "renderermtl: missing post shader %s in metallib: %s",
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
	} else if ( blendMode == 2 ) {
		desc.colorAttachments[0].blendingEnabled = YES;
		desc.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorOne;
		desc.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceColor;
		desc.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorZero;
		desc.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOne;
		desc.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
		desc.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
	}

	err = nil;
	id<MTLRenderPipelineState> pso = [m->device newRenderPipelineStateWithDescriptor:desc error:&err];
	if ( !pso ) {
		ri.Error( ERR_FATAL, "renderermtl: failed creating post PSO %s: %s",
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
	float scale = key->qlBloom ? 1.0f : 1.2f;
	float ox = horizontal ? ( scale / safeW ) : 0.0f;
	float oy = horizontal ? 0.0f : ( scale / safeH );

	[fc setConstantValue:&ox type:MTLDataTypeFloat atIndex:0];
	[fc setConstantValue:&oy type:MTLDataTypeFloat atIndex:1];

	NSString *fragName = key->qlBloom ? @"qlblur_frag_spv" : @"blur_frag_spv";
	NSString *label = [NSString stringWithFormat:@"qlm.%sblur[%u]",
		key->qlBloom ? "ql" : "", index];
	return mtl_make_post_pso( m, fragName, fc, (MTLPixelFormat)key->colorFormat,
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
	     m->gammaPipeline && m->gammaNeutralPipeline &&
	     m->capturePipeline && m->captureNeutralPipeline && m->copyPipeline &&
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
			MTLFunctionConstantValues *fcNorm = mtl_make_post_constants( &key, NO );
			MTLFunctionConstantValues *fcNeut = mtl_make_post_constants( &key, YES );

			set = [MtlPostPsoSet new];
			set->gamma = mtl_make_post_pso( m, @"gamma_frag_spv", fcNorm,
			                                MTLPixelFormatBGRA8Unorm, MTLPixelFormatInvalid,
			                                1, 0, @"qlm.gamma" );
			set->gammaNeutral = mtl_make_post_pso( m, @"gamma_frag_spv", fcNeut,
			                                       MTLPixelFormatBGRA8Unorm, MTLPixelFormatInvalid,
			                                       1, 0, @"qlm.gamma.neutral" );
			if ( m->inplaceGammaEnabled &&
			     key.colorFormat == MTLPixelFormatBGRA8Unorm ) {
				NSUInteger samples = (NSUInteger)key.msaaSamples;
				set->gammaInplace = mtl_make_post_pso( m, @"gamma_inplace_frag_spv", fcNorm,
				                                       MTLPixelFormatBGRA8Unorm,
				                                       (MTLPixelFormat)key.depthFormat,
				                                       samples, 0, @"qlm.gamma.inplace" );
				set->gammaInplaceNeutral = mtl_make_post_pso( m, @"gamma_inplace_frag_spv", fcNeut,
				                                              MTLPixelFormatBGRA8Unorm,
				                                              (MTLPixelFormat)key.depthFormat,
				                                              samples, 0, @"qlm.gamma.inplace.neutral" );
			}
			set->capture = mtl_make_post_pso( m, @"gamma_frag_spv", fcNorm,
			                                  (MTLPixelFormat)key.captureFormat, MTLPixelFormatInvalid,
			                                  1, 0, @"qlm.capture" );
			set->captureNeutral = mtl_make_post_pso( m, @"gamma_frag_spv", fcNeut,
			                                         (MTLPixelFormat)key.captureFormat, MTLPixelFormatInvalid,
			                                         1, 0, @"qlm.capture.neutral" );
			set->copy = mtl_make_post_pso( m, @"qlcopy_frag_spv", nil,
			                               MTLPixelFormatBGRA8Unorm, MTLPixelFormatInvalid,
			                               1, 0, @"qlm.copy" );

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

			if ( key.bloomWanted ) {
				MTLPixelFormat cFmt = (MTLPixelFormat)key.colorFormat;
				MTLPixelFormat dFmt = (MTLPixelFormat)key.depthFormat;
				NSUInteger samples = (NSUInteger)key.msaaSamples;
				uint32_t bw = key.captureWidth;
				uint32_t bh = key.captureHeight;

				set->bloomExtract = mtl_make_post_pso( m, @"bloom_frag_spv", fcNorm,
				                                       cFmt, MTLPixelFormatInvalid,
				                                       1, 0, @"qlm.bloom.extract" );
				set->bloomBlend = mtl_make_post_pso( m, @"blend_frag_spv", fcNorm,
				                                     cFmt, dFmt, samples, 1, @"qlm.bloom.blend" );

				for ( i = 0; i < MTL_BLUR_PIPELINES; i += 2 ) {
					bw = MAX( bw / 2u, 1u );
					bh = MAX( bh / 2u, 1u );
					set->blur[i + 0] = mtl_make_blur_pso( m, &key, bw, bh, YES, i + 0 );
					set->blur[i + 1] = mtl_make_blur_pso( m, &key, bw, bh, NO, i + 1 );
				}

				set->qlBright = mtl_make_post_pso( m, @"qlbright_frag_spv", fcNorm,
				                                   cFmt, MTLPixelFormatInvalid,
				                                   1, 0, @"qlm.qlbright" );
				set->qlBloom = mtl_make_post_pso( m, @"qlbloom_frag_spv", fcNorm,
				                                  cFmt, dFmt, samples, 2, @"qlm.qlbloom" );
				set->qlCombine = mtl_make_post_pso( m, @"qlcombine_frag_spv", fcNorm,
				                                    cFmt, MTLPixelFormatInvalid,
				                                    1, 0, @"qlm.qlcombine" );
				set->qlCopy = mtl_make_post_pso( m, @"qlcopy_frag_spv", nil,
				                                 cFmt, dFmt, samples, 0, @"qlm.qlcopy" );
				set->qlBloomGamma = mtl_make_post_pso( m, @"qlbloomgamma_frag_spv", fcNorm,
				                                       MTLPixelFormatBGRA8Unorm, MTLPixelFormatInvalid,
				                                       1, 0, @"qlm.qlbloomgamma" );
				set->qlBloomCapture = mtl_make_post_pso( m, @"qlbloomgamma_frag_spv", fcNorm,
				                                         (MTLPixelFormat)key.captureFormat, MTLPixelFormatInvalid,
				                                         1, 0, @"qlm.qlbloomcapture" );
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
		m->gammaNeutralPipeline = set->gammaNeutral;
		m->gammaInplacePipeline = set->gammaInplace;
		m->gammaInplaceNeutralPipeline = set->gammaInplaceNeutral;
		m->capturePipeline = set->capture;
		m->captureNeutralPipeline = set->captureNeutral;
		m->copyPipeline = set->copy;
		m->qlBloomGammaPipeline = set->qlBloomGamma;
		m->qlBloomCapturePipeline = set->qlBloomCapture;

		m->bloomExtractPipeline = set->bloomExtract;
		m->bloomBlendPipeline = set->bloomBlend;
		for ( i = 0; i < MTL_BLUR_PIPELINES; i++ ) {
			m->blurPipelines[i] = set->blur[i];
		}
		m->qlBrightPipeline = set->qlBright;
		m->qlBloomPipeline = set->qlBloom;
		m->qlCombinePipeline = set->qlCombine;
		m->qlCopyPipeline = set->qlCopy;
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
	m->gammaNeutralPipeline = nil;
	m->gammaInplacePipeline = nil;
	m->gammaInplaceNeutralPipeline = nil;
	m->capturePipeline = nil;
	m->captureNeutralPipeline = nil;
	m->copyPipeline = nil;
	m->bloomExtractPipeline = nil;
	m->bloomBlendPipeline = nil;
	for ( i = 0; i < MTL_BLUR_PIPELINES; i++ ) {
		m->blurPipelines[i] = nil;
	}
	m->qlBrightPipeline = nil;
	m->qlBloomPipeline = nil;
	m->qlCombinePipeline = nil;
	m->qlCopyPipeline = nil;
	m->qlBloomGammaPipeline = nil;
	m->qlBloomCapturePipeline = nil;
	m->postDepthDisabledDss = nil;
	m->postSamplerLinear = nil;
	m->postSamplerNearest = nil;
	m->postPsoKeyValid = NO;
}

static BOOL mtl_clamp_scissor( const VkRect2D *inRect, uint32_t dstW, uint32_t dstH,
                               MTLScissorRect *outSr ) {
	int32_t x = inRect->offset.x;
	int32_t y = inRect->offset.y;
	int32_t w = (int32_t)inRect->extent.width;
	int32_t h = (int32_t)inRect->extent.height;
	int32_t maxW = (int32_t)dstW;
	int32_t maxH = (int32_t)dstH;

	if ( x < 0 ) {
		w += x;
		x = 0;
	}
	if ( y < 0 ) {
		h += y;
		y = 0;
	}
	if ( x >= maxW || y >= maxH || w <= 0 || h <= 0 ) {
		return NO;
	}
	if ( x + w > maxW ) {
		w = maxW - x;
	}
	if ( y + h > maxH ) {
		h = maxH - y;
	}
	if ( w <= 0 || h <= 0 ) {
		return NO;
	}
	outSr->x = (NSUInteger)x;
	outSr->y = (NSUInteger)y;
	outSr->width = (NSUInteger)w;
	outSr->height = (NSUInteger)h;
	return YES;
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
	[enc setRenderPipelineState:pso];
	[enc setCullMode:MTLCullModeNone];
	[enc setViewport:vp];
	[enc setScissorRect:(MTLScissorRect){ 0, 0, (NSUInteger)dstW, (NSUInteger)dstH }];
	[enc setFragmentTexture:src atIndex:0];
	[enc setFragmentSamplerState:( nearest ? m->postSamplerNearest : m->postSamplerLinear ) atIndex:0];
	[enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
	[enc endEncoding];
}

BOOL mtl_present_pass_needed( MtlRuntime *m, BOOL neutral, BOOL bloomFused ) {
	if ( !m ) {
		return NO;
	}
	if ( m->colorFormat != MTLPixelFormatBGRA8Unorm ) {
		return YES;
	}
	if ( m->renderWidth != m->windowWidth || m->renderHeight != m->windowHeight ) {
		return YES;
	}
	if ( bloomFused ) {
		return YES;
	}
	if ( !vk.fboActive ) {
		return NO;
	}
	if ( !m->postPsoKeyValid ) {
		return YES;
	}

	float effGamma    = neutral ? 1.0f : m->postPsoKey.gamma;
	float effOb       = neutral
		? ( ( m->postPsoKey.identityLight > 0.0f ) ? ( 1.0f / m->postPsoKey.identityLight ) : 1.0f )
		: m->postPsoKey.obScale;
	float effGrey     = neutral ? 0.0f : m->postPsoKey.greyscale;
	float effContrast = neutral ? 1.0f : m->postPsoKey.contrast;
	int   effDither   = m->postPsoKey.dither;

	if ( fabsf( effGamma - 1.0f ) > 1e-5f ||
	     fabsf( effOb - 1.0f ) > 1e-5f ||
	     fabsf( effGrey ) > 1e-5f ||
	     fabsf( effContrast - 1.0f ) > 1e-5f ||
	     m->postPsoKey.colorBlind || effDither != 0 ) {
		return YES;
	}
	return NO;
}

BOOL mtl_present_inplace_ok( MtlRuntime *m, BOOL neutral, BOOL bloomFused ) {
	if ( !m || !m->inplaceGammaEnabled || !vk.fboActive ) {
		return NO;
	}
	if ( m->colorFormat != MTLPixelFormatBGRA8Unorm ) {
		return NO;
	}
	if ( m->renderWidth != m->windowWidth || m->renderHeight != m->windowHeight || mtl_use_letterbox() ) {
		return NO;
	}
	if ( bloomFused ) {
		return NO;
	}
	id<MTLRenderPipelineState> pso = neutral
		? m->gammaInplaceNeutralPipeline
		: m->gammaInplacePipeline;
	return pso != nil ? YES : NO;
}

void mtl_post_encode_bloom_gamma( MtlRuntime *m, id<MTLCommandBuffer> cb, id<MTLTexture> sceneTex,
                                  id<MTLTexture> bloomTex, id<MTLTexture> dst,
                                  id<MTLRenderPipelineState> pso, uint32_t dstW, uint32_t dstH ) {
	if ( !m || !cb || !sceneTex || !bloomTex || !dst || !pso ||
	     dstW == 0 || dstH == 0 ) {
		return;
	}

	BOOL exactSize = ( dstW == m->renderWidth && dstH == m->renderHeight ) ? YES : NO;
	MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
	rpd.colorAttachments[0].texture = dst;
	rpd.colorAttachments[0].loadAction = exactSize ? MTLLoadActionDontCare : MTLLoadActionClear;
	rpd.colorAttachments[0].clearColor = MTLClearColorMake( 0.0, 0.0, 0.0, 1.0 );
	rpd.colorAttachments[0].storeAction = MTLStoreActionStore;

	id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
	if ( !enc ) {
		return;
	}
	[enc setRenderPipelineState:pso];
	[enc setCullMode:MTLCullModeNone];
	[enc setViewport:(MTLViewport){ 0.0, 0.0, (double)dstW, (double)dstH, 0.0, 1.0 }];
	[enc setFragmentTexture:sceneTex atIndex:0];
	[enc setFragmentSamplerState:m->postSamplerLinear atIndex:0];
	[enc setFragmentTexture:bloomTex atIndex:1];
	[enc setFragmentSamplerState:m->postSamplerLinear atIndex:1];

	for ( uint32_t enabled = 0; enabled < 2u; enabled++ ) {
		uint32_t count = m->bloomRectCount[enabled];
		if ( count == 0 ) {
			continue;
		}
		[enc setFragmentBytes:&enabled length:sizeof( enabled ) atIndex:1];
		for ( uint32_t i = 0; i < count; i++ ) {
			MTLScissorRect sr;
			if ( mtl_clamp_scissor( &m->bloomRects[enabled][i], dstW, dstH, &sr ) ) {
				[enc setScissorRect:sr];
				[enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
			}
		}
	}
	[enc endEncoding];
}

static BOOL mtl_ql_bloom_fusion_ok( MtlRuntime *m ) {
	if ( !m || !vk.bloomRectsReady || !m->qlBloomPipeline || !m->qlBloomGammaPipeline ) {
		return NO;
	}
	if ( vk.capture.image && !m->qlBloomCapturePipeline ) {
		return NO;
	}
	if ( m->msaaActive || ( vk.color_format != VK_FORMAT_R8G8B8A8_UNORM &&
	                        vk.color_format != VK_FORMAT_B8G8R8A8_UNORM ) ) {
		return NO;
	}
	if ( m->windowWidth != m->renderWidth || m->windowHeight != m->renderHeight || mtl_use_letterbox() ) {
		return NO;
	}
	if ( m->captureWidth != m->renderWidth || m->captureHeight != m->renderHeight ) {
		return NO;
	}
	return mtl_ui_neutral() ? NO : YES;
}

static void mtl_encode_ql_combine( MtlRuntime *m, id<MTLCommandBuffer> cb,
                                   id<MTLTexture> sceneTex, id<MTLTexture> bloomTex,
                                   id<MTLTexture> dst ) {
	if ( !m || !cb || !sceneTex || !bloomTex || !dst || !m->qlCombinePipeline ) {
		return;
	}

	MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
	rpd.colorAttachments[0].texture = dst;
	rpd.colorAttachments[0].loadAction = MTLLoadActionDontCare;
	rpd.colorAttachments[0].storeAction = MTLStoreActionStore;

	id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
	if ( !enc ) {
		return;
	}
	[enc setRenderPipelineState:m->qlCombinePipeline];
	[enc setCullMode:MTLCullModeNone];
	[enc setViewport:(MTLViewport){ 0.0, 0.0, (double)dst.width, (double)dst.height, 0.0, 1.0 }];
	[enc setScissorRect:(MTLScissorRect){ 0, 0, dst.width, dst.height }];
	[enc setFragmentTexture:sceneTex atIndex:0];
	[enc setFragmentSamplerState:m->postSamplerLinear atIndex:0];
	[enc setFragmentTexture:bloomTex atIndex:1];
	[enc setFragmentSamplerState:m->postSamplerLinear atIndex:1];
	[enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
	[enc endEncoding];
}

qboolean vk_bloom_wanted( void ) {
	if ( r_bloom && r_bloom->integer ) {
		return qtrue;
	}
	if ( r_enablePostProcess && r_enablePostProcess->integer &&
	     r_enableBloom && r_enableBloom->integer ) {
		return qtrue;
	}
	return qfalse;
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

qboolean vk_ql_bloom( void ) {
	MtlRuntime *m = g_mtl;

	if ( !m || !m->activeCB || !vk.fboActive ||
	     vk.renderPassIndex == RENDER_PASS_SCREENMAP || !backEnd.doneSurfaces ) {
		return qfalse;
	}
	if ( backEnd.doneBloom || !m->qlBrightPipeline || !m->qlBloomPipeline ||
	     !m->qlCombinePipeline || !m->qlCopyPipeline ||
	     !m->blurPipelines[0] || !m->blurPipelines[1] ||
	     !m->bloom[0] || !m->bloom[1] || !m->bloom[2] ) {
		return qfalse;
	}

	@autoreleasepool {
		uint32_t slot = m->frameSlot;
		id<MTLTexture> sceneTex = m->color[slot];
		if ( !sceneTex ) {
			return qfalse;
		}

		BOOL quarter = ( r_bloomPasses && r_bloomPasses->value > 1.0f &&
		                 m->blurPipelines[2] && m->blurPipelines[3] &&
		                 m->bloom[3] && m->bloom[4] ) ? YES : NO;
		id<MTLTexture> bloomResult = quarter ? m->bloom[3] : m->bloom[1];

		if ( !m->colorDrawn ) {
			(void)mtl_ensure_render_pass( m );
		}
		mtl_end_render_pass_ex( m, NO, NO, m->msaaActive ? YES : NO );

		mtl_encode_post_quad( m, m->activeCB, sceneTex, m->bloom[1], m->qlBrightPipeline,
		                      (uint32_t)m->bloom[1].width, (uint32_t)m->bloom[1].height, NO, YES );

		mtl_encode_post_quad( m, m->activeCB, m->bloom[1], m->bloom[2], m->blurPipelines[1],
		                      (uint32_t)m->bloom[2].width, (uint32_t)m->bloom[2].height, NO, NO );
		mtl_encode_post_quad( m, m->activeCB, m->bloom[2], m->bloom[1], m->blurPipelines[0],
		                      (uint32_t)m->bloom[1].width, (uint32_t)m->bloom[1].height, NO, NO );

		if ( quarter ) {
			mtl_encode_post_quad( m, m->activeCB, m->bloom[1], m->bloom[4], m->blurPipelines[3],
			                      (uint32_t)m->bloom[4].width, (uint32_t)m->bloom[4].height, NO, NO );
			mtl_encode_post_quad( m, m->activeCB, m->bloom[4], m->bloom[3], m->blurPipelines[2],
			                      (uint32_t)m->bloom[3].width, (uint32_t)m->bloom[3].height, NO, NO );
		}

		vk.renderPassIndex = RENDER_PASS_POST_BLOOM;
		m->pendingClearDepth = YES;
		m->clearDepth = 0.0;
		m->pendingClearStencil = YES;
		m->clearStencil = 0;
		vk_world.dirty_depth_attachment = 0;
		BOOL defaultScene = ( ( !r_bloomSceneSaturation || r_bloomSceneSaturation->value == 1.0f ) &&
		                      ( !r_bloomSceneIntensity || r_bloomSceneIntensity->value == 1.0f ) ) ? YES : NO;

		if ( defaultScene ) {
			BOOL fused = mtl_ql_bloom_fusion_ok( m );
			id<MTLRenderCommandEncoder> enc = mtl_ensure_render_pass( m );
			if ( !enc ) {
				return qfalse;
			}
			[enc setDepthStencilState:m->postDepthDisabledDss];
			[enc setCullMode:MTLCullModeNone];
			[enc setViewport:(MTLViewport){ 0.0, 0.0, (double)m->renderWidth, (double)m->renderHeight, 0.0, 1.0 }];

			if ( fused ) {
				m->bloomFused = YES;
				m->bloomFusedTex = bloomResult;
				m->bloomRectCount[0] = MIN( vk.bloomRectCount[0], (uint32_t)VK_BLOOM_RECTS );
				m->bloomRectCount[1] = MIN( vk.bloomRectCount[1], (uint32_t)VK_BLOOM_RECTS );
				if ( m->bloomRectCount[0] > 0 ) {
					Com_Memcpy( m->bloomRects[0], vk.bloomRects[0],
						m->bloomRectCount[0] * sizeof( VkRect2D ) );
				}
				if ( m->bloomRectCount[1] > 0 ) {
					Com_Memcpy( m->bloomRects[1], vk.bloomRects[1],
						m->bloomRectCount[1] * sizeof( VkRect2D ) );
				}

				if ( m->bloomRectCount[0] > 0 ) {
					[enc setRenderPipelineState:m->qlBloomPipeline];
					[enc setFragmentTexture:bloomResult atIndex:0];
					[enc setFragmentSamplerState:m->postSamplerLinear atIndex:0];
					for ( uint32_t i = 0; i < m->bloomRectCount[0]; i++ ) {
						MTLScissorRect sr;
						if ( mtl_clamp_scissor( &m->bloomRects[0][i], m->renderWidth, m->renderHeight, &sr ) ) {
							[enc setScissorRect:sr];
							[enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
						}
					}
				}
				m->qlBloomFusedDraws++;
			} else {
				m->bloomFused = NO;
				m->bloomFusedTex = nil;
				[enc setRenderPipelineState:m->qlBloomPipeline];
				[enc setScissorRect:(MTLScissorRect){ 0, 0, (NSUInteger)m->renderWidth, (NSUInteger)m->renderHeight }];
				[enc setFragmentTexture:bloomResult atIndex:0];
				[enc setFragmentSamplerState:m->postSamplerLinear atIndex:0];
				[enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
			}
			mtl_draw_reset_encoder_cache( m );
		} else {
			m->bloomFused = NO;
			m->bloomFusedTex = nil;

			mtl_encode_ql_combine( m, m->activeCB, sceneTex, bloomResult, m->bloom[0] );

			id<MTLRenderCommandEncoder> enc = mtl_ensure_render_pass( m );
			if ( !enc ) {
				return qfalse;
			}
			[enc setRenderPipelineState:m->qlCopyPipeline];
			[enc setDepthStencilState:m->postDepthDisabledDss];
			[enc setCullMode:MTLCullModeNone];
			[enc setViewport:(MTLViewport){ 0.0, 0.0, (double)m->renderWidth, (double)m->renderHeight, 0.0, 1.0 }];
			[enc setScissorRect:(MTLScissorRect){ 0, 0, (NSUInteger)m->renderWidth, (NSUInteger)m->renderHeight }];
			[enc setFragmentTexture:m->bloom[0] atIndex:0];
			[enc setFragmentSamplerState:m->postSamplerLinear atIndex:0];
			[enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
			mtl_draw_reset_encoder_cache( m );
		}

		backEnd.doneBloom = qtrue;
		m->qlBloomDraws++;
		return qtrue;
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
		m->bloomFused = NO;
		m->bloomFusedTex = nil;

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
