// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifndef __Q4M_METAL_H__
#define __Q4M_METAL_H__

#ifndef __APPLE__
#error "q4m_metal.h is macOS-only"
#endif

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <MetalFX/MetalFX.h>
#import <QuartzCore/CAMetalLayer.h>
#import <QuartzCore/CABase.h>
#import <CoreGraphics/CoreGraphics.h>

#include <dispatch/dispatch.h>
#include <errno.h>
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
#include <time.h>
#include <unistd.h>

#include "q4m_abi.h"
#include "q4m_cmd.h"
#include "q4m_sched.h"
#include "q4m_state.h"
#include "q4m_variants.h"

#define Q4M_SCALE_SLOTS      12u
#define Q4M_FRAME_SLOTS      3u
#define Q4M_UPLOAD_SLOTS     4u
#define Q4M_FLIP_SAMPLES     512u
#define Q4M_MAX_TEXTURES     4096u
#define Q4M_MAX_SAMPLERS     32u
#define Q4M_MAX_STATIC_BUFS  4096u
#define Q4M_MAX_DYN_OVERFLOW 14u
#define Q4M_DYN_CHUNK_SHIFT  28u
#define Q4M_DYN_OFFSET_MASK  ((1u << Q4M_DYN_CHUNK_SHIFT) - 1u)

typedef enum {
	Q4M_PRESENT_ASYNC = 0,
	Q4M_PRESENT_TEAR,
	Q4M_PRESENT_MAILBOX,
	Q4M_PRESENT_WAIT
} q4m_present_mode_t;

typedef struct {
	__strong MTLTextureDescriptor *pending;
	__strong NSString            *poolKey;
	uint64_t                     poolGeneration;
	__strong id<MTLTexture>      baseTex;
	__strong id<MTLTexture>      sampleTex;
	__strong id<MTLSamplerState> sampler;
	q4m_image_desc_t             desc;
	BOOL                         used;
} q4m_tex_slot_t;

typedef struct {
	q4m_sampler_desc_t           key;
	__strong id<MTLSamplerState> state;
	BOOL                         used;
} q4m_sampler_entry_t;

@interface Q4MRuntime : NSObject {
@public
	id<MTLDevice>              device;
	id<MTLCommandQueue>        queue;
	CAMetalLayer              *layer;
	BOOL                       offscreen;
	BOOL                       debug;
	BOOL                       depthMemoryless;
	BOOL                       warmedUp;

	MTLPixelFormat             colorFormat;
	MTLPixelFormat             depthFormat;
	uint32_t                   width;
	uint32_t                   height;
	uint32_t                   samples;
	uint32_t                   ringMegs;

	id<MTLTexture>             color[Q4M_FRAME_SLOTS];
	id<MTLTexture>             presentTex[Q4M_FRAME_SLOTS];
	id<MTLTexture>             slotPresentTex[Q4M_FRAME_SLOTS];
	id<MTLTexture>             depth;
	id<MTLTexture>             depthMemorylessTex;
	id<MTLTexture>             msaaColor;
	id<MTLTexture>             msaaDepth;
	id<MTLTexture>             msaaDepthMemorylessTex;
	id<MTLTexture>             whiteTex;
	id<MTLSamplerState>        defaultSampler;
	id<MTLSamplerState>        postSamplerLinear;
	id<MTLSamplerState>        postSamplerNearest;
	NSMutableArray            *slotRetired[Q4M_FRAME_SLOTS];

	id<MTLBuffer>              dynBuf[Q4M_FRAME_SLOTS];
	uint8_t                   *dynPtr[Q4M_FRAME_SLOTS];
	uint32_t                   dynSize;
	uint32_t                   dynCursor[Q4M_FRAME_SLOTS];
	uint32_t                   dynGrowTarget;
	id<MTLBuffer>              dynOverflowBuf[Q4M_FRAME_SLOTS][Q4M_MAX_DYN_OVERFLOW];
	uint8_t                   *dynOverflowPtr[Q4M_FRAME_SLOTS][Q4M_MAX_DYN_OVERFLOW];
	uint32_t                   dynOverflowSize[Q4M_FRAME_SLOTS][Q4M_MAX_DYN_OVERFLOW];
	uint32_t                   dynOverflowCursor[Q4M_FRAME_SLOTS][Q4M_MAX_DYN_OVERFLOW];
	uint32_t                   dynOverflowCount[Q4M_FRAME_SLOTS];

	id<MTLBuffer>              stageBuf[Q4M_FRAME_SLOTS];
	uint8_t                   *stagePtr[Q4M_FRAME_SLOTS];
	uint32_t                   stageSize[Q4M_FRAME_SLOTS];
	uint32_t                   stageCursor[Q4M_FRAME_SLOTS];

	id<MTLBuffer>              uploadStageBuf[Q4M_UPLOAD_SLOTS];
	uint8_t                   *uploadStagePtr[Q4M_UPLOAD_SLOTS];
	uint32_t                   uploadStageSize[Q4M_UPLOAD_SLOTS];
	uint32_t                   uploadStageCursor[Q4M_UPLOAD_SLOTS];
	id<MTLCommandBuffer>       uploadStageCB[Q4M_UPLOAD_SLOTS];
	uint32_t                   uploadStageIdx;

	id<MTLBuffer>              staticBufs[Q4M_MAX_STATIC_BUFS];
	id<MTLCommandBuffer>       uploadCB;
	id<MTLCommandBuffer>       lastUploadCB;
	id<MTLBlitCommandEncoder>  uploadBlit;
	id<MTLEvent>               uploadEvent;
	uint64_t                   uploadEventVal;
	uint64_t                   uploadEventPending;
	id<MTLFence>               blitFence;
	uint64_t                   copyRenderSkipped;

	q4m_tex_slot_t             texSlots[Q4M_MAX_TEXTURES];
	q4m_sampler_entry_t        samplerCache[Q4M_MAX_SAMPLERS];
	uint32_t                   samplerCount;

	dispatch_semaphore_t       frameSem;
	BOOL                       frameSemHeld;
	id<MTLCommandBuffer>       slotGameCB[Q4M_FRAME_SLOTS];
	id<MTLCommandBuffer>       lastPresentCB;
	int                        slotFrame[Q4M_FRAME_SLOTS];
	double                     slotSubmitTime[Q4M_FRAME_SLOTS];
	uint32_t                   frameSlot;
	uint32_t                   lastSubmittedSlot;

	uint64_t                   framesRendered;
	uint64_t                   drawCalls;
	uint64_t                   statsDraws;
	uint64_t                   statsSegments;
	uint64_t                   statsSkippedSegs;
	uint64_t                   statsDontCareStores;
	uint64_t                   statsCopiesColor;
	uint64_t                   statsCopiesDepth;
	uint64_t                   statsOutOfFrameUploads;
	uint64_t                   statsUploadWaits;
	uint64_t                   statsRingOverflows;
	uint64_t                   progSkip;
	uint64_t                   inplaceGammaDraws;
	uint64_t                   fallbackGammaDraws;
	uint64_t                   ringHighWater;
	uint32_t                   psoAfterFrame1;

	q4m_present_mode_t         presentMode;
	BOOL                       oneOnItsWay;
	int                        displaySync;
	CGDirectDisplayID          displayID;
	double                     lastDisplayCheck;
	double                     refresh;
	double                     lastVblank;
	double                     targetVblank;
	double                     lastPresent;
	double                     lastSwap;
	double                     frameTime;
	double                     margin;
	int                        inFlight;
	uint64_t                   shown;
	uint64_t                   dropped;
	uint64_t                   late;

	float                      flipDelay[Q4M_FLIP_SAMPLES];
	uint32_t                   flipCount;

	double                     gpuSum;
	double                     gpuWorst;
	uint32_t                   gpuCount;
	float                      gpuSamples[Q4M_FLIP_SAMPLES];
	uint32_t                   gpuSampleCount;

	uint64_t                   statsInterval;
	q4m_gpu_sample_t           completedTiming;
	id<MTLFXSpatialScaler>     spatialScalers[Q4M_SCALE_SLOTS];
	uint32_t                   nextScaler;
	NSMutableDictionary<NSString *, id<MTLTexture>> *sceneTargets;
	NSMutableArray<NSString *> *sceneKeys;
	uint64_t                   poolGeneration;
	uint64_t                   statsScalerNew;
	uint64_t                   statsTargetNew;
	uint64_t                   statsMetalFX;
	int                        sceneScale;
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
	int                        asyncFrame;
	double                     asyncSwapTime;

	pthread_mutex_t            onWayLock;
	pthread_cond_t             onWayCond;
	BOOL                       onWayStop;
	BOOL                       onWayIdle;
	int                        asyncOnWay;
	int                        asyncSlowFlips;
	int                        asyncFastFlips;
	BOOL                       asyncComposited;

	os_unfair_lock             statsLock;
}

- (void)releaseAllObjects;
@end

extern Q4MRuntime *g_q4m;

void q4m_present_init( Q4MRuntime *m );
void q4m_present_shutdown( Q4MRuntime *m );
void q4m_present_sync_display( Q4MRuntime *m );
void q4m_present_async_pause( Q4MRuntime *m );
void RB_ShutdownVideoCapture();
void q4m_present_frame( Q4MRuntime *m, int swapInterval );
void q4m_present_record_gpu_time( Q4MRuntime *m, double gpuSec, int frame, unsigned int generation );
void q4m_present_notify_offscreen_complete( Q4MRuntime *m, double swapped, uintptr_t texId, int frame );
void q4m_present_log_stats_if_due( Q4MRuntime *m, BOOL force );
int  q4m_present_active_thread_count( void );
void q4m_trace_line( const char *format, ... ) __attribute__((format(printf, 1, 2)));
void q4m_trace_flush( void );
void q4m_trace_close( void );

void q4m_device_retire_object( Q4MRuntime *m, id obj );
void q4m_device_wait_all_command_buffers( Q4MRuntime *m );
uint32_t q4m_device_clamp_samples( id<MTLDevice> dev, int requested );

bool q4m_buffers_init( Q4MRuntime *m, uint32_t ringMegs, char *outReason, int reasonLength );
void q4m_buffers_shutdown( Q4MRuntime *m );
void q4m_buffers_begin_slot( Q4MRuntime *m, uint32_t slot );
void q4m_buffers_grow_if_needed( Q4MRuntime *m );
void *q4m_buffers_alloc_staging( Q4MRuntime *m, size_t bytes, size_t alignment,
                                 id<MTLBuffer> __autoreleasing *outBuf, uint32_t *outOffset );
id<MTLBlitCommandEncoder> q4m_buffers_ensure_upload_blit( Q4MRuntime *m );
void q4m_buffers_flush_uploads( Q4MRuntime *m, BOOL wait );

bool q4m_texture_init( Q4MRuntime *m, char *outReason, int reasonLength );
void q4m_texture_shutdown( Q4MRuntime *m );
id<MTLSamplerState> q4m_texture_get_sampler( Q4MRuntime *m, const q4m_sampler_desc_t *desc );
id<MTLTexture> q4m_texture_get_sample( Q4MRuntime *m, uint32_t handle, id<MTLSamplerState> __autoreleasing *outSampler );
id<MTLTexture> q4m_texture_get_attachment( Q4MRuntime *m, uint32_t handle );

bool q4m_pipeline_init( Q4MRuntime *m, char *outReason, int reasonLength );
void q4m_pipeline_warmup( Q4MRuntime *m, uint32_t samples );
id<MTLRenderPipelineState> q4m_pipeline_get_pso( Q4MRuntime *m, q4m_pso_key_t key );
id<MTLDepthStencilState> q4m_pipeline_get_dss( Q4MRuntime *m, uint32_t packedDss );

MTLRenderPassDescriptor *q4m_rt_prepare_pass( Q4MRuntime *m, const q4m_segment_t *seg, uint32_t slot,
                                              const q4m_seg_plan_t *plan,
                                              id<MTLTexture> __autoreleasing *outColorTex,
                                              id<MTLTexture> __autoreleasing *outResolveColor,
                                              id<MTLTexture> __autoreleasing *outDepthTex,
                                              id<MTLTexture> __autoreleasing *outResolveDepth,
                                              uint32_t *outW, uint32_t *outH );
void q4m_rt_resolve_textures( Q4MRuntime *m, const q4m_segment_t *seg, uint32_t slot,
                              id<MTLTexture> __autoreleasing *outResolveColor,
                              id<MTLTexture> __autoreleasing *outResolveDepth );
void q4m_rt_encode_copy_render( Q4MRuntime *m, id<MTLCommandBuffer> cb, const q4m_segment_t *seg,
                                id<MTLTexture> resolveColor, id<MTLTexture> resolveDepth,
                                BOOL *ioFencePending );

bool q4m_post_upscale( Q4MRuntime *m, id<MTLCommandBuffer> cb, uint32_t handle, id<MTLTexture> output );
void q4m_post_init( Q4MRuntime *m );
void q4m_post_resize( Q4MRuntime *m );
void q4m_post_shutdown( Q4MRuntime *m );
bool q4m_post_color_mapping_needed( const q4m_cmd_list_t *list );
bool q4m_post_can_use_inplace_gamma( Q4MRuntime *m, const q4m_cmd_list_t *list, uint32_t segIdx );
bool q4m_post_encode_inplace_tile_gamma( Q4MRuntime *m, id<MTLRenderCommandEncoder> enc,
                                         const q4m_cmd_list_t *list, uint32_t rtW, uint32_t rtH,
                                         bool hasDepth );
id<MTLTexture> q4m_post_encode_fallback_gamma( Q4MRuntime *m, id<MTLCommandBuffer> cb,
                                               const q4m_cmd_list_t *list, uint32_t slot,
                                               id<MTLTexture> srcTex );

#endif /* !__Q4M_METAL_H__ */
