/*
 * mtl_draw.m - Metal 2D HUD renderer (images, rectangles, circles, wide-line quads, polygons) and frame constants.
 * License: GPL-2.0-or-later
 */

#include "mtl_local.h"
#include "r_brushmodel_sky.h"
#include "r_lighting.h"

extern void Atlas_SolidTextureCoordinates(texture_ref *ref, float *s, float *t);
extern float overall_alpha;
extern float cachedMatrix[16];
extern cvar_t r_smoothtext, r_smoothcrosshair, r_smoothimages, r_smoothalphahack;
extern cvar_t gl_alphafont, gl_max_size;
extern cvar_t r_telecolor, r_lavacolor, r_slimecolor, r_watercolor, r_fastturb, r_skycolor;
extern cvar_t gl_textureless, gl_hwblend, gl_colorlights;
extern cvar_t vid_framebuffer, vid_software_palette;
extern cvar_t gl_powerupshells_base1level, gl_powerupshells_base2level;
extern cvar_t gl_powerupshells_effect1level, gl_powerupshells_effect2level;

_Static_assert(sizeof(glm_image_t) == sizeof(Q1M_HudImageVert), "glm_image_t / Q1M_HudImageVert size mismatch");

#define Q1M_HUD_SMOOTHTEXT       1
#define Q1M_HUD_SMOOTHCROSSHAIR  2
#define Q1M_HUD_SMOOTHIMAGES     4
#define Q1M_HUD_ALPHAHACK        8
#define Q1M_HUD_SMOOTHEVERYTHING (Q1M_HUD_SMOOTHTEXT | Q1M_HUD_SMOOTHCROSSHAIR | Q1M_HUD_SMOOTHIMAGES)

static Q1M_FrameConstants s_frameConstants;
static int                s_hudProgramFlags = Q1M_HUD_SMOOTHEVERYTHING;

static void q1m_pass_color4f(q1m_float4 *dst, const cvar_t *cv)
{
	dst->x = (float)cv->color[0] / 255.0f;
	dst->y = (float)cv->color[1] / 255.0f;
	dst->z = (float)cv->color[2] / 255.0f;
	dst->w = 1.0f;
}

void q1m_draw_init(Q1MRuntime *m)
{
	(void)m;
	memset(&s_frameConstants, 0, sizeof(s_frameConstants));
	s_frameConstants.gamma = 1.0f;
	s_frameConstants.contrast = 1.0f;
	s_frameConstants.v_blend.w = 1.0f;
	s_frameConstants.lightScale = 1.5f;
	s_hudProgramFlags = Q1M_HUD_SMOOTHEVERYTHING;
}

void q1m_draw_shutdown(Q1MRuntime *m)
{
	(void)m;
}

void q1m_draw_get_frame_constants(Q1M_FrameConstants *out)
{
	if (out) {
		*out = s_frameConstants;
	}
}

void MTL_PreRenderView(void)
{
	int i, active_lights = 0;
	float blend_alpha;
	float windDir[3];
	float windPhase = 0.0f;

	s_frameConstants.time = (float)cl.time;
	s_frameConstants.gamma = bound(0.3f, v_gamma.value, 3.0f);
	s_frameConstants.contrast = bound(1.0f, v_contrast.value, 3.0f);
	s_frameConstants.r_alphatestfont = gl_alphafont.integer ? 0 : 1;

	blend_alpha = (!vid_hwgamma_enabled || !gl_hwblend.value || cl.teamfortress) ? 0.0f : v_blend[3];
	s_frameConstants.v_blend.x = v_blend[0] * blend_alpha;
	s_frameConstants.v_blend.y = v_blend[1] * blend_alpha;
	s_frameConstants.v_blend.z = v_blend[2] * blend_alpha;
	s_frameConstants.v_blend.w = 1.0f - blend_alpha;

	for (i = 0; i < MAX_DLIGHTS && active_lights < Q1M_MAX_DLIGHTS; i++) {
		if (cl_dlight_active[i / 32] & (1u << (i % 32))) {
			dlight_t *light = &cl_dlights[i];
			q1m_float4 *pos = &s_frameConstants.lightPositions[active_lights];
			q1m_float4 *col = &s_frameConstants.lightColors[active_lights];

			pos->x = light->origin[0];
			pos->y = light->origin[1];
			pos->z = light->origin[2];
			pos->w = light->radius;
			if (gl_colorlights.integer) {
				if (light->type == lt_custom) {
					col->x = (float)light->color[0] / 255.0f;
					col->y = (float)light->color[1] / 255.0f;
					col->z = (float)light->color[2] / 255.0f;
				}
				else {
					col->x = (float)dlightcolor[light->type][0] / 255.0f;
					col->y = (float)dlightcolor[light->type][1] / 255.0f;
					col->z = (float)dlightcolor[light->type][2] / 255.0f;
				}
			}
			else {
				col->x = col->y = col->z = 0.5f;
			}
			col->w = light->minlight;
			active_lights++;
		}
	}
	s_frameConstants.lightsActive = active_lights;
	s_frameConstants.lightScale = ((lightmode == 2 ? 1.5f : 2.0f) * bound(0.5f, gl_modulate.value, 3.0f));

	s_frameConstants.r_textureless = (gl_textureless.integer || gl_max_size.integer == 1) ? 1 : 0;
	s_frameConstants.skySpeedscale = r_refdef2.time * 8.0f;
	s_frameConstants.skySpeedscale -= (float)((int)s_frameConstants.skySpeedscale & ~127);
	s_frameConstants.skySpeedscale /= 128.0f;
	s_frameConstants.skySpeedscale2 = r_refdef2.time * 16.0f;
	s_frameConstants.skySpeedscale2 -= (float)((int)s_frameConstants.skySpeedscale2 & ~127);
	s_frameConstants.skySpeedscale2 /= 128.0f;

	s_frameConstants.r_drawflat = r_drawflat.integer;
	q1m_pass_color4f(&s_frameConstants.r_wallcolor, &r_wallcolor);
	q1m_pass_color4f(&s_frameConstants.r_floorcolor, &r_floorcolor);

	s_frameConstants.r_fastturb = r_fastturb.integer;
	q1m_pass_color4f(&s_frameConstants.r_telecolor, &r_telecolor);
	q1m_pass_color4f(&s_frameConstants.r_lavacolor, &r_lavacolor);
	q1m_pass_color4f(&s_frameConstants.r_slimecolor, &r_slimecolor);
	q1m_pass_color4f(&s_frameConstants.r_watercolor, &r_watercolor);
	q1m_pass_color4f(&s_frameConstants.r_skycolor, &r_skycolor);

	s_frameConstants.shellSize_unused = 0.5f;
	s_frameConstants.shell_base_level1 = gl_powerupshells_base1level.value;
	s_frameConstants.shell_base_level2 = gl_powerupshells_base2level.value;
	s_frameConstants.shell_effect_level1 = gl_powerupshells_effect1level.value;
	s_frameConstants.shell_effect_level2 = gl_powerupshells_effect2level.value;
	s_frameConstants.shell_alpha = bound(0.0f, gl_powerupshells.value, 1.0f);

	{
		Q1MRuntime *m = g_q1m;
		int rw, rh;

		if (vid_framebuffer.integer != 0) {
			rw = VID_ScaledWidth3D();
			rh = VID_ScaledHeight3D();
		}
		else if (m && m->renderWidth > 0 && m->renderHeight > 0) {
			rw = (int)m->renderWidth;
			rh = (int)m->renderHeight;
		}
		else {
			rw = glConfig.vidWidth;
			rh = glConfig.vidHeight;
		}
		if (rw <= 0) {
			rw = glConfig.vidWidth > 0 ? glConfig.vidWidth : 640;
		}
		if (rh <= 0) {
			rh = glConfig.vidHeight > 0 ? glConfig.vidHeight : 480;
		}
		s_frameConstants.r_width = rw;
		s_frameConstants.r_height = rh;
		s_frameConstants.r_inv_width = 1.0f / (float)rw;
		s_frameConstants.r_inv_height = 1.0f / (float)rh;
	}
	s_frameConstants.r_zFar = R_FarPlaneZ();
	s_frameConstants.r_zNear = R_NearPlaneZ();

	s_frameConstants.fogColor.x = r_refdef2.fog_color[0];
	s_frameConstants.fogColor.y = r_refdef2.fog_color[1];
	s_frameConstants.fogColor.z = r_refdef2.fog_color[2];
	s_frameConstants.fogMinZ = r_refdef2.fog_linear_start;
	s_frameConstants.fogMaxZ = r_refdef2.fog_linear_end;
	s_frameConstants.skyFogMix = r_refdef2.fog_sky;
	s_frameConstants.fogDensity = r_refdef2.fog_density;

	windDir[0] = windDir[1] = windDir[2] = 0.0f;
	Skywind_GetDirectionAndPhase(windDir, &windPhase);
	s_frameConstants.skyWind.x = windDir[0];
	s_frameConstants.skyWind.y = windDir[1];
	s_frameConstants.skyWind.z = windDir[2];
	s_frameConstants.skyWind.w = windPhase;
}

void MTL_SetupGL(void)
{
	memcpy(s_frameConstants.modelViewMatrix.m, R_ModelviewMatrix(), sizeof(s_frameConstants.modelViewMatrix.m));
	memcpy(s_frameConstants.projectionMatrix.m, R_ProjectionMatrix(), sizeof(s_frameConstants.projectionMatrix.m));
	if (!glConfig.reversed_depth) {
		float *p = s_frameConstants.projectionMatrix.m;
		for (int c = 0; c < 4; c++) {
			p[c * 4 + 2] = 0.5f * p[c * 4 + 2] + 0.5f * p[c * 4 + 3];
		}
	}
	s_frameConstants.cameraPosition.x = r_refdef.vieworg[0];
	s_frameConstants.cameraPosition.y = r_refdef.vieworg[1];
	s_frameConstants.cameraPosition.z = r_refdef.vieworg[2];
	s_frameConstants.camAngles.x = (float)DEG2RAD(r_refdef.viewangles[PITCH]);
	s_frameConstants.camAngles.y = (float)DEG2RAD(r_refdef.viewangles[YAW]);
	s_frameConstants.camAngles.z = (float)DEG2RAD(r_refdef.viewangles[ROLL]);
}

void q1m_draw_upload_frame_constants(void)
{
	s_frameConstants.r_alphatestfont = gl_alphafont.integer ? 0 : 1;

	if (!R_BufferReferenceIsValid(r_buffer_frame_constants)) {
		buffers.Create(r_buffer_frame_constants, buffertype_uniform, "frameConstants",
			(int)sizeof(s_frameConstants), &s_frameConstants, bufferusage_once_per_frame);
		return;
	}
	buffers.Update(r_buffer_frame_constants, (int)sizeof(s_frameConstants), &s_frameConstants);
}

void MTL_PolyBlend(float blend[4])
{
	@autoreleasepool {
		Q1MRuntime *m = g_q1m;
		qbool fullView = (r_refdef.vrect.x == 0 && r_refdef.vrect.y == 0 &&
		                  r_refdef.vrect.width >= vid.width && r_refdef.vrect.height >= vid.height);

		if (m && fullView && !cl.teamfortress && (gl_hwblend.integer || vid_software_palette.integer)) {
			q1m_post_record_polyblend(m, blend);
			return;
		}

		color_t blend_color = RGBA_TO_COLOR(
			bound(0.0f, blend[0], 1.0f) * 255.0f,
			bound(0.0f, blend[1], 1.0f) * 255.0f,
			bound(0.0f, blend[2], 1.0f) * 255.0f,
			bound(0.0f, blend[3], 1.0f) * 255.0f
		);

		R_ApplyRenderingState(r_state_poly_blend);
		Draw_AlphaRectangleRGB(r_refdef.vrect.x, r_refdef.vrect.y, r_refdef.vrect.width, r_refdef.vrect.height, 0.0f, true, blend_color);
	}
}

static void q1m_set_quad_coords(glm_image_t *targ, float x1, float y1, float x2, float y2,
                                float s, float s_width, float t, float t_height, int flags)
{
	float v1[4] = { x1, y1, 0.0f, 1.0f };
	float v2[4] = { x2, y2, 0.0f, 1.0f };

	R_MultiplyVector(cachedMatrix, v1, v1);
	R_MultiplyVector(cachedMatrix, v2, v2);

	targ[0].pos[0] = v1[0]; targ[0].tex[0] = s;
	targ[1].pos[0] = v1[0]; targ[1].tex[0] = s;
	targ[2].pos[0] = v2[0]; targ[2].tex[0] = s + s_width;
	targ[3].pos[0] = v2[0]; targ[3].tex[0] = s + s_width;

	targ[0].pos[1] = v1[1]; targ[0].tex[1] = t;
	targ[1].pos[1] = v2[1]; targ[1].tex[1] = t + t_height;
	targ[2].pos[1] = v1[1]; targ[2].tex[1] = t;
	targ[3].pos[1] = v2[1]; targ[3].tex[1] = t + t_height;

	targ[0].tex[2] = targ[1].tex[2] = targ[2].tex[2] = targ[3].tex[2] = 0.0f;
	targ[0].tex[3] = targ[1].tex[3] = targ[2].tex[3] = targ[3].tex[3] = 0.0f;
	targ[0].flags = targ[1].flags = targ[2].flags = targ[3].flags = flags;
}

void MTL_DrawRectangle(float x, float y, float width, float height, byte *color)
{
	texture_ref solid_texture;
	float s, t, alpha;
	glm_image_t *img;

	if (!color || imageData.imageCount >= MAX_MULTI_IMAGE_BATCH) {
		return;
	}

	Atlas_SolidTextureCoordinates(&solid_texture, &s, &t);
	if (!R_LogCustomImageTypeWithTexture(imagetype_image, imageData.imageCount, solid_texture)) {
		return;
	}

	img = &imageData.images[imageData.imageCount * 4];
	alpha = ((float)color[3] * overall_alpha) / 255.0f;

	img[0].colour[0] = img[1].colour[0] = img[2].colour[0] = img[3].colour[0] = (byte)((float)color[0] * alpha);
	img[0].colour[1] = img[1].colour[1] = img[2].colour[1] = img[3].colour[1] = (byte)((float)color[1] * alpha);
	img[0].colour[2] = img[1].colour[2] = img[2].colour[2] = img[3].colour[2] = (byte)((float)color[2] * alpha);
	img[0].colour[3] = img[1].colour[3] = img[2].colour[3] = img[3].colour[3] = (byte)((float)color[3] * overall_alpha);

	q1m_set_quad_coords(img, x, y, x + width, y + height, s, 0.0f, t, 0.0f, Q1M_IMAGEPROG_FLAGS_TEXTURE);
	imageData.imageCount++;
}

void MTL_DrawImage(float x, float y, float width, float height, float tex_s, float tex_t, float tex_width, float tex_height, byte *color, int flags)
{
	float alpha;
	glm_image_t *img;

	if (!color || imageData.imageCount >= MAX_MULTI_IMAGE_BATCH) {
		return;
	}

	img = &imageData.images[imageData.imageCount * 4];
	alpha = ((float)color[3] * overall_alpha) / 255.0f;

	img[0].colour[0] = img[1].colour[0] = img[2].colour[0] = img[3].colour[0] = (byte)((float)color[0] * alpha);
	img[0].colour[1] = img[1].colour[1] = img[2].colour[1] = img[3].colour[1] = (byte)((float)color[1] * alpha);
	img[0].colour[2] = img[1].colour[2] = img[2].colour[2] = img[3].colour[2] = (byte)((float)color[2] * alpha);
	img[0].colour[3] = img[1].colour[3] = img[2].colour[3] = img[3].colour[3] = (byte)((float)color[3] * overall_alpha);

	q1m_set_quad_coords(img, x, y, x + width, y + height, tex_s, tex_width, tex_t, tex_height, flags);
	imageData.imageCount++;
}

void MTL_AdjustImages(int first, int last, float x_offset)
{
	int i;

	if (first < 0) {
		first = 0;
	}
	if (last > imageData.imageCount) {
		last = imageData.imageCount;
	}
	for (i = first; i < last; i++) {
		imageData.images[i * 4 + 0].pos[0] += x_offset;
		imageData.images[i * 4 + 1].pos[0] += x_offset;
		imageData.images[i * 4 + 2].pos[0] += x_offset;
		imageData.images[i * 4 + 3].pos[0] += x_offset;
	}
}

void MTL_HudPrepareImages(void)
{
	@autoreleasepool {
		s_hudProgramFlags =
			(r_smoothtext.integer ? Q1M_HUD_SMOOTHTEXT : 0) |
			(r_smoothcrosshair.integer ? Q1M_HUD_SMOOTHCROSSHAIR : 0) |
			(r_smoothimages.integer ? Q1M_HUD_SMOOTHIMAGES : 0) |
			(r_smoothalphahack.integer ? Q1M_HUD_ALPHAHACK : 0);

		if (!R_BufferReferenceIsValid(r_buffer_hud_image_vertex_data)) {
			buffers.Create(r_buffer_hud_image_vertex_data, buffertype_vertex, "image-vbo",
				(int)sizeof(imageData.images), imageData.images, bufferusage_once_per_frame);
		}

		if (!R_VertexArrayCreated(vao_hud_images)) {
			R_GenVertexArray(vao_hud_images);
			if (!R_BufferReferenceIsValid(r_buffer_hud_image_index_data)) {
				uint32_t i;
				int indexLen = (int)(MAX_MULTI_IMAGE_BATCH * 5u * sizeof(uint32_t));
				uint32_t *indexData = (uint32_t *)Q_malloc((size_t)indexLen);

				for (i = 0; i < MAX_MULTI_IMAGE_BATCH; i++) {
					indexData[i * 5u + 0u] = i * 4u + 0u;
					indexData[i * 5u + 1u] = i * 4u + 1u;
					indexData[i * 5u + 2u] = i * 4u + 2u;
					indexData[i * 5u + 3u] = i * 4u + 3u;
					indexData[i * 5u + 4u] = 0xFFFFFFFFu;
				}
				buffers.Create(r_buffer_hud_image_index_data, buffertype_index, "image-indexes",
					indexLen, indexData, bufferusage_reuse_many_frames);
				Q_free(indexData);
			}
			buffers.Bind(r_buffer_hud_image_index_data);
			R_BindVertexArray(vao_none);
		}

		if (imageData.imageCount > 0) {
			buffers.Update(r_buffer_hud_image_vertex_data,
				(int)(sizeof(imageData.images[0]) * (size_t)imageData.imageCount * 4u),
				imageData.images);
		}
		q1m_draw_upload_frame_constants();
	}
}

static id<MTLRenderPipelineState> q1m_hud_image_pso(Q1MRuntime *m, r_state_id stateId)
{
	const rendering_state_t *st = q1m_state_get(stateId);
	int smoothFlags = s_hudProgramFlags & Q1M_HUD_SMOOTHEVERYTHING;
	q1m_pso_key_t key;

	memset(&key, 0, sizeof(key));
	key.program = (uint8_t)Q1M_PROG_HUD_IMAGE;
	q1m_fb_fill_pso_target(m, &key);
	key.color1Format = (uint32_t)MTLPixelFormatInvalid;
	key.fcMixedSampling = (smoothFlags != 0 && smoothFlags != Q1M_HUD_SMOOTHEVERYTHING) ? 1u : 0u;
	key.fcPremultHack = (s_hudProgramFlags & Q1M_HUD_ALPHAHACK) ? 1u : 0u;
	q1m_state_fill_pso_key(st, &key);
	return q1m_pipeline_get_pso(m, &key);
}

static void q1m_bind_hud_image_resources(Q1MRuntime *m, id<MTLRenderCommandEncoder> enc, texture_ref texture)
{
	int smoothFlags = s_hudProgramFlags & Q1M_HUD_SMOOTHEVERYTHING;
	BOOL allNearest = (smoothFlags == 0) ? YES : NO;
	id<MTLBuffer> fcBuf = q1m_buffer_mtl(r_buffer_frame_constants);
	id<MTLTexture> tex = q1m_texture_get_mtl(texture);
	id<MTLSamplerState> defaultSamp = q1m_texture_get_sampler(m, texture, allNearest);
	id<MTLSamplerState> nearestSamp = q1m_texture_get_sampler(m, texture, YES);

	if (fcBuf) {
		[enc setVertexBuffer:fcBuf
		              offset:q1m_buffer_slot_offset(r_buffer_frame_constants)
		             atIndex:Q1M_BUF_FRAME_CONSTANTS];
	}
	if (tex) {
		[enc setFragmentTexture:tex atIndex:Q1M_TEX_HUD_IMAGE];
	}
	if (defaultSamp) {
		[enc setFragmentSamplerState:defaultSamp atIndex:Q1M_SAMP_DEFAULT];
	}
	if (nearestSamp) {
		[enc setFragmentSamplerState:nearestSamp atIndex:Q1M_SAMP_NEAREST];
	}
}

void MTL_HudDrawImages(texture_ref texture, int start, int end)
{
	@autoreleasepool {
		Q1MRuntime *m = g_q1m;
		id<MTLRenderCommandEncoder> enc;
		id<MTLRenderPipelineState> pso;
		id<MTLBuffer> vtxBuf;
		id<MTLBuffer> idxBuf;

		if (!m || start < 0 || end < start || end >= MAX_MULTI_IMAGE_BATCH) {
			return;
		}

		vtxBuf = q1m_buffer_mtl(r_buffer_hud_image_vertex_data);
		idxBuf = q1m_buffer_mtl(r_buffer_hud_image_index_data);
		if (!vtxBuf || !idxBuf) {
			return;
		}

		R_ApplyRenderingState(r_state_hud_images_glm);
		renderer.TextureUnitBind(0, texture);
		pso = q1m_hud_image_pso(m, r_state_hud_images_glm);
		if (!pso) {
			return;
		}

		enc = q1m_device_ensure_render_pass(m);
		if (!enc) {
			return;
		}

		[enc setRenderPipelineState:pso];
		q1m_state_apply_to_encoder(m, enc, q1m_state_get(r_state_hud_images_glm));
		[enc setVertexBuffer:vtxBuf
		              offset:q1m_buffer_slot_offset(r_buffer_hud_image_vertex_data)
		             atIndex:Q1M_BUF_VERTEX];
		q1m_bind_hud_image_resources(m, enc, texture);

		[enc drawIndexedPrimitives:MTLPrimitiveTypeTriangleStrip
		                indexCount:(NSUInteger)((end - start + 1) * 5)
		                 indexType:MTLIndexTypeUInt32
		               indexBuffer:idxBuf
		         indexBufferOffset:(NSUInteger)start * 5u * sizeof(uint32_t)];

		g_q1m_counters.hud_draws++;
		g_q1m_counters.draws++;
		m->drawCalls++;
		m->statsDraws++;
	}
}

static void q1m_expand_segment_ndc(float x0, float y0, float x1, float y1,
                                   float thickness, float vw, float vh,
                                   float outCorners[4][2])
{
	float halfW = (thickness > 0.0f ? thickness : 1.0f) * 0.5f;
	float px0 = (x0 * 0.5f + 0.5f) * vw;
	float py0 = (y0 * 0.5f + 0.5f) * vh;
	float px1 = (x1 * 0.5f + 0.5f) * vw;
	float py1 = (y1 * 0.5f + 0.5f) * vh;
	float dx = px1 - px0;
	float dy = py1 - py0;
	float len = sqrtf(dx * dx + dy * dy);
	float nx, ny, ndx, ndy;

	if (len < 1e-4f) {
		nx = halfW;
		ny = 0.0f;
	}
	else {
		nx = (-dy / len) * halfW;
		ny = (dx / len) * halfW;
	}
	ndx = nx * (2.0f / vw);
	ndy = ny * (2.0f / vh);

	outCorners[0][0] = x0 - ndx; outCorners[0][1] = y0 - ndy;
	outCorners[1][0] = x0 + ndx; outCorners[1][1] = y0 + ndy;
	outCorners[2][0] = x1 - ndx; outCorners[2][1] = y1 - ndy;
	outCorners[3][0] = x1 + ndx; outCorners[3][1] = y1 + ndy;
}

void MTL_HudDrawLines(texture_ref texture, int start, int end)
{
	@autoreleasepool {
		Q1MRuntime *m = g_q1m;
		id<MTLRenderCommandEncoder> enc;
		id<MTLRenderPipelineState> pso;
		id<MTLBuffer> quadBuf = nil;
		NSUInteger quadOff = 0;
		Q1M_HudImageVert *verts;
		int count, i, vp[4];
		float vw, vh;

		if (!m || start < 0 || end < start || end >= lineData.lineCount) {
			return;
		}
		count = end - start + 1;
		if (count <= 0) {
			return;
		}

		R_ApplyRenderingState(r_state_hud_images_glm);
		renderer.TextureUnitBind(0, texture);
		pso = q1m_hud_image_pso(m, r_state_hud_images_glm);
		if (!pso) {
			return;
		}

		q1m_state_get_viewport(vp);
		vw = (vp[2] > 0) ? (float)vp[2] : (float)(m->activeRTWidth > 0 ? m->activeRTWidth : 640u);
		vh = (vp[3] > 0) ? (float)vp[3] : (float)(m->activeRTHeight > 0 ? m->activeRTHeight : 480u);

		verts = (Q1M_HudImageVert *)q1m_alloc_transient_vtx(
			m, (size_t)count * 6u * sizeof(Q1M_HudImageVert), &quadBuf, &quadOff);
		if (!verts || !quadBuf) {
			return;
		}

		for (i = 0; i < count; i++) {
			int li = start + i;
			int imgIdx = lineData.imageIndex[li];
			if (imgIdx < 0 || imgIdx + 1 >= MAX_MULTI_IMAGE_BATCH * 4) {
				memset(&verts[i * 6], 0, 6u * sizeof(Q1M_HudImageVert));
				continue;
			}
			const glm_image_t *a = &imageData.images[imgIdx];
			const glm_image_t *b = &imageData.images[imgIdx + 1];
			float corners[4][2];
			q1m_uchar4 ca = {
				a->colour[0],
				a->colour[1],
				a->colour[2],
				a->colour[3]
			};
			q1m_uchar4 cb = {
				b->colour[0],
				b->colour[1],
				b->colour[2],
				b->colour[3]
			};
			Q1M_HudImageVert v0, v1, v2, v3;

			q1m_expand_segment_ndc(a->pos[0], a->pos[1], b->pos[0], b->pos[1],
				lineData.line_thickness[li], vw, vh, corners);

			memset(&v0, 0, sizeof(v0));
			v0.pos.x = corners[0][0]; v0.pos.y = corners[0][1];
			v0.tex[0] = a->tex[0]; v0.tex[1] = a->tex[1];
			v0.colour = ca;
			v0.flags = Q1M_IMAGEPROG_FLAGS_TEXTURE;

			v1 = v0;
			v1.pos.x = corners[1][0]; v1.pos.y = corners[1][1];

			v2 = v0;
			v2.pos.x = corners[2][0]; v2.pos.y = corners[2][1];
			v2.tex[0] = b->tex[0]; v2.tex[1] = b->tex[1];
			v2.colour = cb;

			v3 = v2;
			v3.pos.x = corners[3][0]; v3.pos.y = corners[3][1];

			verts[i * 6 + 0] = v0;
			verts[i * 6 + 1] = v1;
			verts[i * 6 + 2] = v2;
			verts[i * 6 + 3] = v2;
			verts[i * 6 + 4] = v1;
			verts[i * 6 + 5] = v3;
		}

		enc = q1m_device_ensure_render_pass(m);
		if (!enc) {
			return;
		}

		[enc setRenderPipelineState:pso];
		q1m_state_apply_to_encoder(m, enc, q1m_state_get(r_state_hud_images_glm));
		[enc setVertexBuffer:quadBuf offset:quadOff atIndex:Q1M_BUF_VERTEX];
		q1m_bind_hud_image_resources(m, enc, texture);
		[enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:(NSUInteger)(count * 6)];

		g_q1m_counters.hud_draws++;
		g_q1m_counters.draws++;
		m->drawCalls++;
		m->statsDraws++;
	}
}

void MTL_HudDrawPolygons(texture_ref texture, int start, int end)
{
	@autoreleasepool {
		Q1MRuntime *m = g_q1m;
		id<MTLRenderCommandEncoder> enc;
		id<MTLRenderPipelineState> pso;
		int i;

		if (!m || start < 0 || end < start || end >= polygonData.polygonCount) {
			return;
		}

		R_ApplyRenderingState(r_state_hud_polygons_glm);
		renderer.TextureUnitBind(0, texture);
		pso = q1m_hud_image_pso(m, r_state_hud_polygons_glm);
		if (!pso) {
			return;
		}

		enc = q1m_device_ensure_render_pass(m);
		if (!enc) {
			return;
		}

		[enc setRenderPipelineState:pso];
		q1m_state_apply_to_encoder(m, enc, q1m_state_get(r_state_hud_polygons_glm));
		q1m_bind_hud_image_resources(m, enc, texture);

		for (i = start; i <= end; i++) {
			int base = polygonData.polygonImageIndexes[i];
			int nverts = polygonData.polygonVerts[i];
			id<MTLBuffer> polyBuf = nil;
			NSUInteger polyOff = 0;
			Q1M_HudImageVert *dst;

			if (nverts < 3 || base < 0 || base + nverts > MAX_MULTI_IMAGE_BATCH * 4) {
				continue;
			}
			dst = (Q1M_HudImageVert *)q1m_alloc_transient_vtx(
				m, (size_t)nverts * sizeof(Q1M_HudImageVert), &polyBuf, &polyOff);
			if (!dst || !polyBuf) {
				continue;
			}
			for (int v = 0; v < nverts; v++) {
				const glm_image_t *src = &imageData.images[base + v];
				memset(&dst[v], 0, sizeof(dst[v]));
				dst[v].pos.x = src->pos[0];
				dst[v].pos.y = src->pos[1];
				dst[v].tex[0] = src->tex[0];
				dst[v].tex[1] = src->tex[1];
				dst[v].colour.r = src->colour[0];
				dst[v].colour.g = src->colour[1];
				dst[v].colour.b = src->colour[2];
				dst[v].colour.a = src->colour[3];
				dst[v].flags = Q1M_IMAGEPROG_FLAGS_TEXTURE;
			}
			[enc setVertexBuffer:polyBuf offset:polyOff atIndex:Q1M_BUF_VERTEX];
			[enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:(NSUInteger)nverts];
			g_q1m_counters.hud_draws++;
			g_q1m_counters.draws++;
			m->drawCalls++;
			m->statsDraws++;
		}
	}
}

void MTL_HudPrepareCircles(void)
{
	@autoreleasepool {
		if (!R_BufferReferenceIsValid(r_buffer_hud_circle_vertex_data)) {
			buffers.Create(r_buffer_hud_circle_vertex_data, buffertype_vertex, "circle-vbo",
				(int)sizeof(circleData.drawCirclePointData), circleData.drawCirclePointData, bufferusage_once_per_frame);
		}
		else if (circleData.circleCount > 0) {
			buffers.Update(r_buffer_hud_circle_vertex_data,
				(int)((size_t)circleData.circleCount * FLOATS_PER_CIRCLE * sizeof(circleData.drawCirclePointData[0])),
				circleData.drawCirclePointData);
		}

		if (!R_VertexArrayCreated(vao_hud_circles)) {
			R_GenVertexArray(vao_hud_circles);
		}
	}
}

void MTL_HudDrawCircles(texture_ref texture, int start, int end)
{
	@autoreleasepool {
		Q1MRuntime *m = g_q1m;
		id<MTLRenderCommandEncoder> enc;
		id<MTLRenderPipelineState> pso;
		id<MTLBuffer> circleBuf;
		q1m_pso_key_t key;
		int i, vp[4];
		float vw, vh;

		(void)texture;
		if (!m || circleData.circleCount <= 0) {
			return;
		}
		if (start < 0) {
			start = 0;
		}
		if (end >= circleData.circleCount) {
			end = circleData.circleCount - 1;
		}
		if (end < start) {
			return;
		}

		circleBuf = q1m_buffer_mtl(r_buffer_hud_circle_vertex_data);
		if (!circleBuf) {
			return;
		}

		R_ApplyRenderingState(r_state_hud_images_glm);
		R_BindVertexArray(vao_hud_circles);

		memset(&key, 0, sizeof(key));
		key.program = (uint8_t)Q1M_PROG_HUD_CIRCLE;
		q1m_fb_fill_pso_target(m, &key);
		key.color1Format = (uint32_t)MTLPixelFormatInvalid;
		q1m_state_fill_pso_key(q1m_state_get(r_state_hud_images_glm), &key);
		pso = q1m_pipeline_get_pso(m, &key);
		if (!pso) {
			return;
		}

		enc = q1m_device_ensure_render_pass(m);
		if (!enc) {
			return;
		}

		q1m_state_get_viewport(vp);
		vw = (vp[2] > 0) ? (float)vp[2] : (float)(m->activeRTWidth > 0 ? m->activeRTWidth : 640u);
		vh = (vp[3] > 0) ? (float)vp[3] : (float)(m->activeRTHeight > 0 ? m->activeRTHeight : 480u);

		size_t baseSlotOff = q1m_buffer_slot_offset(r_buffer_hud_circle_vertex_data);
		[enc setRenderPipelineState:pso];
		q1m_state_apply_to_encoder(m, enc, q1m_state_get(r_state_hud_images_glm));

		for (i = start; i <= end; i++) {
			int npts = circleData.drawCirclePoints[i];
			Q1M_HudCircleUniforms u;

			if (npts < 2) {
				continue;
			}
			memcpy(u.matrix.m, R_ProjectionMatrix(), sizeof(u.matrix.m));
			u.color.x = circleData.drawCircleColors[i][0];
			u.color.y = circleData.drawCircleColors[i][1];
			u.color.z = circleData.drawCircleColors[i][2];
			u.color.w = circleData.drawCircleColors[i][3];

			[enc setVertexBytes:&u length:sizeof(u) atIndex:Q1M_BUF_PUSH_CONSTANTS];
			[enc setFragmentBytes:&u length:sizeof(u) atIndex:Q1M_BUF_PUSH_CONSTANTS];

			if (circleData.drawCircleFill[i]) {
				size_t off = baseSlotOff + (size_t)i * (size_t)FLOATS_PER_CIRCLE * sizeof(float);
				[enc setVertexBuffer:circleBuf offset:off atIndex:Q1M_BUF_VERTEX];
				[enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:(NSUInteger)npts];
			}
			else {
				const float *pts = circleData.drawCirclePointData + (size_t)i * (size_t)FLOATS_PER_CIRCLE;
				id<MTLBuffer> quadBuf = nil;
				NSUInteger quadOff = 0;
				Q1M_HudCircleVert *qv = (Q1M_HudCircleVert *)q1m_alloc_transient_vtx(
					m, (size_t)npts * 6u * sizeof(Q1M_HudCircleVert), &quadBuf, &quadOff);
				if (!qv || !quadBuf) {
					continue;
				}
				float thick = circleData.drawCircleThickness[i] > 0.0f ? circleData.drawCircleThickness[i] : 1.0f;
				for (int p = 0; p < npts; p++) {
					int next = (p + 1) % npts;
					float c[4][2];
					q1m_expand_segment_ndc(pts[p * 2], pts[p * 2 + 1], pts[next * 2], pts[next * 2 + 1], thick, vw, vh, c);
					qv[p * 6 + 0].pos.x = c[0][0]; qv[p * 6 + 0].pos.y = c[0][1];
					qv[p * 6 + 1].pos.x = c[1][0]; qv[p * 6 + 1].pos.y = c[1][1];
					qv[p * 6 + 2].pos.x = c[2][0]; qv[p * 6 + 2].pos.y = c[2][1];
					qv[p * 6 + 3].pos.x = c[2][0]; qv[p * 6 + 3].pos.y = c[2][1];
					qv[p * 6 + 4].pos.x = c[1][0]; qv[p * 6 + 4].pos.y = c[1][1];
					qv[p * 6 + 5].pos.x = c[3][0]; qv[p * 6 + 5].pos.y = c[3][1];
				}
				[enc setVertexBuffer:quadBuf offset:quadOff atIndex:Q1M_BUF_VERTEX];
				[enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:(NSUInteger)(npts * 6)];
			}
			g_q1m_counters.hud_draws++;
			g_q1m_counters.draws++;
			m->drawCalls++;
			m->statsDraws++;
		}
	}
}

void MTL_HudDrawComplete(void)
{
}
