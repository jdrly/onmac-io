/*
 * mtl_local.h - Internal Objective-C Metal runtime state for q1mtl (macOS arm64).
 * Provenance: adapted from renderermtl/mtl_local.h at commit 68ba090.
 * License: LGPL-2.1-or-later (combined into ezQuake under GPL-2.0-or-later).
 */
#pragma once

#ifndef __APPLE__
#error "mtl_local.h is macOS-only"
#endif

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <QuartzCore/CABase.h>
#import <CoreGraphics/CoreGraphics.h>

#include <SDL.h>
#include <SDL_metal.h>

#if defined(__clang__)
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wmacro-redefined"
#endif
#include "quakedef.h"
#include "gl_model.h"
#include "gl_local.h"
#include "gl_framebuffer.h"
#include "glm_draw.h"
#include "r_aliasmodel.h"
#include "r_buffers.h"
#include "r_local.h"
#include "r_matrix.h"
#include "r_renderer.h"
#include "r_state.h"
#include "r_texture.h"
#include "r_texture_internal.h"
#include "r_trace.h"
#include "r_vao.h"
#include "glm_texture_arrays.h"
#include "tr_types.h"
#if defined(__clang__)
#pragma clang diagnostic pop
#endif

#include "q1mtl_shared.h"
#include "mtl_shaders.h"
#include "mtl_common.h"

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

#define Q1M_FRAME_SLOTS             3u
#define Q1M_FLIP_SAMPLES            512u
#define Q1M_MAX_TEXTURE_UNITS       32u
#define Q1M_UPLOAD_STAGING_DEFAULT  (512u * 1024u)
#define Q1M_UPLOAD_STAGING_MAX      (4u * 1024u * 1024u)
#define Q1M_TRANSIENT_VTX_DEFAULT   (64u * 1024u)
#define Q1M_TRANSIENT_VTX_MAX       (1024u * 1024u)

extern cvar_t r_swapInterval;
extern cvar_t vid_vsync_lag_fix;

typedef enum {
	Q1M_PRESENT_ASYNC = 0,
	Q1M_PRESENT_TEAR,
	Q1M_PRESENT_MAILBOX,
	Q1M_PRESENT_WAIT
} q1m_present_mode_t;

typedef enum {
	Q1M_PROG_HUD_IMAGE = 0,
	Q1M_PROG_HUD_CIRCLE,
	Q1M_PROG_SIMPLE,
	Q1M_PROG_SIMPLE3D,
	Q1M_PROG_SPRITE,
	Q1M_PROG_WORLD,
	Q1M_PROG_ALIAS,
	Q1M_PROG_OUTLINE,
	Q1M_PROG_POST,
	Q1M_PROG_GAMMA_INPLACE,
	Q1M_PROG_FXAA,
	Q1M_PROG_COUNT
} q1m_pso_program_t;

typedef struct {
	uint8_t  program;
	uint8_t  blendEnabled;
	uint8_t  blendFunc;
	uint8_t  colorMask;
	uint8_t  sampleCount;
	uint8_t  fcMixedSampling;
	uint8_t  fcPremultHack;
	uint8_t  fcAlphaTest;
	uint8_t  fcFogMode;
	uint8_t  fcReversedDepth;
	uint8_t  fcAliasMode;
	uint8_t  fcSkyMode;
	uint8_t  fcDrawflatMode;
	uint8_t  fcDetail;
	uint8_t  fcCaustics;
	uint8_t  fcLuma;
	uint8_t  fcLumaFb;
	uint8_t  fcFlatFloors;
	uint8_t  fcFlatWalls;
	uint8_t  fcTextureless;
	uint8_t  fcWorldGeometry;
	uint8_t  fcAliasFlat;
	uint8_t  fcAliasMuzzle;
	uint8_t  fcPostPalette;
	uint8_t  fcPostOverlay;
	uint8_t  fcPostTonemap;
	uint8_t  fcPostFxaa;
	uint8_t  pad;
	uint32_t colorFormat;
	uint32_t color1Format;
	uint32_t depthFormat;
} q1m_pso_key_t;

typedef struct {
	uint8_t depthTest;
	uint8_t depthWrite;
	uint8_t depthFunc;
	uint8_t reversedDepth;
} q1m_dss_key_t;

typedef struct {
	uint8_t minFilter;
	uint8_t magFilter;
	uint8_t mipFilter;
	uint8_t maxAnisotropy;
	uint8_t clamp;
	uint8_t pad[3];
} q1m_sampler_key_t;

typedef enum {
	Q1M_TARGET_MAIN = 0,
	Q1M_TARGET_FB_STD,
	Q1M_TARGET_FB_HUD
} q1m_render_target_t;

typedef struct {
	uint64_t frames;
	uint64_t draws;
	uint64_t hud_draws;
	uint64_t world_draws;
	uint64_t world_outline_draws;
	uint64_t alias_draws;
	uint64_t alias_instances;
	uint64_t sprite_draws;
	uint64_t lightmap_dirty_uploads;
	uint64_t lightmap_compute_dispatches;
	uint64_t passes;
	uint64_t render_encoders;
	uint64_t present_inplace;
	uint64_t present_post;
	uint64_t clears;
	uint64_t textures_created;
	uint64_t texture_uploads;
	uint64_t buffers_created;
	uint64_t buffer_updates;
	uint64_t state_applies;
	uint64_t programs_precreated;
	uint64_t restarts;
} q1m_counters_t;

@interface Q1MRuntime : NSObject {
@public
	id<MTLDevice>               device;
	id<MTLCommandQueue>         queue;
	id<MTLCommandQueue>         presentQueue;
	id<MTLEvent>                renderReady;
	id<MTLCommandBuffer>        slotBlit[Q1M_FRAME_SLOTS];
	uint64_t                    asyncReady;
	uint32_t                    asyncSlot;
	id<NSObject>                latencyActivity;
	CGDirectDisplayID           displayID;
	double                      lastDisplayCheck;
	id<MTLLibrary>              library;
	CAMetalLayer               *layer;
	NSString                   *metallibPath;
	double                      metallibLoadMs;
	BOOL                        metallibCached;
	BOOL                        offscreen;
	BOOL                        depthMemoryless;

	MTLPixelFormat              colorFormat;
	MTLPixelFormat              depthFormat;
	uint32_t                    sampleCount;
	uint32_t                    renderWidth;
	uint32_t                    renderHeight;
	uint32_t                    windowWidth;
	uint32_t                    windowHeight;

	id<MTLTexture>              color[Q1M_FRAME_SLOTS];
	id<MTLTexture>              presentColor[Q1M_FRAME_SLOTS];
	id<MTLTexture>              slotPresentTex[Q1M_FRAME_SLOTS];
	id<MTLTexture>              depth;
	id<MTLTexture>              mainStoredDepth;
	id<MTLTexture>              fbStdColor[Q1M_FRAME_SLOTS];
	id<MTLTexture>              fbStdMSColor;
	id<MTLTexture>              fbStdDepth;
	id<MTLTexture>              fbHudColor[Q1M_FRAME_SLOTS];
	id<MTLTexture>              fbWorldNormals;
	id<MTLTexture>              fbWorldNormalsMS;
	id<MTLTexture>              fallbackWhiteTex;
	id<MTLTexture>              fallbackWhiteArrayTex;
	id<MTLTexture>              fallbackWhiteCubeTex;
	id<MTLBuffer>               fallbackSurfacesBuf;

	q1m_render_target_t         activeTarget;
	uint32_t                    activeRTWidth;
	uint32_t                    activeRTHeight;
	MTLPixelFormat              activeColorFormat;
	MTLPixelFormat              activeColor1Format;
	MTLPixelFormat              activeDepthFormat;
	uint32_t                    activeSampleCount;

	BOOL                        fbStdValid;
	uint32_t                    fbStdWidth;
	uint32_t                    fbStdHeight;
	MTLPixelFormat              fbStdColorFormat;
	uint32_t                    fbStdSamples;
	BOOL                        fbStdMSMemoryless;
	BOOL                        fbStdSplit;
	BOOL                        fbStdDepthMemoryless;
	BOOL                        fbHudValid;
	uint32_t                    fbHudWidth;
	uint32_t                    fbHudHeight;
	BOOL                        fbSmooth;
	BOOL                        worldNormalsActive;
	BOOL                        worldNormalsMSMemoryless;
	uint32_t                    worldNormalsWidth;
	uint32_t                    worldNormalsHeight;
	uint32_t                    worldNormalsSamples;

	BOOL                        inplaceGammaSupported;
	BOOL                        envDisableInplace;
	BOOL                        envForcePresentPass;
	BOOL                        fusedPolyBlendActive;
	float                       fusedPolyBlend[4];

	int                         lastCfgFbMode;
	int                         lastCfgHdr;
	int                         lastCfgSamples;
	int                         lastCfgFxaa;
	int                         lastCfgTonemap;
	int                         lastCfgOutline2;
	int                         lastCfgSwPalette;

	dispatch_semaphore_t        frameSem;
	BOOL                        frameSemHeld;
	BOOL                        frameActive;
	BOOL                        hasSubmittedFrame;
	BOOL                        hasBlitWork;
	BOOL                        cbDirty;
	BOOL                        explicitClearColor;
	id<MTLCommandBuffer>        slotGameCB[Q1M_FRAME_SLOTS];
	id<MTLCommandBuffer>        lastPresentCB;
	double                      slotSubmitTime[Q1M_FRAME_SLOTS];
	id<MTLCommandBuffer>        activeCB;
	id<MTLRenderCommandEncoder> activeEncoder;
	id<MTLBlitCommandEncoder>   activeBlitEncoder;
	uint32_t                    frameSlot;
	uint32_t                    lastSubmittedSlot;
	NSMutableArray             *slotRetired[Q1M_FRAME_SLOTS];

	id<MTLBuffer>               uploadBuf[Q1M_FRAME_SLOTS];
	uint32_t                    uploadBufSize[Q1M_FRAME_SLOTS];
	uint32_t                    uploadBufOffset[Q1M_FRAME_SLOTS];

	id<MTLBuffer>               transientVtxBuf[Q1M_FRAME_SLOTS];
	uint32_t                    transientVtxSize[Q1M_FRAME_SLOTS];
	uint32_t                    transientVtxOffset[Q1M_FRAME_SLOTS];

	BOOL                        colorDrawn;
	BOOL                        fbStdColorDrawn;
	BOOL                        fbHudColorDrawn;
	BOOL                        frameHasWork;
	BOOL                        encDepthMemoryless;
	BOOL                        encColorMSMemoryless;
	BOOL                        encHasDepth;
	BOOL                        pendingClearColor;
	BOOL                        pendingClearDepth;
	BOOL                        pendingClearStencil;
	BOOL                        pendingClearFbHud;
	MTLClearColor               clearColor;
	double                      clearDepth;
	uint32_t                    clearStencil;

	uint32_t                    frameRenderEncoders;
	uint64_t                    totalRenderEncoders;
	uint64_t                    statsRenderEncoders;
	uint64_t                    presentInplaceTotal;
	uint64_t                    presentPostTotal;
	uint64_t                    statsPresentInplace;
	uint64_t                    statsPresentPost;

	BOOL                        inAllowedPsoPhase;
	BOOL                        pendingCvarRecompile;
	uint64_t                    psoAfterFrame1;
	uint64_t                    psoCvarRebuilds;

	uint64_t                    framesRendered;
	uint64_t                    drawCalls;

	q1m_present_mode_t          presentMode;
	BOOL                        oneOnItsWay;
	int                         swapInterval;
	int                         displaySync;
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

	float                       flipDelay[Q1M_FLIP_SAMPLES];
	float                       flipReport[Q1M_FLIP_SAMPLES];
	uint32_t                    flipCount;
	uint32_t                    flipPhase[10];
	double                      phaseCos;
	double                      phaseSin;
	uint32_t                    phaseCount;

	double                      gpuSum;
	double                      gpuWorst;
	uint32_t                    gpuCount;
	float                       gpuSamples[Q1M_FLIP_SAMPLES];
	uint32_t                    gpuSampleCount;

	double                      presentGpuSum;
	double                      presentGpuWorst;
	uint32_t                    presentGpuCount;

	float                       frameSamples[Q1M_FLIP_SAMPLES];
	uint32_t                    frameSampleCount;

	double                      frameBeginTime;
	double                      submitSum;
	uint32_t                    submitCount;
	float                       submitSamples[Q1M_FLIP_SAMPLES];
	uint32_t                    submitSampleCount;

	uint64_t                    statsInterval;
	uint64_t                    statsFrames;
	uint64_t                    statsDraws;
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
	BOOL                        onWayIdle;
	int                         asyncOnWay;
	int                         asyncSlowFlips;
	int                         asyncFastFlips;
	BOOL                        asyncComposited;

	os_unfair_lock              statsLock;
}

- (void)releaseAllObjects;
@end

extern Q1MRuntime    *g_q1m;
extern q1m_counters_t g_q1m_counters;
extern char           g_q1m_renderer_name[128];

int          MTL_SDL_WindowFlags(void);
void        *MTL_SDL_CreateContext(SDL_Window *window);
void         MTL_SDL_DestroyContext(void *ctx);
void         MTL_SDL_GetDrawableSize(SDL_Window *window, int *w, int *h);
void         MTL_SDL_Resize(SDL_Window *window);
qbool        q1m_sdl_is_offscreen(void);
void        *q1m_sdl_get_layer(void);
void         q1m_sdl_get_window_points(int *w, int *h);
float        q1m_sdl_get_backing_scale(void);

void                        q1m_device_init(void);
void                        q1m_device_shutdown(r_shutdown_mode_t mode);
void                        q1m_device_create_attachments(Q1MRuntime *m, uint32_t w, uint32_t h);
void                        q1m_device_destroy_attachments(Q1MRuntime *m);
void                        q1m_device_update_layer_geometry(Q1MRuntime *m);
void                        q1m_device_window_resized(Q1MRuntime *m, uint32_t w, uint32_t h);
void                        q1m_device_wait_idle(Q1MRuntime *m);
void                        q1m_device_begin_frame(Q1MRuntime *m);
id<MTLRenderCommandEncoder> q1m_device_ensure_render_pass(Q1MRuntime *m);
void                        q1m_device_end_render_pass(Q1MRuntime *m, BOOL storeDepth, BOOL storeStencil);
id<MTLBlitCommandEncoder>   q1m_device_ensure_blit_pass(Q1MRuntime *m);
void                        q1m_device_end_blit_pass(Q1MRuntime *m);
BOOL                        q1m_device_submit_frame(Q1MRuntime *m);
void                        q1m_device_end_frame(Q1MRuntime *m);
void                        q1m_device_ensure_finished(Q1MRuntime *m);
void                        q1m_device_set_clear_color(float r, float g, float b, float a);
void                        q1m_device_clear_surface(Q1MRuntime *m, qbool clear_color);
void                        q1m_device_sync_viewport_size(int w, int h);
void                        q1m_device_retire_object(Q1MRuntime *m, id obj);

void q1m_present_init(Q1MRuntime *m);
void q1m_present_shutdown(Q1MRuntime *m);
void q1m_present_async_pause(Q1MRuntime *m);
void q1m_present_set_swap_interval(Q1MRuntime *m, int interval);
void q1m_present_frame(Q1MRuntime *m);
void q1m_present_record_gpu_time(Q1MRuntime *m, double gpuSec);
void q1m_present_record_present_gpu_time(Q1MRuntime *m, double gpuSec);
void q1m_present_record_submit_time(Q1MRuntime *m, double submitSec);
void q1m_present_notify_offscreen_complete(Q1MRuntime *m, double swapped, uintptr_t texId);
void q1m_present_log_stats_if_due(Q1MRuntime *m, BOOL force);
int  q1m_present_active_thread_count(void);
void q1m_trace_line(const char *format, ...) __attribute__((format(printf, 1, 2)));
void q1m_trace_flush(void);
void q1m_trace_close(void);

void          MTL_InitialiseBufferHandling(api_buffers_t *api);
void          q1m_buffers_init(Q1MRuntime *m);
void          q1m_buffers_shutdown(Q1MRuntime *m);
void          q1m_buffers_begin_slot(Q1MRuntime *m, uint32_t slot);
id<MTLBuffer> q1m_buffer_mtl(r_buffer_id buf_id);
size_t        q1m_buffer_slot_offset(r_buffer_id buf_id);
size_t        q1m_buffer_slot_size(r_buffer_id buf_id);
r_buffer_id   q1m_buffer_bound_element_array(void);
uint64_t      q1m_buffers_ring_slot_bytes(void);
void         *q1m_alloc_transient_vtx(Q1MRuntime *m, size_t bytes,
                                      id<MTLBuffer> __autoreleasing *outBuf,
                                      NSUInteger *outOffset);

void                q1m_texture_init(Q1MRuntime *m);
void                q1m_texture_shutdown(Q1MRuntime *m);
void                q1m_texture_begin_slot(Q1MRuntime *m, uint32_t slot);
id<MTLTexture>      q1m_texture_get_mtl(texture_ref ref);
id<MTLTexture>      q1m_texture_get_mtl_array(texture_ref ref);
id<MTLTexture>      q1m_texture_get_mtl_cube(texture_ref ref);
id<MTLSamplerState> q1m_texture_get_sampler(Q1MRuntime *m, texture_ref ref, BOOL forceNearest);
qbool               q1m_texture_alloc_array_storage(gltexture_t *glt);
qbool               q1m_texture_alloc_lightmap_array(gltexture_t *glt, uint32_t width, uint32_t height, uint32_t depth);
qbool               q1m_texture_alloc_lightmap_compute_array(gltexture_t *glt, uint32_t width, uint32_t height, uint32_t depth, qbool isSigned);
void                q1m_texture_copy_2d_to_array_slice(Q1MRuntime *m, texture_ref arrayRef, int slice, texture_ref srcRef, qbool tile);
void                q1m_texture_upload_slice_bgra(Q1MRuntime *m, texture_ref ref, uint32_t slice, uint32_t dstX, uint32_t dstY, uint32_t w, uint32_t h, const byte *bgra);
void                q1m_texture_upload_slice_rgba(Q1MRuntime *m, texture_ref ref, uint32_t slice, uint32_t dstX, uint32_t dstY, uint32_t w, uint32_t h, const byte *rgba);
void                q1m_texture_upload_slice_16bpp(Q1MRuntime *m, texture_ref ref, uint32_t slice, uint32_t dstX, uint32_t dstY, uint32_t w, uint32_t h, const void *data);
void                MTL_AllocateStorage(gltexture_t *glt);
void                MTL_AllocateTextureNames(gltexture_t *glt);
void                MTL_UploadTexture(texture_ref ref, int mode, int width, int height, byte *data);
qbool               MTL_TextureAllocateArrayStorage(gltexture_t *glt);
void                MTL_BuildCommonTextureArrays(qbool vid_restart);
void                q1m_texture_arrays_shutdown(void);

void                q1m_lightmaps_register_cvars(void);
texture_ref         q1m_lightmap_array(void);
qbool               q1m_lightmap_only_enabled(void);
void                MTL_ComputeLightmaps(void);
void                MTL_UploadLightmap(int textureUnit, int lightmapnum);
void                MTL_LightmapFrameInit(void);
void                MTL_RenderDynamicLightmaps(msurface_t *surf, qbool world);
void                MTL_CreateLightmapTextures(void);
void                MTL_BuildLightmap(int lightmapnum);
void                MTL_InvalidateLightmapTextures(void);
void                MTL_LightmapShutdown(void);

void                q1m_alias_shutdown(void);
void                q1m_alias_fill_pso_key(Q1MRuntime *m, int mode, q1m_pso_key_t *key);
void                q1m_alias_draw_model_frame(entity_t *ent, model_t *model, int poseVertIndex, int poseVertIndex2, int vertsPerPose, texture_ref texture, qbool outline, int effects, int render_effects, float lerp_fraction);
void                q1m_alias_prepare_batches(void);
void                q1m_alias_draw_batches(void);
void                q1m_alias_draw_postscene_batches(void);
void                MTL_InitialiseAliasModelBatches(void);
void                MTL_CreateAliasModelVAO(void);
void                MTL_DrawAliasFrame(entity_t *ent, model_t *model, int pose1, int pose2, texture_ref texture, texture_ref fb_texture, qbool outline, int effects, int render_effects, float lerpfrac);
void                MTL_MakeAlias3DisplayLists(model_t *model);
void                MTL_DrawAlias3Model(entity_t *ent, qbool outline, qbool additive_pass);

void                q1m_sprite3d_shutdown(void);
void                q1m_part_flag_textures_for_array(texture_flag_t *texture_flags);
void                q1m_part_import_textures_for_array(texture_flag_t *texture_flags);
void                MTL_LoadParticleTextures(void);
void                MTL_DrawSpriteModel(entity_t *ent);
void                MTL_DrawSimpleItem(model_t *model, int skin, vec3_t origin, float scale, vec3_t up, vec3_t right);
void                MTL_DrawClassicParticles(int num_particles);
void                MTL_Prepare3DSprites(void);
void                MTL_Draw3DSprites(void);

void                q1m_world_init(Q1MRuntime *m);
void                q1m_world_shutdown(Q1MRuntime *m);
void                q1m_world_fill_pso_key(Q1MRuntime *m, qbool alphablended, qbool alphatested, q1m_pso_key_t *key);
void                MTL_CreateBrushModelVAO(void);
int                 MTL_BrushModelCopyVertToBuffer(model_t *mod, void *vbo_buffer_, int position, float *source, int lightmap, int material, float scaleS, float scaleT, msurface_t *surf, qbool has_fb_texture, qbool has_luma_texture);
void                MTL_ChainBrushModelSurfaces(model_t *clmodel, entity_t *ent);
void                MTL_DrawWorld(void);
void                MTL_DrawBrushModel(entity_t *ent, qbool polygonOffset, qbool caustics);
void                MTL_DrawWaterSurfaces(void);
void                MTL_RenderView(void);
void                MTL_PrepareModelRendering(qbool vid_restart);
void                MTL_TextureInitialiseState(void);
void                MTL_TextureDelete(texture_ref texture);
void                MTL_TextureMipmapGenerate(texture_ref texture);
void                MTL_TextureWrapModeClamp(texture_ref tex);
void                MTL_TextureLabelSet(texture_ref texnum, const char *identifier);
qbool               MTL_TextureUnitBind(int unit, texture_ref texture);
qbool               MTL_TextureIsUnitBound(int unit, texture_ref texture);
void                MTL_TextureUnitMultiBind(int first_unit, int num_textures, texture_ref *textures);
void                MTL_TextureGet(texture_ref tex, int buffer_size, byte *buffer, int bpp);
void                MTL_TextureCompressionSet(qbool enabled);
void                MTL_TexturesCreate(r_texture_type_id type, int count, texture_ref *texture);
void                MTL_TextureCreate2D(texture_ref *reference, int width, int height, const char *name, qbool is_lightmap);
void                MTL_TextureReplaceSubImageRGBA(texture_ref ref, int offsetx, int offsety, int width, int height, byte *buffer);
void                MTL_TextureSetFiltering(texture_ref texture, texture_minification_id minification_filter, texture_magnification_id magnification_filter);
void                MTL_TextureSetAnisotropy(texture_ref texture, int anisotropy);
void                MTL_TextureLoadCubemapFace(texture_ref cubemap, r_cubemap_direction_id direction, const byte *data, int width, int height);

void                     q1m_state_init(Q1MRuntime *m);
void                     q1m_state_shutdown(Q1MRuntime *m);
void                     q1m_state_reset_encoder_cache(Q1MRuntime *m);
const rendering_state_t *q1m_state_get(r_state_id state_id);
const rendering_state_t *q1m_state_current(void);
r_state_id               q1m_state_current_id(void);
void                     q1m_state_fill_pso_key(const rendering_state_t *st, q1m_pso_key_t *key);
void                     q1m_state_fill_dss_key(const rendering_state_t *st, q1m_dss_key_t *key);
void                     q1m_state_apply_to_encoder(Q1MRuntime *m, id<MTLRenderCommandEncoder> enc, const rendering_state_t *st);
float                    q1m_state_current_line_width(void);
void                     q1m_state_get_viewport(int out[4]);

void                       q1m_pipeline_init(Q1MRuntime *m);
void                       q1m_pipeline_shutdown(r_shutdown_mode_t mode);
void                       q1m_pipeline_flush_pending_recompile(Q1MRuntime *m);
id<MTLRenderPipelineState>  q1m_pipeline_get_pso(Q1MRuntime *m, const q1m_pso_key_t *key);
id<MTLComputePipelineState> q1m_pipeline_get_lighting_cps(Q1MRuntime *m);
id<MTLDepthStencilState>    q1m_pipeline_get_dss(Q1MRuntime *m, const q1m_dss_key_t *key);
id<MTLSamplerState>        q1m_pipeline_get_sampler(Q1MRuntime *m, const q1m_sampler_key_t *key);
uint32_t                   q1m_pipeline_cached_pso_count(void);
uint64_t                   q1m_pipeline_pso_after_frame1(Q1MRuntime *m);
void                       MTL_ProgramsPrecreate(void);
void                       MTL_ProgramsInitialise(void);
void                       MTL_ProgramsShutdown(qbool restarting);
void                       MTL_CvarForceRecompile(cvar_t *cvar);

void q1m_draw_init(Q1MRuntime *m);
void q1m_draw_shutdown(Q1MRuntime *m);
void q1m_draw_upload_frame_constants(void);
void MTL_PreRenderView(void);
void MTL_SetupGL(void);
void MTL_PolyBlend(float v_blend[4]);
void MTL_DrawImage(float x, float y, float width, float height, float tex_s, float tex_t, float tex_width, float tex_height, byte *color, int flags);
void MTL_DrawRectangle(float x, float y, float width, float height, byte *color);
void MTL_AdjustImages(int first, int last, float x_offset);
void MTL_HudDrawCircles(texture_ref texture, int start, int end);
void MTL_HudDrawLines(texture_ref texture, int start, int end);
void MTL_HudDrawPolygons(texture_ref texture, int start, int end);
void MTL_HudDrawImages(texture_ref texture, int start, int length);
void MTL_HudPrepareCircles(void);
void MTL_HudPrepareImages(void);
void MTL_HudDrawComplete(void);

void        q1m_fb_init(Q1MRuntime *m);
void        q1m_fb_shutdown(Q1MRuntime *m);
void        q1m_fb_sync_config(Q1MRuntime *m);
void        q1m_fb_begin_frame(Q1MRuntime *m);
void        q1m_fb_set_active_target(Q1MRuntime *m, q1m_render_target_t target);
void        q1m_fb_fill_pso_target(Q1MRuntime *m, q1m_pso_key_t *key);
void        q1m_fb_get_3d_target_format(Q1MRuntime *m, MTLPixelFormat *outColorFmt, MTLPixelFormat *outDepthFmt, uint32_t *outSamples);
void        q1m_fb_get_2d_target_format(Q1MRuntime *m, MTLPixelFormat *outColorFmt, MTLPixelFormat *outDepthFmt, uint32_t *outSamples);
int         q1m_fb_fxaa_preset(void);
uint32_t    q1m_fb_resolve_samples(Q1MRuntime *m, int requested);
qbool       q1m_fb_world_normals_wanted(void);
qbool       q1m_fb_start_world_normals(Q1MRuntime *m);
void        q1m_fb_end_world_normals(Q1MRuntime *m);
void        q1m_fb_draw_world_outlines(Q1MRuntime *m);
qbool       q1m_fb_screenshot_target(Q1MRuntime *m, id<MTLTexture> __autoreleasing *outTex, size_t *outW, size_t *outH);
void        q1m_fb_ensure_present_color(Q1MRuntime *m);
qbool       MTL_FramebufferEnabled2D(void);
qbool       MTL_IsFramebufferEnabled3D(void);
void        MTL_FramebufferSetFiltering(qbool linear);
qbool       MTL_FramebufferCreate(framebuffer_id fb_id, int width, int height);
void        MTL_ScreenDrawStart(void);
void        MTL_Begin2DRendering(void);
void        MTL_RenderFramebuffers(void);

void        q1m_post_init(Q1MRuntime *m);
void        q1m_post_shutdown(Q1MRuntime *m);
qbool       q1m_post_inplace_ok(Q1MRuntime *m);
void        q1m_post_ensure_quad_buffer(void);
void        q1m_post_record_polyblend(Q1MRuntime *m, const float blend[4]);
void        MTL_PostProcessScreen(void);
void        MTL_BrightenScreen(void);

void        q1m_draw_get_frame_constants(Q1M_FrameConstants *out);

void        MTL_TimeRefresh(void);
void        MTL_Screenshot(byte *buffer, size_t size);
size_t      MTL_ScreenshotWidth(void);
size_t      MTL_ScreenshotHeight(void);
void        MTL_PrintGfxInfo(void);
const char *MTL_DescriptiveString(void);
