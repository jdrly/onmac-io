/*
 * mtl_state.m - ezQuake R_* rendering states, viewport/scissor, VAO state, and Metal encoder state mapping.
 * License: GPL-2.0-or-later
 */

#include "mtl_local.h"

extern cvar_t gl_brush_polygonoffset;
extern cvar_t gl_brush_polygonoffset_factor;
extern void R_InitialiseStates(void);

static rendering_state_t s_states[r_state_count];
static r_state_id        s_currentStateId = r_state_null;
static rendering_state_t s_currentState;
static qbool             s_vaos[vao_count];
static r_buffer_id       s_vaoElementBuf[vao_count];
static r_vao_id          s_boundVao = vao_none;

static int               s_viewport[4] = { 0, 0, 640, 480 };
static int               s_fullscreenViewport[4] = { 0, 0, 640, 480 };
static qbool             s_scissorEnabled = false;
static int               s_scissor[4] = { 0, 0, 640, 480 };
static float             s_lineWidth = 1.0f;
static float             s_customColor[4] = { 1.0f, 1.0f, 1.0f, 1.0f };
static r_polygonoffset_t s_polyOffset = r_polygonoffset_disabled;

static BOOL                    s_encStateValid = NO;
static MTLViewport             s_encViewport;
static MTLScissorRect          s_encScissor;
static MTLCullMode             s_encCull = MTLCullModeNone;
static MTLTriangleFillMode     s_encFill = MTLTriangleFillModeFill;
static float                   s_encBias = 0.0f;
static float                   s_encSlope = 0.0f;
static id<MTLDepthStencilState> s_encDss = nil;

void q1m_device_sync_viewport_size(int w, int h)
{
	if (w > 0 && h > 0) {
		s_viewport[0] = 0;
		s_viewport[1] = 0;
		s_viewport[2] = w;
		s_viewport[3] = h;
		s_fullscreenViewport[0] = 0;
		s_fullscreenViewport[1] = 0;
		s_fullscreenViewport[2] = w;
		s_fullscreenViewport[3] = h;
		s_encStateValid = NO;
	}
}

void q1m_state_reset_encoder_cache(Q1MRuntime *m)
{
	(void)m;
	s_encStateValid = NO;
	s_encDss = nil;
}

void q1m_state_init(Q1MRuntime *m)
{
	int w = (m && m->renderWidth > 0) ? (int)m->renderWidth : (glConfig.vidWidth > 0 ? glConfig.vidWidth : 640);
	int h = (m && m->renderHeight > 0) ? (int)m->renderHeight : (glConfig.vidHeight > 0 ? glConfig.vidHeight : 480);

	memset(s_states, 0, sizeof(s_states));
	s_currentStateId = r_state_default_opengl;
	s_scissorEnabled = false;
	s_lineWidth = 1.0f;
	s_customColor[0] = s_customColor[1] = s_customColor[2] = s_customColor[3] = 1.0f;
	s_polyOffset = r_polygonoffset_disabled;

	q1m_device_sync_viewport_size(w, h);
	R_InitRenderingState(r_state_default_opengl, false, "metal-default", vao_none);
	s_currentState = s_states[r_state_default_opengl];
	R_InitialiseStates();
	R_SetIdentityMatrix(R_ProjectionMatrix());
	R_SetIdentityMatrix(R_ModelviewMatrix());
	q1m_state_reset_encoder_cache(m);
}

void q1m_state_shutdown(Q1MRuntime *m)
{
	q1m_state_reset_encoder_cache(m);
	s_scissorEnabled = false;
	s_currentStateId = r_state_null;
}

const rendering_state_t *q1m_state_get(r_state_id state_id)
{
	if (state_id <= r_state_null || state_id >= r_state_count || !s_states[state_id].initialized) {
		return &s_states[r_state_default_2d];
	}
	return &s_states[state_id];
}

const rendering_state_t *q1m_state_current(void)
{
	return &s_currentState;
}

r_state_id q1m_state_current_id(void)
{
	return s_currentStateId;
}

float q1m_state_current_line_width(void)
{
	return s_lineWidth > 0.0f ? s_lineWidth : 1.0f;
}

void q1m_state_get_viewport(int out[4])
{
	if (out) {
		memcpy(out, s_viewport, sizeof(s_viewport));
	}
}

void q1m_state_fill_pso_key(const rendering_state_t *st, q1m_pso_key_t *key)
{
	uint8_t mask = 0;

	if (!st || !key) {
		return;
	}
	key->blendEnabled = st->blendingEnabled ? 1u : 0u;
	key->blendFunc = (uint8_t)st->blendFunc;
	if (st->colorMask[0]) {
		mask |= 1u;
	}
	if (st->colorMask[1]) {
		mask |= 2u;
	}
	if (st->colorMask[2]) {
		mask |= 4u;
	}
	if (st->colorMask[3]) {
		mask |= 8u;
	}
	key->colorMask = mask;
}

void q1m_state_fill_dss_key(const rendering_state_t *st, q1m_dss_key_t *key)
{
	if (!st || !key) {
		return;
	}
	key->depthTest = st->depth.test_enabled ? 1u : 0u;
	key->depthWrite = st->depth.mask_enabled ? 1u : 0u;
	key->depthFunc = (uint8_t)st->depth.func;
	key->reversedDepth = glConfig.reversed_depth ? 1u : 0u;
}

void q1m_state_apply_to_encoder(Q1MRuntime *m, id<MTLRenderCommandEncoder> enc, const rendering_state_t *st)
{
	q1m_dss_key_t dssKey;
	id<MTLDepthStencilState> dss;
	MTLCullMode cull;
	MTLTriangleFillMode fill;
	float bias = 0.0f;
	float slope = 0.0f;
	uint32_t rtW, rtH;
	MTLViewport vp;
	MTLScissorRect sc;

	if (!m || !enc || !st) {
		return;
	}

	rtW = m->activeRTWidth > 0 ? m->activeRTWidth : (m->renderWidth > 0 ? m->renderWidth : 1u);
	rtH = m->activeRTHeight > 0 ? m->activeRTHeight : (m->renderHeight > 0 ? m->renderHeight : 1u);

	q1m_state_fill_dss_key(st, &dssKey);
	dss = q1m_pipeline_get_dss(m, &dssKey);

	if (st->cullface.enabled) {
		cull = (st->cullface.mode == r_cullface_front) ? MTLCullModeFront : MTLCullModeBack;
	}
	else {
		cull = MTLCullModeNone;
	}

	fill = (st->polygonMode == r_polygonmode_line) ? MTLTriangleFillModeLines : MTLTriangleFillModeFill;

	if (s_polyOffset == r_polygonoffset_standard) {
		bias = gl_brush_polygonoffset.value;
		slope = gl_brush_polygonoffset_factor.value;
	}
	else if (s_polyOffset == r_polygonoffset_outlines) {
		bias = -1.0f;
		slope = -1.0f;
	}

	{
		int vx = s_viewport[0];
		int vy = s_viewport[1];
		int vw = s_viewport[2] > 0 ? s_viewport[2] : (int)rtW;
		int vh = s_viewport[3] > 0 ? s_viewport[3] : (int)rtH;
		double metalY = (double)((int)rtH - (vy + vh));

		vp.originX = (double)vx;
		vp.originY = metalY;
		vp.width = (double)vw;
		vp.height = (double)vh;
		vp.znear = st->depth.nearRange;
		vp.zfar = st->depth.farRange;
	}

	if (s_scissorEnabled) {
		int sx = s_scissor[0];
		int sy = (int)rtH - (s_scissor[1] + s_scissor[3]);
		int sw = s_scissor[2];
		int sh = s_scissor[3];

		if (sx < 0) {
			sw += sx;
			sx = 0;
		}
		if (sy < 0) {
			sh += sy;
			sy = 0;
		}
		if (sx > (int)rtW) {
			sx = (int)rtW;
		}
		if (sy > (int)rtH) {
			sy = (int)rtH;
		}
		if (sw < 0) {
			sw = 0;
		}
		if (sh < 0) {
			sh = 0;
		}
		if (sx + sw > (int)rtW) {
			sw = (int)rtW - sx;
		}
		if (sy + sh > (int)rtH) {
			sh = (int)rtH - sy;
		}
		sc.x = (NSUInteger)sx;
		sc.y = (NSUInteger)sy;
		sc.width = (NSUInteger)sw;
		sc.height = (NSUInteger)sh;
	}
	else {
		sc.x = 0;
		sc.y = 0;
		sc.width = (NSUInteger)rtW;
		sc.height = (NSUInteger)rtH;
	}

	if (!s_encStateValid) {
		[enc setFrontFacingWinding:MTLWindingCounterClockwise];
	}
	if (m->encHasDepth && (!s_encStateValid || s_encDss != dss)) {
		if (dss) {
			[enc setDepthStencilState:dss];
		}
		s_encDss = dss;
	}
	if (!s_encStateValid || s_encCull != cull) {
		[enc setCullMode:cull];
		s_encCull = cull;
	}
	if (!s_encStateValid || s_encFill != fill) {
		[enc setTriangleFillMode:fill];
		s_encFill = fill;
	}
	if (!s_encStateValid || s_encBias != bias || s_encSlope != slope) {
		[enc setDepthBias:bias slopeScale:slope clamp:0.0f];
		s_encBias = bias;
		s_encSlope = slope;
	}
	if (!s_encStateValid ||
	    s_encViewport.originX != vp.originX || s_encViewport.originY != vp.originY ||
	    s_encViewport.width != vp.width || s_encViewport.height != vp.height ||
	    s_encViewport.znear != vp.znear || s_encViewport.zfar != vp.zfar) {
		[enc setViewport:vp];
		s_encViewport = vp;
	}
	if (!s_encStateValid ||
	    s_encScissor.x != sc.x || s_encScissor.y != sc.y ||
	    s_encScissor.width != sc.width || s_encScissor.height != sc.height) {
		[enc setScissorRect:sc];
		s_encScissor = sc;
	}
	s_encStateValid = YES;
}

rendering_state_t *R_InitRenderingState(r_state_id state_id, qbool default_state, const char *name, r_vao_id vao)
{
	rendering_state_t *state = &s_states[state_id];

	memset(state, 0, sizeof(*state));
	if (name) {
		strlcpy(state->name, name, sizeof(state->name));
	}
	state->depth.func = r_depthfunc_less;
	state->depth.nearRange = 0.0;
	state->depth.farRange = 1.0;
	state->depth.test_enabled = false;
	state->depth.mask_enabled = false;
	state->blendFunc = r_blendfunc_overwrite;
	state->blendingEnabled = false;
	state->currentViewportX = 0;
	state->currentViewportY = 0;
	state->currentViewportWidth = glConfig.vidWidth > 0 ? glConfig.vidWidth : 640;
	state->currentViewportHeight = glConfig.vidHeight > 0 ? glConfig.vidHeight : 480;
	state->cullface.enabled = false;
	state->cullface.mode = r_cullface_back;
	state->line.width = 1.0f;
	state->fog.mode = r_fogmode_disabled;
	state->polygonOffset.option = r_polygonoffset_disabled;
	state->polygonMode = r_polygonmode_fill;
	state->color[0] = state->color[1] = state->color[2] = state->color[3] = 1.0f;
	state->colorMask[0] = state->colorMask[1] = state->colorMask[2] = state->colorMask[3] = true;
	state->pack_alignment = 4;
	state->vao_id = vao;

	if (default_state) {
		state->cullface.mode = r_cullface_front;
		state->cullface.enabled = true;
		state->depth.func = r_depthfunc_lessorequal;
		state->depth.test_enabled = true;
		state->depth.mask_enabled = true;
		state->clearColor[3] = 1.0f;
		state->blendFunc = r_blendfunc_premultiplied_alpha;
		state->framebuffer_srgb = true;
		state->pack_alignment = 1;
	}

	state->initialized = true;
	return state;
}

rendering_state_t *R_CopyRenderingState(r_state_id dest_id, r_state_id original_id, const char *name)
{
	rendering_state_t *dest = &s_states[dest_id];

	*dest = s_states[original_id];
	if (name) {
		strlcpy(dest->name, name, sizeof(dest->name));
	}
	dest->initialized = true;
	return dest;
}

rendering_state_t *R_Init3DSpriteRenderingState(r_state_id state_id, const char *name)
{
	rendering_state_t *state = R_InitRenderingState(state_id, true, name, vao_3dsprites);

	state->fog.mode = r_fogmode_enabled;
	state->blendingEnabled = true;
	state->blendFunc = r_blendfunc_premultiplied_alpha;
	state->cullface.enabled = false;
	return state;
}

void R_ApplyRenderingState(r_state_id state_id)
{
	if (state_id > r_state_null && state_id < r_state_count && s_states[state_id].initialized) {
		s_currentStateId = state_id;
		s_currentState = s_states[state_id];
		s_lineWidth = s_currentState.line.width > 0.0f ? s_currentState.line.width : 1.0f;
		s_polyOffset = s_currentState.polygonOffset.option;
		if (s_currentState.vao_id != vao_none) {
			R_BindVertexArray(s_currentState.vao_id);
		}
	}
	g_q1m_counters.state_applies++;
}

void R_BufferInvalidateBoundState(r_buffer_id ref)
{
	int i;

	for (i = 0; i < vao_count; i++) {
		if (s_vaoElementBuf[i] == ref) {
			s_vaoElementBuf[i] = r_buffer_none;
		}
	}
}

void R_CustomColor(float r, float g, float b, float a)
{
	s_customColor[0] = r;
	s_customColor[1] = g;
	s_customColor[2] = b;
	s_customColor[3] = a;
}

void R_CustomColor4ubv(const byte *color)
{
	if (!color) {
		return;
	}
	s_customColor[0] = (float)color[0] / 255.0f;
	s_customColor[1] = (float)color[1] / 255.0f;
	s_customColor[2] = (float)color[2] / 255.0f;
	s_customColor[3] = (float)color[3] / 255.0f;
}

void R_CustomLineWidth(float width)
{
	if (width > 0.0f) {
		s_lineWidth = width;
	}
}

void R_EnableScissorTest(int x, int y, int width, int height)
{
	s_scissorEnabled = true;
	s_scissor[0] = x;
	s_scissor[1] = y;
	s_scissor[2] = width;
	s_scissor[3] = height;
}

void R_DisableScissorTest(void)
{
	s_scissorEnabled = false;
}

void R_ClearColor(float r, float g, float b, float a)
{
	q1m_device_set_clear_color(r, g, b, a);
}

void R_CustomPolygonOffset(r_polygonoffset_t mode)
{
	s_polyOffset = mode;
}

void R_Viewport(int x, int y, int width, int height)
{
	s_viewport[0] = x;
	s_viewport[1] = y;
	s_viewport[2] = width;
	s_viewport[3] = height;
}

void R_GetViewport(int *view)
{
	if (!view) {
		return;
	}
	memcpy(view, s_viewport, sizeof(s_viewport));
}

void R_SetFullScreenViewport(int x, int y, int width, int height)
{
	s_fullscreenViewport[0] = x;
	s_fullscreenViewport[1] = y;
	s_fullscreenViewport[2] = width;
	s_fullscreenViewport[3] = height;
}

void R_GetFullScreenViewport(int *viewport)
{
	if (!viewport) {
		return;
	}
	memcpy(viewport, s_fullscreenViewport, sizeof(s_fullscreenViewport));
}

void R_InitialiseVAOState(void)
{
	memset(s_vaos, 0, sizeof(s_vaos));
	memset(s_vaoElementBuf, 0, sizeof(s_vaoElementBuf));
	s_boundVao = vao_none;
}

void R_BindVertexArray(r_vao_id vao)
{
	s_boundVao = vao;
	if (vao > vao_none && vao < vao_count && buffers.SetElementArray) {
		buffers.SetElementArray(s_vaoElementBuf[vao]);
	}
}

void R_GenVertexArray(r_vao_id vao)
{
	if (vao > vao_none && vao < vao_count) {
		s_vaos[vao] = true;
	}
}

qbool R_VertexArrayCreated(r_vao_id vao)
{
	if (vao <= vao_none || vao >= vao_count) {
		return false;
	}
	return s_vaos[vao];
}

qbool R_VAOBound(void)
{
	return s_boundVao != vao_none;
}

void R_BindVertexArrayElementBuffer(r_buffer_id ref)
{
	if (s_boundVao > vao_none && s_boundVao < vao_count) {
		s_vaoElementBuf[s_boundVao] = ref;
	}
}
