/*
 * mtl_device.m - Metal device, uncapped command queue, prebuilt q1mtl.metallib loader,
 * CAMetalLayer configuration, 3-slot off-screen color ring, memoryless Depth32Float_Stencil8,
 * frame synchronization, and vid_restart / vid_reload lifecycle.
 * Provenance: forked from renderermtl/mtl_device.m and renderermtl/mtl_buffers.m at commit 68ba090.
 * License: LGPL-2.1-or-later (combined into ezQuake under GPL-2.0-or-later).
 */

#include "mtl_local.h"

Q1MRuntime *g_q1m = nil;

static os_unfair_lock s_libLock = OS_UNFAIR_LOCK_INIT;
static id<MTLDevice>  s_device = nil;
static id<MTLDevice>  s_libDevice = nil;
static NSString      *s_libPath = nil;
static id<MTLLibrary> s_lib = nil;
static float          s_clearColor[4] = { 0.0f, 0.0f, 0.0f, 1.0f };

@implementation Q1MRuntime

- (instancetype)init {
	if ((self = [super init])) {
		pthread_mutex_init(&onWayLock, NULL);
		pthread_cond_init(&onWayCond, NULL);
		pthread_mutex_init(&asyncLock, NULL);
		pthread_cond_init(&asyncCond, NULL);
		statsLock = OS_UNFAIR_LOCK_INIT;
		displaySync = -1;
		sampleCount = 1u;
		clearColor = MTLClearColorMake(
			(double)s_clearColor[0],
			(double)s_clearColor[1],
			(double)s_clearColor[2],
			(double)s_clearColor[3]);
		clearDepth = 1.0;
		clearStencil = 0;
		for (uint32_t i = 0; i < Q1M_FRAME_SLOTS; i++) {
			slotRetired[i] = [NSMutableArray array];
		}
	}
	return self;
}

- (void)releaseAllObjects {
	uint32_t i;

	activeEncoder = nil;
	activeBlitEncoder = nil;
	activeCB = nil;
	for (i = 0; i < Q1M_FRAME_SLOTS; i++) {
		slotBlit[i] = nil;
		slotGameCB[i] = nil;
		color[i] = nil;
		presentColor[i] = nil;
		slotPresentTex[i] = nil;
		fbStdColor[i] = nil;
		fbHudColor[i] = nil;
		uploadBuf[i] = nil;
		uploadBufSize[i] = 0;
		uploadBufOffset[i] = 0;
		transientVtxBuf[i] = nil;
		transientVtxSize[i] = 0;
		transientVtxOffset[i] = 0;
		[slotRetired[i] removeAllObjects];
		slotRetired[i] = nil;
	}
	fbStdMSColor = nil;
	fbStdDepth = nil;
	fbWorldNormals = nil;
	fbWorldNormalsMS = nil;
	mainStoredDepth = nil;
	lastPresentCB = nil;
	asyncPresentTex = nil;
	fallbackWhiteTex = nil;
	fallbackWhiteArrayTex = nil;
	fallbackWhiteCubeTex = nil;
	fallbackSurfacesBuf = nil;
	depth = nil;
	layer = nil;
	library = nil;
	metallibPath = nil;
	presentQueue = nil;
	renderReady = nil;
	queue = nil;
	device = nil;
	frameSem = nil;
}

- (void)dealloc {
	[self releaseAllObjects];
	pthread_cond_destroy(&onWayCond);
	pthread_mutex_destroy(&onWayLock);
	pthread_cond_destroy(&asyncCond);
	pthread_mutex_destroy(&asyncLock);
}

@end

static NSArray<NSString *> *q1m_candidate_metallib_paths(void)
{
	NSMutableArray<NSString *> *paths = [NSMutableArray array];
	const char *envPath = getenv("Q1M_METALLIB");
	Dl_info info;

	if (envPath && *envPath) {
		[paths addObject:[NSString stringWithUTF8String:envPath]];
	}

	if (dladdr((const void *)&q1m_candidate_metallib_paths, &info) && info.dli_fname && info.dli_fname[0]) {
		NSString *binPath = [NSString stringWithUTF8String:info.dli_fname];
		NSString *binDir = [binPath stringByDeletingLastPathComponent];
		[paths addObject:[binDir stringByAppendingPathComponent:@"q1mtl.metallib"]];
		[paths addObject:[[binDir stringByDeletingLastPathComponent]
			stringByAppendingPathComponent:@"Resources/q1mtl.metallib"]];
	}

	NSBundle *bundle = [NSBundle mainBundle];
	if (bundle) {
		NSString *resPath = [bundle pathForResource:@"q1mtl" ofType:@"metallib"];
		if (resPath) {
			[paths addObject:resPath];
		}
		if (bundle.executablePath) {
			NSString *exeDir = [bundle.executablePath stringByDeletingLastPathComponent];
			[paths addObject:[exeDir stringByAppendingPathComponent:@"q1mtl.metallib"]];
			[paths addObject:[[exeDir stringByDeletingLastPathComponent]
				stringByAppendingPathComponent:@"Resources/q1mtl.metallib"]];
		}
	}

	return paths;
}

static id<MTLLibrary> q1m_load_prebuilt_library(id<MTLDevice> dev,
                                                NSString * __autoreleasing *outPath,
                                                double *outLoadMs,
                                                BOOL *outCached)
{
	double t0 = CACurrentMediaTime();
	NSFileManager *fm = [NSFileManager defaultManager];
	NSArray<NSString *> *candidates = q1m_candidate_metallib_paths();
	NSMutableString *tried = [NSMutableString string];

	if (outLoadMs) {
		*outLoadMs = 0.0;
	}
	if (outCached) {
		*outCached = NO;
	}

	for (NSString *path in candidates) {
		if (tried.length > 0) {
			[tried appendString:@", "];
		}
		[tried appendString:path];

		if (![fm isReadableFileAtPath:path]) {
			continue;
		}

		os_unfair_lock_lock(&s_libLock);
		if (s_lib && s_libDevice == dev && s_libPath && [s_libPath isEqualToString:path]) {
			id<MTLLibrary> cached = s_lib;
			NSString *cachedPath = s_libPath;
			os_unfair_lock_unlock(&s_libLock);
			if (outPath) {
				*outPath = cachedPath;
			}
			if (outLoadMs) {
				*outLoadMs = (CACurrentMediaTime() - t0) * 1000.0;
			}
			if (outCached) {
				*outCached = YES;
			}
			return cached;
		}
		os_unfair_lock_unlock(&s_libLock);

		NSURL *url = [NSURL fileURLWithPath:path];
		NSError *err = nil;
		id<MTLLibrary> lib = [dev newLibraryWithURL:url error:&err];
		if (!lib) {
			NSData *raw = [NSData dataWithContentsOfURL:url];
			if (raw && raw.length >= 4 && memcmp(raw.bytes, "MTLB", 4) == 0) {
				dispatch_data_t ddata = dispatch_data_create(
					raw.bytes, raw.length, dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0),
					DISPATCH_DATA_DESTRUCTOR_DEFAULT);
				err = nil;
				lib = [dev newLibraryWithData:ddata error:&err];
			}
		}

		if (lib) {
			os_unfair_lock_lock(&s_libLock);
			s_libDevice = dev;
			s_libPath = [path copy];
			s_lib = lib;
			os_unfair_lock_unlock(&s_libLock);
			if (outPath) {
				*outPath = path;
			}
			if (outLoadMs) {
				*outLoadMs = (CACurrentMediaTime() - t0) * 1000.0;
			}
			if (outCached) {
				*outCached = NO;
			}
			return lib;
		}

		fprintf(stderr, "q1mtl: failed loading metallib at %s: %s\n",
			path.UTF8String, err ? err.localizedDescription.UTF8String : "unknown error");
	}

	Sys_Error("q1mtl: prebuilt q1mtl.metallib not found (searched: %s)",
		tried.length ? tried.UTF8String : "<none>");
	return nil;
}

void q1m_device_update_layer_geometry(Q1MRuntime *m)
{
	int winW = 0, winH = 0;

	if (!m || !m->layer) {
		return;
	}
	q1m_sdl_get_window_points(&winW, &winH);
	m->windowWidth = (uint32_t)(winW > 0 ? winW : (int)m->renderWidth);
	m->windowHeight = (uint32_t)(winH > 0 ? winH : (int)m->renderHeight);

	uint32_t w = m->renderWidth > 0 ? m->renderWidth : 1u;
	uint32_t h = m->renderHeight > 0 ? m->renderHeight : 1u;
	m->layer.drawableSize = CGSizeMake((CGFloat)w, (CGFloat)h);

	float scale = q1m_sdl_get_backing_scale();
	if (scale > 0.0f) {
		m->layer.contentsScale = (CGFloat)scale;
	}
	else if (m->layer.bounds.size.height > 0.0) {
		CGFloat boundScale = (CGFloat)h / m->layer.bounds.size.height;
		if (boundScale > 0.0) {
			m->layer.contentsScale = boundScale;
		}
	}
	else if (m->layer.contentsScale <= 0.0) {
		m->layer.contentsScale = 1.0;
	}
}

static id<MTLTexture> q1m_make_tex_mode(id<MTLDevice> dev, MTLPixelFormat fmt,
                                        uint32_t w, uint32_t h,
                                        MTLTextureUsage usage,
                                        MTLStorageMode storageMode)
{
	uint32_t safeW = w > 0 ? w : 1u;
	uint32_t safeH = h > 0 ? h : 1u;
	MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt
	                                                                                width:(NSUInteger)safeW
	                                                                               height:(NSUInteger)safeH
	                                                                            mipmapped:NO];
	desc.usage = usage;
	desc.storageMode = storageMode;
	return [dev newTextureWithDescriptor:desc];
}

static id<MTLTexture> q1m_make_depth_tex(id<MTLDevice> dev, MTLPixelFormat fmt,
                                         uint32_t w, uint32_t h,
                                         BOOL *outMemoryless)
{
	const char *memlessEnv = getenv("Q1M_MEMORYLESS_DEPTH");
	BOOL wantMemoryless = (!memlessEnv || !*memlessEnv || strcmp(memlessEnv, "0") != 0) ? YES : NO;

	if (wantMemoryless && [dev supportsFamily:MTLGPUFamilyApple1]) {
		id<MTLTexture> tex = q1m_make_tex_mode(dev, fmt, w, h,
		                                       MTLTextureUsageRenderTarget,
		                                       MTLStorageModeMemoryless);
		if (tex) {
			if (outMemoryless) {
				*outMemoryless = YES;
			}
			return tex;
		}
	}
	if (outMemoryless) {
		*outMemoryless = NO;
	}
	return q1m_make_tex_mode(dev, fmt, w, h,
	                         MTLTextureUsageRenderTarget,
	                         MTLStorageModePrivate);
}

void q1m_device_destroy_attachments(Q1MRuntime *m)
{
	uint32_t i;

	if (!m) {
		return;
	}
	for (i = 0; i < Q1M_FRAME_SLOTS; i++) {
		m->color[i] = nil;
		m->presentColor[i] = nil;
		m->slotPresentTex[i] = nil;
		m->fbStdColor[i] = nil;
		m->fbHudColor[i] = nil;
	}
	m->fbStdMSColor = nil;
	m->fbStdDepth = nil;
	m->fbWorldNormals = nil;
	m->fbWorldNormalsMS = nil;
	m->mainStoredDepth = nil;
	m->fbStdValid = NO;
	m->fbHudValid = NO;
	m->worldNormalsActive = NO;
	m->worldNormalsWidth = 0;
	m->worldNormalsHeight = 0;
	m->asyncPresentTex = nil;
	m->depth = nil;
}

void q1m_device_create_attachments(Q1MRuntime *m, uint32_t w, uint32_t h)
{
	uint32_t i;
	MTLTextureUsage rtRead = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;

	if (!m || !m->device) {
		return;
	}

	@autoreleasepool {
		q1m_device_destroy_attachments(m);

		m->renderWidth = w > 0 ? w : 640u;
		m->renderHeight = h > 0 ? h : 480u;
		m->activeTarget = Q1M_TARGET_MAIN;
		m->activeRTWidth = m->renderWidth;
		m->activeRTHeight = m->renderHeight;
		m->activeColorFormat = m->colorFormat;
		m->activeColor1Format = MTLPixelFormatInvalid;
		m->activeDepthFormat = m->depthFormat;
		m->activeSampleCount = 1u;
		m->hasSubmittedFrame = NO;

		for (i = 0; i < Q1M_FRAME_SLOTS; i++) {
			m->color[i] = q1m_make_tex_mode(m->device, m->colorFormat,
			                                m->renderWidth, m->renderHeight,
			                                rtRead, MTLStorageModePrivate);
			if (!m->color[i]) {
				Sys_Error("q1mtl: failed to allocate color[%u] (%ux%u)",
					i, m->renderWidth, m->renderHeight);
			}
			m->color[i].label = [NSString stringWithFormat:@"q1m.color[%u]", i];
		}

		m->depth = q1m_make_depth_tex(m->device, m->depthFormat,
		                              m->renderWidth, m->renderHeight,
		                              &m->depthMemoryless);
		if (!m->depth) {
			Sys_Error("q1mtl: failed to allocate depth (%ux%u)",
				m->renderWidth, m->renderHeight);
		}
		m->depth.label = m->depthMemoryless ? @"q1m.depth.memoryless" : @"q1m.depth";
	}
}

static void q1m_device_wait_last_present(Q1MRuntime *m)
{
	id<MTLCommandBuffer> blits[Q1M_FRAME_SLOTS];

	if (!m) {
		return;
	}
	pthread_mutex_lock(&m->asyncLock);
	id<MTLCommandBuffer> cb = m->lastPresentCB;
	m->lastPresentCB = nil;
	for (uint32_t slot = 0; slot < Q1M_FRAME_SLOTS; ++slot) {
		blits[slot] = m->slotBlit[slot];
		m->slotBlit[slot] = nil;
	}
	pthread_mutex_unlock(&m->asyncLock);

	[cb waitUntilCompleted];
	for (uint32_t slot = 0; slot < Q1M_FRAME_SLOTS; ++slot) {
		[blits[slot] waitUntilCompleted];
	}
}

void q1m_device_wait_idle(Q1MRuntime *m)
{
	uint32_t i;

	if (!m) {
		return;
	}
	for (i = 0; i < Q1M_FRAME_SLOTS; i++) {
		id<MTLCommandBuffer> cb = m->slotGameCB[i];
		m->slotGameCB[i] = nil;
		if (cb) {
			[cb waitUntilCompleted];
		}
	}
	q1m_device_wait_last_present(m);
}

static void q1m_device_drain_and_balance(Q1MRuntime *m)
{
	uint32_t i;

	if (!m) {
		return;
	}
	q1m_device_end_render_pass(m, NO, NO);
	q1m_device_end_blit_pass(m);
	m->activeCB = nil;
	m->frameActive = NO;
	if (m->frameSemHeld && m->frameSem) {
		dispatch_semaphore_signal(m->frameSem);
		m->frameSemHeld = NO;
	}

	q1m_device_wait_idle(m);

	if (m->frameSem) {
		for (i = 0; i < Q1M_FRAME_SLOTS; i++) {
			dispatch_semaphore_wait(m->frameSem, DISPATCH_TIME_FOREVER);
		}
		for (i = 0; i < Q1M_FRAME_SLOTS; i++) {
			dispatch_semaphore_signal(m->frameSem);
		}
	}
}

void q1m_device_set_clear_color(float r, float g, float b, float a)
{
	s_clearColor[0] = r;
	s_clearColor[1] = g;
	s_clearColor[2] = b;
	s_clearColor[3] = a;
	if (g_q1m) {
		g_q1m->clearColor = MTLClearColorMake((double)r, (double)g, (double)b, (double)a);
	}
}

void q1m_device_retire_object(Q1MRuntime *m, id obj)
{
	if (!m || !obj) {
		return;
	}
	uint32_t slot = m->frameSlot % Q1M_FRAME_SLOTS;
	if (m->slotRetired[slot]) {
		[m->slotRetired[slot] addObject:obj];
	}
}

void q1m_device_clear_surface(Q1MRuntime *m, qbool clear_color)
{
	if (!m) {
		return;
	}
	m->pendingClearDepth = YES;
	m->pendingClearStencil = YES;
	if (clear_color) {
		m->pendingClearColor = YES;
		m->explicitClearColor = YES;
		m->frameHasWork = YES;
		if (m->activeEncoder) {
			q1m_device_end_render_pass(m, NO, NO);
		}
	}
	else if (m->activeEncoder) {
		q1m_device_end_render_pass(m, NO, NO);
	}
}

void q1m_device_begin_frame(Q1MRuntime *m)
{
	if (!m || !m->queue) {
		return;
	}
	if (m->frameActive) {
		return;
	}

	@autoreleasepool {
		q1m_fb_sync_config(m);
		q1m_pipeline_flush_pending_recompile(m);

		dispatch_semaphore_wait(m->frameSem, DISPATCH_TIME_FOREVER);
		m->frameSemHeld = YES;

		uint32_t slot = m->frameSlot;
		if (m->slotGameCB[slot]) {
			[m->slotGameCB[slot] waitUntilCompleted];
			m->slotGameCB[slot] = nil;
		}
		if (m->renderReady) {
			pthread_mutex_lock(&m->asyncLock);
			if (slot == m->asyncSlot) {
				m->asyncPresentTex = nil;
			}
			id<MTLCommandBuffer> blit = m->slotBlit[slot];
			m->slotBlit[slot] = nil;
			pthread_mutex_unlock(&m->asyncLock);
			[blit waitUntilCompleted];
		}
		[m->slotRetired[slot] removeAllObjects];
		q1m_buffers_begin_slot(m, slot);
		q1m_texture_begin_slot(m, slot);
		m->slotPresentTex[slot] = nil;
		m->slotSubmitTime[slot] = 0.0;
		m->frameBeginTime = CACurrentMediaTime();

		m->activeCB = [m->queue commandBuffer];
		if (!m->activeCB) {
			dispatch_semaphore_signal(m->frameSem);
			m->frameSemHeld = NO;
			return;
		}
		_Static_assert(Q1M_FRAME_SLOTS == 3, "kFrameLabels expects 3 frame slots");
		static NSString *const kFrameLabels[Q1M_FRAME_SLOTS] = {
			@"q1m.frame[0]", @"q1m.frame[1]", @"q1m.frame[2]"
		};
		m->activeCB.label = kFrameLabels[slot % Q1M_FRAME_SLOTS];
		m->activeEncoder = nil;
		m->activeBlitEncoder = nil;
		m->encDepthMemoryless = NO;
		m->encColorMSMemoryless = NO;
		m->encHasDepth = NO;
		m->colorDrawn = NO;
		m->frameHasWork = NO;
		m->frameRenderEncoders = 0;
		m->hasBlitWork = NO;
		m->cbDirty = NO;
		m->explicitClearColor = NO;
		m->pendingClearColor = YES;
		m->pendingClearDepth = YES;
		m->pendingClearStencil = YES;
		m->frameActive = YES;
		q1m_fb_begin_frame(m);
	}
}

id<MTLRenderCommandEncoder> q1m_device_ensure_render_pass(Q1MRuntime *m)
{
	if (!m || !m->activeCB) {
		return nil;
	}
	if (m->activeEncoder) {
		return m->activeEncoder;
	}
	q1m_device_end_blit_pass(m);

	@autoreleasepool {
		uint32_t slot = m->frameSlot;
		MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
		BOOL depthMemless = NO;
		BOOL hasDepth = NO;
		BOOL colorMSMemless = NO;

		if (m->activeTarget == Q1M_TARGET_FB_HUD && m->fbHudValid && m->fbHudColor[slot]) {
			BOOL clearNow = (!m->fbHudColorDrawn || m->pendingClearFbHud) ? YES : NO;
			rpd.colorAttachments[0].texture = m->fbHudColor[slot];
			rpd.colorAttachments[0].loadAction = clearNow ? MTLLoadActionClear : MTLLoadActionLoad;
			rpd.colorAttachments[0].clearColor = MTLClearColorMake(0.0, 0.0, 0.0, 0.0);
			rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
			m->pendingClearFbHud = NO;
			m->fbHudColorDrawn = YES;
			m->frameHasWork = YES;
		}
		else if (m->activeTarget == Q1M_TARGET_FB_STD && m->fbStdValid && m->fbStdColor[slot] && m->fbStdDepth) {
			BOOL clearColorNow = (!m->fbStdColorDrawn || m->pendingClearColor) ? YES : NO;
			depthMemless = m->fbStdDepthMemoryless;
			hasDepth = YES;

			if (m->fbStdSamples > 1u && m->fbStdMSColor) {
				colorMSMemless = m->fbStdMSMemoryless;
				if (colorMSMemless && !clearColorNow) {
					if (!m->fbStdSplit) {
						fprintf(stderr, "q1mtl: fbStd split, keeping resolved color and switching to stored MSAA next frame\n");
						m->fbStdSplit = YES;
					}
					return nil;
				}
				rpd.colorAttachments[0].texture = m->fbStdMSColor;
				rpd.colorAttachments[0].resolveTexture = m->fbStdColor[slot];
				rpd.colorAttachments[0].loadAction = (colorMSMemless || clearColorNow) ? MTLLoadActionClear : MTLLoadActionLoad;
				rpd.colorAttachments[0].clearColor = m->clearColor;
				rpd.colorAttachments[0].storeAction = colorMSMemless
					? MTLStoreActionMultisampleResolve
					: MTLStoreActionStoreAndMultisampleResolve;
			}
			else {
				rpd.colorAttachments[0].texture = m->fbStdColor[slot];
				rpd.colorAttachments[0].loadAction = clearColorNow ? MTLLoadActionClear : MTLLoadActionLoad;
				rpd.colorAttachments[0].clearColor = m->clearColor;
				rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
			}

			if (m->worldNormalsActive && m->fbWorldNormals) {
				if (m->fbStdSamples > 1u && m->fbWorldNormalsMS) {
					rpd.colorAttachments[1].texture = m->fbWorldNormalsMS;
					rpd.colorAttachments[1].resolveTexture = m->fbWorldNormals;
					rpd.colorAttachments[1].loadAction = MTLLoadActionClear;
					rpd.colorAttachments[1].clearColor = MTLClearColorMake(0.0, 0.0, 0.0, 0.0);
					rpd.colorAttachments[1].storeAction = MTLStoreActionMultisampleResolve;
				}
				else {
					rpd.colorAttachments[1].texture = m->fbWorldNormals;
					rpd.colorAttachments[1].loadAction = MTLLoadActionClear;
					rpd.colorAttachments[1].clearColor = MTLClearColorMake(0.0, 0.0, 0.0, 0.0);
					rpd.colorAttachments[1].storeAction = MTLStoreActionStore;
				}
			}

			rpd.depthAttachment.texture = m->fbStdDepth;
			rpd.depthAttachment.loadAction = (depthMemless || m->pendingClearDepth) ? MTLLoadActionClear : MTLLoadActionLoad;
			rpd.depthAttachment.clearDepth = m->clearDepth;
			rpd.depthAttachment.storeAction = depthMemless ? MTLStoreActionDontCare : MTLStoreActionUnknown;

			rpd.stencilAttachment.texture = m->fbStdDepth;
			rpd.stencilAttachment.loadAction = (depthMemless || m->pendingClearStencil) ? MTLLoadActionClear : MTLLoadActionLoad;
			rpd.stencilAttachment.clearStencil = m->clearStencil;
			rpd.stencilAttachment.storeAction = depthMemless ? MTLStoreActionDontCare : MTLStoreActionUnknown;

			m->pendingClearColor = NO;
			m->pendingClearDepth = NO;
			m->pendingClearStencil = NO;
			m->fbStdColorDrawn = YES;
			m->frameHasWork = YES;
		}
		else {
			id<MTLTexture> colorTex = m->color[slot];
			id<MTLTexture> depthTex = (m->mainStoredDepth && q1m_fb_world_normals_wanted()) ? m->mainStoredDepth : m->depth;
			BOOL clearColorNow = (!m->colorDrawn || m->pendingClearColor) ? YES : NO;

			depthMemless = (depthTex == m->depth) ? m->depthMemoryless : NO;
			hasDepth = YES;
			if (!colorTex || !depthTex) {
				return nil;
			}

			rpd.colorAttachments[0].texture = colorTex;
			rpd.colorAttachments[0].loadAction = clearColorNow ? MTLLoadActionClear : MTLLoadActionLoad;
			rpd.colorAttachments[0].clearColor = m->clearColor;
			rpd.colorAttachments[0].storeAction = MTLStoreActionStore;

			if (m->worldNormalsActive && m->fbWorldNormals) {
				rpd.colorAttachments[1].texture = m->fbWorldNormals;
				rpd.colorAttachments[1].loadAction = MTLLoadActionClear;
				rpd.colorAttachments[1].clearColor = MTLClearColorMake(0.0, 0.0, 0.0, 0.0);
				rpd.colorAttachments[1].storeAction = MTLStoreActionStore;
			}

			rpd.depthAttachment.texture = depthTex;
			rpd.depthAttachment.loadAction = (depthMemless || m->pendingClearDepth) ? MTLLoadActionClear : MTLLoadActionLoad;
			rpd.depthAttachment.clearDepth = m->clearDepth;
			rpd.depthAttachment.storeAction = depthMemless ? MTLStoreActionDontCare : MTLStoreActionUnknown;

			rpd.stencilAttachment.texture = depthTex;
			rpd.stencilAttachment.loadAction = (depthMemless || m->pendingClearStencil) ? MTLLoadActionClear : MTLLoadActionLoad;
			rpd.stencilAttachment.clearStencil = m->clearStencil;
			rpd.stencilAttachment.storeAction = depthMemless ? MTLStoreActionDontCare : MTLStoreActionUnknown;

			m->pendingClearColor = NO;
			m->pendingClearDepth = NO;
			m->pendingClearStencil = NO;
			m->colorDrawn = YES;
			m->frameHasWork = YES;
		}

		m->activeEncoder = [m->activeCB renderCommandEncoderWithDescriptor:rpd];
		if (m->activeEncoder) {
			m->cbDirty = YES;
			m->encDepthMemoryless = depthMemless;
			m->encColorMSMemoryless = colorMSMemless;
			m->encHasDepth = hasDepth;
			m->frameRenderEncoders++;
			m->totalRenderEncoders++;
			m->statsRenderEncoders++;
			g_q1m_counters.render_encoders++;
			q1m_state_reset_encoder_cache(m);
		}
	}
	return m->activeEncoder;
}

void q1m_device_end_render_pass(Q1MRuntime *m, BOOL storeDepth, BOOL storeStencil)
{
	if (!m || !m->activeEncoder) {
		return;
	}
	if (m->encHasDepth && !m->encDepthMemoryless) {
		[m->activeEncoder setDepthStoreAction:(storeDepth ? MTLStoreActionStore : MTLStoreActionDontCare)];
		[m->activeEncoder setStencilStoreAction:(storeStencil ? MTLStoreActionStore : MTLStoreActionDontCare)];
	}
	[m->activeEncoder endEncoding];
	m->activeEncoder = nil;
	m->encDepthMemoryless = NO;
	m->encColorMSMemoryless = NO;
	m->encHasDepth = NO;
	q1m_state_reset_encoder_cache(m);
}

id<MTLBlitCommandEncoder> q1m_device_ensure_blit_pass(Q1MRuntime *m)
{
	if (!m || !m->activeCB) {
		return nil;
	}
	if (m->activeBlitEncoder) {
		return m->activeBlitEncoder;
	}
	q1m_device_end_render_pass(m, YES, YES);
	m->activeBlitEncoder = [m->activeCB blitCommandEncoder];
	if (m->activeBlitEncoder) {
		m->cbDirty = YES;
	}
	return m->activeBlitEncoder;
}

void q1m_device_end_blit_pass(Q1MRuntime *m)
{
	if (!m || !m->activeBlitEncoder) {
		return;
	}
	[m->activeBlitEncoder endEncoding];
	m->activeBlitEncoder = nil;
}

static void q1m_device_commit_and_release_presenter(Q1MRuntime *m, id<MTLCommandBuffer> cb)
{
	pthread_mutex_lock(&m->asyncLock);
	[cb commit];
	if (m->asyncPartial) {
		m->asyncPartial = NO;
		pthread_cond_broadcast(&m->asyncCond);
	}
	pthread_mutex_unlock(&m->asyncLock);
}

BOOL q1m_device_submit_frame(Q1MRuntime *m)
{
	if (!m || !m->queue) {
		return NO;
	}
	if (!m->frameHasWork && !m->colorDrawn && !m->explicitClearColor) {
		if (m->frameActive) {
			@autoreleasepool {
				q1m_device_end_render_pass(m, NO, NO);
				q1m_device_end_blit_pass(m);
				id<MTLCommandBuffer> cb = m->activeCB;
				uint32_t slot = m->frameSlot;
				BOOL hasBlits = m->hasBlitWork;
				m->activeCB = nil;
				m->frameActive = NO;
				m->hasBlitWork = NO;
				m->cbDirty = NO;
				if (hasBlits && cb) {
					dispatch_semaphore_t sem = m->frameSem;
					m->frameSemHeld = NO;
					m->frameSlot = (slot + 1u) % Q1M_FRAME_SLOTS;
					glConfig.tripleBufferIndex = (int)m->frameSlot;
					[cb addCompletedHandler:^(id<MTLCommandBuffer> completed) {
						if (completed.status == MTLCommandBufferStatusError) {
							NSError *cbErr = completed.error;
							fprintf(stderr, "q1mtl: command buffer error: %s\n",
								cbErr ? cbErr.localizedDescription.UTF8String : "unknown");
							fflush(stderr);
						}
						dispatch_semaphore_signal(sem);
					}];
					m->slotGameCB[slot] = cb;
					q1m_device_commit_and_release_presenter(m, cb);
				}
				else {
					if (m->frameSemHeld && m->frameSem) {
						dispatch_semaphore_signal(m->frameSem);
						m->frameSemHeld = NO;
					}
					q1m_device_commit_and_release_presenter(m, nil);
				}
			}
		}
		return NO;
	}
	if (!m->frameActive) {
		BOOL keepClear = m->explicitClearColor;
		q1m_device_begin_frame(m);
		if (!m->frameActive) {
			return NO;
		}
		m->explicitClearColor = keepClear;
	}

	@autoreleasepool {
		uint32_t slot = m->frameSlot;

		if (m->activeCB && m->activeTarget == Q1M_TARGET_MAIN && (!m->colorDrawn || m->pendingClearColor)) {
			(void)q1m_device_ensure_render_pass(m);
		}
		q1m_device_end_render_pass(m, NO, NO);
		q1m_device_end_blit_pass(m);

		if (!m->slotPresentTex[slot]) {
			m->slotPresentTex[slot] = m->color[slot];
		}

		id<MTLCommandBuffer> cb = m->activeCB;
		m->activeCB = nil;
		m->frameActive = NO;
		m->hasBlitWork = NO;
		m->cbDirty = NO;
		m->explicitClearColor = NO;
		m->lastSubmittedSlot = slot;
		m->hasSubmittedFrame = YES;
		m->frameSlot = (slot + 1u) % Q1M_FRAME_SLOTS;
		glConfig.tripleBufferIndex = (int)m->frameSlot;

		if (cb) {
			dispatch_semaphore_t sem = m->frameSem;
			__weak Q1MRuntime *weakM = m;
			BOOL offscreen = m->offscreen;
			double submitTime = CACurrentMediaTime();
			uintptr_t texId = (uintptr_t)(__bridge void *)m->color[slot];

			m->slotSubmitTime[slot] = submitTime;
			m->frameSemHeld = NO;
			[cb addCompletedHandler:^(id<MTLCommandBuffer> completed) {
				Q1MRuntime *live = weakM;
				if (completed.status == MTLCommandBufferStatusError) {
					NSError *cbErr = completed.error;
					fprintf(stderr, "q1mtl: command buffer error: %s\n",
						cbErr ? cbErr.localizedDescription.UTF8String : "unknown");
					fflush(stderr);
				}
				double gpu = completed.GPUEndTime - completed.GPUStartTime;
				if (live) {
					if (gpu > 0.0) {
						q1m_present_record_gpu_time(live, gpu);
					}
					if (offscreen) {
						q1m_present_notify_offscreen_complete(live, submitTime, texId);
					}
				}
				dispatch_semaphore_signal(sem);
			}];

			if (m->renderReady) {
				[cb encodeSignalEvent:m->renderReady value:m->framesRendered + 1];
			}
			m->slotGameCB[slot] = cb;
			q1m_device_commit_and_release_presenter(m, cb);

			if (m->frameBeginTime > 0.0) {
				q1m_present_record_submit_time(m, CACurrentMediaTime() - m->frameBeginTime);
			}
			m->framesRendered++;
			return YES;
		}
		if (m->frameSemHeld) {
			dispatch_semaphore_signal(m->frameSem);
			m->frameSemHeld = NO;
		}
		q1m_device_commit_and_release_presenter(m, nil);
	}
	return NO;
}

void q1m_device_end_frame(Q1MRuntime *m)
{
	if (!m || !m->frameActive) {
		return;
	}
	(void)q1m_device_submit_frame(m);
}

void q1m_device_ensure_finished(Q1MRuntime *m)
{
	if (!m || !m->queue) {
		return;
	}
	@autoreleasepool {
		if (m->activeCB && (m->cbDirty || m->activeEncoder || m->activeBlitEncoder || m->hasBlitWork)) {
			q1m_device_end_render_pass(m, YES, YES);
			q1m_device_end_blit_pass(m);
			id<MTLCommandBuffer> cb = m->activeCB;
			m->cbDirty = NO;
			m->hasBlitWork = NO;
			pthread_mutex_lock(&m->asyncLock);
			m->asyncPartial = YES;
			[cb commit];
			pthread_mutex_unlock(&m->asyncLock);
			[cb waitUntilCompleted];
			m->activeCB = [m->queue commandBuffer];
			if (m->activeCB) {
				_Static_assert(Q1M_FRAME_SLOTS == 3, "kFrameContLabels expects 3 frame slots");
				static NSString *const kFrameContLabels[Q1M_FRAME_SLOTS] = {
					@"q1m.frame[0].cont", @"q1m.frame[1].cont", @"q1m.frame[2].cont"
				};
				m->activeCB.label = kFrameContLabels[m->frameSlot % Q1M_FRAME_SLOTS];
			}
		}
		else {
			q1m_device_wait_idle(m);
		}
	}
}

void q1m_device_window_resized(Q1MRuntime *m, uint32_t w, uint32_t h)
{
	if (!m || !m->device || w == 0 || h == 0) {
		return;
	}
	if (w == m->renderWidth && h == m->renderHeight) {
		@autoreleasepool {
			q1m_device_update_layer_geometry(m);
		}
		return;
	}

	@autoreleasepool {
		q1m_present_async_pause(m);
		BOOL reopenCB = NO;
		if (m->activeCB) {
			q1m_device_end_render_pass(m, NO, NO);
			q1m_device_end_blit_pass(m);
			id<MTLCommandBuffer> cb = m->activeCB;
			m->activeCB = nil;
			[cb commit];
			[cb waitUntilCompleted];
			reopenCB = m->frameActive;
		}
		q1m_device_wait_idle(m);
		q1m_device_create_attachments(m, w, h);
		q1m_fb_init(m);
		q1m_device_update_layer_geometry(m);
		if (reopenCB && m->queue) {
			m->activeCB = [m->queue commandBuffer];
			if (m->activeCB) {
				m->activeCB.label = [NSString stringWithFormat:@"q1m.frame[%u].resized", m->frameSlot];
			}
			m->colorDrawn = NO;
			m->pendingClearColor = YES;
			m->pendingClearDepth = YES;
			m->pendingClearStencil = YES;
		}
	}
}

void q1m_device_init(void)
{
	@autoreleasepool {
		if (g_q1m) {
			q1m_device_shutdown(r_shutdown_restart);
		}

		os_unfair_lock_lock(&s_libLock);
		id<MTLDevice> dev = s_device;
		os_unfair_lock_unlock(&s_libLock);
		if (!dev) {
			dev = MTLCreateSystemDefaultDevice();
			if (!dev) {
				Sys_Error("q1mtl: MTLCreateSystemDefaultDevice returned nil");
			}
			os_unfair_lock_lock(&s_libLock);
			s_device = dev;
			os_unfair_lock_unlock(&s_libLock);
		}

		if (dev.name && dev.name.UTF8String && dev.name.UTF8String[0]) {
			strlcpy(g_q1m_renderer_name, dev.name.UTF8String, sizeof(g_q1m_renderer_name));
		}

		id<MTLCommandQueue> queue = [dev newCommandQueue];
		if (!queue) {
			Sys_Error("q1mtl: newCommandQueue failed");
		}

		NSString *libPath = nil;
		double libLoadMs = 0.0;
		BOOL libCached = NO;
		id<MTLLibrary> lib = q1m_load_prebuilt_library(dev, &libPath, &libLoadMs, &libCached);

		Q1MRuntime *m = [Q1MRuntime new];
		m->device = dev;
		m->queue = queue;
		m->library = lib;
		m->metallibPath = libPath;
		m->metallibLoadMs = libLoadMs;
		m->metallibCached = libCached;
		m->frameSem = dispatch_semaphore_create((long)Q1M_FRAME_SLOTS);
		m->frameSemHeld = NO;
		m->frameActive = NO;
		m->frameSlot = 0;
		m->lastSubmittedSlot = 0;
		g_q1m = m;

		void *rawLayer = q1m_sdl_get_layer();
		BOOL forceOff = q1m_sdl_is_offscreen() ? YES : NO;

		if (forceOff || rawLayer == NULL) {
			m->offscreen = YES;
			m->layer = nil;
		}
		else {
			id obj = (__bridge id)rawLayer;
			if ([obj isKindOfClass:[CAMetalLayer class]]) {
				m->offscreen = NO;
				m->layer = (CAMetalLayer *)obj;
				m->layer.device = m->device;
				m->layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
				m->layer.framebufferOnly = NO;
				m->layer.maximumDrawableCount = 3;
				m->layer.presentsWithTransaction = NO;
			}
			else {
				m->offscreen = YES;
				m->layer = nil;
			}
		}

		m->colorFormat = MTLPixelFormatBGRA8Unorm;
		m->depthFormat = MTLPixelFormatDepth32Float_Stencil8;

		uint32_t w = (uint32_t)(glConfig.vidWidth > 0 ? glConfig.vidWidth : 640);
		uint32_t h = (uint32_t)(glConfig.vidHeight > 0 ? glConfig.vidHeight : 480);
		int winW = 0, winH = 0;
		q1m_sdl_get_window_points(&winW, &winH);
		m->windowWidth = (uint32_t)(winW > 0 ? winW : (int)w);
		m->windowHeight = (uint32_t)(winH > 0 ? winH : (int)h);

		q1m_device_create_attachments(m, w, h);
		q1m_device_update_layer_geometry(m);
		q1m_buffers_init(m);
		q1m_texture_init(m);
		q1m_state_init(m);
		q1m_world_init(m);
		q1m_fb_init(m);
		q1m_post_init(m);
		q1m_pipeline_init(m);
		q1m_draw_init(m);
		q1m_present_init(m);
		glConfig.tripleBufferIndex = 0;

		fprintf(stderr,
			"q1mtl: init complete backend=metal device=\"%s\" mode=%s size=%ux%u "
			"metallib=%s metallib_load_ms=%.2fms metallib_cached=%d depth_storage=%s "
			"pso_count=%u alloc_bytes=%llu presenter_threads=%d\n",
			g_q1m_renderer_name,
			m->offscreen ? "offscreen" : "layer",
			m->renderWidth, m->renderHeight,
			m->metallibPath ? m->metallibPath.lastPathComponent.UTF8String : "<none>",
			m->metallibLoadMs,
			m->metallibCached ? 1 : 0,
			m->depthMemoryless ? "memoryless" : "private",
			q1m_pipeline_cached_pso_count(),
			(unsigned long long)m->device.currentAllocatedSize,
			q1m_present_active_thread_count());
		fflush(stderr);
	}
}

void q1m_device_shutdown(r_shutdown_mode_t mode)
{
	@autoreleasepool {
		Q1MRuntime *m = g_q1m;
		if (!m) {
			return;
		}

		if (mode == r_shutdown_reload) {
			q1m_device_ensure_finished(m);
			q1m_device_commit_and_release_presenter(m, nil);
			q1m_device_wait_idle(m);
			return;
		}

		id<MTLDevice> dev = m->device;
		uint64_t framesRendered = m->framesRendered;
		uint64_t psoAfterFrame1 = m->psoAfterFrame1;
		uint64_t psoCvarRebuilds = m->psoCvarRebuilds;
		uint64_t presentInplace = m->presentInplaceTotal;
		uint64_t presentPost = m->presentPostTotal;
		uint64_t renderEncoders = m->totalRenderEncoders;
		double encPerFrame = framesRendered > 0 ? ((double)renderEncoders / (double)framesRendered) : 0.0;
		uint64_t ringSlotBytes = q1m_buffers_ring_slot_bytes();
		uint32_t psoCount = q1m_pipeline_cached_pso_count();
		const char *modeStr = (mode == r_shutdown_restart) ? "restart" : "full";

		@autoreleasepool {
			q1m_present_shutdown(m);
			q1m_device_drain_and_balance(m);
			q1m_present_log_stats_if_due(m, YES);
			q1m_trace_flush();
			q1m_trace_close();
			q1m_post_shutdown(m);
			q1m_fb_shutdown(m);
			q1m_draw_shutdown(m);
			q1m_alias_shutdown();
			q1m_sprite3d_shutdown();
			q1m_world_shutdown(m);
			q1m_texture_arrays_shutdown();
			MTL_LightmapShutdown();
			q1m_texture_shutdown(m);
			q1m_buffers_shutdown(m);
			q1m_state_shutdown(m);
			q1m_pipeline_shutdown(mode);
			q1m_device_destroy_attachments(m);
			[m releaseAllObjects];
			g_q1m = nil;
			m = nil;
		}

		if (mode == r_shutdown_full) {
			os_unfair_lock_lock(&s_libLock);
			s_lib = nil;
			s_libPath = nil;
			s_libDevice = nil;
			s_device = nil;
			os_unfair_lock_unlock(&s_libLock);
		}

		fprintf(stderr,
			"q1mtl: shutdown complete mode=%s backend=metal alloc_bytes=%llu presenter_threads=%d "
			"pso_count=%u pso_after_frame1=%llu pso_cvar_rebuild=%llu ring_slot_bytes=%llu "
			"frames=%llu draws=%llu hud_draws=%llu world_draws=%llu lm_dirty=%llu alias_draws=%llu sprite_draws=%llu lm_compute=%llu "
			"passes=%llu clears=%llu textures=%llu uploads=%llu "
			"buffers=%llu buf_updates=%llu states=%llu programs=%llu restarts=%llu "
			"present_inplace=%llu present_post=%llu render_encoders=%llu enc_per_frame=%.2f world_outlines=%llu alias_instances=%llu\n",
			modeStr,
			(unsigned long long)(dev ? dev.currentAllocatedSize : 0),
			q1m_present_active_thread_count(),
			psoCount,
			(unsigned long long)psoAfterFrame1,
			(unsigned long long)psoCvarRebuilds,
			(unsigned long long)ringSlotBytes,
			(unsigned long long)framesRendered,
			(unsigned long long)g_q1m_counters.draws,
			(unsigned long long)g_q1m_counters.hud_draws,
			(unsigned long long)g_q1m_counters.world_draws,
			(unsigned long long)g_q1m_counters.lightmap_dirty_uploads,
			(unsigned long long)g_q1m_counters.alias_draws,
			(unsigned long long)g_q1m_counters.sprite_draws,
			(unsigned long long)g_q1m_counters.lightmap_compute_dispatches,
			(unsigned long long)g_q1m_counters.passes,
			(unsigned long long)g_q1m_counters.clears,
			(unsigned long long)g_q1m_counters.textures_created,
			(unsigned long long)g_q1m_counters.texture_uploads,
			(unsigned long long)g_q1m_counters.buffers_created,
			(unsigned long long)g_q1m_counters.buffer_updates,
			(unsigned long long)g_q1m_counters.state_applies,
			(unsigned long long)g_q1m_counters.programs_precreated,
			(unsigned long long)g_q1m_counters.restarts,
			(unsigned long long)presentInplace,
			(unsigned long long)presentPost,
			(unsigned long long)renderEncoders,
			encPerFrame,
			(unsigned long long)g_q1m_counters.world_outline_draws,
			(unsigned long long)g_q1m_counters.alias_instances);
		fflush(stderr);
	}
}
