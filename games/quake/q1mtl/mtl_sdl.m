/*
 * mtl_sdl.m - SDL2 Metal view, CAMetalLayer bridge, Retina backing scale, and resize handling.
 * License: GPL-2.0-or-later
 */

#include "mtl_local.h"

typedef struct {
	SDL_Window    *window;
	SDL_MetalView  view;
	void          *raw_layer;
	qbool          offscreen;
	int            window_w;
	int            window_h;
	int            drawable_w;
	int            drawable_h;
	float          backing_scale;
} q1m_sdl_context_t;

static q1m_sdl_context_t *s_sdl_ctx = NULL;

qbool q1m_sdl_is_offscreen(void)
{
	const char *env = getenv("Q1M_OFFSCREEN");
	const char *drv = SDL_GetCurrentVideoDriver();

	if (env && env[0] && strcmp(env, "0") != 0) {
		return true;
	}
	if (drv && strcmp(drv, "dummy") == 0) {
		return true;
	}
	return false;
}

void *q1m_sdl_get_layer(void)
{
	return (s_sdl_ctx && !s_sdl_ctx->offscreen) ? s_sdl_ctx->raw_layer : NULL;
}

void q1m_sdl_get_window_points(int *w, int *h)
{
	int ww = s_sdl_ctx ? s_sdl_ctx->window_w : glConfig.vidWidth;
	int hh = s_sdl_ctx ? s_sdl_ctx->window_h : glConfig.vidHeight;

	if (s_sdl_ctx && s_sdl_ctx->window) {
		SDL_GetWindowSize(s_sdl_ctx->window, &ww, &hh);
		s_sdl_ctx->window_w = ww;
		s_sdl_ctx->window_h = hh;
	}
	if (w) {
		*w = ww > 0 ? ww : 640;
	}
	if (h) {
		*h = hh > 0 ? hh : 480;
	}
}

float q1m_sdl_get_backing_scale(void)
{
	if (s_sdl_ctx && s_sdl_ctx->backing_scale > 0.0f) {
		return s_sdl_ctx->backing_scale;
	}
	return 1.0f;
}

static void q1m_sdl_sync_sizes(q1m_sdl_context_t *ctx, SDL_Window *window)
{
	int win_w = 0, win_h = 0;
	int draw_w = 0, draw_h = 0;

	if (!window) {
		return;
	}
	SDL_GetWindowSize(window, &win_w, &win_h);
	if (!ctx->offscreen) {
		SDL_Metal_GetDrawableSize(window, &draw_w, &draw_h);
	}
	if (draw_w <= 0 || draw_h <= 0) {
		draw_w = win_w;
		draw_h = win_h;
	}

	ctx->window_w = win_w;
	ctx->window_h = win_h;
	ctx->drawable_w = draw_w;
	ctx->drawable_h = draw_h;

	if (win_h > 0 && draw_h > 0) {
		ctx->backing_scale = (float)draw_h / (float)win_h;
	}
	else if (win_w > 0 && draw_w > 0) {
		ctx->backing_scale = (float)draw_w / (float)win_w;
	}
	else {
		ctx->backing_scale = 1.0f;
	}

	if (!ctx->offscreen && ctx->raw_layer) {
		@autoreleasepool {
			id raw = (__bridge id)ctx->raw_layer;
			if ([raw isKindOfClass:[CAMetalLayer class]]) {
				CAMetalLayer *layer = (CAMetalLayer *)raw;
				if (draw_w > 0 && draw_h > 0) {
					layer.drawableSize = CGSizeMake((CGFloat)draw_w, (CGFloat)draw_h);
				}
				if (ctx->backing_scale > 0.0f) {
					layer.contentsScale = (CGFloat)ctx->backing_scale;
				}
			}
		}
	}
}

int MTL_SDL_WindowFlags(void)
{
	if (q1m_sdl_is_offscreen()) {
		return 0;
	}
	return SDL_WINDOW_METAL | SDL_WINDOW_ALLOW_HIGHDPI;
}

void *MTL_SDL_CreateContext(SDL_Window *window)
{
	q1m_sdl_context_t *ctx;

	if (!window) {
		return NULL;
	}
	ctx = (q1m_sdl_context_t *)calloc(1, sizeof(*ctx));
	if (!ctx) {
		return NULL;
	}
	ctx->window = window;
	ctx->offscreen = q1m_sdl_is_offscreen();
	ctx->backing_scale = 1.0f;

	@autoreleasepool {
		if (!ctx->offscreen) {
			ctx->view = SDL_Metal_CreateView(window);
			if (!ctx->view) {
				free(ctx);
				return NULL;
			}
			ctx->raw_layer = SDL_Metal_GetLayer(ctx->view);
			if (!ctx->raw_layer) {
				SDL_Metal_DestroyView(ctx->view);
				free(ctx);
				return NULL;
			}
		}
		q1m_sdl_sync_sizes(ctx, window);
	}

	s_sdl_ctx = ctx;

	if (ctx->drawable_w > 0 && ctx->drawable_h > 0) {
		glConfig.vidWidth = ctx->drawable_w;
		glConfig.vidHeight = ctx->drawable_h;
		q1m_device_sync_viewport_size(ctx->drawable_w, ctx->drawable_h);
	}
	return ctx;
}

void MTL_SDL_DestroyContext(void *raw_ctx)
{
	q1m_sdl_context_t *ctx = (q1m_sdl_context_t *)raw_ctx;

	if (!ctx) {
		return;
	}
	if (s_sdl_ctx == ctx) {
		s_sdl_ctx = NULL;
	}
	@autoreleasepool {
		if (g_q1m) {
			g_q1m->layer = nil;
		}
		ctx->raw_layer = NULL;
		if (ctx->view) {
			SDL_Metal_DestroyView(ctx->view);
			ctx->view = NULL;
		}
	}
	free(ctx);
}

void MTL_SDL_GetDrawableSize(SDL_Window *window, int *w, int *h)
{
	int ww = glConfig.vidWidth > 0 ? glConfig.vidWidth : 640;
	int hh = glConfig.vidHeight > 0 ? glConfig.vidHeight : 480;
	int queried_w = 0, queried_h = 0;

	if (window) {
		if (!q1m_sdl_is_offscreen()) {
			SDL_Metal_GetDrawableSize(window, &queried_w, &queried_h);
		}
		else {
			SDL_GetWindowSize(window, &queried_w, &queried_h);
		}
	}
	if (queried_w > 0 && queried_h > 0) {
		ww = queried_w;
		hh = queried_h;
	}
	if (w) {
		*w = ww;
	}
	if (h) {
		*h = hh;
	}
}

void MTL_SDL_Resize(SDL_Window *window)
{
	int w = 0, h = 0;

	if (s_sdl_ctx && window) {
		q1m_present_async_pause(g_q1m);
		q1m_sdl_sync_sizes(s_sdl_ctx, window);
		w = s_sdl_ctx->drawable_w;
		h = s_sdl_ctx->drawable_h;
	}
	else {
		MTL_SDL_GetDrawableSize(window, &w, &h);
	}

	if (w > 0 && h > 0) {
		glConfig.vidWidth = w;
		glConfig.vidHeight = h;
		q1m_device_sync_viewport_size(w, h);
		if (g_q1m) {
			q1m_device_window_resized(g_q1m, (uint32_t)w, (uint32_t)h);
		}
	}
}
