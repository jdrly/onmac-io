/*
Copyright (C) 2026 QL on Mac contributors

This program is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2 of the License, or
(at your option) any later version.
*/

#include "q2m_local.h"

Q2mRuntime *g_q2m = nil;

static os_unfair_lock s_sharedLock = OS_UNFAIR_LOCK_INIT;
static id<MTLDevice> s_sharedDevice = nil;
static id<MTLCommandQueue> s_sharedQueue = nil;
static id<MTLLibrary> s_sharedLib = nil;
static id<MTLDevice> s_sharedLibDev = nil;
static NSString *s_sharedLibPath = nil;

@implementation Q2mDeferredItem
@end

@implementation Q2mRuntime

- (instancetype)init {
    if ((self = [super init])) {
        pthread_mutex_init(&asyncLock, NULL);
        pthread_cond_init(&asyncCond, NULL);
        statsLock = OS_UNFAIR_LOCK_INIT;
        deferredLock = OS_UNFAIR_LOCK_INIT;
        deferred = [NSMutableArray array];
        displaySync = -1;
        inplaceGammaEnabled = YES;
        gammaIdentity = YES;
        for (int i = 0; i < 256; i++) {
            gammaLut[i] = (uint8_t)i;
            gammaLutFloat[i] = (float)i / 255.0f;
        }
        atomic_init(&completedSerial, 0);
        atomic_init(&hadError, false);
        memset(visSubmittedSerial, 0, sizeof(visSubmittedSerial));
        for (uint32_t qi = 0; qi < Q2M_MAX_FLARE_QUERIES; qi++)
            atomic_init(&visCompleted[qi], 0);
    }
    return self;
}

- (void)releaseSessionObjects {
    for (uint32_t i = 0; i < Q2M_FRAME_SLOTS; i++) {
        slotGameCB[i] = nil;
        slotSerial[i] = 0;
        frameColor[i] = nil;
        presentColor[i] = nil;
        slotPresentTex[i] = nil;
        frameRing[i] = nil;
        frameRingSize[i] = 0;
        visBuf[i] = nil;
    }
    openCB = nil;
    lastUploadCB = nil;
    lastPresentCB = nil;
    asyncPresentTex = nil;
    msaaColor = nil;
    msaaColorPrivate = nil;
    depthTex = nil;
    postSceneColor = nil;
    postBloomColor = nil;
    postQuarter[0] = nil;
    postQuarter[1] = nil;
    postMsaaScene = nil;
    postMsaaBloom = nil;
    postDepthTex = nil;
    memset(postTexIds, 0, sizeof(postTexIds));
    memset(postTexSamplers, 0, sizeof(postTexSamplers));
    memset(postTexBound, 0, sizeof(postTexBound));
    for (uint32_t i = 0; i < Q2M_MAX_TEXTURES; i++) {
        texObjs[i] = nil;
        texSamplers[i] = nil;
    }
    for (uint32_t i = 0; i < Q2M_MAX_BUFFERS; i++)
        bufObjs[i] = nil;
    memset(texMeta, 0, sizeof(texMeta));
    memset(bufMeta, 0, sizeof(bufMeta));
    worldVbo = NO;
    lightmapPages = 0;
    os_unfair_lock_lock(&deferredLock);
    [deferred removeAllObjects];
    os_unfair_lock_unlock(&deferredLock);
    layer = nil;
    library = nil;
    metallibPath = nil;
    queue = nil;
    device = nil;
    frameSem = nil;
}

- (void)dealloc {
    [self releaseSessionObjects];
    pthread_cond_destroy(&asyncCond);
    pthread_mutex_destroy(&asyncLock);
}

@end

static id<MTLDevice> q2m_shared_device(void)
{
    os_unfair_lock_lock(&s_sharedLock);
    if (!s_sharedDevice)
        s_sharedDevice = MTLCreateSystemDefaultDevice();
    id<MTLDevice> dev = s_sharedDevice;
    os_unfair_lock_unlock(&s_sharedLock);
    return dev;
}

static id<MTLCommandQueue> q2m_shared_queue(id<MTLDevice> dev)
{
    if (!dev)
        return nil;
    os_unfair_lock_lock(&s_sharedLock);
    if (!s_sharedQueue)
        s_sharedQueue = [dev newCommandQueue];
    id<MTLCommandQueue> q = s_sharedQueue;
    os_unfair_lock_unlock(&s_sharedLock);
    return q;
}

static void q2m_add_candidate(NSMutableArray<NSString *> *paths, NSString *path)
{
    if (!path || path.length == 0)
        return;
    NSString *std = [path stringByStandardizingPath];
    if (![paths containsObject:std])
        [paths addObject:std];
}

static NSArray<NSString *> *q2m_candidate_metallib_paths(void)
{
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    const char *envPath = getenv("Q2M_METALLIB");
    Dl_info info;

    if (envPath && *envPath)
        q2m_add_candidate(paths, [NSString stringWithUTF8String:envPath]);

    NSBundle *bundle = [NSBundle mainBundle];
    if (bundle) {
        NSString *resPath = [bundle pathForResource:@"q2pro" ofType:@"metallib"];
        if (resPath)
            q2m_add_candidate(paths, resPath);
        if (bundle.executablePath) {
            NSString *exeDir = [bundle.executablePath stringByDeletingLastPathComponent];
            NSString *parentDir = [exeDir stringByDeletingLastPathComponent];
            q2m_add_candidate(paths, [parentDir stringByAppendingPathComponent:@"Resources/q2pro.metallib"]);
            q2m_add_candidate(paths, [exeDir stringByAppendingPathComponent:@"q2pro.metallib"]);
            q2m_add_candidate(paths, [parentDir stringByAppendingPathComponent:@"shaders/q2pro.metallib"]);
            q2m_add_candidate(paths, [exeDir stringByAppendingPathComponent:@"src/refresh/metal/shaders/q2pro.metallib"]);
        }
    }

    if (dladdr((const void *)&q2m_candidate_metallib_paths, &info) && info.dli_fname && info.dli_fname[0]) {
        NSString *binDir = [[NSString stringWithUTF8String:info.dli_fname] stringByDeletingLastPathComponent];
        NSString *parentDir = [binDir stringByDeletingLastPathComponent];
        q2m_add_candidate(paths, [parentDir stringByAppendingPathComponent:@"Resources/q2pro.metallib"]);
        q2m_add_candidate(paths, [binDir stringByAppendingPathComponent:@"q2pro.metallib"]);
        q2m_add_candidate(paths, [parentDir stringByAppendingPathComponent:@"shaders/q2pro.metallib"]);
        q2m_add_candidate(paths, [binDir stringByAppendingPathComponent:@"src/refresh/metal/shaders/q2pro.metallib"]);
    }

    return paths;
}

static id<MTLLibrary> q2m_load_metallib(id<MTLDevice> dev,
                                        NSString * __autoreleasing *outPath,
                                        double *outLoadMs,
                                        BOOL *outCached)
{
    double t0 = CACurrentMediaTime();
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *candidates = q2m_candidate_metallib_paths();
    NSMutableString *tried = [NSMutableString string];

    if (outPath)
        *outPath = nil;
    if (outLoadMs)
        *outLoadMs = 0.0;
    if (outCached)
        *outCached = NO;

    for (NSString *path in candidates) {
        if (tried.length > 0)
            [tried appendString:@", "];
        [tried appendString:path];

        if (![fm isReadableFileAtPath:path])
            continue;

        os_unfair_lock_lock(&s_sharedLock);
        if (s_sharedLib && s_sharedLibDev == dev && s_sharedLibPath && [s_sharedLibPath isEqualToString:path]) {
            id<MTLLibrary> cached = s_sharedLib;
            NSString *cachedPath = s_sharedLibPath;
            os_unfair_lock_unlock(&s_sharedLock);
            if (outPath)
                *outPath = cachedPath;
            if (outLoadMs)
                *outLoadMs = (CACurrentMediaTime() - t0) * 1000.0;
            if (outCached)
                *outCached = YES;
            return cached;
        }
        os_unfair_lock_unlock(&s_sharedLock);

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
            BOOL changed = NO;
            os_unfair_lock_lock(&s_sharedLock);
            if (s_sharedLib != lib)
                changed = YES;
            s_sharedLibDev = dev;
            s_sharedLibPath = [path copy];
            s_sharedLib = lib;
            os_unfair_lock_unlock(&s_sharedLock);
            if (changed)
                q2m_pipeline_reset_for_library(dev, lib);
            if (outPath)
                *outPath = path;
            if (outLoadMs)
                *outLoadMs = (CACurrentMediaTime() - t0) * 1000.0;
            if (outCached)
                *outCached = NO;
            return lib;
        }

        q2m_logf(true, "q2m: failed loading metallib at %s: %s\n",
                 path.UTF8String, err ? err.localizedDescription.UTF8String : "unknown error");
    }

    q2m_logf(false, "q2m: metallib not found (searched: %s)\n",
             tried.length ? tried.UTF8String : "<none>");
    return nil;
}

static NSUInteger q2m_pick_samples(id<MTLDevice> dev, int requested)
{
    NSUInteger s = 1;
    if (requested >= 8)
        s = 8;
    else if (requested >= 4)
        s = 4;
    else if (requested >= 2)
        s = 2;
    while (s > 1 && ![dev supportsTextureSampleCount:s])
        s >>= 1;
    return s;
}

static id<MTLTexture> q2m_make_tex(id<MTLDevice> dev, MTLPixelFormat fmt, uint32_t w, uint32_t h,
                                   NSUInteger samples, MTLTextureUsage usage, MTLStorageMode storage)
{
    uint32_t safeW = w > 0 ? w : 1;
    uint32_t safeH = h > 0 ? h : 1;
    MTLTextureDescriptor *desc;

    if (samples > 1) {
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
    desc.storageMode = storage;
    return [dev newTextureWithDescriptor:desc];
}

static id<MTLTexture> q2m_make_depth(id<MTLDevice> dev, MTLPixelFormat fmt, uint32_t w, uint32_t h,
                                     NSUInteger samples, BOOL *outMemoryless)
{
    const char *env = getenv("Q2M_MEMORYLESS_DEPTH");
    BOOL wantMemoryless = (!env || !*env || strcmp(env, "0") != 0) ? YES : NO;

    if (wantMemoryless && [dev supportsFamily:MTLGPUFamilyApple1]) {
        id<MTLTexture> tex = q2m_make_tex(dev, fmt, w, h, samples,
                                          MTLTextureUsageRenderTarget,
                                          MTLStorageModeMemoryless);
        if (tex) {
            if (outMemoryless)
                *outMemoryless = YES;
            return tex;
        }
    }

    if (outMemoryless)
        *outMemoryless = NO;
    return q2m_make_tex(dev, fmt, w, h, samples,
                        MTLTextureUsageRenderTarget,
                        MTLStorageModePrivate);
}

static id<MTLTexture> q2m_make_msaa_color(id<MTLDevice> dev, MTLPixelFormat fmt, uint32_t w, uint32_t h,
                                          NSUInteger samples)
{
    const char *env = getenv("Q2M_MEMORYLESS_DEPTH");
    BOOL wantMemoryless = (!env || !*env || strcmp(env, "0") != 0) ? YES : NO;

    if (wantMemoryless && [dev supportsFamily:MTLGPUFamilyApple1]) {
        id<MTLTexture> tex = q2m_make_tex(dev, fmt, w, h, samples,
                                          MTLTextureUsageRenderTarget,
                                          MTLStorageModeMemoryless);
        if (tex)
            return tex;
    }

    return q2m_make_tex(dev, fmt, w, h, samples,
                        MTLTextureUsageRenderTarget,
                        MTLStorageModePrivate);
}

id<MTLTexture> q2m_ensure_present_color(Q2mRuntime *m, uint32_t slot)
{
    if (!m || !m->device || slot >= Q2M_FRAME_SLOTS)
        return nil;
    if (m->presentColor[slot] &&
        m->presentColor[slot].width == (NSUInteger)m->width &&
        m->presentColor[slot].height == (NSUInteger)m->height)
        return m->presentColor[slot];

    if (m->presentColor[slot]) {
        q2m_defer_release(m, m->presentColor[slot]);
        m->presentColor[slot] = nil;
    }

    MTLTextureUsage rtRead = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    id<MTLTexture> tex = q2m_make_tex(m->device, m->colorFormat, m->width, m->height,
                                      1, rtRead, MTLStorageModePrivate);
    if (!tex) {
        atomic_store(&m->hadError, true);
        return nil;
    }
    tex.label = [NSString stringWithFormat:@"q2m.presentColor[%u]", slot];
    m->presentColor[slot] = tex;
    return tex;
}

id<MTLTexture> q2m_ensure_msaa_private(Q2mRuntime *m)
{
    if (!m || !m->device || m->msaaSamples <= 1)
        return nil;
    if (m->msaaColorPrivate &&
        m->msaaColorPrivate.width == (NSUInteger)m->width &&
        m->msaaColorPrivate.height == (NSUInteger)m->height &&
        m->msaaColorPrivate.sampleCount == m->msaaSamples)
        return m->msaaColorPrivate;

    if (m->msaaColorPrivate) {
        q2m_defer_release(m, m->msaaColorPrivate);
        m->msaaColorPrivate = nil;
    }

    id<MTLTexture> tex = q2m_make_tex(m->device, m->colorFormat, m->width, m->height,
                                      m->msaaSamples, MTLTextureUsageRenderTarget,
                                      MTLStorageModePrivate);
    if (!tex) {
        atomic_store(&m->hadError, true);
        return nil;
    }
    tex.label = @"q2m.msaaColor.private";
    m->msaaColorPrivate = tex;
    return tex;
}

static void q2m_retire_attachments(Q2mRuntime *m)
{
    if (!m)
        return;
    for (uint32_t i = 0; i < Q2M_FRAME_SLOTS; i++) {
        if (m->frameColor[i]) {
            q2m_defer_release(m, m->frameColor[i]);
            m->frameColor[i] = nil;
        }
        if (m->presentColor[i]) {
            q2m_defer_release(m, m->presentColor[i]);
            m->presentColor[i] = nil;
        }
        m->slotPresentTex[i] = nil;
    }
    if (m->msaaColor) {
        q2m_defer_release(m, m->msaaColor);
        m->msaaColor = nil;
    }
    if (m->msaaColorPrivate) {
        q2m_defer_release(m, m->msaaColorPrivate);
        m->msaaColorPrivate = nil;
    }
    if (m->depthTex) {
        q2m_defer_release(m, m->depthTex);
        m->depthTex = nil;
    }
    m->hasSubmittedFrame = NO;
}

static BOOL q2m_alloc_attachments(Q2mRuntime *m)
{
    if (!m || !m->device)
        return NO;

    MTLTextureUsage rtRead = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    for (uint32_t i = 0; i < Q2M_FRAME_SLOTS; i++) {
        m->frameColor[i] = q2m_make_tex(m->device, m->colorFormat, m->width, m->height,
                                        1, rtRead, MTLStorageModePrivate);
        if (!m->frameColor[i]) {
            q2m_logf(true, "q2m: failed allocating frameColor[%u] (%ux%u)\n", i, m->width, m->height);
            return NO;
        }
        m->frameColor[i].label = [NSString stringWithFormat:@"q2m.frameColor[%u]", i];
    }

    m->depthTex = q2m_make_depth(m->device, m->depthFormat, m->width, m->height,
                                 m->msaaSamples, &m->depthMemoryless);
    if (!m->depthTex) {
        q2m_logf(true, "q2m: failed allocating depthTex (%ux%u, %lux)\n",
                 m->width, m->height, (unsigned long)m->msaaSamples);
        return NO;
    }
    m->depthTex.label = m->depthMemoryless ? @"q2m.depth.memoryless" : @"q2m.depth";

    if (m->msaaSamples > 1) {
        m->msaaColor = q2m_make_msaa_color(m->device, m->colorFormat, m->width, m->height,
                                           m->msaaSamples);
        if (!m->msaaColor) {
            q2m_logf(true, "q2m: failed allocating msaaColor (%ux%u, %lux)\n",
                     m->width, m->height, (unsigned long)m->msaaSamples);
            return NO;
        }
        m->msaaColor.label = (m->msaaColor.storageMode == MTLStorageModeMemoryless)
            ? @"q2m.msaaColor.memoryless" : @"q2m.msaaColor";
    }

    return YES;
}

static bool q2m_resolve_layer_size(double draw_w, double draw_h,
                                   double bounds_w, double bounds_h,
                                   double scale, uint32_t *out_w, uint32_t *out_h)
{
    if (isfinite(draw_w) && isfinite(draw_h) &&
        draw_w >= 1.0 && draw_h >= 1.0 &&
        draw_w <= 16384.0 && draw_h <= 16384.0) {
        if (out_w)
            *out_w = (uint32_t)llround(draw_w);
        if (out_h)
            *out_h = (uint32_t)llround(draw_h);
        return true;
    }

    if (isfinite(bounds_w) && isfinite(bounds_h) &&
        bounds_w >= 1.0 && bounds_h >= 1.0) {
        double eff_scale = (isfinite(scale) && scale > 0.0) ? scale : 1.0;
        double pw = bounds_w * eff_scale;
        double ph = bounds_h * eff_scale;
        if (isfinite(pw) && isfinite(ph) &&
            pw >= 1.0 && ph >= 1.0 &&
            pw <= 16384.0 && ph <= 16384.0) {
            if (out_w)
                *out_w = (uint32_t)llround(pw);
            if (out_h)
                *out_h = (uint32_t)llround(ph);
            return true;
        }
    }

    return false;
}

static bool q2m_layer_needs_sync(uint32_t target_w, uint32_t target_h,
                                 double draw_w, double draw_h,
                                 double bounds_h, double cur_scale,
                                 double *out_scale)
{
    uint32_t w = target_w > 0 ? target_w : 1u;
    uint32_t h = target_h > 0 ? target_h : 1u;
    double want_scale = cur_scale;
    bool scale_mismatch = false;

    if (isfinite(bounds_h) && bounds_h > 0.0) {
        double computed = (double)h / bounds_h;
        if (isfinite(computed) && computed > 0.0) {
            want_scale = computed;
            if (!isfinite(cur_scale) || fabs(cur_scale - computed) > 0.001)
                scale_mismatch = true;
        }
    } else if (!isfinite(cur_scale) || cur_scale <= 0.0) {
        want_scale = 1.0;
        scale_mismatch = true;
    }

    if (out_scale)
        *out_scale = want_scale;

    bool size_mismatch = !isfinite(draw_w) || !isfinite(draw_h) ||
                         fabs(draw_w - (double)w) > 0.5 ||
                         fabs(draw_h - (double)h) > 0.5;
    return size_mismatch || scale_mismatch;
}

void q2m_update_layer_geometry(Q2mRuntime *m)
{
    if (!m || !m->layer)
        return;

    uint32_t w = m->width > 0 ? m->width : 1u;
    uint32_t h = m->height > 0 ? m->height : 1u;
    double wantScale = 1.0;
    CGSize curSize = m->layer.drawableSize;
    CGSize bounds = m->layer.bounds.size;
    CGFloat curScale = m->layer.contentsScale;

    if (!q2m_layer_needs_sync(w, h, (double)curSize.width, (double)curSize.height,
                              (double)bounds.height, (double)curScale, &wantScale))
        return;

    if (!isfinite((double)curScale) || fabs((double)curScale - wantScale) > 0.001)
        m->layer.contentsScale = (CGFloat)wantScale;

    CGSize afterScale = m->layer.drawableSize;
    if (!isfinite((double)afterScale.width) || !isfinite((double)afterScale.height) ||
        fabs((double)afterScale.width - (double)w) > 0.5 ||
        fabs((double)afterScale.height - (double)h) > 0.5)
        m->layer.drawableSize = CGSizeMake((CGFloat)w, (CGFloat)h);
}

static void q2m_sync_layer_geometry(Q2mRuntime *m)
{
    if (!m || m->offscreen || !m->layer)
        return;

    CGSize curSize = m->layer.drawableSize;
    CGSize bounds = m->layer.bounds.size;
    if (!q2m_layer_needs_sync(m->width, m->height,
                              (double)curSize.width, (double)curSize.height,
                              (double)bounds.height, (double)m->layer.contentsScale, NULL))
        return;

    q2m_present_pause(m);
    q2m_update_layer_geometry(m);
    q2m_present_resume(m);
}

void q2m_wait_idle(Q2mRuntime *m)
{
    if (!m)
        return;

    if (m->openCB) {
        id<MTLCommandBuffer> open = m->openCB;
        m->openCB = nil;
        [open commit];
        [open waitUntilCompleted];
    }

    if (m->lastUploadCB) {
        id<MTLCommandBuffer> ucb = m->lastUploadCB;
        m->lastUploadCB = nil;
        [ucb waitUntilCompleted];
    }

    for (uint32_t i = 0; i < Q2M_FRAME_SLOTS; i++) {
        id<MTLCommandBuffer> cb = m->slotGameCB[i];
        m->slotGameCB[i] = nil;
        if (cb)
            [cb waitUntilCompleted];
    }

    pthread_mutex_lock(&m->asyncLock);
    id<MTLCommandBuffer> pcb = m->lastPresentCB;
    m->lastPresentCB = nil;
    pthread_mutex_unlock(&m->asyncLock);
    if (pcb)
        [pcb waitUntilCompleted];
}

bool q2m_device_init(void *ca_metal_layer, int width, int height, int samples)
{
    @autoreleasepool {
        if (g_q2m)
            q2m_device_shutdown();

        id<MTLDevice> dev = q2m_shared_device();
        if (!dev) {
            q2m_logf(true, "q2m: MTLCreateSystemDefaultDevice returned nil\n");
            return false;
        }

        id<MTLCommandQueue> queue = q2m_shared_queue(dev);
        if (!queue) {
            q2m_logf(true, "q2m: newCommandQueue returned nil\n");
            return false;
        }

        NSString *libPath = nil;
        double libLoadMs = 0.0;
        BOOL libCached = NO;
        id<MTLLibrary> lib = q2m_load_metallib(dev, &libPath, &libLoadMs, &libCached);
        if (lib) {
            q2m_logf(false, "q2m: metallib loaded ms=%.2f cached=%d path=%s\n",
                     libLoadMs, libCached ? 1 : 0, libPath ? libPath.UTF8String : "<none>");
        }

        Q2mRuntime *m = [Q2mRuntime new];
        m->device = dev;
        m->queue = queue;
        m->library = lib;
        m->metallibPath = libPath;
        m->metallibLoadMs = libLoadMs;
        m->metallibCached = libCached;
        m->colorFormat = MTLPixelFormatBGRA8Unorm;
        m->depthFormat = MTLPixelFormatDepth32Float_Stencil8;
        m->msaaSamples = q2m_pick_samples(dev, samples);
        m->frameSem = dispatch_semaphore_create((long)Q2M_FRAME_SLOTS);
        m->frameSemHeld = NO;

        const char *igEnv = getenv("Q2M_INPLACE_GAMMA");
        BOOL wantInplace = (!igEnv || !*igEnv || strcmp(igEnv, "0") != 0) ? YES : NO;
        m->inplaceGammaEnabled = (wantInplace && [dev supportsFamily:MTLGPUFamilyApple1]) ? YES : NO;

        const char *offEnv = getenv("Q2M_OFFSCREEN");
        const char *drvEnv = getenv("SDL_VIDEODRIVER");
        BOOL forceOff = ((offEnv && *offEnv && strcmp(offEnv, "0") != 0) ||
                         (drvEnv && (strcmp(drvEnv, "dummy") == 0 || strcmp(drvEnv, "offscreen") == 0)))
                        ? YES : NO;

        if (forceOff || ca_metal_layer == NULL) {
            m->offscreen = YES;
            m->layer = nil;
        } else {
            m->offscreen = NO;
            m->layer = (__bridge CAMetalLayer *)ca_metal_layer;
            m->layer.device = m->device;
            m->layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
            m->layer.framebufferOnly = NO;
            m->layer.maximumDrawableCount = 3;
            m->layer.presentsWithTransaction = NO;
        }

        uint32_t initW = width > 0 ? (uint32_t)width : 0u;
        uint32_t initH = height > 0 ? (uint32_t)height : 0u;
        if ((initW == 0u || initH == 0u) && m->layer) {
            CGSize ds = m->layer.drawableSize;
            CGSize bounds = m->layer.bounds.size;
            uint32_t layerW = 0u, layerH = 0u;
            if (q2m_resolve_layer_size((double)ds.width, (double)ds.height,
                                       (double)bounds.width, (double)bounds.height,
                                       (double)m->layer.contentsScale, &layerW, &layerH)) {
                if (initW == 0u)
                    initW = layerW;
                if (initH == 0u)
                    initH = layerH;
            }
        }
        m->width = initW > 0u ? initW : 640u;
        m->height = initH > 0u ? initH : 480u;

        g_q2m = m;
        q2m_resources_init(m);
        q2m_pipeline_init(m);

        if (!q2m_alloc_attachments(m)) {
            q2m_device_shutdown();
            return false;
        }

        q2m_update_layer_geometry(m);
        q2m_present_start(m);

        q2m_logf(false,
                 "q2m: init complete backend=metal device=\"%s\" mode=%s size=%ux%u samples=%lu "
                 "depth=%s inplace_gamma=%d metallib=%s cached=%d threads=%d alloc=%llu\n",
                 m->device.name ? m->device.name.UTF8String : "Apple Metal GPU",
                 m->offscreen ? "offscreen" : "layer",
                 m->width, m->height,
                 (unsigned long)m->msaaSamples,
                 m->depthMemoryless ? "memoryless" : "private",
                 m->inplaceGammaEnabled ? 1 : 0,
                 m->metallibPath ? m->metallibPath.lastPathComponent.UTF8String : "none",
                 m->metallibCached ? 1 : 0,
                 q2m_present_active_thread_count(),
                 (unsigned long long)m->device.currentAllocatedSize);
        return true;
    }
}

static void q2m_flush_cb_error(Q2mRuntime *m)
{
    char msg[256];
    msg[0] = '\0';
    os_unfair_lock_lock(&m->statsLock);
    if (m->cbErrorMsg[0]) {
        memcpy(msg, m->cbErrorMsg, sizeof(msg));
        m->cbErrorMsg[0] = '\0';
    }
    os_unfair_lock_unlock(&m->statsLock);
    if (msg[0])
        q2m_logf(true, "q2m: command buffer error: %s\n", msg);
}

void q2m_device_shutdown(void)
{
    @autoreleasepool {
        Q2mRuntime *m = g_q2m;
        if (!m)
            return;

        id<MTLDevice> dev = m->device;
        uint64_t framesRendered = 0;
        uint64_t totalDraws = 0;
        uint64_t totalShadowDraws = 0;
        uint64_t totalLightmapUpdates = 0;
        uint64_t totalUploadAfterUse = 0;
        uint64_t totalUploadAfterUseLm = 0;
        uint64_t totalUploadAfterUseOther = 0;
        uint64_t totalEncoders = 0;
        uint64_t lastFrameEncoders = 0;
        uint64_t lastRenderEncoders = 0;
        uint64_t tileGammaFrames = 0;
        uint64_t tileGammaBypass = 0;
        uint64_t gammaFallbackFrames = 0;
        uint64_t totalWarpFrames = 0;
        uint32_t lastBloomPasses = 0;
        NSUInteger msaaSamples = 1;
        uint64_t invalidCount = 0;
        int worldVbo = 0;
        int lightmapPages = 0;
        uint32_t psoCount = 0;
        uint32_t psoAfterFrame1 = 0;

        @autoreleasepool {
            q2m_present_stop(m);

            if (m->frameSemHeld && m->frameSem) {
                dispatch_semaphore_signal(m->frameSem);
                m->frameSemHeld = NO;
            }

            q2m_wait_idle(m);
            q2m_pso_wait_async();
            q2m_flush_cb_error(m);

            if (m->frameSem) {
                for (uint32_t i = 0; i < Q2M_FRAME_SLOTS; i++)
                    dispatch_semaphore_wait(m->frameSem, DISPATCH_TIME_FOREVER);
                for (uint32_t i = 0; i < Q2M_FRAME_SLOTS; i++)
                    dispatch_semaphore_signal(m->frameSem);
            }

            q2m_present_log_stats_if_due(m, YES);
            q2m_trace_close();

            framesRendered = m->framesRendered;
            totalDraws = m->totalDraws;
            totalShadowDraws = m->totalShadowDraws;
            totalLightmapUpdates = m->totalLightmapUpdates;
            totalUploadAfterUse = m->totalUploadAfterUse;
            totalUploadAfterUseLm = m->totalUploadAfterUseLm;
            totalUploadAfterUseOther = m->totalUploadAfterUseOther;
            totalEncoders = m->totalEncoders;
            lastFrameEncoders = m->lastFrameEncoders;
            lastRenderEncoders = m->lastRenderEncoders;
            tileGammaFrames = m->tileGammaFrames;
            tileGammaBypass = m->tileGammaBypass;
            gammaFallbackFrames = m->gammaFallbackFrames;
            totalWarpFrames = m->totalWarpFrames;
            lastBloomPasses = m->lastBloomPasses;
            msaaSamples = m->msaaSamples;
            invalidCount = m->invalidCount;
            worldVbo = m->worldVbo ? 1 : 0;
            lightmapPages = m->lightmapPages;
            psoCount = m->psoCount;
            psoAfterFrame1 = m->psoAfterFrame1;

            q2m_resources_shutdown(m);
            q2m_retire_attachments(m);
            q2m_drain_deferred(m, UINT64_MAX);
            [m releaseSessionObjects];
            g_q2m = nil;
            m = nil;
        }

        q2m_logf(false,
                 "q2m: shutdown complete threads=%d alloc=%llu frames=%llu draws=%llu shadow_draws=%llu "
                 "world_vbo=%d lightmap_pages=%d lightmap_updates=%llu "
                 "upload_after_use=%llu upload_after_use_lm=%llu upload_after_use_other=%llu "
                 "encoders=%llu last_encoders=%llu last_render_encoders=%llu "
                 "tile_gamma=%llu bypass=%llu gamma_fallback=%llu bloom_passes=%u warp_frames=%llu "
                 "samples=%lu pso=%u pso_after_frame1=%u invalid=%llu\n",
                 q2m_present_active_thread_count(),
                 (unsigned long long)(dev ? dev.currentAllocatedSize : 0),
                 (unsigned long long)framesRendered,
                 (unsigned long long)totalDraws,
                 (unsigned long long)totalShadowDraws,
                 worldVbo,
                 lightmapPages,
                 (unsigned long long)totalLightmapUpdates,
                 (unsigned long long)totalUploadAfterUse,
                 (unsigned long long)totalUploadAfterUseLm,
                 (unsigned long long)totalUploadAfterUseOther,
                 (unsigned long long)totalEncoders,
                 (unsigned long long)lastFrameEncoders,
                 (unsigned long long)lastRenderEncoders,
                 (unsigned long long)tileGammaFrames,
                 (unsigned long long)tileGammaBypass,
                 (unsigned long long)gammaFallbackFrames,
                 lastBloomPasses,
                 (unsigned long long)totalWarpFrames,
                 (unsigned long)msaaSamples,
                 psoCount,
                 psoAfterFrame1,
                 (unsigned long long)invalidCount);
    }
}

void q2m_device_resize(int width, int height)
{
    Q2mRuntime *m = g_q2m;
    if (!m || !m->device || width <= 0 || height <= 0)
        return;

    @autoreleasepool {
        if ((uint32_t)width == m->width && (uint32_t)height == m->height) {
            q2m_sync_layer_geometry(m);
            return;
        }

        q2m_present_pause(m);
        q2m_wait_idle(m);
        q2m_retire_attachments(m);
        q2m_drain_deferred(m, UINT64_MAX);

        m->width = (uint32_t)width;
        m->height = (uint32_t)height;
        if (!q2m_alloc_attachments(m))
            atomic_store(&m->hadError, true);

        q2m_update_layer_geometry(m);
        q2m_present_resume(m);
    }
}

int q2m_device_samples(void)
{
    Q2mRuntime *m = g_q2m;
    return (m && m->msaaSamples > 0) ? (int)m->msaaSamples : 1;
}

void q2m_frame_begin(void)
{
    Q2mRuntime *m = g_q2m;
    if (!m || !m->frameSem)
        return;

    q2m_flush_cb_error(m);

    if (!m->frameSemHeld) {
        dispatch_semaphore_wait(m->frameSem, DISPATCH_TIME_FOREVER);
        m->frameSemHeld = YES;
    }

    q2m_sync_layer_geometry(m);

    m->frameBeginTime = CACurrentMediaTime();
    m->frameSlot = (uint32_t)(m->frameSerial % Q2M_FRAME_SLOTS);
    id<MTLCommandBuffer> prevCB = m->slotGameCB[m->frameSlot];
    m->slotGameCB[m->frameSlot] = nil;
    m->slotSerial[m->frameSlot] = 0;
    if (prevCB && prevCB.status < MTLCommandBufferStatusCompleted)
        [prevCB waitUntilCompleted];

    uint64_t doneSerial = atomic_load_explicit(&m->completedSerial, memory_order_acquire);
    q2m_drain_deferred(m, doneSerial);
}

uint64_t q2m_frame_submit(const q2m_frame_t *frame)
{
    Q2mRuntime *m = g_q2m;
    if (!m || !m->device || !m->queue)
        return 0;

    @autoreleasepool {
        if (!m->frameSemHeld && m->frameSem) {
            dispatch_semaphore_wait(m->frameSem, DISPATCH_TIME_FOREVER);
            m->frameSemHeld = YES;
            m->frameBeginTime = CACurrentMediaTime();
            m->frameSlot = (uint32_t)(m->frameSerial % Q2M_FRAME_SLOTS);
            id<MTLCommandBuffer> prevCB = m->slotGameCB[m->frameSlot];
            m->slotGameCB[m->frameSlot] = nil;
            m->slotSerial[m->frameSlot] = 0;
            if (prevCB && prevCB.status < MTLCommandBufferStatusCompleted)
                [prevCB waitUntilCompleted];
        }

        uint32_t slot = m->frameSlot;
        id<MTLTexture> colorTarget = m->frameColor[slot];
        if (!colorTarget || !m->depthTex) {
            if (m->frameSemHeld) {
                dispatch_semaphore_signal(m->frameSem);
                m->frameSemHeld = NO;
            }
            atomic_store(&m->hadError, true);
            return m->frameSerial;
        }

        id<MTLBuffer> ringBuf = m->frameRing[slot];
        if (frame && frame->ring_used > 0 && frame->ring) {
            if (frame->ring_high_water > m->ringHighWater)
                m->ringHighWater = frame->ring_high_water;
            ringBuf = q2m_ring_ensure(m, slot, frame->ring_used);
            if (ringBuf)
                memcpy(ringBuf.contents, frame->ring, frame->ring_used);
            else
                atomic_store(&m->hadError, true);
        }

        id<MTLCommandBuffer> cb = [m->queue commandBuffer];
        if (!cb) {
            if (m->frameSemHeld) {
                dispatch_semaphore_signal(m->frameSem);
                m->frameSemHeld = NO;
            }
            atomic_store(&m->hadError, true);
            return m->frameSerial;
        }
        cb.label = @"q2m.frame";

        if (frame && frame->has_occlusion_queries && m->visBuf[slot])
            memset(m->visBuf[slot].contents, 0, (size_t)Q2M_MAX_FLARE_QUERIES * sizeof(uint64_t));

        Q2mEncodeStats encStats;
        q2m_encode_frame(m, cb, slot, ringBuf, frame, &encStats);

        uint64_t serial = ++m->frameSerial;
        double submitTime = CACurrentMediaTime();
        BOOL isOffscreen = (m->offscreen || !m->layer) ? YES : NO;
        id<MTLTexture> presentTex = m->slotPresentTex[slot] ? m->slotPresentTex[slot] : colorTarget;
        uintptr_t texId = (uintptr_t)(__bridge void *)presentTex;
        BOOL hasVis = (encStats.visMask.any && m->visBuf[slot] != nil) ? YES : NO;
        Q2mVisMask visMaskCopy = encStats.visMask;
        id<MTLBuffer> visBufRef = hasVis ? m->visBuf[slot] : nil;
        if (hasVis) {
            for (uint32_t wi = 0; wi < Q2M_VIS_MASK_WORDS; wi++) {
                uint64_t bits = visMaskCopy.words[wi];
                while (bits) {
                    uint32_t bit = (uint32_t)__builtin_ctzll(bits);
                    bits &= (bits - 1ull);
                    uint32_t qi = wi * 64u + bit;
                    if (qi < Q2M_MAX_FLARE_QUERIES)
                        m->visSubmittedSerial[qi] = serial;
                }
            }
        }
        dispatch_semaphore_t sem = m->frameSem;
        __weak Q2mRuntime *weakM = m;

        [cb addCompletedHandler:^(id<MTLCommandBuffer> completed) {
            Q2mRuntime *live = weakM;
            if (live) {
                BOOL cbOk = (completed.status != MTLCommandBufferStatusError);
                if (hasVis && visBufRef) {
                    const uint64_t *visSrc = (const uint64_t *)visBufRef.contents;
                    for (uint32_t wi = 0; wi < Q2M_VIS_MASK_WORDS; wi++) {
                        uint64_t bits = visMaskCopy.words[wi];
                        while (bits) {
                            uint32_t bit = (uint32_t)__builtin_ctzll(bits);
                            bits &= (bits - 1ull);
                            uint32_t qi = wi * 64u + bit;
                            if (qi < Q2M_MAX_FLARE_QUERIES) {
                                uint64_t val = (serial << 1) | ((cbOk && visSrc[qi] != 0ull) ? 1ull : 0ull);
                                uint64_t prevVal = atomic_load_explicit(&live->visCompleted[qi], memory_order_relaxed);
                                while ((val >> 1) > (prevVal >> 1) &&
                                       !atomic_compare_exchange_weak_explicit(&live->visCompleted[qi], &prevVal, val,
                                                                              memory_order_relaxed, memory_order_relaxed)) {
                                }
                            }
                        }
                    }
                }
                uint64_t prev = atomic_load_explicit(&live->completedSerial, memory_order_relaxed);
                while (serial > prev &&
                       !atomic_compare_exchange_weak_explicit(&live->completedSerial, &prev, serial,
                                                              memory_order_release, memory_order_relaxed)) {
                }
                if (!cbOk) {
                    atomic_store(&live->hadError, true);
                    const char *desc = completed.error ? completed.error.localizedDescription.UTF8String : "unknown";
                    os_unfair_lock_lock(&live->statsLock);
                    snprintf(live->cbErrorMsg, sizeof(live->cbErrorMsg), "%s", desc ? desc : "unknown");
                    os_unfair_lock_unlock(&live->statsLock);
                }
                double gpu = completed.GPUEndTime - completed.GPUStartTime;
                if (gpu > 0.0)
                    q2m_present_record_gpu_time(live, gpu);
                if (isOffscreen)
                    q2m_present_notify_offscreen_complete(live, submitTime, texId);
            }
            if (sem)
                dispatch_semaphore_signal(sem);
        }];

        m->slotGameCB[slot] = cb;
        m->slotSerial[slot] = serial;
        m->slotSubmitTime[slot] = submitTime;
        m->lastSubmittedSlot = slot;
        m->hasSubmittedFrame = YES;
        m->frameSemHeld = NO;

        [cb commit];

        if (m->frameBeginTime > 0.0)
            q2m_present_record_submit_time(m, CACurrentMediaTime() - m->frameBeginTime);

        m->framesRendered++;
        m->totalDraws += encStats.draws;
        m->totalShadowDraws += encStats.shadowDraws;
        m->totalTris += encStats.tris;
        m->totalSegments += encStats.segments;
        m->totalEncoders += encStats.encoders;
        m->totalUploads += encStats.uploads;
        m->totalLightmapUpdates += encStats.lightmapUpdates;
        m->totalUploadAfterUse += encStats.uploadAfterUse;
        m->totalUploadAfterUseLm += encStats.uploadAfterUseLm;
        m->totalUploadAfterUseOther += encStats.uploadAfterUseOther;
        m->invalidCount += encStats.invalid;
        m->statsDraws += encStats.draws;
        m->statsShadowDraws += encStats.shadowDraws;
        m->statsTris += encStats.tris;
        m->statsSegments += encStats.segments;
        m->statsEncoders += encStats.encoders;
        m->statsUploads += encStats.uploads;
        m->lastFrameEncoders = encStats.encoders;
        m->lastRenderEncoders = encStats.renderEncoders;
        m->lastBloomPasses = encStats.bloomPasses;
        if (encStats.warpDraws > 0)
            m->totalWarpFrames++;
        if (encStats.tileGammaApplied)
            m->tileGammaFrames++;
        else if (encStats.gammaFallbackApplied)
            m->gammaFallbackFrames++;
        else
            m->tileGammaBypass++;

        q2m_present_frame(m, slot, submitTime);
        return serial;
    }
}

bool q2m_frame_done(uint64_t serial)
{
    Q2mRuntime *m = g_q2m;
    if (!m || serial == 0)
        return true;
    if (atomic_load_explicit(&m->completedSerial, memory_order_acquire) >= serial)
        return true;
    for (uint32_t i = 0; i < Q2M_FRAME_SLOTS; i++) {
        if (m->slotSerial[i] == serial && m->slotGameCB[i] &&
            m->slotGameCB[i].status >= MTLCommandBufferStatusCompleted) {
            return true;
        }
    }
    return false;
}

void q2m_set_swap_interval(int interval)
{
    Q2mRuntime *m = g_q2m;
    if (!m)
        return;
    m->swapInterval = interval > 0 ? interval : 0;
}

void q2m_set_gamma_lut(const uint8_t lut[256])
{
    Q2mRuntime *m = g_q2m;
    if (!m || !lut)
        return;
    BOOL ident = YES;
    for (int i = 0; i < 256; i++) {
        m->gammaLut[i] = lut[i];
        m->gammaLutFloat[i] = (float)lut[i] / 255.0f;
        if (lut[i] != (uint8_t)i)
            ident = NO;
    }
    m->gammaIdentity = ident;
}

void q2m_set_world_info(bool world_vbo, int lightmap_pages)
{
    Q2mRuntime *m = g_q2m;
    if (!m)
        return;
    m->worldVbo = world_vbo ? YES : NO;
    m->lightmapPages = lightmap_pages > 0 ? lightmap_pages : 0;
}

bool q2m_post_targets(int w, int h, bool bloom)
{
    Q2mRuntime *m = g_q2m;
    if (!m || !m->device)
        return false;

    @autoreleasepool {
        if (m->postSceneColor) {
            q2m_defer_release(m, m->postSceneColor);
            m->postSceneColor = nil;
        }
        if (m->postBloomColor) {
            q2m_defer_release(m, m->postBloomColor);
            m->postBloomColor = nil;
        }
        for (int i = 0; i < 2; i++) {
            if (m->postQuarter[i]) {
                q2m_defer_release(m, m->postQuarter[i]);
                m->postQuarter[i] = nil;
            }
        }
        if (m->postMsaaScene) {
            q2m_defer_release(m, m->postMsaaScene);
            m->postMsaaScene = nil;
        }
        if (m->postMsaaBloom) {
            q2m_defer_release(m, m->postMsaaBloom);
            m->postMsaaBloom = nil;
        }
        if (m->postDepthTex) {
            q2m_defer_release(m, m->postDepthTex);
            m->postDepthTex = nil;
        }

        if (w <= 0 || h <= 0) {
            q2m_resources_refresh_post_bindings(m);
            return true;
        }

        MTLTextureUsage rtRead = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
        m->postSceneColor = q2m_make_tex(m->device, m->colorFormat, (uint32_t)w, (uint32_t)h,
                                         1, rtRead, MTLStorageModePrivate);
        if (!m->postSceneColor) {
            q2m_resources_refresh_post_bindings(m);
            return false;
        }
        m->postSceneColor.label = @"q2m.postScene";

        if (m->msaaSamples > 1) {
            m->postMsaaScene = q2m_make_msaa_color(m->device, m->colorFormat, (uint32_t)w, (uint32_t)h,
                                                   m->msaaSamples);
            if (!m->postMsaaScene) {
                q2m_resources_refresh_post_bindings(m);
                return false;
            }
            m->postMsaaScene.label = @"q2m.postMsaaScene";
        }

        if ((uint32_t)w != m->width || (uint32_t)h != m->height) {
            m->postDepthTex = q2m_make_depth(m->device, m->depthFormat, (uint32_t)w, (uint32_t)h,
                                             m->msaaSamples, NULL);
            if (!m->postDepthTex) {
                q2m_resources_refresh_post_bindings(m);
                return false;
            }
            m->postDepthTex.label = @"q2m.postDepth";
        }

        if (bloom) {
            m->postBloomColor = q2m_make_tex(m->device, m->colorFormat, (uint32_t)w, (uint32_t)h,
                                             1, rtRead, MTLStorageModePrivate);
            if (!m->postBloomColor) {
                q2m_resources_refresh_post_bindings(m);
                return false;
            }
            m->postBloomColor.label = @"q2m.postBloom";

            if (m->msaaSamples > 1) {
                m->postMsaaBloom = q2m_make_msaa_color(m->device, m->colorFormat, (uint32_t)w, (uint32_t)h,
                                                       m->msaaSamples);
                if (!m->postMsaaBloom) {
                    q2m_resources_refresh_post_bindings(m);
                    return false;
                }
                m->postMsaaBloom.label = @"q2m.postMsaaBloom";
            }

            uint32_t qw = (uint32_t)(w / 4 > 1 ? w / 4 : 1);
            uint32_t qh = (uint32_t)(h / 4 > 1 ? h / 4 : 1);
            for (int i = 0; i < 2; i++) {
                m->postQuarter[i] = q2m_make_tex(m->device, m->colorFormat, qw, qh,
                                                 1, rtRead, MTLStorageModePrivate);
                if (!m->postQuarter[i]) {
                    q2m_resources_refresh_post_bindings(m);
                    return false;
                }
                m->postQuarter[i].label = [NSString stringWithFormat:@"q2m.postQuarter[%d]", i];
            }
        }

        q2m_resources_refresh_post_bindings(m);
        return true;
    }
}

bool q2m_query_result(uint32_t qslot, bool *visible)
{
    Q2mRuntime *m = g_q2m;
    if (!m || qslot >= Q2M_MAX_FLARE_QUERIES) {
        if (visible)
            *visible = false;
        return true;
    }
    uint64_t need = m->visSubmittedSerial[qslot];
    if (need == 0) {
        if (visible)
            *visible = false;
        return true;
    }
    uint64_t done = atomic_load_explicit(&m->visCompleted[qslot], memory_order_relaxed);
    if ((done >> 1) < need)
        return false;
    if (visible)
        *visible = (done & 1ull) != 0ull;
    return true;
}

bool q2m_take_error(const char *func)
{
    Q2mRuntime *m = g_q2m;
    if (!m)
        return false;
    q2m_flush_cb_error(m);
    bool err = atomic_exchange(&m->hadError, false);
    if (err && func)
        q2m_logf(true, "q2m: error reported at %s\n", func);
    return err;
}
