/*
 * mtl_misc.m - GPU screenshot readback (BGRA8 -> RGB bottom-up), gfxinfo, globals, and trace stubs.
 * License: GPL-2.0-or-later
 */

#include "mtl_local.h"

byte color_white[4] = { 255, 255, 255, 255 };
byte color_black[4] = { 0, 0, 0, 255 };
const texture_ref null_texture_reference = { 0 };
texture_ref particletexture_array = { 0 };

static byte q1m_float_to_u8(float v)
{
	if (v <= 0.0f) {
		return 0;
	}
	if (v >= 1.0f) {
		return 255;
	}
	return (byte)(v * 255.0f + 0.5f);
}

void MTL_TimeRefresh(void)
{
}

size_t MTL_ScreenshotWidth(void)
{
	size_t fbW = 0;

	if (q1m_fb_screenshot_target(g_q1m, nil, &fbW, NULL) && fbW > 0) {
		return fbW;
	}
	if (g_q1m && g_q1m->renderWidth > 0) {
		return (size_t)g_q1m->renderWidth;
	}
	return glConfig.vidWidth > 0 ? (size_t)glConfig.vidWidth : 0;
}

size_t MTL_ScreenshotHeight(void)
{
	size_t fbH = 0;

	if (q1m_fb_screenshot_target(g_q1m, nil, NULL, &fbH) && fbH > 0) {
		return fbH;
	}
	if (g_q1m && g_q1m->renderHeight > 0) {
		return (size_t)g_q1m->renderHeight;
	}
	return glConfig.vidHeight > 0 ? (size_t)glConfig.vidHeight : 0;
}

void MTL_Screenshot(byte *buffer, size_t size)
{
	Q1MRuntime *m = g_q1m;
	size_t width = MTL_ScreenshotWidth();
	size_t height = MTL_ScreenshotHeight();

	if (!buffer || size == 0) {
		return;
	}
	memset(buffer, 0, size);

	if (width == 0 || height == 0 || size < width * height * 3u) {
		return;
	}
	if (!m || !m->device || !m->queue) {
		return;
	}

	@autoreleasepool {
		BOOL midFrame = NO;
		if (m->activeCB) {
			midFrame = YES;
			if (m->activeTarget == Q1M_TARGET_MAIN && (!m->colorDrawn || m->pendingClearColor)) {
				(void)q1m_device_ensure_render_pass(m);
			}
			q1m_device_ensure_finished(m);
		}
		else if (!m->hasSubmittedFrame) {
			q1m_device_begin_frame(m);
			m->explicitClearColor = YES;
			(void)q1m_device_submit_frame(m);
		}

		uint32_t slot = midFrame ? m->frameSlot : m->lastSubmittedSlot;
		id<MTLTexture> src = nil;
		if (!q1m_fb_screenshot_target(m, &src, NULL, NULL)) {
			if (slot < Q1M_FRAME_SLOTS) {
				src = m->slotPresentTex[slot] ? m->slotPresentTex[slot] : m->color[slot];
			}
		}
		if (!src || src.width == 0 || src.height == 0) {
			return;
		}

		uint32_t copyW = (uint32_t)(width < (size_t)src.width ? width : (size_t)src.width);
		uint32_t copyH = (uint32_t)(height < (size_t)src.height ? height : (size_t)src.height);
		size_t bpp = (src.pixelFormat == MTLPixelFormatRGBA16Float) ? 8u : 4u;
		size_t rowBytes = ((size_t)copyW * bpp + 15u) & ~(size_t)15u;
		size_t totalBytes = rowBytes * (size_t)copyH;

		id<MTLBuffer> readback = [m->device newBufferWithLength:totalBytes
		                                                options:MTLResourceStorageModeShared];
		if (!readback) {
			return;
		}

		id<MTLCommandBuffer> cb = [m->queue commandBuffer];
		if (!cb) {
			return;
		}
		cb.label = @"q1m.screenshot";

		id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
		if (!blit) {
			return;
		}
		[blit copyFromTexture:src
		          sourceSlice:0
		          sourceLevel:0
		         sourceOrigin:MTLOriginMake(0, 0, 0)
		           sourceSize:MTLSizeMake(copyW, copyH, 1)
		             toBuffer:readback
		    destinationOffset:0
		       destinationBytesPerRow:rowBytes
		     destinationBytesPerImage:totalBytes];
		[blit endEncoding];

		[cb commit];
		[cb waitUntilCompleted];

		const byte *raw = (const byte *)readback.contents;
		MTLPixelFormat fmt = src.pixelFormat;

		for (uint32_t y = 0; y < copyH; y++) {
			byte *dstRow = buffer + (size_t)(height - 1u - y) * width * 3u;
			const byte *srcRow = raw + (size_t)y * rowBytes;

			if (fmt == MTLPixelFormatBGRA8Unorm) {
				for (uint32_t x = 0; x < copyW; x++) {
					dstRow[x * 3u + 0u] = srcRow[x * 4u + 2u];
					dstRow[x * 3u + 1u] = srcRow[x * 4u + 1u];
					dstRow[x * 3u + 2u] = srcRow[x * 4u + 0u];
				}
			}
			else if (fmt == MTLPixelFormatRGBA16Float) {
				const __fp16 *fp = (const __fp16 *)srcRow;
				for (uint32_t x = 0; x < copyW; x++) {
					dstRow[x * 3u + 0u] = q1m_float_to_u8((float)fp[x * 4u + 0u]);
					dstRow[x * 3u + 1u] = q1m_float_to_u8((float)fp[x * 4u + 1u]);
					dstRow[x * 3u + 2u] = q1m_float_to_u8((float)fp[x * 4u + 2u]);
				}
			}
			else {
				for (uint32_t x = 0; x < copyW; x++) {
					dstRow[x * 3u + 0u] = srcRow[x * 4u + 0u];
					dstRow[x * 3u + 1u] = srcRow[x * 4u + 1u];
					dstRow[x * 3u + 2u] = srcRow[x * 4u + 2u];
				}
			}
		}
	}
}

void MTL_PrintGfxInfo(void)
{
	Q1MRuntime *m = g_q1m;
	const char *modeStr = (m && m->offscreen) ? "offscreen" : "layer";
	const char *depthStr = (m && m->depthMemoryless) ? "memoryless" : "private";
	unsigned long long allocBytes = (m && m->device) ? (unsigned long long)m->device.currentAllocatedSize : 0ull;

	Com_Printf_State(PRINT_ALL,
		"q1mtl: %s (%s, %dx%d, swap=%d, depth=%s, pso=%u, pso_after_frame1=%llu, ring_slot=%.2f MB, alloc=%.1f MB)\n",
		(const char *)glConfig.renderer_string,
		modeStr,
		glConfig.vidWidth,
		glConfig.vidHeight,
		r_swapInterval.integer,
		depthStr,
		q1m_pipeline_cached_pso_count(),
		(unsigned long long)q1m_pipeline_pso_after_frame1(m),
		(double)q1m_buffers_ring_slot_bytes() / (1024.0 * 1024.0),
		(double)allocBytes / (1024.0 * 1024.0));
}

const char *MTL_DescriptiveString(void)
{
	return "Metal";
}

#ifdef WITH_RENDERING_TRACE
void R_TraceEnterRegion(const char *regionName, qbool trace_only)
{
	(void)regionName;
	(void)trace_only;
}

void R_TraceLeaveRegion(qbool trace_only)
{
	(void)trace_only;
}

void R_TracePrintState(FILE *output, int indent)
{
	(void)output;
	(void)indent;
}

void R_TraceDebugState(void)
{
}

void R_TraceResetRegion(qbool start)
{
	(void)start;
}

void R_TraceLogAPICallDirect(const char *message, ...)
{
	(void)message;
}

void R_TraceAPI(const char *formatString, ...)
{
	(void)formatString;
}

qbool R_TraceLoggingEnabled(void)
{
	return false;
}

void R_TraceTextureLabelGet(unsigned int name, int bufSize, int *length, char *label)
{
	(void)name;
	if (length) {
		*length = 0;
	}
	if (label && bufSize > 0) {
		label[0] = '\0';
	}
}

void Dev_VidFrameStart(void)
{
}

void Dev_VidFrameTrace(void)
{
}

void Dev_VidTextureDump(void)
{
}
#endif
