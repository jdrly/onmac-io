#include "mtl_local.h"

MtlRuntime *g_mtl = nil;

@implementation MtlRuntime

- (instancetype)init {
	if ( ( self = [super init] ) ) {
		pthread_mutex_init( &asyncLock, NULL );
		pthread_cond_init( &asyncCond, NULL );
		pthread_mutex_init( &onWayLock, NULL );
		pthread_cond_init( &onWayCond, NULL );
		statsLock = OS_UNFAIR_LOCK_INIT;
		displaySync = -1;
		renderScaleX = 1.0f;
		renderScaleY = 1.0f;
		clearColor = MTLClearColorMake( 0.0, 0.0, 0.0, 1.0 );
		clearDepth = 0.0;
		clearStencil = 0;
	}
	return self;
}

- (void)releaseAllObjects {
	uint32_t i;

	activeEncoder = nil;
	activeCB = nil;
	mtl_draw_reset_frame_state( self );
	mtl_pipeline_shutdown( self );
	mtl_image_shutdown( self );
	mtl_post_release_pipelines( self );
	vboBuf = nil;
	dummyVtxBuf = nil;
	for ( i = 0; i < MTL_FRAME_SLOTS; i++ ) {
		slotGameCB[i] = nil;
		geomBuf[i] = nil;
		visBuf[i] = nil;
		color[i] = nil;
		presentColor[i] = nil;
		slotPresentTex[i] = nil;
	}
	lastPresentCB = nil;
	asyncPresentTex = nil;
	bloomFusedTex = nil;
	bloomFused = NO;
	storageBuf = nil;
	depth = nil;
	msaaColor = nil;
	screenMapColor = nil;
	screenMapColorMsaa = nil;
	screenMapDepth = nil;
	capture = nil;
	for ( i = 0; i < MTL_BLOOM_IMAGES; i++ ) {
		bloom[i] = nil;
	}
	layer = nil;
	library = nil;
	metallibPath = nil;
	queue = nil;
	device = nil;
	frameSem = nil;
}

- (void)dealloc {
	[self releaseAllObjects];
	pthread_cond_destroy( &onWayCond );
	pthread_mutex_destroy( &onWayLock );
	pthread_cond_destroy( &asyncCond );
	pthread_mutex_destroy( &asyncLock );
}

@end

qboolean mtl_ui_neutral( void ) {
	if ( web_browserActive && web_browserActive->integer ) {
		return qtrue;
	}
	if ( r_colorCorrectActive && !r_colorCorrectActive->integer && !backEnd.frameHasWorld ) {
		return qtrue;
	}
	return qfalse;
}

static NSArray<NSString *> *mtl_candidate_metallib_paths( void ) {
	NSMutableArray<NSString *> *paths = [NSMutableArray array];
	const char *envPath = getenv( "QLM_METALLIB" );
	Dl_info info;

	if ( envPath && *envPath ) {
		[paths addObject:[NSString stringWithUTF8String:envPath]];
	}

	if ( dladdr( (const void *)&mtl_candidate_metallib_paths, &info ) && info.dli_fname && info.dli_fname[0] ) {
		NSString *dylibPath = [NSString stringWithUTF8String:info.dli_fname];
		NSString *dylibDir = [dylibPath stringByDeletingLastPathComponent];
		[paths addObject:[dylibDir stringByAppendingPathComponent:@"renderermtl.metallib"]];
		[paths addObject:[[dylibDir stringByDeletingLastPathComponent]
			stringByAppendingPathComponent:@"Resources/renderermtl.metallib"]];
	}

	NSBundle *bundle = [NSBundle mainBundle];
	if ( bundle ) {
		NSString *resPath = [bundle pathForResource:@"renderermtl" ofType:@"metallib"];
		if ( resPath ) {
			[paths addObject:resPath];
		}
		if ( bundle.executablePath ) {
			NSString *exeDir = [bundle.executablePath stringByDeletingLastPathComponent];
			[paths addObject:[exeDir stringByAppendingPathComponent:@"renderermtl.metallib"]];
			[paths addObject:[[exeDir stringByDeletingLastPathComponent]
				stringByAppendingPathComponent:@"Resources/renderermtl.metallib"]];
		}
	}

	return paths;
}

static os_unfair_lock s_libLock = OS_UNFAIR_LOCK_INIT;
static id<MTLDevice>  s_libDevice = nil;
static NSString      *s_libPath = nil;
static id<MTLLibrary> s_lib = nil;

static id<MTLLibrary> mtl_load_prebuilt_library( id<MTLDevice> dev,
                                                 NSString * __autoreleasing *outPath,
                                                 double *outLoadMs,
                                                 BOOL *outCached ) {
	double t0 = CACurrentMediaTime();
	NSFileManager *fm = [NSFileManager defaultManager];
	NSArray<NSString *> *candidates = mtl_candidate_metallib_paths();
	NSMutableString *tried = [NSMutableString string];

	if ( outLoadMs ) {
		*outLoadMs = 0.0;
	}
	if ( outCached ) {
		*outCached = NO;
	}

	for ( NSString *path in candidates ) {
		if ( tried.length > 0 ) {
			[tried appendString:@", "];
		}
		[tried appendString:path];

		if ( ![fm isReadableFileAtPath:path] ) {
			continue;
		}

		os_unfair_lock_lock( &s_libLock );
		if ( s_lib && s_libDevice == dev && s_libPath && [s_libPath isEqualToString:path] ) {
			id<MTLLibrary> cached = s_lib;
			NSString *cachedPath = s_libPath;
			os_unfair_lock_unlock( &s_libLock );
			if ( outPath ) {
				*outPath = cachedPath;
			}
			if ( outLoadMs ) {
				*outLoadMs = ( CACurrentMediaTime() - t0 ) * 1000.0;
			}
			if ( outCached ) {
				*outCached = YES;
			}
			return cached;
		}
		os_unfair_lock_unlock( &s_libLock );

		NSURL *url = [NSURL fileURLWithPath:path];
		NSError *err = nil;
		id<MTLLibrary> lib = [dev newLibraryWithURL:url error:&err];
		if ( !lib ) {
			NSData *raw = [NSData dataWithContentsOfURL:url];
			if ( raw && raw.length >= 4 && memcmp( raw.bytes, "MTLB", 4 ) == 0 ) {
				dispatch_data_t ddata = dispatch_data_create(
					raw.bytes, raw.length, dispatch_get_global_queue( QOS_CLASS_DEFAULT, 0 ),
					DISPATCH_DATA_DESTRUCTOR_DEFAULT );
				err = nil;
				lib = [dev newLibraryWithData:ddata error:&err];
			}
		}

		if ( lib ) {
			os_unfair_lock_lock( &s_libLock );
			s_libDevice = dev;
			s_libPath = [path copy];
			s_lib = lib;
			os_unfair_lock_unlock( &s_libLock );
			if ( outPath ) {
				*outPath = path;
			}
			if ( outLoadMs ) {
				*outLoadMs = ( CACurrentMediaTime() - t0 ) * 1000.0;
			}
			if ( outCached ) {
				*outCached = NO;
			}
			return lib;
		}

		ri.Printf( PRINT_WARNING, "renderermtl: failed loading metallib at %s: %s\n",
			path.UTF8String, err ? err.localizedDescription.UTF8String : "unknown error" );
	}

	ri.Error( ERR_FATAL, "renderermtl: prebuilt renderermtl.metallib not found (searched: %s)",
		tried.length ? tried.UTF8String : "<none>" );
	return nil;
}

void mtl_update_layer_geometry( MtlRuntime *m ) {
	if ( !m || !m->layer ) {
		return;
	}
	uint32_t w = m->windowWidth > 0 ? m->windowWidth : 1;
	uint32_t h = m->windowHeight > 0 ? m->windowHeight : 1;

	m->layer.drawableSize = CGSizeMake( (CGFloat)w, (CGFloat)h );
	if ( m->layer.bounds.size.height > 0.0 ) {
		CGFloat scale = (CGFloat)h / m->layer.bounds.size.height;
		if ( scale > 0.0 ) {
			m->layer.contentsScale = scale;
		}
	} else if ( m->layer.contentsScale <= 0.0 ) {
		m->layer.contentsScale = 1.0;
	}
}

static id<MTLTexture> mtl_make_tex_mode( id<MTLDevice> dev, MTLPixelFormat fmt, uint32_t w, uint32_t h,
                                         NSUInteger samples, MTLTextureUsage usage,
                                         MTLStorageMode storageMode ) {
	MTLTextureDescriptor *desc;
	uint32_t safeW = w > 0 ? w : 1;
	uint32_t safeH = h > 0 ? h : 1;

	if ( samples > 1 ) {
		desc = [MTLTextureDescriptor new];
		desc.textureType = MTLTextureType2DMultisample;
		desc.pixelFormat = fmt;
		desc.width = (NSUInteger)safeW;
		desc.height = (NSUInteger)safeH;
		desc.mipmapLevelCount = 1;
		desc.sampleCount = samples;
	} else {
		desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt
		                                                          width:(NSUInteger)safeW
		                                                         height:(NSUInteger)safeH
		                                                      mipmapped:NO];
	}
	desc.usage = usage;
	desc.storageMode = storageMode;
	return [dev newTextureWithDescriptor:desc];
}

static id<MTLTexture> mtl_make_tex( id<MTLDevice> dev, MTLPixelFormat fmt, uint32_t w, uint32_t h,
                                    NSUInteger samples, MTLTextureUsage usage ) {
	return mtl_make_tex_mode( dev, fmt, w, h, samples, usage, MTLStorageModePrivate );
}

static id<MTLTexture> mtl_make_depth_tex( id<MTLDevice> dev, MTLPixelFormat fmt, uint32_t w, uint32_t h,
                                          NSUInteger samples, BOOL *outMemoryless ) {
	const char *memlessEnv = getenv( "QLM_MEMORYLESS_DEPTH" );
	BOOL wantMemoryless = ( !memlessEnv || !*memlessEnv || strcmp( memlessEnv, "0" ) != 0 ) ? YES : NO;

	if ( wantMemoryless && [dev supportsFamily:MTLGPUFamilyApple1] ) {
		id<MTLTexture> tex = mtl_make_tex_mode( dev, fmt, w, h, samples,
		                                        MTLTextureUsageRenderTarget,
		                                        MTLStorageModeMemoryless );
		if ( tex ) {
			if ( outMemoryless ) {
				*outMemoryless = YES;
			}
			return tex;
		}
	}
	if ( outMemoryless ) {
		*outMemoryless = NO;
	}
	return mtl_make_tex_mode( dev, fmt, w, h, samples,
	                          MTLTextureUsageRenderTarget,
	                          MTLStorageModePrivate );
}

void mtl_destroy_attachments( MtlRuntime *m ) {
	uint32_t i;

	if ( !m ) {
		return;
	}
	for ( i = 0; i < MTL_FRAME_SLOTS; i++ ) {
		m->color[i] = nil;
		m->presentColor[i] = nil;
		m->slotPresentTex[i] = nil;
	}
	m->asyncPresentTex = nil;
	m->depth = nil;
	m->msaaColor = nil;
	m->screenMapColor = nil;
	m->screenMapColorMsaa = nil;
	m->screenMapDepth = nil;
	m->capture = nil;
	for ( i = 0; i < MTL_BLOOM_IMAGES; i++ ) {
		m->bloom[i] = nil;
	}
	m->bloomFusedTex = nil;
	m->bloomFused = NO;
	vk.capture.image = VK_NULL_HANDLE;
}

id<MTLTexture> mtl_ensure_present_color( MtlRuntime *m, uint32_t slot ) {
	if ( !m || !m->device || slot >= MTL_FRAME_SLOTS ) {
		return nil;
	}
	uint32_t w = m->windowWidth > 0 ? m->windowWidth : m->renderWidth;
	uint32_t h = m->windowHeight > 0 ? m->windowHeight : m->renderHeight;
	if ( w == 0 || h == 0 ) {
		return nil;
	}
	id<MTLTexture> tex = m->presentColor[slot];
	if ( tex && tex.width == (NSUInteger)w && tex.height == (NSUInteger)h ) {
		return tex;
	}
	tex = mtl_make_tex( m->device, MTLPixelFormatBGRA8Unorm, w, h, 1, MTLTextureUsageRenderTarget );
	if ( tex ) {
		tex.label = [NSString stringWithFormat:@"qlm.presentColor[%u]", slot];
	}
	m->presentColor[slot] = tex;
	return tex;
}

void mtl_create_attachments( MtlRuntime *m ) {
	uint32_t i;
	MTLTextureUsage rtRead = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;

	if ( !m || !m->device ) {
		return;
	}

	@autoreleasepool {
		mtl_destroy_attachments( m );

		m->renderWidth = (uint32_t)( glConfig.vidWidth > 0 ? glConfig.vidWidth : 640 );
		m->renderHeight = (uint32_t)( glConfig.vidHeight > 0 ? glConfig.vidHeight : 480 );
		m->windowWidth = (uint32_t)( gls.windowWidth > 0 ? gls.windowWidth : (int)m->renderWidth );
		m->windowHeight = (uint32_t)( gls.windowHeight > 0 ? gls.windowHeight : (int)m->renderHeight );
		m->captureWidth = (uint32_t)( gls.captureWidth > 0 ? gls.captureWidth : (int)m->renderWidth );
		m->captureHeight = (uint32_t)( gls.captureHeight > 0 ? gls.captureHeight : (int)m->renderHeight );
		m->screenMapWidth = MAX( m->renderWidth / 16u, 4u );
		m->screenMapHeight = MAX( m->renderHeight / 16u, 4u );

		for ( i = 0; i < MTL_FRAME_SLOTS; i++ ) {
			m->color[i] = mtl_make_tex( m->device, m->colorFormat, m->renderWidth, m->renderHeight, 1, rtRead );
			if ( !m->color[i] ) {
				ri.Error( ERR_FATAL, "renderermtl: failed to allocate color[%u] (%ux%u)",
					i, m->renderWidth, m->renderHeight );
			}
			m->color[i].label = [NSString stringWithFormat:@"qlm.color[%u]", i];
		}

		m->depth = mtl_make_depth_tex( m->device, m->depthFormat, m->renderWidth, m->renderHeight,
		                               m->msaaSamples, &m->depthMemoryless );
		if ( !m->depth ) {
			ri.Error( ERR_FATAL, "renderermtl: failed to allocate depth (%ux%u, %lux)",
				m->renderWidth, m->renderHeight, (unsigned long)m->msaaSamples );
		}
		m->depth.label = m->depthMemoryless ? @"qlm.depth.memoryless" : @"qlm.depth";

		if ( m->msaaActive && m->msaaSamples > 1 ) {
			m->msaaColor = mtl_make_tex( m->device, m->colorFormat, m->renderWidth, m->renderHeight,
			                             m->msaaSamples, MTLTextureUsageRenderTarget );
			if ( !m->msaaColor ) {
				ri.Error( ERR_FATAL, "renderermtl: failed to allocate msaaColor (%ux%u, %lux)",
					m->renderWidth, m->renderHeight, (unsigned long)m->msaaSamples );
			}
			m->msaaColor.label = @"qlm.msaaColor";
		}

		if ( vk.fboActive ) {
			m->screenMapColor = mtl_make_tex( m->device, m->colorFormat,
			                                  m->screenMapWidth, m->screenMapHeight, 1, rtRead );
			if ( m->screenMapColor ) {
				m->screenMapColor.label = @"qlm.screenMap.color";
			}
			if ( m->screenMapSamples > 1 ) {
				m->screenMapColorMsaa = mtl_make_tex( m->device, m->colorFormat,
				                                      m->screenMapWidth, m->screenMapHeight,
				                                      m->screenMapSamples, MTLTextureUsageRenderTarget );
				if ( m->screenMapColorMsaa ) {
					m->screenMapColorMsaa.label = @"qlm.screenMap.colorMsaa";
				}
			}
			m->screenMapDepth = mtl_make_depth_tex( m->device, m->depthFormat,
			                                        m->screenMapWidth, m->screenMapHeight,
			                                        m->screenMapSamples, &m->screenMapDepthMemoryless );
			if ( m->screenMapDepth ) {
				m->screenMapDepth.label = m->screenMapDepthMemoryless
					? @"qlm.screenMap.depth.memoryless"
					: @"qlm.screenMap.depth";
			}

			m->capture = mtl_make_tex( m->device, m->captureFormat,
			                           m->captureWidth, m->captureHeight, 1, rtRead );
			if ( !m->capture ) {
				ri.Error( ERR_FATAL, "renderermtl: failed to allocate capture (%ux%u)",
					m->captureWidth, m->captureHeight );
			}
			m->capture.label = @"qlm.capture";
			vk.capture.image = (__bridge VkImage)m->capture;

			if ( vk_bloom_wanted() ) {
				uint32_t bw = m->captureWidth;
				uint32_t bh = m->captureHeight;

				m->bloom[0] = mtl_make_tex( m->device, m->colorFormat, bw, bh, 1, rtRead );
				if ( m->bloom[0] ) {
					m->bloom[0].label = @"qlm.bloom[0]";
				}
				for ( i = 1; i < MTL_BLOOM_IMAGES; i += 2 ) {
					bw = MAX( bw / 2u, 1u );
					bh = MAX( bh / 2u, 1u );
					m->bloom[i + 0] = mtl_make_tex( m->device, m->colorFormat, bw, bh, 1, rtRead );
					m->bloom[i + 1] = mtl_make_tex( m->device, m->colorFormat, bw, bh, 1, rtRead );
					if ( m->bloom[i + 0] ) {
						m->bloom[i + 0].label = [NSString stringWithFormat:@"qlm.bloom[%u]", i];
					}
					if ( m->bloom[i + 1] ) {
						m->bloom[i + 1].label = [NSString stringWithFormat:@"qlm.bloom[%u]", i + 1];
					}
				}
			}
		}
	}
}

static NSUInteger mtl_pick_sample_count( id<MTLDevice> dev, int requested ) {
	NSUInteger s = 1;
	if ( requested >= 8 ) {
		s = 8;
	} else if ( requested >= 4 ) {
		s = 4;
	} else if ( requested >= 2 ) {
		s = 2;
	}
	while ( s > 1 && ![dev supportsTextureSampleCount:s] ) {
		s >>= 1;
	}
	return s;
}

void vk_initialize( void ) {
	@autoreleasepool {
		if ( g_mtl ) {
			vk_shutdown( REF_KEEP_WINDOW );
		}

		Com_Memset( &vk, 0, sizeof( vk ) );
		Com_Memset( &vk_world, 0, sizeof( vk_world ) );

		id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
		if ( !dev ) {
			ri.Error( ERR_FATAL, "renderermtl: MTLCreateSystemDefaultDevice returned nil" );
		}

		id<MTLCommandQueue> queue = [dev newCommandQueue];
		if ( !queue ) {
			ri.Error( ERR_FATAL, "renderermtl: newCommandQueue failed" );
		}

		NSString *libPath = nil;
		double libLoadMs = 0.0;
		BOOL libCached = NO;
		id<MTLLibrary> lib = mtl_load_prebuilt_library( dev, &libPath, &libLoadMs, &libCached );

		MtlRuntime *m = [MtlRuntime new];
		m->device = dev;
		m->queue = queue;
		m->library = lib;
		m->metallibPath = libPath;
		m->metallibLoadMs = libLoadMs;
		m->metallibCached = libCached;
		g_mtl = m;

		const char *offEnv = getenv( "QLM_OFFSCREEN" );
		const char *drvEnv = getenv( "SDL_VIDEODRIVER" );
		const char *debugEnv = getenv( "QLM_DEBUG" );
		const char *forcePresEnv = getenv( "QLM_FORCE_PRESENT_PASS" );
		const char *inplaceEnv = getenv( "QLM_INPLACE_GAMMA" );
		void *rawLayer = MTLimp_GetLayer();
		BOOL forceOff = ( ( offEnv && *offEnv && strcmp( offEnv, "0" ) != 0 ) ||
		                  ( drvEnv && Q_stricmp( drvEnv, "dummy" ) == 0 ) ) ? YES : NO;
		BOOL wantInplace = ( !inplaceEnv || !*inplaceEnv || strcmp( inplaceEnv, "0" ) != 0 ) ? YES : NO;
		m->debug = ( debugEnv && *debugEnv && strcmp( debugEnv, "0" ) != 0 ) ? YES : NO;
		m->forcePresentPass = ( forcePresEnv && *forcePresEnv && strcmp( forcePresEnv, "0" ) != 0 ) ? YES : NO;
		m->inplaceGammaEnabled = ( wantInplace && [m->device supportsFamily:MTLGPUFamilyApple1] ) ? YES : NO;

		if ( forceOff || rawLayer == NULL ) {
			m->offscreen = YES;
			m->layer = nil;
		} else {
			m->offscreen = NO;
			m->layer = (__bridge CAMetalLayer *)rawLayer;
			m->layer.device = m->device;
			m->layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
			m->layer.framebufferOnly = NO;
			m->layer.maximumDrawableCount = 3;
			m->layer.presentsWithTransaction = NO;
		}

		vk.fboActive = ( !r_fbo || r_fbo->integer ) ? qtrue : qfalse;
		vk.offscreenRender = m->offscreen ? qtrue : qfalse;

		if ( vk.fboActive && r_hdr && r_hdr->integer > 0 ) {
			m->colorFormat = MTLPixelFormatRGBA16Float;
			vk.color_format = VK_FORMAT_R16G16B16A16_SFLOAT;
		} else {
			m->colorFormat = MTLPixelFormatBGRA8Unorm;
			vk.color_format = VK_FORMAT_B8G8R8A8_UNORM;
		}
		m->captureFormat = MTLPixelFormatBGRA8Unorm;
		m->depthFormat = MTLPixelFormatDepth32Float_Stencil8;

		vk.present_format.format = VK_FORMAT_B8G8R8A8_UNORM;
		vk.capture_format = VK_FORMAT_B8G8R8A8_UNORM;
		vk.depth_format = VK_FORMAT_D32_SFLOAT_S8_UINT;

		if ( vk.fboActive && r_ext_multisample && r_ext_multisample->integer > 1 ) {
			m->msaaSamples = mtl_pick_sample_count( m->device, r_ext_multisample->integer );
			m->msaaActive = ( m->msaaSamples > 1 ) ? YES : NO;
		} else {
			m->msaaSamples = 1;
			m->msaaActive = NO;
		}
		m->screenMapSamples = mtl_pick_sample_count( m->device, 4 );

		vk.uniform_alignment = 256;
		vk.uniform_item_size = PAD( (uint32_t)sizeof( vkUniform_t ), vk.uniform_alignment );
		vk.storage_alignment = 256;
		vk.geometry_buffer_size = MTL_GEOM_BUFFER_DEFAULT;
		vk.maxBoundDescriptorSets = 8;
		vk.clearAttachment = qtrue;
		vk.fragmentStores = qtrue;
		vk.renderPassIndex = RENDER_PASS_MAIN;
		vk.device = (__bridge VkDevice)m->device;
		vk.vbo.vertex_buffer = VK_NULL_HANDLE;
		vk.screenMap.color_descriptor = (VkDescriptorSet)(uintptr_t)MTL_DESC_SCREENMAP_ID;

		if ( r_texturebits && r_texturebits->integer != 32 ) {
			ri.Cvar_Set( "r_texturebits", "32" );
		}

		mtl_pipeline_init( m );
		mtl_image_init( m );
		mtl_buffers_init( m );
		mtl_create_attachments( m );
		vk_update_attachment_descriptors();
		mtl_update_layer_geometry( m );
		mtl_post_build_pipelines( m );
		mtl_present_init( m );

		vk.active = qtrue;

		Q_strncpyz( glConfig.vendor_string, "Apple Inc.", sizeof( glConfig.vendor_string ) );
		Q_strncpyz( glConfig.renderer_string, m->device.name ? m->device.name.UTF8String : "Apple Metal GPU",
			sizeof( glConfig.renderer_string ) );
		Q_strncpyz( glConfig.version_string, "Metal 3.1 (renderermtl)", sizeof( glConfig.version_string ) );
		Q_strncpyz( glConfig.extensions_string, "MTL_native_renderermtl", sizeof( glConfig.extensions_string ) );
		glConfig.maxTextureSize = MAX_TEXTURE_SIZE;
		glConfig.numTextureUnits = MAX_TEXTURE_UNITS;
		glConfig.textureCompression = TC_NONE;
		glConfig.textureEnvAddAvailable = qtrue;

		ri.Cvar_Set( "r_gl_vendor", glConfig.vendor_string );
		ri.Cvar_Set( "r_gl_renderer", glConfig.renderer_string );

		Com_sprintf( vk.driverNote, sizeof( vk.driverNote ),
			"renderermtl: %s (%s, %ux%u, %u slots, shaders=%u, alloc=%.1f MB)\n",
			glConfig.renderer_string,
			m->offscreen ? "offscreen" : "layer",
			m->renderWidth, m->renderHeight,
			(unsigned int)MTL_FRAME_SLOTS,
			(unsigned int)mtl_shader_variant_count(),
			(double)m->device.currentAllocatedSize / ( 1024.0 * 1024.0 ) );

		ri.Printf( ( m->debug || m->statsInterval > 0 || m->offscreen ) ? PRINT_ALL : PRINT_DEVELOPER,
			"renderermtl: init complete device=\"%s\" mode=%s size=%ux%u metallib=%s metallib_load_ms=%.2fms metallib_cached=%d depth_storage=%s alloc_bytes=%llu presenter_threads=%d inplace_gamma=%d\n",
			glConfig.renderer_string,
			m->offscreen ? "offscreen" : "layer",
			m->renderWidth, m->renderHeight,
			m->metallibPath ? m->metallibPath.lastPathComponent.UTF8String : "<none>",
			m->metallibLoadMs,
			m->metallibCached ? 1 : 0,
			m->depthMemoryless ? "memoryless" : "private",
			(unsigned long long)m->device.currentAllocatedSize,
			mtl_present_active_thread_count(),
			m->inplaceGammaEnabled ? 1 : 0 );
	}
}

void vk_init_descriptors( void ) {
	vk_update_attachment_descriptors();
}

void vk_shutdown( refShutdownCode_t code ) {
	(void)code;

	@autoreleasepool {
		MtlRuntime *m = g_mtl;
		if ( !m ) {
			vk.cmd = NULL;
			vk.device = VK_NULL_HANDLE;
			vk.active = qfalse;
			return;
		}

		id<MTLDevice> dev = m->device;
		BOOL verboseShutdown = ( m->debug || m->statsInterval > 0 || m->offscreen ) ? YES : NO;
		uint64_t framesRendered = m->framesRendered;
		uint64_t drawCalls = m->drawCalls;
		uint64_t alphaUploads = m->alphaUploads;
		uint64_t videoUploads = m->videoUploads;
		uint64_t geomHighWater = m->geomHighWater;
		uint32_t psoTotal = m->psoCreatedTotal;
		uint32_t psoAfterFrame1 = m->psoCreatedAfterFrame1;
		uint64_t vboAllocs = m->vboAllocs;
		uint32_t vboBytes = m->vboBytesPeak ? m->vboBytesPeak : m->vboBytes;
		uint64_t vboDraws = m->vboDraws;
		uint64_t vboIboDraws = m->vboIboDraws;
		uint64_t vboIndices = m->vboIndices;
		uint64_t skyDraws = m->skyDraws;
		uint64_t fogDraws = m->fogDraws;
		uint64_t dlightDraws = m->dlightDraws;
		uint64_t qlBloomDraws = m->qlBloomDraws;
		uint64_t qlBloomFusedDraws = m->qlBloomFusedDraws;
		uint64_t classicBloomDraws = m->classicBloomDraws;
		uint64_t flareDots = m->flareDots;
		uint64_t screenMapPasses = m->screenMapPasses;
		uint64_t shadowDraws = m->shadowDraws;
		uint64_t staticTexUntracked = m->staticTexUntracked;
		uint64_t presentPassDraws = m->presentPassDraws;
		uint64_t presentPassBypass = m->presentPassBypass;
		uint64_t presentPassInplace = m->presentPassInplace;

		@autoreleasepool {
			mtl_present_shutdown( m );

			mtl_buffers_shutdown( m );

			mtl_present_log_stats_if_due( m, YES );
			mtl_trace_flush();
			mtl_trace_close();

			mtl_destroy_attachments( m );
			[m releaseAllObjects];
			g_mtl = nil;
			m = nil;
		}

		vk.cmd = NULL;
		vk.device = VK_NULL_HANDLE;
		vk.active = qfalse;

		ri.Printf( verboseShutdown ? PRINT_ALL : PRINT_DEVELOPER,
			"renderermtl: shutdown complete alloc_bytes=%llu presenter_threads=%d "
			"frames=%llu draws=%llu alpha_uploads=%llu video_uploads=%llu "
			"pso_total=%u pso_after_frame1=%u geom_max=%llu "
			"vbo_allocs=%llu vbo_bytes=%u vbo_draws=%llu vbo_ibo_draws=%llu vbo_idx=%llu "
			"sky_draws=%llu fog_draws=%llu dlight_draws=%llu "
			"ql_bloom=%llu ql_bloom_fused=%llu classic_bloom=%llu "
			"flare_dots=%llu screenmap_passes=%llu shadow_draws=%llu static_tex_untracked=%llu "
			"present_pass=%llu present_bypass=%llu present_inplace=%llu\n",
			(unsigned long long)( dev ? dev.currentAllocatedSize : 0 ),
			mtl_present_active_thread_count(),
			(unsigned long long)framesRendered,
			(unsigned long long)drawCalls,
			(unsigned long long)alphaUploads,
			(unsigned long long)videoUploads,
			psoTotal,
			psoAfterFrame1,
			(unsigned long long)geomHighWater,
			(unsigned long long)vboAllocs,
			(unsigned int)vboBytes,
			(unsigned long long)vboDraws,
			(unsigned long long)vboIboDraws,
			(unsigned long long)vboIndices,
			(unsigned long long)skyDraws,
			(unsigned long long)fogDraws,
			(unsigned long long)dlightDraws,
			(unsigned long long)qlBloomDraws,
			(unsigned long long)qlBloomFusedDraws,
			(unsigned long long)classicBloomDraws,
			(unsigned long long)flareDots,
			(unsigned long long)screenMapPasses,
			(unsigned long long)shadowDraws,
			(unsigned long long)staticTexUntracked,
			(unsigned long long)presentPassDraws,
			(unsigned long long)presentPassBypass,
			(unsigned long long)presentPassInplace );
	}
}

void vk_release_resources( void ) {
	uint32_t i;

	if ( !g_mtl || !vk.active ) {
		return;
	}
	vk_wait_idle();

	mtl_draw_reset_frame_state( g_mtl );
	mtl_pipeline_release_world( g_mtl );
	g_mtl->vboBuf = nil;
	g_mtl->vboBytes = 0;
	vk.vbo.vertex_buffer = VK_NULL_HANDLE;
	Com_Memset( &vk_world, 0, sizeof( vk_world ) );
	for ( i = 0; i < MTL_FRAME_SLOTS; i++ ) {
		g_mtl->tess[i].vertex_buffer_offset = 0;
		g_mtl->tess[i].uniform_read_offset = 0;
	}
	Com_Memset( &vk.stats, 0, sizeof( vk.stats ) );
}

void vk_window_resized( void ) {
	MtlRuntime *m = g_mtl;
	if ( !m || !m->device ) {
		return;
	}

	@autoreleasepool {
		mtl_present_async_pause( m );
		vk_wait_idle();
		mtl_create_attachments( m );
		vk_update_attachment_descriptors();
		mtl_update_layer_geometry( m );
		mtl_present_sync_display( m );
		mtl_post_build_pipelines( m );
	}
}

qboolean vk_swapchain_ready( void ) {
	return ( g_mtl && vk.active ) ? qtrue : qfalse;
}

void vk_low_latency_input( void ) {
}

void vk_low_latency_flash( void ) {
}

const char *vk_format_string( VkFormat format ) {
	switch ( format ) {
		case VK_FORMAT_B8G8R8A8_UNORM:        return "BGRA8_UNORM";
		case VK_FORMAT_R8G8B8A8_UNORM:        return "RGBA8_UNORM";
		case VK_FORMAT_R8G8B8_UNORM:          return "RGB8_UNORM";
		case VK_FORMAT_B4G4R4A4_UNORM_PACK16: return "BGRA4_UNORM";
		case VK_FORMAT_A1R5G5B5_UNORM_PACK16: return "A1RGB5_UNORM";
		case VK_FORMAT_R16G16B16A16_SFLOAT:   return "RGBA16_SFLOAT";
		case VK_FORMAT_D32_SFLOAT:            return "D32_SFLOAT";
		case VK_FORMAT_D24_UNORM_S8_UINT:     return "D24_UNORM_S8_UINT";
		case VK_FORMAT_D32_SFLOAT_S8_UINT:    return "D32_SFLOAT_S8_UINT";
		default:                              return "UNDEFINED";
	}
}
