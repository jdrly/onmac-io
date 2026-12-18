#pragma once

#ifndef __APPLE__
#error "mtl_local.h is macOS-only"
#endif

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <QuartzCore/CABase.h>
#import <CoreGraphics/CoreGraphics.h>

#if defined(__clang__)
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wmacro-redefined"
#endif
#include "tr_local.h"
#if defined(__clang__)
#pragma clang diagnostic pop
#endif

#include "mtl_shaders.h"

#include <dispatch/dispatch.h>
#include <dlfcn.h>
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

#define MTL_FRAME_SLOTS            3u
#define MTL_BLOOM_IMAGES           (1u + VK_NUM_BLOOM_PASSES * 2u)
#define MTL_BLUR_PIPELINES         (VK_NUM_BLOOM_PASSES * 2u)
#define MTL_FLARE_MASK_WORDS       ((MAX_FLARES + 63u) / 64u)
#define MTL_FLIP_SAMPLES           512u
#define MTL_STORAGE_BYTES          (MAX_FLARES * 256u)
#define MTL_DUMMY_VTX_BYTES        (SHADER_MAX_VERTEXES * 2u * sizeof(vec4_t))
#define MTL_VERTEX_BUFFER_BASE     8u

#define MTL_GEOM_BUFFER_DEFAULT    (4u * 1024u * 1024u)
#define MTL_GEOM_BUFFER_MAX        (32u * 1024u * 1024u)
#define MTL_UPLOAD_STAGING_DEFAULT (2u * 1024u * 1024u)
#define MTL_UPLOAD_STAGING_MAX     (32u * 1024u * 1024u)

#define MTL_MAX_TEXTURES           4096u
#define MTL_MAX_DESCRIPTORS        4096u
#define MTL_DESC_SCREENMAP_ID      1u
#define MTL_MAX_PSO_CACHE          1024u
#define MTL_MAX_DSS_CACHE          64u
#define MTL_INVALID_CACHE_INDEX    0xFFFFu

typedef enum {
	MTL_PRESENT_ASYNC = 0,
	MTL_PRESENT_TEAR,
	MTL_PRESENT_MAILBOX,
	MTL_PRESENT_WAIT
} mtl_present_mode_t;

typedef struct {
	uint16_t shaderType;
	uint8_t  fogStage;
	uint8_t  blendEnabled;
	uint8_t  srcBlend;
	uint8_t  dstBlend;
	uint8_t  colorWriteMask;
	uint8_t  alphaToCoverage;
	uint8_t  atFunc;
	uint8_t  colorMode;
	uint8_t  absLight;
	uint8_t  texMode;
	uint8_t  discardMode;
	uint8_t  fixedRgb;
	uint8_t  fixedAlpha;
	uint8_t  acff;
	uint32_t colorPixelFormat;
	uint32_t depthPixelFormat;
	uint32_t stencilPixelFormat;
	uint16_t sampleCount;
	uint16_t _pad;
} MtlPsoKey;

typedef struct {
	uint8_t depthTestEnable;
	uint8_t depthWriteEnable;
	uint8_t depthCompareEqual;
	uint8_t shadowPhase;
	uint8_t faceCulling;
	uint8_t _pad[3];
} MtlDssKey;

typedef struct {
	float    gamma;
	float    obScale;
	float    contrast;
	int      colorBlind;
	float    colorBlindStrength;
	float    greyscale;
	float    identityLight;
	float    bloomThreshold;
	float    bloomIntensity;
	float    bloomSaturation;
	float    bloomSceneSaturation;
	float    bloomSceneIntensity;
	int      dither;
	int      bloomThresholdMode;
	int      bloomModulate;
	uint32_t colorFormat;
	uint32_t captureFormat;
	uint32_t depthFormat;
	uint32_t captureWidth;
	uint32_t captureHeight;
	uint16_t msaaSamples;
	uint8_t  qlBloom;
	uint8_t  bloomWanted;
} MtlPostKey;

typedef struct {
	Vk_Pipeline_Def def;
	uint16_t        psoIndex[RENDER_PASS_COUNT];
	uint16_t        dssIndex;
	uint8_t         cullMode;
	uint8_t         fillMode;
	uint8_t         primitiveType;
	uint8_t         polygonOffset;
	uint8_t         shadowPhase;
	uint8_t         requiredVtxMask;
	uint8_t         requiredTexMask;
	uint8_t         _pad;
} MtlPipelineEntry;

@interface MtlRuntime : NSObject {
@public
	id<MTLDevice>        device;
	id<MTLCommandQueue>  queue;
	id<MTLLibrary>       library;
	CAMetalLayer        *layer;
	NSString            *metallibPath;
	double               metallibLoadMs;
	BOOL                 metallibCached;
	BOOL                 offscreen;
	BOOL                 debug;
	BOOL                 forcePresentPass;
	BOOL                 inplaceGammaEnabled;
	BOOL                 depthMemoryless;
	BOOL                 screenMapDepthMemoryless;

	MTLPixelFormat       colorFormat;
	MTLPixelFormat       captureFormat;
	MTLPixelFormat       depthFormat;
	NSUInteger           msaaSamples;
	NSUInteger           screenMapSamples;
	uint32_t             renderWidth;
	uint32_t             renderHeight;
	uint32_t             windowWidth;
	uint32_t             windowHeight;
	uint32_t             captureWidth;
	uint32_t             captureHeight;
	uint32_t             screenMapWidth;
	uint32_t             screenMapHeight;
	uint32_t             passWidth;
	uint32_t             passHeight;
	float                renderScaleX;
	float                renderScaleY;
	BOOL                 msaaActive;

	id<MTLTexture>       color[MTL_FRAME_SLOTS];
	id<MTLTexture>       presentColor[MTL_FRAME_SLOTS];
	id<MTLTexture>       slotPresentTex[MTL_FRAME_SLOTS];
	id<MTLTexture>       depth;
	id<MTLTexture>       msaaColor;
	id<MTLTexture>       screenMapColor;
	id<MTLTexture>       screenMapColorMsaa;
	id<MTLTexture>       screenMapDepth;
	id<MTLTexture>       capture;
	id<MTLTexture>       bloom[MTL_BLOOM_IMAGES];
	id<MTLTexture>       bloomFusedTex;
	BOOL                 bloomFused;
	VkRect2D             bloomRects[2][VK_BLOOM_RECTS];
	uint32_t             bloomRectCount[2];

	id<MTLRenderPipelineState> gammaPipeline;
	id<MTLRenderPipelineState> gammaNeutralPipeline;
	id<MTLRenderPipelineState> gammaInplacePipeline;
	id<MTLRenderPipelineState> gammaInplaceNeutralPipeline;
	id<MTLRenderPipelineState> capturePipeline;
	id<MTLRenderPipelineState> captureNeutralPipeline;
	id<MTLRenderPipelineState> copyPipeline;
	id<MTLRenderPipelineState> bloomExtractPipeline;
	id<MTLRenderPipelineState> bloomBlendPipeline;
	id<MTLRenderPipelineState> blurPipelines[MTL_BLUR_PIPELINES];
	id<MTLRenderPipelineState> qlBrightPipeline;
	id<MTLRenderPipelineState> qlBloomPipeline;
	id<MTLRenderPipelineState> qlCombinePipeline;
	id<MTLRenderPipelineState> qlCopyPipeline;
	id<MTLRenderPipelineState> qlBloomGammaPipeline;
	id<MTLRenderPipelineState> qlBloomCapturePipeline;
	id<MTLDepthStencilState>   postDepthDisabledDss;
	id<MTLSamplerState>        postSamplerLinear;
	id<MTLSamplerState>        postSamplerNearest;
	MtlPostKey                 postPsoKey;
	BOOL                       postPsoKeyValid;

	MtlPipelineEntry           pipelineEntries[MAX_VK_PIPELINES];
	MtlPsoKey                  psoCacheKeys[MTL_MAX_PSO_CACHE];
	id<MTLRenderPipelineState> psoCacheStates[MTL_MAX_PSO_CACHE];
	uint32_t                   psoCacheCount;
	MtlDssKey                  dssCacheKeys[MTL_MAX_DSS_CACHE];
	id<MTLDepthStencilState>   dssCacheStates[MTL_MAX_DSS_CACHE];
	uint32_t                   dssCacheCount;
	Vk_Sampler_Def             samplerDefs[MAX_VK_SAMPLERS];
	id<MTLSamplerState>        samplerStates[MAX_VK_SAMPLERS];
	uint32_t                   samplerCount;

	id<MTLTexture>             textures[MTL_MAX_TEXTURES];
	uint8_t                    texBound[MTL_MAX_TEXTURES];
	uint32_t                   nextTextureHint;
	id<MTLTexture>             descTextures[MTL_MAX_DESCRIPTORS];
	id<MTLSamplerState>        descSamplers[MTL_MAX_DESCRIPTORS];
	uint16_t                   descTexSlot[MTL_MAX_DESCRIPTORS];
	uint8_t                    descUsed[MTL_MAX_DESCRIPTORS];
	uint32_t                   nextDescHint;

	id<MTLBuffer>              uploadBuf[MTL_FRAME_SLOTS];
	uint32_t                   uploadBufSize[MTL_FRAME_SLOTS];
	uint32_t                   uploadBufOffset[MTL_FRAME_SLOTS];
	NSMutableArray            *slotRetired[MTL_FRAME_SLOTS];

	dispatch_semaphore_t        frameSem;
	BOOL                        frameSemHeld;
	id<MTLBuffer>               geomBuf[MTL_FRAME_SLOTS];
	uint32_t                    geomBufSizeNew;
	BOOL                        geomCapWarned;
	vk_tess_t                   tess[MTL_FRAME_SLOTS];
	id<MTLBuffer>               vboBuf;
	uint32_t                    vboBytes;
	uint32_t                    vboBytesPeak;
	id<MTLBuffer>               dummyVtxBuf;
	id<MTLBuffer>               storageBuf;
	id<MTLBuffer>               visBuf[MTL_FRAME_SLOTS];
	uint64_t                    slotVisMask[MTL_FRAME_SLOTS][MTL_FLARE_MASK_WORDS];
	BOOL                        slotVisAny[MTL_FRAME_SLOTS];
	id<MTLCommandBuffer>        slotGameCB[MTL_FRAME_SLOTS];
	id<MTLCommandBuffer>        lastPresentCB;
	double                      slotSubmitTime[MTL_FRAME_SLOTS];
	id<MTLCommandBuffer>        activeCB;
	id<MTLRenderCommandEncoder> activeEncoder;
	uint32_t                    frameSlot;
	uint32_t                    lastSubmittedSlot;
	uint32_t                    frameDepth;
	BOOL                        colorDrawn;
	BOOL                        screenMapDrawn;
	BOOL                        encHasMsaa;
	BOOL                        encIsScreenMap;
	BOOL                        encDepthMemoryless;
	BOOL                        encHasVisBuf;
	BOOL                        captureRendered;
	BOOL                        pendingClearColor;
	BOOL                        pendingClearColorExplicit;
	BOOL                        pendingClearDepth;
	BOOL                        pendingClearStencil;
	MTLClearColor               clearColor;
	double                      clearDepth;
	uint32_t                    clearStencil;

	uint32_t                    currentPipeline;
	BOOL                        currentPipelineValid;
	float                       currentMvp[16];
	BOOL                        mvpValid;
	uint32_t                    framePushSize;
	id<MTLBuffer>               vtxBuf[8];
	uint32_t                    vtxOff[8];
	uint32_t                    vtxCount[8];
	uint32_t                    vtxValidMask;
	BOOL                        drawOverflowed;
	id<MTLBuffer>               idxBuf;
	uint32_t                    idxOff;
	uint32_t                    numIndexes;
	VkDescriptorSet             descCurrent[VK_DESC_COUNT];
	uint32_t                    descUniformOffset;
	BOOL                        descUniformSet;

	BOOL                        encStateInit;
	id<MTLRenderPipelineState>  encPso;
	id<MTLDepthStencilState>    encDss;
	MTLCullMode                 encCullMode;
	MTLTriangleFillMode         encFillMode;
	float                       encDepthBias;
	float                       encDepthSlope;
	uint32_t                    encStencilRef;
	BOOL                        encMvpUploaded;
	id<MTLBuffer>               encUniformBuf;
	uint32_t                    encUniformOff;
	id<MTLBuffer>               encVtxBuf[8];
	uint32_t                    encVtxOff[8];
	id<MTLTexture>              encTex[4];
	id<MTLSamplerState>         encSampler[4];
	MTLViewport                 encViewport;
	MTLScissorRect              encScissor;
	BOOL                        encViewportValid;

	uint64_t                    framesRendered;
	uint64_t                    drawCalls;
	uint64_t                    indexedDrawCalls;
	uint64_t                    vboAllocs;
	uint64_t                    vboDraws;
	uint64_t                    vboIboDraws;
	uint64_t                    vboIndices;
	uint64_t                    skyDraws;
	uint64_t                    fogDraws;
	uint64_t                    dlightDraws;
	uint64_t                    qlBloomDraws;
	uint64_t                    qlBloomFusedDraws;
	uint64_t                    classicBloomDraws;
	uint64_t                    flareDots;
	uint64_t                    screenMapPasses;
	uint64_t                    shadowDraws;
	uint64_t                    presentPassDraws;
	uint64_t                    presentPassBypass;
	uint64_t                    presentPassInplace;
	uint64_t                    statsDraws;
	uint64_t                    statsVboDraws;
	uint64_t                    statsVboIboDraws;
	uint64_t                    statsVboIndices;
	uint64_t                    alphaUploads;
	uint64_t                    videoUploads;
	uint64_t                    staticTexUntracked;
	uint64_t                    geomHighWater;
	uint32_t                    psoCreatedTotal;
	uint32_t                    psoCreatedAfterFrame1;

	mtl_present_mode_t          presentMode;
	BOOL                        oneOnItsWay;
	int                         displaySync;
	CGDirectDisplayID           displayID;
	double                      lastDisplayCheck;
	double                      refresh;
	double                      lastVblank;
	double                      targetVblank;
	double                      lastPresent;
	double                      lastSwap;
	double                      frameTime;
	double                      margin;
	double                      fixedLead;
	int                         inFlight;
	uint64_t                    shown;
	uint64_t                    dropped;
	uint64_t                    late;

	float                       flipDelay[MTL_FLIP_SAMPLES];
	float                       flipReport[MTL_FLIP_SAMPLES];
	uint32_t                    flipCount;
	uint32_t                    flipPhase[10];
	double                      phaseCos;
	double                      phaseSin;
	uint32_t                    phaseCount;

	double                      gpuSum;
	double                      gpuWorst;
	uint32_t                    gpuCount;
	float                       gpuSamples[MTL_FLIP_SAMPLES];
	uint32_t                    gpuSampleCount;

	double                      presentGpuSum;
	double                      presentGpuWorst;
	uint32_t                    presentGpuCount;

	float                       frameSamples[MTL_FLIP_SAMPLES];
	uint32_t                    frameSampleCount;

	double                      frameBeginTime;
	double                      submitSum;
	uint32_t                    submitCount;
	float                       submitSamples[MTL_FLIP_SAMPLES];
	uint32_t                    submitSampleCount;

	uint64_t                    statsInterval;
	uint64_t                    statsFrames;
	double                      statsWindowStart;

	pthread_mutex_t             asyncLock;
	pthread_cond_t              asyncCond;
	pthread_t                   asyncThread;
	BOOL                        asyncStarted;
	BOOL                        asyncStop;
	BOOL                        asyncIdle;
	BOOL                        asyncBusy;
	BOOL                        asyncPartial;
	uint64_t                    asyncSeq;
	id<MTLTexture>              asyncPresentTex;
	double                      asyncSwapTime;

	pthread_mutex_t             onWayLock;
	pthread_cond_t              onWayCond;
	BOOL                        onWayStop;
	BOOL                        onWayIdle;
	int                         asyncOnWay;
	int                         asyncSlowFlips;
	int                         asyncFastFlips;
	BOOL                        asyncComposited;

	os_unfair_lock              statsLock;
}

- (void)releaseAllObjects;
@end

extern MtlRuntime *g_mtl;

qboolean       mtl_ui_neutral( void );
void           mtl_create_attachments( MtlRuntime *m );
void           mtl_destroy_attachments( MtlRuntime *m );
id<MTLTexture> mtl_ensure_present_color( MtlRuntime *m, uint32_t slot );
void           mtl_update_layer_geometry( MtlRuntime *m );

void     mtl_post_build_pipelines( MtlRuntime *m );
void     mtl_post_release_pipelines( MtlRuntime *m );
BOOL     mtl_present_pass_needed( MtlRuntime *m, BOOL neutral, BOOL bloomFused );
BOOL     mtl_present_inplace_ok( MtlRuntime *m, BOOL neutral, BOOL bloomFused );
void     mtl_encode_post_quad( MtlRuntime *m, id<MTLCommandBuffer> cb, id<MTLTexture> src,
                               id<MTLTexture> dst, id<MTLRenderPipelineState> pso,
                               uint32_t dstW, uint32_t dstH, BOOL letterbox, BOOL nearest );
void     mtl_post_encode_bloom_gamma( MtlRuntime *m, id<MTLCommandBuffer> cb, id<MTLTexture> sceneTex,
                                      id<MTLTexture> bloomTex, id<MTLTexture> dst,
                                      id<MTLRenderPipelineState> pso, uint32_t dstW, uint32_t dstH );

void                       mtl_pipeline_init( MtlRuntime *m );
void                       mtl_pipeline_shutdown( MtlRuntime *m );
void                       mtl_pipeline_release_world( MtlRuntime *m );
id<MTLRenderPipelineState> mtl_pipeline_get_pso( MtlRuntime *m, uint32_t index, renderPass_t pass );
id<MTLDepthStencilState>   mtl_pipeline_get_dss( MtlRuntime *m, uint32_t index );
id<MTLSamplerState>        mtl_find_sampler( MtlRuntime *m, const Vk_Sampler_Def *def );

void                mtl_image_init( MtlRuntime *m );
void                mtl_image_shutdown( MtlRuntime *m );
void                mtl_image_begin_slot( MtlRuntime *m, uint32_t slot );
void                mtl_image_retire_object( MtlRuntime *m, id obj );
id<MTLTexture>      mtl_image_desc_texture( MtlRuntime *m, VkDescriptorSet desc );
id<MTLSamplerState> mtl_image_desc_sampler( MtlRuntime *m, VkDescriptorSet desc );
void                mtl_image_mark_desc_bound( MtlRuntime *m, VkDescriptorSet desc );

void     mtl_buffers_init( MtlRuntime *m );
void     mtl_discard_frame( MtlRuntime *m );
void     mtl_buffers_shutdown( MtlRuntime *m );
void     mtl_buffers_request_grow( MtlRuntime *m, uint64_t requiredBytes );
void     mtl_buffers_grow_if_needed( MtlRuntime *m );
id<MTLRenderCommandEncoder> mtl_ensure_render_pass( MtlRuntime *m );
void     mtl_end_render_pass_ex( MtlRuntime *m, BOOL storeDepth, BOOL storeStencil, BOOL storeMsaa );

void     mtl_draw_reset_encoder_cache( MtlRuntime *m );
void     mtl_draw_reset_frame_state( MtlRuntime *m );

void     mtl_present_init( MtlRuntime *m );
void     mtl_present_shutdown( MtlRuntime *m );
void     mtl_present_sync_display( MtlRuntime *m );
void     mtl_present_async_pause( MtlRuntime *m );
BOOL     mtl_use_letterbox( void );
BOOL     mtl_use_nearest_scale( void );
void     mtl_present_record_gpu_time( MtlRuntime *m, double gpuSec );
void     mtl_present_record_present_gpu_time( MtlRuntime *m, double gpuSec );
void     mtl_present_record_submit_time( MtlRuntime *m, double submitSec );
void     mtl_present_notify_offscreen_complete( MtlRuntime *m, double swapped, uintptr_t texId );
void     mtl_present_log_stats_if_due( MtlRuntime *m, BOOL force );
int      mtl_present_active_thread_count( void );
void     mtl_trace_line( const char *format, ... ) __attribute__((format(printf, 1, 2)));
void     mtl_trace_flush( void );
void     mtl_trace_close( void );
