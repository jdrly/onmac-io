// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifdef OPENQ4_RENDERER_MTL_MODULE

#include "q4m_metal.h"

Q4MRuntime *g_q4m = nil;
static char s_q4mRendererName[ 256 ] = "Apple Metal GPU";
static uint64_t s_q4mRestarts = 0;

@implementation Q4MRuntime

- (instancetype)init {
	if ( ( self = [super init] ) ) {
		pthread_mutex_init( &asyncLock, NULL );
		pthread_cond_init( &asyncCond, NULL );
		pthread_mutex_init( &onWayLock, NULL );
		pthread_cond_init( &onWayCond, NULL );
		statsLock = OS_UNFAIR_LOCK_INIT;
		displaySync = -1;
		colorFormat = MTLPixelFormatBGRA8Unorm;
		depthFormat = MTLPixelFormatDepth32Float_Stencil8;
		samples = 1u;
		ringMegs = 16u;
		for ( uint32_t i = 0; i < Q4M_FRAME_SLOTS; i++ ) {
			slotRetired[ i ] = [NSMutableArray new];
		}
	}
	return self;
}

- (void)releaseAllObjects {
	for ( uint32_t i = 0; i < Q4M_FRAME_SLOTS; i++ ) {
		slotGameCB[ i ] = nil;
		color[ i ] = nil;
		presentTex[ i ] = nil;
		slotPresentTex[ i ] = nil;
		dynBuf[ i ] = nil;
		dynPtr[ i ] = NULL;
		stageBuf[ i ] = nil;
		stagePtr[ i ] = NULL;
		[slotRetired[ i ] removeAllObjects];
		slotRetired[ i ] = nil;
	}
	for ( uint32_t i = 0; i < Q4M_UPLOAD_SLOTS; i++ ) {
		uploadStageCB[ i ] = nil;
		uploadStageBuf[ i ] = nil;
		uploadStagePtr[ i ] = NULL;
		uploadStageSize[ i ] = 0u;
		uploadStageCursor[ i ] = 0u;
	}
	uploadStageIdx = 0u;
	for ( uint32_t i = 0; i < Q4M_MAX_STATIC_BUFS; i++ ) {
		staticBufs[ i ] = nil;
	}
	for ( uint32_t i = 0; i < Q4M_MAX_TEXTURES; i++ ) {
		texSlots[ i ].pending = nil;
		texSlots[ i ].poolKey = nil;
		texSlots[ i ].baseTex = nil;
		texSlots[ i ].sampleTex = nil;
		texSlots[ i ].sampler = nil;
		texSlots[ i ].used = NO;
	}
	for ( uint32_t i = 0; i < Q4M_MAX_SAMPLERS; i++ ) {
		samplerCache[ i ].state = nil;
		samplerCache[ i ].used = NO;
	}
	samplerCount = 0u;
	uploadBlit = nil;
	uploadCB = nil;
	lastUploadCB = nil;
	uploadEvent = nil;
	blitFence = nil;
	whiteTex = nil;
	defaultSampler = nil;
	q4m_post_resize( self );
	postSamplerLinear = nil;
	postSamplerNearest = nil;
	lastPresentCB = nil;
	asyncPresentTex = nil;
	msaaColor = nil;
	msaaDepth = nil;
	msaaDepthMemorylessTex = nil;
	depth = nil;
	depthMemorylessTex = nil;
	layer = nil;
	queue = nil;
	device = nil;
	frameSem = nil;
	frameSemHeld = NO;
}

- (void)dealloc {
	[self releaseAllObjects];
	pthread_cond_destroy( &onWayCond );
	pthread_mutex_destroy( &onWayLock );
	pthread_cond_destroy( &asyncCond );
	pthread_mutex_destroy( &asyncLock );
}

@end

uint32_t q4m_device_clamp_samples( id<MTLDevice> dev, int requested ) {
	if ( !dev || requested <= 1 ) {
		return 1u;
	}
	if ( requested >= 4 && [dev supportsTextureSampleCount:4] ) {
		return 4u;
	}
	if ( requested >= 2 && [dev supportsTextureSampleCount:2] ) {
		return 2u;
	}
	return 1u;
}

static bool q4m_check_device_caps( id<MTLDevice> dev, char *outReason, int reasonLength ) {
	if ( !dev ) {
		if ( outReason != NULL && reasonLength > 0 ) {
			snprintf( outReason, static_cast<size_t>( reasonLength ),
				"q4m: MTLCreateSystemDefaultDevice returned nil" );
		}
		return false;
	}
	const char *devName = dev.name ? dev.name.UTF8String : "Apple Metal GPU";
	if ( ![dev supportsFamily:MTLGPUFamilyApple7] ) {
		if ( outReason != NULL && reasonLength > 0 ) {
			snprintf( outReason, static_cast<size_t>( reasonLength ),
				"q4m: Metal device '%s' missing required capability: MTLGPUFamilyApple7", devName );
		}
		return false;
	}
	if ( ![dev supportsFamily:MTLGPUFamilyMetal3] ) {
		if ( outReason != NULL && reasonLength > 0 ) {
			snprintf( outReason, static_cast<size_t>( reasonLength ),
				"q4m: Metal device '%s' missing required capability: MTLGPUFamilyMetal3", devName );
		}
		return false;
	}
	if ( !dev.supportsBCTextureCompression ) {
		if ( outReason != NULL && reasonLength > 0 ) {
			snprintf( outReason, static_cast<size_t>( reasonLength ),
				"q4m: Metal device '%s' missing required capability: supportsBCTextureCompression", devName );
		}
		return false;
	}
	return true;
}

static void q4m_update_layer_geometry( Q4MRuntime *m ) {
	if ( !m || !m->layer ) {
		return;
	}
	const uint32_t w = m->width > 0 ? m->width : 1u;
	const uint32_t h = m->height > 0 ? m->height : 1u;
	const CGSize targetSize = CGSizeMake( (CGFloat)w, (CGFloat)h );
	const CGSize currentSize = m->layer.drawableSize;
	if ( fabs( currentSize.width - targetSize.width ) > 0.5 ||
	     fabs( currentSize.height - targetSize.height ) > 0.5 ) {
		m->layer.drawableSize = targetSize;
	}
	if ( m->layer.bounds.size.height > 0.0 ) {
		const CGFloat scale = (CGFloat)h / m->layer.bounds.size.height;
		if ( scale > 0.0 && fabs( m->layer.contentsScale - scale ) > 0.001 ) {
			m->layer.contentsScale = scale;
		}
	} else if ( m->layer.contentsScale <= 0.0 ) {
		m->layer.contentsScale = 1.0;
	}
}

static id<MTLTexture> q4m_make_tex( id<MTLDevice> dev, MTLPixelFormat fmt, uint32_t w, uint32_t h,
                                    uint32_t sampleCount, MTLTextureUsage usage, MTLStorageMode storageMode ) {
	MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt
	                                                                                width:(NSUInteger)( w > 0 ? w : 1u )
	                                                                               height:(NSUInteger)( h > 0 ? h : 1u )
	                                                                            mipmapped:NO];
	if ( sampleCount > 1u ) {
		desc.textureType = MTLTextureType2DMultisample;
		desc.sampleCount = sampleCount;
	}
	desc.usage = usage;
	desc.storageMode = storageMode;
	return [dev newTextureWithDescriptor:desc];
}

static bool q4m_create_attachments( Q4MRuntime *m, char *outReason, int reasonLength ) {
	@autoreleasepool {
		for ( uint32_t i = 0; i < Q4M_FRAME_SLOTS; i++ ) {
			m->color[ i ] = nil;
			m->slotPresentTex[ i ] = nil;
		}
		m->asyncPresentTex = nil;
		m->depth = nil;
		m->depthMemorylessTex = nil;
		m->msaaColor = nil;
		m->msaaDepth = nil;
		m->msaaDepthMemorylessTex = nil;

		const MTLTextureUsage colorUsage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
		for ( uint32_t i = 0; i < Q4M_FRAME_SLOTS; i++ ) {
			m->color[ i ] = q4m_make_tex( m->device, m->colorFormat, m->width, m->height, 1u,
			                              colorUsage, MTLStorageModePrivate );
			if ( !m->color[ i ] ) {
				if ( outReason != NULL && reasonLength > 0 ) {
					snprintf( outReason, static_cast<size_t>( reasonLength ),
						"q4m: failed to allocate color[%u] (%ux%u)", i, m->width, m->height );
				}
				return false;
			}
			m->color[ i ].label = [NSString stringWithFormat:@"q4m.color[%u]", i];
		}

		m->depthMemoryless = Q4M_MemorylessDepthEnabled() ? YES : NO;
		m->depth = q4m_make_tex( m->device, m->depthFormat, m->width, m->height, 1u,
		                         MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, MTLStorageModePrivate );
		if ( !m->depth ) {
			if ( outReason != NULL && reasonLength > 0 ) {
				snprintf( outReason, static_cast<size_t>( reasonLength ),
					"q4m: failed to allocate depth (%ux%u)", m->width, m->height );
			}
			return false;
		}
		m->depth.label = @"q4m.depth";

		if ( m->depthMemoryless ) {
			m->depthMemorylessTex = q4m_make_tex( m->device, m->depthFormat, m->width, m->height, 1u,
			                                      MTLTextureUsageRenderTarget, MTLStorageModeMemoryless );
			if ( m->depthMemorylessTex ) {
				m->depthMemorylessTex.label = @"q4m.depth.memoryless";
			} else {
				m->depthMemoryless = NO;
			}
		}

		if ( m->samples > 1u ) {
			m->msaaColor = q4m_make_tex( m->device, m->colorFormat, m->width, m->height, m->samples,
			                             MTLTextureUsageRenderTarget, MTLStorageModePrivate );
			m->msaaDepth = q4m_make_tex( m->device, m->depthFormat, m->width, m->height, m->samples,
			                             MTLTextureUsageRenderTarget, MTLStorageModePrivate );
			if ( !m->msaaColor || !m->msaaDepth ) {
				m->msaaColor = nil;
				m->msaaDepth = nil;
				m->msaaDepthMemorylessTex = nil;
				m->samples = 1u;
			} else {
				m->msaaColor.label = @"q4m.msaa.color";
				m->msaaDepth.label = @"q4m.msaa.depth";
				if ( m->depthMemoryless ) {
					m->msaaDepthMemorylessTex = q4m_make_tex( m->device, m->depthFormat, m->width, m->height, m->samples,
					                                          MTLTextureUsageRenderTarget, MTLStorageModeMemoryless );
					if ( m->msaaDepthMemorylessTex ) {
						m->msaaDepthMemorylessTex.label = @"q4m.msaa.depth.memoryless";
					}
				}
			}
		}
	}
	return true;
}

void q4m_device_wait_all_command_buffers( Q4MRuntime *m ) {
	if ( !m ) {
		return;
	}
	q4m_buffers_flush_uploads( m, YES );
	if ( m->lastUploadCB ) {
		[m->lastUploadCB waitUntilCompleted];
		m->lastUploadCB = nil;
		m->uploadEventPending = 0u;
	}
	for ( uint32_t i = 0; i < Q4M_UPLOAD_SLOTS; i++ ) {
		if ( m->uploadStageCB[ i ] ) {
			[m->uploadStageCB[ i ] waitUntilCompleted];
			m->uploadStageCB[ i ] = nil;
		}
		m->uploadStageCursor[ i ] = 0u;
	}
	if ( m->frameSemHeld && m->frameSem ) {
		dispatch_semaphore_signal( m->frameSem );
		m->frameSemHeld = NO;
	}
	for ( uint32_t i = 0; i < Q4M_FRAME_SLOTS; i++ ) {
		id<MTLCommandBuffer> cb = m->slotGameCB[ i ];
		if ( cb ) {
			[cb waitUntilCompleted];
			m->slotGameCB[ i ] = nil;
		}
	}
	if ( m->frameSem ) {
		for ( uint32_t i = 0; i < Q4M_FRAME_SLOTS; i++ ) {
			dispatch_semaphore_wait( m->frameSem, DISPATCH_TIME_FOREVER );
		}
		for ( uint32_t i = 0; i < Q4M_FRAME_SLOTS; i++ ) {
			dispatch_semaphore_signal( m->frameSem );
		}
	}
	id<MTLCommandBuffer> presentCB = nil;
	pthread_mutex_lock( &m->asyncLock );
	presentCB = m->lastPresentCB;
	m->lastPresentCB = nil;
	pthread_mutex_unlock( &m->asyncLock );
	if ( presentCB ) {
		[presentCB waitUntilCompleted];
	}
}

void q4m_device_retire_object( Q4MRuntime *m, id obj ) {
	if ( !m || !obj ) {
		return;
	}
	NSMutableArray *list = m->slotRetired[ m->frameSlot % Q4M_FRAME_SLOTS ];
	if ( list ) {
		[list addObject:obj];
	}
}

bool Q4M_Backend_SelfTest( char *outSummary, int summaryLength ) {
	@autoreleasepool {
		id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
		if ( !q4m_check_device_caps( dev, outSummary, summaryLength ) ) {
			return false;
		}
		if ( outSummary != NULL && summaryLength > 0 ) {
			const char *name = dev.name ? dev.name.UTF8String : "Apple Metal GPU";
			snprintf( outSummary, static_cast<size_t>( summaryLength ),
				"%s (apple7+ metal3)", name );
		}
		return true;
	}
}

bool Q4M_Backend_FillCatalog( char *outId, int idSize, char *outName, int nameSize ) {
	@autoreleasepool {
		id<MTLDevice> dev = g_q4m ? g_q4m->device : MTLCreateSystemDefaultDevice();
		if ( !dev ) {
			return false;
		}
		const char *name = dev.name ? dev.name.UTF8String : "Apple Metal GPU";
		if ( outId != NULL && idSize > 0 ) {
			snprintf( outId, static_cast<size_t>( idSize ), "q4m-metal" );
		}
		if ( outName != NULL && nameSize > 0 ) {
			snprintf( outName, static_cast<size_t>( nameSize ), "%s", name );
		}
		return true;
	}
}

bool Q4M_Backend_Init( void *rawMetalLayer, int width, int height, int samples, int ringMegs,
                       bool offscreen, char *outReason, int reasonLength ) {
	@autoreleasepool {
		if ( g_q4m ) {
			Q4M_Backend_Shutdown();
		}

		id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
		if ( !q4m_check_device_caps( dev, outReason, reasonLength ) ) {
			return false;
		}

		id<MTLCommandQueue> queue = [dev newCommandQueue];
		if ( !queue ) {
			if ( outReason != NULL && reasonLength > 0 ) {
				snprintf( outReason, static_cast<size_t>( reasonLength ),
					"q4m: [MTLDevice newCommandQueue] returned nil" );
			}
			return false;
		}

		Q4MRuntime *m = [Q4MRuntime new];
		m->device = dev;
		m->queue = queue;
		m->frameSem = dispatch_semaphore_create( (long)Q4M_FRAME_SLOTS );
		m->width = width > 0 ? (uint32_t)width : 1280u;
		m->height = height > 0 ? (uint32_t)height : 720u;
		m->samples = q4m_device_clamp_samples( dev, samples );
		uint32_t initRingMegs = ringMegs >= 4 ? ( ringMegs <= 128 ? (uint32_t)ringMegs : 128u ) : 16u;
		if ( ( m->width >= 3840u || (uint64_t)m->width * (uint64_t)m->height >= 3840ull * 2000ull )
				&& initRingMegs < 64u ) {
			initRingMegs = 64u;
		}
		m->ringMegs = initRingMegs;
		m->debug = Q4M_DebugEnabled() ? YES : NO;
		m->uploadEvent = [dev newEvent];
		m->blitFence = [dev newFence];
		if ( !m->uploadEvent || !m->blitFence ) {
			if ( outReason != NULL && reasonLength > 0 ) {
				snprintf( outReason, static_cast<size_t>( reasonLength ),
					"q4m: failed to create Metal synchronization event/fence" );
			}
			[m releaseAllObjects];
			return false;
		}

		if ( offscreen || rawMetalLayer == NULL ) {
			m->offscreen = YES;
			m->layer = nil;
		} else {
			m->offscreen = NO;
			m->layer = (__bridge CAMetalLayer *)rawMetalLayer;
			m->layer.device = dev;
			m->layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
			m->layer.framebufferOnly = NO;
			m->layer.maximumDrawableCount = Q4M_FRAME_SLOTS;
			m->layer.presentsWithTransaction = NO;
			q4m_update_layer_geometry( m );
		}

		if ( !q4m_create_attachments( m, outReason, reasonLength ) ) {
			[m releaseAllObjects];
			return false;
		}
		if ( !q4m_buffers_init( m, m->ringMegs, outReason, reasonLength ) ) {
			[m releaseAllObjects];
			return false;
		}
		if ( !q4m_texture_init( m, outReason, reasonLength ) ) {
			q4m_buffers_shutdown( m );
			[m releaseAllObjects];
			return false;
		}
		if ( !q4m_pipeline_init( m, outReason, reasonLength ) ) {
			q4m_texture_shutdown( m );
			q4m_buffers_shutdown( m );
			[m releaseAllObjects];
			return false;
		}

		q4m_pipeline_warmup( m, m->samples );
		q4m_post_init( m );
		q4m_present_init( m );
		q4m_keylog_open_from_env();
		g_q4m = m;

		const char *devName = dev.name ? dev.name.UTF8String : "Apple Metal GPU";
		snprintf( s_q4mRendererName, sizeof( s_q4mRendererName ), "%s", devName );

		if ( m->debug || m->statsInterval > 0 || m->offscreen ) {
			Q4M_LogPrintf(
				"q4m: device=%s family=apple7+ metal3 mode=%s size=%ux%u samples=%u depth=%s ring=%uMB alloc_bytes=%llu presenter_threads=%d\n",
				s_q4mRendererName,
				m->offscreen ? "offscreen" : "layer",
				m->width,
				m->height,
				m->samples,
				m->depthMemoryless ? "memoryless" : "private",
				m->ringMegs,
				(unsigned long long)m->device.currentAllocatedSize,
				q4m_present_active_thread_count() );
		}
		return true;
	}
}

void Q4M_Backend_Shutdown( void ) {
	RB_ShutdownVideoCapture();
	@autoreleasepool {
		Q4MRuntime *m = g_q4m;
		if ( !m ) {
			return;
		}

		id<MTLDevice> dev = m->device;
		const BOOL verbose = ( m->debug || m->statsInterval > 0 || m->offscreen ) ? YES : NO;
		const uint64_t frames = m->framesRendered;
		const uint32_t psoAfterFrame1 = m->psoAfterFrame1;
		m->progSkip = Q4M_Programs_GetSkipCount();
		const uint64_t progSkip = m->progSkip;

		@autoreleasepool {
			q4m_present_shutdown( m );
			q4m_device_wait_all_command_buffers( m );
			q4m_present_log_stats_if_due( m, YES );
			q4m_trace_flush();
			q4m_trace_close();
			q4m_keylog_close();
			q4m_post_shutdown( m );
			q4m_texture_shutdown( m );
			q4m_buffers_shutdown( m );
			[m releaseAllObjects];
			g_q4m = nil;
			m = nil;
		}

		if ( verbose ) {
			Q4M_LogPrintf(
				"q4m: shutdown frames=%llu pso_after_frame1=%u prog_skip=%llu restarts=%llu alloc_bytes=%llu presenter_threads=%d\n",
				(unsigned long long)frames,
				psoAfterFrame1,
				(unsigned long long)progSkip,
				(unsigned long long)s_q4mRestarts,
				(unsigned long long)( dev ? dev.currentAllocatedSize : 0 ),
				q4m_present_active_thread_count() );
		}
	}
}

void Q4M_Backend_Resize( int width, int height ) {
	Q4MRuntime *m = g_q4m;
	if ( !m || !m->device || width <= 0 || height <= 0 ) {
		return;
	}
	const uint32_t newW = (uint32_t)width;
	const uint32_t newH = (uint32_t)height;
	if ( newW == m->width && newH == m->height ) {
		q4m_update_layer_geometry( m );
		return;
	}

	@autoreleasepool {
		q4m_present_async_pause( m );
		q4m_device_wait_all_command_buffers( m );
		m->width = newW;
		m->height = newH;
		char reason[ 256 ] = {};
		if ( !q4m_create_attachments( m, reason, sizeof( reason ) ) ) {
			Q4M_LogWarning( "%s", reason );
		}
		q4m_post_resize( m );
		q4m_update_layer_geometry( m );
		q4m_present_sync_display( m );
	}
}

void Q4M_Backend_SetSamples( int samples ) {
	Q4MRuntime *m = g_q4m;
	if ( !m || !m->device ) {
		return;
	}
	const uint32_t next = q4m_device_clamp_samples( m->device, samples );
	if ( next == m->samples ) {
		return;
	}
	@autoreleasepool {
		q4m_present_async_pause( m );
		q4m_device_wait_all_command_buffers( m );
		q4m_post_resize( m );
		m->samples = next;
		char reason[ 256 ] = {};
		if ( !q4m_create_attachments( m, reason, sizeof( reason ) ) ) {
			Q4M_LogWarning( "%s", reason );
		}
		q4m_pipeline_warmup( m, m->samples );
	}
}

int Q4M_Backend_GetSamples( void ) {
	Q4MRuntime *m = g_q4m;
	return ( m && m->samples > 1u ) ? (int)m->samples : 1;
}

void Q4M_Backend_WaitIdle( void ) {
	Q4MRuntime *m = g_q4m;
	if ( !m ) {
		return;
	}
	@autoreleasepool {
		q4m_present_async_pause( m );
		q4m_device_wait_all_command_buffers( m );
	}
}

void Q4M_Backend_RecordRestart( void ) {
	s_q4mRestarts++;
}

const char *Q4M_Backend_RendererString( void ) {
	return s_q4mRendererName;
}

int Q4M_Backend_RecommendedVideoMemoryMB( void ) {
	@autoreleasepool {
		id<MTLDevice> dev = g_q4m ? g_q4m->device : MTLCreateSystemDefaultDevice();
		if ( !dev ) {
			return 0;
		}
		const uint64_t bytes = (uint64_t)dev.recommendedMaxWorkingSetSize;
		if ( bytes == 0u ) {
			return 0;
		}
		uint64_t mb = bytes / ( 1024ull * 1024ull );
		if ( mb < 512ull ) {
			mb = 512ull;
		} else if ( mb > 256ull * 1024ull ) {
			mb = 256ull * 1024ull;
		}
		return (int)mb;
	}
}

#endif /* OPENQ4_RENDERER_MTL_MODULE */
