/*
 * mtl_post.m - Apple Silicon in-tile programmable-blending gamma/contrast/polyblend pass
 * ([[color(0)]], 1 render encoder per frame, zero extra 4K target/pass), post_fs composite/upscale/
 * tonemap/FXAA/3DONLY overlay fallback, and BrightenScreen.
 * License: GPL-2.0-or-later
 */

#include "mtl_local.h"

extern cvar_t vid_software_palette;
extern cvar_t vid_framebuffer;
extern cvar_t vid_framebuffer_hdr;
extern cvar_t vid_framebuffer_hdr_tonemap;
extern cvar_t vid_framebuffer_smooth;
extern cvar_t vid_framebuffer_scale;
extern cvar_t gl_hwblend;
extern float  vid_gamma;

void q1m_post_init(Q1MRuntime *m)
{
	if (!m || !m->device) {
		return;
	}
	@autoreleasepool {
		const char *inplaceEnv = getenv("Q1M_INPLACE_GAMMA");
		const char *forcePostEnv = getenv("Q1M_FORCE_PRESENT_PASS");

		m->inplaceGammaSupported = [m->device supportsFamily:MTLGPUFamilyApple1] ? YES : NO;
		m->envDisableInplace = (inplaceEnv && *inplaceEnv && strcmp(inplaceEnv, "0") == 0) ? YES : NO;
		m->envForcePresentPass = (forcePostEnv && *forcePostEnv && strcmp(forcePostEnv, "0") != 0) ? YES : NO;
		m->fusedPolyBlendActive = NO;
		m->fusedPolyBlend[0] = 0.0f;
		m->fusedPolyBlend[1] = 0.0f;
		m->fusedPolyBlend[2] = 0.0f;
		m->fusedPolyBlend[3] = 1.0f;
	}
}

void q1m_post_shutdown(Q1MRuntime *m)
{
	if (!m) {
		return;
	}
	m->fusedPolyBlendActive = NO;
}

void q1m_post_ensure_quad_buffer(void)
{
	if (!R_BufferReferenceIsValid(r_buffer_postprocess_vertex_data)) {
		Q1M_PostVert verts[4];
		memset(verts, 0, sizeof(verts));

		verts[0].pos.x = -1.0f; verts[0].pos.y = -1.0f; verts[0].pos.z = 0.0f;
		verts[0].tex.x = 0.0f;  verts[0].tex.y = 1.0f;

		verts[1].pos.x = -1.0f; verts[1].pos.y =  1.0f; verts[1].pos.z = 0.0f;
		verts[1].tex.x = 0.0f;  verts[1].tex.y = 0.0f;

		verts[2].pos.x =  1.0f; verts[2].pos.y = -1.0f; verts[2].pos.z = 0.0f;
		verts[2].tex.x = 1.0f;  verts[2].tex.y = 1.0f;

		verts[3].pos.x =  1.0f; verts[3].pos.y =  1.0f; verts[3].pos.z = 0.0f;
		verts[3].tex.x = 1.0f;  verts[3].tex.y = 0.0f;

		buffers.Create(r_buffer_postprocess_vertex_data, buffertype_vertex, "post-process-screen",
			(int)sizeof(verts), verts, bufferusage_reuse_many_frames);
	}
	if (R_BufferReferenceIsValid(r_buffer_postprocess_vertex_data) && !R_VertexArrayCreated(vao_postprocess)) {
		R_GenVertexArray(vao_postprocess);
	}
}

static float q1m_post_brighten_factor(void)
{
	float f;

	if (vid_hwgamma_enabled || v_contrast.value <= 1.0f) {
		return 1.0f;
	}
	f = min(v_contrast.value, 3.0f);
	if (R_OldGammaBehaviour() && vid_gamma != 1.0f) {
		f = powf(f, vid_gamma);
	}
	return f > 1.0f ? f : 1.0f;
}

void q1m_post_record_polyblend(Q1MRuntime *m, const float blend[4])
{
	if (!m || !blend) {
		return;
	}
	float a = bound(0.0f, blend[3], 1.0f);
	m->fusedPolyBlendActive = (a > 0.0f) ? YES : NO;
	m->fusedPolyBlend[0] = bound(0.0f, blend[0], 1.0f) * a;
	m->fusedPolyBlend[1] = bound(0.0f, blend[1], 1.0f) * a;
	m->fusedPolyBlend[2] = bound(0.0f, blend[2], 1.0f) * a;
	m->fusedPolyBlend[3] = 1.0f - a;
}

static void q1m_post_build_constants(Q1MRuntime *m, uint32_t srcW, uint32_t srcH,
                                     qbool usePalette, Q1M_FrameConstants *outFC)
{
	q1m_draw_get_frame_constants(outFC);
	outFC->r_width = (q1m_int)(srcW > 0 ? srcW : 1u);
	outFC->r_height = (q1m_int)(srcH > 0 ? srcH : 1u);
	outFC->r_inv_width = 1.0f / (float)outFC->r_width;
	outFC->r_inv_height = 1.0f / (float)outFC->r_height;

	if (vid_software_palette.integer) {
		outFC->gamma = bound(0.3f, v_gamma.value, 3.0f);
		outFC->contrast = bound(1.0f, v_contrast.value, 3.0f);
	}
	else if (usePalette) {
		outFC->gamma = 1.0f;
		outFC->contrast = q1m_post_brighten_factor();
	}
	else {
		outFC->gamma = 1.0f;
		outFC->contrast = 1.0f;
	}

	if (m && m->fusedPolyBlendActive) {
		outFC->v_blend.x = m->fusedPolyBlend[0];
		outFC->v_blend.y = m->fusedPolyBlend[1];
		outFC->v_blend.z = m->fusedPolyBlend[2];
		outFC->v_blend.w = m->fusedPolyBlend[3];
	}
	else if (vid_hwgamma_enabled && gl_hwblend.value && !cl.teamfortress && v_blend[3] > 0.0f) {
		float a = bound(0.0f, v_blend[3], 1.0f);
		outFC->v_blend.x = bound(0.0f, v_blend[0], 1.0f) * a;
		outFC->v_blend.y = bound(0.0f, v_blend[1], 1.0f) * a;
		outFC->v_blend.z = bound(0.0f, v_blend[2], 1.0f) * a;
		outFC->v_blend.w = 1.0f - a;
	}
	else {
		outFC->v_blend.x = 0.0f;
		outFC->v_blend.y = 0.0f;
		outFC->v_blend.z = 0.0f;
		outFC->v_blend.w = 1.0f;
	}
}

qbool q1m_post_inplace_ok(Q1MRuntime *m)
{
	if (!m || !m->inplaceGammaSupported || m->envDisableInplace || m->envForcePresentPass) {
		return false;
	}
	if (vid_framebuffer.integer != 0) {
		return false;
	}
	if (q1m_fb_fxaa_preset() > 0) {
		return false;
	}
	if (m->activeTarget != Q1M_TARGET_MAIN ||
	    m->activeColorFormat != MTLPixelFormatBGRA8Unorm ||
	    m->activeSampleCount != 1u ||
	    m->worldNormalsActive) {
		return false;
	}
	if (m->activeRTWidth != m->renderWidth || m->activeRTHeight != m->renderHeight) {
		return false;
	}
	return true;
}

static id<MTLSamplerState> q1m_post_clamp_sampler(Q1MRuntime *m, BOOL linear)
{
	q1m_sampler_key_t sk;

	memset(&sk, 0, sizeof(sk));
	sk.minFilter = linear ? (uint8_t)MTLSamplerMinMagFilterLinear : (uint8_t)MTLSamplerMinMagFilterNearest;
	sk.magFilter = linear ? (uint8_t)MTLSamplerMinMagFilterLinear : (uint8_t)MTLSamplerMinMagFilterNearest;
	sk.mipFilter = (uint8_t)MTLSamplerMipFilterNotMipmapped;
	sk.maxAnisotropy = 1u;
	sk.clamp = 1u;
	return q1m_pipeline_get_sampler(m, &sk);
}

static void q1m_post_encode_inplace(Q1MRuntime *m, const Q1M_FrameConstants *fc)
{
	q1m_pso_key_t key;
	q1m_dss_key_t dssKey;
	id<MTLRenderPipelineState> pso;
	id<MTLDepthStencilState> dss;
	id<MTLRenderCommandEncoder> enc;

	memset(&key, 0, sizeof(key));
	key.program = (uint8_t)Q1M_PROG_GAMMA_INPLACE;
	key.colorFormat = (uint32_t)m->colorFormat;
	key.color1Format = (uint32_t)MTLPixelFormatInvalid;
	key.depthFormat = (uint32_t)m->depthFormat;
	key.sampleCount = 1u;
	key.colorMask = 0xFu;
	key.fcPostPalette = 1u;
	key.fcPostTonemap = 0u;

	pso = q1m_pipeline_get_pso(m, &key);
	if (!pso) {
		return;
	}

	memset(&dssKey, 0, sizeof(dssKey));
	dssKey.depthTest = 0u;
	dssKey.depthWrite = 0u;
	dssKey.depthFunc = (uint8_t)r_depthfunc_lessorequal;
	dssKey.reversedDepth = glConfig.reversed_depth ? 1u : 0u;
	dss = q1m_pipeline_get_dss(m, &dssKey);

	enc = q1m_device_ensure_render_pass(m);
	if (!enc) {
		return;
	}

	[enc setRenderPipelineState:pso];
	if (dss) {
		[enc setDepthStencilState:dss];
	}
	[enc setCullMode:MTLCullModeNone];
	[enc setTriangleFillMode:MTLTriangleFillModeFill];
	[enc setViewport:(MTLViewport){ 0.0, 0.0, (double)m->renderWidth, (double)m->renderHeight, 0.0, 1.0 }];
	[enc setScissorRect:(MTLScissorRect){ 0, 0, (NSUInteger)m->renderWidth, (NSUInteger)m->renderHeight }];
	[enc setFragmentBytes:fc length:sizeof(*fc) atIndex:Q1M_BUF_FRAME_CONSTANTS];
	[enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];

	q1m_state_reset_encoder_cache(m);
	m->presentInplaceTotal++;
	m->statsPresentInplace++;
	g_q1m_counters.present_inplace++;
	g_q1m_counters.draws++;
	m->drawCalls++;
	m->statsDraws++;
}

static void q1m_post_encode_pass(Q1MRuntime *m,
                                 id<MTLTexture> baseTex,
                                 id<MTLTexture> overlayTex,
                                 id<MTLTexture> dstTex,
                                 qbool usePalette,
                                 qbool useOverlay,
                                 qbool useTonemap,
                                 int fxaaPreset,
                                 BOOL smoothBase,
                                 const Q1M_FrameConstants *fc)
{
	q1m_pso_key_t key;
	id<MTLRenderPipelineState> pso;
	id<MTLBuffer> quadBuf;
	id<MTLSamplerState> baseSamp;
	id<MTLSamplerState> linearSamp;
	MTLRenderPassDescriptor *rpd;
	id<MTLRenderCommandEncoder> enc;

	if (!m || !m->activeCB || !baseTex || !dstTex) {
		return;
	}

	q1m_post_ensure_quad_buffer();
	quadBuf = q1m_buffer_mtl(r_buffer_postprocess_vertex_data);
	if (!quadBuf) {
		return;
	}

	memset(&key, 0, sizeof(key));
	key.program = (uint8_t)Q1M_PROG_POST;
	key.colorFormat = (uint32_t)dstTex.pixelFormat;
	key.color1Format = (uint32_t)MTLPixelFormatInvalid;
	key.depthFormat = (uint32_t)MTLPixelFormatInvalid;
	key.sampleCount = 1u;
	key.colorMask = 0xFu;
	key.fcPostPalette = usePalette ? 1u : 0u;
	key.fcPostOverlay = useOverlay ? 1u : 0u;
	key.fcPostTonemap = useTonemap ? 1u : 0u;
	key.fcPostFxaa = (uint8_t)(fxaaPreset > 0 ? fxaaPreset : 0);

	pso = q1m_pipeline_get_pso(m, &key);
	if (!pso) {
		return;
	}

	baseSamp = q1m_post_clamp_sampler(m, smoothBase);
	linearSamp = q1m_post_clamp_sampler(m, YES);

	rpd = [MTLRenderPassDescriptor renderPassDescriptor];
	rpd.colorAttachments[0].texture = dstTex;
	rpd.colorAttachments[0].loadAction = MTLLoadActionDontCare;
	rpd.colorAttachments[0].storeAction = MTLStoreActionStore;

	q1m_device_end_blit_pass(m);
	enc = [m->activeCB renderCommandEncoderWithDescriptor:rpd];
	if (!enc) {
		return;
	}
	m->cbDirty = YES;

	m->frameRenderEncoders++;
	m->totalRenderEncoders++;
	m->statsRenderEncoders++;
	g_q1m_counters.render_encoders++;

	[enc setRenderPipelineState:pso];
	[enc setCullMode:MTLCullModeNone];
	[enc setTriangleFillMode:MTLTriangleFillModeFill];
	[enc setViewport:(MTLViewport){ 0.0, 0.0, (double)dstTex.width, (double)dstTex.height, 0.0, 1.0 }];
	[enc setScissorRect:(MTLScissorRect){ 0, 0, dstTex.width, dstTex.height }];
	[enc setVertexBuffer:quadBuf offset:q1m_buffer_slot_offset(r_buffer_postprocess_vertex_data) atIndex:Q1M_BUF_VERTEX];
	[enc setFragmentBytes:fc length:sizeof(*fc) atIndex:Q1M_BUF_FRAME_CONSTANTS];
	[enc setFragmentTexture:baseTex atIndex:Q1M_TEX_POST_BASE];
	[enc setFragmentTexture:(overlayTex ? overlayTex : m->fallbackWhiteTex) atIndex:Q1M_TEX_POST_OVERLAY];
	if (baseSamp) {
		[enc setFragmentSamplerState:baseSamp atIndex:Q1M_SAMP_DEFAULT];
	}
	if (linearSamp) {
		[enc setFragmentSamplerState:linearSamp atIndex:Q1M_SAMP_LINEAR_CLAMP];
	}
	[enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
	[enc endEncoding];

	q1m_state_reset_encoder_cache(m);
	m->presentPostTotal++;
	m->statsPresentPost++;
	g_q1m_counters.present_post++;
	g_q1m_counters.draws++;
	m->drawCalls++;
	m->statsDraws++;
}

void MTL_RenderFramebuffers(void)
{
	@autoreleasepool {
		Q1MRuntime *m = g_q1m;
		uint32_t slot;
		qbool flip3d, flip2d, useOverlay, useTonemap, usePalette;
		int fxaaPreset;
		id<MTLTexture> baseTex = nil;
		id<MTLTexture> overlayTex = nil;
		id<MTLTexture> dstTex = nil;
		BOOL smoothBase = NO;
		Q1M_FrameConstants fc;

		if (!m || !m->activeCB) {
			return;
		}

		slot = m->frameSlot;
		flip3d = MTL_IsFramebufferEnabled3D();
		flip2d = MTL_FramebufferEnabled2D();
		fxaaPreset = q1m_fb_fxaa_preset();
		useOverlay = (flip2d && flip3d) ? true : false;
		useTonemap = (flip3d && vid_framebuffer_hdr.integer && vid_framebuffer_hdr_tonemap.integer) ? true : false;
		usePalette = (vid_software_palette.integer != 0 ||
		              q1m_post_brighten_factor() > 1.0f ||
		              m->fusedPolyBlendActive) ? true : false;

		if (flip3d || flip2d) {
			if (flip3d && !m->fbStdColorDrawn) {
				q1m_device_end_render_pass(m, NO, NO);
				q1m_fb_set_active_target(m, Q1M_TARGET_FB_STD);
				m->pendingClearColor = YES;
				(void)q1m_device_ensure_render_pass(m);
				q1m_device_end_render_pass(m, NO, NO);
			}
			if (flip2d && !m->fbHudColorDrawn) {
				q1m_device_end_render_pass(m, NO, NO);
				q1m_fb_set_active_target(m, Q1M_TARGET_FB_HUD);
				m->pendingClearFbHud = YES;
				(void)q1m_device_ensure_render_pass(m);
				q1m_device_end_render_pass(m, NO, NO);
			}
			q1m_device_end_render_pass(m, NO, NO);
			q1m_fb_set_active_target(m, Q1M_TARGET_MAIN);

			baseTex = flip3d ? m->fbStdColor[slot] : m->fbHudColor[slot];
			overlayTex = useOverlay ? m->fbHudColor[slot] : nil;
			dstTex = m->color[slot];
			smoothBase = (flip3d && m->fbSmooth) ? YES : NO;

			if (!baseTex || !dstTex) {
				return;
			}
			q1m_post_build_constants(m, (uint32_t)baseTex.width, (uint32_t)baseTex.height, usePalette, &fc);
			q1m_post_encode_pass(m, baseTex, overlayTex, dstTex,
			                     usePalette, useOverlay, useTonemap, fxaaPreset, smoothBase, &fc);
			m->pendingClearColor = NO;
			m->colorDrawn = YES;
			m->frameHasWork = YES;
			m->slotPresentTex[slot] = dstTex;
			return;
		}

		if (usePalette && q1m_post_inplace_ok(m)) {
			q1m_post_build_constants(m, m->renderWidth, m->renderHeight, true, &fc);
			q1m_post_encode_inplace(m, &fc);
			m->pendingClearColor = NO;
			m->colorDrawn = YES;
			m->frameHasWork = YES;
			m->slotPresentTex[slot] = m->color[slot];
			return;
		}

		if (!m->colorDrawn && m->explicitClearColor) {
			(void)q1m_device_ensure_render_pass(m);
		}
		q1m_device_end_render_pass(m, NO, NO);
		q1m_fb_ensure_present_color(m);
		baseTex = m->color[slot];
		dstTex = m->presentColor[slot];
		if (!baseTex || !dstTex) {
			m->slotPresentTex[slot] = m->color[slot];
			return;
		}
		q1m_post_build_constants(m, (uint32_t)baseTex.width, (uint32_t)baseTex.height, usePalette, &fc);
		q1m_post_encode_pass(m, baseTex, nil, dstTex, usePalette, false, false, fxaaPreset, NO, &fc);
		m->pendingClearColor = NO;
		m->colorDrawn = YES;
		m->frameHasWork = YES;
		m->slotPresentTex[slot] = dstTex;
	}
}

void MTL_BrightenScreen(void)
{
}

void MTL_PostProcessScreen(void)
{
	@autoreleasepool {
		Q1MRuntime *m = g_q1m;
		qbool fbActive, needPalette, needBrighten, needPolyBlend, needFxaa, needPost;

		if (!m) {
			return;
		}
		if (!m->frameActive) {
			if (!m->explicitClearColor) {
				return;
			}
			q1m_device_begin_frame(m);
			if (!m->frameActive) {
				return;
			}
			m->explicitClearColor = YES;
		}

		fbActive = (MTL_IsFramebufferEnabled3D() || MTL_FramebufferEnabled2D()) ? true : false;
		needPalette = vid_software_palette.integer ? true : false;
		needBrighten = (!needPalette && q1m_post_brighten_factor() > 1.0f) ? true : false;
		needPolyBlend = (!needPalette && m->fusedPolyBlendActive) ? true : false;
		needFxaa = (q1m_fb_fxaa_preset() > 0) ? true : false;
		needPost = (fbActive || needPalette || needBrighten || needPolyBlend || needFxaa || m->envForcePresentPass) ? true : false;

		if (needPost) {
			R_Viewport(0, 0, (int)m->renderWidth, (int)m->renderHeight);
			MTL_RenderFramebuffers();
		}
		else {
			m->slotPresentTex[m->frameSlot] = m->color[m->frameSlot];
		}

		if (!vid_software_palette.integer) {
			V_UpdatePalette();
		}
	}
}
