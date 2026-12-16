/*
 * mtl_main.m - Darwin Metal renderer API table and entry-point wiring for q1mtl (RENDERER_OPTION_METAL).
 * License: GPL-2.0-or-later
 */

#include "mtl_local.h"

q1m_counters_t g_q1m_counters;
char           g_q1m_renderer_name[128] = "q1mtl (Metal)";

static uint64_t s_max_frames = 0;
static qbool    s_exec_frame1_done = false;
static uint64_t s_restart_target = 0;
static uint64_t s_restart_done = 0;
static uint64_t s_restart_frame_phase = 0;

void MTL_Present(void)
{
	@autoreleasepool {
		if (g_q1m) {
			if (!q1m_device_submit_frame(g_q1m)) {
				return;
			}
			q1m_present_frame(g_q1m);
		}
		else {
			glConfig.tripleBufferIndex = (glConfig.tripleBufferIndex + 1) % 3;
		}
		g_q1m_counters.frames++;
		if (!s_exec_frame1_done && g_q1m_counters.frames == 1) {
			const char *exec_cmd = getenv("Q1M_EXEC_ON_FRAME1");
			const char *restart_env = getenv("Q1M_RESTART_COUNT");
			s_exec_frame1_done = true;
			if (restart_env && restart_env[0]) {
				s_restart_target = (uint64_t)strtoull(restart_env, NULL, 10);
			}
			if (exec_cmd && exec_cmd[0]) {
				Cbuf_AddText(exec_cmd);
				Cbuf_AddText("\n");
			}
		}
		if (s_restart_target > 0) {
			s_restart_frame_phase++;
			if (s_restart_frame_phase >= 2) {
				s_restart_frame_phase = 0;
				if (s_restart_done < s_restart_target) {
					s_restart_done++;
					Cbuf_AddText("vid_restart\n");
				}
				else {
					s_restart_target = 0;
					Cbuf_AddText("quit\n");
				}
			}
		}
		if (s_max_frames > 0 && g_q1m_counters.frames == s_max_frames) {
			Cbuf_AddText("quit\n");
		}
	}
}

int MTL_SetSwapInterval(int interval)
{
	q1m_present_set_swap_interval(g_q1m, interval);
	return 0;
}

void MTL_Shutdown(r_shutdown_mode_t mode)
{
	if (mode == r_shutdown_restart) {
		g_q1m_counters.restarts++;
	}
	q1m_device_shutdown(mode);
}

void MTL_Viewport(int x, int y, int width, int height)
{
	R_Viewport(x, y, width, height);
}

void MTL_InvalidateViewport(void)
{
	q1m_state_reset_encoder_cache(g_q1m);
}

void MTL_ApplyRenderingState(r_state_id state)
{
	R_ApplyRenderingState(state);
}

void MTL_PrepareAliasModel(model_t *model, aliashdr_t *hdr)
{
	GL_PrepareAliasModel(model, hdr);
}

void MTL_DrawSky(void)
{
}

/* Modern-parity no-op stubs: legacy shadow and separate powerup-shell hooks are unused (shells render in alias.metal). */
void MTL_DrawAliasModelShadow(entity_t *ent)
{
	(void)ent;
}

void MTL_DrawAliasModelPowerupShell(entity_t *ent)
{
	(void)ent;
}

void MTL_DrawAlias3ModelPowerupShell(entity_t *ent)
{
	(void)ent;
}

void MTL_DrawDisc(void)
{
}

void MTL_ClearRenderingSurface(qbool clear_color)
{
	q1m_device_clear_surface(g_q1m, clear_color);
	g_q1m_counters.clears++;
}

void MTL_EnsureFinished(void)
{
	q1m_device_ensure_finished(g_q1m);
}

void MTL_DeleteVAOs(void)
{
	R_InitialiseVAOState();
}

void MTL_GenVertexArray(r_vao_id vao, const char *name)
{
	(void)name;
	R_GenVertexArray(vao);
}

void MTL_BindVertexArray(r_vao_id vao)
{
	R_BindVertexArray(vao);
}

void MTL_BindVertexArrayElementBuffer(r_vao_id vao, r_buffer_id ref)
{
	R_BindVertexArray(vao);
	R_BindVertexArrayElementBuffer(ref);
}

qbool MTL_VertexArrayCreated(r_vao_id vao)
{
	return R_VertexArrayCreated(vao);
}

void MTL_Draw3DSpritesInline(void)
{
}

#define RENDERER_METHOD(returntype, name, ...) \
{ \
	extern returntype MTL_ ## name(__VA_ARGS__); \
	renderer.name = MTL_ ## name; \
}

void MTL_Initialise(void)
{
#include "r_renderer_structure.h"

	renderer.vaos_supported = true;
	R_SetNonPowerOfTwoSupport(true);
	MTL_InitialiseBufferHandling(&buffers);
	R_InitialiseVAOState();
	MTL_TextureInitialiseState();
	q1m_lightmaps_register_cvars();

	glConfig.vendor_string = (const unsigned char *)"q1mtl";
	glConfig.renderer_string = (const unsigned char *)g_q1m_renderer_name;
	glConfig.version_string = (const unsigned char *)"Metal 3.1";
	glConfig.glsl_version = (const unsigned char *)"MSL 3.1";
	glConfig.colorBits = 32;
	glConfig.depthBits = 32;
	glConfig.stencilBits = 8;
	glConfig.gl_max_size_default = 16384;
	glConfig.max_3d_texture_size = 2048;
	glConfig.max_texture_depth = 2048;
	glConfig.texture_units = 32;
	glConfig.max_multisampling_level = 4;
	glConfig.uniformBufferOffsetAlignment = 256;
	glConfig.shaderStorageBufferOffsetAlignment = 256;
	glConfig.supported_features =
		R_SUPPORT_MODERN_OPENGL_REQUIREMENTS |
		R_SUPPORT_BGRA_LIGHTMAPS |
		R_SUPPORT_CUBE_MAPS |
		R_SUPPORT_SEAMLESS_CUBEMAPS |
		R_SUPPORT_FRAMEBUFFERS_BLIT |
		R_SUPPORT_FRAMEBUFFERS_SRGB |
		R_SUPPORT_DEPTH32F |
		R_SUPPORT_FRAMEBUFFER_MS;
	glConfig.broken_features = 0;

	q1m_device_init();

	{
		const char *max_env = getenv("Q1M_MAX_FRAMES");
		s_max_frames = (max_env && max_env[0]) ? (uint64_t)strtoull(max_env, NULL, 10) : 0;
	}
}
