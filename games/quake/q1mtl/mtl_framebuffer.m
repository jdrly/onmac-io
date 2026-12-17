/*
 * mtl_framebuffer.m - Metal off-screen framebuffers (scale, 3D-only HUD, MSAA 4x memoryless resolve,
 * HDR RGBA16Float, lazy world-normals MRT + outline edge pass, and screenshot target selection).
 * Provenance: ported from ezQuake src/gl_framebuffer.c, src/glm_framebuffer.c, and src/glm_rmain.c.
 * License: GPL-2.0-or-later
 */

#include "mtl_local.h"
#include "rulesets.h"

extern cvar_t vid_framebuffer;
extern cvar_t vid_framebuffer_width;
extern cvar_t vid_framebuffer_height;
extern cvar_t vid_framebuffer_scale;
extern cvar_t vid_framebuffer_hdr;
extern cvar_t vid_framebuffer_hdr_tonemap;
extern cvar_t vid_framebuffer_smooth;
extern cvar_t vid_framebuffer_sshotmode;
extern cvar_t vid_framebuffer_multisample;
extern cvar_t vid_framebuffer_fxaa;
extern cvar_t vid_software_palette;
extern cvar_t gl_outline;
extern cvar_t gl_outline_color_world;
extern cvar_t gl_outline_world_depth_threshold;
extern cvar_t gl_outline_world_normal_threshold;

static id<MTLTexture> q1m_fb_make_tex(id<MTLDevice> dev, MTLPixelFormat fmt,
                                      uint32_t w, uint32_t h, uint32_t samples,
                                      MTLTextureUsage usage, MTLStorageMode storage)
{
	uint32_t safeW = w > 0 ? w : 1u;
	uint32_t safeH = h > 0 ? h : 1u;
	MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fmt
	                                                                                width:(NSUInteger)safeW
	                                                                               height:(NSUInteger)safeH
	                                                                            mipmapped:NO];
	if (samples > 1u) {
		desc.textureType = MTLTextureType2DMultisample;
		desc.sampleCount = (NSUInteger)samples;
	}
	desc.usage = usage;
	desc.storageMode = storage;
	return [dev newTextureWithDescriptor:desc];
}

int q1m_fb_fxaa_preset(void)
{
	static const int kFxaaCvarToPreset[18] = {
		0, 10, 11, 12, 13, 14, 15, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 39
	};
	return kFxaaCvarToPreset[bound(0, vid_framebuffer_fxaa.integer, 17)];
}

uint32_t q1m_fb_resolve_samples(Q1MRuntime *m, int requested)
{
	int s;

	if (!m || !m->device || requested <= 1) {
		return 1u;
	}
	Q_ROUND_POWER2(requested, s);
	s = bound(1, s, glConfig.max_multisampling_level > 0 ? glConfig.max_multisampling_level : 4);
	while (s > 1 && ![m->device supportsTextureSampleCount:(NSUInteger)s]) {
		s /= 2;
	}
	return (uint32_t)(s > 1 ? s : 1);
}

qbool q1m_fb_world_normals_wanted(void)
{
	return ((gl_outline.integer & 2) != 0 && RuleSets_AllowEdgeOutline()) ? true : false;
}

static void q1m_fb_retire_std(Q1MRuntime *m)
{
	uint32_t i;

	if (!m) {
		return;
	}
	for (i = 0; i < Q1M_FRAME_SLOTS; i++) {
		if (m->fbStdColor[i]) {
			q1m_device_retire_object(m, m->fbStdColor[i]);
			m->fbStdColor[i] = nil;
		}
	}
	if (m->fbStdMSColor) {
		q1m_device_retire_object(m, m->fbStdMSColor);
		m->fbStdMSColor = nil;
	}
	if (m->fbStdDepth) {
		q1m_device_retire_object(m, m->fbStdDepth);
		m->fbStdDepth = nil;
	}
	m->fbStdValid = NO;
	m->fbStdWidth = 0;
	m->fbStdHeight = 0;
	m->fbStdSamples = 1u;
	m->fbStdMSMemoryless = NO;
	m->fbStdDepthMemoryless = NO;
}

static void q1m_fb_retire_hud(Q1MRuntime *m)
{
	uint32_t i;

	if (!m) {
		return;
	}
	for (i = 0; i < Q1M_FRAME_SLOTS; i++) {
		if (m->fbHudColor[i]) {
			q1m_device_retire_object(m, m->fbHudColor[i]);
			m->fbHudColor[i] = nil;
		}
	}
	m->fbHudValid = NO;
	m->fbHudWidth = 0;
	m->fbHudHeight = 0;
}

static void q1m_fb_retire_world_normals(Q1MRuntime *m)
{
	if (!m) {
		return;
	}
	if (m->fbWorldNormals) {
		q1m_device_retire_object(m, m->fbWorldNormals);
		m->fbWorldNormals = nil;
	}
	if (m->fbWorldNormalsMS) {
		q1m_device_retire_object(m, m->fbWorldNormalsMS);
		m->fbWorldNormalsMS = nil;
	}
	if (m->mainStoredDepth) {
		q1m_device_retire_object(m, m->mainStoredDepth);
		m->mainStoredDepth = nil;
	}
	m->worldNormalsActive = NO;
	m->worldNormalsMSMemoryless = NO;
	m->worldNormalsWidth = 0;
	m->worldNormalsHeight = 0;
	m->worldNormalsSamples = 1u;
}

static BOOL q1m_fb_ensure_std(Q1MRuntime *m, uint32_t w, uint32_t h)
{
	if (!m || !m->device || w == 0 || h == 0) {
		return NO;
	}

	MTLPixelFormat fmt = vid_framebuffer_hdr.integer ? MTLPixelFormatRGBA16Float : MTLPixelFormatBGRA8Unorm;
	uint32_t samples = q1m_fb_resolve_samples(m, vid_framebuffer_multisample.integer);
	BOOL needStored = (m->fbStdSplit || q1m_fb_world_normals_wanted() || CL_MultiviewEnabled()) ? YES : NO;
	BOOL apple1 = [m->device supportsFamily:MTLGPUFamilyApple1];
	const char *memlessEnv = getenv("Q1M_MEMORYLESS_DEPTH");
	BOOL wantMemlessDepth = (!memlessEnv || !*memlessEnv || strcmp(memlessEnv, "0") != 0) ? YES : NO;
	BOOL msMemless = (samples > 1u && apple1 && !needStored) ? YES : NO;
	BOOL depthMemless = (apple1 && wantMemlessDepth && !needStored) ? YES : NO;

	if (m->fbStdValid &&
	    m->fbStdWidth == w && m->fbStdHeight == h &&
	    m->fbStdColorFormat == fmt && m->fbStdSamples == samples &&
	    m->fbStdMSMemoryless == msMemless && m->fbStdDepthMemoryless == depthMemless) {
		return YES;
	}

	@autoreleasepool {
		MTLTextureUsage rtRead = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
		uint32_t i;

		q1m_fb_retire_std(m);
		for (i = 0; i < Q1M_FRAME_SLOTS; i++) {
			m->fbStdColor[i] = q1m_fb_make_tex(m->device, fmt, w, h, 1u, rtRead, MTLStorageModePrivate);
			if (!m->fbStdColor[i]) {
				q1m_fb_retire_std(m);
				return NO;
			}
			m->fbStdColor[i].label = [NSString stringWithFormat:@"q1m.fb.std[%u]", i];
		}

		if (samples > 1u) {
			MTLStorageMode msMode = msMemless ? MTLStorageModeMemoryless : MTLStorageModePrivate;
			m->fbStdMSColor = q1m_fb_make_tex(m->device, fmt, w, h, samples, MTLTextureUsageRenderTarget, msMode);
			if (!m->fbStdMSColor && msMemless) {
				msMemless = NO;
				m->fbStdMSColor = q1m_fb_make_tex(m->device, fmt, w, h, samples, MTLTextureUsageRenderTarget, MTLStorageModePrivate);
			}
			if (!m->fbStdMSColor) {
				q1m_fb_retire_std(m);
				return NO;
			}
			m->fbStdMSColor.label = msMemless ? @"q1m.fb.std.ms.memoryless" : @"q1m.fb.std.ms";
		}

		MTLStorageMode dMode = depthMemless ? MTLStorageModeMemoryless : MTLStorageModePrivate;
		m->fbStdDepth = q1m_fb_make_tex(m->device, m->depthFormat, w, h, samples, MTLTextureUsageRenderTarget, dMode);
		if (!m->fbStdDepth && depthMemless) {
			depthMemless = NO;
			m->fbStdDepth = q1m_fb_make_tex(m->device, m->depthFormat, w, h, samples, MTLTextureUsageRenderTarget, MTLStorageModePrivate);
		}
		if (!m->fbStdDepth) {
			q1m_fb_retire_std(m);
			return NO;
		}
		m->fbStdDepth.label = depthMemless ? @"q1m.fb.std.depth.memoryless" : @"q1m.fb.std.depth";

		m->fbStdWidth = w;
		m->fbStdHeight = h;
		m->fbStdColorFormat = fmt;
		m->fbStdSamples = samples;
		m->fbStdMSMemoryless = msMemless;
		m->fbStdDepthMemoryless = depthMemless;
		m->fbStdValid = YES;
	}
	return YES;
}

static BOOL q1m_fb_ensure_hud(Q1MRuntime *m, uint32_t w, uint32_t h)
{
	if (!m || !m->device || w == 0 || h == 0) {
		return NO;
	}
	if (m->fbHudValid && m->fbHudWidth == w && m->fbHudHeight == h) {
		return YES;
	}

	@autoreleasepool {
		MTLTextureUsage rtRead = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
		uint32_t i;

		q1m_fb_retire_hud(m);
		for (i = 0; i < Q1M_FRAME_SLOTS; i++) {
			m->fbHudColor[i] = q1m_fb_make_tex(m->device, MTLPixelFormatBGRA8Unorm, w, h, 1u, rtRead, MTLStorageModePrivate);
			if (!m->fbHudColor[i]) {
				q1m_fb_retire_hud(m);
				return NO;
			}
			m->fbHudColor[i].label = [NSString stringWithFormat:@"q1m.fb.hud[%u]", i];
		}
		m->fbHudWidth = w;
		m->fbHudHeight = h;
		m->fbHudValid = YES;
	}
	return YES;
}

void q1m_fb_ensure_present_color(Q1MRuntime *m)
{
	if (!m || !m->device || m->renderWidth == 0 || m->renderHeight == 0) {
		return;
	}
	if (m->presentColor[0] &&
	    m->presentColor[0].width == m->renderWidth &&
	    m->presentColor[0].height == m->renderHeight) {
		return;
	}

	@autoreleasepool {
		MTLTextureUsage rtRead = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
		uint32_t i;

		for (i = 0; i < Q1M_FRAME_SLOTS; i++) {
			if (m->presentColor[i]) {
				q1m_device_retire_object(m, m->presentColor[i]);
				m->presentColor[i] = nil;
			}
			m->presentColor[i] = q1m_fb_make_tex(m->device, MTLPixelFormatBGRA8Unorm,
			                                     m->renderWidth, m->renderHeight, 1u,
			                                     rtRead, MTLStorageModePrivate);
			if (m->presentColor[i]) {
				m->presentColor[i].label = [NSString stringWithFormat:@"q1m.presentColor[%u]", i];
			}
		}
	}
}

static BOOL q1m_fb_ensure_world_normals(Q1MRuntime *m)
{
	if (!m || !m->device) {
		return NO;
	}

	uint32_t w = (m->activeTarget == Q1M_TARGET_FB_STD && m->fbStdValid) ? m->fbStdWidth : m->renderWidth;
	uint32_t h = (m->activeTarget == Q1M_TARGET_FB_STD && m->fbStdValid) ? m->fbStdHeight : m->renderHeight;
	uint32_t samples = (m->activeTarget == Q1M_TARGET_FB_STD && m->fbStdValid) ? m->fbStdSamples : 1u;
	BOOL apple1 = [m->device supportsFamily:MTLGPUFamilyApple1];
	BOOL msMemless = (samples > 1u && apple1) ? YES : NO;

	if (w == 0 || h == 0) {
		return NO;
	}

	@autoreleasepool {
		if (m->activeTarget == Q1M_TARGET_MAIN && m->depthMemoryless) {
			if (!m->mainStoredDepth || m->mainStoredDepth.width != w || m->mainStoredDepth.height != h) {
				if (m->mainStoredDepth) {
					q1m_device_retire_object(m, m->mainStoredDepth);
					m->mainStoredDepth = nil;
				}
				m->mainStoredDepth = q1m_fb_make_tex(m->device, m->depthFormat, w, h, 1u,
				                                     MTLTextureUsageRenderTarget, MTLStorageModePrivate);
				if (m->mainStoredDepth) {
					m->mainStoredDepth.label = @"q1m.main.depth.stored";
				}
			}
			if (!m->mainStoredDepth) {
				return NO;
			}
		}

		if (m->fbWorldNormals &&
		    m->worldNormalsWidth == w && m->worldNormalsHeight == h &&
		    m->worldNormalsSamples == samples &&
		    (samples == 1u || m->fbWorldNormalsMS != nil)) {
			return YES;
		}

		if (m->fbWorldNormals) {
			q1m_device_retire_object(m, m->fbWorldNormals);
			m->fbWorldNormals = nil;
		}
		if (m->fbWorldNormalsMS) {
			q1m_device_retire_object(m, m->fbWorldNormalsMS);
			m->fbWorldNormalsMS = nil;
		}

		MTLTextureUsage rtRead = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
		m->fbWorldNormals = q1m_fb_make_tex(m->device, MTLPixelFormatRGBA16Float, w, h, 1u, rtRead, MTLStorageModePrivate);
		if (!m->fbWorldNormals) {
			return NO;
		}
		m->fbWorldNormals.label = @"q1m.fb.worldnormals";

		if (samples > 1u) {
			MTLStorageMode mode = msMemless ? MTLStorageModeMemoryless : MTLStorageModePrivate;
			m->fbWorldNormalsMS = q1m_fb_make_tex(m->device, MTLPixelFormatRGBA16Float, w, h, samples, MTLTextureUsageRenderTarget, mode);
			if (!m->fbWorldNormalsMS && msMemless) {
				msMemless = NO;
				m->fbWorldNormalsMS = q1m_fb_make_tex(m->device, MTLPixelFormatRGBA16Float, w, h, samples, MTLTextureUsageRenderTarget, MTLStorageModePrivate);
			}
			if (!m->fbWorldNormalsMS) {
				q1m_device_retire_object(m, m->fbWorldNormals);
				m->fbWorldNormals = nil;
				return NO;
			}
			m->fbWorldNormalsMS.label = @"q1m.fb.worldnormals.ms";
		}

		m->worldNormalsWidth = w;
		m->worldNormalsHeight = h;
		m->worldNormalsSamples = samples;
		m->worldNormalsMSMemoryless = msMemless;
	}
	return YES;
}

static void q1m_fb_record_cfg_snapshot(Q1MRuntime *m)
{
	if (!m) {
		return;
	}
	m->lastCfgFbMode = vid_framebuffer.integer;
	m->lastCfgHdr = vid_framebuffer_hdr.integer ? 1 : 0;
	m->lastCfgSamples = (int)q1m_fb_resolve_samples(m, vid_framebuffer_multisample.integer);
	m->lastCfgFxaa = q1m_fb_fxaa_preset();
	m->lastCfgTonemap = vid_framebuffer_hdr_tonemap.integer ? 1 : 0;
	m->lastCfgOutline2 = q1m_fb_world_normals_wanted() ? 1 : 0;
	m->lastCfgSwPalette = vid_software_palette.integer ? 1 : 0;
}

void q1m_fb_set_active_target(Q1MRuntime *m, q1m_render_target_t target)
{
	if (!m) {
		return;
	}
	m->activeTarget = target;
	if (target == Q1M_TARGET_FB_STD && m->fbStdValid) {
		m->activeRTWidth = m->fbStdWidth;
		m->activeRTHeight = m->fbStdHeight;
		m->activeColorFormat = m->fbStdColorFormat;
		m->activeDepthFormat = m->depthFormat;
		m->activeSampleCount = m->fbStdSamples;
	}
	else if (target == Q1M_TARGET_FB_HUD && m->fbHudValid) {
		m->activeRTWidth = m->fbHudWidth;
		m->activeRTHeight = m->fbHudHeight;
		m->activeColorFormat = MTLPixelFormatBGRA8Unorm;
		m->activeDepthFormat = MTLPixelFormatInvalid;
		m->activeSampleCount = 1u;
	}
	else {
		m->activeTarget = Q1M_TARGET_MAIN;
		m->activeRTWidth = m->renderWidth > 0 ? m->renderWidth : 640u;
		m->activeRTHeight = m->renderHeight > 0 ? m->renderHeight : 480u;
		m->activeColorFormat = m->colorFormat;
		m->activeDepthFormat = m->depthFormat;
		m->activeSampleCount = 1u;
	}
	m->activeColor1Format = m->worldNormalsActive ? MTLPixelFormatRGBA16Float : MTLPixelFormatInvalid;
}

void q1m_fb_fill_pso_target(Q1MRuntime *m, q1m_pso_key_t *key)
{
	if (!key) {
		return;
	}
	if (!m) {
		key->colorFormat = (uint32_t)MTLPixelFormatBGRA8Unorm;
		key->color1Format = (uint32_t)MTLPixelFormatInvalid;
		key->depthFormat = (uint32_t)MTLPixelFormatDepth32Float_Stencil8;
		key->sampleCount = 1u;
		return;
	}
	key->colorFormat = (uint32_t)(m->activeColorFormat != MTLPixelFormatInvalid ? m->activeColorFormat : m->colorFormat);
	key->color1Format = (uint32_t)m->activeColor1Format;
	key->depthFormat = (uint32_t)m->activeDepthFormat;
	key->sampleCount = (uint8_t)(m->activeSampleCount > 0 ? m->activeSampleCount : 1u);
}

void q1m_fb_get_3d_target_format(Q1MRuntime *m, MTLPixelFormat *outColorFmt, MTLPixelFormat *outDepthFmt, uint32_t *outSamples)
{
	MTLPixelFormat cFmt = (m && m->colorFormat != MTLPixelFormatInvalid) ? m->colorFormat : MTLPixelFormatBGRA8Unorm;
	MTLPixelFormat dFmt = (m && m->depthFormat != MTLPixelFormatInvalid) ? m->depthFormat : MTLPixelFormatDepth32Float_Stencil8;
	uint32_t samples = 1u;

	if (vid_framebuffer.integer != 0) {
		cFmt = vid_framebuffer_hdr.integer ? MTLPixelFormatRGBA16Float : MTLPixelFormatBGRA8Unorm;
		samples = q1m_fb_resolve_samples(m, vid_framebuffer_multisample.integer);
	}
	if (outColorFmt) {
		*outColorFmt = cFmt;
	}
	if (outDepthFmt) {
		*outDepthFmt = dFmt;
	}
	if (outSamples) {
		*outSamples = samples;
	}
}

void q1m_fb_get_2d_target_format(Q1MRuntime *m, MTLPixelFormat *outColorFmt, MTLPixelFormat *outDepthFmt, uint32_t *outSamples)
{
	if (vid_framebuffer.integer == USE_FRAMEBUFFER_3DONLY) {
		if (outColorFmt) {
			*outColorFmt = MTLPixelFormatBGRA8Unorm;
		}
		if (outDepthFmt) {
			*outDepthFmt = MTLPixelFormatInvalid;
		}
		if (outSamples) {
			*outSamples = 1u;
		}
		return;
	}
	q1m_fb_get_3d_target_format(m, outColorFmt, outDepthFmt, outSamples);
}

void q1m_fb_init(Q1MRuntime *m)
{
	if (!m) {
		return;
	}
	@autoreleasepool {
		m->fbSmooth = vid_framebuffer_smooth.integer ? YES : NO;
		m->fbStdValid = NO;
		m->fbHudValid = NO;
		m->worldNormalsActive = NO;
		m->fbStdSamples = 1u;
		m->worldNormalsSamples = 1u;

		if (vid_framebuffer.integer != 0) {
			int sw = VID_ScaledWidth3D();
			int sh = VID_ScaledHeight3D();
			if (sw > 0 && sh > 0) {
				(void)q1m_fb_ensure_std(m, (uint32_t)sw, (uint32_t)sh);
			}
			if (vid_framebuffer.integer == USE_FRAMEBUFFER_3DONLY && m->renderWidth > 0 && m->renderHeight > 0) {
				(void)q1m_fb_ensure_hud(m, m->renderWidth, m->renderHeight);
			}
		}

		q1m_fb_set_active_target(m, Q1M_TARGET_MAIN);
		q1m_fb_record_cfg_snapshot(m);
	}
}

void q1m_fb_shutdown(Q1MRuntime *m)
{
	uint32_t i;

	if (!m) {
		return;
	}
	@autoreleasepool {
		for (i = 0; i < Q1M_FRAME_SLOTS; i++) {
			m->fbStdColor[i] = nil;
			m->fbHudColor[i] = nil;
			m->presentColor[i] = nil;
		}
		m->fbStdMSColor = nil;
		m->fbStdDepth = nil;
		m->fbWorldNormals = nil;
		m->fbWorldNormalsMS = nil;
		m->mainStoredDepth = nil;
		m->fbStdValid = NO;
		m->fbHudValid = NO;
		m->worldNormalsActive = NO;
		m->fbStdWidth = 0;
		m->fbStdHeight = 0;
		m->fbStdSamples = 1u;
		m->fbHudWidth = 0;
		m->fbHudHeight = 0;
		m->worldNormalsWidth = 0;
		m->worldNormalsHeight = 0;
		m->worldNormalsSamples = 1u;
	}
}

void q1m_fb_sync_config(Q1MRuntime *m)
{
	if (!m) {
		return;
	}
	int fbMode = vid_framebuffer.integer;
	int hdr = vid_framebuffer_hdr.integer ? 1 : 0;
	int samples = (int)q1m_fb_resolve_samples(m, vid_framebuffer_multisample.integer);
	int fxaa = q1m_fb_fxaa_preset();
	int tonemap = vid_framebuffer_hdr_tonemap.integer ? 1 : 0;
	int outline2 = q1m_fb_world_normals_wanted() ? 1 : 0;
	int swPalette = vid_software_palette.integer ? 1 : 0;

	if (fbMode == 0) {
		if (m->fbStdValid) {
			q1m_fb_retire_std(m);
		}
		if (m->fbHudValid) {
			q1m_fb_retire_hud(m);
		}
	}
	else if (fbMode != USE_FRAMEBUFFER_3DONLY && m->fbHudValid) {
		q1m_fb_retire_hud(m);
	}
	if (!outline2 && (m->fbWorldNormals || m->fbWorldNormalsMS || m->mainStoredDepth)) {
		q1m_fb_retire_world_normals(m);
	}

	if (fbMode != m->lastCfgFbMode ||
	    hdr != m->lastCfgHdr ||
	    samples != m->lastCfgSamples ||
	    fxaa != m->lastCfgFxaa ||
	    tonemap != m->lastCfgTonemap ||
	    outline2 != m->lastCfgOutline2 ||
	    swPalette != m->lastCfgSwPalette) {
		q1m_fb_record_cfg_snapshot(m);
		m->pendingCvarRecompile = YES;
		q1m_pipeline_flush_pending_recompile(m);
	}
}

void q1m_fb_begin_frame(Q1MRuntime *m)
{
	if (!m) {
		return;
	}
	m->fbStdColorDrawn = NO;
	m->fbHudColorDrawn = NO;
	m->pendingClearFbHud = NO;
	m->worldNormalsActive = NO;
	m->fusedPolyBlendActive = NO;
	m->fusedPolyBlend[0] = 0.0f;
	m->fusedPolyBlend[1] = 0.0f;
	m->fusedPolyBlend[2] = 0.0f;
	m->fusedPolyBlend[3] = 1.0f;
	q1m_fb_set_active_target(m, Q1M_TARGET_MAIN);
}

qbool q1m_fb_start_world_normals(Q1MRuntime *m)
{
	if (!m || !m->activeCB || !q1m_fb_world_normals_wanted()) {
		return false;
	}
	@autoreleasepool {
		if (m->activeEncoder) {
			q1m_device_end_render_pass(m, NO, NO);
		}
		if (m->activeTarget == Q1M_TARGET_FB_STD) {
			int sw = VID_ScaledWidth3D();
			int sh = VID_ScaledHeight3D();
			if (sw > 0 && sh > 0) {
				(void)q1m_fb_ensure_std(m, (uint32_t)sw, (uint32_t)sh);
				q1m_fb_set_active_target(m, Q1M_TARGET_FB_STD);
			}
		}
		if (!q1m_fb_ensure_world_normals(m)) {
			return false;
		}
		m->worldNormalsActive = YES;
		m->activeColor1Format = MTLPixelFormatRGBA16Float;
	}
	return true;
}

void q1m_fb_end_world_normals(Q1MRuntime *m)
{
	if (!m || !m->worldNormalsActive) {
		return;
	}
	@autoreleasepool {
		q1m_device_end_render_pass(m, YES, NO);
		m->worldNormalsActive = NO;
		m->activeColor1Format = MTLPixelFormatInvalid;
	}
}

void q1m_fb_draw_world_outlines(Q1MRuntime *m)
{
	if (!m || !m->activeCB || !m->fbWorldNormals) {
		return;
	}
	@autoreleasepool {
		int savedVp[4];
		int fsVp[4];
		qbool multiview = CL_MultiviewEnabled();
		id<MTLRenderCommandEncoder> enc;
		id<MTLRenderPipelineState> pso;
		id<MTLBuffer> quadBuf;
		const rendering_state_t *st;
		q1m_pso_key_t key;
		Q1M_FrameConstants fc;
		Q1M_OutlineUniforms u;

		q1m_post_ensure_quad_buffer();
		quadBuf = q1m_buffer_mtl(r_buffer_postprocess_vertex_data);
		if (!quadBuf) {
			return;
		}

		R_GetViewport(savedVp);
		if (multiview) {
			R_GetFullScreenViewport(fsVp);
			R_Viewport(fsVp[0], fsVp[1], fsVp[2], fsVp[3]);
			R_EnableScissorTest(savedVp[0], savedVp[1], savedVp[2], savedVp[3]);
		}
		else {
			R_Viewport(0, 0, (int)m->activeRTWidth, (int)m->activeRTHeight);
		}

		R_ApplyRenderingState(r_state_fx_world_geometry);
		st = q1m_state_get(r_state_fx_world_geometry);

		memset(&key, 0, sizeof(key));
		key.program = (uint8_t)Q1M_PROG_OUTLINE;
		q1m_fb_fill_pso_target(m, &key);
		key.color1Format = (uint32_t)MTLPixelFormatInvalid;
		q1m_state_fill_pso_key(st, &key);

		pso = q1m_pipeline_get_pso(m, &key);
		if (!pso) {
			R_Viewport(savedVp[0], savedVp[1], savedVp[2], savedVp[3]);
			if (multiview) {
				R_DisableScissorTest();
			}
			return;
		}

		enc = q1m_device_ensure_render_pass(m);
		if (!enc) {
			R_Viewport(savedVp[0], savedVp[1], savedVp[2], savedVp[3]);
			if (multiview) {
				R_DisableScissorTest();
			}
			return;
		}

		q1m_draw_get_frame_constants(&fc);
		fc.r_width = (q1m_int)m->activeRTWidth;
		fc.r_height = (q1m_int)m->activeRTHeight;
		fc.r_inv_width = m->activeRTWidth > 0 ? (1.0f / (float)m->activeRTWidth) : 0.0f;
		fc.r_inv_height = m->activeRTHeight > 0 ? (1.0f / (float)m->activeRTHeight) : 0.0f;

		memset(&u, 0, sizeof(u));
		u.outline_color.x = (float)gl_outline_color_world.color[0] / 255.0f;
		u.outline_color.y = (float)gl_outline_color_world.color[1] / 255.0f;
		u.outline_color.z = (float)gl_outline_color_world.color[2] / 255.0f;
		float fb_scale_x = (glConfig.vidWidth > 0) ? ((float)VID_ScaledWidth3D() / (float)glConfig.vidWidth) : 1.0f;
		float fb_scale_y = (glConfig.vidHeight > 0) ? ((float)VID_ScaledHeight3D() / (float)glConfig.vidHeight) : 1.0f;
		float fb_scale = max(fb_scale_x, fb_scale_y);
		u.outline_scale = bound(1.0f, fb_scale, 4.0f);
		u.outline_depth_threshold = bound(1.0f, gl_outline_world_depth_threshold.value, 16.0f);
		u.outline_normal_threshold = bound(0.0f, gl_outline_world_normal_threshold.value, 0.999f);

		[enc setRenderPipelineState:pso];
		q1m_state_apply_to_encoder(m, enc, st);
		[enc setVertexBuffer:quadBuf offset:q1m_buffer_slot_offset(r_buffer_postprocess_vertex_data) atIndex:Q1M_BUF_VERTEX];
		[enc setFragmentBytes:&fc length:sizeof(fc) atIndex:Q1M_BUF_FRAME_CONSTANTS];
		[enc setFragmentBytes:&u length:sizeof(u) atIndex:Q1M_BUF_PUSH_CONSTANTS];
		[enc setFragmentTexture:m->fbWorldNormals atIndex:Q1M_TEX_WORLD_NORMALS];
		[enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];

		g_q1m_counters.world_outline_draws++;
		g_q1m_counters.draws++;
		m->drawCalls++;
		m->statsDraws++;

		R_Viewport(savedVp[0], savedVp[1], savedVp[2], savedVp[3]);
		if (multiview) {
			R_DisableScissorTest();
		}
	}
}

qbool q1m_fb_screenshot_target(Q1MRuntime *m, id<MTLTexture> __autoreleasing *outTex, size_t *outW, size_t *outH)
{
	if (!m) {
		return false;
	}
	if (vid_framebuffer_sshotmode.integer &&
	    vid_framebuffer.integer == USE_FRAMEBUFFER_SCREEN &&
	    m->fbStdValid && m->fbStdWidth > 0 && m->fbStdHeight > 0) {
		uint32_t slot = m->activeCB ? m->frameSlot : m->lastSubmittedSlot;
		if (slot < Q1M_FRAME_SLOTS && m->fbStdColor[slot]) {
			if (outTex) {
				*outTex = m->fbStdColor[slot];
			}
			if (outW) {
				*outW = (size_t)m->fbStdWidth;
			}
			if (outH) {
				*outH = (size_t)m->fbStdHeight;
			}
			return true;
		}
	}
	return false;
}

qbool MTL_IsFramebufferEnabled3D(void)
{
	Q1MRuntime *m = g_q1m;
	return (vid_framebuffer.integer != 0 && m && m->fbStdValid) ? true : false;
}

qbool MTL_FramebufferEnabled2D(void)
{
	Q1MRuntime *m = g_q1m;
	return (vid_framebuffer.integer == USE_FRAMEBUFFER_3DONLY && m && m->fbHudValid) ? true : false;
}

void MTL_FramebufferSetFiltering(qbool linear)
{
	if (g_q1m) {
		g_q1m->fbSmooth = linear ? YES : NO;
	}
}

qbool MTL_FramebufferCreate(framebuffer_id fb_id, int width, int height)
{
	@autoreleasepool {
		Q1MRuntime *m = g_q1m;

		if (!m || width <= 0 || height <= 0) {
			return false;
		}
		if (fb_id == framebuffer_std || fb_id == framebuffer_std_ms) {
			return q1m_fb_ensure_std(m, (uint32_t)width, (uint32_t)height) ? true : false;
		}
		if (fb_id == framebuffer_hud || fb_id == framebuffer_hud_ms) {
			return q1m_fb_ensure_hud(m, (uint32_t)width, (uint32_t)height) ? true : false;
		}
		return true;
	}
}

void MTL_ScreenDrawStart(void)
{
	@autoreleasepool {
		Q1MRuntime *m = g_q1m;

		g_q1m_counters.passes++;
		if (!m) {
			return;
		}
		if (!m->frameActive) {
			q1m_device_begin_frame(m);
		}
		if (vid_framebuffer.integer != 0) {
			int sw = VID_ScaledWidth3D();
			int sh = VID_ScaledHeight3D();
			if (sw > 0 && sh > 0 && q1m_fb_ensure_std(m, (uint32_t)sw, (uint32_t)sh)) {
				if (vid_framebuffer.integer == USE_FRAMEBUFFER_3DONLY) {
					(void)q1m_fb_ensure_hud(m, m->renderWidth, m->renderHeight);
				}
				if (m->activeEncoder) {
					q1m_device_end_render_pass(m, NO, NO);
				}
				q1m_fb_set_active_target(m, Q1M_TARGET_FB_STD);
				return;
			}
		}
		q1m_fb_set_active_target(m, Q1M_TARGET_MAIN);
	}
}

void MTL_Begin2DRendering(void)
{
	@autoreleasepool {
		Q1MRuntime *m = g_q1m;

		if (!m) {
			if (glConfig.vidWidth > 0 && glConfig.vidHeight > 0) {
				R_Viewport(0, 0, glConfig.vidWidth, glConfig.vidHeight);
			}
			return;
		}

		if (vid_framebuffer.integer == USE_FRAMEBUFFER_3DONLY) {
			if (q1m_fb_ensure_hud(m, m->renderWidth, m->renderHeight)) {
				if (m->activeTarget == Q1M_TARGET_FB_STD && !m->fbStdColorDrawn && m->explicitClearColor && m->activeCB) {
					(void)q1m_device_ensure_render_pass(m);
				}
				if (m->activeEncoder) {
					q1m_device_end_render_pass(m, NO, NO);
				}
				q1m_fb_set_active_target(m, Q1M_TARGET_FB_HUD);
				if (!m->fbHudColorDrawn) {
					m->pendingClearFbHud = YES;
				}
				R_Viewport(0, 0, (int)m->fbHudWidth, (int)m->fbHudHeight);
				return;
			}
		}

		if (m->activeTarget == Q1M_TARGET_FB_STD && m->fbStdValid) {
			R_Viewport(glx, gly, glwidth > 0 ? glwidth : (int)m->fbStdWidth, glheight > 0 ? glheight : (int)m->fbStdHeight);
		}
		else {
			int w = m->renderWidth > 0 ? (int)m->renderWidth : glConfig.vidWidth;
			int h = m->renderHeight > 0 ? (int)m->renderHeight : glConfig.vidHeight;
			if (w > 0 && h > 0) {
				R_Viewport(0, 0, w, h);
			}
		}
	}
}
