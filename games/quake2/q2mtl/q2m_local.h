/*
Copyright (C) 2026 QL on Mac contributors

This program is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2 of the License, or
(at your option) any later version.
*/

#pragma once

#ifndef __APPLE__
#error "q2m_local.h is macOS-only"
#endif

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <QuartzCore/CABase.h>
#import <CoreGraphics/CoreGraphics.h>

#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <mach/mach_time.h>
#include <math.h>
#include <os/lock.h>
#include <pthread.h>
#include <pthread/qos.h>
#include <stdatomic.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "q2m_backend.h"
#include "q2m_cmd.h"
#include "q2m_variants.h"

#define Q2M_FRAME_SLOTS   3u
#define Q2M_FLIP_SAMPLES  512u
#define Q2M_MAX_TEXTURES   4096u
#define Q2M_MAX_BUFFERS    2048u
#define Q2M_VIS_MASK_WORDS ((Q2M_MAX_FLARE_QUERIES + 63u) / 64u)

typedef struct {
    uint64_t words[Q2M_VIS_MASK_WORDS];
    BOOL     any;
} Q2mVisMask;

typedef enum {
    Q2M_PRESENT_ASYNC = 0,
    Q2M_PRESENT_TEAR,
    Q2M_PRESENT_MAILBOX,
    Q2M_PRESENT_WAIT,
} q2m_present_mode_t;

typedef struct {
    bool           allocated;
    bool           defined;
    bool           isLightmap;
    q2m_tex_kind_t kind;
    int            w;
    int            h;
    int            levels;
    q2m_sampler_t  sampler;
} Q2mTexMeta;

typedef struct {
    bool           allocated;
    q2m_buf_kind_t kind;
    size_t         size;
} Q2mBufMeta;

@interface Q2mDeferredItem : NSObject {
@public
    uint64_t retireSerial;
    id       object;
}
@end

@interface Q2mRuntime : NSObject {
@public
    id<MTLDevice>              device;
    id<MTLCommandQueue>        queue;
    id<MTLLibrary>             library;
    CAMetalLayer              *layer;
    NSString                  *metallibPath;
    double                     metallibLoadMs;
    BOOL                       metallibCached;
    BOOL                       offscreen;
    BOOL                       depthMemoryless;
    atomic_bool                hadError;
    char                       cbErrorMsg[256];

    MTLPixelFormat             colorFormat;
    MTLPixelFormat             depthFormat;
    NSUInteger                 msaaSamples;
    uint32_t                   width;
    uint32_t                   height;
    int                        swapInterval;
    BOOL                       inplaceGammaEnabled;
    BOOL                       gammaIdentity;
    uint8_t                    gammaLut[256];
    float                      gammaLutFloat[256];

    id<MTLTexture>             frameColor[Q2M_FRAME_SLOTS];
    id<MTLTexture>             presentColor[Q2M_FRAME_SLOTS];
    id<MTLTexture>             slotPresentTex[Q2M_FRAME_SLOTS];
    id<MTLTexture>             msaaColor;
    id<MTLTexture>             msaaColorPrivate;
    id<MTLTexture>             depthTex;
    id<MTLTexture>             postSceneColor;
    id<MTLTexture>             postBloomColor;
    id<MTLTexture>             postQuarter[2];
    id<MTLTexture>             postMsaaScene;
    id<MTLTexture>             postMsaaBloom;
    id<MTLTexture>             postDepthTex;
    uint32_t                   postTexIds[4];
    q2m_sampler_t              postTexSamplers[4];
    BOOL                       postTexBound[4];

    id<MTLBuffer>              frameRing[Q2M_FRAME_SLOTS];
    uint32_t                   frameRingSize[Q2M_FRAME_SLOTS];
    id<MTLBuffer>              visBuf[Q2M_FRAME_SLOTS];
    uint64_t                   visSubmittedSerial[Q2M_MAX_FLARE_QUERIES];
    atomic_uint_least64_t      visCompleted[Q2M_MAX_FLARE_QUERIES];

    dispatch_semaphore_t       frameSem;
    BOOL                       frameSemHeld;
    id<MTLCommandBuffer>       openCB;
    id<MTLCommandBuffer>       lastUploadCB;
    id<MTLCommandBuffer>       slotGameCB[Q2M_FRAME_SLOTS];
    uint64_t                   slotSerial[Q2M_FRAME_SLOTS];
    id<MTLCommandBuffer>       lastPresentCB;
    double                     slotSubmitTime[Q2M_FRAME_SLOTS];
    uint32_t                   frameSlot;
    uint32_t                   lastSubmittedSlot;
    BOOL                       hasSubmittedFrame;
    uint64_t                   frameSerial;
    atomic_uint_least64_t      completedSerial;

    NSMutableArray<Q2mDeferredItem *> *deferred;
    os_unfair_lock             deferredLock;

    Q2mTexMeta                 texMeta[Q2M_MAX_TEXTURES];
    id<MTLTexture>             texObjs[Q2M_MAX_TEXTURES];
    id<MTLSamplerState>        texSamplers[Q2M_MAX_TEXTURES];
    Q2mBufMeta                 bufMeta[Q2M_MAX_BUFFERS];
    id<MTLBuffer>              bufObjs[Q2M_MAX_BUFFERS];

    uint64_t                   framesRendered;
    uint64_t                   totalDraws;
    uint64_t                   totalShadowDraws;
    uint64_t                   totalTris;
    uint64_t                   totalSegments;
    uint64_t                   totalEncoders;
    uint64_t                   totalUploads;
    uint64_t                   totalLightmapUpdates;
    uint64_t                   totalUploadAfterUse;
    uint64_t                   totalUploadAfterUseLm;
    uint64_t                   totalUploadAfterUseOther;
    uint64_t                   invalidCount;
    BOOL                       worldVbo;
    int                        lightmapPages;
    uint32_t                   ringHighWater;
    uint32_t                   psoCount;
    uint32_t                   psoAfterFrame1;
    uint64_t                   tileGammaFrames;
    uint64_t                   tileGammaBypass;
    uint64_t                   gammaFallbackFrames;
    uint64_t                   totalWarpFrames;
    uint32_t                   lastBloomPasses;
    uint64_t                   lastFrameEncoders;
    uint64_t                   lastRenderEncoders;

    uint64_t                   statsDraws;
    uint64_t                   statsShadowDraws;
    uint64_t                   statsTris;
    uint64_t                   statsSegments;
    uint64_t                   statsEncoders;
    uint64_t                   statsUploads;

    q2m_present_mode_t         presentMode;
    BOOL                       oneOnItsWay;
    int                        displaySync;
    double                     refresh;
    double                     lastVblank;
    double                     targetVblank;
    double                     lastPresent;
    double                     lastSwap;
    double                     frameTime;
    double                     margin;
    double                     fixedLead;
    int                        inFlight;
    uint64_t                   shown;
    uint64_t                   dropped;
    uint64_t                   late;

    float                      flipDelay[Q2M_FLIP_SAMPLES];
    float                      flipReport[Q2M_FLIP_SAMPLES];
    uint32_t                   flipCount;
    uint32_t                   flipPhase[10];
    double                     phaseCos;
    double                     phaseSin;
    uint32_t                   phaseCount;

    double                     gpuSum;
    double                     gpuWorst;
    uint32_t                   gpuCount;
    float                      gpuSamples[Q2M_FLIP_SAMPLES];
    uint32_t                   gpuSampleCount;

    double                     presentGpuSum;
    double                     presentGpuWorst;
    uint32_t                   presentGpuCount;

    float                      frameSamples[Q2M_FLIP_SAMPLES];
    uint32_t                   frameSampleCount;

    double                     frameBeginTime;
    double                     submitSum;
    uint32_t                   submitCount;
    float                      submitSamples[Q2M_FLIP_SAMPLES];
    uint32_t                   submitSampleCount;

    uint64_t                   statsInterval;
    uint64_t                   statsFrames;
    double                     statsWindowStart;

    pthread_mutex_t            asyncLock;
    pthread_cond_t             asyncCond;
    pthread_t                  asyncThread;
    BOOL                       asyncStarted;
    BOOL                       asyncStop;
    BOOL                       asyncIdle;
    BOOL                       asyncBusy;
    uint64_t                   asyncSeq;
    id<MTLTexture>             asyncPresentTex;
    double                     asyncSwapTime;

    int                        asyncOnWay;
    int                        asyncSlowFlips;
    int                        asyncFastFlips;
    BOOL                       asyncComposited;

    os_unfair_lock             statsLock;
}

- (void)releaseSessionObjects;
@end

typedef struct {
    uint64_t   draws;
    uint64_t   shadowDraws;
    uint64_t   tris;
    uint64_t   segments;
    uint64_t   encoders;
    uint64_t   renderEncoders;
    uint64_t   uploads;
    uint64_t   lightmapUpdates;
    uint64_t   uploadAfterUse;
    uint64_t   uploadAfterUseLm;
    uint64_t   uploadAfterUseOther;
    uint64_t   invalid;
    uint32_t   bloomPasses;
    uint32_t   warpDraws;
    BOOL       tileGammaApplied;
    BOOL       gammaFallbackApplied;
    Q2mVisMask visMask;
} Q2mEncodeStats;

extern Q2mRuntime *g_q2m;

void q2m_wait_idle(Q2mRuntime *m);
void q2m_update_layer_geometry(Q2mRuntime *m);
id<MTLTexture> q2m_ensure_present_color(Q2mRuntime *m, uint32_t slot);
id<MTLTexture> q2m_ensure_msaa_private(Q2mRuntime *m);
void q2m_resources_refresh_post_bindings(Q2mRuntime *m);

void q2m_pipeline_init(Q2mRuntime *m);
void q2m_pipeline_reset_for_library(id<MTLDevice> dev, id<MTLLibrary> lib);
id<MTLRenderPipelineState> q2m_pipeline_get_pso(Q2mRuntime *m, q2m_pso_key_t key, BOOL isRuntimeDraw);
id<MTLDepthStencilState> q2m_pipeline_get_dss(Q2mRuntime *m, q2m_dss_t dss);
id<MTLDepthStencilState> q2m_pipeline_get_clear_dss(Q2mRuntime *m, BOOL clearDepth, BOOL clearStencil);
id<MTLSamplerState> q2m_pipeline_get_sampler(Q2mRuntime *m, q2m_sampler_t sampler);
uint32_t q2m_pipeline_cached_pso_count(void);

void q2m_encode_frame(Q2mRuntime *m, id<MTLCommandBuffer> cb, uint32_t slot,
                      id<MTLBuffer> ringBuf, const q2m_frame_t *frame, Q2mEncodeStats *outStats);

void q2m_resources_init(Q2mRuntime *m);
void q2m_resources_shutdown(Q2mRuntime *m);
void q2m_defer_release(Q2mRuntime *m, id obj);
void q2m_drain_deferred(Q2mRuntime *m, uint64_t upToSerial);
id<MTLBuffer> q2m_ring_ensure(Q2mRuntime *m, uint32_t slot, uint32_t requiredBytes);
BOOL q2m_resource_get_tex_and_sampler(Q2mRuntime *m, uint32_t tex_id,
                                      id<MTLTexture> __autoreleasing *outTex,
                                      id<MTLSamplerState> __autoreleasing *outSampler);
void q2m_resource_make_query(Q2mRuntime *m, q2m_res_query_t *outQuery);

void q2m_present_start(Q2mRuntime *m);
void q2m_present_stop(Q2mRuntime *m);
void q2m_present_pause(Q2mRuntime *m);
void q2m_present_resume(Q2mRuntime *m);
void q2m_present_frame(Q2mRuntime *m, uint32_t slot, double submitTime);
void q2m_present_record_gpu_time(Q2mRuntime *m, double gpuSec);
void q2m_present_record_present_gpu_time(Q2mRuntime *m, double gpuSec);
void q2m_present_record_submit_time(Q2mRuntime *m, double submitSec);
void q2m_present_notify_offscreen_complete(Q2mRuntime *m, double swapped, uintptr_t texId);
void q2m_present_log_stats_if_due(Q2mRuntime *m, BOOL force);
int  q2m_present_active_thread_count(void);
void q2m_trace_line(const char *format, ...) __attribute__((format(printf, 1, 2)));
void q2m_trace_open(void);
void q2m_trace_flush(void);
void q2m_trace_close(void);
